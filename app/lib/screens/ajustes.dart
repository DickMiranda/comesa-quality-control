// v1.4.0 · AJUSTES reorganizado por categorías.
// Se distinguen: preferencias personales (solo este teléfono), configuración general de la app,
// configuración administrativa (afecta a todo el equipo) y configuración crítica del backend
// (solo lectura: no se puede cambiar desde la app).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constantes.dart';
import '../main.dart';
import '../models.dart';
import '../state.dart';
import '../prefs.dart';
import '../sync.dart';
import '../theme.dart';
import '../widgets/estado_sync.dart';
import 'diagnostico.dart';
import 'notificaciones.dart';
import 'respaldos.dart';

/// v1.7: sección a mostrar cuando se entra desde el menú Ajustes (null = todas las preferencias).
enum SeccionAjustes { apariencia, horario, sistema }

class AjustesScreen extends StatefulWidget {
  final SeccionAjustes? seccion;
  const AjustesScreen({super.key, this.seccion});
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
  bool _probando = false;
  int? _latencia;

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
    _snack(s.estado == EstadoConexion.enLinea ? 'Conexión correcta.' : 'No se pudo conectar: ${s.errorCritico ?? s.ultimoFallo ?? 'sin respuesta'}');
    setState(() => _inspectores = List.of(appState.data?.config.inspectores ?? _inspectores));
  }

  Future<void> _verificarConexion() async {
    setState(() => _probando = true);
    try {
      final (j, ms) = await appState.api.ping();
      if (mounted) {
        setState(() => _latencia = ms);
        _snack('Backend v${j['version']} · MODO ${j['modo']} · respuesta en $ms ms');
      }
    } catch (e) {
      if (mounted) _snack('Sin conexión con el backend: $e');
    } finally {
      if (mounted) setState(() => _probando = false);
    }
  }

  Future<void> _guardarLista() async {
    setState(() => _guardandoLista = true);
    try {
      final r = await appState.api.setInspectores(_inspectores);
      await appState.refresh(silent: true);
      if (mounted) {
        setState(() => _inspectores = r);
        _snack('Lista de inspectores actualizada para todo el equipo.');
      }
    } catch (e) {
      if (mounted) _snack('No se guardó: $e');
    } finally {
      if (mounted) setState(() => _guardandoLista = false);
    }
  }

  Future<void> _abrirExcelOficial() async {
    try {
      final ok = await launchUrl(Uri.parse(kExcelOficialUrl), mode: LaunchMode.externalApplication);
      if (!ok && mounted) _snack('No hay una aplicación para abrir el enlace.');
    } catch (e) {
      if (mounted) _snack('No se pudo abrir el enlace: $e');
    }
  }

  Future<void> _guardar(VoidCallback cambio) async {
    cambio();
    await appState.guardarPrefs();
    if (mounted) setState(() {});
  }

  Future<void> _editarKpi() async {
    final sel = List<String>.of(appState.prefs.kpiFavoritos);
    final resto = indicadoresDashboard.keys.where((k) => !sel.contains(k)).toList();
    final orden = [...sel, ...resto];
    final activos = sel.toSet();
    final r = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (context, setS) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(context).size.height * .8,
            child: Column(children: [
              const ListTile(
                title: Text('Indicadores favoritos', style: TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('Marque y arrastre para ordenar. Solo cambia qué tarjetas ve; los cálculos oficiales no cambian.'),
              ),
              Expanded(
                child: ReorderableListView(
                  onReorder: (a, b) => setS(() {
                    if (b > a) b--;
                    orden.insert(b, orden.removeAt(a));
                  }),
                  children: [
                    for (final k in orden)
                      CheckboxListTile(
                        key: ValueKey(k),
                        value: activos.contains(k),
                        onChanged: (v) => setS(() => v == true ? activos.add(k) : activos.remove(k)),
                        title: Text(indicadoresDashboard[k]!),
                        secondary: const Icon(Icons.drag_handle),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, orden.where(activos.contains).toList()),
                  child: const Text('GUARDAR'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    if (r != null) await _guardar(() => appState.prefs.kpiFavoritos = r.isEmpty ? ['total', 'liberadas', 'pendientes', 'observadas'] : r);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final d = appState.data;
        final p = appState.prefs;
        final s = appState.sync;
        final (icono, color, texto) = descripcionEstado(appState);
        final inspectores = d?.config.inspectores ?? const <String>[];
        return Scaffold(
          appBar: AppBar(title: Text(switch (widget.seccion) {
            SeccionAjustes.apariencia => 'Tema y apariencia',
            SeccionAjustes.horario => 'Horario de detección',
            SeccionAjustes.sistema => 'Sistema y administración',
            null => 'Preferencias de uso',
          })),
          body: ListView(padding: const EdgeInsets.fromLTRB(4, 8, 4, 24), children: [
            if (widget.seccion == null) ...[
            // ======================= PREFERENCIAS PERSONALES =======================
            const _Grupo('PREFERENCIAS PERSONALES', 'Se guardan solo en este teléfono. No crean cuentas ni contraseñas.'),
            _Seccion(icono: Icons.person, titulo: 'Mi perfil', ayuda: 'El inspector activo se preselecciona en «Liberado por».', children: [
              ListTile(
                leading: const Icon(Icons.badge),
                title: const Text('Inspector activo en este teléfono'),
                subtitle: DropdownButton<String?>(
                  isExpanded: true,
                  value: inspectores.contains(p.inspectorActivo) ? p.inspectorActivo : null,
                  hint: const Text('Sin definir (se elige al liberar)'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Sin definir')),
                    for (final n in inspectores) DropdownMenuItem<String?>(value: n, child: Text(n)),
                  ],
                  onChanged: (v) => _guardar(() => p.inspectorActivo = v),
                ),
              ),
            ]),
            _Seccion(icono: Icons.home, titulo: 'Inicio', ayuda: 'Qué ver al abrir la aplicación.', children: [
              ListTile(
                leading: const Icon(Icons.start),
                title: const Text('Pantalla predeterminada'),
                trailing: DropdownButton<int>(
                  value: p.pantallaInicio,
                  items: [for (final e in pantallasInicio.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => _guardar(() => p.pantallaInicio = v ?? 0),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.pending_actions),
                value: p.modalPendientes,
                onChanged: (v) => _guardar(() => p.modalPendientes = v),
                title: const Text('Resumen de pendientes al iniciar'),
                subtitle: const Text('Ventana con las solicitudes pendientes de liberación al abrir la app.'),
              ),
            ]),
            _Seccion(icono: Icons.insights, titulo: 'Dashboard', ayuda: 'Personaliza la vista; no cambia los cálculos oficiales.', children: [
              ListTile(
                leading: const Icon(Icons.star),
                title: const Text('Indicadores favoritos y orden'),
                subtitle: Text('${p.kpiFavoritos.length} de ${indicadoresDashboard.length} seleccionados'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _editarKpi,
              ),
              ListTile(
                leading: const Icon(Icons.date_range),
                title: const Text('Período predeterminado'),
                trailing: DropdownButton<String>(
                  value: p.periodoPredeterminado,
                  items: [for (final e in periodos.entries.where((e) => e.key != 'rango')) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => _guardar(() => p.periodoPredeterminado = v ?? 'mes'),
                ),
              ),
            ]),
            _Seccion(icono: Icons.notifications_active, titulo: 'Notificaciones', ayuda: 'Firebase Cloud Messaging y avisos nativos de Android.',
                children: const [PreferenciasNotificacion()]),

            ],
            if (widget.seccion == null || widget.seccion == SeccionAjustes.apariencia) ...[
            _Seccion(icono: Icons.palette, titulo: 'Tema y apariencia', ayuda: 'Temas sobrios con identidad COMESA, en claro u oscuro.', children: [
              for (final e in paletas.entries)
                RadioListTile<String>(
                  dense: true,
                  value: e.key,
                  groupValue: p.tema,
                  onChanged: (v) => _guardar(() => p.tema = v ?? 'comesa'),
                  title: Text(e.value.nombre),
                  secondary: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (final c in [e.value.primario, e.value.acento, e.value.fondoOscuro])
                      Container(width: 16, height: 16, margin: const EdgeInsets.only(left: 3),
                          decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: Colors.black12))),
                  ]),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(value: ThemeMode.system, label: Text('Automático'), icon: Icon(Icons.phone_android)),
                    ButtonSegment(value: ThemeMode.light, label: Text('Claro'), icon: Icon(Icons.light_mode)),
                    ButtonSegment(value: ThemeMode.dark, label: Text('Oscuro'), icon: Icon(Icons.dark_mode)),
                  ],
                  selected: {appState.themeMode},
                  onSelectionChanged: (sel) => appState.setTheme(sel.first),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.format_size),
                title: const Text('Tamaño de texto'),
                trailing: DropdownButton<double>(
                  value: const [1.0, 1.15, 1.3].contains(p.escalaTexto) ? p.escalaTexto : 1.0,
                  items: const [
                    DropdownMenuItem(value: 1.0, child: Text('Normal')),
                    DropdownMenuItem(value: 1.15, child: Text('Grande')),
                    DropdownMenuItem(value: 1.3, child: Text('Muy grande')),
                  ],
                  onChanged: (v) => _guardar(() => p.escalaTexto = v ?? 1.0),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.density_medium),
                value: p.compacto,
                onChanged: (v) => _guardar(() => p.compacto = v),
                title: const Text('Tarjetas compactas'),
                subtitle: const Text('Muestra más información por pantalla.'),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.animation),
                value: p.animaciones,
                onChanged: (v) => _guardar(() => p.animaciones = v),
                title: const Text('Animaciones discretas'),
              ),
            ]),
            ],
            if (widget.seccion == null || widget.seccion == SeccionAjustes.horario) ...[
            _HorarioDeteccionApp(alGuardar: _guardar),
              _HorarioNotif(h: d?.config.horario),
            ],
            if (widget.seccion == null || widget.seccion == SeccionAjustes.sistema) ...[
            // ======================= GENERAL DE LA APLICACIÓN =======================
            const _Grupo('APLICACIÓN', 'Estado de la conexión, documentos y herramientas.'),
            _Seccion(icono: Icons.sync, titulo: 'Sincronización', ayuda: 'Reglas fijas de ahorro de batería: no se modifican desde la app.', children: [
              ListTile(leading: Icon(icono, color: color), title: Text(texto), trailing: const BotonSync()),
              ListTile(
                dense: true,
                leading: const Icon(Icons.timer),
                title: const Text('Frecuencia actual'),
                subtitle: const Text('Cada 60 s con la app abierta y visible, dentro del horario de detección; en segundo plano no consulta '
                    '(avisos por FCM). Sin Internet reintenta con espera progresiva (5 s → 5 min). Nunca dos consultas a la vez.'),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Última sincronización exitosa'),
                subtitle: Text(s.ultimaOk == null ? 'Aún no' : '${dmyHora(s.ultimaOk!)} · ${s.consultas} consultas en esta sesión'),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.speed),
                title: const Text('Tiempo de respuesta del backend'),
                subtitle: Text(_latencia == null ? 'Pulse «Verificar conexión»' : '$_latencia ms'),
                trailing: TextButton(onPressed: _probando ? null : _verificarConexion, child: Text(_probando ? '…' : 'VERIFICAR')),
              ),
              if (s.ultimoFallo != null)
                ListTile(dense: true, leading: const Icon(Icons.cloud_off, color: ambar), title: const Text('Error reciente'), subtitle: Text(s.ultimoFallo!)),
            ]),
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
            _Seccion(icono: Icons.shield, titulo: 'Seguridad y copias de respaldo', ayuda: 'Consulta de solo lectura. Sin restauraciones desde la app.', children: [
              ListTile(
                leading: const Icon(Icons.backup),
                title: const Text('Centro de respaldos'),
                subtitle: const Text('Ubicación real, último respaldo, integridad, retención y verificación.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RespaldosScreen())),
              ),
            ]),
            _Seccion(icono: Icons.monitor_heart, titulo: 'Diagnóstico del sistema', ayuda: 'Para soporte técnico; el informe excluye credenciales.', children: [
              ListTile(
                leading: const Icon(Icons.medical_information),
                title: const Text('Abrir diagnóstico'),
                subtitle: const Text('Versiones, producción, Google Sheets, Firebase, notificaciones, errores y respaldo.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DiagnosticoScreen())),
              ),
            ]),

            // ======================= ADMINISTRACIÓN =======================
            const _Grupo('ADMINISTRACIÓN', 'Cambios que afectan a TODO el equipo.'),
            _Seccion(icono: Icons.groups, titulo: 'Inspectores (lista de «Liberado por»)', ayuda: 'Se guarda en la base auxiliar del backend y se aplica a todos los teléfonos.', children: [
              for (var i = 0; i < _inspectores.length; i++)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
                  title: Text(_inspectores[i]),
                  trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _inspectores.removeAt(i))),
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
            _Seccion(icono: Icons.lock, titulo: 'Configuración crítica del backend (solo lectura)',
                ayuda: 'Modo, hoja, columnas autorizadas y reglas de liberación: no se pueden cambiar desde la aplicación.', children: [
              ListTile(dense: true, leading: const Icon(Icons.verified_user), title: const Text('Modo'), subtitle: Text(d?.modo ?? '—')),
              ListTile(dense: true, leading: const Icon(Icons.table_rows), title: const Text('Hoja del Excel original'), subtitle: Text(d == null ? '—' : '${d.hojaNombre} · ${d.filas.length} solicitudes')),
              ListTile(
                dense: true,
                leading: const Icon(Icons.edit_note),
                title: const Text('Columnas de Calidad autorizadas (8)'),
                subtitle: const Text('Cant. liberada, cant. observada, peso liberado (fórmula), estado, fecha, hora, liberado por, observación'),
              ),
              ListTile(
                dense: true,
                leading: Icon(d?.escrituraHabilitada == true ? Icons.lock_open : Icons.lock, color: d?.escrituraHabilitada == true ? verdeComesa : rojo),
                title: const Text('Escritura de liberaciones'),
                subtitle: Text(d == null ? '—' : (d.escrituraHabilitada ? 'Habilitada' : 'Bloqueada: ${d.faltantesEscritura.join(', ')}')),
              ),
              ExpansionTile(
                leading: const Icon(Icons.settings_ethernet),
                title: const Text('Conexión técnica de este teléfono'),
                subtitle: const Text('Solo para instalación o soporte'),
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

            // ======================= ACERCA DE =======================
            _Seccion(icono: Icons.info, titulo: 'Acerca de', children: [
              ListTile(
                leading: const Icon(Icons.new_releases),
                title: Text('COMESA QUALITY CONTROL v$kAppVersion'),
                subtitle: Text('Backend ${d == null ? '—' : 'v${d.version}'} · Desarrollo: Dick Miranda · dickmiranda17@gmail.com'),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: Text('Novedades $kAppVersion'),
                    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      for (final n in kNovedades) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('• $n')),
                    ]),
                    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('CERRAR'))],
                  ),
                ),
              ),
            ]),
            ],
          ]),
        );
      },
    );
  }
}

