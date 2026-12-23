// v1.9.0 · LIBERACIONES ASÍNCRONAS: cola persistente con ID de operación generado en el teléfono.
//
// Flujo:
//  1. GUARDAR valida el formulario y crea una operación con un UUID propio (idOperacion). Se guarda en el
//     teléfono ANTES de enviarla: si la app se cierra, se va a segundo plano o se corta la red, la operación
//     no se pierde. La pantalla se cierra al instante y el inspector sigue trabajando.
//  2. La cola envía la operación al backend. El backend usa ESE MISMO idOperacion: si la petición llega dos
//     veces (doble toque, reintento tras un corte, la app y la tarea de Android a la vez), la segunda responde
//     «duplicado» sin escribir otra vez (idempotencia verificada dentro del bloqueo del servidor).
//  3. «CONFIRMADA» solo con la respuesta del servidor. Nunca se marca una pieza como liberada antes.
//     La respuesta trae la fila ya actualizada (filaApp) y la app la aplica sin esperar otra consulta.
//  4. Sin respuesta (red caída, tiempo agotado, error 5xx):
//       · backend 1.9.0+ (reconoce el idOperacion) → se reintenta sola con espera creciente: es seguro.
//       · backend 1.8.3 (NO lo reconoce) o versión desconocida → NO se reenvía a ciegas. La operación queda
//         «PENDIENTE DE CONFIRMACIÓN» y se CONCILIA con el HISTORIAL del servidor (conciliacion.dart): si quedó
//         escrita → CONFIRMADA; a medias → INTERRUMPIDA; si pasó el tiempo máximo de ejecución sin fila → recién
//         entonces se reenvía. Nunca se muestra «No registrada» mientras no se sepa si el servidor escribió.
//     Rechazos del servidor (PCP modificó la fila, otro inspector registró…) → RECHAZADA, visible en Pendientes con su
//     motivo; nunca se reintenta sola. Solo una respuesta DEFINITIVA del servidor (o la conciliación) puede rechazar.
//  5. Escritura interrumpida en Google Sheets → INTERRUMPIDA: requiere que el inspector la complete
//     EXPLÍCITAMENTE desde el formulario (flujo de recuperación v1.6, sin cambios). No se puede descartar.
//
// Las fotos se guardan con la operación y pasan a la cola de evidencias SOLO cuando el servidor confirmó.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart' show ApiException;
import 'conciliacion.dart';

