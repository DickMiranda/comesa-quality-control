import 'dart:async';

import 'package:flutter/material.dart';

import 'cola_liberaciones.dart';
import 'constantes.dart';
import 'evidencias.dart';
import 'liberaciones_servicio.dart';
import 'evidencias_segundo_plano.dart';
import 'notif_routing.dart';
import 'push.dart';
import 'screens/ajustes.dart';
import 'screens/dashboard.dart';
import 'screens/detalle.dart';
import 'screens/gerencial.dart';
import 'screens/historial.dart';
import 'screens/mas.dart';
import 'screens/notificaciones.dart';
import 'screens/pendientes.dart';
import 'screens/solicitudes.dart';
import 'state.dart';
import 'theme.dart';
import 'widgets/pendientes_modal.dart';

final appState = AppState();
/// v1.8 · Cola persistente de evidencias fotográficas (se envían después de registrar, con reintentos).
final colaEvidencias = ColaEvidencias.dispositivo((lote, fotos) => appState.api.subirEvidencias(
    idOperacion: lote.idOperacion, idRegistro: lote.idRegistro, tipo: lote.tipo, fotosBase64: fotos, subidoPor: lote.subidoPor, enlaceExcel: lote.enlaceExcel));
/// v1.9.0 · Cola persistente de liberaciones asíncronas (ID de operación del teléfono, idempotente en el servidor).
/// v1.9.1 · Se arma con la MISMA fábrica que usa la tarea de Android (crearColaLiberaciones): reintento automático solo
/// con backend 1.9.0+; con 1.8.3 o versión desconocida, conciliación con el HISTORIAL antes de reenviar.
final colaLiberaciones = crearColaLiberaciones(() async => appState.api)
  ..alConfirmar = _alConfirmarLiberacion
  ..alFallar = _alFallarLiberacion;
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// v1.9.0 · El servidor confirmó: se aplica la fila devuelta (la pieza sale de Pendientes sin esperar otra consulta),
/// las fotos pasan a su cola y se pide una sincronización que empiece DESPUÉS de la escritura.
Future<void> _alConfirmarLiberacion(OperacionLiberacion op) async {
  if (op.filaApp != null) await appState.aplicarFilaConfirmada(op.filaApp!, op.confirmada ?? DateTime.now());
  final n = await encolarFotosConfirmadas(op, colaEvidencias, colaLiberaciones, programar: PlanificadorEvidencias.programar);
  if (n > 0) unawaited(colaEvidencias.procesar(forzar: true));
  unawaited(appState.sync.sincronizar(nueva: true));
  final seg = op.segundosConfirmacion;
  messengerKey.currentState?.showSnackBar(SnackBar(
    backgroundColor: op.conAlerta ? const Color(0xFFB45309) : verdeComesa,
    duration: const Duration(seconds: 3),
    content: Row(children: [
      Icon(op.conAlerta ? Icons.warning_amber : Icons.check_circle, color: Colors.white),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
            '${op.conAlerta ? 'Registrada con alerta' : 'Liberación confirmada'} · COD ${op.codigo} · OT ${op.ot}'
            '${op.estadoQc.isEmpty ? '' : ' · ${op.estadoQc}'}${seg == null ? '' : ' (${seg.toStringAsFixed(1)} s)'}'
            '${n > 0 ? ' · $n foto(s) enviándose' : ''}',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ),
    ]),
  ));
}

