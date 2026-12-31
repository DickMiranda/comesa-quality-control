import 'dart:convert';
import 'dart:io' show HttpClient;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' show IOClient;
import 'package:shared_preferences/shared_preferences.dart';

import 'cambios_pcp.dart';
import 'constantes.dart' show kAppVersion;
import 'models.dart';

/// Configuración de conexión. Se puede compilar con:
///   flutter build apk --dart-define=BACKEND_URL=... --dart-define=APP_KEY=...
/// y también editar desde la pantalla Ajustes. No contiene credenciales de Google:
/// las credenciales viven en el backend (Apps Script).
class AppConfig {
  static const _defUrl = String.fromEnvironment('BACKEND_URL');
  static const _defKey = String.fromEnvironment('APP_KEY');

  String url = _defUrl;
  String key = _defKey;
  /// v1.6: identificador ALEATORIO de esta instalación (sin datos personales) para saber qué versión
  /// de COMESA QC usa cada teléfono durante la actualización coordinada.
  String instalacion = '';

  bool get configurado => url.startsWith('https://') && key.isNotEmpty;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    url = p.getString('backend_url') ?? _defUrl;
    key = claveVigente(guardada: p.getString('app_key'), compilada: _defKey, ultimaCompilada: p.getString('app_key_compilada'));
    if (_defKey.isNotEmpty && p.getString('app_key_compilada') != _defKey) {
      if (p.containsKey('app_key')) await p.setString('app_key', key);
      await p.setString('app_key_compilada', _defKey);
    }
    instalacion = p.getString('instalacion_id') ?? '';
    if (instalacion.isEmpty) {
      final r = Random.secure();
      instalacion = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await p.setString('instalacion_id', instalacion);
    }
  }

  /// v1.9.1 · Cambio de clave: al instalar un APK compilado con una clave distinta, manda la del APK aunque el teléfono
  /// tuviera otra guardada (si no, seguiría usando la anterior y dejaría de funcionar al revocarla).
  static String claveVigente({String? guardada, required String compilada, String? ultimaCompilada}) {
    if (guardada == null || guardada.isEmpty) return compilada;
    return compilada.isNotEmpty && compilada != ultimaCompilada ? compilada : guardada;
  }

  Future<void> save(String newUrl, String newKey) async {
    final p = await SharedPreferences.getInstance();
    url = newUrl.trim();
    key = newKey.trim();
    await p.setString('backend_url', url);
    await p.setString('app_key', key);
  }
}

class ApiException implements Exception {
  final String code;
  final String message;
  ApiException(this.code, this.message);
  @override
  String toString() => message;
}

dynamic _decode(String s) => jsonDecode(s);

class ApiClient {
  final AppConfig cfg;
  ApiClient(this.cfg);

  static const _timeout = Duration(seconds: 45);

  /// Cliente de la sincronización (se cierra para cancelarla).
  /// v1.5.1: se REUTILIZA entre consultas para no repetir la conexión segura (TLS) con
  /// script.google.com y script.googleusercontent.com cada 60 s. Conexiones inactivas > 90 s
  /// se cierran solas. Ante cualquier error o cancelación se descarta y la próxima consulta
  /// abre uno nuevo. Las liberaciones siguen usando su propio cliente (sin cambios).
  http.Client? _clienteSync;
  static const idleSync = Duration(seconds: 90);

  http.Client _clienteParaSync() => _clienteSync ??= IOClient(HttpClient()..idleTimeout = idleSync);

  /// Cancela la sincronización en curso (al pasar a segundo plano). No afecta liberaciones.
  void cancelarSincronizacion() {
    _clienteSync?.close();
    _clienteSync = null;
  }

  /// v1.7: con backend 1.7.0 o posterior las lecturas viajan por POST (la clave no va en la URL,
  /// que puede quedar en registros de red). Con un backend anterior se usa GET, como siempre.
  bool postLecturas = false;

  void _notarVersion(Map<String, dynamic> j) {
    final v = '${j['version'] ?? j['backend'] ?? ''}';
    if (v.isNotEmpty) postLecturas = versionAlMenos(v, '1.7.0');
  }

  Future<Map<String, dynamic>> _get(Map<String, String> params, {http.Client? cliente}) async {
    if (!cfg.configurado) {
      throw ApiException('SIN_CONFIG', 'Configure la URL del backend en Ajustes.');
    }
    if (postLecturas) {
      final j = await _post(params, cliente: cliente);
      if (j['ok'] != true && j['code'] == 'ACCION_DESCONOCIDA') {
        postLecturas = false; // el backend volvió a una versión anterior: se sigue por GET
      } else {
        _notarVersion(j);
        return j;
      }
    }
    final uri = Uri.parse(cfg.url).replace(queryParameters: {...params, 'key': cfg.key, 'app': kAppVersion, 'ins': cfg.instalacion});
    final c = cliente ?? http.Client();
    try {
      final resp = await c.get(uri).timeout(_timeout);
      final j = await _parse(resp);
      _notarVersion(j);
      return j;
    } finally {
      if (cliente == null) c.close();
    }
  }

