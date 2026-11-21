// v1.4.0 · Reporte gerencial (PDF profesional y Excel de indicadores), generado EN EL TELÉFONO
// a partir de la respuesta del backend (registros reales). No escribe en Drive ni en el Excel de PCP.
import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'constantes.dart';
import 'etiquetas_tiempo.dart';

/// Las fuentes estándar del PDF solo cubren Latin-1: se reemplazan símbolos fuera de ese rango.
String pdfTxt(Object? v) {
  const m = {'–': '-', '—': '-', '≥': '>=', '≤': '<=', '→': '->', '…': '...', '“': '"', '”': '"', '‘': "'", '’': "'", '•': '-', '✓': 'OK', '›': '>'};
  final s = StringBuffer();
  for (final r in '${v ?? ''}'.runes) {
    final ch = String.fromCharCode(r);
    s.write(m[ch] ?? (r <= 0xFF ? ch : '?'));
  }
  return s.toString();
}

Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> _l(dynamic v) => (v as List? ?? const []).map(_m).toList();
num _n(dynamic v) => v is num ? v : 0;

String descripcionPeriodo(Map<String, dynamic> d) {
  final p = _m(d['periodo']);
  if (p['todo'] == true) return 'Todo el registro disponible';
  String f(String s) => s.length == 10 ? '${s.substring(8)}/${s.substring(5, 7)}/${s.substring(0, 4)}' : s;
  return 'Del ${f('${p['desde']}')} al ${f('${p['hasta']}')}';
}

String descripcionFiltros(Map<String, dynamic> d, Map<String, String> nombres) {
  final f = _m(d['filtros']);
  final out = <String>[];
  for (final k in ['proceso', 'inspector', 'cliente', 'estado', 'solicitante', 'ot']) {
    final v = '${f[k] ?? ''}';
    if (v.isNotEmpty) out.add('${k[0].toUpperCase()}${k.substring(1)}: ${nombres[k] ?? v}');
  }
  return out.isEmpty ? 'Sin filtros adicionales' : out.join(' · ');
}

/// Resumen ejecutivo redactado SOLO con cifras de la respuesta (sin inventar datos).
List<String> resumenEjecutivo(Map<String, dynamic> d) {
  final k = _m(d['kpi']);
  final a = _m(d['auditoria']);
  final p = _m(d['pendientes']);
  final t = _m(p['tramos']);
  final insp = _l(_m(d['graficos'])['porInspector']).where((x) => x['conRegistro'] == true).toList();
  final out = <String>[
    'En el período se registraron ${k['total']} solicitudes: ${k['liberadas']} liberadas (${k['pctLiberacion']} %), '
        '${k['observadas']} observadas (${k['pctObservacion']} %) y ${k['pendientes']} pendientes.',
    'Se atendieron ${k['atendidasPeriodo']} solicitudes con fecha de liberación dentro del período.',
  ];
  if (k['tiempoAtencionPromH'] != null) {
    out.add('Tiempo promedio de atención (declarada a liberación): ${k['tiempoAtencionPromH']} h; mediana ${k['tiempoAtencionMedianaH']} h '
        '(muestra: ${k['tiempoAtencionMuestra']} solicitudes con ambas horas válidas).');
  }
  out.add('Pendientes actuales: ${p['total']} (más de 72 h: ${t['MAS_72'] ?? 0}; 48-72 h: ${t['H48_72'] ?? 0}).');
  if (insp.isNotEmpty) out.add('Mayor número de liberaciones registradas: ${insp.first['n']} (${insp.first['v']}).');
  if (_n(k['liberadasConObsParcial']) > 0) {
    out.add('${k['liberadasConObsParcial']} solicitudes liberadas registran además cantidad observada parcial.');
  }
  out.add('$kHoraRealNoVerificable para ${a['horaRealNoVerificables']} solicitudes (sin evidencia técnica de creación).');
  return out;
}

Future<File> _guardar(String nombre, List<int> bytes) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/$nombre');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

String _sello(DateTime t) =>
    '${t.year}${t.month.toString().padLeft(2, '0')}${t.day.toString().padLeft(2, '0')}_${t.hour.toString().padLeft(2, '0')}${t.minute.toString().padLeft(2, '0')}';

/* ============================== PDF ============================== */

const _azul = PdfColor.fromInt(0xFF0B2545);
const _verde = PdfColor.fromInt(0xFF2E9E5B);
const _ambar = PdfColor.fromInt(0xFFE0A100);
const _rojo = PdfColor.fromInt(0xFFC62828);
const _gris = PdfColor.fromInt(0xFF607D8B);

