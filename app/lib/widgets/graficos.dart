// v1.4.0 · Gráficos del Dashboard gerencial (fl_chart + barras horizontales propias).
// Todos muestran título, valores y etiquetas legibles; se adaptan a teléfono y tablet.
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

class Punto {
  final String etiqueta;
  final double valor;
  final Color? color;
  const Punto(this.etiqueta, this.valor, [this.color]);
}

List<Punto> puntosDe(List? serie, {String Function(String)? etiqueta, Color? color}) => (serie ?? const [])
    .map((e) => Map<String, dynamic>.from(e as Map))
    .map((m) => Punto(etiqueta == null ? '${m['k']}' : etiqueta('${m['k']}'), (m['v'] as num? ?? 0).toDouble(), color))
    .toList();

const _meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// "2026-11" → "nov 26" · "2026-11-17" → "17/11".
String etiquetaFecha(String k) {
  final m = RegExp(r'^(\d{4})-(\d{2})(?:-(\d{2}))?$').firstMatch(k);
  if (m == null) return k;
  if (m.group(3) == null) return '${_meses[int.parse(m.group(2)!) - 1]} ${m.group(1)!.substring(2)}';
  return '${m.group(3)}/${m.group(2)}';
}

/// Tarjeta contenedora de un gráfico con título, subtítulo y acción opcional.
class TarjetaGrafico extends StatelessWidget {
  final String titulo;
  final String? subtitulo;
  final Widget child;
  final Widget? accion;
  final IconData icono;
  const TarjetaGrafico({super.key, required this.titulo, this.subtitulo, required this.child, this.accion, this.icono = Icons.bar_chart});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icono, size: 18, color: verdeComesa),
            const SizedBox(width: 8),
            Expanded(child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5))),
            if (accion != null) accion!,
          ]),
          if (subtitulo != null)
            Padding(padding: const EdgeInsets.only(top: 2, left: 26), child: Text(subtitulo!, style: const TextStyle(fontSize: 11.5))),
          const SizedBox(height: 10),
          child,
        ]),
      ),
    );
  }
}

class SinDatosGrafico extends StatelessWidget {
  final String texto;
  const SinDatosGrafico([this.texto = 'Sin registros para los filtros seleccionados.']);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Center(child: Text(texto, style: const TextStyle(fontStyle: FontStyle.italic))),
      );
}

/// Circular con leyenda, valores y porcentajes.
class GraficoCircular extends StatelessWidget {
  final List<Punto> datos;
  const GraficoCircular(this.datos, {super.key});

  @override
  Widget build(BuildContext context) {
    final total = datos.fold<double>(0, (a, p) => a + p.valor);
    if (total <= 0) return const SinDatosGrafico();
    final ancho = MediaQuery.of(context).size.width;
    final leyenda = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: datos
          .map((p) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 12, height: 12, decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: 8),
                  Text('${p.etiqueta}: ', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${p.valor.toInt()} (${(p.valor / total * 100).toStringAsFixed(1)} %)'),
                ]),
              ))
          .toList(),
    );
    final torta = SizedBox(
      height: 170,
      width: 170,
      child: PieChart(PieChartData(
        sectionsSpace: 2,
        centerSpaceRadius: 34,
        sections: datos
            .where((p) => p.valor > 0)
            .map((p) => PieChartSectionData(
                  value: p.valor,
                  color: p.color,
                  radius: 48,
                  title: p.valor / total >= .06 ? '${(p.valor / total * 100).round()}%' : '',
                  titleStyle: TextStyle(color: sobre(p.color ?? Colors.blueGrey), fontWeight: FontWeight.w800, fontSize: 12),
                ))
            .toList(),
      )),
    );
    return ancho < 420
        ? Column(children: [torta, const SizedBox(height: 10), leyenda])
        : Row(children: [torta, const SizedBox(width: 18), Expanded(child: leyenda)]);
  }
}

double _paso(double max) {
  if (max <= 5) return 1;
  final m = math.pow(10, (math.log(max) / math.ln10).floor()).toDouble();
  final r = max / m;
  return (r <= 2 ? .5 : (r <= 5 ? 1 : 2)) * m;
}

/// Barras verticales con valor sobre cada barra; desplazamiento horizontal si hay muchas.
class GraficoBarras extends StatelessWidget {
  final List<Punto> datos;
  final Color color;
  final double alto;
  const GraficoBarras(this.datos, {super.key, this.color = verdeComesa, this.alto = 210});

