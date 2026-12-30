// ignore_for_file: invalid_use_of_visible_for_testing_member
// Capturas de pantalla REALES de los widgets de la app (renderizados por Flutter en CI) para
// revisar las etiquetas de tiempo. Se ejecuta aparte: flutter test --update-goldens test_capturas
// Datos ficticios: no contienen información de PCP.
import 'dart:io';

import 'package:comesa_qc/screens/version_web.dart';
import 'package:comesa_qc/constantes.dart';
import 'package:comesa_qc/cola_liberaciones.dart';
import 'package:comesa_qc/main.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/screens/dashboard.dart';
import 'package:comesa_qc/screens/detalle.dart';
import 'package:comesa_qc/screens/liberar.dart';
import 'package:comesa_qc/screens/pendientes.dart';
import 'package:comesa_qc/screens/ajustes.dart';
import 'package:comesa_qc/screens/gerencial.dart';
import 'package:comesa_qc/screens/mas.dart';
import 'package:comesa_qc/screens/solicitudes.dart';
import 'package:comesa_qc/state.dart';
import 'package:comesa_qc/procesos.dart';
import 'package:comesa_qc/cambios_pcp.dart';
import 'package:comesa_qc/verificacion_liberacion.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/theme.dart';
import 'package:comesa_qc/widgets/elegir_inspector.dart';
import 'package:comesa_qc/widgets/pendientes_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> cargarFuente(String familia, List<String> rutas) async {
  final l = FontLoader(familia);
  for (final r in rutas) {
    final f = File(r);
    if (f.existsSync()) l.addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
  }
  await l.load();
}

const cols = ['FECHA', 'HORA_SOL', 'OT', 'ITEM', 'CODIGO', 'DESCRIPCION', 'CLIENTE', 'PROCESO', 'SOLICITADO_POR', 'ESTADO', 'CANT', 'UBICACION'];

SheetData datos() => SheetData.fromJson(datosRaw());

Map<String, dynamic> datosRaw() => _conCantidad(_datosBase());

/// v1.8.4 · Cantidad y ubicación ficticias para cada fila (tarjeta compacta de Pendientes).
Map<String, dynamic> _conCantidad(Map<String, dynamic> m) {
  var i = 0;
  for (final f in m['filas'] as List) {
    final v = (f as Map)['v'] as List;
    v.addAll(<String>['${const [4, 12, 1, 32, 200, 2, 7][i % 7]}', i % 3 == 0 ? 'Nave 2 – Acabados' : '']);
    // La mitad de las pendientes con fecha de HOY (hace 3 h): amarillo; el resto, días atrás: rojo.
    if (i.isEven && '${v[9]}'.isEmpty && '${f['id']}'.startsWith('f')) {
      final h = DateTime.now().subtract(const Duration(hours: 3));
      v[0] = '${h.day.toString().padLeft(2, '0')}/${h.month.toString().padLeft(2, '0')}/${h.year}';
      v[1] = '${h.hour.toString().padLeft(2, '0')}:${h.minute.toString().padLeft(2, '0')}';
    }
    i++;
  }
  return m;
}