/// UUID versión 4 (aleatorio criptográfico). El backend solo acepta este formato como ID de cliente.
String uuidV4([Random? r]) {
  final rnd = r ?? Random.secure();
  final b = List<int>.generate(16, (_) => rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  final s = [for (var i = 0; i < 16; i++) h(i)].join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

/// Estados de una operación.
abstract final class EstadoOp {
  static const pendiente = 'PENDIENTE';     // guardada en el teléfono, por enviar (o reintentando)
  static const enviando = 'ENVIANDO';       // reservada por un ejecutor (app o tarea de Android)
  static const confirmada = 'CONFIRMADA';   // el servidor confirmó la escritura en el Excel
  static const rechazada = 'RECHAZADA';     // el servidor NO escribió (motivo visible)
  static const interrumpida = 'INTERRUMPIDA'; // Google Sheets falló a mitad: requiere decisión del inspector
  static const resuelta = 'RESUELTA';       // cerrada por el inspector (descartada o completada aparte)
  /// v1.9.1 · No se sabe si el servidor escribió (sin respuesta). Se verifica en el HISTORIAL; NO se descarta ni se reenvía.
  static const confirmando = 'PENDIENTE_CONFIRMACION';
}

/// Una reserva más antigua que esto es de un ejecutor que se detuvo (app cerrada a mitad del envío).
/// El backend puede esperar el bloqueo hasta ~30 s y escribir en ~5 s: se deja margen amplio.
const kReservaLiberacion = Duration(seconds: 120);

class OperacionLiberacion {
  final String idOperacion, idRegistro, huella, codigo, ot, descripcion;
  final int fila;
  /// Cuerpo de la petición «liberar» (sin la clave de la app, que se agrega al enviar).
  final Map<String, dynamic> cuerpo;
  final List<String> fotosLib, fotosObs;
  final bool enlaceExcel;
  final String subidoPor;
  final DateTime creado;
  String estado;
  String reserva;
  int intentos;
  String codigoRespuesta, mensaje, estadoQc;
  bool conAlerta, duplicado, fotosEncoladas;
  /// v1.9.1 · Algún envío terminó sin que se pudiera saber si el servidor escribió.
  bool dudosa;
  /// v1.9.1 · La duda nació con un backend que NO reconoce el idOperacion (solo la conciliación la resuelve).
  bool dudosaSinId;
  /// v1.9.1 · Tras una duda, el servidor respondió con un rechazo: se verifica que no sea consecuencia de la propia escritura.
  bool rechazoDudoso;
  /// v1.9.1 · ID que el servidor dio a la operación (HISTORIAL «Operación <id>»): reclama su fila.
  String idServidor;
  int verificaciones;
  DateTime? enviandoDesde, primerEnvio, ultimoEnvio, confirmada, proximoIntento;
  Map<String, dynamic>? filaApp;
  int actualizado;

  OperacionLiberacion({
    required this.idOperacion,
    required this.idRegistro,
    required this.huella,
    required this.fila,
    required this.cuerpo,
    this.codigo = '',
    this.ot = '',
    this.descripcion = '',
    this.fotosLib = const [],
    this.fotosObs = const [],
    this.enlaceExcel = false,
    this.subidoPor = '',
    DateTime? creado,
    this.estado = EstadoOp.pendiente,
    this.reserva = '',
    this.intentos = 0,
    this.codigoRespuesta = '',
    this.mensaje = '',
    this.estadoQc = '',
    this.conAlerta = false,
    this.duplicado = false,
    this.fotosEncoladas = false,
    this.dudosa = false,
    this.dudosaSinId = false,
    this.rechazoDudoso = false,
    this.idServidor = '',
    this.verificaciones = 0,
    this.enviandoDesde,
    this.primerEnvio,
    this.ultimoEnvio,
    this.confirmada,
    this.proximoIntento,
    this.filaApp,
    this.actualizado = 0,
  }) : creado = creado ?? DateTime.now();

  bool get enCurso => estado == EstadoOp.pendiente || estado == EstadoOp.enviando || estado == EstadoOp.confirmando;
  bool get requiereAtencion => estado == EstadoOp.rechazada || estado == EstadoOp.interrumpida;
  bool get visible => estado != EstadoOp.resuelta;
  /// v1.9.1 · Solo una operación con resultado DEFINITIVO de «no registrada» se puede descartar. Nunca una que esté
  /// en cola, enviándose, pendiente de confirmación o interrumpida (se completa desde el formulario).
  bool get descartable => estado == EstadoOp.rechazada;
  bool pendienteEn(DateTime ahora) =>
      estado == EstadoOp.pendiente ||
      estado == EstadoOp.confirmando ||
      (estado == EstadoOp.enviando && (enviandoDesde == null || ahora.difference(enviandoDesde!) > kReservaLiberacion));
  double get cantLiberada => (cuerpo['cantLiberada'] as num?)?.toDouble() ?? 0;
  double get cantObservada => (cuerpo['cantObservada'] as num?)?.toDouble() ?? 0;
  /// Segundos desde GUARDAR hasta la confirmación del servidor (null si aún no).
  double? get segundosConfirmacion => confirmada == null ? null : confirmada!.difference(creado).inMilliseconds / 1000;

  Map<String, dynamic> toJson() => {
        'idOperacion': idOperacion, 'idRegistro': idRegistro, 'huella': huella, 'fila': fila, 'cuerpo': cuerpo,
        'codigo': codigo, 'ot': ot, 'descripcion': descripcion, 'fotosLib': fotosLib, 'fotosObs': fotosObs,
        'enlaceExcel': enlaceExcel, 'subidoPor': subidoPor, 'creado': creado.toIso8601String(), 'estado': estado,
        'reserva': reserva, 'intentos': intentos, 'codigoRespuesta': codigoRespuesta, 'mensaje': mensaje, 'estadoQc': estadoQc,
        'conAlerta': conAlerta, 'duplicado': duplicado, 'fotosEncoladas': fotosEncoladas,
        'dudosa': dudosa, 'dudosaSinId': dudosaSinId, 'rechazoDudoso': rechazoDudoso, 'idServidor': idServidor, 'verificaciones': verificaciones,
        'enviandoDesde': enviandoDesde?.toIso8601String(), 'primerEnvio': primerEnvio?.toIso8601String(),
        'ultimoEnvio': ultimoEnvio?.toIso8601String(),
        'confirmada': confirmada?.toIso8601String(), 'proximoIntento': proximoIntento?.toIso8601String(),
        'filaApp': filaApp, 'actualizado': actualizado,
      };

  factory OperacionLiberacion.fromJson(Map<String, dynamic> j) {
    List<String> l(dynamic v) => (v as List? ?? const []).map((e) => '$e').toList();
    DateTime? t(dynamic v) => v == null ? null : DateTime.tryParse('$v');
    return OperacionLiberacion(
      idOperacion: '${j['idOperacion']}', idRegistro: '${j['idRegistro']}', huella: '${j['huella'] ?? ''}',
      fila: (j['fila'] as num?)?.toInt() ?? 0, cuerpo: Map<String, dynamic>.from(j['cuerpo'] as Map? ?? const {}),
      codigo: '${j['codigo'] ?? ''}', ot: '${j['ot'] ?? ''}', descripcion: '${j['descripcion'] ?? ''}',
      fotosLib: l(j['fotosLib']), fotosObs: l(j['fotosObs']), enlaceExcel: j['enlaceExcel'] == true, subidoPor: '${j['subidoPor'] ?? ''}',
      creado: t(j['creado']), estado: '${j['estado'] ?? EstadoOp.pendiente}', reserva: '${j['reserva'] ?? ''}',
      intentos: (j['intentos'] as num?)?.toInt() ?? 0, codigoRespuesta: '${j['codigoRespuesta'] ?? ''}',
      mensaje: '${j['mensaje'] ?? ''}', estadoQc: '${j['estadoQc'] ?? ''}', conAlerta: j['conAlerta'] == true,
      duplicado: j['duplicado'] == true, fotosEncoladas: j['fotosEncoladas'] == true,
      dudosa: j['dudosa'] == true, dudosaSinId: j['dudosaSinId'] == true, rechazoDudoso: j['rechazoDudoso'] == true,
      idServidor: '${j['idServidor'] ?? ''}', verificaciones: (j['verificaciones'] as num?)?.toInt() ?? 0,
      enviandoDesde: t(j['enviandoDesde']), primerEnvio: t(j['primerEnvio']), ultimoEnvio: t(j['ultimoEnvio']),
      confirmada: t(j['confirmada']),
      proximoIntento: t(j['proximoIntento']),
      filaApp: j['filaApp'] is Map ? Map<String, dynamic>.from(j['filaApp'] as Map) : null,
      actualizado: (j['actualizado'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Envía el cuerpo al backend y devuelve su JSON; lanza excepción si no hubo respuesta utilizable.
typedef EnviarLiberacion = Future<Map<String, dynamic>> Function(Map<String, dynamic> cuerpo);

/// Respuestas del servidor que significan «no se procesó, se puede reintentar» (nada se escribió).
const codigosReintentables = {'OCUPADO', 'BLOQUEO_OCUPADO', 'SERVIDOR_OCUPADO', 'ERROR_INTERNO', 'RED', 'RESPUESTA_INVALIDA'};

/// Subconjunto de lo anterior en que el servidor GARANTIZA que no escribió (no obtuvo el bloqueo). El resto
/// (ERROR_INTERNO, RED, RESPUESTA_INVALIDA, HTTP_5xx…) puede ocurrir DESPUÉS de escribir: es «sin certeza».
const codigosSinEscritura = {'OCUPADO', 'BLOQUEO_OCUPADO', 'SERVIDOR_OCUPADO'};

/// v1.9.1 · ¿Tras esta respuesta (o falta de ella) no se puede saber si el servidor escribió?
bool sinCertezaDeEscritura(Map<String, dynamic>? r) {
  final t = clasificarRespuesta(r);
  if (t != ResultadoEnvio.reintentar) return false;
  return r == null || !codigosSinEscritura.contains('${r['code'] ?? ''}');
}

/// Clasificación pura de una respuesta (probada aparte).
enum ResultadoEnvio { confirmada, confirmadaConAlerta, rechazada, interrumpida, reintentar }

ResultadoEnvio clasificarRespuesta(Map<String, dynamic>? r) {
  if (r == null) return ResultadoEnvio.reintentar;
  if (r['ok'] == true) return ResultadoEnvio.confirmada;
  final code = '${r['code'] ?? ''}';
  if (code == 'ESCRITURA_PARCIAL' || code == 'OPERACION_INTERRUMPIDA_PENDIENTE') return ResultadoEnvio.interrumpida;
  if (r['escrita'] == true || code == 'ALERTA_INTEGRIDAD' || code == 'MODIFICADA_DURANTE_ESCRITURA') {
    return ResultadoEnvio.confirmadaConAlerta;
  }
  if (codigosReintentables.contains(code) || code.startsWith('HTTP_5') || code == 'HTTP_429' || code == 'HTTP_408') {
    return ResultadoEnvio.reintentar;
  }
  return ResultadoEnvio.rechazada;
}

class ColaLiberaciones extends ChangeNotifier {
  final EnviarLiberacion enviar;
  final Future<void> Function(String json) guardarEstado;
  final Future<String?> Function() cargarEstado;
  final Future<void> Function(String ruta) borrar;
  final DateTime Function() ahora;

  /// Se llama UNA vez por operación confirmada por el servidor (aplicar la fila, encolar fotos, avisar).
  Future<void> Function(OperacionLiberacion op)? alConfirmar;
  /// Se llama cuando el servidor rechaza o interrumpe una operación (avisar al inspector).
  void Function(OperacionLiberacion op)? alFallar;
  /// v1.9.1 · ¿El backend reconoce el idOperacion (1.9.0+)? Lo leen igual la app abierta y la tarea de Android (versión
  /// guardada en SharedPreferences y refrescada con `ping`). Por defecto FALSO: sin saber la versión, nunca se reenvía a ciegas.
  Future<bool> Function() backendIdempotente = () async => false;
  /// Refresca la versión del backend (ping) antes de cada pasada. Opcional.
  Future<void> Function()? refrescarBackend;
  /// Lee las últimas [n] filas del HISTORIAL del servidor (solo lectura). Sin esto no hay conciliación: la operación
  /// sin respuesta queda pendiente de confirmación.
  Future<List<Map<String, String>>> Function(int n)? leerHistorial;
  /// Diferencia reloj del servidor − reloj del teléfono (de `ping`), si se conoce.
  Future<Duration?> Function() offsetReloj = () async => null;
  /// Espera antes de afirmar «no escrita» (configurable para pruebas).
  Duration esperaNoEscrita = kEsperaNoEscrita;
  static const limiteHistorial = 300;

  ColaLiberaciones({
    required this.enviar,
    required this.guardarEstado,
    required this.cargarEstado,
    Future<void> Function(String ruta)? borrar,
    DateTime Function()? reloj,
    this.alConfirmar,
    this.alFallar,
  })  : borrar = borrar ?? ((_) async {}),
        ahora = reloj ?? DateTime.now;

  static const _clave = 'cola_liberaciones_v1';

  factory ColaLiberaciones.dispositivo(EnviarLiberacion enviar) => ColaLiberaciones(
        enviar: enviar,
        guardarEstado: (j) async => (await SharedPreferences.getInstance()).setString(_clave, j),
        cargarEstado: () async {
          final p = await SharedPreferences.getInstance();
          await p.reload(); // la tarea de Android pudo escribir: se lee siempre lo último
          return p.getString(_clave);
        },
        borrar: (r) async {
          try {
            await File(r).delete();
          } catch (_) {}
        },
      );

  List<OperacionLiberacion> _todas = [];
  int _secuencia = 0;
  bool _procesando = false;
  final Set<String> _avisadas = {};

  List<OperacionLiberacion> get operaciones => _todas.where((o) => o.visible).toList();
  List<OperacionLiberacion> get enCurso => _todas.where((o) => o.enCurso).toList();
  List<OperacionLiberacion> get conAtencion => _todas.where((o) => o.requiereAtencion).toList();
  int get pendientes => enCurso.length;
  bool get procesando => _procesando;

  /// Operación activa (por enviar o enviándose) de una solicitud, si hay.
  OperacionLiberacion? enCursoPara(String? idRegistro) {
    if (idRegistro == null) return null;
    for (final o in _todas) {
      if (o.idRegistro == idRegistro && o.enCurso) return o;
    }
    return null;
  }

  OperacionLiberacion? interrumpidaPara(String? idRegistro) {
    if (idRegistro == null) return null;
    for (final o in _todas) {
      if (o.idRegistro == idRegistro && o.estado == EstadoOp.interrumpida) return o;
    }
    return null;
  }

  OperacionLiberacion? rechazadaPara(String? idRegistro) {
    if (idRegistro == null) return null;
    for (final o in _todas.reversed) {
      if (o.idRegistro == idRegistro && o.estado == EstadoOp.rechazada) return o;
    }
    return null;
  }

  Future<List<OperacionLiberacion>> _leerAlmacen() async {
    try {
      final t = await cargarEstado();
      if (t == null || t.isEmpty) return [];
      return (jsonDecode(t) as List).map((e) => OperacionLiberacion.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return [];
    }
  }

  List<OperacionLiberacion> _fusionar(List<OperacionLiberacion> a, List<OperacionLiberacion> b) {
    final m = <String, OperacionLiberacion>{};
    for (final o in [...a, ...b]) {
      final x = m[o.idOperacion];
      if (x == null || o.actualizado >= x.actualizado) m[o.idOperacion] = o;
    }
    return m.values.toList()..sort((x, y) => x.creado.compareTo(y.creado));
  }

  void _toca(OperacionLiberacion o) {
    final t = ahora().millisecondsSinceEpoch;
    o.actualizado = t > o.actualizado ? t : o.actualizado + 1;
  }

  Future<void> cargar() async {
    final alm = await _leerAlmacen();
    _todas = _fusionar(_todas, alm);
    // Confirmadas y resueltas se conservan 2 días (diagnóstico); luego salen de la lista.
    final limite = ahora().subtract(const Duration(days: 2));
    _todas.removeWhere((o) => (o.estado == EstadoOp.confirmada || o.estado == EstadoOp.resuelta) && (o.confirmada ?? o.creado).isBefore(limite));
    notifyListeners();
  }

  Future<void> _persistir() async {
    final alm = await _leerAlmacen();
    _todas = _fusionar(alm, _todas);
    await guardarEstado(jsonEncode(_todas.map((o) => o.toJson()).toList()));
    notifyListeners();
  }

  /// Guarda la operación en el teléfono (antes de cualquier envío). Si ya existe ese ID, no se duplica.
  /// Devuelve false si ya hay otra liberación EN CURSO de la misma solicitud (se evita el segundo envío).
  Future<bool> encolar(OperacionLiberacion op) async {
    await cargar();
    if (_todas.any((x) => x.idOperacion == op.idOperacion)) return true;
    if (enCursoPara(op.idRegistro) != null) return false;
    // Una nueva liberación de la misma solicitud reemplaza al rechazo anterior (ya revisado por el inspector).
    for (final x in _todas.where((x) => x.idRegistro == op.idRegistro && x.estado == EstadoOp.rechazada)) {
      x.estado = EstadoOp.resuelta;
      _toca(x);
    }
    _toca(op);
    _todas.add(op);
    await _persistir();
    return true;
  }

  Duration esperaTrasIntento(int intentos) {
    final s = 5 * (1 << (intentos - 1).clamp(0, 5).toInt()); // 5, 10, 20, 40, 80, 160 → tope 120 s
    return Duration(seconds: s > 120 ? 120 : s);
  }

  /// Envía las operaciones pendientes (hasta [simultaneos] a la vez, nunca dos de la misma solicitud).
  Future<int> procesar({bool forzar = false, int simultaneos = 3}) async {
    if (_procesando) return 0;
    _procesando = true;
    _omitidoPorRed = false;
    notifyListeners();
    var hechas = 0;
    try {
      await cargar();
      // Solo las que ya les toca (respetan su espera): así no se consulta el servidor en cada tic del temporizador.
      final cola = _todas
          .where((o) => o.pendienteEn(ahora()) && (forzar || o.proximoIntento == null || !o.proximoIntento!.isAfter(ahora())))
          .map((o) => o.idOperacion)
          .toList();
      // v1.9.1 · Una sola vez por pasada: se vuelve a leer la versión del backend (pudo cambiar: despliegue o reversión).
      var servidorAlcanzable = true;
      if (cola.isNotEmpty && refrescarBackend != null) {
        try {
          await refrescarBackend!();
        } catch (_) {
          servidorAlcanzable = false; // sin red: se usa la última versión guardada
        }
      }
      Future<void> trabajador() async {
        while (cola.isNotEmpty) {
          final id = cola.removeAt(0);
          if (await _enviarUna(id, forzar, servidorAlcanzable: servidorAlcanzable)) hechas++;
        }
      }
      await Future.wait([for (var i = 0; i < simultaneos; i++) trabajador()]);
    } finally {
      _procesando = false;
      notifyListeners();
    }
    // Lo que llegó mientras se procesaba (otra liberación guardada en ese lapso) se envía enseguida.
    if (!_omitidoPorRed && _todas.any((o) => o.estado == EstadoOp.pendiente && (o.proximoIntento == null || !o.proximoIntento!.isAfter(ahora())))) {
      hechas += await procesar(forzar: forzar, simultaneos: simultaneos);
    }
    return hechas;
  }

  final Set<String> _registrosEnvio = {};
  bool _omitidoPorRed = false;

  /// IDs internos del servidor ya asignados a OTRAS operaciones (para que una fila del HISTORIAL no se atribuya a dos).
  Set<String> _reclamadosPorOtras(String idOperacion) => {
        for (final x in _todas)
          if (x.idOperacion != idOperacion && x.idServidor.isNotEmpty) x.idServidor.toLowerCase(),
      };

  static const _esperaVerificacion = Duration(seconds: 30);

  /// v1.9.1 · Averigua en el HISTORIAL del servidor qué pasó con una operación sin respuesta.
  /// Devuelve `true` si hay que continuar con un NUEVO envío (el servidor no escribió), `false` si queda resuelta o en espera.
  Future<bool> _conciliar(OperacionLiberacion o) async {
    List<Map<String, String>>? h;
    try {
      h = await leerHistorial?.call(limiteHistorial);
    } catch (_) {
      h = null;
    }
    final off = await offsetReloj();
    final cur = _todas.firstWhere((x) => x.idOperacion == o.idOperacion, orElse: () => o);
    cur.verificaciones++;
    if (h == null) {
      cur
        ..estado = EstadoOp.confirmando
        ..enviandoDesde = null
        ..mensaje = 'No se pudo consultar el servidor para verificar si quedó registrada. Se reintentará sin reenviar nada.'
        ..proximoIntento = ahora().add(_esperaVerificacion);
      _toca(cur);
      await _persistir();
      return false;
    }
    final v = conciliar(
      op: OperacionAConciliar(
        idOperacion: cur.idOperacion, idRegistro: cur.idRegistro,
        inspector: '${cur.cuerpo['inspector'] ?? ''}', fecha: '${cur.cuerpo['fecha'] ?? ''}', hora: '${cur.cuerpo['hora'] ?? ''}',
        cantLiberada: cur.cantLiberada, cantObservada: cur.cantObservada,
        primerEnvio: cur.primerEnvio ?? cur.creado, ultimoEnvio: cur.ultimoEnvio ?? cur.primerEnvio ?? cur.creado,
      ),
      historial: h,
      reclamados: _reclamadosPorOtras(cur.idOperacion),
      ahora: ahora(),
      offsetServidor: off,
      limiteConsultado: limiteHistorial,
      esperaNoEscrita: esperaNoEscrita,
    );
    switch (v.veredicto) {
      case Veredicto.escrita:
        cur
          ..estado = EstadoOp.confirmada
          ..confirmada = ahora()
          ..enviandoDesde = null
          ..conAlerta = v.resultadoHistorial == 'MODIFICADA_DURANTE_ESCRITURA'
          ..duplicado = false
          ..idServidor = v.idServidor
          ..codigoRespuesta = 'CONCILIADA'
          ..estadoQc = v.estado
          ..mensaje = 'Confirmada al verificar el HISTORIAL del servidor (${v.motivo}).';
        _toca(cur);
        await _persistir();
        await _confirmar(cur);
        return false;
      case Veredicto.interrumpida:
        cur
          ..estado = EstadoOp.interrumpida
          ..enviandoDesde = null
          ..idServidor = v.idServidor
          ..codigoRespuesta = 'ESCRITURA_PARCIAL'
          ..mensaje = 'La liberación quedó a medias en el Excel (${v.resultadoHistorial}). Complétela desde el formulario de la solicitud '
              'viendo qué quedó escrito; no se vuelve a enviar sola.';
        _toca(cur);
        await _persistir();
        if (_avisadas.add(cur.idOperacion)) alFallar?.call(cur);
        return false;
      case Veredicto.noEscrita:
        if (cur.rechazoDudoso) {
          // El servidor respondió con un rechazo y comprobamos que NO fue consecuencia de nuestra propia escritura.
          cur
            ..estado = EstadoOp.rechazada
            ..enviandoDesde = null
            ..dudosa = false
            ..dudosaSinId = false
            ..rechazoDudoso = false;
          _toca(cur);
          await _persistir();
          if (_avisadas.add(cur.idOperacion)) alFallar?.call(cur);
          return false;
        }
        cur
          ..estado = EstadoOp.pendiente
          ..dudosa = false
          ..dudosaSinId = false
          ..proximoIntento = null;
        _toca(cur);
        await _persistir();
        return true; // seguro reenviar: el servidor no tiene la operación y ya no puede estar ejecutándola
      case Veredicto.indeterminada:
        cur
          ..estado = EstadoOp.confirmando
          ..enviandoDesde = null
          ..mensaje = 'Verificando si quedó registrada: ${v.motivo}.'
          ..proximoIntento = ahora().add(_esperaVerificacion);
        _toca(cur);
        await _persistir();
        return false;
    }
  }

  Future<bool> _enviarUna(String id, bool forzar, {bool servidorAlcanzable = true}) async {
    // La versión se lee ANTES de tomar la operación: entre tomarla y modificarla no puede haber esperas, porque otro envío
    // de la misma pasada relee el almacenamiento y reemplaza los objetos en memoria (el cambio se perdería).
    final idem = await backendIdempotente();
    await cargar();
    final i = _todas.indexWhere((x) => x.idOperacion == id);
    if (i < 0) return false;
    final o = _todas[i];
    if (!o.pendienteEn(ahora())) return false;
    final enVerificacion = o.estado == EstadoOp.confirmando;
    // El reintento por tiempo no se salta con «forzar» cuando solo se está verificando: leer el HISTORIAL no escribe nada.
    if (!forzar && o.proximoIntento != null && o.proximoIntento!.isAfter(ahora())) return false;
    if (_registrosEnvio.contains(o.idRegistro)) return false;
    // v1.9.1 · Con un backend que no reconoce el ID, no se envía si ni el `ping` respondió: sin red el envío no puede llegar
    // y, si fallara, crearía una duda innecesaria (esperar a conciliar). La operación sigue «en cola», sin intento registrado.
    if (!servidorAlcanzable && !idem && o.estado == EstadoOp.pendiente) {
      _omitidoPorRed = true;
      return false;
    }

    // v1.9.1 · Una reserva vencida («enviando») es de un ejecutor que se detuvo A MITAD del envío (app cerrada, teléfono
    // reiniciado): la petición pudo llegar al servidor. Es una DUDA, igual que un envío sin respuesta.
    if (o.estado == EstadoOp.enviando) {
      o
        ..dudosa = true
        ..dudosaSinId = o.dudosaSinId || !idem
        ..ultimoEnvio = o.enviandoDesde ?? o.ultimoEnvio ?? o.primerEnvio;
      // Se fecha el cambio: si otro envío de la misma pasada relee el almacenamiento, la duda no se pierde al fusionar.
      _toca(o);
    }
    // ¿Hay que verificar antes de reenviar? Sí si hubo duda y (el backend no reconoce el ID ahora, o la duda nació sin ID).
    if ((o.dudosa && (!idem || o.dudosaSinId)) || (enVerificacion && (!idem || o.rechazoDudoso))) {
      _registrosEnvio.add(o.idRegistro);
      try {
        final reenviar = await _conciliar(o);
        if (!reenviar) return _todas.any((x) => x.idOperacion == id && x.estado == EstadoOp.confirmada);
      } finally {
        _registrosEnvio.remove(o.idRegistro);
      }
      // noEscrita: continúa con el reenvío (el estado ya es pendiente y sin duda).
      return _enviarUnaSinVerificar(id);
    }
    return _enviarUnaSinVerificar(id);
  }

  Future<bool> _enviarUnaSinVerificar(String id) async {
    // La versión se lee ANTES de tomar la operación: entre tomarla y modificarla no puede haber esperas, porque otro envío
    // de la misma pasada relee el almacenamiento y reemplaza los objetos en memoria (el cambio se perdería).
    final idem = await backendIdempotente();
    await cargar();
    final i = _todas.indexWhere((x) => x.idOperacion == id);
    if (i < 0) return false;
    final o = _todas[i];
    if (!(o.estado == EstadoOp.pendiente || o.estado == EstadoOp.confirmando || o.estado == EstadoOp.enviando)) return false;
    if (_registrosEnvio.contains(o.idRegistro)) return false;
    final marca = '${identityHashCode(this)}-${_secuencia++}';
    o
      ..estado = EstadoOp.enviando
      ..reserva = marca
      ..enviandoDesde = ahora()
      ..ultimoEnvio = ahora()
      ..primerEnvio ??= ahora();
    _toca(o);
    await _persistir();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await cargar();
    final vig = _todas.firstWhere((x) => x.idOperacion == id, orElse: () => o);
    if (vig.reserva != marca || vig.estado != EstadoOp.enviando) return false; // otro ejecutor la tomó
    _registrosEnvio.add(o.idRegistro);
    Map<String, dynamic>? r;
    String error = '';
    try {
      r = await enviar({...o.cuerpo, 'idOperacion': o.idOperacion});
    } on ApiException catch (e) {
      r = {'ok': false, 'code': e.code, 'message': e.message};
      if (!(e.code.startsWith('HTTP_4') && e.code != 'HTTP_408' && e.code != 'HTTP_429')) {
        r = null; // sin respuesta del backend (red, 5xx, página en lugar de datos)
        error = e.message;
      }
    } catch (e) {
      error = '$e';
    } finally {
      _registrosEnvio.remove(o.idRegistro);
    }
    final cur = _todas.firstWhere((x) => x.idOperacion == id, orElse: () => o);
    cur.intentos++;
    cur.enviandoDesde = null;
    final tipo = clasificarRespuesta(r);
    final resp = r ?? const <String, dynamic>{};
    final sinCerteza = sinCertezaDeEscritura(r);
    var confirmo = false;
    // v1.9.1 · Si hubo una duda anterior y el servidor ahora RECHAZA, el rechazo puede ser consecuencia de la propia
    // escritura previa (p. ej. CONFLICTO sobre lo que esta operación acababa de escribir): se verifica antes de rechazar.
    final rechazoEnDuda = tipo == ResultadoEnvio.rechazada && cur.dudosa && (cur.dudosaSinId || !idem);
    switch (tipo) {
      case ResultadoEnvio.confirmada:
      case ResultadoEnvio.confirmadaConAlerta:
        cur
          ..estado = EstadoOp.confirmada
          ..confirmada = ahora()
          ..conAlerta = tipo == ResultadoEnvio.confirmadaConAlerta
          ..duplicado = resp['duplicado'] == true
          ..idServidor = '${resp['idOperacion'] ?? cur.idServidor}'
          ..codigoRespuesta = '${resp['code'] ?? ''}'
          ..mensaje = '${resp['message'] ?? ''}'
          ..estadoQc = '${resp['estado'] ?? ''}'
          ..filaApp = resp['filaApp'] is Map ? Map<String, dynamic>.from(resp['filaApp'] as Map) : null;
        confirmo = true;
      case ResultadoEnvio.interrumpida:
        cur
          ..estado = EstadoOp.interrumpida
          ..idServidor = '${resp['idOperacion'] ?? cur.idServidor}'
          ..codigoRespuesta = '${resp['code'] ?? ''}'
          ..mensaje = '${resp['message'] ?? ''}';
      case ResultadoEnvio.rechazada when rechazoEnDuda:
        cur
          ..estado = EstadoOp.confirmando
          ..rechazoDudoso = true
          ..codigoRespuesta = '${resp['code'] ?? ''}'
          ..mensaje = 'El servidor respondió: ${resp['message'] ?? resp['code'] ?? ''}. Antes de darla por no registrada se verifica '
              'que no sea consecuencia de un envío anterior sin respuesta.'
          ..proximoIntento = ahora();
      case ResultadoEnvio.rechazada:
        cur
          ..estado = EstadoOp.rechazada
          ..codigoRespuesta = '${resp['code'] ?? ''}'
          ..mensaje = '${resp['message'] ?? ''}';
      case ResultadoEnvio.reintentar when sinCerteza && !idem:
        // Backend que NO reconoce el idOperacion y no sabemos si escribió: NO se reenvía; se concilia con el HISTORIAL.
        cur
          ..estado = EstadoOp.confirmando
          ..dudosa = true
          ..dudosaSinId = true
          ..codigoRespuesta = 'SIN_RESPUESTA'
          ..mensaje = 'Sin respuesta del servidor${error.isEmpty ? '' : ' ($error)'}. Se verifica en el HISTORIAL si quedó registrada; '
              'no se reenvía hasta saberlo.'
          ..proximoIntento = ahora().add(_esperaVerificacion);
      case ResultadoEnvio.reintentar:
        if (sinCerteza) cur.dudosa = true; // backend idempotente: reintento seguro, pero la duda queda anotada (por si cambia de versión)
        cur
          ..estado = EstadoOp.pendiente
          ..codigoRespuesta = '${r == null ? 'SIN_RESPUESTA' : resp['code'] ?? ''}'
          ..mensaje = r != null ? '${resp['message'] ?? ''}' : (error.isEmpty ? 'Sin respuesta del servidor' : error)
          ..proximoIntento = ahora().add(esperaTrasIntento(cur.intentos));
    }
    // Una respuesta confirmada o definitiva cierra cualquier duda anterior.
    if (confirmo || cur.estado == EstadoOp.rechazada || cur.estado == EstadoOp.interrumpida) {
      cur
        ..dudosa = false
        ..dudosaSinId = false
        ..rechazoDudoso = false;
    }
    _toca(cur);
    await _persistir();
    if (confirmo) {
      await _confirmar(cur);
    } else if (cur.requiereAtencion && _avisadas.add(cur.idOperacion)) {
      alFallar?.call(cur);
    }
    return confirmo;
  }

  Future<void> _confirmar(OperacionLiberacion o) async {
    if (!_avisadas.add(o.idOperacion)) return;
    try {
      await alConfirmar?.call(o);
    } catch (_) {/* aplicar la fila o encolar fotos nunca deshace la confirmación */}
  }

  /// Operaciones confirmadas por OTRO ejecutor (tarea de Android) cuyas fotos aún no pasaron a la cola: se completan.
  Future<void> completarConfirmadas() async {
    await cargar();
    for (final o in _todas.where((o) => o.estado == EstadoOp.confirmada && !o.fotosEncoladas).toList()) {
      await _confirmar(o);
    }
  }

  Future<void> marcarFotosEncoladas(String id) async {
    await cargar();
    for (final o in _todas.where((o) => o.idOperacion == id)) {
      o.fotosEncoladas = true;
      _toca(o);
    }
    await _persistir();
  }

  /// Reintento manual. Seguro: mismo idOperacion y, si hubo duda, el envío pasa antes por la conciliación con el HISTORIAL.
  /// Una operación «pendiente de confirmación» solo se vuelve a verificar (no se reenvía antes de saber qué pasó).
  Future<void> reintentar(String id) async {
    await cargar();
    for (final o in _todas.where((o) => o.idOperacion == id && (o.estado == EstadoOp.rechazada || o.estado == EstadoOp.pendiente || o.estado == EstadoOp.confirmando))) {
      if (o.estado != EstadoOp.confirmando) o.estado = EstadoOp.pendiente;
      o.proximoIntento = null;
      _avisadas.remove(o.idOperacion);
      _toca(o);
    }
    await _persistir();
    await procesar(forzar: true);
  }

  /// Cierra una operación con resultado DEFINITIVO de «no registrada» (a pedido del inspector). Borra sus fotos del teléfono.
  /// v1.9.1 · NO descarta operaciones en cola, enviándose, pendientes de confirmación ni interrumpidas: devuelve false.
  /// Una interrumpida solo se cierra con [trasRecuperar] = true, cuando el inspector ya la completó (el servidor confirmó).
  Future<bool> descartar(String id, {bool borrarFotos = true, bool trasRecuperar = false}) async {
    await cargar();
    var hecho = false;
    for (final o in _todas.where((o) => o.idOperacion == id)) {
      final permitido = o.descartable || (trasRecuperar && o.estado == EstadoOp.interrumpida);
      if (!permitido) continue;
      if (borrarFotos) {
        for (final r in [...o.fotosLib, ...o.fotosObs]) {
          await borrar(r);
        }
      }
      o.estado = EstadoOp.resuelta;
      _toca(o);
      hecho = true;
    }
    if (hecho) await _persistir();
    return hecho;
  }

  @visibleForTesting
  List<OperacionLiberacion> get todasParaPruebas => _todas;
}
