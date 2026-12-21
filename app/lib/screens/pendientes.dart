import 'dart:async';
// v1.5.0 · LIBERACIONES PENDIENTES agrupadas por FECHA DECLARADA (col. A del Excel).
// Usa los datos ya sincronizados (cero consultas adicionales al backend). No confunde la fecha
// declarada con la hora real de creación (no verificable) ni con la referencia de detección del sistema.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets/estado_sync.dart';
import 'detalle.dart';
import '../procesos.dart';
import '../widgets/filtro_areas.dart';
import '../widgets/recuadro_cantidad.dart';
import '../widgets/panel_envios.dart';

enum FiltroDia { todas, hoy, ayer, ultimos7, antiguas }

const nombresFiltroDia = {
  FiltroDia.todas: 'Todas',
  FiltroDia.hoy: 'Hoy',
  FiltroDia.ayer: 'Ayer',
  FiltroDia.ultimos7: 'Últimos 7 días',
  FiltroDia.antiguas: 'Más antiguas',
};

const _dias = ['LUNES', 'MARTES', 'MIÉRCOLES', 'JUEVES', 'VIERNES', 'SÁBADO', 'DOMINGO'];

class ItemPendiente {
  final Solicitud s;
  final DateTime? fecha;
  final (Duration, String)? edad;
  const ItemPendiente(this.s, this.fecha, this.edad);
}

class GrupoDia {
  final DateTime? fecha;
  final String etiqueta;
  final String tipo; // ANTERIOR · AYER · HOY · POSTERIOR · SIN_FECHA
  final List<ItemPendiente> items;
  const GrupoDia(this.fecha, this.etiqueta, this.tipo, this.items);
}

class ConteosPendientes {
  final int total, hoy, ayer, anteriores, posteriores, sinFecha, mas24, mas48, mas72;
  const ConteosPendientes(this.total, this.hoy, this.ayer, this.anteriores, this.posteriores, this.sinFecha, this.mas24, this.mas48, this.mas72);
}

/// Pendientes reales: solicitudes completas (OT, código, cantidad) con estado pendiente. Mismo
/// criterio que el backend (Dashboard), para que los totales coincidan.
List<ItemPendiente> pendientesReales(SheetData d, DateTime ahoraUtc) => d.filas
    .where((s) => s.lista && s.estado == EstadoQC.pendiente)
    .map((s) => ItemPendiente(s, fechaDeclarada(d, s), antiguedad(d, s, ahoraUtc)))
    .toList();

ConteosPendientes contarPendientes(List<ItemPendiente> l, DateTime hoyLima) {
  final hoy = DateTime(hoyLima.year, hoyLima.month, hoyLima.day), ayer = hoy.subtract(const Duration(days: 1));
  int c(bool Function(ItemPendiente) f) => l.where(f).length;
  bool h(ItemPendiente x, int n) => x.edad != null && x.edad!.$1.inMinutes >= n * 60;
  return ConteosPendientes(
    l.length,
    c((x) => x.fecha == hoy),
    c((x) => x.fecha == ayer),
    c((x) => x.fecha != null && x.fecha!.isBefore(ayer)),
    c((x) => x.fecha != null && x.fecha!.isAfter(hoy)),
    c((x) => x.fecha == null),
    c((x) => h(x, 24)),
    c((x) => h(x, 48)),
    c((x) => h(x, 72)),
  );
}

