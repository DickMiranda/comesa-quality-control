// v1.5.1 · Medición del arranque en el propio celular (solo lectura, sin datos personales).
//
// Marca los tiempos desde que arranca el código Dart (main) hasta:
//   · la primera pantalla dibujada,
//   · la caché local cargada,
//   · los primeros datos CONFIRMADOS por el servidor (o el primer fallo).
// También mide la apertura desde segundo plano hasta la confirmación.
// Los últimos 15 registros se guardan en el teléfono y se ven en Diagnóstico.
//
// Nota: el tiempo previo a main() (proceso de Android y motor de Flutter, ~200–500 ms) no es
// visible desde Dart; para medirlo exacto se usa «adb shell am start -W».
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const claveMetricas = 'metricas_arranque';
const maxMetricas = 15;

class RegistroArranque {
  final String fecha;          // hora local del teléfono
  final String tipo;           // 'frio' | 'segundo_plano'
  final int? primeraPantallaMs;
  final int? cacheMs;
  final int? confirmadoMs;
  final bool conCache;
  final String resultado;      // 'confirmado' | 'confirmado_completo' | 'sin_conexion' | 'error'
  /// v1.7: ms hasta que se abrió la ventana de pendientes (null si no se abrió antes de confirmar).
  final int? resumenMs;

  const RegistroArranque({
    required this.fecha,
    required this.tipo,
    this.primeraPantallaMs,
    this.cacheMs,
    this.confirmadoMs,
    required this.conCache,
    required this.resultado,
    this.resumenMs,
  });

  Map<String, dynamic> toJson() => {
        'f': fecha,
        't': tipo,
        'p': primeraPantallaMs,
        'c': cacheMs,
        's': confirmadoMs,
        'k': conCache,
        'r': resultado,
        if (resumenMs != null) 'v': resumenMs,
      };

  factory RegistroArranque.fromJson(Map<String, dynamic> j) => RegistroArranque(
        fecha: '${j['f'] ?? ''}',
        tipo: '${j['t'] ?? ''}',
        primeraPantallaMs: (j['p'] as num?)?.toInt(),
        cacheMs: (j['c'] as num?)?.toInt(),
        confirmadoMs: (j['s'] as num?)?.toInt(),
        conCache: j['k'] == true,
        resultado: '${j['r'] ?? ''}',
        resumenMs: (j['v'] as num?)?.toInt(),
      );
}

class MedidorArranque {
  MedidorArranque() : _reloj = Stopwatch()..start();

  final Stopwatch _reloj;
  int? primeraPantallaMs;
  int? cacheMs;
  int? resumenMs;
  bool conCache = false;
  bool _arranqueCerrado = false;
  Stopwatch? _reanudacion;

  int get ahoraMs => _reloj.elapsedMilliseconds;

  void marcarPrimeraPantalla() => primeraPantallaMs ??= ahoraMs;

  void marcarResumen() => resumenMs ??= ahoraMs;

  void marcarCache({required bool hayDatos}) {
    cacheMs ??= ahoraMs;
    conCache = hayDatos;
  }

  /// La app volvió a primer plano: se mide hasta la próxima confirmación.
  void marcarReanudacion() {
    if (!_arranqueCerrado) return; // el arranque en frío aún no terminó: se mide ese
    _reanudacion = Stopwatch()..start();
  }

  /// Resultado de una sincronización. Registra el arranque en frío (una vez) o la reanudación.
  Future<void> marcarSincronizacion({required bool ok, bool completo = false, bool critico = false}) async {
    final resultado = ok ? (completo ? 'confirmado_completo' : 'confirmado') : (critico ? 'error' : 'sin_conexion');
    if (!_arranqueCerrado) {
      _arranqueCerrado = true;
      await _guardar(RegistroArranque(
        fecha: DateTime.now().toIso8601String().substring(0, 19),
        tipo: 'frio',
        primeraPantallaMs: primeraPantallaMs,
        cacheMs: cacheMs,
        confirmadoMs: ok ? ahoraMs : null,
        conCache: conCache,
        resultado: resultado,
        resumenMs: resumenMs,
      ));
      return;
    }
    final r = _reanudacion;
    if (r == null) return;
    _reanudacion = null;
    await _guardar(RegistroArranque(
      fecha: DateTime.now().toIso8601String().substring(0, 19),
      tipo: 'segundo_plano',
      confirmadoMs: ok ? r.elapsedMilliseconds : null,
      conCache: true,
      resultado: resultado,
    ));
  }

  Future<void> _guardar(RegistroArranque r) async {
    try {
      final p = await SharedPreferences.getInstance();
      final l = leerRegistros(p)..insert(0, r);
      await p.setString(claveMetricas, jsonEncode(l.take(maxMetricas).map((e) => e.toJson()).toList()));
    } catch (_) {/* la medición nunca debe afectar la app */}
  }
}

List<RegistroArranque> leerRegistros(SharedPreferences p) {
  try {
    final txt = p.getString(claveMetricas);
    if (txt == null) return [];
    return (jsonDecode(txt) as List).map((e) => RegistroArranque.fromJson(Map<String, dynamic>.from(e as Map))).toList();
  } catch (_) {
    return [];
  }
}