String dmyHora(DateTime t) =>
    '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

class _Grupo extends StatelessWidget {
  final String titulo, ayuda;
  const _Grupo(this.titulo, this.ayuda);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2, color: Theme.of(context).colorScheme.primary)),
          Text(ayuda, style: const TextStyle(fontSize: 12)),
        ]),
      );
}

class _Seccion extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String? ayuda;
  final List<Widget> children;
  const _Seccion({required this.icono, required this.titulo, required this.children, this.ayuda});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Row(children: [
            Icon(icono, color: verdeComesa, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(titulo.toUpperCase(),
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, letterSpacing: .8, color: Theme.of(context).colorScheme.primary)),
            ),
          ]),
        ),
        if (ayuda != null) Padding(padding: const EdgeInsets.fromLTRB(44, 0, 16, 4), child: Text(ayuda!, style: const TextStyle(fontSize: 11.5))),
        ...children,
      ]),
    );
  }
}

/// v1.5.0 · HORARIO DE NOTIFICACIONES (configuración global: solo el administrador la cambia en CONFIG).
class _HorarioNotif extends StatelessWidget {
  final HorarioNotif? h;
  const _HorarioNotif({required this.h});
  @override
  Widget build(BuildContext context) {
    final x = h ?? const HorarioNotif();
    final lima = ahoraPeru();
    final en = x.enHorario(lima);
    final prox = x.proximoInicio(lima);
    final hoy = DateTime(lima.year, lima.month, lima.day);
    final cuando = DateTime(prox.year, prox.month, prox.day) == hoy ? 'hoy' : 'mañana';
    return _Seccion(
      icono: Icons.schedule_send,
      titulo: 'Horario de notificaciones',
      ayuda: 'Configuración global del sistema: solo el administrador la cambia (CONFIG de la base auxiliar).',
      children: [
        ListTile(dense: true, leading: const Icon(Icons.wb_sunny_outlined), title: const Text('Hora de inicio'), trailing: Text(x.inicio, style: const TextStyle(fontWeight: FontWeight.w800))),
        ListTile(dense: true, leading: const Icon(Icons.nights_stay_outlined), title: const Text('Hora de finalización'), trailing: Text(x.fin, style: const TextStyle(fontWeight: FontWeight.w800))),
        ListTile(dense: true, leading: const Icon(Icons.public), title: const Text('Zona horaria'), trailing: Text(x.zona)),
        ListTile(
          dense: true,
          leading: Icon(en ? Icons.notifications_active : Icons.notifications_paused, color: en ? verdeComesa : ambar),
          title: const Text('Estado de las notificaciones'),
          subtitle: Text(en
              ? 'Activas: las solicitudes nuevas se avisan al detectarse.'
              : 'Fuera de horario: las solicitudes se detectan y registran; el aviso se envía al iniciar el horario (si siguen pendientes).'),
        ),
        ListTile(
          dense: true,
          leading: const Icon(Icons.event_available),
          title: const Text('Próximo horario de envío'),
          subtitle: Text(en ? 'En curso hasta las ${x.fin}' : '$cuando a las ${x.inicio} (${dmy(prox)})'),
        ),
        if (x.advertencia.isNotEmpty) ListTile(dense: true, leading: const Icon(Icons.warning_amber, color: ambar), title: Text(x.advertencia)),
        if (!x.informado)
          const ListTile(dense: true, leading: Icon(Icons.info_outline), title: Text('Horario predeterminado (el backend aún no lo informa).')),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Text('No se apagan las notificaciones de Android ni se cambian los permisos de FCM: el horario solo decide cuándo envía avisos el servidor. '
              'Las alertas de seguridad de respaldos no dependen de este horario.', style: TextStyle(fontSize: 11.5)),
        ),
      ],
    );
  }
}