/// Agrupa por día: días anteriores (del más antiguo al más reciente) → ayer → hoy → posteriores →
/// «Fecha no disponible». Dentro de cada día, de la más antigua a la más reciente.
List<GrupoDia> agruparPorDia(List<ItemPendiente> todas, DateTime hoyLima,
    {FiltroDia filtro = FiltroDia.todas, String proceso = '', String cliente = '', String texto = '', required SheetData d}) {
  final hoy = DateTime(hoyLima.year, hoyLima.month, hoyLima.day), ayer = hoy.subtract(const Duration(days: 1));
  final hace7 = hoy.subtract(const Duration(days: 6));
  // v1.9.0 · Búsqueda en TODOS los campos de la fila (OT, código, descripción, ítem, ubicación, solicitante, cliente…),
  // sin tildes ni mayúsculas; varias palabras deben aparecer todas (en cualquier orden y campo).
  final palabras = normalizar(texto).split(' ').where((w) => w.isNotEmpty).toList();
  bool pasa(ItemPendiente x) {
    final f = x.fecha;
    switch (filtro) {
      case FiltroDia.hoy:
        if (f != hoy) return false;
      case FiltroDia.ayer:
        if (f != ayer) return false;
      case FiltroDia.ultimos7:
        if (f == null || f.isBefore(hace7) || f.isAfter(hoy)) return false;
      case FiltroDia.antiguas:
        if (f == null || !f.isBefore(hace7)) return false;
      case FiltroDia.todas:
        break;
    }
    if (proceso.isNotEmpty && d.val(x.s, 'PROCESO').toUpperCase() != proceso.toUpperCase()) return false;
    if (cliente.isNotEmpty && d.val(x.s, 'CLIENTE').toUpperCase() != cliente.toUpperCase()) return false;
    if (palabras.isNotEmpty && !palabras.every(x.s.textoBusqueda.contains)) return false;
    return true;
  }

  final mapa = <DateTime?, List<ItemPendiente>>{};
  for (final x in todas.where(pasa)) {
    (mapa[x.fecha] ??= []).add(x);
  }
  String fmt(DateTime f) => '${f.day.toString().padLeft(2, '0')}/${f.month.toString().padLeft(2, '0')}/${f.year}';
  final fechas = mapa.keys.whereType<DateTime>().toList()..sort();
  final out = <GrupoDia>[];
  for (final f in fechas) {
    final items = mapa[f]!..sort((a, b) => (b.edad?.$1 ?? Duration.zero).compareTo(a.edad?.$1 ?? Duration.zero));
    if (f == hoy) {
      out.add(GrupoDia(f, 'HOY — ${fmt(f)}', 'HOY', items));
    } else if (f == ayer) {
      out.add(GrupoDia(f, 'AYER — ${fmt(f)}', 'AYER', items));
    } else if (f.isAfter(hoy)) {
      out.add(GrupoDia(f, 'POSTERIOR A HOY — ${fmt(f)}', 'POSTERIOR', items));
    } else {
      out.add(GrupoDia(f, '${_dias[f.weekday - 1]} ${fmt(f)}', 'ANTERIOR', items));
    }
  }
  if (mapa.containsKey(null)) out.add(GrupoDia(null, 'FECHA NO DISPONIBLE', 'SIN_FECHA', mapa[null]!));
  return out;
}

/// v1.8.4 · Pendientes: amarillo con menos de 24 h, rojo desde las 24 h (sin fecha: gris, no se inventa la antigüedad).
Color colorEdad(Duration? e) => e == null ? Colors.blueGrey : colorSemaforo(EstadoQC.pendiente, e);

class PendientesScreen extends StatefulWidget {
  final VoidCallback? onVerTodas;
  const PendientesScreen({super.key, this.onVerTodas});
  @override
  State<PendientesScreen> createState() => _PendientesScreenState();
}

