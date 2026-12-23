// v1.8 · GALERÍA DE EVIDENCIAS: busca en el índice del backend (código, OT, fecha, ubicación, tipo) y
// recupera cada fotografía desde Telegram BAJO DEMANDA (miniaturas con caché; la imagen grande solo al abrirla).
// Nunca se descarga el repositorio completo al teléfono.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../api.dart' show ApiException;
import '../evidencias.dart';
import '../main.dart';
import '../theme.dart';

/// Caché de fotografías: memoria (hasta 80) + disco temporal (el sistema puede limpiarlo).
class CacheFotos {
  CacheFotos._();
  static final instancia = CacheFotos._();
  final _mem = <String, (Uint8List, DateTime)>{}; // orden de inserción (LinkedHashMap): sirve como LRU
  final _enCurso = <String, Future<Uint8List>>{};
  Directory? _dir;
  /// v1.8.4 · Vigencia de una copia local: pasado este tiempo se vuelve a pedir al backend, que comprueba si la foto
  /// sigue en Telegram (así una foto eliminada no se sigue mostrando con una miniatura antigua).
  static const vigencia = Duration(minutes: 15);
  /// Fotos que el backend informó como ELIMINADA / NO_DISPONIBLE en esta sesión.
  final noDisponibles = <String>{};

  Future<Uint8List> obtener(String idFoto, {required bool mini}) {
    if (noDisponibles.contains(idFoto)) return Future.error(const FotoNoDisponible(true));
    final k = '${idFoto}_${mini ? 'm' : 'g'}';
    final m = _mem.remove(k);
    if (m != null && DateTime.now().difference(m.$2) < vigencia) {
      _mem[k] = m;
      return Future.value(m.$1);
    }
    return _enCurso[k] ??= _cargar(k, idFoto, mini).whenComplete(() => _enCurso.remove(k));
  }

