import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets/estado_sync.dart';
import '../widgets/pendientes_modal.dart' show pendientesOrdenadas;
import 'ajustes.dart';
import 'detalle.dart';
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
            actions: const [BotonSync()],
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
                  ..._resumen(context, d),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// v1.9.1 · Inicio: primero lo que hay que hacer (pendientes y las más antiguas), luego las cifras y los accesos.
  List<Widget> _resumen(BuildContext context, SheetData d) {
    final pend = pendientesOrdenadas(d, DateTime.now().toUtc());
    int cat(Categoria c) => pend.where((x) => x.$1.categoria == c).length;
    final urgentes = pend.where((x) => (x.$2?.$1.inHours ?? 0) >= kHorasAlerta).length;
    void verPendientes() => onIrPendientes != null ? onIrPendientes!() : _abrir(context, 'Pendientes', Filtro(estado: EstadoQC.pendiente));
    final cifras = [
      _Cifra('Liberadas hoy', d.liberacionesHoy, Icons.today, verdeComesa, null),
      _Cifra('Nuevas 24 h', d.nuevas, Icons.notifications_active, const Color(0xFF0288D1),
          () => _abrir(context, 'Nuevas solicitudes', Filtro(soloNuevas: true))),
      _Cifra('Observadas', d.contar(EstadoQC.observado), Icons.report_problem, rojo,
          () => _abrir(context, 'Observadas', Filtro(estado: EstadoQC.observado))),
    ];
    return [
      _TarjetaPendientes(
        total: pend.length,
        urgentes: urgentes,
        areas: [for (final c in Categoria.values) if (cat(c) > 0) (c, cat(c))],
        onTap: verPendientes,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in cifras) Expanded(child: c)]),
        ),
      ),
      if (pend.isNotEmpty) ...[
        const _Seccion('Las que más esperan'),
        for (final (s, edad) in pend.take(3)) _Urgente(d: d, s: s, edad: edad?.$1),
      ],
      const _Seccion('Consultar'),
      if (appState.prefs.otSeguimiento.isNotEmpty)
        _Acceso(Icons.star, 'OT en seguimiento', d.filas.where((s) => appState.prefs.otSeguimiento.contains(d.val(s, 'OT'))).length,
            () => _abrir(context, 'OT en seguimiento', Filtro(ots: Set.of(appState.prefs.otSeguimiento)))),
      _Acceso(Icons.assignment, 'Todas las solicitudes', d.filas.length, onIrSolicitudes),
      _Acceso(Icons.verified, 'Liberadas', d.contar(EstadoQC.liberado),
          () => _abrir(context, 'Liberadas', Filtro(estado: EstadoQC.liberado))),
      for (final c in Categoria.values)
        if (d.filas.any((s) => s.categoria == c))
          _Acceso(iconoCategoria(c), nombreCategoria(c), d.filas.where((s) => s.categoria == c).length,
              () => _abrir(context, nombreCategoria(c), Filtro(categoria: c))),
    ];
  }

  Widget _encabezado(BuildContext context, SheetData d) {
    final hoy = ahoraPeru();
    const dias = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    const meses = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'setiembre', 'octubre', 'noviembre', 'diciembre'];
    final dia = dias[hoy.weekday - 1];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TituloAjustado('${dia[0].toUpperCase()}${dia.substring(1)} ${hoy.day} de ${meses[hoy.month - 1]}',
                estilo: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
            // Con datos sin confirmar, el aviso de arriba ya dice lo mismo.
            if (!appState.datosSinConfirmar) const SizedBox(height: 6),
            if (!appState.datosSinConfirmar) const EstadoSyncChip(claro: false),
          ]),
        ),
        if (d.modo != 'PRODUCCION')
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: ambar, borderRadius: BorderRadius.circular(8)),
            child: const Text('MODO PRUEBA', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11, color: Colors.black)),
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
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AjustesScreen(seccion: SeccionAjustes.sistema))),
          ),
        ]),
      );
}

