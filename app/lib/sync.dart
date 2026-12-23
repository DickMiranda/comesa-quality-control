// Motor de sincronización de COMESA QC (Dart puro, probado con reloj simulado).
//
// Política de batería y red:
//  · Cada 60 s SOLO mientras la app está visible. En segundo plano no hay temporizadores ni
//    consultas: las novedades llegan por Firebase Cloud Messaging.
//  · Al volver a primer plano: sincronización inmediata.
//  · Nunca dos consultas a la vez: el botón, el temporizador y las notificaciones comparten la misma.
//  · Sin Internet: espera progresiva 5 s → 10 → 20 → 40 → 80 → 160 → 300 s (máximo).
//  · Consultas incrementales: se envía la versión que se tiene y el backend devuelve solo lo que cambió.
//  · Si una consulta falla se conservan los últimos datos válidos. Solo los problemas reales
//    (clave inválida, backend no configurado…) se muestran como error.

import 'dart:async';
import 'dart:io' show SocketException, HandshakeException, HttpException;

import 'api.dart' show ApiException;

enum EstadoConexion { inicial, enLinea, sinConexion, error }

enum TipoFallo { transitorio, critico, cancelado }

typedef Consulta = Future<Map<String, dynamic>> Function(String? base);

/// Códigos del backend que requieren intervención (no se resuelven reintentando).
const codigosCriticos = {
  'CLAVE_INVALIDA', 'NO_INSTALADO', 'SIN_CONFIG', 'HOJA_NO_ENCONTRADA', 'ENCABEZADOS_NO_ENCONTRADOS',
};

TipoFallo clasificarFallo(Object e, {required bool visible}) {
  if (e is ConsultaCancelada) return TipoFallo.cancelado;
  if (!visible) return TipoFallo.cancelado;                 // se cortó al pasar a segundo plano
  if (e is ApiException) {
    if (codigosCriticos.contains(e.code)) return TipoFallo.critico;
    if (e.code == 'HTTP_401' || e.code == 'HTTP_403' || e.code == 'HTTP_404') return TipoFallo.critico;
    return TipoFallo.transitorio;                           // HTTP 5xx/429/408, OCUPADO, RESPUESTA_INVALIDA…
  }
  if (e is SocketException || e is TimeoutException || e is HandshakeException || e is HttpException) {
    return TipoFallo.transitorio;
  }
  return TipoFallo.transitorio;                             // ClientException, JSON cortado, etc.
}

class ConsultaCancelada implements Exception {
  const ConsultaCancelada();
}

/// Aplica una respuesta del backend al último estado completo conocido.
/// Devuelve el nuevo estado y si cambiaron las filas.
(Map<String, dynamic>, bool) aplicarRespuesta(Map<String, dynamic>? actual, Map<String, dynamic> r) {
  // Respuesta completa (acción data, o cambios sin base válida)
  if (r['filas'] is List) {
    final nuevo = Map<String, dynamic>.from(r);
    nuevo['datosVersion'] = r['datosVersion'];
    return (nuevo, true);
  }
  if (actual == null) throw const FormatException('Respuesta incremental sin datos previos');
  final base = Map<String, dynamic>.from(actual);
  void copiar(String k) {
    if (r.containsKey(k)) base[k] = r[k];
  }

  for (final k in ['resumen', 'serverTime', 'modo', 'backend', 'hoja']) {
    copiar(k);
  }
  if (r['sinCambios'] == true) {
    base['datosVersion'] = r['datosVersion'] ?? actual['datosVersion'];
    return (base, false);
  }
  // Delta: debe partir exactamente de la versión que tenemos; si no, se pide la completa.
  if (r['base'] != actual['datosVersion']) {
    base['datosVersion'] = null;
    return (base, false);
  }
  String clave(Map f) => '${f['k'] ?? f['id'] ?? 'f${f['fila']}'}';
  final mapa = <String, Map<String, dynamic>>{};
  for (final f in (actual['filas'] as List? ?? const [])) {
    final m = Map<String, dynamic>.from(f as Map);
    mapa[clave(m)] = m;
  }
  for (final k in (r['eliminados'] as List? ?? const [])) {
    mapa.remove('$k');
  }
  for (final f in (r['cambios'] as List? ?? const [])) {
    final m = Map<String, dynamic>.from(f as Map);
    mapa[clave(m)] = m;
  }
  final filas = mapa.values.toList()..sort((a, b) => (a['fila'] as num).compareTo(b['fila'] as num));
  base['filas'] = filas;
  base['datosVersion'] = r['datosVersion'];
  return (base, true);
}

