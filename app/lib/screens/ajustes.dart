import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constantes.dart';
import '../main.dart';
import '../push.dart';
import '../sync.dart';
import '../theme.dart';
import '../widgets/estado_sync.dart';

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
  bool _guardandoLista = false;
  String? _permiso;

  @override
  void initState() {
    super.initState();
    Push.estadoPermiso().then((v) {
      if (mounted) setState(() => _permiso = v);
    });
  }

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
    appState.sync.raw = null; // con otra URL/clave, la siguiente consulta es completa
    await appState.refresh();
    if (!mounted) return;
    final s = appState.sync;
    _snack(s.estado == EstadoConexion.enLinea
        ? 'Conexión correcta.'
        : 'No se pudo conectar: ${s.errorCritico ?? s.ultimoFallo ?? 'sin respuesta'}');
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

  /// Abre el Excel OFICIAL de PCP con una acción externa (navegador o app Google Sheets).
  /// La app no lee, modifica ni cambia permisos del archivo al abrirlo.
  Future<void> _abrirExcelOficial() async {
    try {
      final ok = await launchUrl(Uri.parse(kExcelOficialUrl), mode: LaunchMode.externalApplication);
      if (!ok && mounted) _snack('No hay una aplicación para abrir el enlace.');
    } catch (e) {
      if (mounted) _snack('No se pudo abrir el enlace: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        final (icono, color, texto) = descripcionEstado(appState);
        return Scaffold(
          appBar: AppBar(title: const Text('Ajustes')),
          body: ListView(padding: const EdgeInsets.fromLTRB(4, 8, 4, 24), children: [
            // ---------------- Estado de la conexión ----------------
            _Seccion(icono: Icons.wifi_tethering, titulo: 'Estado de la conexión', children: [
              ListTile(
                leading: Icon(icono, color: color),
                title: Text(texto),
                subtitle: Text(appState.sync.ultimaOk == null
                    ? 'Aún sin sincronización exitosa'
                    : 'Última sincronización exitosa: ${horaCorta(appState.sync.ultimaOk!)}'
                        '${appState.sync.fallos > 0 ? ' · ${appState.sync.fallos} intento(s) fallido(s)' : ''}'),
                trailing: const BotonSync(),
              ),
              if (d != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                      'Modo ${d.modo} · Hoja ${d.hojaNombre} · ${d.filas.length} solicitudes · backend v${d.version}\n'
                      'Actualización automática cada 60 s solo con la app abierta (ahorro de batería). '
                      'Con la app cerrada, las nuevas solicitudes llegan por notificación.',
                      style: const TextStyle(fontSize: 12)),
                ),
              ExpansionTile(
                leading: const Icon(Icons.settings_ethernet),
                title: const Text('Configuración técnica del backend'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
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
                ],
              ),
            ]),

            // ---------------- Documentación oficial ----------------
            _Seccion(icono: Icons.menu_book, titulo: 'Documentación oficial', children: [
              ListTile(
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: verdeComesa.withOpacity(.14), borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.table_chart, color: verdeComesa),
                ),
                title: const Text('Excel oficial de PCP', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Abrir el registro original de solicitudes de liberación.'),
                trailing: const Icon(Icons.open_in_new),
                onTap: _abrirExcelOficial,
              ),
            ]),

            // ---------------- Notificaciones ----------------
            _Seccion(icono: Icons.notifications_active, titulo: 'Notificaciones', children: [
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
                    ? 'Notificación nativa de Android con OT, ítem, código, descripción, solicitante, '
                        'hora registrada en el Excel y hora de detección del sistema.'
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
            ]),

            // ---------------- Inspectores ----------------
            _Seccion(icono: Icons.badge, titulo: 'Inspectores (lista de «Liberado por»)', children: [
              for (var i = 0; i < _inspectores.length; i++)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
                  title: Text(_inspectores[i]),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _inspectores.removeAt(i)),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                child: Row(children: [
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
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.save),
                  label: Text(_guardandoLista ? 'Guardando…' : 'GUARDAR LISTA PARA TODO EL EQUIPO'),
                  onPressed: _guardandoLista || d == null || _inspectores.isEmpty ? null : _guardarLista,
                ),
              ),
            ]),

            // ---------------- Apariencia ----------------
            _Seccion(icono: Icons.dark_mode, titulo: 'Apariencia', children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SegmentedButton<ThemeMode>(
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
              ),
            ]),

            const SizedBox(height: 18),
            Center(
              child: Text(
                  'COMESA QUALITY CONTROL v$kAppVersion${d != null ? ' · backend v${d.version}' : ''}\n'
                  'Desarrollo: Dick Miranda · dickmiranda17@gmail.com',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12)),
            ),
          ]),
        );
      },
    );
  }
}

class _Seccion extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final List<Widget> children;
  const _Seccion({required this.icono, required this.titulo, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Row(children: [
            Icon(icono, color: verdeComesa, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(titulo.toUpperCase(),
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, letterSpacing: .8, color: Theme.of(context).colorScheme.primary)),
            ),
          ]),
        ),
        ...children,
      ]),
    );
  }
}
