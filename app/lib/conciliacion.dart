// v1.9.1 · CONCILIACIÓN DE UNA LIBERACIÓN SIN RESPUESTA CON EL HISTORIAL DEL SERVIDOR.
//
// Problema: si la respuesta de «liberar» se pierde (red, tiempo agotado, teléfono apagado a mitad del envío), la app
// no sabe si el servidor escribió. Un backend 1.9.0+ resuelve eso solo (reconoce el idOperacion). Un backend 1.8.3 NO:
// reenviar «a ciegas» produce un «No registrada» falso (CONFLICTO sobre lo que la propia app acababa de escribir) o,
// con totales iguales a los previos, una fila duplicada en HISTORIAL.
//
// Solución: antes de reenviar, la app LEE el HISTORIAL (acción de solo lectura que existe en 1.8.3 y 1.9.0) y busca
// la operación. Esta función es PURA (sin red, sin Flutter): recibe lo ya leído y devuelve un veredicto.
//
// Regla de identificación (sin falsos positivos entre operaciones distintas con los mismos totales):
//  · Si el DETALLE contiene «Operación <idOperacion>» (backend 1.9.0+) → es esa operación, sin más criterios.
//  · Si no (backend 1.8.3, que guarda su propio ID interno): la fila debe coincidir en solicitud, inspector, fecha,
//    hora, cantidad liberada y observada, haber sido registrada DESPUÉS del primer envío de esta operación
//    (reloj del servidor, corregido con su diferencia con el teléfono) y NO estar reclamada por otra operación
//    de la cola (cada fila del HISTORIAL pertenece a una sola operación).
//  · Una operación que NO aparece solo se declara «no escrita» pasado un tiempo mayor que el máximo de ejecución de
//    Apps Script (6 min) desde su último envío; antes es «indeterminada» y NO se reenvía.
import 'dart:math' as math;

/// Tiempo tras el cual una petición enviada y sin fila en HISTORIAL ya no puede estar ejecutándose en el servidor.
const kEsperaNoEscrita = Duration(minutes: 7);

/// Holgura al comparar el reloj del servidor con el del teléfono cuando se conoce su diferencia / cuando no.
const kHolguraConOffset = Duration(seconds: 30);
const kHolguraSinOffset = Duration(minutes: 2);

/// Resultados del HISTORIAL que significan «quedó escrita» / «quedó a medias» / «el servidor confirma que no escribió».
const resultadosEscrita = {'OK', 'MODIFICADA_DURANTE_ESCRITURA', 'RECUPERADA'};
const resultadosInterrumpida = {'EN_CURSO', 'ESCRITURA_PARCIAL', 'INCOMPLETA_DETECTADA'};
const resultadosNoEscrita = {'FALLIDA_SIN_ESCRITURA'};

enum Veredicto { escrita, interrumpida, noEscrita, indeterminada }

class ResultadoConciliacion {
  final Veredicto veredicto;

  /// ID interno que el servidor dio a la operación (para reclamar la fila y para completar una interrumpida).
  final String idServidor;
  final String resultadoHistorial, detalle, motivo, estado;
  const ResultadoConciliacion(this.veredicto,
      {this.idServidor = '', this.resultadoHistorial = '', this.detalle = '', this.motivo = '', this.estado = ''});
}

/// Datos de la operación necesarios para conciliar (no depende de la cola, para evitar importaciones circulares).
class OperacionAConciliar {
  final String idOperacion, idRegistro, inspector, fecha, hora;
  final double cantLiberada, cantObservada;

  /// Primer y último envío (reloj del teléfono). El último decide cuándo se puede afirmar «no escrita».
  final DateTime primerEnvio, ultimoEnvio;
  const OperacionAConciliar({
    required this.idOperacion,
    required this.idRegistro,
    required this.inspector,
    required this.fecha,
    required this.hora,
    required this.cantLiberada,
    required this.cantObservada,
    required this.primerEnvio,
    required this.ultimoEnvio,
  });
}

/// «Operación <uuid>» al inicio del DETALLE (formato del backend 1.8.3 y 1.9.0). Devuelve '' si no hay.
String idEnDetalle(String detalle) {
  final m = RegExp(r'^Operaci[oó]n ([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})').firstMatch(detalle.trim());
  return m == null ? '' : m.group(1)!.toLowerCase();
}

/// «2026-12-22T13:05:09» (hora de Lima, UTC-5 sin horario de verano) → instante UTC. null si no se puede leer.
DateTime? instanteLima(String s) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2}))?').firstMatch(s.trim());
  if (m == null) return null;
  int g(int i) => int.parse(m.group(i) ?? '0');
  return DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6)).add(const Duration(hours: 5));
}

double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.'));
bool _igual(double a, String s) {
  final b = _num(s.isEmpty ? '0' : s);
  return b != null && (a - b).abs() < 1e-9;
}