  @override
  Widget build(BuildContext context) {
    if (datos.isEmpty || datos.every((p) => p.valor == 0)) return const SinDatosGrafico();
    final maxV = datos.map((p) => p.valor).reduce(math.max);
    final paso = _paso(maxV);
    final cada = datos.length > 16 ? (datos.length / 12).ceil() : 1;
    final texto = Theme.of(context).textTheme.bodySmall?.color ?? Colors.grey;
    return LayoutBuilder(builder: (context, c) {
      final ancho = math.max(c.maxWidth, datos.length * 26.0);
      final chart = SizedBox(
        width: ancho,
        height: alto,
        child: BarChart(BarChartData(
          maxY: maxV * 1.18 + .5,
          alignment: BarChartAlignment.spaceAround,
          gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: paso),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 34,
                interval: paso,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                    axisSide: meta.axisSide, child: Text(v.toInt().toString(), style: TextStyle(fontSize: 10, color: texto))),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 30,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 || i >= datos.length || i % cada != 0) return const SizedBox.shrink();
                  return SideTitleWidget(
                    axisSide: meta.axisSide,
                    child: Text(datos[i].etiqueta, style: TextStyle(fontSize: 10, color: texto)),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            enabled: false,
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => Colors.transparent,
              tooltipPadding: EdgeInsets.zero,
              tooltipMargin: 2,
              getTooltipItem: (g, gi, rod, ri) => rod.toY == 0
                  ? null
                  : BarTooltipItem(rod.toY.toInt().toString(),
                      TextStyle(fontWeight: FontWeight.w800, fontSize: 10.5, color: Theme.of(context).colorScheme.onSurface)),
            ),
          ),
          barGroups: [
            for (var i = 0; i < datos.length; i++)
              BarChartGroupData(
                x: i,
                showingTooltipIndicators: datos[i].valor > 0 ? [0] : const [],
                barRods: [
                  BarChartRodData(
                    toY: datos[i].valor,
                    color: datos[i].color ?? color,
                    width: math.min(22, math.max(8, ancho / datos.length * .55)),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ],
              ),
          ],
        )),
      );
      return ancho > c.maxWidth ? SingleChildScrollView(scrollDirection: Axis.horizontal, reverse: true, child: chart) : chart;
    });
  }
}

/// Líneas (una o varias series sobre las mismas etiquetas) + tabla de valores legible.
class GraficoLineas extends StatelessWidget {
  final List<String> etiquetas;
  final List<(String, Color, List<double>)> series;
  const GraficoLineas({super.key, required this.etiquetas, required this.series});

  @override
  Widget build(BuildContext context) {
    if (etiquetas.isEmpty) return const SinDatosGrafico();
    final maxV = series.expand((s) => s.$3).fold<double>(0, math.max);
    final paso = _paso(maxV == 0 ? 1 : maxV);
    final texto = Theme.of(context).textTheme.bodySmall?.color ?? Colors.grey;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 200,
        child: LineChart(LineChartData(
          minY: 0,
          maxY: maxV * 1.15 + 1,
          gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: paso),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 34,
                interval: paso,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                    axisSide: meta.axisSide, child: Text(v.toInt().toString(), style: TextStyle(fontSize: 10, color: texto))),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: 1,
                reservedSize: 28,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 || i >= etiquetas.length || v != i.toDouble()) return const SizedBox.shrink();
                  return SideTitleWidget(axisSide: meta.axisSide, child: Text(etiquetas[i], style: TextStyle(fontSize: 10, color: texto)));
                },
              ),
            ),
          ),
          lineBarsData: series
              .map((s) => LineChartBarData(
                    spots: [for (var i = 0; i < s.$3.length; i++) FlSpot(i.toDouble(), s.$3[i])],
                    isCurved: true,
                    preventCurveOverShooting: true,
                    color: s.$2,
                    barWidth: 3,
                    dotData: const FlDotData(show: true),
                  ))
              .toList(),
        )),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 14, children: [
        for (final s in series)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 14, height: 4, color: s.$2),
            const SizedBox(width: 6),
            Text(s.$1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
      ]),
      const SizedBox(height: 6),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 30,
          dataRowMinHeight: 26,
          dataRowMaxHeight: 30,
          horizontalMargin: 4,
          columnSpacing: 14,
          columns: [const DataColumn(label: Text('Serie')), for (final e in etiquetas) DataColumn(label: Text(e), numeric: true)],
          rows: [
            for (final s in series)
              DataRow(cells: [DataCell(Text(s.$1)), for (final v in s.$3) DataCell(Text(v.toInt().toString()))]),
          ],
        ),
      ),
    ]);
  }
}

/// Barras horizontales con etiqueta completa y valor (ideal para nombres largos: clientes, procesos, inspectores).
class BarrasHorizontales extends StatelessWidget {
  final List<Punto> datos;
  final Color color;
  final String Function(Punto)? sufijo;
  final void Function(Punto)? alTocar;
  const BarrasHorizontales(this.datos, {super.key, this.color = azulMedio, this.sufijo, this.alTocar});

  @override
  Widget build(BuildContext context) {
    if (datos.isEmpty) return const SinDatosGrafico();
    final maxV = datos.map((p) => p.valor).fold<double>(0, math.max);
    return Column(
      children: [
        for (final p in datos)
          InkWell(
            onTap: alTocar == null ? null : () => alTocar!(p),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(p.etiqueta, style: const TextStyle(fontSize: 12.5), overflow: TextOverflow.ellipsis, maxLines: 2)),
                  Text('${p.valor.toInt()}${sufijo == null ? '' : sufijo!(p)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 3),
                LayoutBuilder(
                  builder: (_, c) => Stack(children: [
                    Container(height: 9, decoration: BoxDecoration(color: (p.color ?? color).withOpacity(.12), borderRadius: BorderRadius.circular(5))),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      height: 9,
                      width: maxV == 0 ? 0 : c.maxWidth * p.valor / maxV,
                      decoration: BoxDecoration(color: p.color ?? color, borderRadius: BorderRadius.circular(5)),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
      ],
    );
  }
}
