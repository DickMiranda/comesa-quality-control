// v1.4.0 · Menú «Más» (teléfonos): Historial, Notificaciones, Ajustes y herramientas de supervisión.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constantes.dart';
import '../main.dart';
import '../state.dart';
import '../theme.dart';
import 'ajustes.dart';
import 'diagnostico.dart';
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
    Widget item(IconData i, String t, String sub, VoidCallback on, {Color? c}) => Card(
          child: ListTile(
            leading: CircleAvatar(backgroundColor: c ?? azulComesa, child: Icon(i, color: Colors.white)),
            title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(sub),
            trailing: const Icon(Icons.chevron_right),
            onTap: on,
          ),
        );
    Widget sec(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
          child: Text(t, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1, color: Theme.of(context).colorScheme.primary)),
        );
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false, title: const Text('Más opciones')),
      body: ListenableBuilder(
        listenable: appState,
        builder: (context, _) => ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          sec('OPERACIÓN'),
          item(Icons.history, 'Historial', 'Liberaciones registradas desde la app', () => _push(context, const HistorialScreen())),
          item(Icons.notifications, 'Notificaciones', 'Solicitudes detectadas y preferencias de avisos', () => _push(context, const NotificacionesScreen())),
          item(Icons.star, 'OT en seguimiento', '${appState.prefs.otSeguimiento.length} OT marcadas en este teléfono', () {
            final ots = appState.prefs.otSeguimiento;
            if (ots.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Marque una OT con la estrella en el detalle de la solicitud.')));
              return;
            }
            _push(context, SolicitudesScreen(titulo: 'OT en seguimiento', inicial: Filtro(ots: Set.of(ots))));
          }, c: ambar),
          sec('SUPERVISIÓN Y SEGURIDAD'),
          item(Icons.insights, 'Dashboard gerencial', 'KPI, gráficos y reporte PDF / Excel', () => onIr(3), c: verdeComesa),
          item(Icons.shield, 'Seguridad y copias de respaldo', 'Ubicación real, integridad y retención', () => _push(context, const RespaldosScreen())),
          item(Icons.monitor_heart, 'Diagnóstico del sistema', 'Estado de producción, Firebase, sincronización e informe', () => _push(context, const DiagnosticoScreen())),
          item(Icons.table_chart, 'Excel oficial de PCP', 'Abrir el registro original de solicitudes de liberación', () async {
            final ok = await launchUrl(Uri.parse(kExcelOficialUrl), mode: LaunchMode.externalApplication);
            if (!ok && context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No hay una aplicación para abrir el enlace.')));
          }, c: verdeComesa),
          sec('CONFIGURACIÓN'),
          item(Icons.settings, 'Ajustes', 'Perfil, inicio, apariencia, sincronización y administración', () => _push(context, const AjustesScreen())),
        ]),
      ),
    );
  }
}