  /// Consulta incremental (backend v1.3.0+): envía la versión que ya se tiene y recibe solo los cambios.
  /// Si el backend desplegado aún no la conoce, usa la consulta completa clásica.
  ///
  /// v1.9.0 · [hashes] = huellas {clave: h} de las filas que el teléfono YA tiene. Si la instantánea del servidor expiró
  /// (6 h), el backend calcula el delta con ellas en vez de reenviar las ~3 300 filas. Solo viajan por POST.
  Future<Map<String, dynamic>> getCambios(String? base, {bool fresco = false, bool rapido = false, Map<String, String>? hashes}) async {
    final c = _clienteParaSync();
    try {
      final Map<String, dynamic> j;
      if (hashes != null && hashes.isNotEmpty && cfg.configurado) {   // POST: backend 1.7+ (producción: 1.8.3+)
        j = await _post({'action': 'cambios', 'base': base ?? '', if (fresco) 'fresco': '1', if (rapido) 'rapido': '1', 'hashes': hashes}, cliente: c);
        _notarVersion(j);
      } else {
        j = await _get({'action': 'cambios', 'base': base ?? '', if (fresco) 'fresco': '1', if (rapido) 'rapido': '1'}, cliente: c);
      }
      if (j['ok'] != true && j['code'] == 'ACCION_DESCONOCIDA') {
        return await _get({'action': 'data'}, cliente: c);
      }
      return j;
    } catch (_) {
      // Conexión dudosa: no se reutiliza.
      if (identical(_clienteSync, c)) _clienteSync = null;
      c.close();
      rethrow;
    }
  }

  /// Apps Script responde a POST con una redirección 302; el resultado se lee con GET.
  Future<Map<String, dynamic>> _post(Map<String, dynamic> body, {http.Client? cliente, Duration timeout = _timeout}) async {
    if (!cfg.configurado) {
      throw ApiException('SIN_CONFIG', 'Configure la URL del backend en Ajustes.');
    }
    final client = cliente ?? http.Client();
    try {
      final req = http.Request('POST', Uri.parse(cfg.url))
        ..followRedirects = false
        ..headers['Content-Type'] = 'text/plain; charset=utf-8'
        ..body = jsonEncode({...body, 'key': cfg.key, 'app': kAppVersion, 'ins': cfg.instalacion});
      var resp = await http.Response.fromStream(await client.send(req).timeout(timeout));
      if (resp.statusCode >= 300 && resp.statusCode < 400) {
        final loc = resp.headers['location'];
        if (loc == null) throw ApiException('RED', 'Respuesta de redirección sin destino.');
        resp = await client.get(Uri.parse(loc)).timeout(timeout);
      }
      return _parse(resp);
    } finally {
      if (cliente == null) client.close();
    }
  }

  Future<Map<String, dynamic>> _parse(http.Response resp) async {
    if (resp.statusCode != 200) {
      throw ApiException('HTTP_${resp.statusCode}',
          'El servidor respondió ${resp.statusCode}. Verifique la URL del backend.');
    }
    final text = utf8.decode(resp.bodyBytes);
    if (!text.trimLeft().startsWith('{')) {
      throw ApiException('RESPUESTA_INVALIDA',
          'El backend no devolvió datos. ¿La implementación está publicada para "Cualquier usuario"?');
    }
    final j = text.length > 50000 ? await compute(_decode, text) : _decode(text);
    return Map<String, dynamic>.from(j as Map);
  }

  void _check(Map<String, dynamic> j) {
    if (j['ok'] != true) {
      throw ApiException('${j['code'] ?? 'ERROR'}', '${j['message'] ?? 'Error desconocido'}');
    }
  }

  /// Devuelve los datos y el JSON crudo (para la caché sin conexión).
  Future<(SheetData, String)> getData() async {
    final j = await _get({'action': 'data'});
    _check(j);
    return (SheetData.fromJson(j), jsonEncode(j));
  }

