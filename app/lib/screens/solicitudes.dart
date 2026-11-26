import 'dart:async';
import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../procesos.dart';
import '../widgets/estado_sync.dart';
import '../widgets/filtro_areas.dart';
import 'dashboard.dart';
import 'detalle.dart';

class SolicitudesScreen extends StatefulWidget {
  final String titulo;
  final Filtro inicial;
  final bool enTab;
  const SolicitudesScreen({super.key, required this.titulo, required this.inicial, this.enTab = false});

  @override
  State<SolicitudesScreen> createState() => _SolicitudesScreenState();
}

class _SolicitudesScreenState extends State<SolicitudesScreen> {
  late Filtro f = widget.inicial;
  final _buscar = TextEditingController();
  int _limite = 60;
  Timer? _reloj; // v1.8.4: el color de los pendientes cambia solo al cumplir 24 h

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(minutes: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    _buscar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        // v1.7: en la pestaña Liberaciones se aplican las áreas elegidas (recordadas en el teléfono).
        // Las listas abiertas desde un aviso, una OT o un acceso directo no se recortan por área.
        if (widget.enTab) f.areas = appState.areasLiberaciones;
        final lista = d == null ? <Solicitud>[] : f.aplicar(d);
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.enTab,
            title: Text(widget.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Ordenar',
                icon: const Icon(Icons.sort),
                onPressed: () => _ordenar(context),
              ),
              IconButton(
                tooltip: 'Filtros',
                icon: Badge(
                  isLabelVisible: f.activos > 0,
                  label: Text('${f.activos}'),
                  child: const Icon(Icons.filter_alt),
                ),
                onPressed: d == null ? null : () => _filtros(context, d),
              ),
              const BotonSync(),
            ],
          ),
          body: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: TextField(
                controller: _buscar,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Buscar OT, código, descripción, cliente…',
                  suffixIcon: _buscar.text.isEmpty
                      ? null
                      : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() {
                            _buscar.clear();
                            f.texto = '';
                          })),
                ),
                onChanged: (t) => setState(() {
                  f.texto = t;
                  _limite = 60;
                }),
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final e in [EstadoQC.pendiente, EstadoQC.liberado, EstadoQC.observado])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        avatar: Icon(iconoEstado(e), size: 16, color: colorEstado(e)),
                        label: Text(nombreEstado(e)),
                        selected: f.estado == e,
                        onSelected: (v) => setState(() => f.estado = v ? e : null),
                      ),
                    ),
                  if (!widget.enTab)
                    for (final c in Categoria.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          avatar: Icon(iconoCategoria(c), size: 16),
                          label: Text(nombreCategoria(c)),
                          selected: f.categoria == c,
                          onSelected: (v) => setState(() => f.categoria = v ? c : null),
                        ),
                      ),
                  FilterChip(
                    avatar: const Icon(Icons.fiber_new, size: 16),
                    label: const Text('Nuevas'),
                    selected: f.soloNuevas,
                    onSelected: (v) => setState(() => f.soloNuevas = v),
                  ),
                ],
              ),
            ),
            if (widget.enTab && d != null)
              FiltroAreasBar(
                seleccion: appState.areasLiberaciones,
                conteo: contarPorArea((Filtro(estado: f.estado, soloNuevas: f.soloNuevas, texto: f.texto, campos: f.campos)).aplicar(d)),
                alCambiar: (sel) {
                  _limite = 60;
                  appState.setAreasLiberaciones(sel);
                },
              ),
            const SyncBanner(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: Row(children: [
                Text('${lista.length} resultados', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const Spacer(),
                Text(ordenes[f.orden] ?? '', style: const TextStyle(fontSize: 12)),
              ]),
            ),
            Expanded(
              child: d == null
                  ? const Center(child: Text('Sin datos. Sincronice o configure la conexión.'))
                  : RefreshIndicator(
                      onRefresh: () => appState.refresh(),
                      child: lista.isEmpty
                          ? ListView(children: const [SizedBox(height: 80), Center(child: Text('No hay solicitudes con estos filtros.'))])
                          : ListView.builder(
                              itemCount: lista.length > _limite ? _limite + 1 : lista.length,
                              itemBuilder: (context, i) {
                                if (i == _limite) {
                                  return Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: OutlinedButton(
                                      onPressed: () => setState(() => _limite += 100),
                                      child: Text('Mostrar más (${lista.length - _limite} restantes)'),
                                    ),
                                  );
                                }
                                return SolicitudCard(d: d, s: lista[i]);
                              },
                            ),
                    ),
            ),
          ]),
        );
      },
    );
  }

  void _ordenar(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Ordenar por', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final e in ordenes.entries)
            ListTile(
              leading: Icon(f.orden == e.key ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text(e.value),
              onTap: () {
                setState(() => f.orden = e.key);
                Navigator.pop(ctx);
              },
            ),
        ]),
      ),
    );
  }

  void _filtros(BuildContext context, SheetData d) async {
    final ctrls = {for (final k in camposFiltro.keys) k: TextEditingController(text: f.campos[k] ?? '')};
    final aplicar = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: .85,
          builder: (ctx, sc) => ListView(controller: sc, padding: const EdgeInsets.all(16), children: [
            Row(children: [
              const Icon(Icons.filter_alt),
              const SizedBox(width: 8),
              const Text('Filtros', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const Spacer(),
              TextButton(onPressed: () {
                for (final c in ctrls.values) {
                  c.clear();
                }
              }, child: const Text('Limpiar')),
            ]),
            const SizedBox(height: 8),
            for (final e in camposFiltro.entries)
              if (d.campos.containsKey(e.key))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _CampoFiltro(label: e.value, ctrl: ctrls[e.key]!, opciones: _distintos(d, e.key)),
                ),
            FilledButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('APLICAR FILTROS'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ]),
        ),
      ),
    );
    if (aplicar == true) {
      setState(() {
        f.campos = {for (final e in ctrls.entries) e.key: e.value.text.trim()};
        _limite = 60;
      });
    }
  }

  List<String> _distintos(SheetData d, String campo) {
    final cnt = <String, int>{};
    for (final s in d.filas) {
      final v = d.val(s, campo);
      if (v.isNotEmpty) cnt[v] = (cnt[v] ?? 0) + 1;
    }
    final l = cnt.keys.toList()..sort((a, b) => cnt[b]!.compareTo(cnt[a]!));
    return l.take(40).toList();
  }
}

