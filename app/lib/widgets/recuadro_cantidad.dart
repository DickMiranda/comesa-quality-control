// v1.8.4 · Recuadro compacto de cantidad (Pendientes y formulario de liberación).
import 'package:flutter/material.dart';

import '../theme.dart';

/// Recuadro pequeño y visible con la CANTIDAD solicitada.
class RecuadroCantidad extends StatelessWidget {
  final String cantidad;
  final Color color;
  const RecuadroCantidad({super.key, required this.cantidad, required this.color});
  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('recuadro_cantidad'),
        constraints: const BoxConstraints(minWidth: 40),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withOpacity(.14),
          border: Border.all(color: color, width: 1.4),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(cantidad.isEmpty ? '—' : cantidad,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, height: 1.1, color: tonoLegible(context, color))),
          Text('CANT', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: .5, color: tonoLegible(context, color))),
        ]),
      );
}
