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
const kObjetivoBytesFoto = 1024 * 1024; // ~1 MB por fotografía

/// Calidades JPEG que se prueban, de mayor a menor, hasta quedar cerca de 1 MB. Se detiene en 60 para
/// no perder el detalle de superficies, rebabas o defectos (prioridad de Control de Calidad).
const kEscalaCalidad = [90, 84, 78, 72, 66, 60];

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
  final List<String> rutas;
  final DateTime creado;
  String estado; // PENDIENTE | ENVIANDO | ENVIADO | ERROR | DESCARTADO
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
    DateTime? creado,
    this.estado = 'PENDIENTE',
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

  /// Estado para mostrar: PENDIENTE, ENVIANDO, ENVIADA o ERROR.
  String get etiqueta => switch (estado) { 'ENVIADO' => 'ENVIADA', 'ENVIANDO' => 'ENVIANDO', 'ERROR' => 'ERROR', _ => 'PENDIENTE' };

  Map<String, dynamic> toJson() => {
        'idOperacion': idOperacion, 'idRegistro': idRegistro, 'tipo': tipo, 'codigo': codigo, 'ot': ot, 'rutas': rutas, 'subidoPor': subidoPor,
        'creado': creado.toIso8601String(), 'estado': estado, 'intentos': intentos, 'ultimoError': ultimoError,
        'proximoIntento': proximoIntento?.toIso8601String(), 'enviado': enviado?.toIso8601String(),
        'enviandoDesde': enviandoDesde?.toIso8601String(), 'inicioEnvio': inicioEnvio?.toIso8601String(), 'actualizado': actualizado,
      };

  factory LoteEvidencia.fromJson(Map<String, dynamic> j) => LoteEvidencia(
        idOperacion: '${j['idOperacion']}', idRegistro: '${j['idRegistro']}', tipo: '${j['tipo']}',
        codigo: '${j['codigo'] ?? ''}', ot: '${j['ot'] ?? ''}',
        rutas: (j['rutas'] as List? ?? const []).map((e) => '$e').toList(),
        subidoPor: '${j['subidoPor'] ?? ''}',
        creado: DateTime.tryParse('${j['creado']}'), estado: '${j['estado'] ?? 'PENDIENTE'}',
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
    _todos = _fusionar(_todos, await _leerAlmacen());
    // Los enviados se muestran 7 días; luego salen de la lista (las fotos ya están en Telegram).
    final limite = ahora().subtract(const Duration(days: 7));
    _todos.removeWhere((l) => (l.estado == 'ENVIADO' || l.estado == 'DESCARTADO') && (l.enviado ?? l.creado).isBefore(limite));
    notifyListeners();
  }

  Future<void> _persistir() async {
    _todos = _fusionar(await _leerAlmacen(), _todos);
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

  /// Envía, en orden, los lotes pendientes cuyo próximo intento ya llegó. [forzar] ignora la espera.
  /// Cada lote se reserva (ENVIANDO) antes de enviarse, para que la app y la tarea de fondo no lo envíen a la vez.
  Future<int> procesar({bool forzar = false}) async {
    if (_procesando) return 0;
    _procesando = true;
    ultimosEnviados = [];
    notifyListeners();
    var enviados = 0;
    try {
      await cargar();
      for (final id in _todos.map((l) => l.id).toList()) {
        await cargar(); // lo último: otro ejecutor pudo enviarlo o reservarlo
        final l = _todos.firstWhere((x) => x.id == id);
        if (!l.pendienteEn(ahora())) continue;
        if (!forzar && l.proximoIntento != null && l.proximoIntento!.isAfter(ahora())) continue;
        l
          ..estado = 'ENVIANDO'
          ..enviandoDesde = ahora()
          ..inicioEnvio ??= ahora();
        _toca(l);
        await _persistir();
        Map<String, dynamic>? r;
        String error = '';
        try {
          final fotos = <String>[];
          for (final ruta in l.rutas) {
            fotos.add(base64Encode(await leer(ruta)));
          }
          r = await subir(l, fotos);
        } catch (e) {
          error = '$e';
        }
        l.intentos++;
        l.enviandoDesde = null;
        if (r != null && r['ok'] == true) {
          // «Enviada» SOLO con la confirmación del backend, que responde ok cuando Telegram aceptó las fotos.
          l.estado = 'ENVIADO';
          l.enviado = ahora();
          l.ultimoError = r['duplicado'] == true ? 'Ya estaba enviado (sin duplicar)' : '';
          for (final ruta in l.rutas) {
            await borrar(ruta);
          }
          enviados++;
          ultimosEnviados.add(l);
        } else {
          final code = '${r?['code'] ?? ''}';
          l.ultimoError = r != null ? '${r['message'] ?? code}' : error;
          if (codigosDefinitivos.contains(code)) {
            l.estado = 'ERROR';
          } else {
            l.estado = 'PENDIENTE';
            l.proximoIntento = ahora().add(esperaTrasIntento(l.intentos));
          }
        }
        _toca(l);
        await _persistir();
      }
    } finally {
      _procesando = false;
      notifyListeners();
    }
    return enviados;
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
