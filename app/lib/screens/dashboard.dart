import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../procesos.dart';
import '../widgets/estado_sync.dart';
import '../widgets/selector_proceso.dart';
import 'ajustes.dart';
import 'solicitudes.dart';

class DashboardScreen extends StatelessWidget {
  final VoidCallback onIrSolicitudes;
  /// v1.6: abre la pestaña Pendientes con el proceso ya elegido.
  final VoidCallback? onIrPendientes;
  const DashboardScreen({super.key, required this.onIrSolicitudes, this.onIrPendientes});

  void _abrir(BuildContext context, String titulo, Filtro f) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SolicitudesScreen(titulo: titulo, inicial: f)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        return Scaffold(
          appBar: AppBar(
            title: const Row(children: [
              Icon(Icons.verified_user, color: verdeComesa),
              SizedBox(width: 10),
              Flexible(child: Text('COMESA QUALITY CONTROL', overflow: TextOverflow.ellipsis)),
            ]),
            actions: [
              const BotonSync(),
              IconButton(
                tooltip: 'Ajustes',
                icon: const Icon(Icons.settings),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AjustesScreen())),
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () => appState.refresh(),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                const SyncBanner(),
                if (d == null && (appState.loading || appState.cargandoCache))
                  _cargando(context)
                else if (d == null)
                  _vacio(context)
                else ...[
                  _encabezado(context, d),
                  // v1.6: pendientes por proceso (catálogo exacto). TODAS = suma de las tres categorías.
                  const _Seccion('Pendientes por proceso'),
                  TarjetasProceso(
                    conteo: contarPorProceso(pendientesValidas(d)),
                    alElegir: (s) => onIrPendientes != null
                        ? onIrPendientes!()
                        : _abrir(context, 'Pendientes · ${nombresSeleccion[s]}',
                            Filtro(estado: EstadoQC.pendiente, categoria: categoriaDe(s))),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 2, 16, 4),
                    child: Text(notaCatalogoProcesos, style: TextStyle(fontSize: 11.5)),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      childAspectRatio: 1.55,
                      children: [
                        _Kpi('Pendientes', d.contar(EstadoQC.pendiente), Icons.pending_actions, ambar,
                            () => _abrir(context, 'Pendientes', Filtro(estado: EstadoQC.pendiente))),
                        _Kpi('Liberadas', d.contar(EstadoQC.liberado), Icons.verified, verdeComesa,
                            () => _abrir(context, 'Liberadas', Filtro(estado: EstadoQC.liberado))),
                        _Kpi('Observadas', d.contar(EstadoQC.observado), Icons.report_problem, rojo,
                            () => _abrir(context, 'Observadas', Filtro(estado: EstadoQC.observado))),
                        _Kpi('Nuevas (24 h)', d.nuevas, Icons.notifications_active, Colors.lightBlue,
                            () => _abrir(context, 'Nuevas solicitudes', Filtro(soloNuevas: true))),
                      ],
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(backgroundColor: verdeComesa, child: Icon(Icons.today, color: Colors.white)),
                      title: const Text('Liberaciones del día (app)'),
                      trailing: Text('${d.liberacionesHoy}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const _Seccion('Accesos directos'),
                  if (appState.prefs.otSeguimiento.isNotEmpty)
                    _Acceso(Icons.star, 'OT en seguimiento', '${d.filas.where((s) => appState.prefs.otSeguimiento.contains(d.val(s, 'OT'))).length}',
                        () => _abrir(context, 'OT en seguimiento', Filtro(ots: Set.of(appState.prefs.otSeguimiento)))),
                  _Acceso(Icons.assignment, 'Todas las solicitudes', '${d.filas.length}', onIrSolicitudes),
                  for (final c in Categoria.values)
                    _Acceso(iconoCategoria(c), '${nombreCategoria(c)} (todas)', '${d.filas.where((s) => s.categoria == c).length}',
                        () => _abrir(context, nombreCategoria(c), Filtro(categoria: c))),
                  _Acceso(Icons.pending_actions, 'Pendientes', '${d.contar(EstadoQC.pendiente)}',
                      () => _abrir(context, 'Pendientes', Filtro(estado: EstadoQC.pendiente))),
                  _Acceso(Icons.verified, 'Liberados', '${d.contar(EstadoQC.liberado)}',
                      () => _abrir(context, 'Liberadas', Filtro(estado: EstadoQC.liberado))),
                  _Acceso(Icons.report_problem, 'Observados', '${d.contar(EstadoQC.observado)}',
                      () => _abrir(context, 'Observadas', Filtro(estado: EstadoQC.observado))),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _encabezado(BuildContext context, SheetData d) {
    final prueba = d.modo != 'PRODUCCION';
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [azulComesa, azulMedio]),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        const Icon(Icons.factory, color: Colors.white, size: 40),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Solicitudes de liberación · hoja ${d.hojaNombre}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            const EstadoSyncChip(),
          ]),
        ),
        if (prueba)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: ambar, borderRadius: BorderRadius.circular(8)),
            child: const Text('MODO PRUEBA', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11)),
          ),
      ]),
    );
  }

  /// v1.5.1: primera descarga (o lectura de la caché) en curso: la pantalla ya es utilizable.
  Widget _cargando(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(children: [
          const SizedBox(height: 8),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            appState.cargandoCache
                ? 'Cargando datos guardados en el teléfono…'
                : 'Descargando las solicitudes del servidor por primera vez.\nPuede tardar unos segundos.',
            textAlign: TextAlign.center,
          ),
        ]),
      );

  Widget _vacio(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(children: [
          const Icon(Icons.cloud_off, size: 64, color: Colors.grey),
          const SizedBox(height: 12),
          const Text('No hay datos todavía.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.settings),
            label: const Text('CONFIGURAR CONEXIÓN'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AjustesScreen())),
          ),
        ]),
      );
}

