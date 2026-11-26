// v1.4.0 · DASHBOARD GERENCIAL de Control de Calidad.
// Los indicadores se calculan en el backend (solo lectura del Excel original). El celular recibe
// unos KB; no descarga la hoja. Consulta solo al abrir la pantalla o al cambiar un filtro (sin
// consultas periódicas: ahorro de batería). Si falla la red se muestran los últimos datos válidos.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../prefs.dart';
import '../reporte.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets/graficos.dart';
import '../etiquetas_tiempo.dart';

Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> _l(dynamic v) => (v as List? ?? const []).map(_m).toList();

const _colEstado = {'LIBERADO': verdeComesa, 'OBSERVADO': rojo, 'PENDIENTE': ambar, 'OTRO': Colors.blueGrey};
const _nomEstado = {'LIBERADO': 'Liberado', 'OBSERVADO': 'Observado', 'PENDIENTE': 'Pendiente', 'OTRO': 'Otro'};

class GerencialScreen extends StatefulWidget {
  const GerencialScreen({super.key});
  @override
  State<GerencialScreen> createState() => _GerencialScreenState();
}

class _GerencialScreenState extends State<GerencialScreen> {
  Map<String, dynamic>? _d;
  bool _cargando = false;
  String? _error;
  bool _desdeCache = false;
  late String _periodo = appState.prefs.periodoPredeterminado;
  String _desde = '', _hasta = '';
  final Map<String, String> _f = {'proceso': '', 'inspector': '', 'cliente': '', 'estado': '', 'solicitante': '', 'ot': ''};
  String _granLib = 'mes', _granObs = 'mes';
  int _solicitud = 0;

  @override
  void initState() {
    super.initState();
    _aplicarPeriodo(_periodo, cargar: false);
    _leerCache().then((_) => _cargar());
  }

  void _aplicarPeriodo(String p, {bool cargar = true}) {
    _periodo = p;
    if (p != 'rango') {
      final (a, b) = rangoPeriodo(p, ahoraPeru());
      _desde = a;
      _hasta = b;
    }
    if (cargar) _cargar();
  }

  Map<String, String> get _filtros => {'desde': _desde, 'hasta': _hasta, ..._f};