pw.Widget _titulo(String t) => pw.Container(
      margin: const pw.EdgeInsets.only(top: 12, bottom: 6),
      padding: const pw.EdgeInsets.only(bottom: 3),
      decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _verde, width: 1.5))),
      child: pw.Text(pdfTxt(t.toUpperCase()), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11.5, color: _azul)),
    );

pw.Widget _barras(List<(String, num, PdfColor)> datos, {String sufijo = ''}) {
  if (datos.isEmpty) return pw.Text('Sin registros para los filtros seleccionados.', style: const pw.TextStyle(fontSize: 9));
  final maxV = datos.map((e) => e.$2).fold<num>(0, (a, b) => b > a ? b : a);
  return pw.Column(children: [
    for (final e in datos)
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.6),
        child: pw.Row(children: [
          pw.SizedBox(width: 150, child: pw.Text(pdfTxt(e.$1), style: const pw.TextStyle(fontSize: 8.5), maxLines: 1)),
          pw.Expanded(
            child: pw.Row(children: [
              if (e.$2 > 0) pw.Expanded(flex: (e.$2 * 1000 ~/ (maxV == 0 ? 1 : maxV)).clamp(1, 1000).toInt(), child: pw.Container(height: 8, color: e.$3)),
              if (maxV - e.$2 > 0) pw.Expanded(flex: ((maxV - e.$2) * 1000 ~/ (maxV == 0 ? 1 : maxV)).clamp(1, 1000).toInt(), child: pw.SizedBox(height: 8)),
            ]),
          ),
          pw.SizedBox(width: 46, child: pw.Text('${e.$2}$sufijo', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold))),
        ]),
      ),
  ]);
}

pw.Widget _tabla(List<String> cab, List<List<String>> filas, {Map<int, pw.TableColumnWidth>? anchos}) => pw.TableHelper.fromTextArray(
      headers: cab.map(pdfTxt).toList(),
      data: filas.map((f) => f.map(pdfTxt).toList()).toList(),
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 8),
      headerDecoration: const pw.BoxDecoration(color: _azul),
      cellStyle: const pw.TextStyle(fontSize: 7.8),
      cellAlignment: pw.Alignment.centerLeft,
      columnWidths: anchos,
      oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF2F5F9)),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.5),
    );

Future<File> generarPdf(Map<String, dynamic> d, {required Map<String, String> nombresFiltros, required DateTime generadoLima}) async =>
    _guardar('Reporte_Gerencial_COMESA_QC_${_sello(generadoLima)}.pdf', await construirPdf(d, nombresFiltros: nombresFiltros, generadoLima: generadoLima));