/// Tarjeta principal: cuántas piezas esperan, cuántas llevan 24 h o más y de qué área son.
class _TarjetaPendientes extends StatelessWidget {
  final int total, urgentes;
  final List<(Categoria, int)> areas;
  final VoidCallback onTap;
  const _TarjetaPendientes({required this.total, required this.urgentes, required this.areas, required this.onTap});

  Widget _pildora(IconData i, String t, Color fondo, Color texto) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: fondo, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, size: 15, color: texto),
          const SizedBox(width: 5),
          Flexible(child: Text(t, style: TextStyle(color: texto, fontWeight: FontWeight.w700, fontSize: 12.5))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    const blanco = Colors.white;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Material(
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: const BoxDecoration(gradient: LinearGradient(colors: [azulComesa, azulMedio], begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: InkWell(
            key: const ValueKey('inicio_pendientes'),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text('$total', style: TextStyle(color: total == 0 ? const Color(0xFF7EDCA3) : blanco, fontSize: 46, fontWeight: FontWeight.w900, height: 1.05)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      TituloAjustado(total == 1 ? 'pendiente de liberación' : 'pendientes de liberación',
                          estilo: const TextStyle(color: blanco, fontWeight: FontWeight.w700, fontSize: 16)),
                      // v1.5.1: nunca se presenta como actual una cifra que el servidor aún no confirmó.
                      if (appState.datosSinConfirmar)
                        const Text('por confirmar con el Excel', style: TextStyle(color: Color(0xFFFFD978), fontSize: 12, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right, color: blanco, size: 28),
                ]),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (urgentes > 0) _pildora(Icons.timer, '$urgentes con 24 h o más', const Color(0xFFE53935), blanco),
                  for (final (c, n) in areas)
                    _pildora(iconoCategoria(c), '${c == Categoria.metalmecanica ? 'Metalmecánica' : nombreCategoria(c)} $n', blanco.withOpacity(.14), blanco),
                  if (total == 0) _pildora(Icons.check_circle, 'Sin piezas en espera', blanco.withOpacity(.14), blanco),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cifra compacta (tres por fila).
class _Cifra extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  const _Cifra(this.label, this.value, this.icon, this.color, this.onTap);

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.all(4),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: tonoLegible(context, color), size: 20),
              const SizedBox(height: 6),
              TituloAjustado('$value', estilo: const TextStyle(fontWeight: FontWeight.w900, fontSize: 24, height: 1.1)),
              TituloAjustado(label, estilo: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
            ]),
          ),
        ),
      );
}

/// Una de las solicitudes que más tiempo llevan esperando: un toque abre su detalle.
class _Urgente extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  final Duration? edad;
  const _Urgente({required this.d, required this.s, required this.edad});

  @override
  Widget build(BuildContext context) {
    final c = colorSemaforo(EstadoQC.pendiente, edad);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: s.id, fila: s.fila))),
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: c, width: 5))),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextoOtCod(ot: d.val(s, 'OT'), cod: d.val(s, 'CODIGO'), tamano: 14),
                if (d.val(s, 'DESCRIPCION').isNotEmpty)
                  Text(d.val(s, 'DESCRIPCION'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
              ]),
            ),
            const SizedBox(width: 10),
            Text(edad == null ? 'sin fecha' : textoDuracion(edad!),
                style: TextStyle(color: tonoLegible(context, c), fontWeight: FontWeight.w800, fontSize: 13)),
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
  final int count;
  final VoidCallback onTap;
  const _Acceso(this.icon, this.label, this.count, this.onTap);

  /// 3336 → «3 336» (espacio fino, como en el resto de la app en español).
  static String miles(int n) => '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => '\u00A0');

  @override
  Widget build(BuildContext context) {
    final tono = Theme.of(context).colorScheme.primary;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        dense: true,
        minVerticalPadding: 12,
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: tono.withOpacity(.10), borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, color: tono, size: 21),
        ),
        title: TituloAjustado(label, estilo: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(miles(count), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          const Icon(Icons.chevron_right),
        ]),
        onTap: onTap,
      ),
    );
  }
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
