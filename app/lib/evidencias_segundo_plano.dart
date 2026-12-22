// v1.8.2 · SUBIDA DE EVIDENCIAS EN SEGUNDO PLANO (Android WorkManager).
//
// Después de guardar un registro, sus fotos quedan en la cola persistente (evidencias.dart) y se programa una tarea
// de WorkManager con la condición «hay conexión». Android la ejecuta aunque el usuario cambie de pantalla, minimice
// o cierre la app (deslizándola de recientes), y la reintenta con espera exponencial si falla. Además, una tarea
// periódica (cada 15 min, el mínimo de Android) recoge cualquier envío pendiente que haya quedado.
//
// Limitaciones reales de Android (documentadas en el informe):
//  · «Forzar detención» en Ajustes → Aplicaciones cancela las tareas hasta que se vuelva a abrir la app.
//  · Con ahorro de batería extremo o en algunos fabricantes (Xiaomi, Huawei, Oppo…) la ejecución puede demorarse;
//    nunca se pierde: queda PENDIENTE y se envía al volver la conexión o al abrir la app.
//  · El sistema decide el momento exacto (normalmente segundos después de guardar, con conexión).
import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import 'api.dart';
import 'cola_liberaciones.dart';
import 'evidencias.dart';
import 'liberaciones_servicio.dart';

const kTareaEvidencias = 'comesa_subir_evidencias';
const _canalEvidencias = AndroidNotificationChannel('evidencias', 'Evidencias fotográficas',
    description: 'Confirmación del envío de fotografías a Telegram', importance: Importance.low);

/// Punto de entrada de Android para las tareas de fondo (isolate propio, sin interfaz).
@pragma('vm:entry-point')
void despachadorSegundoPlano() {
  Workmanager().executeTask((tarea, datos) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    // v1.9.0 · Primero las liberaciones (las fotos dependen de su confirmación); después las fotos.
    final lib = await ejecutarLiberacionesSegundoPlano();
    final fotos = await ejecutarSubidaSegundoPlano();
    return lib && fotos;
  });
}

/// v1.9.0 · Envía las liberaciones guardadas en el teléfono aunque la app esté cerrada. Las confirmadas pasan sus
/// fotos a la cola de evidencias y muestran un aviso local. Devuelve true si no queda ninguna por enviar.
Future<bool> ejecutarLiberacionesSegundoPlano(
    {ColaLiberaciones? cola, ColaEvidencias? evidencias, Future<void> Function(OperacionLiberacion)? avisar}) async {
  try {
    ApiClient? api;
    Future<ApiClient> cliente() async {
      if (api != null) return api!;
      final cfg = AppConfig();
      await cfg.load();
      return api = ApiClient(cfg);
    }

    final ev = evidencias ??
        ColaEvidencias.dispositivo((l, f) async => (await cliente()).subirEvidencias(
            idOperacion: l.idOperacion, idRegistro: l.idRegistro, tipo: l.tipo, fotosBase64: f, subidoPor: l.subidoPor, enlaceExcel: l.enlaceExcel));
    late final ColaLiberaciones c;
    // v1.9.1 · Misma fábrica y misma protección de compatibilidad que la app abierta (antes aquí el reintento era siempre «seguro»).
    c = cola ?? crearColaLiberaciones(cliente);
    c.alConfirmar = (op) async {
      await encolarFotosConfirmadas(op, ev, c);
      await (avisar ?? avisarLiberacion)(op);
    };
    c.alFallar = (op) => unawaited((avisar ?? avisarLiberacion)(op));
    await c.completarConfirmadas();
    await c.procesar(forzar: true);
    return c.pendientes == 0;
  } catch (_) {
    return false;
  }
}

const _canalLiberaciones = AndroidNotificationChannel('liberaciones', 'Liberaciones enviadas',
    description: 'Confirmación (o rechazo) de liberaciones enviadas con la app en segundo plano', importance: Importance.defaultImportance);

/// Aviso local con el resultado de una liberación enviada en segundo plano.
Future<void> avisarLiberacion(OperacionLiberacion op) async {
  try {
    final n = FlutterLocalNotificationsPlugin();
    await n.initialize(const InitializationSettings(android: AndroidInitializationSettings('ic_stat_comesa')));
    await n.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(_canalLiberaciones);
    final ok = op.estado == EstadoOp.confirmada;
    await n.show(
      9300 + (op.idOperacion.hashCode & 0x3ff),
      ok
          ? '✅ Liberación confirmada'
          : (op.estado == EstadoOp.interrumpida ? '⚠️ Liberación A MEDIAS: revísela' : '⚠️ Liberación NO registrada'),
      'COD ${op.codigo} · OT ${op.ot}${ok ? (op.estadoQc.isEmpty ? '' : ' · ${op.estadoQc}') : ' · ${op.mensaje}'}',
      NotificationDetails(
          android: AndroidNotificationDetails(_canalLiberaciones.id, _canalLiberaciones.name,
              channelDescription: _canalLiberaciones.description, icon: 'ic_stat_comesa')),
    );
  } catch (_) {/* opcional */}
}

