// v1.9.0 · Panel «Liberaciones en envío» (arriba de Pendientes y en el detalle).
// Muestra, sin bloquear al inspector, cada liberación guardada en el teléfono hasta que el servidor responde:
// en cola / enviando / sin respuesta (reintento automático) / confirmada / no registrada / interrumpida.
import 'dart:async';

import 'package:flutter/material.dart';

import '../cola_liberaciones.dart';
import '../liberaciones_servicio.dart';
import '../main.dart';
import '../screens/detalle.dart';
import '../theme.dart';

/// Confirmadas que se siguen mostrando unos segundos (retroalimentación visual del resultado).
const kMostrarConfirmada = Duration(seconds: 12);

List<OperacionLiberacion> operacionesVisibles(List<OperacionLiberacion> ops, DateTime ahora) => ops
    .where((o) =>
        o.enCurso ||
        o.requiereAtencion ||
        (o.estado == EstadoOp.confirmada && o.confirmada != null && ahora.difference(o.confirmada!) < kMostrarConfirmada))
    .toList();

Color colorOperacion(OperacionLiberacion o) => switch (o.estado) {
      EstadoOp.confirmada => o.conAlerta ? const Color(0xFFB45309) : verdeComesa,
      EstadoOp.rechazada || EstadoOp.interrumpida => rojo,
      EstadoOp.pendiente when o.intentos > 0 => const Color(0xFFB45309),
      EstadoOp.confirmando => const Color(0xFFB45309),
      _ => azulMedio,
    };

class PanelEnvios extends StatefulWidget {
  const PanelEnvios({super.key});
  @override
  State<PanelEnvios> createState() => _PanelEnviosState();
}

class _PanelEnviosState extends State<PanelEnvios> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && operacionesVisibles(colaLiberaciones.operaciones, DateTime.now()).isNotEmpty) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: colaLiberaciones,
      builder: (context, _) {
        final ops = operacionesVisibles(colaLiberaciones.operaciones, DateTime.now());
        if (ops.isEmpty) return const SizedBox.shrink();
        final enviando = ops.where((o) => o.enCurso).length;
        return Card(
          key: const ValueKey('panel_envios'),
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Row(children: [
                if (enviando > 0)
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2.2))
                else
                  const Icon(Icons.cloud_done_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(enviando > 0 ? 'LIBERACIONES EN ENVÍO ($enviando)' : 'RESULTADO DE LIBERACIONES',
                      style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: .5, fontSize: 12.5)),
                ),
              ]),
            ),
            for (final o in ops) FilaOperacion(o: o),
            const SizedBox(height: 4),
          ]),
        );
      },
    );
  }
}

class FilaOperacion extends StatelessWidget {
  final OperacionLiberacion o;
  const FilaOperacion({super.key, required this.o});

  String _cant(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  Widget build(BuildContext context) {
    final col = colorOperacion(o);
    final suave = Theme.of(context).colorScheme.onSurfaceVariant;
    final detalle = [
      'Lib ${_cant(o.cantLiberada)}${o.cantObservada > 0 ? ' · Obs ${_cant(o.cantObservada)}' : ''}',
      if (o.fotosLib.length + o.fotosObs.length > 0) '${o.fotosLib.length + o.fotosObs.length} foto(s)',
      if ((o.requiereAtencion || o.estado == EstadoOp.confirmando) && o.mensaje.isNotEmpty) o.mensaje,
    ].join(' · ');
    return Container(
      key: ValueKey('op_${o.idOperacion}'),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: col, width: 4))),
      margin: const EdgeInsets.fromLTRB(10, 3, 10, 3),
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${o.ot}  ${o.codigo}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
            Text(etiquetaOperacion(o, DateTime.now()), style: TextStyle(color: col, fontWeight: FontWeight.w800, fontSize: 12)),
            Text(detalle, maxLines: (o.requiereAtencion || o.estado == EstadoOp.confirmando) ? 3 : 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: suave)),
          ]),
        ),
        if (o.estado == EstadoOp.rechazada) ...[
          IconButton(
            tooltip: 'Abrir la solicitud',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: o.idRegistro, fila: o.fila))),
          ),
          IconButton(
            tooltip: 'Descartar',
            icon: const Icon(Icons.close),
            onPressed: () => colaLiberaciones.descartar(o.idOperacion),
          ),
        ] else if (o.estado == EstadoOp.interrumpida)
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: o.idRegistro, fila: o.fila))),
            child: const Text('REVISAR'),
          )
        else if (o.estado == EstadoOp.confirmando)
          // v1.9.1 · Sin «Descartar»: hasta saber si el servidor escribió, la operación y sus fotos se conservan.
          TextButton(onPressed: () => colaLiberaciones.reintentar(o.idOperacion), child: const Text('VERIFICAR'))
        else if (o.estado == EstadoOp.pendiente && o.intentos > 0)
          TextButton(onPressed: () => colaLiberaciones.reintentar(o.idOperacion), child: const Text('REINTENTAR'))
        else if (o.estado == EstadoOp.confirmada)
          Icon(o.conAlerta ? Icons.warning_amber : Icons.check_circle, color: col),
      ]),
    );
  }
}
