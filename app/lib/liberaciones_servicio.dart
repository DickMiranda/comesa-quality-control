// v1.9.0 · Une la cola de liberaciones con la de evidencias (lo usan la app abierta y la tarea de Android).
import 'api.dart';
import 'cola_liberaciones.dart';
import 'compat_backend.dart';
import 'conciliacion.dart';
import 'evidencias.dart';

/// v1.9.1 · Lee la versión del backend y su reloj con `ping` y los guarda (los comparten la app y la tarea de Android).
Future<void> refrescarBackendDesdePing(ApiClient api) async {
  final (j, _) = await api.ping().timeout(const Duration(seconds: 20));
  final off = offsetDesdePing('${j['serverTime'] ?? ''}', DateTime.now().toUtc());
  await guardarVersionBackend('${j['version'] ?? ''}', offsetReloj: off);
}

/// v1.9.1 · ÚNICO lugar donde se arma la cola de liberaciones: la usan la app abierta y WorkManager, de modo que ambas
/// aplican EXACTAMENTE la misma protección de compatibilidad (reintento automático solo con backend 1.9.0+; con 1.8.3 o
/// versión desconocida, conciliación con el HISTORIAL antes de cualquier reenvío).
ColaLiberaciones crearColaLiberaciones(Future<ApiClient> Function() cliente) =>
    ColaLiberaciones.dispositivo((cuerpo) async => (await cliente()).enviarLiberacion(cuerpo))
      ..backendIdempotente = backendIdempotenteGuardado
      ..offsetReloj = leerOffsetReloj
      ..refrescarBackend = (() async => refrescarBackendDesdePing(await cliente()))
      ..leerHistorial = ((n) async => [for (final h in await (await cliente()).getHistorial(limit: n)) h.m]);

/// Lotes de fotos de una operación CONFIRMADA (uno por tipo; nunca se mezclan liberación y observación).
List<LoteEvidencia> lotesDeOperacion(OperacionLiberacion o) {
  final ms = o.confirmada?.difference(o.creado).inMilliseconds;
  return [
    if (o.fotosLib.isNotEmpty)
      LoteEvidencia(
          idOperacion: o.idOperacion, idRegistro: o.idRegistro, tipo: tipoLiberacion, codigo: o.codigo, ot: o.ot,
          rutas: o.fotosLib, subidoPor: o.subidoPor, enlaceExcel: o.enlaceExcel, creado: o.creado, msGuardado: ms, msEncolado: 0),
    if (o.fotosObs.isNotEmpty)
      LoteEvidencia(
          idOperacion: o.idOperacion, idRegistro: o.idRegistro, tipo: tipoObservacion, codigo: o.codigo, ot: o.ot,
          rutas: o.fotosObs, subidoPor: o.subidoPor, creado: o.creado, msGuardado: ms, msEncolado: 0),
  ];
}

/// Pasa las fotos de una operación confirmada a la cola de evidencias (idempotente: el lote tiene ID fijo).
/// Devuelve cuántas fotos quedaron en cola.
Future<int> encolarFotosConfirmadas(OperacionLiberacion o, ColaEvidencias evidencias, ColaLiberaciones liberaciones,
    {Future<void> Function(String idLote)? programar}) async {
  if (o.fotosEncoladas) return 0;
  var n = 0;
  for (final l in lotesDeOperacion(o)) {
    await evidencias.encolar(l);
    if (programar != null) await programar(l.id);
    n += l.rutas.length;
  }
  await liberaciones.marcarFotosEncoladas(o.idOperacion);
  return n;
}

/// Texto breve del estado de una operación para la interfaz.
String etiquetaOperacion(OperacionLiberacion o, DateTime ahora) {
  switch (o.estado) {
    case EstadoOp.enviando:
      return 'Enviando…';
    case EstadoOp.confirmando:
      return 'Pendiente de confirmación · verificando en el servidor';
    case EstadoOp.pendiente:
      if (o.intentos == 0) return 'En cola';
      final p = o.proximoIntento;
      final s = p == null ? 0 : p.difference(ahora).inSeconds;
      return s > 0 ? 'Sin respuesta · reintento en $s s' : 'Reintentando…';
    case EstadoOp.confirmada:
      return o.duplicado ? 'Confirmada (ya estaba registrada)' : (o.conAlerta ? 'Confirmada con alerta' : 'Confirmada');
    case EstadoOp.rechazada:
      return 'No registrada (el servidor la rechazó)';
    case EstadoOp.interrumpida:
      return 'Interrumpida: requiere revisión';
    default:
      return o.estado;
  }
}