class _PendientesScreenState extends State<PendientesScreen> {
  FiltroDia _filtro = FiltroDia.todas;
  String _proceso = '', _cliente = '', _texto = '';
  final Set<String> _contraidos = {};
  final _buscar = TextEditingController();
  Timer? _reloj; // v1.8.4: redibuja cada minuto → el color pasa a rojo justo al cumplir 24 h, sin recargar datos

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(minutes: 1), (_) { if (mounted) setState(() {}); });
    unawaited(_cargarFiltros());
  }

  // v1.9.0 · Los filtros se recuerdan en el teléfono (al volver a abrir la app siguen aplicados).
  static const _kFiltros = 'pref_pend_filtros_v1';
  Future<void> _cargarFiltros() async {
    try {
      final l = (await SharedPreferences.getInstance()).getStringList(_kFiltros);
      if (l == null || l.length < 4 || !mounted) return;
      setState(() {
        _filtro = FiltroDia.values.firstWhere((f) => f.name == l[0], orElse: () => FiltroDia.todas);
        _proceso = l[1];
        _cliente = l[2];
        _texto = l[3];
        _buscar.text = _texto;
      });
      _guardados = l.join('\u0001');
    } catch (_) {}
  }

  String _guardados = '';
  void _guardarFiltros() {
    final l = [_filtro.name, _proceso, _cliente, _texto];
    if (l.join('\u0001') == _guardados) return;
    _guardados = l.join('\u0001');
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.setStringList(_kFiltros, l))
        .catchError((_) => false));
  }

  bool get _hayFiltros => _filtro != FiltroDia.todas || _proceso.isNotEmpty || _cliente.isNotEmpty || _texto.isNotEmpty;

  void _limpiarFiltros() {
    setState(() {
      _filtro = FiltroDia.todas;
      _proceso = _cliente = _texto = '';
      _buscar.clear();
    });
    _guardarFiltros();
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _guardarFiltros();
  }

  @override
  void dispose() {
    _reloj?.cancel();
    _buscar.dispose();
    super.dispose();
  }

  Future<void> _elegir(String titulo, List<String> opciones, String actual, void Function(String) set) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .6,
          child: ListView(children: [
            ListTile(title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800))),
            ListTile(leading: const Icon(Icons.clear_all), title: const Text('Todos'), onTap: () => Navigator.pop(context, '')),
            for (final o in opciones) ListTile(selected: o == actual, title: Text(o), onTap: () => Navigator.pop(context, o)),
          ]),
        ),
      ),
    );
    if (r != null) setState(() => set(r));
  }

  /// v1.7: al cambiar las áreas se CONSERVAN la búsqueda, el día y el cliente. El filtro de valor
  /// de PROCESO se quita si ya no pertenece a las áreas elegidas (se avisa).
  void _alCambiarAreas(Set<String> sel) {
    if (_proceso.isNotEmpty && !sel.contains(areaDeProceso(_proceso).clave)) {
      final quitado = _proceso;
      setState(() => _proceso = '');
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text('Se quitó el filtro «$quitado» porque su área no está seleccionada.'),
        duration: const Duration(seconds: 3),
      ));
    }
    appState.setAreasPendientes(sel);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([appState, colaLiberaciones]),
      builder: (context, _) {
        final d = appState.data;
        final ahora = DateTime.now().toUtc();
        final hoy = ahoraPeru();
        // v1.7: primero las áreas elegidas; los contadores del filtro usan TODAS las pendientes.
        // v1.9.0: las piezas con una liberación EN ENVÍO salen de la lista al instante (se ven en el panel de envío);
        // si el servidor la rechaza, vuelven a la lista. Solo con la confirmación quedan liberadas.
        final todasAreas = d == null
            ? <ItemPendiente>[]
            : pendientesReales(d, ahora).where((x) => colaLiberaciones.enCursoPara(x.s.id) == null).toList();
        final sel = appState.areasPendientes;
        final todas = todasAreas.where((x) => sel.contains(x.s.area)).toList();
        final cont = contarPendientes(todas, hoy);
        final grupos = d == null
            ? <GrupoDia>[]
            : agruparPorDia(todas, hoy, filtro: _filtro, proceso: _proceso, cliente: _cliente, texto: _texto, d: d);
        final visibles = grupos.fold<int>(0, (a, g) => a + g.items.length);
        final procesos = {for (final x in todas) d!.val(x.s, 'PROCESO')}.where((e) => e.isNotEmpty).toList()..sort();
        final clientes = {for (final x in todas) d!.val(x.s, 'CLIENTE')}.where((e) => e.isNotEmpty).toList()..sort();
        final incompletas = d == null ? 0 : d.filas.where((s) => !s.lista && s.estado == EstadoQC.pendiente).length;
        final primeraAnterior = grupos.indexWhere((g) => g.tipo == 'ANTERIOR');
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            title: const Text('Pendientes', maxLines: 1, overflow: TextOverflow.ellipsis),
            // v1.9.0 · Búsqueda fija bajo la barra: no se desplaza con la lista ni la tapa el teclado.
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(58),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: TextField(
                  key: const ValueKey('buscar_pendientes'),
                  controller: _buscar,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Buscar OT, código, descripción, ubicación…',
                    suffixIcon: _texto.isEmpty
                        ? null
                        : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() { _buscar.clear(); _texto = ''; })),
                  ),
                  onChanged: (t) => setState(() => _texto = t),
                ),
              ),
            ),
            actions: [
              IconButton(
                tooltip: _contraidos.isEmpty ? 'Contraer todo' : 'Expandir todo',
                icon: Icon(_contraidos.isEmpty ? Icons.unfold_less : Icons.unfold_more),
                onPressed: () => setState(() => _contraidos.isEmpty ? _contraidos.addAll(grupos.map((g) => g.etiqueta)) : _contraidos.clear()),
              ),
              const BotonSync(),
            ],
          ),
          body: d == null
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Sin datos sincronizados todavía.')))
              : RefreshIndicator(
                  onRefresh: () => appState.refresh(),
                  child: ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [
                    const AvisoConexion(),
                    const PanelEnvios(),
                    FiltroAreasBar(seleccion: sel, conteo: contarPorArea(todasAreas.map((x) => x.s)), alCambiar: _alCambiarAreas),
                    _Resumen(c: cont),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Row(children: [
                        for (final f in FiltroDia.values)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(label: Text(nombresFiltroDia[f]!), selected: _filtro == f, onSelected: (_) => setState(() => _filtro = f)),
                          ),
                        InputChip(
                          avatar: const Icon(Icons.precision_manufacturing, size: 16),
                          label: Text(_proceso.isEmpty ? 'Proceso' : _proceso),
                          selected: _proceso.isNotEmpty,
                          onPressed: () => _elegir('Proceso', procesos, _proceso, (v) => _proceso = v),
                          onDeleted: _proceso.isEmpty ? null : () => setState(() => _proceso = ''),
                        ),
                        const SizedBox(width: 6),
                        InputChip(
                          avatar: const Icon(Icons.business, size: 16),
                          label: Text(_cliente.isEmpty ? 'Cliente' : _cliente, overflow: TextOverflow.ellipsis),
                          selected: _cliente.isNotEmpty,
                          onPressed: () => _elegir('Cliente', clientes, _cliente, (v) => _cliente = v),
                          onDeleted: _cliente.isEmpty ? null : () => setState(() => _cliente = ''),
                        ),
                        if (_hayFiltros) ...[
                          const SizedBox(width: 6),
                          ActionChip(
                            key: const ValueKey('limpiar_filtros'),
                            avatar: const Icon(Icons.filter_alt_off, size: 16),
                            label: const Text('Limpiar filtros'),
                            onPressed: _limpiarFiltros,
                          ),
                        ],
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                      child: Text('$visibles de ${cont.total} pendientes en las áreas elegidas · agrupadas por fecha del Excel',
                          style: const TextStyle(fontSize: 11.5)),
                    ),
                    if (grupos.isEmpty)
                      const Padding(padding: EdgeInsets.all(28), child: Center(child: Text('No hay solicitudes pendientes con estos filtros.'))),
                    for (var i = 0; i < grupos.length; i++) ...[
                      if (i == primeraAnterior)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 10, 16, 2),
                          child: Text('DÍAS ANTERIORES', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1, fontSize: 12.5)),
                        ),
                      _GrupoCard(
                        g: grupos[i],
                        d: d,
                        abierto: !_contraidos.contains(grupos[i].etiqueta),
                        alCambiar: (v) => setState(() => v ? _contraidos.remove(grupos[i].etiqueta) : _contraidos.add(grupos[i].etiqueta)),
                      ),
                    ],
                    if (incompletas > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: Text('Además hay $incompletas fila(s) pendientes incompletas en el Excel (faltan OT, código o cantidad); '
                            'no se cuentan hasta que PCP las complete.', style: const TextStyle(fontSize: 12, color: ambar)),
                      ),
                    if (widget.onVerTodas != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: OutlinedButton.icon(onPressed: widget.onVerTodas, icon: const Icon(Icons.list), label: const Text('Ver todas las solicitudes')),
                      ),
                  ]),
                ),
        );
      },
    );
  }
}

