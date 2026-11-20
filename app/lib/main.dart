import 'package:flutter/material.dart';

import 'notif_routing.dart';
import 'push.dart';
import 'screens/dashboard.dart';
import 'screens/detalle.dart';
import 'screens/historial.dart';
import 'screens/solicitudes.dart';
import 'state.dart';
import 'theme.dart';

final appState = AppState();
final messengerKey = GlobalKey<ScaffoldMessengerState>();
final navKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Push.initCore(); // Firebase + handler de segundo plano (antes de runApp)
  appState.pushDisponible = Push.disponible;
  await appState.init();
  runApp(const ComesaQcApp());
  // Canal, permiso Android 13+, topic y toques en notificaciones: no bloquean el arranque.
  Push.init(
    activo: appState.pushActivo,
    onMensaje: () => appState.refresh(silent: true),
    onTap: abrirDesdeNotificacion,
  ).then((_) {
    appState.pushDisponible = Push.disponible;
    appState.refresh(silent: true);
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
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) => MaterialApp(
        title: 'COMESA QUALITY CONTROL',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: messengerKey,
        navigatorKey: navKey,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: appState.themeMode,
        home: const HomeShell(),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Ahorro de batería: la sincronización periódica solo corre con la app visible.
  /// Al volver a primer plano se sincroniza de inmediato.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        appState.setVisible(true);
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        appState.setVisible(false);
      case AppLifecycleState.inactive:
        break; // transición breve (p. ej. panel de notificaciones): no se interrumpe
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardScreen(onIrSolicitudes: () => setState(() => _tab = 1)),
      SolicitudesScreen(key: const PageStorageKey('todas'), titulo: 'Solicitudes', inicial: Filtro(), enTab: true),
      const HistorialScreen(),
    ];
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Inicio'),
          NavigationDestination(icon: Icon(Icons.assignment_outlined), selectedIcon: Icon(Icons.assignment), label: 'Solicitudes'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Historial'),
        ],
      ),
    );
  }
}
