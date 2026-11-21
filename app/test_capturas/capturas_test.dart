// ignore_for_file: invalid_use_of_visible_for_testing_member
// Capturas de pantalla REALES de los widgets de la app (renderizados por Flutter en CI) para
// revisar las etiquetas de tiempo. Se ejecuta aparte: flutter test --update-goldens test_capturas
// Datos ficticios: no contienen información de PCP.
import 'dart:io';

import 'package:comesa_qc/main.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/screens/dashboard.dart';
import 'package:comesa_qc/screens/detalle.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/theme.dart';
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

const cols = ['FECHA', 'HORA_SOL', 'OT', 'ITEM', 'CODIGO', 'DESCRIPCION', 'CLIENTE', 'PROCESO', 'SOLICITADO_POR', 'ESTADO'];

SheetData datos() => SheetData.fromJson({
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
        {'id': 'a3', 'fila': 8, 'huella': 'h', 'lista': true, 'nuevo': false, 'd': '2026-11-20 16:02:44', 'b': false, 'm': '',
         'v': ['20/11/2026', '15:45', '0566-2026', '1', '1113-113-R', 'Carcasa (ejemplo)', 'Cliente Ejemplo', 'Montaje', 'PCP Ejemplo', 'Liberado']},
      ],
    });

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

  Future<void> preparar(WidgetTester t, {required bool confirmado}) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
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

  testWidgets('Resumen de pendientes · sin confirmar', (t) async {
    await preparar(t, confirmado: false);
    await t.pumpWidget(app(Scaffold(body: ResumenPendientesDialog(onVerPendientes: () {}))));
    await capturar(t, '3_resumen_pendientes_sin_confirmar');
  });

  testWidgets('Detalle · trazabilidad de tiempos (con referencia de detección)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const DetalleScreen(id: 'a1', fila: 10)));
    await t.pump();
    await t.scrollUntilVisible(find.text('TRAZABILIDAD DE TIEMPOS'), 300, scrollable: find.byType(Scrollable).first);
    await capturar(t, '4_detalle_tiempos_con_deteccion');
  });

  testWidgets('Detalle · dato histórico (línea base, sin referencia)', (t) async {
    await preparar(t, confirmado: true);
    await t.pumpWidget(app(const DetalleScreen(id: 'a2', fila: 9)));
    await t.pump();
    await t.scrollUntilVisible(find.text('TRAZABILIDAD DE TIEMPOS'), 300, scrollable: find.byType(Scrollable).first);
    await capturar(t, '5_detalle_historico_linea_base');
  });
}