class _Resumen extends StatelessWidget {
  final ConteosPendientes c;
  const _Resumen({required this.c});
  @override
  Widget build(BuildContext context) {
    Widget dato(String t, int v, Color col) => Expanded(
          child: Column(children: [
            Text('$v', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: col)),
            Text(t, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        child: Column(children: [
          Text('${c.total} PENDIENTES', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: .6)),
          const SizedBox(height: 8),
          Row(children: [
            dato('Hoy', c.hoy, verdeComesa),
            dato('Ayer', c.ayer, ambar),
            dato('Anteriores', c.anteriores, Colors.deepOrange),
            dato('> 48 h', c.mas48, Colors.deepOrange),
            dato('> 72 h', c.mas72, rojo),
          ]),
          if (c.sinFecha + c.posteriores > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Fecha no disponible: ${c.sinFecha} · fecha posterior a hoy: ${c.posteriores}', style: const TextStyle(fontSize: 11.5)),
            ),
        ]),
      ),
    );
  }
}

class _GrupoCard extends StatelessWidget {
  final GrupoDia g;
  final SheetData d;
  final bool abierto;
  final void Function(bool) alCambiar;
  const _GrupoCard({required this.g, required this.d, required this.abierto, required this.alCambiar});

  @override
  Widget build(BuildContext context) {
    final maxEdad = g.items.map((x) => x.edad?.$1).whereType<Duration>().fold<Duration?>(null, (a, b) => a == null || b > a ? b : a);
    final col = g.tipo == 'SIN_FECHA' ? Colors.blueGrey : colorEdad(maxEdad);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(g.etiqueta),
        initiallyExpanded: abierto,
        onExpansionChanged: alCambiar,
        shape: const Border(),
        leading: CircleAvatar(
          backgroundColor: col,
          child: Text('${g.items.length}', style: TextStyle(color: sobre(col), fontWeight: FontWeight.w900)),
        ),
        title: Text(g.etiqueta, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(g.tipo == 'SIN_FECHA'
            ? 'La columna A está vacía o con formato incorrecto (no se inventa la fecha)'
            : '${g.items.length} pendiente(s)${maxEdad == null ? '' : ' · la más antigua: ${textoDuracion(maxEdad)}'}'),
        children: [for (final x in g.items) _Item(x: x, d: d)],
      ),
    );
  }
}

