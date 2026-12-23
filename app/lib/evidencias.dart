// v1.8 · EVIDENCIAS FOTOGRÁFICAS: cola persistente de envío (el registro se guarda primero; las fotos
// viajan después, en segundo plano, con reintentos y sin duplicados).
//
//  · Cada lote = fotos de UNA operación (idOperacion devuelto por el backend al registrar) y UN tipo
//    (LIBERACION u OBSERVACION). El backend decide el grupo de Telegram por el tipo: nunca se mezclan.
//  · Idempotencia: el backend no reenvía si esa operación y ese tipo ya tienen fotos (responde «duplicado»).
//  · Errores de red o de servicio → se reintenta con espera creciente (1, 2, 4… hasta 30 min).
//  · Errores definitivos (la operación no corresponde, foto inválida…) → quedan en ERROR, visibles en la
//    galería, para reintentar o descartar a mano. Nunca se borran fotos sin confirmarse el envío.
//  · v1.8.2 · La cola la procesan DOS ejecutores que comparten el mismo almacenamiento: la app abierta y una tarea
//    de Android WorkManager (sigue aunque la app se minimice o se cierre). Para no enviar dos veces, cada lote se
//    «reserva» (ENVIANDO, con hora) antes de enviarse; una reserva de más de 75 s se considera abandonada (la app se
//    cerró a mitad) y se retoma. Además, el backend nunca reenvía una operación ya indexada («duplicado»).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const kMaxFotosRegistro = 5;
/// v1.8.4 · Envío más rápido: lado mayor 1600 px y ~700 KB por foto (antes 1920 px y ~1 MB). Telegram vuelve a
/// comprimir lo que recibe, así que la diferencia visible es mínima y la subida por datos móviles baja ~35-45 %.
const kLadoMayorFoto = 1600;
const kObjetivoBytesFoto = 700 * 1024;

/// Calidades JPEG que se prueban, de mayor a menor, hasta quedar cerca del objetivo. Se detiene en 60 para
/// no perder el detalle de superficies, rebabas o defectos (prioridad de Control de Calidad).
const kEscalaCalidad = [88, 82, 76, 70, 64, 60];

/// Siguiente calidad a probar, o null si [tamBytes] ya está dentro del objetivo (con 15 % de margen)
/// o si ya se llegó a la calidad mínima.
int? siguienteCalidad(int tamBytes, int calidad) {
  if (tamBytes <= kObjetivoBytesFoto * 1.15) return null;
  final i = kEscalaCalidad.indexOf(calidad);
  if (i < 0 || i == kEscalaCalidad.length - 1) return null;
  return kEscalaCalidad[i + 1];
}