/// Diferencia «reloj del servidor − reloj del teléfono» a partir de la respuesta de `ping` (serverTime en hora de Lima).
Duration? offsetDesdePing(String serverTime, DateTime ahoraUtc) {
  final s = instanteLima(serverTime);
  return s == null ? null : s.difference(ahoraUtc.toUtc());
}

/// [historial]: filas del HISTORIAL (más recientes primero) como las devuelve la acción `historial`.
/// [reclamados]: IDs internos del servidor ya asignados a OTRAS operaciones de la cola.
/// [limiteConsultado]: cuántas filas se pidieron; si se recibieron tantas, el historial pudo quedar truncado.
ResultadoConciliacion conciliar({
  required OperacionAConciliar op,
  required List<Map<String, String>> historial,
  required Set<String> reclamados,
  required DateTime ahora,
  Duration? offsetServidor,
  int limiteConsultado = 300,
  Duration esperaNoEscrita = kEsperaNoEscrita,
}) {
  final off = offsetServidor ?? Duration.zero;
  final holgura = offsetServidor != null ? kHolguraConOffset : kHolguraSinOffset;
  // Instante (en el reloj del servidor, ya como UTC) desde el que una fila puede pertenecer a esta operación.
  final desde = op.primerEnvio.toUtc().add(off).subtract(holgura);
  final miId = op.idOperacion.toLowerCase();

  Map<String, String>? hallada;
  var porId = false;
  DateTime? masAntigua;
  for (final f in historial) {
    final t = instanteLima(f['REGISTRADO_EN'] ?? '');
    if (t != null && (masAntigua == null || t.isBefore(masAntigua))) masAntigua = t;
    final det = f['DETALLE'] ?? '';
    final idSrv = idEnDetalle(det);
    if (idSrv == miId) {
      hallada = f;
      porId = true;
      break; // coincidencia exacta por ID de operación
    }
    if (idSrv.isNotEmpty && reclamados.contains(idSrv)) continue; // pertenece a otra operación
    if ((f['ID'] ?? '').trim() != op.idRegistro) continue;
    if ((f['INSPECTOR'] ?? '').trim() != op.inspector.trim()) continue;
    if ((f['FECHA'] ?? '').trim() != op.fecha || (f['HORA'] ?? '').trim() != op.hora) continue;
    if (!_igual(op.cantLiberada, f['CANT_LIBERADA'] ?? '') || !_igual(op.cantObservada, f['CANT_OBSERVADA'] ?? '')) continue;
    if (t == null || t.isBefore(desde)) continue; // más antigua que el primer envío: es de otra operación
    // Entre varias candidatas se toma la MÁS ANTIGUA: es la que respondió al primer envío.
    if (hallada == null) {
      hallada = f;
    } else {
      final a = instanteLima(hallada['REGISTRADO_EN'] ?? '');
      if (a != null && t.isBefore(a)) hallada = f;
    }
  }

  if (hallada != null) {
    final res = (hallada['RESULTADO'] ?? '').trim();
    final idSrv = idEnDetalle(hallada['DETALLE'] ?? '');
    final det = hallada['DETALLE'] ?? '';
    final est = (hallada['ESTADO'] ?? '').trim();
    if (resultadosEscrita.contains(res)) {
      return ResultadoConciliacion(Veredicto.escrita,
          idServidor: idSrv, resultadoHistorial: res, detalle: det, estado: est,
          motivo: porId ? 'por ID de operación' : 'por coincidencia de datos');
    }
    if (resultadosInterrumpida.contains(res)) {
      return ResultadoConciliacion(Veredicto.interrumpida, idServidor: idSrv, resultadoHistorial: res, detalle: det, motivo: 'escritura a medias');
    }
    if (resultadosNoEscrita.contains(res)) {
      return ResultadoConciliacion(Veredicto.noEscrita, idServidor: idSrv, resultadoHistorial: res, detalle: det, motivo: 'el servidor registró que no escribió');
    }
    return ResultadoConciliacion(Veredicto.indeterminada, idServidor: idSrv, resultadoHistorial: res, detalle: det, motivo: 'resultado desconocido «$res»');
  }

  // Sin fila. ¿Pudo quedar fuera de lo consultado?
  final truncado = historial.length >= limiteConsultado && (masAntigua == null || masAntigua.isAfter(desde));
  if (truncado) {
    return const ResultadoConciliacion(Veredicto.indeterminada, motivo: 'el HISTORIAL consultado no llega hasta el envío');
  }
  final transcurrido = ahora.difference(op.ultimoEnvio);
  if (transcurrido < esperaNoEscrita) {
    final faltan = (esperaNoEscrita - transcurrido).inSeconds;
    return ResultadoConciliacion(Veredicto.indeterminada,
        motivo: 'sin fila todavía; la petición pudo seguir ejecutándose en el servidor (faltan ${math.max(1, faltan)} s para descartarlo)');
  }
  return const ResultadoConciliacion(Veredicto.noEscrita, motivo: 'sin fila en el HISTORIAL pasado el tiempo máximo de ejecución');
}