  Future<void> _leerCache() async {
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString('cache_dashboard');
      if (s == null || !mounted) return;
      setState(() {
        _d = Map<String, dynamic>.from(jsonDecode(s) as Map);
        _desdeCache = true;
      });
    } catch (_) {/* caché opcional */}
  }

  Future<void> _cargar() async {
    final n = ++_solicitud;                        // solo vale la última consulta (filtros cambiados rápido)
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final r = await appState.api.getDashboard(_filtros);
      if (!mounted || n != _solicitud) return;
      setState(() {
        _d = r;
        _desdeCache = false;
      });
      unawaited(SharedPreferences.getInstance().then((p) => p.setString('cache_dashboard', jsonEncode(r))));
    } catch (e) {
      if (!mounted || n != _solicitud) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted && n == _solicitud) setState(() => _cargando = false);
    }
  }

  /// Los filtros del caché solo son válidos si coinciden con los pedidos.
  bool get _coincideFiltro {
    final f = _m(_d?['filtros']);
    return _filtros.entries.every((e) => '${f[e.key] ?? ''}' == e.value);
  }

  Map<String, String> get _nombresFiltros {
    final o = _m(_d?['opciones']);
    String nom(String lista, String k) => _l(o[lista]).firstWhere((x) => x['k'] == k, orElse: () => {'n': k})['n'].toString();
    return {
      if (_f['proceso']!.isNotEmpty) 'proceso': nom('procesos', _f['proceso']!),
      if (_f['inspector']!.isNotEmpty) 'inspector': nom('inspectores', _f['inspector']!),
      if (_f['cliente']!.isNotEmpty) 'cliente': nom('clientes', _f['cliente']!),
      if (_f['solicitante']!.isNotEmpty) 'solicitante': nom('solicitantes', _f['solicitante']!),
      if (_f['estado']!.isNotEmpty) 'estado': _nomEstado[_f['estado']] ?? _f['estado']!,
      if (_f['ot']!.isNotEmpty) 'ot': _f['ot']!,
    };
  }

  Future<void> _elegirRango() async {
    final hoy = ahoraPeru();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(hoy.year - 3),
      lastDate: DateTime(hoy.year, hoy.month, hoy.day),
      helpText: 'Rango de fechas de solicitud',
      saveText: 'APLICAR',
    );
    if (r == null) return;
    _periodo = 'rango';
    _desde = ymd(r.start);
    _hasta = ymd(r.end);
    _cargar();
  }

  Future<void> _elegirOpcion(String campo, String titulo, String lista) async {
    final opciones = _l(_m(_d?['opciones'])[lista]);
    final elegido = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SelectorOpcion(titulo: titulo, opciones: opciones, actual: _f[campo]!),
    );
    if (elegido == null) return;
    _f[campo] = elegido;
    _cargar();
  }

  Future<void> _reporte() async {
    final d = _d;
    if (d == null) return;
    final tipo = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('GENERAR REPORTE GERENCIAL', style: TextStyle(fontWeight: FontWeight.w800))),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf, color: rojo),
            title: const Text('PDF profesional'),
            subtitle: const Text('KPI, gráficos, resumen ejecutivo, pendientes críticos y fuente'),
            onTap: () => Navigator.pop(context, 'pdf'),
          ),
          ListTile(
            leading: const Icon(Icons.table_view, color: verdeComesa),
            title: const Text('Excel de indicadores (.xlsx)'),
            subtitle: const Text('Una hoja por indicador, con definiciones y trazabilidad'),
            onTap: () => Navigator.pop(context, 'xlsx'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (tipo == null || !mounted) return;
    final msg = ScaffoldMessenger.of(context);
    msg.showSnackBar(const SnackBar(content: Text('Generando reporte…'), duration: Duration(seconds: 2)));
    try {
      final gen = ahoraPeru();
      final f = tipo == 'pdf'
          ? await generarPdf(d, nombresFiltros: _nombresFiltros, generadoLima: gen)
          : await generarExcel(d, nombresFiltros: _nombresFiltros, generadoLima: gen);
      await Share.shareXFiles(
        [XFile(f.path, mimeType: tipo == 'pdf' ? 'application/pdf' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        subject: 'Reporte gerencial COMESA QC · ${descripcionPeriodo(d)}',
        text: 'COMESA QUALITY CONTROL · generado ${dmy(gen)} ${two(gen.hour)}:${two(gen.minute)} · corte de datos ${d['corte']}',
      );
    } catch (e) {
      msg.showSnackBar(SnackBar(content: Text('No se pudo generar el reporte: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Row(children: [Icon(Icons.insights), SizedBox(width: 8), Flexible(child: Text('Dashboard gerencial', overflow: TextOverflow.ellipsis))]),
        actions: [
          IconButton(tooltip: 'Actualizar', onPressed: _cargando ? null : _cargar, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: 'Generar reporte gerencial', onPressed: d == null || _cargando ? null : _reporte, icon: const Icon(Icons.summarize)),
        ],
        bottom: _cargando ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: _cargar,
        child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
          _filtrosUi(context),
          if (_error != null || (_desdeCache && d != null) || (d != null && !_coincideFiltro && !_cargando)) _aviso(),
          if (d == null && !_cargando && _error != null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Text('No se pudieron obtener los indicadores y no hay datos guardados. Los indicadores nunca se muestran en cero por una falla de conexión.',
                  textAlign: TextAlign.center),
            ),
          if (d == null && _cargando) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
          if (d != null) ..._contenido(context, d),
        ]),
      ),
      floatingActionButton: d == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _cargando ? null : _reporte,
              backgroundColor: azulComesa,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.summarize),
              label: const Text('GENERAR REPORTE GERENCIAL'),
            ),
    );
  }

  Widget _aviso() {
    final d = _d;
    final txt = _error != null
        ? (d == null ? 'Sin conexión con el backend.' : 'Sin conexión · se muestran los últimos indicadores válidos (corte ${d['corte']}).')
        : (_desdeCache ? 'Indicadores guardados (corte ${d?['corte']}) · actualizando…' : 'Los indicadores mostrados corresponden a otros filtros · actualizando…');
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: ambar.withOpacity(.14), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        const Icon(Icons.cloud_off, color: ambar, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(txt, style: const TextStyle(fontSize: 12.5))),
      ]),
    );
  }

  Widget _filtrosUi(BuildContext context) {
    final o = _m(_d?['opciones']);
    String nom(String lista, String k) => k.isEmpty ? '' : _l(o[lista]).firstWhere((x) => x['k'] == k, orElse: () => {'n': k})['n'].toString();
    Widget chipFiltro(String campo, String etiqueta, String lista, IconData icono) {
      final v = _f[campo]!;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: InputChip(
          avatar: Icon(icono, size: 16),
          label: Text(v.isEmpty ? etiqueta : '$etiqueta: ${nom(lista, v)}', overflow: TextOverflow.ellipsis),
          selected: v.isNotEmpty,
          onPressed: _d == null ? null : () => _elegirOpcion(campo, etiqueta, lista),
          onDeleted: v.isEmpty
              ? null
              : () {
                  _f[campo] = '';
                  _cargar();
                },
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final p in periodos.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(p.key == 'rango' && _periodo == 'rango' ? '$_desde → $_hasta' : p.value),
                    selected: _periodo == p.key,
                    onSelected: (_) => p.key == 'rango' ? _elegirRango() : _aplicarPeriodo(p.key),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              chipFiltro('proceso', 'Proceso', 'procesos', Icons.precision_manufacturing),
              chipFiltro('inspector', 'Inspector', 'inspectores', Icons.badge),
              chipFiltro('cliente', 'Cliente', 'clientes', Icons.business),
              chipFiltro('solicitante', 'Solicitante', 'solicitantes', Icons.person),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: InputChip(
                  avatar: const Icon(Icons.flag, size: 16),
                  label: Text(_f['estado']!.isEmpty ? 'Estado' : 'Estado: ${_nomEstado[_f['estado']]}'),
                  selected: _f['estado']!.isNotEmpty,
                  onPressed: () async {
                    final e = await showModalBottomSheet<String>(
                      context: context,
                      builder: (_) => SafeArea(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          for (final e in ['', 'LIBERADO', 'OBSERVADO', 'PENDIENTE', 'OTRO'])
                            ListTile(
                              leading: Icon(Icons.circle, color: _colEstado[e] ?? Colors.grey),
                              title: Text(e.isEmpty ? 'Todos los estados' : _nomEstado[e]!),
                              onTap: () => Navigator.pop(context, e),
                            ),
                        ]),
                      ),
                    );
                    if (e == null) return;
                    _f['estado'] = e;
                    _cargar();
                  },
                  onDeleted: _f['estado']!.isEmpty
                      ? null
                      : () {
                          _f['estado'] = '';
                          _cargar();
                        },
                ),
              ),
              InputChip(
                avatar: const Icon(Icons.tag, size: 16),
                label: Text(_f['ot']!.isEmpty ? 'OT' : 'OT: ${_f['ot']}'),
                selected: _f['ot']!.isNotEmpty,
                onPressed: () async {
                  final c = TextEditingController(text: _f['ot']);
                  final r = await showDialog<String>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('Filtrar por OT'),
                      content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Ej. 0598-2026')),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCELAR')),
                        FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('APLICAR')),
                      ],
                    ),
                  );
                  if (r == null) return;
                  _f['ot'] = r;
                  _cargar();
                },
                onDeleted: _f['ot']!.isEmpty
                    ? null
                    : () {
                        _f['ot'] = '';
                        _cargar();
                      },
              ),
            ]),
          ),
          if (_d != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text('${descripcionPeriodo(_d!)} · por fecha de solicitud (col. A) · corte ${_d!['corte']}',
                  style: const TextStyle(fontSize: 11.5)),
            ),
        ]),
      ),
    );
  }

  void _info(String titulo, String texto) => showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(titulo),
          content: Text(texto),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('ENTENDIDO'))],
        ),
      );

  List<Widget> _contenido(BuildContext context, Map<String, dynamic> d) {
    final k = _m(d['kpi']);
    final g = _m(d['graficos']);
    final a = _m(d['auditoria']);
    final defs = _m(d['definiciones']);
    final ancho = MediaQuery.of(context).size.width;
    final cols = ancho >= 1000 ? 4 : (ancho >= 640 ? 3 : 2);
    final kpis = <String, (String, String, IconData, Color, String)>{
      'total': ('Total de solicitudes', '${k['total']}', Icons.assignment, azulMedio, '${defs['universo']}'),
      'liberadas': ('Liberadas', '${k['liberadas']}', Icons.verified, verdeComesa, 'Solicitudes del período con estado Liberado.'),
      'pendientes': ('En espera de inspección', '${k['pendientes']}', Icons.pending_actions, ambar,
          'Solicitudes del período con estado pendiente: todavía no han sido atendidas por Calidad.'),
      'observadas': ('Observadas (hallazgos)', '${k['observadas']}', Icons.report_problem, rojo,
          'Estado Observado. Además, ${k['liberadasConObsParcial']} liberadas registran cantidad observada parcial.'),
      'pctLiberacion': ('% de liberación', '${k['pctLiberacion']} %', Icons.percent, verdeComesa, '${defs['pctLiberacion']}'),
      'pctObservacion': ('% de observaciones', '${k['pctObservacion']} %', Icons.percent, rojo, '${defs['pctObservacion']}'),
      'pendientesAntiguas': ('Pendientes ≥ 48 h', '${k['pendientesAntiguas']}', Icons.hourglass_bottom, rojo, '${defs['pendientesAntiguas']}'),
      'atendidasPeriodo': ('Atendidas en el período', '${k['atendidasPeriodo']}', Icons.task_alt, azulMedio, '${defs['atendidas']}'),
      'tiempoAtencion': ('Tiempo prom. de atención', k['tiempoAtencionPromH'] == null ? '—' : '${k['tiempoAtencionPromH']} h', Icons.timer,
          azulMedio, '${defs['tiempoAtencion']} Mediana: ${k['tiempoAtencionMedianaH'] ?? '—'} h · muestra ${k['tiempoAtencionMuestra']}.'),
      'diferenciasHorario': ('Diferencias > 30 min', '${a['mayor30']}', Icons.schedule, ambar, '${a['nota']}'),
    };
    final fav = appState.prefs.kpiFavoritos.where(kpis.containsKey).toList();
    final libSerie = g[_granLib == 'dia' ? 'liberacionesDia' : (_granLib == 'semana' ? 'liberacionesSemana' : 'liberacionesMes')];
    final obsSerie = g[_granObs == 'semana' ? 'observadasSemana' : 'observadasMes'];
    final tend = _l(g['tendenciaMes']);
    final tendObs = {for (final e in _l(g['tendenciaObservadasMes'])) '${e['k']}': (e['v'] as num).toDouble()};
    final meses = {...tend.map((e) => '${e['k']}'), ...tendObs.keys}.toList()..sort();
    final tendLib = {for (final e in tend) '${e['k']}': (e['v'] as num).toDouble()};
    Widget seg(String v, void Function(String) on, Map<String, String> ops) => SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [for (final e in ops.entries) ButtonSegment(value: e.key, label: Text(e.value, style: const TextStyle(fontSize: 11)))],
          selected: {v},
          onSelectionChanged: (s) => setState(() => on(s.first)),
        );
    // v1.7 · Presentación ejecutiva: los indicadores se agrupan por RESPONSABILIDAD, con su alcance.
    // Mismos valores del backend; no se agregan ni se recalculan cifras.
    Widget grupoKpi(String titulo, String alcance, IconData icono, List<String> claves) {
      final visibles = claves.where(fav.contains).toList();
      if (visibles.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _TituloGrupo(titulo, alcance, icono),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: GridView.count(
            crossAxisCount: cols,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: appState.prefs.compacto ? 2.0 : 1.6,
            children: [
              for (final key in visibles)
                _KpiCard(kpis[key]!.$1, kpis[key]!.$2, kpis[key]!.$3, kpis[key]!.$4, () => _info(kpis[key]!.$1, kpis[key]!.$5)),
            ],
          ),
        ),
      ]);
    }

    return [
      _ResumenEjecutivo(d: d, k: k),
      grupoKpi('Gestión de Calidad', 'Trabajo realizado por Calidad en el período: inspecciones atendidas y su resultado.',
          Icons.verified_user, ['atendidasPeriodo', 'liberadas', 'pctLiberacion', 'observadas', 'pctObservacion', 'tiempoAtencion']),
      grupoKpi('Solicitudes en espera de inspección', 'Aún no atendidas. Incluye solicitudes recién emitidas por PCP; '
          'su antigüedad se mide desde la hora declarada en el Excel.', Icons.pending_actions, ['pendientes', 'pendientesAntiguas']),
      grupoKpi('Contexto y calidad del dato', 'Universo del período y diferencias entre la hora declarada por PCP y la detección del sistema '
          '(dato compartido, no atribuible a Calidad).', Icons.fact_check, ['total', 'diferenciasHorario']),
      TarjetaGrafico(
        titulo: '1. Distribución por estado',
        subtitulo: 'Solicitudes del período (sin duplicados: cada fila cuenta una vez)',
        icono: Icons.pie_chart,
        child: GraficoCircular([
          for (final e in _l(g['estados'])) Punto(_nomEstado['${e['k']}'] ?? '${e['k']}', (e['v'] as num).toDouble(), _colEstado['${e['k']}']),
        ]),
      ),
      TarjetaGrafico(
        titulo: '2. Liberaciones por ${_granLib == 'dia' ? 'día' : _granLib}',
        subtitulo: 'Estado Liberado con FECHA LIBERADO en el período',
        accion: seg(_granLib, (v) => _granLib = v, {'dia': 'Día', 'semana': 'Semana', 'mes': 'Mes'}),
        child: GraficoBarras(puntosDe(libSerie, etiqueta: etiquetaFecha)),
      ),
      TarjetaGrafico(
        titulo: '3. Tendencia histórica de liberaciones',
        subtitulo: 'Todo el registro (con los filtros de proceso, inspector, cliente y estado)',
        icono: Icons.show_chart,
        child: GraficoLineas(etiquetas: meses.map(etiquetaFecha).toList(), series: [
          ('Liberadas', verdeComesa, [for (final m in meses) tendLib[m] ?? 0]),
          ('Observadas', rojo, [for (final m in meses) tendObs[m] ?? 0]),
        ]),
      ),
      TarjetaGrafico(
        titulo: '4. Liberaciones por inspector',
        subtitulo: 'Campo «LIBERADO POR» del Excel. Sin dato = SIN REGISTRO (no se atribuye a nadie).',
        icono: Icons.leaderboard,
        accion: IconButton(icon: const Icon(Icons.info_outline, size: 18), onPressed: () => _info('Inspectores', '${defs['inspector']}')),
        child: BarrasHorizontales([
          for (final e in _l(g['porInspector']))
            Punto('${e['n']}', (e['v'] as num).toDouble(), e['conRegistro'] == true ? azulMedio : Colors.blueGrey),
        ]),
      ),
      TarjetaGrafico(
        titulo: '5. Solicitudes por proceso',
        icono: Icons.precision_manufacturing,
        child: BarrasHorizontales([for (final e in _l(g['porProceso'])) Punto('${e['n']}', (e['total'] as num).toDouble())],
            alTocar: (p) {
          final e = _l(g['porProceso']).firstWhere((x) => x['n'] == p.etiqueta);
          _f['proceso'] = '${e['k']}';
          _cargar();
        }),
      ),
      TarjetaGrafico(
        titulo: '6. Solicitudes por cliente',
        subtitulo: 'Los 10 principales; el resto se agrupa en «Otros»',
        icono: Icons.business,
        child: BarrasHorizontales([for (final e in _l(g['porCliente'])) Punto('${e['n']}', (e['total'] as num).toDouble(), verdeComesa)]),
      ),
      TarjetaGrafico(
        titulo: '7. Antigüedad de las solicitudes pendientes',
        subtitulo: 'Pendientes actuales · desde la fecha y hora DECLARADAS (col. A y B)',
        icono: Icons.hourglass_bottom,
        child: GraficoBarras([
          for (final e in _l(g['antiguedad']))
            Punto('${e['n']}', (e['v'] as num).toDouble(),
                {'MENOS_24': verdeComesa, 'H24_48': ambar, 'H48_72': Colors.deepOrange, 'MAS_72': rojo}['${e['k']}'] ?? Colors.blueGrey),
        ], alto: 180),
      ),
      TarjetaGrafico(
        titulo: '8. Solicitudes observadas por ${_granObs == 'semana' ? 'semana' : 'mes'}',
        subtitulo: 'Estado Observado con FECHA LIBERADO en el período',
        icono: Icons.report_problem,
        accion: seg(_granObs, (v) => _granObs = v, {'semana': 'Semana', 'mes': 'Mes'}),
        child: GraficoBarras(puntosDe(obsSerie, etiqueta: etiquetaFecha), color: rojo),
      ),
      _AnalisisPendientes(d: d),
      _Trazabilidad(d: d),
      _CalidadDatos(d: d),
      _Fuente(d: d),
    ];
  }
}