/// Una pasada de la cola en segundo plano. Devuelve true si no queda nada pendiente (WorkManager termina) o false
/// para que Android la reintente más tarde con espera creciente (sin conexión, Telegram caído…).
Future<bool> ejecutarSubidaSegundoPlano({ColaEvidencias? cola, Future<void> Function(List<LoteEvidencia>)? avisar}) async {
  try {
    ColaEvidencias c;
    if (cola != null) {
      c = cola;
    } else {
      final cfg = AppConfig();
      await cfg.load();
      final api = ApiClient(cfg);
      c = ColaEvidencias.dispositivo((l, f) => api.subirEvidencias(
          idOperacion: l.idOperacion, idRegistro: l.idRegistro, tipo: l.tipo, fotosBase64: f, subidoPor: l.subidoPor, enlaceExcel: l.enlaceExcel));
    }
    await c.procesar(forzar: true);
    if (c.ultimosEnviados.isNotEmpty) await (avisar ?? avisarEnviadas)(c.ultimosEnviados);
    return c.pendientes == 0;
  } catch (_) {
    return false;
  }
}

/// Aviso local «Fotografías enviadas» (solo tras la confirmación del backend/Telegram).
Future<void> avisarEnviadas(List<LoteEvidencia> lotes) async {
  try {
    final n = FlutterLocalNotificationsPlugin();
    await n.initialize(const InitializationSettings(android: AndroidInitializationSettings('ic_stat_comesa')));
    await n.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(_canalEvidencias);
    final fotos = lotes.fold<int>(0, (a, l) => a + l.rutas.length);
    final detalle = lotes.map((l) => '${l.tipo == tipoLiberacion ? 'Liberación' : 'Observación'} · COD ${l.codigo} · OT ${l.ot}').join('\n');
    await n.show(
      9100 + DateTime.now().second,
      fotos == 1 ? '📷 Fotografía enviada' : '📷 $fotos fotografías enviadas',
      detalle,
      NotificationDetails(
          android: AndroidNotificationDetails(_canalEvidencias.id, _canalEvidencias.name,
              channelDescription: _canalEvidencias.description, importance: Importance.low, priority: Priority.low,
              icon: 'ic_stat_comesa', styleInformation: BigTextStyleInformation(detalle))),
    );
  } catch (_) {/* el aviso es opcional: el estado queda en la galería */}
}

/// Programación de las tareas de WorkManager.
class PlanificadorEvidencias {
  static bool _listo = false;

  /// Al abrir la app: registra el despachador y la revisión periódica (15 min, con conexión).
  static Future<void> iniciar() async {
    try {
      await Workmanager().initialize(despachadorSegundoPlano);
      await Workmanager().registerPeriodicTask('evidencias-periodica', kTareaEvidencias,
          frequency: const Duration(minutes: 15), constraints: Constraints(networkType: NetworkType.connected));
      _listo = true;
    } catch (_) {
      _listo = false; // sin WorkManager (p. ej. pruebas): la app sigue enviando mientras está abierta
    }
  }

  /// Tras guardar: una tarea única para ESTE lote, en cuanto haya conexión, con reintentos exponenciales.
  /// v1.9.0 · [retraso]: la tarea de Android arranca después de ese tiempo. Las liberaciones la programan con retraso
  /// para que, con la app abierta, las envíe la app (un solo ejecutor) y Android solo actúe como respaldo si la app se
  /// cierra; al pasar a segundo plano se programa una sin retraso.
  static Future<void> programar(String idLote, {Duration retraso = Duration.zero}) async {
    if (!_listo) return;
    try {
      await Workmanager().registerOneOffTask('evidencias-${idLote.hashCode}', kTareaEvidencias,
          initialDelay: retraso,
          constraints: Constraints(networkType: NetworkType.connected),
          backoffPolicy: BackoffPolicy.exponential,
          backoffPolicyDelay: const Duration(seconds: 30));
    } catch (_) {/* la periódica y la app abierta lo recogen */}
  }
}