  Future<List<HistItem>> getHistorial({int limit = 300}) async {
    final j = await _get({'action': 'historial', 'limit': '$limit'});
    _check(j);
    return (j['items'] as List)
        .map((e) => HistItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// v1.9.0 · Cuerpo de la petición «liberar» (lo usan el envío directo y la cola asíncrona).
  static Map<String, dynamic> cuerpoLiberar({
    required Solicitud s,
    required SheetData d,
    required double cantLiberada,
    required double cantObservada,
    required String fecha,
    required String hora,
    required String inspector,
    required String observacion,
    String? recuperaOperacion,
    String? idOperacion,
  }) {
    final pcp = mapaPcp(d, s);
    return {
      'action': 'liberar',
      'id': s.id,
      'huella': s.huella,
      'fila': s.fila,
      'cantLiberada': cantLiberada,
      'cantObservada': cantObservada,
      'fecha': fecha,
      'hora': hora,
      'inspector': inspector,
      'observacion': observacion,
      'previo': {'lib': d.val(s, 'CANT_LIB'), 'obs': d.val(s, 'CANT_OBS')},
      // v1.6 · Etapa 2: lo que el inspector verificó (el backend lo compara dentro de su bloqueo).
      'pcp': pcp.$1,
      'pcpOrden': pcp.$2,
      // v1.6 · Solo cuando el inspector decide completar una operación interrumpida (nunca automático).
      if (recuperaOperacion != null) 'recuperaOperacion': recuperaOperacion,
      // v1.9.0 · ID generado en el teléfono: el backend no repite una operación ya registrada con ese ID.
      if (idOperacion != null) 'idOperacion': idOperacion,
    };
  }

  /// v1.9.0 · Envío de la cola asíncrona: devuelve el JSON del backend tal cual (la cola lo clasifica).
  Future<Map<String, dynamic>> enviarLiberacion(Map<String, dynamic> cuerpo) =>
      _post(cuerpo, timeout: const Duration(seconds: 60));

  Future<LiberacionResult> liberar({
    required Solicitud s,
    required SheetData d,
    required double cantLiberada,
    required double cantObservada,
    required String fecha,
    required String hora,
    required String inspector,
    required String observacion,
    String? recuperaOperacion,
    String? idOperacion,
  }) async {
    final j = await _post(cuerpoLiberar(
        s: s, d: d, cantLiberada: cantLiberada, cantObservada: cantObservada, fecha: fecha, hora: hora,
        inspector: inspector, observacion: observacion, recuperaOperacion: recuperaOperacion, idOperacion: idOperacion));
    return LiberacionResult.fromJson(j);
  }

  /// v1.4.0 · Dashboard gerencial: agregaciones de SOLO LECTURA calculadas en el backend.
  Future<Map<String, dynamic>> getDashboard(Map<String, String> filtros) async {
    final f = Map<String, String>.from(filtros)..removeWhere((k, v) => v.trim().isEmpty);
    final j = await _get({'action': 'dashboard', ...f});
    _check(j);
    return j;
  }

  Future<Map<String, dynamic>> getDiagnostico() async {
    final j = await _get({'action': 'diagnostico'});
    _check(j);
    return j;
  }

  /// Ping con tiempo de respuesta (ms).
  Future<(Map<String, dynamic>, int)> ping() async {
    final t = Stopwatch()..start();
    final j = await _get({'action': 'ping'});
    _check(j);
    return (j, t.elapsedMilliseconds);
  }

  /// v1.8 · Sube las fotografías (JPG en base64) de UNA operación ya registrada. El backend las envía al grupo
  /// de Telegram que corresponde al tipo y las indexa. Idempotente por idOperacion + tipo. Devuelve el JSON
  /// sin lanzar excepción (la cola decide si reintenta según el código).
  Future<Map<String, dynamic>> subirEvidencias({
    required String idOperacion,
    required String idRegistro,
    required String tipo,
    required List<String> fotosBase64,
    String subidoPor = '',
    bool enlaceExcel = false,
  }) =>
      _post({'action': 'subirEvidencias', 'idOperacion': idOperacion, 'id': idRegistro, 'tipo': tipo, 'fotos': fotosBase64, 'subidoPor': subidoPor,
              'enlaceExcel': enlaceExcel},
          timeout: const Duration(seconds: 150));

  /// v1.8 · Galería: índice de evidencias con filtros y paginación (sin imágenes).
  Future<Map<String, dynamic>> getEvidencias(Map<String, String> filtros) async {
    final f = Map<String, String>.from(filtros)..removeWhere((k, v) => v.trim().isEmpty);
    final j = await _post({'action': 'evidencias', ...f});
    _check(j);
    return j;
  }

  /// v1.8 · Una fotografía (miniatura o grande), recuperada de Telegram por el backend.
  Future<Uint8List> getFotoEvidencia(String idFoto, {bool mini = false}) async {
    final j = await _post({'action': 'fotoEvidencia', 'idFoto': idFoto, 'tam': mini ? 'mini' : 'grande'},
        timeout: const Duration(seconds: 60));
    _check(j);
    return base64Decode('${j['b64']}');
  }

  /// v1.9.3 · Agrega un inspector a la lista del equipo. Devuelve el nombre registrado (el existente si ya estaba) y la lista.
  Future<(String, List<String>)> agregarInspector(String nombre) async {
    final j = await _post({'action': 'agregarInspector', 'nombre': nombre});
    _check(j);
    return ('${j['nombre']}', (j['inspectores'] as List).map((e) => '$e').toList());
  }

  Future<List<String>> setInspectores(List<String> nombres) async {
    final j = await _post({'action': 'setInspectores', 'inspectores': nombres});
    _check(j);
    return (j['inspectores'] as List).map((e) => '$e').toList();
  }
}


/// v1.7 · ¿La versión [v] («1.7.0», «1.10.2») es igual o posterior a [minima]?
bool versionAlMenos(String v, String minima) {
  List<int> p(String x) => x.split('.').map((e) => int.tryParse(RegExp(r'\d+').stringMatch(e) ?? '') ?? 0).toList();
  final a = p(v), b = p(minima);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return true;
}
