// v1.7 · Filtro compacto por sector y área (Pendientes, ventana de pendientes y Liberaciones).
// Solo filtra lo que se MUESTRA: nunca cambia ni oculta datos del Excel. Lo que queda fuera del
// filtro se cuenta siempre debajo, para que ninguna solicitud desaparezca sin aviso.
import 'package:flutter/material.dart';

import '../models.dart';
import '../procesos.dart';
import '../theme.dart';

/// Selección de sectores del filtro, en orden.
const sectoresFiltro = [Categoria.fundicion, Categoria.metalmecanica];

String nombreCortoSector(Categoria c) => switch (c) {
      Categoria.fundicion => 'Fundición',
      Categoria.metalmecanica => 'Metalmecánica',
      Categoria.sinClasificar => 'Sin clasificar',
      Categoria.excluida => 'Terceros / Almacén',
    };

/// Operaciones puras sobre la selección (probadas en test).
Set<String> alternarSector(Set<String> sel, Categoria c) {
  final claves = areasDeSector(c);
  final todas = claves.every(sel.contains);
  return todas ? (Set.of(sel)..removeAll(claves)) : (Set.of(sel)..addAll(claves));
}

Set<String> alternarArea(Set<String> sel, String clave) =>
    sel.contains(clave) ? (Set.of(sel)..remove(clave)) : (Set.of(sel)..add(clave));

/// Solicitudes que quedan fuera de la selección, por sector (para el aviso inferior).
Map<Categoria, int> fueraDelFiltro(Map<String, int> conteo, Set<String> sel) {
  final m = <Categoria, int>{};
  conteo.forEach((k, n) {
    if (n > 0 && !sel.contains(k)) {
      final c = areaPorClave(k).sector;
      m[c] = (m[c] ?? 0) + n;
    }
  });
  return m;
}

class FiltroAreasBar extends StatefulWidget {
  final Set<String> seleccion;
  final Map<String, int> conteo;
  final ValueChanged<Set<String>> alCambiar;
  const FiltroAreasBar({super.key, required this.seleccion, required this.conteo, required this.alCambiar});

  @override
  State<FiltroAreasBar> createState() => _FiltroAreasBarState();
}

class _FiltroAreasBarState extends State<FiltroAreasBar> {
  bool _abierto = false;

  int _n(Iterable<String> claves) => claves.fold(0, (a, k) => a + (widget.conteo[k] ?? 0));

  @override
  Widget build(BuildContext context) {
    final sel = widget.seleccion;
    final cs = Theme.of(context).colorScheme;
    final esElegibles = sel.length == areasElegibles.length && sel.containsAll(areasElegibles);
    final esTodo = areas.every((a) => sel.contains(a.clave));
    final fuera = fueraDelFiltro(widget.conteo, sel);
    final nFuera = fuera.values.fold(0, (a, b) => a + b);

    Widget chipSector(Categoria c) {
      final claves = areasDeSector(c);
      final marcadas = claves.where(sel.contains).length;
      final todas = marcadas == claves.length;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: FilterChip(
          visualDensity: VisualDensity.compact,
          avatar: Icon(todas ? Icons.check_box : (marcadas > 0 ? Icons.indeterminate_check_box : Icons.check_box_outline_blank), size: 18),
          showCheckmark: false,
          selected: marcadas > 0,
          label: Text('${nombreCortoSector(c)} · ${_n(claves)}'),
          onSelected: (_) => widget.alCambiar(alternarSector(sel, c)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final c in sectoresFiltro) chipSector(c),
            ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(_abierto ? Icons.expand_less : Icons.tune, size: 18),
              label: Text(_abierto ? 'Ocultar áreas' : 'Áreas'),
              onPressed: () => setState(() => _abierto = !_abierto),
            ),
          ]),
        ),
        if (_abierto) ...[
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 2, children: [
            for (final a in areas)
              if (a.sector != Categoria.sinClasificar && a.sector != Categoria.excluida || (widget.conteo[a.clave] ?? 0) > 0)
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  selected: sel.contains(a.clave),
                  label: Text('${a.nombre} · ${widget.conteo[a.clave] ?? 0}'),
                  onSelected: (_) => widget.alCambiar(alternarArea(sel, a.clave)),
                ),
          ]),
          Wrap(spacing: 6, children: [
            TextButton.icon(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: esElegibles ? null : () => widget.alCambiar(Set.of(areasElegibles)),
              icon: const Icon(Icons.done_all, size: 18),
              label: const Text('Todas las elegibles'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: esTodo ? null : () => widget.alCambiar({for (final a in areas) a.clave}),
              icon: const Icon(Icons.select_all, size: 18),
              label: const Text('Incluir todo'),
            ),
          ]),
        ],
        if (nFuera > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'Fuera del filtro: $nFuera (${fuera.entries.map((e) => '${nombreCortoSector(e.key)} ${e.value}').join(' · ')})',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ),
        if (sel.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text('Ningún área seleccionada.', style: TextStyle(fontSize: 11.5, color: ambar)),
          ),
      ]),
    );
  }
}