void _alFallarLiberacion(OperacionLiberacion op) {
  appState.refrescarVista();
  messengerKey.currentState?.showSnackBar(SnackBar(
    backgroundColor: rojo,
    duration: const Duration(seconds: 8),
    content: Text(
        op.estado == EstadoOp.interrumpida
            ? 'Quedó A MEDIAS en el Excel · COD ${op.codigo} · OT ${op.ot}: ${op.mensaje}'
            : 'NO se registró · COD ${op.codigo} · OT ${op.ot}: ${op.mensaje}',
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
    action: SnackBarAction(
        label: 'VER',
        textColor: Colors.white,
        onPressed: () => navKey.currentState?.push(MaterialPageRoute(builder: (_) => DetalleScreen(id: op.idRegistro, fila: op.fila)))),
  ));
}
final navKey = GlobalKey<NavigatorState>();

/// v1.8.4 · Pestaña pedida desde cualquier pantalla (p. ej. «IR A PENDIENTES» tras guardar con fotos).
final pestanaPedida = ValueNotifier<int?>(null);

/// Cierra las pantallas abiertas (formulario, detalle…) y muestra Pendientes de inmediato.
void irAPendientes() {
  navKey.currentState?.popUntil((r) => r.isFirst);
  pestanaPedida.value = 1;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  appState.medidor; // inicia el cronómetro del arranque (solo medición)
  // v1.9.0 · Firebase y las preferencias se preparan EN PARALELO (antes, una después de la otra) antes de la
  // primera pantalla. Los datos guardados se leen después de dibujarla (v1.5.1).
  await Future.wait([Push.initCore(), appState.init()]);
  appState.pushDisponible = Push.disponible;
  // v1.9.0 · Liberaciones que esperaban red: se envían en cuanto una sincronización confirma que hay conexión.
  appState.alSyncOk = () {
    if (colaLiberaciones.pendientes > 0 && !colaLiberaciones.procesando) unawaited(colaLiberaciones.procesar(forzar: true));
  };
  colaLiberaciones.addListener(appState.refrescarVista);
  unawaited(PlanificadorEvidencias.iniciar()); // v1.8.2: subida de fotos en segundo plano (WorkManager)
  runApp(const ComesaQcApp());
  // v1.5.1: después de dibujar la primera pantalla se cargan los datos guardados (en un isolate)
  // y recién entonces empieza la sincronización con el servidor.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    appState.medidor.marcarPrimeraPantalla();
    appState.cargarDatosLocales();
  });
  // Respaldo: si Android retrasa la primera pantalla (p. ej. app abierta con la pantalla
  // bloqueada), los datos se cargan igual a los 3 s. La llamada es idempotente.
  Timer(const Duration(seconds: 3), appState.cargarDatosLocales);
  // Canal, permiso Android 13+, topic y toques en notificaciones: no bloquean el arranque.
  Push.init(
    activo: appState.pushActivo,
    onMensaje: () => appState.refresh(silent: true),
    onTap: abrirDesdeNotificacion,
  ).then((_) async {
    appState.pushDisponible = Push.disponible;
    appState.refresh(silent: true);
    // v1.4.0: temas adicionales según las preferencias de este teléfono.
    await Push.setTema(topicRecordatorios, appState.prefs.notifRecordatorios);
    await Push.setTema(topicAlertas, appState.prefs.notifAlertasSistema);
  });
}

final _antiRebote = AntiRebote();