/// v1.7 · Horario de detección de ESTE teléfono (hora de Perú). Solo limita las consultas periódicas
/// de la app; el servidor sigue registrando todas las solicitudes y los avisos de Firebase no dependen
/// de este ajuste. Al volver al horario (o al abrir la app) se sincroniza y no se pierde nada.
class _HorarioDeteccionApp extends StatelessWidget {
  final Future<void> Function(VoidCallback) alGuardar;
  const _HorarioDeteccionApp({required this.alGuardar});

  Future<void> _elegir(BuildContext context, bool inicio) async {
    final p = appState.prefs;
    final m = inicio ? p.horarioInicio : p.horarioFin;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: inicio ? 'Inicio de detección (hora de Perú)' : 'Fin de detección (hora de Perú)',
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
    );
    if (t == null) return;
    await alGuardar(() => inicio ? p.horarioInicio = t.hour * 60 + t.minute : p.horarioFin = t.hour * 60 + t.minute);
    unawaited(appState.refresh(silent: true)); // reprograma la próxima consulta con el horario nuevo
  }

  @override
  Widget build(BuildContext context) {
    final p = appState.prefs;
    final dentro = appState.horarioDeteccion.dentro(ahoraPeru());
    return _Seccion(
      icono: Icons.schedule,
      titulo: 'Horario de detección en este teléfono',
      ayuda: 'Fuera del horario la app no consulta periódicamente (ahorra batería y datos). Al abrirla, al deslizar para '
          'actualizar o al recibir un aviso sí consulta, así que no se pierde ninguna solicitud. Android puede retrasar tareas.',
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.power_settings_new),
          value: p.horarioActivo,
          onChanged: (v) async {
            await alGuardar(() => p.horarioActivo = v);
            unawaited(appState.refresh(silent: true));
          },
          title: const Text('Limitar la detección a un horario'),
          subtitle: Text(p.horarioActivo ? (dentro ? 'Ahora: dentro del horario' : 'Ahora: fuera del horario (en pausa)') : 'Detecta todo el día'),
        ),
        ListTile(
          enabled: p.horarioActivo,
          leading: const Icon(Icons.wb_sunny_outlined),
          title: const Text('Inicio'),
          trailing: Text(fmtMinutos(p.horarioInicio), style: const TextStyle(fontWeight: FontWeight.w800)),
          onTap: () => _elegir(context, true),
        ),
        ListTile(
          enabled: p.horarioActivo,
          leading: const Icon(Icons.nights_stay_outlined),
          title: const Text('Fin'),
          trailing: Text(fmtMinutos(p.horarioFin), style: const TextStyle(fontWeight: FontWeight.w800)),
          onTap: () => _elegir(context, false),
        ),
      ],
    );
  }
}