  /// Borra de memoria y del disco las copias de una foto eliminada en Telegram.
  Future<void> olvidar(String idFoto) async {
    noDisponibles.add(idFoto);
    for (final t in ['m', 'g']) {
      _mem.remove('${idFoto}_$t');
      try {
        final f = _dir == null ? null : File('${_dir!.path}/${idFoto}_$t.jpg');
        if (f != null && await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<Uint8List> _cargar(String k, String idFoto, bool mini) async {
    try {
      _dir ??= await Directory('${(await getTemporaryDirectory()).path}/evid_cache').create(recursive: true);
    } catch (_) {/* sin disco: solo memoria */}
    final f = _dir == null ? null : File('${_dir!.path}/$k.jpg');
    if (f != null && await f.exists() && DateTime.now().difference(await f.lastModified()) < vigencia) {
      final b = await f.readAsBytes();
      _guardarMem(k, b);
      return b;
    }
    final Uint8List b;
    try {
      b = await appState.api.getFotoEvidencia(idFoto, mini: mini);
    } on ApiException catch (e) {
      if (e.code == 'FOTO_ELIMINADA' || e.code == 'FOTO_NO_DISPONIBLE') {
        await olvidar(idFoto);
        throw FotoNoDisponible(e.code == 'FOTO_ELIMINADA');
      }
      rethrow;
    }
    _guardarMem(k, b);
    if (f != null) {
      try {
        await f.writeAsBytes(b);
      } catch (_) {}
    }
    return b;
  }

  void _guardarMem(String k, Uint8List b) {
    _mem[k] = (b, DateTime.now());
    while (_mem.length > 80) {
      _mem.remove(_mem.keys.first);
    }
  }
}

/// v1.8.4 · La fotografía fue eliminada del grupo de Telegram ([eliminada]) o ya no se puede recuperar.
class FotoNoDisponible implements Exception {
  final bool eliminada;
  const FotoNoDisponible(this.eliminada);
  String get mensaje => eliminada ? 'Eliminada en Telegram' : 'Ya no se puede recuperar';
}

/// Estado de una foto según el índice del backend (DISPONIBLE, ELIMINADA, NO_DISPONIBLE).
bool fotoDisponible(Map<String, dynamic> f) {
  final e = '${f['estado'] ?? ''}';
  return (e.isEmpty || e == 'DISPONIBLE') && !CacheFotos.instancia.noDisponibles.contains('${f['id']}');
}

class EvidenciasScreen extends StatefulWidget {
  const EvidenciasScreen({super.key});
  @override
  State<EvidenciasScreen> createState() => _EvidenciasScreenState();
}

class _EvidenciasScreenState extends State<EvidenciasScreen> {
  final _q = TextEditingController(), _ubic = TextEditingController(), _insp = TextEditingController();
  String _tipo = '';
  DateTime? _desde, _hasta;
  final List<Map<String, dynamic>> _items = [];
  int _total = 0, _pagina = 0;
  bool _cargando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    colaEvidencias.cargar();
    _buscar();
  }

  @override
  void dispose() {
    _q.dispose();
    _ubic.dispose();
    _insp.dispose();
    super.dispose();
  }

  String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _buscar({bool mas = false}) async {
    if (_cargando) return;
    setState(() {
      _cargando = true;
      _error = null;
      if (!mas) {
        _items.clear();
        _pagina = 0;
      }
    });
    try {
      final j = await appState.api.getEvidencias({
        'tipo': _tipo,
        'q': _q.text.trim(),
        'ubicacion': _ubic.text.trim(),
        'inspector': _insp.text.trim(),
        'desde': _desde == null ? '' : _ymd(_desde!),
        'hasta': _hasta == null ? '' : _ymd(_hasta!),
        'pagina': '${_pagina + 1}',
        'tam': '20',
      });
      setState(() {
        _pagina++;
        _total = (j['total'] as num?)?.toInt() ?? 0;
        _items.addAll((j['items'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
      });
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _fecha(bool desde) async {
    final x = await showDatePicker(
        context: context, initialDate: (desde ? _desde : _hasta) ?? DateTime.now(), firstDate: DateTime(2026), lastDate: DateTime(2030));
    if (x == null) return;
    setState(() => desde ? _desde = x : _hasta = x);
    _buscar();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // v1.8.4 · Dos apartados: «Historial de subidas» (estado real de cada envío) y «Búsqueda de evidencias» (índice FOTOS
    // del backend con filtros; las imágenes se descargan bajo demanda al abrir cada tarjeta).
    return DefaultTabController(
      length: 2,
      child: Scaffold(
      appBar: AppBar(
        title: const Text('Evidencias fotográficas'),
        bottom: const TabBar(
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          indicatorColor: Colors.white,
          tabs: [Tab(icon: Icon(Icons.cloud_upload_outlined), text: 'Historial de subidas'), Tab(icon: Icon(Icons.search), text: 'Búsqueda de evidencias')],
        ),
      ),
      body: TabBarView(children: [
        const _HistorialSubidas(),
        RefreshIndicator(
        onRefresh: () => _buscar(),
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Column(children: [
              TextField(
                controller: _q,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _buscar(),
                decoration: InputDecoration(
                  labelText: 'Código u OT',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: () => _buscar()),
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: '', label: Text('Todas')),
                  ButtonSegment(value: tipoLiberacion, label: Text('Liberaciones'), icon: Icon(Icons.verified, size: 16)),
                  ButtonSegment(value: tipoObservacion, label: Text('Observaciones'), icon: Icon(Icons.report_problem, size: 16)),
                ],
                selected: {_tipo},
                showSelectedIcon: false,
                onSelectionChanged: (v) {
                  setState(() => _tipo = v.first);
                  _buscar();
                },
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: ActionChip(
                    avatar: const Icon(Icons.event, size: 16),
                    label: Text(_desde == null ? 'Desde' : 'Desde ${_ymd(_desde!)}'),
                    onPressed: () => _fecha(true),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: ActionChip(
                    avatar: const Icon(Icons.event, size: 16),
                    label: Text(_hasta == null ? 'Hasta' : 'Hasta ${_ymd(_hasta!)}'),
                    onPressed: () => _fecha(false),
                  ),
                ),
                if (_desde != null || _hasta != null)
                  IconButton(
                    tooltip: 'Quitar fechas',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      setState(() => _desde = _hasta = null);
                      _buscar();
                    },
                  ),
              ]),
              TextField(
                controller: _ubic,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _buscar(),
                decoration: const InputDecoration(labelText: 'Ubicación (opcional)', prefixIcon: Icon(Icons.place_outlined)),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _insp,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _buscar(),
                decoration: const InputDecoration(labelText: 'Inspector (opcional)', prefixIcon: Icon(Icons.person_search_outlined)),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(_cargando && _items.isEmpty ? 'Buscando…' : '$_total registro(s) con evidencias',
                style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
          ),
          if (_error != null)
            Card(
              color: rojo.withOpacity(.08),
              child: ListTile(leading: const Icon(Icons.error_outline, color: rojo), title: const Text('No se pudo consultar'), subtitle: Text(_error!)),
            ),
          for (final it in _items) _TarjetaEvidencia(item: it),
          if (_cargando) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          if (!_cargando && _items.length < _total)
            Padding(
              padding: const EdgeInsets.all(12),
              child: OutlinedButton(onPressed: () => _buscar(mas: true), child: Text('Cargar más (${_total - _items.length})')),
            ),
        ]),
      ),
      ]),
      ),
    );
  }
}

/// v1.8.4 · Historial de subidas: lo enviado desde ESTE teléfono (estado real y tiempos medidos) y las últimas
/// subidas de todo el equipo según el índice del backend (fecha, código, OT, inspector, cantidad de fotos, estado).
class _HistorialSubidas extends StatefulWidget {
  const _HistorialSubidas();
  @override
  State<_HistorialSubidas> createState() => _HistorialSubidasState();
}

String _fotosTexto(Map<String, dynamic> it) {
  final f = (it['fotos'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  final d = f.where(fotoDisponible).length;
  return d == f.length ? '${f.length} foto(s)' : '$d de ${f.length} foto(s) disponibles (resto eliminado en Telegram)';
}

class _HistorialSubidasState extends State<_HistorialSubidas> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _equipo = [];
  bool _cargando = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() { _cargando = true; _error = null; });
    try {
      await colaEvidencias.cargar();
      final j = await appState.api.getEvidencias({'pagina': '1', 'tam': '30'});
      if (mounted) setState(() => _equipo = (j['items'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList());
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final suave = Theme.of(context).colorScheme.onSurfaceVariant;
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        const _ColaEnvio(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text('ÚLTIMAS SUBIDAS DEL EQUIPO', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: .8, fontSize: 12.5, color: suave)),
        ),
        if (_cargando && _equipo.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (_error != null)
          Card(color: rojo.withOpacity(.08), child: ListTile(leading: const Icon(Icons.error_outline, color: rojo), title: const Text('No se pudo consultar'), subtitle: Text(_error!))),
        if (!_cargando && _error == null && _equipo.isEmpty)
          const ListTile(leading: Icon(Icons.photo_library_outlined), title: Text('Aún no hay evidencias registradas')),
        for (final it in _equipo)
          Card(
            child: ListTile(
              leading: Icon(it['tipo'] == tipoLiberacion ? Icons.verified : Icons.report_problem,
                  color: it['tipo'] == tipoLiberacion ? verdeComesa : rojoIntenso),
              title: Text('COD ${it['codigo']} · OT ${it['ot']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${'${it['fecha']}'.replaceFirst('T', ' ')} · ${'${it['subidoPor']}'.isNotEmpty ? it['subidoPor'] : it['inspector']}\n'
                  '${_fotosTexto(it)} · ${it['tipo'] == tipoLiberacion ? 'Liberación' : 'Observación'}'),
              isThreeLine: true,
              trailing: const Text('ENVIADA', style: TextStyle(color: verdeComesa, fontWeight: FontWeight.w800, fontSize: 12)),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisorEvidencia(
                  item: it, fotos: (it['fotos'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList(), inicial: 0))),
            ),
          ),
      ]),
    );
  }
}

class _TarjetaEvidencia extends StatelessWidget {
  final Map<String, dynamic> item;
  const _TarjetaEvidencia({required this.item});

  @override
  Widget build(BuildContext context) {
    final esLib = item['tipo'] == tipoLiberacion;
    final color = esLib ? verdeComesa : rojo;
    final fotos = (item['fotos'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final fecha = '${item['fecha'] ?? ''}'.replaceFirst('T', ' ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
              child: Text(esLib ? 'LIBERACIÓN' : 'OBSERVACIÓN', style: TextStyle(color: sobre(color), fontSize: 11, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(fecha.length > 16 ? fecha.substring(0, 16) : fecha, style: const TextStyle(fontSize: 12))),
            Text(fotos.every(fotoDisponible) ? '${fotos.length} foto(s)' : '${fotos.where(fotoDisponible).length} de ${fotos.length} disponible(s)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fotos.every(fotoDisponible) ? null : tonoLegible(context, rojoIntenso))),
          ]),
          const SizedBox(height: 6),
          TextoOtCod(ot: '${item['ot']}', cod: '${item['codigo']}', tamano: 15),
          if ('${item['ubicacion']}'.isNotEmpty) Text('Ubicación: ${item['ubicacion']}', style: const TextStyle(fontSize: 12.5)),
          if (!esLib && '${item['observacion']}'.isNotEmpty)
            Text('Observación: ${item['observacion']}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          if ('${item['inspector']}'.isNotEmpty) Text('Registrado por: ${item['inspector']}', style: const TextStyle(fontSize: 12)),
          if ('${item['subidoPor'] ?? ''}'.isNotEmpty) Text('Fotos subidas por: ${item['subidoPor']}', style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: fotos.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisorEvidencia(item: item, fotos: fotos, inicial: i))),
                child: ClipRRect(borderRadius: BorderRadius.circular(8),
                    child: fotoDisponible(fotos[i]) ? _Foto(id: '${fotos[i]['id']}', mini: true, lado: 84)
                        : _NoDisponible(mini: true, lado: 84, eliminada: fotos[i]['estado'] == 'ELIMINADA')),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Foto extends StatelessWidget {
  final String id;
  final bool mini;
  final double? lado;
  const _Foto({required this.id, required this.mini, this.lado});
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: CacheFotos.instancia.obtener(id, mini: mini),
        builder: (context, s) {
          if (s.hasData) {
            return Image.memory(s.data!, width: lado, height: lado, fit: mini ? BoxFit.cover : BoxFit.contain, gaplessPlayback: true);
          }
          return Container(
            width: lado,
            height: lado,
            color: mini ? Colors.black12 : Colors.transparent,
            alignment: Alignment.center,
            child: s.error is FotoNoDisponible
                ? _NoDisponible(mini: mini, lado: lado, eliminada: (s.error as FotoNoDisponible).eliminada)
                : s.hasError
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.broken_image_outlined, color: mini ? null : Colors.white70),
                    if (!mini) const Text('Fotografía no disponible', style: TextStyle(color: Colors.white70)),
                  ])
                : SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: mini ? null : Colors.white)),
          );
        },
      );
}

/// v1.8.4 · Aviso en lugar de la foto: nunca se muestra una miniatura antigua de una foto eliminada.
class _NoDisponible extends StatelessWidget {
  final bool mini, eliminada;
  final double? lado;
  const _NoDisponible({required this.mini, required this.eliminada, this.lado});
  @override
  Widget build(BuildContext context) => Container(
        width: lado,
        height: lado,
        color: mini ? rojoIntenso.withOpacity(.10) : Colors.transparent,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.hide_image_outlined, color: mini ? tonoLegible(context, rojoIntenso) : Colors.white70, size: mini ? 22 : 48),
          Text(mini ? 'No disponible' : 'Evidencia no disponible',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: mini ? 10.5 : 17, fontWeight: FontWeight.w800, color: mini ? tonoLegible(context, rojoIntenso) : Colors.white)),
          if (!mini)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  '${eliminada ? 'Esta fotografía fue eliminada del grupo de Telegram.' : 'Esta fotografía ya no se puede recuperar desde Telegram.'}\n'
                  'Las demás fotografías del registro se conservan.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70)),
            ),
        ]),
      );
}

