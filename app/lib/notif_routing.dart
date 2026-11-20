// Enrutamiento de notificaciones: decide qué pantalla abrir al pulsar un aviso.
// Es Dart puro (sin plugins) para poder probarlo con `flutter test`.
//
// Los tres caminos de Android llegan aquí con el mismo `data` que envía el backend:
//   · App ABIERTA (primer plano): onMessage → notificación local con payload = encodePayload(data)
//     → toque → onDidReceiveNotificationResponse → decodePayload(payload)
//   · App en SEGUNDO PLANO: Android muestra el push → toque → FirebaseMessaging.onMessageOpenedApp(data)
//   · App CERRADA: Android muestra el push → toque abre la app → FirebaseMessaging.getInitialMessage(data)

enum TipoDestino { detalle, listaNuevas }

class DestinoNotificacion {
  final TipoDestino tipo;
  final String? id;
  final int fila;
  final Set<String> ids;
  const DestinoNotificacion(this.tipo, {this.id, this.fila = -1, this.ids = const {}});
}

/// Aviso individual (tipo "nueva" con id) → detalle de esa solicitud.
/// Aviso agrupado (tipo "lote") o sin id → lista de solicitudes nuevas (filtrada por sus ids si vienen).
DestinoNotificacion destinoDe(Map<String, dynamic> data) {
  final tipo = '${data['tipo'] ?? ''}'.trim();
  final id = '${data['id'] ?? ''}'.trim();
  final ids = '${data['ids'] ?? ''}'.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
  if (tipo == 'lote' || id.isEmpty) return DestinoNotificacion(TipoDestino.listaNuevas, ids: ids);
  return DestinoNotificacion(TipoDestino.detalle, id: id, fila: int.tryParse('${data['fila'] ?? ''}') ?? -1);
}

/// Payload de la notificación local (camino "app abierta"): conserva todo el `data` de FCM.
String encodePayload(Map<String, dynamic> d) =>
    d.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent('${e.value}')}').join('&');

Map<String, dynamic> decodePayload(String s) {
  final out = <String, dynamic>{};
  for (final p in s.split('&')) {
    final i = p.indexOf('=');
    if (i <= 0) continue;
    out[Uri.decodeComponent(p.substring(0, i))] = Uri.decodeComponent(p.substring(i + 1));
  }
  return out;
}

/// Evita abrir dos veces la misma pantalla si Android entrega el mismo toque por dos vías.
class AntiRebote {
  String? _ultima;
  DateTime _cuando = DateTime.fromMillisecondsSinceEpoch(0);
  bool permitir(Map<String, dynamic> data, {DateTime? ahora}) {
    final t = ahora ?? DateTime.now();
    final clave = encodePayload(Map.fromEntries(data.entries.toList()..sort((a, b) => a.key.compareTo(b.key))));
    if (clave == _ultima && t.difference(_cuando) < const Duration(seconds: 5)) return false;
    _ultima = clave;
    _cuando = t;
    return true;
  }
}