class SyncEngine {
  SyncEngine({
    required this.consultar,
    this.consultarFresco,
    this.consultarRapido,
    required this.alAplicar,
    this.cancelar,
    this.alCambiar,
    this.listo,
    this.alTerminar,
    this.intervalo = const Duration(seconds: 60),
    this.esperaInicial = const Duration(seconds: 5),
    this.esperaMaxima = const Duration(minutes: 5),
    DateTime Function()? reloj,
  }) : reloj = reloj ?? DateTime.now;

  final Consulta consultar;
  /// v1.8.4 · Consulta que lee el Excel en el momento (sin la respuesta «sin cambios» compartida entre teléfonos).
  /// Se usa para la verificación obligatoria antes de liberar.
  final Consulta? consultarFresco;
  /// v1.9.1 · Respuesta inmediata al abrir: la última lectura que hizo el servidor (segundos en vez de esperar el Excel).
  /// Es PRELIMINAR: se muestra con su hora y NO cuenta como sincronización; enseguida se hace la consulta normal.
  final Consulta? consultarRapido;
  static const rapidaTras = Duration(minutes: 2);
  /// Hora (servidor) de los datos preliminares en pantalla mientras se confirman; null si no hay.
  String? preliminarEn;
  /// true mientras se aplican datos preliminares (no se guarda como «confirmado»).
  bool aplicandoPreliminar = false;
  bool _pedidoFresco = false;
  /// Aplica los datos recibidos. v1.5.1: puede ser asíncrono (los datos se construyen fuera del
  /// hilo de la interfaz); la sincronización se da por confirmada SOLO cuando termina.
  final FutureOr<void> Function(Map<String, dynamic> raw, bool filasCambiaron) alAplicar;
  final void Function()? cancelar;
  final void Function()? alCambiar;

  /// v1.5.1: se espera antes de cada consulta (p. ej. a que termine de cargar la caché local),
  /// para que la primera consulta sea incremental y nunca se descarte la caché por adelantarse.
  final Future<void> Function()? listo;

  /// v1.5.1: resultado de cada consulta (no se llama si se canceló). Solo para medir.
  final void Function(bool ok, {bool completo, bool critico})? alTerminar;
  final Duration intervalo, esperaInicial, esperaMaxima;
  final DateTime Function() reloj;

  Map<String, dynamic>? raw;
  EstadoConexion estado = EstadoConexion.inicial;
  bool sincronizando = false;
  DateTime? ultimaOk;
  /// v1.6: hora en que EMPEZÓ la consulta que produjo [ultimaOk] (para exigir datos frescos).
  DateTime? inicioUltimaOk;
  DateTime? proximoIntento;
  /// v1.9.0 · Hora en que empezó la consulta EN CURSO (para saber si sus datos son anteriores a una liberación).
  DateTime? inicioEnCurso;
  String? errorCritico;
  String? ultimoFallo;
  int fallos = 0;
  int consultas = 0;
  int _respuestasInvalidas = 0;
  bool _visible = true;
  bool _detenido = false;
  bool _cancelada = false;
  Timer? _timer;
  Future<void>? _enCurso;

  bool get visible => _visible;

  Future<void>? _siguiente;

  /// Sincroniza ahora. Si ya hay una consulta en curso, devuelve esa misma (sin duplicar).
  ///
  /// v1.9.0 · [nueva]: exige una consulta que EMPIECE después de esta llamada. Si hay una en curso (que pudo empezar
  /// antes de una liberación y traer datos viejos), se espera a que termine y se hace UNA más; varias peticiones
  /// «nueva» simultáneas comparten esa misma consulta siguiente (nunca más de una en cola).
  Future<void> sincronizar({bool fresco = false, bool nueva = false}) {
    if (nueva && _enCurso != null) {
      if (fresco) _frescoSiguiente = true;
      return _siguiente ??= _enCurso!.catchError((_) {}).then((_) {
        _siguiente = null;
        final f = _frescoSiguiente;
        _frescoSiguiente = false;
        return sincronizar(fresco: f);
      });
    }
    if (fresco) _pedidoFresco = true;
    return _enCurso ??= _ejecutar().whenComplete(() => _enCurso = null);
  }

  bool _frescoSiguiente = false;

  void iniciar() => unawaited(sincronizar());

  /// La app pasó a primer plano (true) o a segundo plano (false).
  void setVisible(bool v) {
    if (v == _visible) return;
    _visible = v;
    if (!v) {
      _timer?.cancel();
      _timer = null;
      proximoIntento = null;
      if (_enCurso != null) {
        _cancelada = true;
        cancelar?.call();
      }
    } else {
      unawaited(sincronizar());
    }
    alCambiar?.call();
  }

