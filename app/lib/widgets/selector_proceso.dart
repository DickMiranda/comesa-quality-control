// v1.6 · Selector de proceso con contadores de pendientes (Inicio y Pendientes).
import 'package:flutter/material.dart';

import '../main.dart';
import '../procesos.dart';
import '../theme.dart';

IconData iconoSeleccion(SeleccionProceso s) => switch (s) {
      SeleccionProceso.fundicion => Icons.local_fire_department,
      SeleccionProceso.metalmecanica => Icons.precision_manufacturing,
      SeleccionProceso.todas => Icons.list_alt,
      SeleccionProceso.sinClasificar => Icons.help_outline,
    };

/// Orden visual aprobado: FUNDICIÓN · METAL MECÁNICA · TODAS · SIN CLASIFICAR.
const ordenSeleccion = [
  SeleccionProceso.fundicion,
  SeleccionProceso.metalmecanica,
  SeleccionProceso.todas,
  SeleccionProceso.sinClasificar,
];

/// Tarjetas grandes (Inicio). Al tocar: guarda la selección y llama a [alElegir].
class TarjetasProceso extends StatelessWidget {
  final ConteoProcesos conteo;
  final ValueChanged<SeleccionProceso> alElegir;
  const TarjetasProceso({super.key, required this.conteo, required this.alElegir});

  @override
  Widget build(BuildContext context) {
    final sel = appState.proceso;
    final sinConfirmar = appState.datosSinConfirmar;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 2.1,
        children: [
          for (final s in ordenSeleccion)
            Card(
              key: ValueKey('proceso_${s.name}'),
              margin: const EdgeInsets.all(5),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                    color: s == sel ? azulComesa : Theme.of(context).dividerColor.withOpacity(.4), width: s == sel ? 2.5 : 1),
              ),
              child: InkWell(
                onTap: () {
                  appState.setProceso(s);
                  alElegir(s);
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Row(children: [
                      Icon(iconoSeleccion(s), size: 20, color: s == SeleccionProceso.sinClasificar ? Colors.blueGrey : azulComesa),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(nombresSeleccion[s]!,
                            overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                      ),
                    ]),
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('${conteo.de(s)}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(sinConfirmar ? 'pendientes\nsin confirmar' : 'pendientes',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, height: 1.1, color: sinConfirmar ? ambar : null, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Selector compacto (pantalla Pendientes): chips con contador.
class ChipsProceso extends StatelessWidget {
  final ConteoProcesos conteo;
  final ValueChanged<SeleccionProceso> alCambiar;
  const ChipsProceso({super.key, required this.conteo, required this.alCambiar});

  @override
  Widget build(BuildContext context) {
    final sel = appState.proceso;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(children: [
        for (final s in ordenSeleccion)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: ValueKey('chip_${s.name}'),
              avatar: Icon(iconoSeleccion(s), size: 16),
              label: Text('${nombresSeleccion[s]} · ${conteo.de(s)}'),
              selected: s == sel,
              onSelected: (_) {
                appState.setProceso(s);
                alCambiar(s);
              },
            ),
          ),
      ]),
    );
  }
}

/// Nota obligatoria: el catálogo es exacto y el Dashboard gerencial usa otra regla (backend).
const notaCatalogoProcesos =
    'Clasificación exacta por la columna PROCESO: solo «Acabados - Fundición» = Fundición y «Montaje» = Metal mecánica. '
    'Los demás valores quedan en SIN CLASIFICAR. Puede diferir del Dashboard gerencial, que usa otra regla.';