/// Construye el PDF en memoria (probado en las pruebas automáticas).
Future<Uint8List> construirPdf(Map<String, dynamic> d, {required Map<String, String> nombresFiltros, required DateTime generadoLima}) async {
  final k = _m(d['kpi']);
  final g = _m(d['graficos']);
  final a = _m(d['auditoria']);
  final c = _m(d['calidad']);
  final p = _m(d['pendientes']);
  final fuente = _m(d['fuente']);
  final defs = _m(d['definiciones']);
  final doc = pw.Document(title: 'Reporte gerencial COMESA QUALITY CONTROL', author: 'COMESA QUALITY CONTROL');
  final gen = '${generadoLima.day.toString().padLeft(2, '0')}/${generadoLima.month.toString().padLeft(2, '0')}/${generadoLima.year} '
      '${generadoLima.hour.toString().padLeft(2, '0')}:${generadoLima.minute.toString().padLeft(2, '0')}';
  pw.Widget kpi(String t, String v, PdfColor col) => pw.Container(
        width: 122,
        padding: const pw.EdgeInsets.all(7),
        decoration: pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(color: col, width: 3)), color: const PdfColor.fromInt(0xFFF2F5F9)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(pdfTxt(t), style: const pw.TextStyle(fontSize: 7.5, color: _gris)),
          pw.Text(pdfTxt(v), style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _azul)),
        ]),
      );
  final estadosCol = {'LIBERADO': _verde, 'OBSERVADO': _rojo, 'PENDIENTE': _ambar, 'OTRO': _gris};
  final estados = _l(g['estados']);
  final totalEst = estados.fold<num>(0, (s, e) => s + _n(e['v']));
  final criticos = _l(p['lista']).where((x) => _n(x['horas']) >= 48).take(25).toList();
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(30, 28, 30, 30),
    header: (ctx) => pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 6),
      decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _azul, width: 2))),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('COMESA QUALITY CONTROL', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14, color: _azul)),
          pw.Text('Reporte gerencial de Control de Calidad - Liberaciones', style: const pw.TextStyle(fontSize: 9, color: _gris)),
        ]),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(pdfTxt('Generado: $gen (Lima)'), style: const pw.TextStyle(fontSize: 8)),
          pw.Text(pdfTxt('Fecha de corte de los datos: ${d['corte']}'), style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
        ]),
      ]),
    ),
    footer: (ctx) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text(pdfTxt('Fuente: ${fuente['archivo']} · hoja ${fuente['hoja']} · modo ${fuente['modo']} · COMESA QC v$kAppVersion'),
          style: const pw.TextStyle(fontSize: 7, color: _gris)),
      pw.Text('Página ${ctx.pageNumber} de ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 7, color: _gris)),
    ]),
    build: (ctx) => [
      pw.Container(
        padding: const pw.EdgeInsets.all(8),
        color: const PdfColor.fromInt(0xFFE8F3EC),
        child: pw.Text(pdfTxt('Período analizado: ${descripcionPeriodo(d)}   ·   ${descripcionFiltros(d, nombresFiltros)}'),
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
      ),
      _titulo('Resumen ejecutivo'),
      ...resumenEjecutivo(d).map((t) => pw.Bullet(text: pdfTxt(t), style: const pw.TextStyle(fontSize: 9))),
      _titulo('Indicadores clave (KPI)'),
      pw.Wrap(spacing: 6, runSpacing: 6, children: [
        kpi('Total de solicitudes', '${k['total']}', _azul),
        kpi('Liberadas', '${k['liberadas']}', _verde),
        kpi('Pendientes', '${k['pendientes']}', _ambar),
        kpi('Observadas', '${k['observadas']}', _rojo),
        kpi('% de liberación', '${k['pctLiberacion']} %', _verde),
        kpi('% de observaciones', '${k['pctObservacion']} %', _rojo),
        kpi('Pendientes >= 48 h', '${k['pendientesAntiguas']}', _ambar),
        kpi('Atendidas en el período', '${k['atendidasPeriodo']}', _azul),
      ]),
      _titulo('Distribución por estado'),
      _barras([for (final e in estados) ('${e['k']} (${totalEst == 0 ? 0 : (_n(e['v']) * 1000 / totalEst).round() / 10} %)', _n(e['v']), estadosCol['${e['k']}'] ?? _gris)]),
      _titulo('Liberaciones por mes'),
      _barras([for (final e in _l(g['liberacionesMes'])) ('${e['k']}', _n(e['v']), _verde)]),
      _titulo('Tendencia histórica (liberadas / observadas por mes)'),
      _tabla(['Mes', 'Liberadas', 'Observadas'], () {
        final obs = {for (final e in _l(g['tendenciaObservadasMes'])) '${e['k']}': '${e['v']}'};
        final meses = {..._l(g['tendenciaMes']).map((e) => '${e['k']}'), ...obs.keys}.toList()..sort();
        final lib = {for (final e in _l(g['tendenciaMes'])) '${e['k']}': '${e['v']}'};
        return [for (final m in meses) [m, lib[m] ?? '0', obs[m] ?? '0']];
      }()),
      _titulo('Liberaciones por inspector (campo LIBERADO POR)'),
      _barras([for (final e in _l(g['porInspector'])) ('${e['n']}', _n(e['v']), e['conRegistro'] == true ? _azul : _gris)]),
      _titulo('Solicitudes por proceso'),
      _barras([for (final e in _l(g['porProceso'])) ('${e['n']}', _n(e['total']), _azul)]),
      _titulo('Solicitudes por cliente'),
      _barras([for (final e in _l(g['porCliente'])) ('${e['n']}', _n(e['total']), _azul)]),
      _titulo('Antigüedad de solicitudes pendientes'),
      _barras([for (final e in _l(g['antiguedad'])) ('${e['n']}', _n(e['v']), _ambar)]),
      _titulo('Solicitudes observadas por mes'),
      _barras([for (final e in _l(g['observadasMes'])) ('${e['k']}', _n(e['v']), _rojo)]),
      _titulo('Pendientes críticos (48 h o más desde lo declarado)'),
      criticos.isEmpty
          ? pw.Text('No hay pendientes con 48 h o más.', style: const pw.TextStyle(fontSize: 9))
          : _tabla(['OT', 'Código', 'Proceso', 'Solicitante', 'Declarada', 'Antigüedad (h)'],
              [for (final x in criticos) ['${x['ot']}', '${x['codigo']}', '${x['proceso']}', '${x['solicitante']}', '${x['fecha']} ${x['hora']}', '${x['horas']}']]),
      _titulo('Trazabilidad temporal'),
      pw.Text(pdfTxt('$kHoraRealNoVerificable para ${a['horaRealNoVerificables']} solicitudes. $kHoraRealMotivo'), style: const pw.TextStyle(fontSize: 8.5)),
      pw.SizedBox(height: 4),
      pw.Text(pdfTxt('Diferencia declarada vs. referencia de detección (no es la hora real de creación): comparadas ${a['comparadas']} · > 30 min: ${a['mayor30']} · '
          '> 1 h: ${a['mayor60']} · > 2 h: ${a['mayor120']} · promedio: ${a['promedioMin'] ?? '-'} min.'), style: const pw.TextStyle(fontSize: 8.5)),
      _titulo('Observaciones sobre la calidad de los datos'),
      _tabla(['Observación', 'Cantidad'], [
        ['Liberadas/observadas sin FECHA LIBERADO', '${c['atendidasSinFechaLib']}'],
        ['FECHA LIBERADO con formato inválido', '${c['fechaLibInvalida']}'],
        ['Liberadas sin LIBERADO POR (no atribuidas)', '${c['liberadasSinInspector']}'],
        ['Variantes de escritura de inspectores agrupadas', '${c['variantesInspector']} -> ${c['inspectoresAgrupados']}'],
        ['Solicitudes con fecha posterior a hoy', '${c['fechaSolicitudFutura']}'],
        ['Solicitudes sin hora de solicitud', '${c['sinHoraSolicitud']}'],
        ['Estado no reconocido', '${c['estadoNoReconocido']}'],
      ]),
      _titulo('Fuente de información y definiciones'),
      pw.Text(pdfTxt('Excel original de PCP «${fuente['archivo']}» (ID ${fuente['id']}), hoja ${fuente['hoja']}, leído en modo ${fuente['modo']} '
          'el ${d['corte']}. Indicadores calculados en el backend COMESA QC v${d['version']} a partir de registros reales; ningún dato es estimado.'),
          style: const pw.TextStyle(fontSize: 8.5)),
      pw.SizedBox(height: 4),
      ...defs.entries.map((e) => pw.Bullet(text: pdfTxt('${e.key}: ${e.value}'), style: const pw.TextStyle(fontSize: 8))),
    ],
  ));
  return doc.save();
}