class _Kpi extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _Kpi(this.label, this.value, this.icon, this.color, this.onTap);

  /// v1.5.1: cifra de datos guardados que el servidor aún no confirmó.
  bool get _sinConfirmar => appState.datosSinConfirmar;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: color, width: 5))),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: 6),
              Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
            ]),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('$value', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
              if (_sinConfirmar) ...[
                const SizedBox(width: 6),
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text('sin confirmar', style: TextStyle(fontSize: 11, color: ambar, fontWeight: FontWeight.w600)),
                ),
              ],
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Seccion extends StatelessWidget {
  final String t;
  const _Seccion(this.t);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
        child: Text(t.toUpperCase(),
            style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1, fontSize: 12, color: Theme.of(context).colorScheme.primary)),
      );
}

class _Acceso extends StatelessWidget {
  final IconData icon;
  final String label;
  final String count;
  final VoidCallback onTap;
  const _Acceso(this.icon, this.label, this.count, this.onTap);
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          minVerticalPadding: 14,
          leading: CircleAvatar(backgroundColor: azulComesa, child: Icon(icon, color: Colors.white)),
          title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [Text(count), const Icon(Icons.chevron_right)]),
          onTap: onTap,
        ),
      );
}

/// Aviso de error de conexión o de datos en caché.
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        final msgs = <(IconData, Color, String)>[];
        if (d != null && !d.escrituraHabilitada) {
          msgs.add((Icons.block, rojo, 'Escritura bloqueada: no se reconocen las columnas ${d.faltantesEscritura.join(', ')} en el Excel.'));
        }
        for (final w in d?.advertencias ?? const <String>[]) {
          msgs.add((Icons.warning_amber, ambar, w));
        }
        return Column(
          children: <Widget>[const AvisoConexion()] +
              msgs
              .map((m) => Container(
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: m.$2.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      Icon(m.$1, color: m.$2),
                      const SizedBox(width: 10),
                      Expanded(child: Text(m.$3, style: const TextStyle(fontSize: 13))),
                    ]),
                  ))
              .toList(),
        );
      },
    );
  }
}
