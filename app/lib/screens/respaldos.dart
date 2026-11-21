// v1.4.0 · SEGURIDAD Y COPIAS DE RESPALDO (solo lectura).
// Muestra la ubicación REAL informada por el backend. No existe botón de restauración: restaurar
// es un procedimiento separado, autorizado y verificado que nunca sobrescribe el Excel original.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import '../theme.dart';

Map<String, dynamic> _m(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

String tamanoLegible(num? b) {
  if (b == null || b <= 0) return 'no informado por Drive';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(2)} MB';
}

class RespaldosScreen extends StatefulWidget {
  const RespaldosScreen({super.key});
  @override
  State<RespaldosScreen> createState() => _RespaldosScreenState();
}

class _RespaldosScreenState extends State<RespaldosScreen> {
  Map<String, dynamic>? _r;
  String? _error;
  bool _cargando = false, _verificando = false;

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
      final r = await appState.api.getRespaldos();
      if (mounted) setState(() => _r = r);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _abrir(String? url) async {
    if (url == null || url.isEmpty) return;
    try {
      final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No hay una aplicación para abrir el enlace.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo abrir: $e')));
    }
  }

  Future<void> _verificar() async {
    setState(() => _verificando = true);
    try {
      final v = await appState.api.verificarRespaldo();
      if (!mounted) return;
      final ok = v['resultado'] == 'VERIFICADO';
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          icon: Icon(ok ? Icons.verified : Icons.gpp_bad, color: ok ? verdeComesa : rojo, size: 40),
          title: Text(ok ? 'Respaldo verificado' : 'Verificación: ${v['resultado']}'),
          content: Text([
            'Respaldo: ${v['respaldo']}',
            for (final h in (v['hojas'] as List? ?? const []))
              'Hoja ${_m(h)['hoja']}: fórmulas ${_m(h)['formulas']} · valores ${_m(h)['valores']}',
            if (v['detalle'] != null) 'Detalle: ${v['detalle']}',
            '',
            'La verificación solo LEE el respaldo y compara sus huellas MD5 con las registradas al crearlo.',
          ].join('\n')),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('CERRAR'))],
        ),
      );
      _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo verificar: $e')));
    } finally {
      if (mounted) setState(() => _verificando = false);
    }
  }

  void _verHistorial() {
    final h = (_r?['historial'] as List? ?? const []).map(_m).toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .75,
          child: Column(children: [
            const ListTile(title: Text('Respaldos registrados (últimos 15)', style: TextStyle(fontWeight: FontWeight.w800))),
            Expanded(
              child: ListView(children: [
                for (final x in h)
                  ListTile(
                    leading: Icon(x['resultado'] == 'OK' ? Icons.check_circle : Icons.error, color: x['resultado'] == 'OK' ? verdeComesa : rojo),
                    title: Text('${x['fecha']}'.replaceFirst('T', ' ')),
                    subtitle: Text('${x['motivo']} · íntegro: ${x['legible']} · restauración de prueba: ${'${x['restauracion']}'.isEmpty ? 'no solicitada' : x['restauracion']} · ${x['segundos']} s'),
                    trailing: const Icon(Icons.open_in_new, size: 18),
                    onTap: () => _abrir('${x['url']}'),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final c = _m(r?['carpeta']);
    final u = _m(r?['ultimoOk']);
    final ul = _m(r?['ultimo']);
    final pr = _m(r?['ultimaPruebaRestauracion']);
    final ver = _m(r?['ultimaVerificacion']);
    final pol = _m(r?['politica']);
    final correo = _m(r?['correoSemanal']);
    final orig = _m(r?['original']);
    Widget fila(IconData i, String t, String v, [Color? col]) => ListTile(
          dense: true,
          leading: Icon(i, color: col ?? azulMedio),
          title: Text(t, style: const TextStyle(fontSize: 12.5)),
          subtitle: SelectableText(v, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Seguridad y copias de respaldo'),
        actions: [IconButton(onPressed: _cargando ? null : _cargar, icon: const Icon(Icons.refresh))],
        bottom: _cargando ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: r == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _cargando
                    ? const CircularProgressIndicator()
                    : Text(_error == null ? '' : 'No se pudo consultar el estado de los respaldos.\n$_error', textAlign: TextAlign.center),
              ),
            )
          : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              if (r['independiente'] != true)
                Container(
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: ambar.withOpacity(.14), borderRadius: BorderRadius.circular(12)),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.warning_amber, color: ambar),
                    const SizedBox(width: 10),
                    Expanded(child: Text('${r['advertenciaIndependencia']}', style: const TextStyle(fontSize: 13))),
                  ]),
                ),
              Card(
                child: Column(children: [
                  fila(Icons.folder, 'Ubicación exacta en Google Drive',
                      c.isNotEmpty ? '${c['ubicacion']}' : (r['ubicacionSinApi'] != null ? '${r['ubicacionSinApi']}' : 'No disponible'), c.isEmpty ? ambar : null),
                  if ((r['errores'] as List? ?? const []).isNotEmpty)
                    fila(Icons.warning_amber, 'Aviso técnico', (r['errores'] as List).join(' · '), ambar),
                  fila(Icons.person, 'Cuenta propietaria / responsable', '${r['propietario']}'.isEmpty ? 'no informada' : '${r['propietario']}'),
                  fila(Icons.inventory_2, 'Respaldos disponibles en la carpeta', r['disponibles'] == null ? 'no disponible' : '${r['disponibles']} archivo(s)'),
                  fila(Icons.list_alt, 'Respaldos registrados', '${r['registrados']} (${r['registradosOk']} íntegros)'),
                ]),
              ),
              Card(
                child: Column(children: [
                  fila(Icons.backup, 'Último respaldo realizado', ul.isEmpty ? 'ninguno' : '${ul['fecha']}'.replaceFirst('T', ' ') + ' · ${ul['motivo']}'),
                  fila(ul['resultado'] == 'OK' ? Icons.check_circle : Icons.error, 'Estado del último respaldo', ul.isEmpty ? '—' : '${ul['resultado']}',
                      ul['resultado'] == 'OK' ? verdeComesa : rojo),
                  fila(Icons.verified, 'Último respaldo íntegro', u.isEmpty ? 'ninguno' : '${u['fecha']}'.replaceFirst('T', ' ') + ' · ${u['filas']} filas'),
                  fila(Icons.sd_storage, 'Tamaño del archivo', tamanoLegible(u['tamanoBytes'] as num?)),
                  fila(Icons.fingerprint, 'Integridad (huellas MD5)', u.isEmpty ? '—' : '${u['huella']}'),
                  fila(Icons.restore_page, 'Última prueba de restauración (en un archivo nuevo)',
                      pr.isEmpty ? 'sin pruebas' : '${pr['resultado']} · ${'${pr['fecha']}'.replaceFirst('T', ' ')}', pr['resultado'] == 'OK' ? verdeComesa : null),
                  fila(Icons.rule, 'Última verificación desde la app',
                      ver.isEmpty ? 'aún no verificado' : '${ver['resultado']} · ${'${ver['fecha']}'.replaceFirst('T', ' ')}',
                      ver['resultado'] == 'VERIFICADO' ? verdeComesa : (ver.isEmpty ? null : rojo)),
                  fila(Icons.link, 'Conexión al Excel original', orig['conectado'] == true ? 'Conectado (solo lectura) · ${orig['nombre']} · ${orig['modo']}' : 'Sin conexión',
                      orig['conectado'] == true ? verdeComesa : rojo),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(160, 46)),
                    onPressed: _verHistorial,
                    icon: const Icon(Icons.history),
                    label: const Text('Ver respaldos'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(160, 46), backgroundColor: azulMedio),
                    onPressed: c['url'] == null ? null : () => _abrir('${c['url']}'),
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Abrir carpeta de respaldos'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(160, 46)),
                    onPressed: _verificando ? null : _verificar,
                    icon: _verificando ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.rule),
                    label: const Text('Verificar último respaldo'),
                  ),
                ]),
              ),
              Card(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const ListTile(title: Text('POLÍTICA DE RESPALDO Y RETENCIÓN', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
                  for (final e in [
                    ('Respaldo diario', pol['diario']),
                    ('Retención (${pol['retencionDias']} días)', pol['retencion']),
                    ('Integridad', pol['integridad']),
                    ('Excel original', pol['original']),
                    ('Restauración', pol['restauracion']),
                  ])
                    ListTile(dense: true, title: Text(e.$1, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${e.$2}')),
                  ListTile(
                    dense: true,
                    leading: Icon(correo['estado'] == 'OK' ? Icons.mark_email_read : Icons.mark_email_unread,
                        color: correo['estado'] == 'OK' ? verdeComesa : ambar),
                    title: const Text('Copia independiente semanal por correo', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${correo['estado']}${'${correo['destino'] ?? ''}'.isEmpty ? '' : ' · ${correo['destino']}'} · ${correo['detalle']}'),
                  ),
                ]),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 8, 18, 0),
                child: Text(
                    'Esta pantalla no restaura ni modifica respaldos. Para restaurar, el responsable sigue el procedimiento autorizado: '
                    'copiar la hoja del respaldo en un archivo NUEVO, verificar sus huellas y recién entonces decidir su uso. El Excel original nunca se sobrescribe desde la aplicación.',
                    style: TextStyle(fontSize: 12)),
              ),
            ]),
    );
  }
}
