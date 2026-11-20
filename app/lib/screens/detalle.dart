import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../theme.dart';
import 'liberar.dart';

/// Campos que administra Control de Calidad (se resaltan en verde).
const camposQc = {'CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'};

class DetalleScreen extends StatelessWidget {
  final String? id;
  final int fila;
  const DetalleScreen({super.key, required this.id, required this.fila});

  Solicitud? _buscar(SheetData d) {
    for (final s in d.filas) {
      if (id != null ? s.id == id : s.fila == fila) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        final s = d == null ? null : _buscar(d);
        if (d == null || s == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Detalle')),
            body: const Center(child: Text('La solicitud ya no está en el Excel. Actualice la lista.')),
          );
        }
        final bloqueo = !d.escrituraHabilitada
            ? 'Escritura bloqueada: columnas no reconocidas (${d.faltantesEscritura.join(', ')}).'
            : (s.id == null || !s.lista)
                ? 'Solicitud incompleta (falta OT, código o cantidad). Espere a que PCP la complete.'
                : null;
        return Scaffold(
          appBar: AppBar(title: Text('OT ${d.val(s, 'OT')}')),
          body: ListView(padding: const EdgeInsets.only(bottom: 110), children: [
            Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: azulComesa, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(iconoCategoria(s.categoria), color: Colors.white),
                  const SizedBox(width: 8),
                  Text(nombreCategoria(s.categoria), style: const TextStyle(color: Colors.white70)),
                  const Spacer(),
                  EstadoChip(s.estado, d.val(s, 'ESTADO')),
                ]),
                const SizedBox(height: 10),
                Text(d.val(s, 'CODIGO'), style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(d.val(s, 'DESCRIPCION'), style: const TextStyle(color: Colors.white, fontSize: 15)),
                const SizedBox(height: 12),
                Row(children: [
                  _big('Solicitada', d.val(s, 'CANT')),
                  _big('Liberada', d.val(s, 'CANT_LIB')),
                  _big('Observada', d.val(s, 'CANT_OBS')),
                ]),
              ]),
            ),
            if (bloqueo != null)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: rojo.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [const Icon(Icons.block, color: rojo), const SizedBox(width: 8), Expanded(child: Text(bloqueo))]),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('TODOS LOS CAMPOS DEL EXCEL · FILA ${s.fila}',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 1, color: Theme.of(context).colorScheme.primary)),
            ),
            Card(
              child: Column(children: [
                for (final c in d.columnas)
                  if (c.indice < s.v.length)
                    Container(
                      color: camposQc.contains(c.campo) ? verdeComesa.withOpacity(.08) : null,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(
                          width: 140,
                          child: Row(children: [
                            if (camposQc.contains(c.campo)) const Icon(Icons.verified_user, size: 14, color: verdeComesa),
                            if (camposQc.contains(c.campo)) const SizedBox(width: 4),
                            Flexible(child: Text(c.nombre, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                          ]),
                        ),
                        Expanded(child: SelectableText(s.v[c.indice].isEmpty ? '—' : s.v[c.indice])),
                      ]),
                    ),
              ]),
            ),
          ]),
          floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
          floatingActionButton: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.fact_check, size: 26),
                label: const Text('REGISTRAR LIBERACIÓN'),
                onPressed: bloqueo != null
                    ? null
                    : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiberarScreen(d: d, s: s))),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _big(String label, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          Text(v.isEmpty ? '0' : v, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        ]),
      );
}