/* ============================== EXCEL ============================== */

Future<File> generarExcel(Map<String, dynamic> d, {required Map<String, String> nombresFiltros, required DateTime generadoLima}) async =>
    _guardar('Indicadores_COMESA_QC_${_sello(generadoLima)}.xlsx', construirExcel(d, nombresFiltros: nombresFiltros, generadoLima: generadoLima));

/// Construye el Excel de indicadores en memoria (probado en las pruebas automáticas).
Uint8List construirExcel(Map<String, dynamic> d, {required Map<String, String> nombresFiltros, required DateTime generadoLima}) {
  final x = xl.Excel.createExcel();
  final defecto = x.getDefaultSheet() ?? 'Sheet1';
  xl.CellValue t(Object? v) => xl.TextCellValue('${v ?? ''}');
  xl.CellValue n(Object? v) => v is int ? xl.IntCellValue(v) : (v is num ? xl.DoubleCellValue(v.toDouble()) : xl.TextCellValue('${v ?? ''}'));
  void hoja(String nombre, List<String> cab, List<List<Object?>> filas) {
    final s = x[nombre];
    s.appendRow(cab.map((c) => xl.TextCellValue(c) as xl.CellValue?).toList());
    for (final f in filas) {
      s.appendRow(f.map((v) => (v is num ? n(v) : t(v)) as xl.CellValue?).toList());
    }
  }

  final k = _m(d['kpi']);
  final g = _m(d['graficos']);
  final fuente = _m(d['fuente']);
  hoja('Resumen', ['Campo', 'Valor'], [
    ['Sistema', 'COMESA QUALITY CONTROL v$kAppVersion'],
    ['Generado (Lima)', generadoLima.toIso8601String().substring(0, 16).replaceFirst('T', ' ')],
    ['Fecha de corte de los datos', d['corte']],
    ['Período analizado', descripcionPeriodo(d)],
    ['Filtros', descripcionFiltros(d, nombresFiltros)],
    ['Fuente', '${fuente['archivo']} (ID ${fuente['id']}) · hoja ${fuente['hoja']} · modo ${fuente['modo']}'],
    for (final r in resumenEjecutivo(d)) ['Resumen ejecutivo', r],
  ]);
  hoja('KPI', ['Indicador', 'Valor'], [
    ['Total de solicitudes', k['total']],
    ['Liberadas', k['liberadas']],
    ['Observadas', k['observadas']],
    ['Pendientes', k['pendientes']],
    ['Otros estados', k['otros']],
    ['% de liberación', k['pctLiberacion']],
    ['% de observaciones', k['pctObservacion']],
    ['Liberadas con observación parcial', k['liberadasConObsParcial']],
    ['Pendientes >= 48 h', k['pendientesAntiguas']],
    ['Atendidas en el período', k['atendidasPeriodo']],
    ['Tiempo promedio de atención (h)', k['tiempoAtencionPromH'] ?? 'sin muestra'],
    ['Mediana de atención (h)', k['tiempoAtencionMedianaH'] ?? 'sin muestra'],
  ]);
  hoja('Estados', ['Estado', 'Cantidad'], [for (final e in _l(g['estados'])) [e['k'], e['v']]]);
  hoja('Liberaciones', ['Granularidad', 'Período', 'Liberaciones'], [
    for (final e in _l(g['liberacionesDia'])) ['Día', e['k'], e['v']],
    for (final e in _l(g['liberacionesSemana'])) ['Semana (lunes)', e['k'], e['v']],
    for (final e in _l(g['liberacionesMes'])) ['Mes', e['k'], e['v']],
  ]);
  hoja('Tendencia', ['Mes', 'Liberadas', 'Observadas'], () {
    final obs = {for (final e in _l(g['tendenciaObservadasMes'])) '${e['k']}': e['v']};
    final lib = {for (final e in _l(g['tendenciaMes'])) '${e['k']}': e['v']};
    final meses = {...lib.keys, ...obs.keys}.toList()..sort();
    return [for (final m in meses) [m, lib[m] ?? 0, obs[m] ?? 0]];
  }());
  hoja('Inspectores', ['Inspector (LIBERADO POR)', 'Liberaciones', 'Con registro'],
      [for (final e in _l(g['porInspector'])) [e['n'], e['v'], e['conRegistro'] == true ? 'SI' : 'NO']]);
  hoja('Procesos', ['Proceso', 'Total', 'Liberado', 'Observado', 'Pendiente'],
      [for (final e in _l(g['porProceso'])) [e['n'], e['total'], e['LIBERADO'], e['OBSERVADO'], e['PENDIENTE']]]);
  hoja('Clientes', ['Cliente', 'Total', 'Liberado', 'Observado', 'Pendiente'],
      [for (final e in _l(g['porCliente'])) [e['n'], e['total'], e['LIBERADO'], e['OBSERVADO'], e['PENDIENTE']]]);
  hoja('Pendientes', ['OT', 'Ítem', 'Código', 'Descripción', 'Cliente', 'Proceso', 'Solicitante', 'Fecha declarada', 'Hora declarada', 'Referencia de detección', 'Antigüedad (h)', 'Tramo'],
      [for (final e in _l(_m(d['pendientes'])['lista'])) [e['ot'], e['item'], e['codigo'], e['descripcion'], e['cliente'], e['proceso'], e['solicitante'], e['fecha'], e['hora'], e['detectado'], e['horas'] ?? '', e['tramo']]]);
  final a = _m(d['auditoria']);
  hoja('Trazabilidad', ['OT', 'Código', 'Solicitante', 'Declarada', 'Referencia de detección', 'Diferencia (min)', kEtiquetaHoraReal], [
    for (final e in _l(a['lista'])) [e['ot'], e['codigo'], e['solicitante'], e['declarada'], e['detectado'], e['difMin'], kNoVerificable],
    ['', '', '', '', '', '', ''],
    ['Nota', '${a['nota']}', '', '', '', '', ''],
    ['Motivo', kHoraRealMotivo, '', '', '', '', ''],
  ]);
  final c = _m(d['calidad']);
  hoja('Calidad de datos', ['Observación', 'Cantidad'], [for (final e in c.entries) [e.key, e.value]]);
  hoja('Definiciones', ['Indicador', 'Definición'], [for (final e in _m(d['definiciones']).entries) [e.key, e.value]]);
  if (defecto != 'Resumen') x.delete(defecto);
  x.setDefaultSheet('Resumen');
  final bytes = x.save();
  if (bytes == null) throw StateError('No se pudo generar el Excel');
  return Uint8List.fromList(bytes);
}