Map<String, dynamic> _datosBase() => {
      'ok': true, 'backend': '1.5.0', 'modo': 'PRODUCCION', 'hoja': {'nombre': '2026'}, 'datosVersion': 'v1',
      'columnas': [for (var i = 0; i < cols.length; i++) {'indice': i, 'nombre': cols[i], 'campo': cols[i]}],
      'campos': {for (var i = 0; i < cols.length; i++) cols[i]: i},
      'escrituraHabilitada': true,
      'config': {
        'inspectores': ['Inspector Uno'], 'estadoLiberado': 'Liberado', 'estadoObservado': 'Observado',
        'estadosPendientes': ['', 'Por Liberar'], 'palabrasFundicion': ['FUNDICION'], 'palabrasMetalmecanica': ['MONTAJE'],
      },
      'resumen': {'liberacionesHoy': 2},
      'filas': [
        {'id': 'a1', 'fila': 10, 'huella': 'h', 'lista': true, 'nuevo': true, 'd': '2026-11-21 08:31:07', 'b': false, 'm': '',
         'v': ['21/11/2026', '08:00', '0598-2026', '2', '1106-114-R', 'Polea fundida (ejemplo)', 'Cliente Ejemplo', 'Acabados - Fundición', 'PCP Ejemplo', '']},
        {'id': 'a2', 'fila': 9, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '', 'b': true, 'm': '',
         'v': ['18/11/2026', '15:20', '0571-2026', '1', '1129-191M-D', 'Eje mecanizado (ejemplo)', 'Cliente Ejemplo', 'Montaje', 'PCP Ejemplo', 'Por Liberar']},
        for (var i = 0; i < 6; i++)
          {'id': 'f$i', 'fila': 20 + i, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '2026-11-21 0${7 + i % 3}:1$i:00', 'b': false, 'm': '',
           'v': ['21/11/2026', '07:${(10 + i * 7).toString()}', '06${10 + i}-2026', '1', '11${40 + i}-2${i}-R', 'Pieza fundida (ejemplo)', 'Cliente Ejemplo', 'Acabados - Fundición', 'PCP Ejemplo', '']},
        {'id': 'm1', 'fila': 30, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '2026-11-21 09:02:10', 'b': false, 'm': '2026-11-21 10:12:40',
         'v': ['21/11/2026', '08:50', '0601-2026', '1', '2201-05-M', 'Brida mecanizada (ejemplo)', 'Cliente Ejemplo', 'Montaje', 'PCP Ejemplo', '']},
        {'id': 't1', 'fila': 31, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '2026-11-20 15:40:00', 'b': false, 'm': '',
         'v': ['20/11/2026', '15:30', '0590-2026', '2', '3301-01', 'Servicio externo (ejemplo)', 'Cliente Ejemplo', 'Terceros', 'PCP Ejemplo', '']},
        {'id': 'x1', 'fila': 32, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '2026-11-20 16:10:00', 'b': false, 'm': '',
         'v': ['20/11/2026', '16:00', '0591-2026', '1', '3302-01', 'Pieza (ejemplo)', 'Cliente Ejemplo', 'Acabados', 'PCP Ejemplo', '']},
        {'id': 'a3', 'fila': 8, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '2026-11-20 16:02:44', 'b': false, 'm': '',
         'v': ['20/11/2026', '15:45', '0566-2026', '1', '1113-113-R', 'Carcasa (ejemplo)', 'Cliente Ejemplo', 'Montaje', 'PCP Ejemplo', 'Liberado']},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final flutter = Platform.environment['FLUTTER_ROOT'] ?? '';
    for (final familia in ['FlutterTest', 'Roboto']) await cargarFuente(familia, [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    ]);
    await cargarFuente('MaterialIcons', ['$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> preparar(WidgetTester t, {required bool confirmado, Size tamano = const Size(1080, 2340), double ppp = 2.625}) async {
    t.view.physicalSize = tamano;
    t.view.devicePixelRatio = ppp;
    appState.prefs.areasPendientes = null;
    appState.prefs.areasLiberaciones = null;
    appState.data = datos();
    appState.cargandoCache = false;
    appState.datosConfirmadosEn = DateTime(2026, 11, 20, 18, 5);
    if (confirmado) {
      appState.sync.ultimaOk = DateTime(2026, 11, 21, 10, 35, 12);
      appState.sync.estado = EstadoConexion.enLinea;
      appState.sync.sincronizando = false;
      appState.desdeCache = false;
    } else {
      appState.sync.ultimaOk = null;
      appState.sync.estado = EstadoConexion.inicial;
      appState.sync.sincronizando = true;
      appState.desdeCache = true;
    }
  }

  Widget app(Widget home) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light).copyWith(textTheme: buildTheme(Brightness.light).textTheme.apply(fontFamily: 'Roboto')),
        home: home,
      );

  Future<void> capturar(WidgetTester t, String nombre) async {
    await t.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('capturas/$nombre.png'));
  }

  testWidgets('Inicio · datos guardados sin confirmar', (t) async {
    await preparar(t, confirmado: false);
    await t.pumpWidget(app(DashboardScreen(onIrSolicitudes: () {})));
    await capturar(t, '1_inicio_sin_confirmar');
  });

  testWidgets('Inicio · sincronizado', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(DashboardScreen(onIrSolicitudes: () {})));
    await capturar(t, '2_inicio_sincronizado');
  });

  testWidgets('v1.9.3 · Elegir inspector', (t) async {
    await preparar(t, confirmado: true);
    appState.data!.config.inspectores.addAll(['Inspector Dos', 'Inspector Tres', 'Practicante Uno']);
    await t.pumpWidget(app(const Scaffold(body: ElegirInspectorDialog(obligatorio: true))));
    await capturar(t, 'v193_elegir');
    await t.tap(find.byKey(const ValueKey('agregar_inspector')));
    await t.pump(const Duration(milliseconds: 300));
    await capturar(t, 'v193_agregar');
  });

  testWidgets('Resumen de pendientes · sin confirmar', (t) async {
    await preparar(t, confirmado: false);
    await t.pumpWidget(app(Scaffold(body: ResumenPendientesDialog(onVerPendientes: () {}))));
    await capturar(t, '3_resumen_pendientes_sin_confirmar');
  });

  testWidgets('Detalle · trazabilidad de tiempos (con referencia de detección)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const DetalleScreen(id: 'a1', fila: 10)));
    await t.pump();
    await t.scrollUntilVisible(find.byKey(const ValueKey('recuadro_tiempos')), 300, scrollable: find.byType(Scrollable).first);
    await capturar(t, '4_detalle_tiempos_con_deteccion');
  });

  testWidgets('Detalle · dato histórico (línea base, sin referencia)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const DetalleScreen(id: 'a2', fila: 9)));
    await t.pump();
    await t.scrollUntilVisible(find.byKey(const ValueKey('recuadro_tiempos')), 300, scrollable: find.byType(Scrollable).first);
    await capturar(t, '5_detalle_historico_linea_base');
  });

  testWidgets('v1.7 · Inicio sin «Pendientes por proceso»', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(DashboardScreen(onIrSolicitudes: () {})));
    await capturar(t, '6_v170_inicio');
  });

  testWidgets('v1.7 · Pendientes filtradas por FUNDICIÓN', (t) async {
    await preparar(t, confirmado: true);
    appState.prefs.areasPendientes = areasDeSector(Categoria.fundicion);
    await t.pumpWidget(app(const PendientesScreen()));
    await capturar(t, '7_v170_pendientes_fundicion');
  });

  testWidgets('v1.7 · Pendientes con todas las áreas', (t) async {
    await preparar(t, confirmado: true);
    appState.prefs.areasPendientes = {for (final a in areas) a.clave};
    await t.pumpWidget(app(const PendientesScreen()));
    await capturar(t, '8_v170_pendientes_todas_areas');
  });

  testWidgets('v1.6 · Detalle modificado por PCP (inicio)', (t) async {
    await preparar(t, confirmado: true);
    await t.runAsync(() => appState.cambiosPcp.agregar([
      CambioPcp(id: 'm1', fila: 30, ot: '0601-2026', codigo: '2201-05-M', recibidoEn: DateTime(2026, 11, 21, 10, 14),
          detectadoServidor: '2026-11-21 10:12:40', campos: const [CambioCampo('ITEM', '2', '1'), CambioCampo('DESCRIPCION', 'Brida (ejemplo)', 'Brida mecanizada (ejemplo)')]),
    ]));
    await t.pumpWidget(app(const DetalleScreen(id: 'm1', fila: 30)));
    await capturar(t, '9_v160_detalle_modificado_inicio');
  });

  testWidgets('v1.6 · Detalle: modificaciones al final', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const DetalleScreen(id: 'm1', fila: 30)));
    await t.pump();
    await t.scrollUntilVisible(find.byKey(const ValueKey('recuadro_tiempos')), 400, scrollable: find.byType(Scrollable).first);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await capturar(t, '10_v160_detalle_modificaciones');
  });

  testWidgets('v1.6 · PCP cambia la solicitud mientras se registra', (t) async {
    await preparar(t, confirmado: true);
    final antes = appState.data!;
    final fila = antes.filas.firstWhere((x) => x.id == 'm1');
    final raw = datosRaw();
    final f = (raw['filas'] as List).firstWhere((x) => (x as Map)['id'] == 'm1') as Map;
    (f['v'] as List)[3] = '2'; // ÍTEM cambia 1 → 2 mientras el formulario está abierto
    (f['v'] as List)[5] = 'Brida mecanizada con chavetero (ejemplo)';
    await t.pumpWidget(app(LiberarScreen(d: antes, s: fila)));
    appState.data = SheetData.fromJson(raw);
    appState.sync.ultimaOk = DateTime(2026, 11, 21, 10, 36);
    appState.setAreasPendientes(Set.of(areasElegibles)); // dispara notifyListeners
    await t.pump();
    await capturar(t, '11_v160_liberar_cambio_durante_registro');
  });

  testWidgets('v1.6 · Bloqueo: PCP cambió la solicitud (no se registra)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(Scaffold(
      body: DialogoDatosCambiados(
        resultado: const ResultadoVerificacion(TipoVerificacion.modificada, cambiosPcp: [
          CambioCampo('CANT', '2', '3'),
          CambioCampo('DESCRIPCION', 'CASQUILLO DE BRONCE', 'CASQUILLO DE BRONCE SAE-64'),
          CambioCampo('CLIENTE', 'COMPAÑIA MINERA', 'PAN AMERICAN SILVER'),
        ]),
        onVolver: () {},
      ),
    )));
    await capturar(t, '12_v160_bloqueo_datos_cambiados');
  });

  testWidgets('v1.6 · Liberación interrumpida: celdas escritas y no escritas', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(Scaffold(
      body: DialogoEscrituraInterrumpida(
        respuesta: LiberacionResult(false, 'ESCRITURA_PARCIAL', 'La escritura en el Excel quedó INCOMPLETA.', const [], const [], '',
            idOperacion: '3a0ba1b3-1111-4222-8333-944455556666',
            celdasEscritas: const ['CANT_LIB', 'ESTADO'],
            celdasNoEscritas: const ['FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'PESO_LIB']),
      ),
    )));
    await capturar(t, '13_v160_escritura_interrumpida');
  });

  testWidgets('v1.6 · Completar operación interrumpida (decisión del inspector)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(Scaffold(
      body: DialogoOperacionPendiente(
        respuesta: LiberacionResult(false, 'OPERACION_INTERRUMPIDA_PENDIENTE', '', const [], const [], '', pendientes: const [
          OperacionPendiente('3a0ba1b3-1111-4222-8333-944455556666', 'ESCRITURA_PARCIAL', '2026-11-21T10:02:11', 'Inspector Uno',
              'Operación 3a0ba1b3… · INTERRUMPIDA | Escritas: CANT_LIB, ESTADO | No escritas: FECHA_LIB, HORA_LIB, LIB_POR, PESO_LIB'),
        ]),
        liberada: '2',
        observada: '0',
      ),
    )));
    await capturar(t, '14_v160_completar_operacion');
  });

  // ---------------- v1.7 ----------------
  testWidgets('v1.7 · Ventana de pendientes con filtro de áreas', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(Scaffold(body: ResumenPendientesDialog(onVerPendientes: () {}))));
    await t.tap(find.text('Áreas'));
    await t.pump();
    await capturar(t, '15_v170_ventana_pendientes_filtros');
  });

  testWidgets('v1.7 · Ventana de pendientes · actualizando (datos guardados)', (t) async {
    await preparar(t, confirmado: false);
    await t.pumpWidget(app(Scaffold(body: ResumenPendientesDialog(onVerPendientes: () {}))));
    await capturar(t, '16_v170_ventana_pendientes_actualizando');
  });

  testWidgets('v1.9.1 · Ventana de pendientes con letra grande, datos preliminares del servidor', (t) async {
    await preparar(t, confirmado: false);
    appState.sync
      ..sincronizando = true
      ..preliminarEn = '2026-12-23T08:38:05';
    addTearDown(() => appState.sync
      ..sincronizando = false
      ..preliminarEn = null);
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(app(Scaffold(body: ResumenPendientesDialog(onVerPendientes: () {}))));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('Datos del servidor de las 08:38'), findsOneWidget);
    await capturar(t, '16b_v191_ventana_pendientes_preliminar');
  });

  testWidgets('v1.7 · Liberaciones con filtro de áreas (OT · COD)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(SolicitudesScreen(titulo: 'Liberaciones', inicial: Filtro(), enTab: true)));
    await capturar(t, '17_v170_liberaciones');
  });

  testWidgets('v1.7 · Ajustes', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(MasScreen(onIr: (_) {})));
    await capturar(t, '18_v170_ajustes');
  });

  testWidgets('v1.9.0 · Horario de notificaciones (sin horario de detección)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const AjustesScreen(seccion: SeccionAjustes.horario)));
    await capturar(t, '19_v190_horario_notificaciones');
  });

  testWidgets('v1.7 · Tema y apariencia', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const AjustesScreen(seccion: SeccionAjustes.apariencia)));
    await capturar(t, '20_v170_temas');
  });

  testWidgets('v1.7 · Dashboard gerencial ejecutivo', (t) async {
    await preparar(t, confirmado: true);
    SharedPreferences.setMockInitialValues({'cache_dashboard': File('test_capturas/dashboard_fixture.json').readAsStringSync()});
    await t.pumpWidget(app(const GerencialScreen()));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 300));
    await capturar(t, '21_v170_dashboard_gerencial');
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('v1.7 · Pantalla pequeña (360 × 640 dp): Pendientes', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(720, 1280), ppp: 2.0);
    await t.pumpWidget(app(const PendientesScreen()));
    await capturar(t, '22_v170_pequena_pendientes');
  });

  testWidgets('v1.7 · Pantalla pequeña con texto grande: Inicio', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(720, 1280), ppp: 2.0);
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    await t.pumpWidget(app(DashboardScreen(onIrSolicitudes: () {})));
    await capturar(t, '23_v170_pequena_texto_grande_inicio');
    t.platformDispatcher.clearTextScaleFactorTestValue();
  });

  Widget appOscuro(Widget home) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.dark).copyWith(textTheme: buildTheme(Brightness.dark).textTheme.apply(fontFamily: 'Roboto')),
        home: home,
      );

  testWidgets('v1.9.2 · Ajustes → Versión web: enlace y QR', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const VersionWebScreen()));
    expect(find.text(kVersionWebUrl), findsOneWidget);
    expect(kVersionWebUrl.contains('#'), isFalse, reason: 'el enlace público nunca lleva la clave');
    await capturar(t, '45_v192_version_web');
  });

  testWidgets('v1.9.2 · «Todo conforme» llena la cantidad y no guarda', (t) async {
    await preparar(t, confirmado: true);
    final d = appState.data!, s = d.filas.firstWhere((x) => x.estado == EstadoQC.pendiente && (parseNum(d.val(x, 'CANT')) ?? 0) > 1);
    await t.pumpWidget(app(LiberarScreen(d: d, s: s)));
    await t.pump();
    await t.enterText(find.byType(TextFormField).at(1), '1');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('todo_conforme')));
    await t.pump();
    final total = parseNum(d.val(s, 'CANT'))!;
    expect(t.widget<TextFormField>(find.byType(TextFormField).first).controller!.text, fmtNum(total - 1));
    expect(find.byKey(const ValueKey('todo_conforme')), findsNothing);
    expect(colaLiberaciones.operaciones, isEmpty);
    await capturar(t, '46_v192_todo_conforme');
  });

  testWidgets('v1.9.1 · Inicio (tema oscuro) y acceso a pendientes', (t) async {
    await preparar(t, confirmado: false);
    var ido = 0;
    await t.pumpWidget(appOscuro(DashboardScreen(onIrSolicitudes: () {}, onIrPendientes: () => ido++)));
    await capturar(t, '44_v191_inicio_oscuro');
    await t.tap(find.byKey(const ValueKey('inicio_pendientes')));
    expect(ido, 1);
  });

  testWidgets('v1.8.4 · Pendientes compacto (tema claro)', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    appState.prefs.areasPendientes = {for (final a in areas) a.clave};
    await t.pumpWidget(app(const PendientesScreen()));
    await capturar(t, '30_v184_pendientes_compacto_claro');
  });

  testWidgets('v1.8.4 · Pendientes compacto (tema oscuro)', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    appState.prefs.areasPendientes = {for (final a in areas) a.clave};
    await t.pumpWidget(appOscuro(const PendientesScreen()));
    await capturar(t, '31_v184_pendientes_compacto_oscuro');
  });

  testWidgets('v1.8.4 · Detalle: recuadro de tiempos al final (cerrado y desplegado)', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    await t.pumpWidget(app(const DetalleScreen(id: 'm1', fila: 30)));
    await t.scrollUntilVisible(find.byKey(const ValueKey('recuadro_tiempos')), 300, scrollable: find.byType(Scrollable).first);
    await capturar(t, '32_v184_detalle_tiempos_cerrado');
    await t.tap(find.byKey(const ValueKey('tiempos_info')));
    await t.pump();
    await t.scrollUntilVisible(find.byKey(const ValueKey('tiempos_detalles')), 200, scrollable: find.byType(Scrollable).first);
    await capturar(t, '33_v184_detalle_tiempos_desplegado');
  });

  testWidgets('v1.8.4 · Formulario de liberación compacto (inicio y final)', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    final d = appState.data!, s = d.filas.firstWhere((x) => x.id == 'f0');
    await t.pumpWidget(app(LiberarScreen(d: d, s: s)));
    await capturar(t, '34_v184_formulario_inicio');
    await t.scrollUntilVisible(find.byKey(const ValueKey('recuadro_tiempos')), 300, scrollable: find.byType(Scrollable).first);
    await capturar(t, '35_v184_formulario_final_tiempos');
  });

  testWidgets('v1.7 · Tableta (1280 × 800 dp): Liberaciones', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(2560, 1600), ppp: 2.0);
    await t.pumpWidget(app(SolicitudesScreen(titulo: 'Liberaciones', inicial: Filtro(), enTab: true)));
    await capturar(t, '24_v170_tableta_liberaciones');
  });

  // ---------------- v1.9.0 ----------------
  OperacionLiberacion op(String id, String reg, int fila, String estado,
          {int intentos = 0, String mensaje = '', DateTime? confirmada, int fotos = 0}) =>
      OperacionLiberacion(
          idOperacion: id, idRegistro: reg, huella: 'h', fila: fila, codigo: 'COD-$reg', ot: '06$fila-2026',
          cuerpo: {'cantLiberada': 1, 'cantObservada': 0}, estado: estado, intentos: intentos, mensaje: mensaje,
          confirmada: confirmada, fotosLib: [for (var i = 0; i < fotos; i++) '/no/existe_$i.jpg'],
          proximoIntento: intentos > 0 ? DateTime.now().add(const Duration(seconds: 18)) : null);

  testWidgets('v1.9.0 · Pendientes: liberaciones en envío (la pieza sale de la lista)', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    appState.prefs.areasPendientes = {for (final a in areas) a.clave};
    colaLiberaciones.todasParaPruebas
      ..clear()
      ..addAll([
        op('11111111-1111-4111-8111-111111111111', 'f0', 20, EstadoOp.enviando, fotos: 2),
        op('22222222-2222-4222-8222-222222222222', 'f2', 22, EstadoOp.pendiente, intentos: 2, mensaje: 'Sin respuesta del servidor'),
        op('33333333-3333-4333-8333-333333333333', 'f4', 24, EstadoOp.confirmada, confirmada: DateTime.now()),
        op('44444444-4444-4444-8444-444444444444', 'm1', 30, EstadoOp.rechazada,
            mensaje: 'PCP modificó esta solicitud: CANTIDAD 1 → 3. No se escribió nada. Actualice la lista antes de registrar.'),
      ]);
    await t.pumpWidget(app(const PendientesScreen()));
    expect(find.byKey(const ValueKey('tarjeta_pendiente_20')), findsNothing, reason: 'en envío: fuera de la lista');
    expect(find.byKey(const ValueKey('tarjeta_pendiente_22')), findsNothing, reason: 'reintentando: fuera de la lista');
    expect(find.byKey(const ValueKey('panel_envios')), findsOneWidget);
    await capturar(t, '40_v190_pendientes_envios');
    colaLiberaciones.todasParaPruebas.clear();
  });

  testWidgets('v1.9.0 · Detalle: liberación en envío (botón bloqueado)', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    colaLiberaciones.todasParaPruebas
      ..clear()
      ..add(op('55555555-5555-4555-8555-555555555555', 'm1', 30, EstadoOp.enviando));
    await t.pumpWidget(app(const DetalleScreen(id: 'm1', fila: 30)));
    expect(find.text('LIBERACIÓN EN ENVÍO…'), findsOneWidget);
    await capturar(t, '41_v190_detalle_en_envio');
    colaLiberaciones.todasParaPruebas.clear();
  });

  testWidgets('v1.9.0 · Pendientes: búsqueda por descripción y «Limpiar filtros»', (t) async {
    await preparar(t, confirmado: true, tamano: const Size(824, 1600), ppp: 2.0);
    appState.prefs.areasPendientes = {for (final a in areas) a.clave};
    colaLiberaciones.todasParaPruebas.clear();
    await t.pumpWidget(app(const PendientesScreen()));
    // Búsqueda por OT y por código (mientras se escribe, sin pulsar «buscar»).
    await t.enterText(find.byKey(const ValueKey('buscar_pendientes')), '0601');
    await t.pump();
    expect(find.byKey(const ValueKey('tarjeta_pendiente_30')), findsOneWidget, reason: 'busca por OT');
    await t.enterText(find.byKey(const ValueKey('buscar_pendientes')), '2201-05');
    await t.pump();
    expect(find.byKey(const ValueKey('tarjeta_pendiente_30')), findsOneWidget, reason: 'busca por código');
    await t.enterText(find.byKey(const ValueKey('buscar_pendientes')), 'brida');
    await t.pump();
    expect(find.byKey(const ValueKey('tarjeta_pendiente_30')), findsOneWidget, reason: 'busca en la DESCRIPCIÓN');
    expect(find.byKey(const ValueKey('tarjeta_pendiente_20')), findsNothing);
    expect(find.byKey(const ValueKey('limpiar_filtros')), findsOneWidget);
    await capturar(t, '42_v190_pendientes_busqueda');
    await t.ensureVisible(find.byKey(const ValueKey('limpiar_filtros')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('limpiar_filtros')));
    await t.pump();
    expect(find.byKey(const ValueKey('limpiar_filtros')), findsNothing, reason: 'sin filtros activos');
  });

  testWidgets('v1.9.0 · Ícono nuevo de la app (todas las formas)', (t) async {
    t.view.physicalSize = const Size(1560, 340);
    t.view.devicePixelRatio = 1;
    Widget img(String r, double s) => Padding(padding: const EdgeInsets.all(10), child: Image.file(File(r), width: s, height: s));
    await t.runAsync(() async {
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: const Color(0xFFF0F0F0),
          body: Row(children: [
            img('tool/icono_play_512.png', 288),
            img('tool/icons/mipmap-xxxhdpi/ic_launcher.png', 192),
            img('tool/icons/mipmap-xxxhdpi/ic_launcher_round.png', 192),
            img('tool/icons/mipmap-xxhdpi/ic_launcher.png', 144),
            img('tool/icons/mipmap-mdpi/ic_launcher.png', 48),
          ]),
        ),
      ));
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await capturar(t, '43_v190_icono');
  });
}
