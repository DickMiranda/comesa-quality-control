import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import '../theme.dart';
import '../etiquetas_tiempo.dart';

class HistorialScreen extends StatefulWidget {
  const HistorialScreen({super.key});
  @override
  State<HistorialScreen> createState() => _HistorialScreenState();
}

class _HistorialScreenState extends State<HistorialScreen> {
  List<HistItem>? _items;
  String? _error;
  bool _cargando = false;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final r = await appState.api.getHistorial();
      if (mounted) setState(() => _items = r);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = normalizar(_q);
    final items = (_items ?? []).where((h) => q.isEmpty || normalizar(h.m.values.join(' ')).contains(q)).toList();
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Row(children: [Icon(Icons.history), SizedBox(width: 8), Text('Historial de liberaciones')]),
        actions: [IconButton(icon: const Icon(Icons.sync), onPressed: _cargando ? null : _cargar)],
      ),
      body: Column(children: [
        if (_cargando) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar OT, código, inspector…'),
            onChanged: (t) => setState(() => _q = t),
          ),
        ),
        // v1.3.0: aviso discreto; la lista anterior se mantiene visible si la consulta falla.
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(children: [
              const Icon(Icons.cloud_off, size: 16, color: ambar),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                    _items == null
                        ? 'No se pudo cargar el historial. Deslice hacia abajo para reintentar.'
                        : 'Sin conexión: se muestra el último historial cargado.',
                    style: const TextStyle(fontSize: 12.5)),
              ),
            ]),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _cargar,
            child: items.isEmpty
                ? ListView(children: [
                    const SizedBox(height: 80),
                    Center(child: Text(_items == null ? '' : 'Aún no hay liberaciones registradas desde la app.')),
                  ])
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) => _HistCard(items[i]),
                  ),
          ),
        ),
      ]),
    );
  }
}

class _HistCard extends StatelessWidget {
  final HistItem h;
  const _HistCard(this.h);
  @override
  Widget build(BuildContext context) {
    final ok = h['RESULTADO'] == 'OK';
    final obs = parseNum(h['CANT_OBSERVADA']) ?? 0;
    final c = !ok ? rojo : (obs > 0 ? rojo : verdeComesa);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(obs > 0 ? Icons.report_problem : Icons.verified, color: c),
            const SizedBox(width: 8),
            Expanded(child: Text('OT ${h['OT']} · ${h['CODIGO']}', style: const TextStyle(fontWeight: FontWeight.w800))),
            // v1.5.1: es la hora en que COMESA QC registró la LIBERACIÓN (no la creación de la solicitud).
            Text('Liberación: ${fmtFechaDMA(h['FECHA'])} ${fmtHoraHM(h['HORA'])}', style: const TextStyle(fontSize: 12)),
          ]),
          const SizedBox(height: 4),
          Text(h['DESCRIPCION'], maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 6),
          Wrap(spacing: 14, children: [
            Text('Liberada: ${h['CANT_LIBERADA']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('Observada: ${h['CANT_OBSERVADA']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.badge, size: 15), const SizedBox(width: 3), Text(h['INSPECTOR'])]),
          ]),
          if (h['OBSERVACION'].isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Obs.: ${h['OBSERVACION']}')),
          if (!ok) Padding(padding: const EdgeInsets.only(top: 4), child: Text('⚠ ${h['RESULTADO']}', style: const TextStyle(color: rojo))),
        ]),
      ),
    );
  }
}