/// ¿Los bytes son un JPEG? (FF D8 FF)
bool esJpeg(List<int> b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

const tipoLiberacion = 'LIBERACION', tipoObservacion = 'OBSERVACION';

/// Una reserva (ENVIANDO) más antigua que esto es de un ejecutor que se detuvo (app cerrada): se retoma.
const kReservaCaduca = Duration(seconds: 75); // un envío normal tarda segundos; si la app murió, se retoma pronto

class LoteEvidencia {
  final String idOperacion, idRegistro, tipo, codigo, ot;
  /// v1.8.2 · Inspector activo del teléfono que adjuntó las fotos (se informa en Telegram y en la página).
  final String subidoPor;
  /// v1.8.4 · Interruptor de Ajustes en el momento de guardar: enlace «📷 Foto» en el Excel para fotos de LIBERACIÓN.
  final bool enlaceExcel;
  /// v1.8.4 · Medición real: milisegundos desde GUARDAR hasta la confirmación del registro por el backend.
  final int? msGuardado;
  /// v1.8.4 · Milisegundos desde la confirmación del registro hasta que las fotos quedaron en la cola persistente.
  final int? msEncolado;
  final List<String> rutas;
  final DateTime creado;
  String estado; // PENDIENTE | ENVIANDO | ENVIADO | ERROR | DESCARTADO
  /// v1.8.4 · Marca única de quien reservó el envío (app o tarea de fondo); si otro ejecutor reservó después, cede.
  String reserva;
  int intentos;
  String ultimoError;
  DateTime? proximoIntento, enviado, enviandoDesde;
  /// v1.8.2 · Medición: primer inicio del envío y confirmación (respecto de [creado] = momento de GUARDAR).
  DateTime? inicioEnvio;
  int actualizado; // ms epoch del último cambio (para fusionar lo escrito por la app y por la tarea de fondo)

  LoteEvidencia({
    required this.idOperacion,
    required this.idRegistro,
    required this.tipo,
    required this.codigo,
    required this.ot,
    required this.rutas,
    this.subidoPor = '',
    this.enlaceExcel = false,
    this.msGuardado,
    this.msEncolado,
    DateTime? creado,
    this.estado = 'PENDIENTE',
    this.reserva = '',
    this.intentos = 0,
    this.ultimoError = '',
    this.proximoIntento,
    this.enviado,
    this.enviandoDesde,
    this.inicioEnvio,
    this.actualizado = 0,
  }) : creado = creado ?? DateTime.now();

  String get id => '$idOperacion|$tipo';
  /// Aún por enviar: en cola, o reservado por un ejecutor que lleva más de 3 min sin terminar (app cerrada a mitad).
  bool pendienteEn(DateTime ahora) =>
      estado == 'PENDIENTE' ||
      (estado == 'ENVIANDO' && (enviandoDesde == null || ahora.difference(enviandoDesde!) > kReservaCaduca));
  bool get pendiente => estado == 'PENDIENTE' || estado == 'ENVIANDO';
  bool get visible => estado != 'DESCARTADO';

  /// Segundos desde GUARDAR hasta el inicio del envío y hasta la confirmación de Telegram (null si aún no ocurre).
  double? get segundosHastaInicio => inicioEnvio == null ? null : inicioEnvio!.difference(creado).inMilliseconds / 1000;
  double? get segundosHastaConfirmacion => enviado == null ? null : enviado!.difference(creado).inMilliseconds / 1000;
  /// v1.8.4 · Segundos desde GUARDAR hasta que el backend confirmó el registro (antes de encolar las fotos).
  double? get segundosGuardado => msGuardado == null ? null : msGuardado! / 1000;
  double? get segundosEncolado => msEncolado == null ? null : msEncolado! / 1000;

  /// Estado para mostrar: PENDIENTE, ENVIANDO, ENVIADA o ERROR.
  String get etiqueta => switch (estado) { 'ENVIADO' => 'ENVIADA', 'ENVIANDO' => 'ENVIANDO', 'ERROR' => 'ERROR', _ => 'PENDIENTE' };

  Map<String, dynamic> toJson() => {
        'idOperacion': idOperacion, 'idRegistro': idRegistro, 'tipo': tipo, 'codigo': codigo, 'ot': ot, 'rutas': rutas, 'subidoPor': subidoPor, 'enlaceExcel': enlaceExcel, 'msGuardado': msGuardado, 'msEncolado': msEncolado,
        'creado': creado.toIso8601String(), 'estado': estado, 'reserva': reserva, 'intentos': intentos, 'ultimoError': ultimoError,
        'proximoIntento': proximoIntento?.toIso8601String(), 'enviado': enviado?.toIso8601String(),
        'enviandoDesde': enviandoDesde?.toIso8601String(), 'inicioEnvio': inicioEnvio?.toIso8601String(), 'actualizado': actualizado,
      };

  factory LoteEvidencia.fromJson(Map<String, dynamic> j) => LoteEvidencia(
        idOperacion: '${j['idOperacion']}', idRegistro: '${j['idRegistro']}', tipo: '${j['tipo']}',
        codigo: '${j['codigo'] ?? ''}', ot: '${j['ot'] ?? ''}',
        rutas: (j['rutas'] as List? ?? const []).map((e) => '$e').toList(),
        subidoPor: '${j['subidoPor'] ?? ''}',
        enlaceExcel: j['enlaceExcel'] == true,
        msGuardado: (j['msGuardado'] as num?)?.toInt(),
        msEncolado: (j['msEncolado'] as num?)?.toInt(),
        creado: DateTime.tryParse('${j['creado']}'), estado: '${j['estado'] ?? 'PENDIENTE'}', reserva: '${j['reserva'] ?? ''}',
        intentos: (j['intentos'] as num?)?.toInt() ?? 0, ultimoError: '${j['ultimoError'] ?? ''}',
        proximoIntento: DateTime.tryParse('${j['proximoIntento']}'), enviado: DateTime.tryParse('${j['enviado']}'),
        enviandoDesde: DateTime.tryParse('${j['enviandoDesde']}'), inicioEnvio: DateTime.tryParse('${j['inicioEnvio']}'), actualizado: (j['actualizado'] as num?)?.toInt() ?? 0,
      );
}

/// Envía un lote: devuelve el JSON del backend (ok, code, message…) o lanza excepción si no hubo respuesta.
typedef SubidorEvidencias = Future<Map<String, dynamic>> Function(LoteEvidencia lote, List<String> fotosBase64);

class ColaEvidencias extends ChangeNotifier {
  final SubidorEvidencias subir;
  final Future<List<int>> Function(String ruta) leer;
  final Future<void> Function(String ruta) borrar;
  final Future<void> Function(String json) guardarEstado;
  final Future<String?> Function() cargarEstado;
  final DateTime Function() ahora;

  ColaEvidencias({
    required this.subir,
    required this.leer,
    required this.borrar,
    required this.guardarEstado,
    required this.cargarEstado,
    DateTime Function()? reloj,
  }) : ahora = reloj ?? DateTime.now;

  /// Cola real: estado en SharedPreferences, fotos en la carpeta privada de la app.
  factory ColaEvidencias.dispositivo(SubidorEvidencias subir) => ColaEvidencias(
        subir: subir,
        leer: (r) => File(r).readAsBytes(),
        borrar: (r) async {
          try {
            await File(r).delete();
          } catch (_) {/* ya no existe */}
        },
        guardarEstado: (j) async => (await SharedPreferences.getInstance()).setString(_clave, j),
        cargarEstado: () async {
          final p = await SharedPreferences.getInstance();
          await p.reload(); // otro ejecutor (app o tarea de fondo) pudo escribir: se lee siempre lo último
          return p.getString(_clave);
        },
      );

  static const _clave = 'cola_evidencias_v1';

  /// Códigos del backend que no se resuelven reintentando (requieren revisión).
  static const codigosDefinitivos = {
    'TIPO_INVALIDO', 'ID_OPERACION_INVALIDO', 'FOTOS_INVALIDAS', 'FOTO_INVALIDA', 'FOTO_MUY_GRANDE', 'FOTO_NO_JPG',
    'OPERACION_NO_ENCONTRADA', 'OPERACION_NO_CONFIRMADA', 'REGISTRO_NO_CORRESPONDE', 'TIPO_NO_CORRESPONDE', 'CLAVE_INVALIDA',
  };

  List<LoteEvidencia> _todos = [];
  int _secuencia = 0;
  bool _procesando = false;
  /// Lotes confirmados por Telegram en la última pasada (para el aviso «Fotografías enviadas»).
  List<LoteEvidencia> ultimosEnviados = [];

  List<LoteEvidencia> get lotes => _todos.where((l) => l.visible).toList();
  bool get procesando => _procesando;
  int get pendientes => lotes.where((l) => l.pendiente).length;
  int get conError => lotes.where((l) => l.estado == 'ERROR').length;
  int get fotosPendientes => lotes.where((l) => l.pendiente).fold(0, (a, l) => a + l.rutas.length);

  Future<List<LoteEvidencia>> _leerAlmacen() async {
    try {
      final t = await cargarEstado();
      if (t == null || t.isEmpty) return [];
      return (jsonDecode(t) as List).map((e) => LoteEvidencia.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return [];
    }
  }

  /// Une dos versiones por lote: gana la modificada más recientemente (nunca se pierde lo que hizo el otro ejecutor).
  List<LoteEvidencia> _fusionar(List<LoteEvidencia> a, List<LoteEvidencia> b) {
    final m = <String, LoteEvidencia>{};
    for (final l in [...a, ...b]) {
      final x = m[l.id];
      if (x == null || l.actualizado >= x.actualizado) m[l.id] = l;
    }
    return m.values.toList()..sort((x, y) => x.creado.compareTo(y.creado));
  }

  void _toca(LoteEvidencia l) {
    final t = ahora().millisecondsSinceEpoch;
    l.actualizado = t > l.actualizado ? t : l.actualizado + 1;
  }

  /// Lee el almacenamiento (lo último de la app y de la tarea de fondo) y lo une con lo que hay en memoria.
  Future<void> cargar() async {
    // v1.8.4 · Se lee el almacén ANTES de tomar la lista en memoria: antes, `_fusionar(_todos, await …)` tomaba `_todos`
    // previo al await y podía descartar un cambio hecho mientras tanto por otro envío simultáneo.
    final alm = await _leerAlmacen();
    _todos = _fusionar(_todos, alm);
    // Los enviados se muestran 7 días; luego salen de la lista (las fotos ya están en Telegram).
    final limite = ahora().subtract(const Duration(days: 7));
    _todos.removeWhere((l) => (l.estado == 'ENVIADO' || l.estado == 'DESCARTADO') && (l.enviado ?? l.creado).isBefore(limite));
    notifyListeners();
  }

  Future<void> _persistir() async {
    final alm = await _leerAlmacen();
    _todos = _fusionar(alm, _todos);
    await guardarEstado(jsonEncode(_todos.map((l) => l.toJson()).toList()));
    notifyListeners();
  }

  /// Agrega un lote (si ya existe uno con la misma operación y tipo, no se duplica).
  Future<void> encolar(LoteEvidencia l) async {
    await cargar();
    if (l.rutas.isEmpty || _todos.any((x) => x.id == l.id)) return;
    _toca(l);
    _todos.add(l);
    await _persistir();
  }

  Duration esperaTrasIntento(int intentos) {
    final m = 1 << (intentos - 1).clamp(0, 5).toInt(); // 1, 2, 4, 8, 16, 32 → tope 30
    return Duration(minutes: m > 30 ? 30 : m);
  }

  /// v1.8.4 · Lotes que se envían a la vez (p. ej. liberación y observación de la misma operación, que van a grupos
  /// distintos). Antes se enviaban uno tras otro y el segundo esperaba al primero.
  static const kEnviosSimultaneos = 2;

  /// Envía los lotes pendientes cuyo próximo intento ya llegó (hasta [kEnviosSimultaneos] a la vez). [forzar] ignora
  /// la espera. Cada lote se reserva (ENVIANDO) antes de enviarse, para que la app y la tarea de fondo no lo envíen a la vez.
  Future<int> procesar({bool forzar = false}) async {
    if (_procesando) return 0;
    _procesando = true;
    ultimosEnviados = [];
    notifyListeners();
    var enviados = 0;
    try {
      await cargar();
      final cola = _todos.map((l) => l.id).toList();
      Future<void> trabajador() async {
        while (cola.isNotEmpty) {
          final id = cola.removeAt(0);
          if (await _enviarLote(id, forzar)) enviados++;
        }
      }
      await Future.wait([for (var i = 0; i < kEnviosSimultaneos; i++) trabajador()]);
    } finally {
      _procesando = false;
      notifyListeners();
    }
    return enviados;
  }

  /// Reserva y envía un lote. Devuelve true si quedó ENVIADO con la confirmación del backend.
  Future<bool> _enviarLote(String id, bool forzar) async {
    await cargar(); // lo último: otro ejecutor pudo enviarlo o reservarlo
    final i = _todos.indexWhere((x) => x.id == id);
    if (i < 0) return false;
    final l = _todos[i];
    if (!l.pendienteEn(ahora())) return false;
    if (!forzar && l.proximoIntento != null && l.proximoIntento!.isAfter(ahora())) return false;
    final marca = '${identityHashCode(this)}-${_secuencia++}';
    l
      ..estado = 'ENVIANDO'
      ..reserva = marca
      ..enviandoDesde = ahora()
      ..inicioEnvio ??= ahora();
    _toca(l);
    await _persistir();
    // Comprobación de la reserva: si otro ejecutor (la tarea de fondo o la app) reservó el mismo lote al mismo
    // tiempo, el último en escribir conserva la reserva y este cede. El backend, además, nunca reenvía a Telegram
    // una operación + tipo ya recibida (idempotencia), así que incluso un empate no duplica fotos.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await cargar();
    final vig = _todos.firstWhere((x) => x.id == id, orElse: () => l);
    if (vig.reserva != marca || vig.estado != 'ENVIANDO') return false;
    final rutas = List<String>.of(l.rutas);
    Map<String, dynamic>? r;
    String error = '';
    try {
      final fotos = <String>[];
      for (final ruta in rutas) {
        fotos.add(base64Encode(await leer(ruta)));
      }
      r = await subir(l, fotos);
    } catch (e) {
      error = '$e';
    }
    // Con dos envíos simultáneos, el otro pudo recargar la cola mientras se esperaba la respuesta: los cambios se
    // aplican SIEMPRE sobre el objeto vigente del lote (nunca sobre una copia que ya no está en la cola).
    final cur = _todos.firstWhere((x) => x.id == id, orElse: () => l);
    cur.intentos++;
    cur.enviandoDesde = null;
    var ok = false;
    if (r != null && r['ok'] == true) {
      // «Enviada» SOLO con la confirmación del backend, que responde ok cuando Telegram aceptó las fotos.
      cur.estado = 'ENVIADO';
      cur.enviado = ahora();
      cur.inicioEnvio ??= l.inicioEnvio;
      cur.ultimoError = r['duplicado'] == true ? 'Ya estaba enviado (sin duplicar)' : '';
      ultimosEnviados.add(cur);
      ok = true;
    } else {
      final code = '${r?['code'] ?? ''}';
      cur.ultimoError = r != null ? '${r['message'] ?? code}' : error;
      if (codigosDefinitivos.contains(code)) {
        cur.estado = 'ERROR';
      } else {
        cur.estado = 'PENDIENTE';
        cur.proximoIntento = ahora().add(esperaTrasIntento(cur.intentos));
      }
    }
    _toca(cur);
    await _persistir();
    if (ok) {
      for (final ruta in rutas) {
        await borrar(ruta);   // solo después de guardar ENVIADA: nunca se borra una foto sin confirmación registrada
      }
    }
    return ok;
  }

  /// Vuelve a intentar un lote (también uno en ERROR), sin esperar.
  Future<void> reintentar(String id) async {
    await cargar();
    for (final l in _todos) {
      if (l.id == id && (l.estado == 'ERROR' || l.estado == 'PENDIENTE')) {
        l.estado = 'PENDIENTE';
        l.proximoIntento = null;
        _toca(l);
      }
    }
    await _persistir();
    await procesar(forzar: true);
  }

  /// Descarta un lote no enviado (borra sus fotos del teléfono). Solo a pedido del usuario.
  Future<void> descartar(String id) async {
    await cargar();
    for (final x in _todos.where((x) => x.id == id && x.estado != 'ENVIADO' && x.estado != 'ENVIANDO')) {
      for (final r in x.rutas) {
        await borrar(r);
      }
      x.estado = 'DESCARTADO';
      _toca(x);
    }
    await _persistir();
  }
}