class _KpiCard extends StatelessWidget {
  final String titulo, valor;
  final IconData icono;
  final Color color;
  final VoidCallback onInfo;
  const _KpiCard(this.titulo, this.valor, this.icono, this.color, this.onInfo);
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.all(4),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onInfo,
          child: Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: color, width: 3))),
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(color: color.withOpacity(.12), borderRadius: BorderRadius.circular(8)),
                  child: Icon(icono, size: 16, color: color),
                ),
                const Spacer(),
                const Icon(Icons.info_outline, size: 14, color: Colors.grey),
              ]),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  child: Text(valor, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.3)),
                ),
              ),
              Text(titulo, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ),
      );
}

/// v1.7 · Título de grupo con su alcance (qué es responsabilidad de Calidad y qué no).
class _TituloGrupo extends StatelessWidget {
  final String titulo, alcance;
  final IconData icono;
  const _TituloGrupo(this.titulo, this.alcance, this.icono);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icono, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(child: TituloAjustado(titulo.toUpperCase(),
              estilo: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, letterSpacing: .8, color: cs.primary))),
        ]),
        const SizedBox(height: 2),
        Text(alcance, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

/// v1.7 · Cabecera ejecutiva: período, corte y las tres cifras que resumen la gestión, con su origen.
class _ResumenEjecutivo extends StatelessWidget {
  final Map<String, dynamic> d, k;
  const _ResumenEjecutivo({required this.d, required this.k});
  @override
  Widget build(BuildContext context) {
    Widget cifra(String v, String t) => Expanded(
          child: Column(children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800))),
            TituloAjustado(t, alineacion: TextAlign.center, estilo: const TextStyle(color: Colors.white70, fontSize: 11.5)),
          ]),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [Theme.of(context).appBarTheme.backgroundColor ?? azulComesa, azulMedio]),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TituloAjustado('CONTROL DE CALIDAD · RESUMEN DE GESTIÓN',
            estilo: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, letterSpacing: .8, fontSize: 12.5)),
        const SizedBox(height: 2),
        Text('${descripcionPeriodo(d)} · corte ${d['corte']}', style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
        const SizedBox(height: 10),
        Row(children: [
          cifra('${k['atendidasPeriodo']}', 'Atendidas'),
          cifra('${k['pctLiberacion']} %', 'Liberación'),
          cifra('${k['pendientes']}', 'En espera'),
        ]),
        const SizedBox(height: 8),
        const Text('Fuente: Excel oficial de PCP (solo lectura) · cálculo del backend.',
            style: TextStyle(color: Colors.white60, fontSize: 10.5)),
      ]),
    );
  }
}

