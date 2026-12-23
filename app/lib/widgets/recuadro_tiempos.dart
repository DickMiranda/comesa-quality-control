// v1.8.4 · Recuadro compacto de tiempos: HORA EXCEL (declarada por PCP) y HORA DETECTADA (cuando COMESA QC la vio).
// Los detalles (diferencia, modificaciones detectadas, cambios vistos por este teléfono) quedan ocultos y se despliegan
// con el ícono de información. No se inventan horas: si un dato no existe, se indica brevemente.
import 'package:flutter/material.dart';

import '../etiquetas_tiempo.dart';
import '../main.dart';
import '../models.dart';

/// Texto de la HORA EXCEL (columnas A y B, escritas por PCP). Sin dato → «sin dato en el Excel».
String horaExcel(SheetData d, Solicitud s) {
  final t = [d.val(s, 'FECHA'), d.val(s, 'HORA_SOL')].where((x) => x.trim().isNotEmpty).join(' ');
  return t.isEmpty ? 'sin dato en el Excel' : t;
}

/// Texto de la HORA DETECTADA por COMESA QC (marca guardada en el servidor). Nunca la hora de sincronización.
String horaDetectada(Solicitud s) {
  if (s.lineaBase) return 'no disponible (ya existía)';
  if (s.detectado.trim().isEmpty) return 'no disponible';
  return fmtMarcaLima(s.detectado);
}

class RecuadroTiempos extends StatefulWidget {
  final SheetData d;
  final Solicitud s;
  const RecuadroTiempos({super.key, required this.d, required this.s});
  @override
  State<RecuadroTiempos> createState() => _RecuadroTiemposState();
}

class _RecuadroTiemposState extends State<RecuadroTiempos> {
  bool _abierto = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.d, s = widget.s;
    final cs = Theme.of(context).colorScheme;
    final etiqueta = TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: .4, color: cs.onSurfaceVariant);
    const valor = TextStyle(fontSize: 13, fontWeight: FontWeight.w700);
    Widget celda(String t, String v) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t, style: etiqueta), Text(v, style: valor)]),
        );
    return Container(
      key: const ValueKey('recuadro_tiempos'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
      decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          celda('HORA EXCEL', horaExcel(d, s)),
          celda('HORA DETECTADA', horaDetectada(s)),
          IconButton(
            key: const ValueKey('tiempos_info'),
            visualDensity: VisualDensity.compact,
            tooltip: _abierto ? 'Ocultar detalles' : 'Ver detalles',
            icon: Icon(_abierto ? Icons.expand_less : Icons.info_outline, size: 20),
            onPressed: () => setState(() => _abierto = !_abierto),
          ),
        ]),
        if (_abierto) _Detalles(d: d, s: s),
      ]),
    );
  }
}

class _Detalles extends StatelessWidget {
  final SheetData d;
  final Solicitud s;
  const _Detalles({required this.d, required this.s});

  @override
  Widget build(BuildContext context) {
    final suave = TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant);
    final retraso = s.lineaBase ? null : retrasoDeteccion(d.val(s, 'FECHA'), d.val(s, 'HORA_SOL'), s.detectado);
    final locales = appState.cambiosPcp.de(s.id);
    String fh(DateTime t) =>
        '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return Padding(
      key: const ValueKey('tiempos_detalles'),
      padding: const EdgeInsets.only(top: 4, right: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!s.lineaBase) Text('Diferencia Excel → detección: ${textoRetraso(retraso)}', style: suave),
        Text(s.modificado.trim().isEmpty ? 'Sin modificaciones de PCP detectadas' : 'Modificada por PCP (detectado ${fmtMarcaLima(s.modificado)})',
            style: suave),
        for (final c in locales)
          for (final x in c.campos) Text('${x.nombre.replaceAll(RegExp(r'\s+'), ' ').trim()}: «${x.antes}» → «${x.despues}» (visto ${fh(c.recibidoEn)})', style: suave),
        Text(kHoraRealNoVerificable, style: suave),
      ]),
    );
  }
}