  void detener() {
    _detenido = true;
    _timer?.cancel();
  }

  Duration esperaPara(int n) {
    var ms = esperaInicial.inMilliseconds;
    for (var i = 1; i < n; i++) {
      ms *= 2;
      if (ms >= esperaMaxima.inMilliseconds) return esperaMaxima;
    }
    return Duration(milliseconds: ms);
  }

  void _programar(Duration d) {
    _timer?.cancel();
    _timer = null;
    if (!_visible || _detenido) {
      proximoIntento = null;
      return;
    }
    proximoIntento = reloj().add(d);
    _timer = Timer(d, () => unawaited(sincronizar()));
  }

  Future<void> _aplicarPreliminar(Map<String, dynamic> r) async {
    final leido = '${r['leidoEn'] ?? ''}', mia = '${raw?['serverTime'] ?? ''}';
    // Nunca se retrocede: si el teléfono ya tiene datos posteriores a esa lectura, se conservan.
    if (raw != null && r['datosVersion'] != raw!['datosVersion'] && leido.compareTo(mia) < 0) return;
    final (nuevo, cambiaron) = aplicarRespuesta(raw, r);
    nuevo
      ..remove('preliminar')
      ..remove('leidoEn');
    aplicandoPreliminar = true;
    try {
      await alAplicar(nuevo, cambiaron);
    } finally {
      aplicandoPreliminar = false;
    }
    raw = nuevo;
    preliminarEn = leido;
    alCambiar?.call();
  }

  Future<void> _ejecutar() async {
    _timer?.cancel();
    sincronizando = true;
    alCambiar?.call();
    try {
      if (listo != null) await listo!();
      final inicio = reloj();
      inicioEnCurso = inicio;
      final fresco = _pedidoFresco && consultarFresco != null;
      _pedidoFresco = false;
      Map<String, dynamic>? r;
      if (!fresco && consultarRapido != null && (ultimaOk == null || inicio.difference(ultimaOk!) > rapidaTras)) {
        r = await consultarRapido!(raw?['datosVersion'] as String?);
        consultas++;
        if (r['ok'] == true && r['preliminar'] == true) {
          await _aplicarPreliminar(r);
          r = null; // falta la confirmación con el Excel
        }
      }
      if (r == null) {
        r = await (fresco ? consultarFresco! : consultar)(raw?['datosVersion'] as String?);
        consultas++;
      }
      if (r['ok'] != true) throw ApiException('${r['code'] ?? 'ERROR'}', '${r['message'] ?? 'Error del servidor'}');
      final (nuevo, cambiaron) = aplicarRespuesta(raw, r);
      // v1.5.1: primero se aplican los datos; solo después se marcan como confirmados
      // (nunca se muestra «En línea» con los datos anteriores todavía en pantalla).
      await alAplicar(nuevo, cambiaron);
      raw = nuevo;
      fallos = 0;
      _respuestasInvalidas = 0;
      errorCritico = null;
      ultimoFallo = null;
      estado = EstadoConexion.enLinea;
      ultimaOk = reloj();
      inicioUltimaOk = inicio;
      preliminarEn = null;
      alTerminar?.call(true, completo: r['filas'] is List);
      // Si el delta no correspondía a nuestra versión, pedir la completa enseguida.
      _programar(nuevo['datosVersion'] == null ? esperaInicial : intervalo);
    } catch (e) {
      final tipo = _cancelada ? TipoFallo.cancelado : clasificarFallo(e, visible: _visible);
      switch (tipo) {
        case TipoFallo.cancelado:
          if (_visible) _programar(Duration.zero);   // volvió a primer plano mientras se cancelaba
        case TipoFallo.critico:
          errorCritico = e is ApiException ? e.message : '$e';
          estado = EstadoConexion.error;
          alTerminar?.call(false, critico: true);
          _programar(esperaMaxima);
        case TipoFallo.transitorio:
          fallos++;
          ultimoFallo = e is ApiException ? e.message : '$e';
          if (e is ApiException && e.code == 'RESPUESTA_INVALIDA' && ++_respuestasInvalidas >= 3) {
            // Persistente: el servidor devuelve una página en lugar de datos → requiere revisión.
            errorCritico = e.message;
            estado = EstadoConexion.error;
          } else {
            estado = EstadoConexion.sinConexion;
          }
          alTerminar?.call(false, critico: estado == EstadoConexion.error);
          _programar(esperaPara(fallos));
      }
    } finally {
      _cancelada = false;
      sincronizando = false;
      alCambiar?.call();
    }
  }
}