class _AnalisisPendientes extends StatelessWidget {
  final Map<String, dynamic> d;
  const _AnalisisPendientes({required this.d});
  @override
  Widget build(BuildContext context) {
    final p = _m(d['pendientes']);
    final lista = _l(p['lista']);
    final c = _m(p['conteos']);
    const tramos = [('MENOS_24', 'Menos de 24 horas', verdeComesa), ('H24_48', 'De 24 a 48 horas', ambar),
      ('H48_72', 'De 48 a 72 horas', Colors.deepOrange), ('MAS_72', 'Más de 72 horas', rojo), ('SIN_DATO', 'Sin fecha interpretable', Colors.blueGrey)];
    return TarjetaGrafico(
      titulo: 'Análisis de pendientes (${p['total']})',
      subtitulo: 'Tiempo transcurrido desde la solicitud DECLARADA; la referencia de detección se muestra aparte.',
      icono: Icons.pending_actions,
      child: Column(children: [
        if (c.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(spacing: 8, runSpacing: 6, children: [
              for (final e in [('Hoy', c['hoy'], verdeComesa), ('Ayer', c['ayer'], ambar), ('Anteriores', c['anteriores'], Colors.deepOrange),
                ('> 48 h', c['mas48'], Colors.deepOrange), ('> 72 h', c['mas72'], rojo), ('Fecha no disponible', c['sinFecha'], Colors.blueGrey)])
                Chip(
                  avatar: CircleAvatar(backgroundColor: e.$3, child: Text('${e.$2 ?? 0}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800))),
                  label: Text(e.$1),
                ),
            ]),
          ),
        for (final t in tramos)
          if (lista.any((x) => x['tramo'] == t.$1))
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              leading: CircleAvatar(radius: 14, backgroundColor: t.$3, child: Text('${lista.where((x) => x['tramo'] == t.$1).length}',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800))),
              title: Text(t.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
              children: [
                for (final x in lista.where((x) => x['tramo'] == t.$1))
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 8),
                    title: Text('OT ${x['ot']} · ${x['codigo']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${x['proceso']} · solicitó ${x['solicitante']}\n'
                        'Declarada: ${x['fecha']} ${x['hora']} · $kEtiquetaDeteccion: ${'${x['detectado']}'.isEmpty ? 'no disponible (línea base)' : x['detectado']}'),
                    isThreeLine: true,
                    trailing: Text(x['horas'] == null ? '—' : textoHoras((x['horas'] as num).toDouble()),
                        style: TextStyle(color: t.$3, fontWeight: FontWeight.w800)),
                  ),
              ],
            ),
        if (lista.isEmpty) const SinDatosGrafico('No hay solicitudes pendientes con los filtros seleccionados.'),
      ]),
    );
  }
}