/// Al pulsar una notificación (app abierta, en segundo plano o cerrada):
/// individual → detalle de la solicitud; agrupada → lista de solicitudes nuevas.
Future<void> abrirDesdeNotificacion(Map<String, dynamic> data) async {
  if (!_antiRebote.permitir(data)) return;
  for (var i = 0; i < 50 && navKey.currentState == null; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final nav = navKey.currentState;
  if (nav == null) return;
  final destino = destinoDe(data);
  // Si alguna solicitud aún no está en los datos locales, se sincroniza antes de abrir.
  final faltan = destino.tipo == TipoDestino.detalle
      ? !(appState.data?.filas.any((s) => s.id == destino.id) ?? false)
      : destino.ids.isEmpty || destino.ids.any((id) => !(appState.data?.filas.any((s) => s.id == id) ?? false));
  if (faltan) await appState.refresh();
  if (destino.tipo == TipoDestino.detalle) {
    nav.push(MaterialPageRoute(builder: (_) => DetalleScreen(id: destino.id, fila: destino.fila)));
  } else {
    nav.push(MaterialPageRoute(
        builder: (_) => SolicitudesScreen(
            titulo: destino.ids.isEmpty ? 'Nuevas solicitudes' : 'Nuevas solicitudes (${destino.ids.length})',
            inicial: destino.ids.isEmpty ? Filtro(soloNuevas: true) : Filtro(ids: destino.ids))));
  }
}

class ComesaQcApp extends StatelessWidget {
  const ComesaQcApp({super.key});

  @override
  Widget build(BuildContext context) {
    // v1.5.1: solo se redibuja con cambios de apariencia (antes, con cada sincronización).
    return ListenableBuilder(
      listenable: appState.apariencia,
      builder: (context, _) => MaterialApp(
        title: 'COMESA QUALITY CONTROL',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: messengerKey,
        navigatorKey: navKey,
        theme: _tema(Brightness.light),
        darkTheme: _tema(Brightness.dark),
        themeMode: appState.themeMode,
        // v1.4.0: tamaño de texto y animaciones según las preferencias (accesibilidad).
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              textScaler: TextScaler.linear(appState.prefs.escalaTexto),
              disableAnimations: mq.disableAnimations || !appState.prefs.animaciones,
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: const HomeShell(),
      ),
    );
  }
}

ThemeData _tema(Brightness b) {
  final t = buildTheme(b, tema: appState.prefs.tema);
  return appState.prefs.compacto ? t.copyWith(visualDensity: VisualDensity.compact) : t;
}

/// Menú principal: Inicio · Solicitudes pendientes · Liberaciones · Dashboard gerencial · Historial ·
/// Notificaciones · Ajustes. En teléfonos los tres últimos están en «Ajustes» (v1.7); en tablets, en el riel lateral.
const _destinos = [
  (Icons.dashboard_outlined, Icons.dashboard, 'Inicio'),
  (Icons.pending_actions_outlined, Icons.pending_actions, 'Pendientes'),
  (Icons.assignment_outlined, Icons.assignment, 'Liberaciones'),
  (Icons.insights_outlined, Icons.insights, 'Dashboard'),
  (Icons.history, Icons.history, 'Historial'),
  (Icons.notifications_outlined, Icons.notifications, 'Notificaciones'),
  (Icons.settings_outlined, Icons.settings, 'Ajustes'),
];

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  final Set<int> _visitadas = {0};     // las pantallas se crean al visitarlas (el Dashboard no consulta si no se abre)
  DateTime? _ocultaDesde;
  Timer? _timerEvidencias;             // v1.8: reintento de fotos pendientes cada 2 min con la app abierta
  Timer? _timerLiberaciones;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ir(appState.prefs.pantallaInicio);
    pestanaPedida.addListener(_pestanaPedida);
    WidgetsBinding.instance.addPostFrameCallback((_) => _alAbrir());
    _timerEvidencias = Timer.periodic(const Duration(minutes: 2), (_) {
      if (colaEvidencias.pendientes > 0) colaEvidencias.procesar();
    });
    // v1.9.0 · Reintentos de liberaciones sin respuesta (la cola respeta su propia espera creciente: 5 s → 2 min).
    _timerLiberaciones = Timer.periodic(const Duration(seconds: 5), (_) {
      if (colaLiberaciones.pendientes > 0 && !colaLiberaciones.procesando) colaLiberaciones.procesar();
    });
  }

  void _pestanaPedida() {
    final i = pestanaPedida.value;
    if (i == null || !mounted) return;
    pestanaPedida.value = null;
    _ir(i);
  }

  void _ir(int i) => setState(() {
        _tab = i;
        _visitadas.add(i);
      });

  /// Al abrir la app: resumen de pendientes (si está activado) y, una vez por versión, las novedades.
  Future<void> _alAbrir() async {
    // v1.9.0 · Liberaciones guardadas en una sesión anterior (o confirmadas por la tarea de Android).
    unawaited(colaLiberaciones.completarConfirmadas().then((_) => colaLiberaciones.procesar(forzar: true)));
    unawaited(colaEvidencias.procesar(forzar: true)); // v1.8: fotos que quedaron pendientes de una sesión anterior
    if (colaEvidencias.pendientes > 0) unawaited(PlanificadorEvidencias.programar('al-abrir'));
    if (appState.prefs.modalPendientes) {
      await mostrarResumenPendientes(context, onVerPendientes: () => _ir(1));
    }
    await appState.cacheLista; // v1.5.1: «primera vez» se decide con la caché ya leída
    if (!mounted) return;
    if (appState.prefs.ultimaVersionVista != kAppVersion) {
      final primera = appState.prefs.ultimaVersionVista.isEmpty && appState.data == null;
      appState.prefs.ultimaVersionVista = kAppVersion;
      await appState.prefs.guardar();
      if (!mounted || primera) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          icon: const Icon(Icons.new_releases, color: verdeComesa),
          title: const Text('Novedades de COMESA QC $kAppVersion'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final n in kNovedades)
              Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('• $n')),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('ENTENDIDO'))],
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pestanaPedida.removeListener(_pestanaPedida);
    _timerEvidencias?.cancel();
    _timerLiberaciones?.cancel();
    super.dispose();
  }

  /// Ahorro de batería: la sincronización periódica solo corre con la app visible.
  /// Al volver a primer plano se sincroniza de inmediato.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        appState.setVisible(true);
        // v1.8.2: la tarea de fondo pudo enviar mientras la app estaba cerrada → se relee el estado.
        colaEvidencias.cargar().then((_) { if (colaEvidencias.pendientes > 0) colaEvidencias.procesar(forzar: true); });
        colaLiberaciones.completarConfirmadas().then((_) => colaLiberaciones.procesar(forzar: true));
        // Si la app estuvo 30 min o más en segundo plano, se vuelve a mostrar el resumen de pendientes.
        final desde = _ocultaDesde;
        _ocultaDesde = null;
        if (desde != null && DateTime.now().difference(desde).inMinutes >= 30 && appState.prefs.modalPendientes) {
          mostrarResumenPendientes(context, onVerPendientes: () => _ir(1));
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _ocultaDesde ??= DateTime.now();
        appState.setVisible(false);
        // v1.9.0 · Liberaciones aún sin confirmar: Android las envía ya (la app puede cerrarse).
        if (colaLiberaciones.pendientes > 0) {
          unawaited(PlanificadorEvidencias.programar('lib-fondo-${DateTime.now().millisecondsSinceEpoch ~/ 60000}'));
        }
      case AppLifecycleState.inactive:
        break; // transición breve (p. ej. panel de notificaciones): no se interrumpe
    }
  }

  Widget _pagina(int i) {
    if (!_visitadas.contains(i)) return const SizedBox.shrink();
    return switch (i) {
      0 => DashboardScreen(onIrSolicitudes: () => _ir(2), onIrPendientes: () => _ir(1)),
      1 => PendientesScreen(onVerTodas: () => _ir(2)),
      2 => SolicitudesScreen(key: const PageStorageKey('todas'), titulo: 'Liberaciones', inicial: Filtro(), enTab: true),
      3 => const GerencialScreen(),
      4 => const HistorialScreen(),
      5 => const NotificacionesScreen(),
      _ => const AjustesScreen(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final tablet = MediaQuery.of(context).size.width >= 840;
    if (tablet) {
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _tab,
            onDestinationSelected: _ir,
            labelType: NavigationRailLabelType.all,
            leading: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Icon(Icons.verified_user, color: verdeComesa, size: 32)),
            destinations: [
              for (final d in _destinos) NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: IndexedStack(index: _tab, children: [for (var i = 0; i < _destinos.length; i++) _pagina(i)])),
        ]),
      );
    }
    final movil = _tab > 3 ? 4 : _tab;
    return Scaffold(
      body: IndexedStack(index: movil, children: [
        for (var i = 0; i < 4; i++) _pagina(i),
        MasScreen(onIr: _ir),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: movil,
        onDestinationSelected: (i) => i == 4 ? setState(() => _tab = 7) : _ir(i),
        destinations: [
          for (final d in _destinos.take(4)) NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3, tooltip: d.$3),
          const NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Ajustes'),
        ],
      ),
    );
  }
}
