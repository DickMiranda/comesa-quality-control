import 'package:flutter/material.dart';

import '../main.dart';
import '../push.dart';
import '../theme.dart';

class AjustesScreen extends StatefulWidget {
  const AjustesScreen({super.key});
  @override
  State<AjustesScreen> createState() => _AjustesScreenState();
}

class _AjustesScreenState extends State<AjustesScreen> {
  late final _url = TextEditingController(text: appState.config.url);
  late final _key = TextEditingController(text: appState.config.key);
  final _nuevo = TextEditingController();
  late List<String> _inspectores = List.of(appState.data?.config.inspectores ?? const <String>[]);
  bool _ocultarKey = true;
  String? _permiso;

  @override
  void initState() {
    super.initState();
    Push.estadoPermiso().then((v) {
      if (mounted) setState(() => _permiso = v);
    });
  }
  bool _guardandoLista = false;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _nuevo.dispose();
    super.dispose();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _guardarConexion() async {
    await appState.config.save(_url.text, _key.text);
    await appState.refresh();
    if (!mounted) return;
    _snack(appState.error == null ? 'Conexión correcta.' : 'Error: ${appState.error}');
    setState(() => _inspectores = List.of(appState.data?.config.inspectores ?? _inspectores));
  }

  Future<void> _guardarLista() async {
    setState(() => _guardandoLista = true);
    try {
      final r = await appState.api.setInspectores(_inspectores);
      await appState.refresh(silent: true);
      if (mounted) {
        setState(() => _inspectores = r);
        _snack('Lista de inspectores actualizada.');
      }
    } catch (e) {
      if (mounted) _snack('No se guardó: $e');
    } finally {
      if (mounted) setState(() => _guardandoLista = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = appState.data;
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        _titulo(context, Icons.sync, 'Conexión con el backend'),
        TextField(controller: _url, decoration: const InputDecoration(labelText: 'URL del backend (Apps Script /exec)')),
        const SizedBox(height: 10),
        TextField(
          controller: _key,
          obscureText: _ocultarKey,
          decoration: InputDecoration(
            labelText: 'Clave de la aplicación (APP_KEY)',
            suffixIcon: IconButton(
              icon: Icon(_ocultarKey ? Icons.visibility : Icons.visibility_off),
              onPressed: () => setState(() => _ocultarKey = !_ocultarKey),
            ),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(icon: const Icon(Icons.link), label: const Text('GUARDAR Y PROBAR'), onPressed: _guardarConexion),
        if (d != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Modo: ${d.modo} · Hoja: ${d.hojaNombre} · ${d.filas.length} filas · ${d.columnas.length} columnas · backend v${d.version}',
                style: const TextStyle(fontSize: 12)),
          ),
        const Divider(height: 32),
        _titulo(context, Icons.badge, 'Inspectores (lista de "Liberado por")'),
        for (var i = 0; i < _inspectores.length; i++)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 3),
            child: ListTile(
              dense: true,
              leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
              title: Text(_inspectores[i]),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() => _inspectores.removeAt(i)),
              ),
            ),
          ),
        Row(children: [
          Expanded(child: TextField(controller: _nuevo, decoration: const InputDecoration(labelText: 'Agregar integrante'))),
          IconButton.filled(
            icon: const Icon(Icons.person_add),
            onPressed: () {
              final n = _nuevo.text.trim();
              if (n.length >= 3 && !_inspectores.contains(n)) {
                setState(() {
                  _inspectores.add(n);
                  _nuevo.clear();
                });
              }
            },
          ),
        ]),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          icon: const Icon(Icons.save),
          label: Text(_guardandoLista ? 'Guardando…' : 'GUARDAR LISTA PARA TODO EL EQUIPO'),
          onPressed: _guardandoLista || d == null || _inspectores.isEmpty ? null : _guardarLista,
        ),
        const Divider(height: 32),
        _titulo(context, Icons.notifications_active, 'Notificaciones'),
        SwitchListTile(
          value: appState.pushActivo && appState.pushDisponible,
          onChanged: appState.pushDisponible
              ? (v) async {
                  await appState.setPushActivo(v);
                  await Push.setActivo(v);
                  setState(() {});
                }
              : null,
          title: const Text('Avisar nuevas solicitudes de PCP'),
          subtitle: Text(appState.pushDisponible
              ? 'Notificación nativa de Android, también con la aplicación cerrada.'
              : 'No disponible: ${Push.ultimoError ?? 'el APK se compiló sin google-services.json.'}'),
        ),
        if (appState.pushDisponible)
          ListTile(
            leading: Icon(_permiso == 'Permitidas' ? Icons.check_circle : Icons.warning_amber,
                color: _permiso == 'Permitidas' ? verdeComesa : ambar),
            title: Text('Permiso de notificaciones: ${_permiso ?? '…'}'),
            subtitle: _permiso == 'Bloqueadas'
                ? const Text('Actívelo en Ajustes de Android → Aplicaciones → COMESA QC → Notificaciones. '
                    'En Xiaomi/Huawei/Oppo permita también "Inicio automático" y quite el ahorro de batería.')
                : null,
            trailing: _permiso == 'Permitidas'
                ? null
                : TextButton(
                    onPressed: () async {
                      final r = await Push.pedirPermiso();
                      if (mounted) setState(() => _permiso = r);
                    },
                    child: const Text('PERMITIR'),
                  ),
          ),
        const Divider(height: 32),
        _titulo(context, Icons.dark_mode, 'Apariencia'),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('Sistema'), icon: Icon(Icons.phone_android)),
            ButtonSegment(value: ThemeMode.light, label: Text('Claro'), icon: Icon(Icons.light_mode)),
            ButtonSegment(value: ThemeMode.dark, label: Text('Oscuro'), icon: Icon(Icons.dark_mode)),
          ],
          selected: {appState.themeMode},
          onSelectionChanged: (s) {
            appState.setTheme(s.first);
            setState(() {});
          },
        ),
        const SizedBox(height: 30),
        const Center(
          child: Text('COMESA QUALITY CONTROL v1.0.0\nDesarrollo: Dick Miranda · dickmiranda17@gmail.com',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }

  Widget _titulo(BuildContext context, IconData i, String t) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Icon(i, color: verdeComesa),
          const SizedBox(width: 8),
          Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ]),
      );
}