String textoHoras(double h) => h < 24 ? '${h.toStringAsFixed(1)} h' : '${h ~/ 24} d ${(h % 24).round()} h';

class _Trazabilidad extends StatelessWidget {
  final Map<String, dynamic> d;
  const _Trazabilidad({required this.d});
  @override
  Widget build(BuildContext context) {
    final a = _m(d['auditoria']);
    final lista = _l(a['lista']);
    Widget fila(String t, String v, [Color? c]) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [Expanded(child: Text(t)), Text(v, style: TextStyle(fontWeight: FontWeight.w800, color: c))]),
        );
    return TarjetaGrafico(
      titulo: 'Trazabilidad temporal',
      subtitulo: 'Hora declarada (A/B) · hora real de creación (no verificable) · referencia de detección de COMESA QC',
      icono: Icons.schedule,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.blueGrey.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
          child: Text('$kHoraRealNoVerificable (${a['horaRealNoVerificables']} solicitudes). $kHoraRealMotivo', style: const TextStyle(fontSize: 12.5)),
        ),
        const SizedBox(height: 10),
        fila('Solicitudes con hora real de creación no verificable', '${a['horaRealNoVerificables']}', Colors.blueGrey),
        fila('Comparadas: declarada vs. referencia de detección', '${a['comparadas']}'),
        fila('Diferencia mayor a 30 min', '${a['mayor30']}', ambar),
        fila('Diferencia mayor a 1 hora', '${a['mayor60']}', Colors.deepOrange),
        fila('Diferencia mayor a 2 horas', '${a['mayor120']}', rojo),
        fila('Promedio declarada → referencia de detección', a['promedioMin'] == null ? '—' : '${a['promedioMin']} min'),
        const SizedBox(height: 8),
        BarrasHorizontales([for (final e in _l(a['distribucion'])) Punto('${e['k']}', (e['v'] as num).toDouble(), ambar)]),
        const SizedBox(height: 6),
        Text('${a['nota']}', style: const TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic)),
        if (lista.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Mayores diferencias', style: TextStyle(fontWeight: FontWeight.w700)),
          for (final x in lista.take(10))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('OT ${x['ot']} · ${x['codigo']} · ${x['solicitante']}'),
              subtitle: Text('Declarada ${x['declarada']} · $kEtiquetaDeteccion ${x['detectado']}'),
              trailing: Text('${x['difMin']} min', style: TextStyle(fontWeight: FontWeight.w800, color: ((x['difMin'] as num).abs() > 60) ? rojo : ambar)),
            ),
        ],
      ]),
    );
  }
}

