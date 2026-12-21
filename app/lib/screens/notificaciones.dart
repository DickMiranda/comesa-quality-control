// v1.4.0 · Notificaciones: solicitudes detectadas recientemente + preferencias por tipo de aviso.
import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../push.dart';
import '../theme.dart';
import 'detalle.dart';
import '../etiquetas_tiempo.dart';

/// Abre la configuración de notificaciones de Android para esta app (sonido, vibración por canal).
Future<void> abrirAjustesNotificacionesAndroid() async {
  try {
    await AndroidIntent(
      action: 'android.settings.APP_NOTIFICATION_SETTINGS',
      arguments: {'android.provider.extra.APP_PACKAGE': 'pe.comesa.comesa_qc'},
    ).launch();
  } catch (_) {
    await AndroidIntent(action: 'android.settings.APPLICATION_DETAILS_SETTINGS', data: 'package:pe.comesa.comesa_qc').launch();
  }
}

/// Bloque de preferencias de notificación (se reutiliza en Ajustes).
class PreferenciasNotificacion extends StatefulWidget {
  const PreferenciasNotificacion({super.key});
  @override
  State<PreferenciasNotificacion> createState() => _PreferenciasNotificacionState();
}

class _PreferenciasNotificacionState extends State<PreferenciasNotificacion> {
  String? _permiso;

  @override
  void initState() {
    super.initState();
    Push.estadoPermiso().then((v) {
      if (mounted) setState(() => _permiso = v);
    });
  }

  Future<void> _tema(String tema, bool v, void Function(bool) set) async {
    set(v);
    await appState.prefs.guardar();
    final err = await Push.setTema(tema, v);
    if (mounted) {
      setState(() {});
      if (err != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = appState.prefs;
    final disp = appState.pushDisponible;
    return Column(children: [
      SwitchListTile(
        secondary: const Icon(Icons.notifications_active),
        value: appState.pushActivo && disp,
        onChanged: disp
            ? (v) async {
                await appState.setPushActivo(v);
                await Push.setActivo(v);
                setState(() {});
              }
            : null,
        title: const Text('Nuevas solicitudes de PCP'),
        subtitle: Text(disp
            ? 'OT, ítem, código, descripción, solicitante, hora declarada y referencia de detección.'
            : 'No disponible: ${Push.ultimoError ?? 'el APK se compiló sin Firebase.'}'),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.alarm),
        value: p.notifRecordatorios && disp,
        onChanged: disp ? (v) => _tema(topicRecordatorios, v, (x) => p.notifRecordatorios = x) : null,
        title: const Text('Recordatorio de pendientes antiguos'),
        subtitle: const Text('Un solo aviso resumen a las 08:00 y 14:00 si hay pendientes con 48 h o más.'),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.gpp_maybe),
        value: p.notifAlertasSistema && disp,
        onChanged: disp
            ? (v) async {
                if (!v) {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (_) => AlertDialog(
                      icon: const Icon(Icons.warning_amber, color: ambar),
                      title: const Text('¿Desactivar alertas de seguridad?'),
                      content: const Text('Dejará de recibir en este teléfono las alertas del sistema (liberación interrumpida o no conservada en el Excel). '
                          'Las alertas se siguen registrando en el LOG y en el LOG del backend (Diagnóstico).'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('MANTENER')),
                        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('DESACTIVAR')),
                      ],
                    ),
                  );
                  if (ok != true) return;
                }
                await _tema(topicAlertas, v, (x) => p.notifAlertasSistema = x);
              }
            : null,
        title: const Text('Alertas del sistema'),
        subtitle: Text(p.notifAlertasSistema ? 'Liberación interrumpida, sin confirmar o no conservada en el Excel.' : 'DESACTIVADAS en este teléfono (se informa en Diagnóstico).'),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.cloud_off),
        value: p.avisoErroresSync,
        onChanged: (v) async {
          p.avisoErroresSync = v;
          await p.guardar();
          setState(() {});
        },
        title: const Text('Avisos de errores de sincronización'),
        subtitle: const Text('Aviso discreto en pantalla cuando no hay conexión. Los problemas críticos siempre se muestran.'),
      ),
      ListTile(
        leading: Icon(_permiso == 'Permitidas' ? Icons.check_circle : Icons.warning_amber, color: _permiso == 'Permitidas' ? verdeComesa : ambar),
        title: Text('Permiso de Android: ${_permiso ?? '…'}'),
        subtitle: const Text('Sonido, vibración y estilo de cada tipo de aviso se ajustan en la configuración de Android.'),
        trailing: TextButton(onPressed: abrirAjustesNotificacionesAndroid, child: const Text('ABRIR')),
      ),
      if (_permiso != 'Permitidas' && disp)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: OutlinedButton(
            onPressed: () async {
              final r = await Push.pedirPermiso();
              if (mounted) setState(() => _permiso = r);
            },
            child: const Text('PERMITIR NOTIFICACIONES'),
          ),
        ),
    ]);
  }
}

class NotificacionesScreen extends StatelessWidget {
  const NotificacionesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        final ahora = DateTime.now().toUtc();
        final recientes = d == null
            ? <Solicitud>[]
            : (d.filas.where((s) {
                final t = instanteLima(s.detectado);
                return !s.lineaBase && t != null && ahora.difference(t).inHours < 72;
              }).toList()
              ..sort((a, b) => b.detectado.compareTo(a.detectado)));
        return Scaffold(
          appBar: AppBar(title: const Text('Notificaciones')),
          body: ListView(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text('SOLICITUDES DETECTADAS (ÚLTIMAS 72 H)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
            ),
            if (d == null) const ListTile(title: Text('Sin datos sincronizados todavía.')),
            if (d != null && recientes.isEmpty) const ListTile(title: Text('No se detectaron solicitudes nuevas en las últimas 72 horas.')),
            for (final s in recientes)
              Card(
                child: ListTile(
                  leading: const CircleAvatar(backgroundColor: azulComesa, child: Icon(Icons.notifications, color: Colors.white)),
                  title: Text('OT ${d!.val(s, 'OT')} · ${d.val(s, 'CODIGO')}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${d.val(s, 'DESCRIPCION')}\n${textoDeclarada(d.val(s, 'FECHA'), d.val(s, 'HORA_SOL'))}\n${textoDeteccion(s)}'),
                  isThreeLine: true,
                  trailing: EstadoChip(s.estado, ''),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: s.id, fila: s.fila))),
                ),
              ),
            const Divider(height: 28),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('PREFERENCIAS DE AVISOS', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
            ),
            const PreferenciasNotificacion(),
            const SizedBox(height: 24),
          ]),
        );
      },
    );
  }
}