/// v1.8.4 · Tarjeta COMPACTA: lote (OT), código, lugar, quién solicitó, hora del Excel y recuadro con la cantidad.
/// El color de la barra izquierda y del recuadro es el semáforo (pendiente < 24 h amarillo, ≥ 24 h rojo).
class _Item extends StatelessWidget {
  final ItemPendiente x;
  final SheetData d;
  const _Item({required this.x, required this.d});
  @override
  Widget build(BuildContext context) {
    final col = colorEdad(x.edad?.$1);
    final s = x.s;
    String v(String k) => d.val(s, k).trim();
    final ubic = v('UBICACION');
    final lugar = ubic.isNotEmpty ? ubic : areaPorClave(s.area).nombre;
    final hora = [v('FECHA'), v('HORA_SOL')].where((t) => t.isNotEmpty).join(' ');
    final suave = Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      key: ValueKey('tarjeta_pendiente_${s.fila}'),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetalleScreen(id: s.id, fila: s.fila))),
      child: Container(
        decoration: BoxDecoration(border: Border(left: BorderSide(color: col, width: 4), top: BorderSide(color: Theme.of(context).dividerColor.withOpacity(.35)))),
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: v('OT').isEmpty ? '—' : v('OT'), style: TextStyle(fontSize: 12, color: suave, fontWeight: FontWeight.w600)),
                  const TextSpan(text: '  '),
                  TextSpan(text: v('CODIGO').isEmpty ? '—' : v('CODIGO'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (v('DESCRIPCION').isNotEmpty)
                Text(v('DESCRIPCION'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
              Text(
                [
                  lugar,
                  v('SOLICITADO_POR'),
                  hora.isEmpty ? 'sin hora' : hora,
                  // v1.9.0 · Avance parcial visible (lo ya liberado u observado de esta solicitud).
                  if (v('CANT_LIB').isNotEmpty || v('CANT_OBS').isNotEmpty) 'lib ${v('CANT_LIB').isEmpty ? '0' : v('CANT_LIB')}'
                      '${v('CANT_OBS').isEmpty ? '' : ' · obs ${v('CANT_OBS')}'}',
                ].where((t) => t.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: suave),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          RecuadroCantidad(cantidad: v('CANT'), color: col),
        ]),
      ),
    );
  }
}