class _CalidadDatos extends StatelessWidget {
  final Map<String, dynamic> d;
  const _CalidadDatos({required this.d});
  @override
  Widget build(BuildContext context) {
    final c = _m(d['calidad']);
    final items = [
      ('Liberadas u observadas sin FECHA LIBERADO', c['atendidasSinFechaLib']),
      ('FECHA LIBERADO con formato inválido', c['fechaLibInvalida']),
      ('Liberadas sin «LIBERADO POR» (no atribuidas)', c['liberadasSinInspector']),
      ('Escrituras de inspector → nombres agrupados', '${c['variantesInspector']} → ${c['inspectoresAgrupados']}'),
      ('Fecha de solicitud posterior a hoy', c['fechaSolicitudFutura']),
      ('Solicitudes sin hora de solicitud', c['sinHoraSolicitud']),
      ('Estado no reconocido', c['estadoNoReconocido']),
    ];
    return TarjetaGrafico(
      titulo: 'Calidad de los datos del registro',
      subtitulo: 'Para jefatura: registros que afectan los indicadores (no se corrigen ni se estiman)',
      icono: Icons.fact_check,
      child: Column(children: [
        for (final i in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [Expanded(child: Text(i.$1, style: const TextStyle(fontSize: 13))), Text('${i.$2}', style: const TextStyle(fontWeight: FontWeight.w800))]),
          ),
      ]),
    );
  }
}

