import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notif_routing.dart';

/// Topic general al que se suscriben todos los celulares con COMESA QC (sin cuentas).
const topicNuevas = 'nuevas_solicitudes';

/// Canal Android de alta prioridad. El backend envía channel_id = este valor.
const canalId = 'nuevas_solicitudes';
const canal = AndroidNotificationChannel(
  canalId,
  'Nuevas solicitudes de liberación',
  description: 'Avisos cuando PCP agrega una solicitud al Excel de liberaciones.',
  importance: Importance.high,
  playSound: true,
  enableVibration: true,
);

/// v1.4.0: canales y temas adicionales (cada usuario decide en Ajustes → Notificaciones).
const topicRecordatorios = 'recordatorios';
const topicAlertas = 'alertas_sistema';
const canalRecordatorios = AndroidNotificationChannel(
  'recordatorios',
  'Recordatorios de pendientes antiguos',
  description: 'Resumen a las 08:00 y 14:00 si hay solicitudes pendientes con 48 h o más.',
  importance: Importance.defaultImportance,
);
const canalAlertas = AndroidNotificationChannel(
  'alertas_sistema',
  'Alertas del sistema',
  description: 'Liberación interrumpida, sin confirmar o no conservada en el Excel.',
  importance: Importance.high,
);
const _canales = {canalId: canal, 'recordatorios': canalRecordatorios, 'alertas_sistema': canalAlertas};

/// Handler de segundo plano / app cerrada.
/// Los mensajes FCM con bloque "notification" los muestra Android en la bandeja
/// automáticamente (canal, ícono y color incluidos); aquí solo se registra el evento.
/// Debe ser una función de nivel superior con @pragma('vm:entry-point').
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('FCM en segundo plano: ${message.messageId} ${message.data}');
}

class Push {
  static bool disponible = false;
  static String? ultimoError;
  static final _local = FlutterLocalNotificationsPlugin();
  static void Function(Map<String, dynamic> data)? _onTap;

  /// Paso 1 (antes de runApp): Firebase + handler de segundo plano.
  static Future<void> initCore() async {
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
      disponible = true;
    } catch (e) {
      ultimoError = 'Firebase no configurado en este APK: $e';
      debugPrint(ultimoError);
      disponible = false;
    }
  }

  /// Paso 2 (después de runApp): canal, permiso Android 13+, topic y manejo de toques.
  static Future<void> init({
    required bool activo,
    required void Function(Map<String, dynamic> data) onTap,
    required VoidCallback onMensaje,
  }) async {
    if (!disponible) return;
    _onTap = onTap;
    try {
      // Canal + notificaciones locales (para mostrar avisos reales del sistema
      // también cuando la app está abierta en primer plano).
      await _local.initialize(
        const InitializationSettings(android: AndroidInitializationSettings('ic_stat_comesa')),
        onDidReceiveNotificationResponse: (r) => _tapLocal(r.payload),
      );
      final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      for (final c in _canales.values) {
        await android?.createNotificationChannel(c);
      }

      // Permiso POST_NOTIFICATIONS (Android 13+). En Android 12 o menor se concede solo.
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);

      if (activo) await suscribir();

      // App en primer plano: Android no muestra el push de FCM; lo mostramos como
      // notificación real del sistema (misma etiqueta = sin duplicados).
      FirebaseMessaging.onMessage.listen((m) async {
        onMensaje();
        final n = m.notification;
        if (n == null) return;
        final String tag = '${m.data['id'] ?? m.messageId ?? DateTime.now().millisecondsSinceEpoch}';
        final ch = _canales[n.android?.channelId] ?? canal;
        await _local.show(
          tag.hashCode & 0x7fffffff,
          n.title ?? 'COMESA QC',
          n.body ?? '',
          NotificationDetails(
            android: AndroidNotificationDetails(
              ch.id,
              ch.name,
              channelDescription: ch.description,
              importance: ch.importance,
              priority: ch.importance == Importance.high ? Priority.high : Priority.defaultPriority,
              icon: 'ic_stat_comesa',
              color: const Color(0xFF2E9E5B),
              tag: tag,
              styleInformation: BigTextStyleInformation(n.body ?? ''),
            ),
          ),
          payload: encodePayload(m.data),
        );
      });

      // Toque en la notificación con la app en segundo plano.
      FirebaseMessaging.onMessageOpenedApp.listen((m) => onTap(m.data));

      // Toque en la notificación con la app CERRADA (la abre).
      final inicial = await FirebaseMessaging.instance.getInitialMessage();
      if (inicial != null) onTap(inicial.data);
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) _tapLocal(launch!.notificationResponse?.payload);
    } catch (e) {
      ultimoError = '$e';
      debugPrint('Error inicializando notificaciones: $e');
    }
  }

  /// Suscripción al topic (se reintenta en cada arranque si no hubo red).
  static Future<void> suscribir() async {
    try {
      await FirebaseMessaging.instance.subscribeToTopic(topicNuevas);
      (await SharedPreferences.getInstance()).setBool('topic_ok', true);
    } catch (e) {
      ultimoError = 'No se pudo suscribir al topic (¿sin Internet?): $e';
    }
  }

  /// Suscribe o retira este teléfono de un tema adicional (recordatorios / alertas).
  static Future<String?> setTema(String tema, bool v) async {
    if (!disponible) return 'Firebase no disponible en este APK';
    try {
      v ? await FirebaseMessaging.instance.subscribeToTopic(tema) : await FirebaseMessaging.instance.unsubscribeFromTopic(tema);
      return null;
    } catch (e) {
      return 'Sin conexión: se aplicará en el próximo inicio ($e)';
    }
  }

  static Future<void> setActivo(bool v) async {
    if (!disponible) return;
    v ? await suscribir() : await FirebaseMessaging.instance.unsubscribeFromTopic(topicNuevas);
  }

  /// Estado del permiso de notificaciones para mostrar en Ajustes.
  static Future<String> estadoPermiso() async {
    if (!disponible) return 'No disponible';
    final s = await FirebaseMessaging.instance.getNotificationSettings();
    return switch (s.authorizationStatus) {
      AuthorizationStatus.authorized => 'Permitidas',
      AuthorizationStatus.provisional => 'Permitidas',
      AuthorizationStatus.denied => 'Bloqueadas',
      AuthorizationStatus.notDetermined => 'Sin decidir',
    };
  }

  static Future<String> pedirPermiso() async {
    if (!disponible) return 'No disponible';
    await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
    return estadoPermiso();
  }

  static void _tapLocal(String? payload) {
    if (payload == null || _onTap == null) return;
    _onTap!(decodePayload(payload));
  }
}