/// Visor a pantalla completa: navegación entre fotos, ampliación con dos dedos y datos del registro.
class VisorEvidencia extends StatefulWidget {
  final Map<String, dynamic> item;
  final List<Map<String, dynamic>> fotos;
  final int inicial;
  const VisorEvidencia({super.key, required this.item, required this.fotos, required this.inicial});
  @override
  State<VisorEvidencia> createState() => _VisorEvidenciaState();
}

class _VisorEvidenciaState extends State<VisorEvidencia> {
  late final PageController _pc = PageController(initialPage: widget.inicial);
  late int _i = widget.inicial;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text('${_i + 1} de ${widget.fotos.length}'),
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _pc,
            itemCount: widget.fotos.length,
            onPageChanged: (i) => setState(() => _i = i),
            itemBuilder: (_, i) => InteractiveViewer(
              maxScale: 6,
              child: Center(child: fotoDisponible(widget.fotos[i])
                  ? _Foto(id: '${widget.fotos[i]['id']}', mini: false)
                  : _NoDisponible(mini: false, eliminada: widget.fotos[i]['estado'] == 'ELIMINADA')),
            ),
          ),
        ),
        Container(
          width: double.infinity,
          color: const Color(0xFF0E1726),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
          child: DefaultTextStyle(
            style: const TextStyle(color: Colors.white, fontSize: 13),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('COD ${it['codigo']} · OT ${it['ot']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              Text('${it['tipo'] == tipoLiberacion ? 'Liberación' : 'Observación'} · ${'${it['fecha']}'.replaceFirst('T', ' ')}'),
              if ('${it['ubicacion']}'.isNotEmpty) Text('Ubicación: ${it['ubicacion']}'),
              if ('${it['proceso']}'.isNotEmpty) Text('Proceso: ${it['proceso']}'),
              if ('${it['observacion']}'.isNotEmpty) Text('Observación: ${it['observacion']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              if ('${it['inspector']}'.isNotEmpty) Text('Registrado por: ${it['inspector']}', style: const TextStyle(color: Colors.white70)),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Estado de la cola de envío de este teléfono: PENDIENTE, ENVIANDO, ENVIADA o ERROR por lote.
class _ColaEnvio extends StatelessWidget {
  const _ColaEnvio();

  static String _seg(double? s) => s == null ? '—' : '${s.toStringAsFixed(1).replaceAll('.', ',')} s';
  static String _fecha(DateTime t) =>
      '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static (IconData, Color?) _icono(LoteEvidencia l) => switch (l.etiqueta) {
        'ENVIADA' => (Icons.cloud_done_outlined, verdeComesa),
        'ENVIANDO' => (Icons.cloud_upload_outlined, const Color(0xFF0288D1)),
        'ERROR' => (Icons.error_outline, rojo),
        _ => (Icons.schedule, null),
      };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: colaEvidencias,
        builder: (context, _) {
          final todos = colaEvidencias.lotes.reversed.toList();
          if (todos.isEmpty) return const SizedBox.shrink();
          final porEnviar = colaEvidencias.fotosPendientes;
          return Card(
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ListTile(
                leading: Icon(porEnviar == 0 ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined,
                    color: porEnviar == 0 ? verdeComesa : ambar),
                title: Text(porEnviar == 0 ? 'Sin fotografías pendientes en este teléfono' : '$porEnviar foto(s) por enviar'),
                subtitle: const Text('El envío continúa aunque minimice o cierre la app (últimos 7 días)'),
                trailing: colaEvidencias.procesando
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : (porEnviar == 0 ? null : TextButton(onPressed: () => colaEvidencias.procesar(forzar: true), child: const Text('ENVIAR AHORA'))),
              ),
              for (final l in todos.take(30))
                ListTile(
                  dense: true,
                  leading: Icon(_icono(l).$1, color: _icono(l).$2),
                  title: Text('${l.tipo == tipoLiberacion ? 'Liberación' : 'Observación'} · COD ${l.codigo} · OT ${l.ot} · ${l.rutas.length} foto(s)'
                      '\n${_fecha(l.creado)}${l.subidoPor.isEmpty ? '' : ' · ${l.subidoPor}'}'),
                  subtitle: Text(
                      l.etiqueta == 'ENVIADA'
                          ? 'ENVIADA · registro ${_seg(l.segundosGuardado)} · encolado ${_seg(l.segundosEncolado)} · '
                              'inicio ${_seg(l.segundosHastaInicio)} · Telegram ${_seg(l.segundosHastaConfirmacion)} (desde GUARDAR)'
                              '${l.ultimoError.isEmpty ? '' : ' · ${l.ultimoError}'}'
                          : '${l.etiqueta}${l.ultimoError.isEmpty ? '' : ' · ${l.ultimoError}'}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis),
                  trailing: l.etiqueta == 'ENVIADA' || l.etiqueta == 'ENVIANDO'
                      ? null
                      : PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'r') {
                              await colaEvidencias.reintentar(l.id);
                            } else {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  title: const Text('Descartar fotos'),
                                  content: const Text('Las fotos de este lote se borrarán del teléfono sin enviarse. El registro en el Excel no cambia.'),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('CANCELAR')),
                                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('DESCARTAR')),
                                  ],
                                ),
                              );
                              if (ok == true) await colaEvidencias.descartar(l.id);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'r', child: Text('Reintentar ahora')),
                            PopupMenuItem(value: 'd', child: Text('Descartar…')),
                          ],
                        ),
                ),
            ]),
          );
        },
      );
}