class _Fuente extends StatelessWidget {
  final Map<String, dynamic> d;
  const _Fuente({required this.d});
  @override
  Widget build(BuildContext context) {
    final f = _m(d['fuente']);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 70),
      child: Text(
          'Fuente: ${f['archivo']} · hoja ${f['hoja']} · modo ${f['modo']} · fecha de corte ${d['corte']} · '
          'calculado por el backend v${d['version']}${d['cache'] == true ? ' (caché de 60 s)' : ''}. '
          'Indicadores obtenidos solo de registros reales; no se estima ningún dato.',
          style: const TextStyle(fontSize: 11.5),
          textAlign: TextAlign.center),
    );
  }
}

class _SelectorOpcion extends StatefulWidget {
  final String titulo, actual;
  final List<Map<String, dynamic>> opciones;
  const _SelectorOpcion({required this.titulo, required this.opciones, required this.actual});
  @override
  State<_SelectorOpcion> createState() => _SelectorOpcionState();
}

class _SelectorOpcionState extends State<_SelectorOpcion> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final q = _q.toUpperCase();
    final l = widget.opciones.where((o) => q.isEmpty || '${o['n']}'.toUpperCase().contains(q)).toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .75,
        child: Column(children: [
          ListTile(title: Text(widget.titulo, style: const TextStyle(fontWeight: FontWeight.w800))),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar'),
              onChanged: (t) => setState(() => _q = t),
            ),
          ),
          ListTile(leading: const Icon(Icons.clear_all), title: const Text('Todos'), onTap: () => Navigator.pop(context, '')),
          Expanded(
            child: ListView.builder(
              itemCount: l.length,
              itemBuilder: (_, i) => ListTile(
                selected: l[i]['k'] == widget.actual,
                title: Text('${l[i]['n']}'),
                trailing: Text('${l[i]['c']}'),
                onTap: () => Navigator.pop(context, '${l[i]['k']}'),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