class _CampoFiltro extends StatelessWidget {
  final String label;
  final TextEditingController ctrl;
  final List<String> opciones;
  const _CampoFiltro({required this.label, required this.ctrl, required this.opciones});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: ctrl,
      decoration: InputDecoration(
        labelText: label,
        hintText: 'Contiene…',
        suffixIcon: opciones.isEmpty
            ? null
            : PopupMenuButton<String>(
                icon: const Icon(Icons.arrow_drop_down),
                onSelected: (v) => ctrl.text = v,
                itemBuilder: (_) => opciones.map((o) => PopupMenuItem(value: o, child: Text(o))).toList(),
              ),
      ),
    );
  }
}

class SolicitudCard extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  const SolicitudCard({super.key, required this.d, required this.s});

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: s.id, fila: s.fila))),
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: colorSemaforo(s.estado, antiguedad(d, s, DateTime.now().toUtc())?.$1), width: 5))),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(iconoCategoria(s.categoria), size: 18, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 6),
              Expanded(child: TextoOtCod(ot: d.val(s, 'OT'), cod: d.val(s, 'CODIGO'), tamano: 14.5)),
              if (s.nuevo)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFF0277BD), borderRadius: BorderRadius.circular(6)),
                  child: Text('NUEVO', style: TextStyle(color: sobre(const Color(0xFF0277BD)), fontSize: 10, fontWeight: FontWeight.w800)),
                ),
              EstadoChip(s.estado, d.val(s, 'ESTADO')),
            ]),
            const SizedBox(height: 6),
            Text(d.val(s, 'DESCRIPCION').isEmpty ? '(sin descripción)' : d.val(s, 'DESCRIPCION'),
                maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            Wrap(spacing: 14, runSpacing: 4, children: [
              _dato(Icons.inventory_2_outlined, 'Cant. ${d.val(s, 'CANT')}', muted),
              if (d.val(s, 'CANT_LIB').isNotEmpty) _dato(Icons.verified, 'Lib. ${d.val(s, 'CANT_LIB')}', muted),
              if (d.val(s, 'CANT_OBS').isNotEmpty) _dato(Icons.report_problem, 'Obs. ${d.val(s, 'CANT_OBS')}', muted),
              _dato(Icons.settings_suggest, areaPorClave(s.area).nombre, muted),
              if (d.val(s, 'UBICACION').isNotEmpty) _dato(Icons.place_outlined, d.val(s, 'UBICACION'), muted),
              _dato(Icons.event, d.val(s, 'FECHA'), muted),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _dato(IconData i, String t, TextStyle? st) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 14, color: st?.color),
        const SizedBox(width: 3),
        Text(t, style: st),
      ]);
}
