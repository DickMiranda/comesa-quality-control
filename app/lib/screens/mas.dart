// v1.7 · AJUSTES (antes «Más opciones»): acceso único, agrupado por categorías, a las funciones
// que no están en la barra inferior. No se duplica lo que ya tiene pestaña propia.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constantes.dart';
import '../main.dart';
import '../prefs.dart';
import '../state.dart';
import '../theme.dart';
import 'ajustes.dart';
import 'diagnostico.dart';
import 'evidencias.dart';
import 'historial.dart';
import 'notificaciones.dart';
import 'respaldos.dart';
import 'solicitudes.dart';

class MasScreen extends StatelessWidget {
  final void Function(int) onIr;
  const MasScreen({super.key, required this.onIr});

  void _push(BuildContext c, Widget w) => Navigator.of(c).push(MaterialPageRoute(builder: (_) => w));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget item(IconData i, String t, String sub, VoidCallback on) => ListTile(
          leading: Icon(i, color: cs.primary),
          title: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: on,
        );
    Widget grupo(String t, List<Widget> hijos) => Card(
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
              child: Text(t, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5, letterSpacing: 1, color: cs.primary)),
            ),
            for (var i = 0; i < hijos.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 56),
              hijos[i],
            ],
          ]),
        );
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Row(children: [Icon(Icons.settings), SizedBox(width: 10), Text('Ajustes')]),
      ),
      body: ListenableBuilder(
        listenable: appState,
        builder: (context, _) {
          final p = appState.prefs;
          return ListView(padding: const EdgeInsets.only(top: 6, bottom: 24), children: [
            grupo('TRABAJO', [
              item(Icons.photo_library_outlined, 'Evidencias fotográficas',
                  'Galería de liberaciones y observaciones · fotos pendientes de envío', () => _push(context, const EvidenciasScreen())),
              item(Icons.history, 'Historial de liberaciones', 'Registradas desde la app, con su resultado', () => _push(context, const HistorialScreen())),
              item(Icons.star_outline, 'OT en seguimiento', '${p.otSeguimiento.length} OT marcadas en este teléfono', () {
                final ots = p.otSeguimiento;
                if (ots.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Marque una OT con la estrella en el detalle de la solicitud.')));
                  return;
                }
                _push(context, SolicitudesScreen(titulo: 'OT en seguimiento', inicial: Filtro(ots: Set.of(ots))));
              }),
              item(Icons.table_chart_outlined, 'Excel oficial de PCP', 'Abrir el registro original (solo lectura desde aquí)', () async {
                final ok = await launchUrl(Uri.parse(kExcelOficialUrl), mode: LaunchMode.externalApplication);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No hay una aplicación para abrir el enlace.')));
                }
              }),
            ]),
            grupo('NOTIFICACIONES Y DETECCIÓN', [
              item(Icons.notifications_outlined, 'Notificaciones', 'Solicitudes detectadas y tipos de aviso', () => _push(context, const NotificacionesScreen())),
              item(Icons.schedule, 'Horario de detección',
                  p.horarioActivo ? '${fmtMinutos(p.horarioInicio)} – ${fmtMinutos(p.horarioFin)} (hora de Perú)' : 'Desactivado: detecta todo el día',
                  () => _push(context, const AjustesScreen(seccion: SeccionAjustes.horario))),
            ]),
            grupo('PREFERENCIAS', [
              item(Icons.palette_outlined, 'Tema y apariencia', '${paletas[p.tema]?.nombre ?? 'COMESA'} · texto, densidad, animaciones',
                  () => _push(context, const AjustesScreen(seccion: SeccionAjustes.apariencia))),
              item(Icons.tune, 'Preferencias de uso', 'Inspector activo, pantalla inicial, ventana de pendientes, Dashboard',
                  () => _push(context, const AjustesScreen())),
            ]),
            grupo('SISTEMA Y SEGURIDAD', [
              item(Icons.shield_outlined, 'Respaldos', 'Ubicación, integridad y verificación', () => _push(context, const RespaldosScreen())),
              item(Icons.monitor_heart_outlined, 'Diagnóstico', 'Producción, sincronización, versiones e informe', () => _push(context, const DiagnosticoScreen())),
              item(Icons.info_outline, 'Acerca de', 'COMESA QUALITY CONTROL v$kAppVersion · conexión y administración',
                  () => _push(context, const AjustesScreen(seccion: SeccionAjustes.sistema))),
            ]),
          ]);
        },
      ),
    );
  }
}
