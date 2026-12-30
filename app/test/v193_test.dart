// v1.9.3 · Elegir o agregar el inspector del teléfono.
import 'package:comesa_qc/main.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/widgets/elegir_inspector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SheetData _datos() => SheetData.fromJson({
      'headers': ['OT'],
      'campos': {'OT': 0},
      'filas': [],
      'config': {'inspectores': ['Dick Miranda', 'Paul Perez']},
    });

Future<void> _abrir(WidgetTester t, Widget dialogo) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showDialog<bool>(context: c, builder: (_) => dialogo), child: const Text('abrir'))))));
  await t.tap(find.text('abrir'));
  await t.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appState.prefs.inspectorActivo = null;
    appState.data = _datos();
  });
  tearDown(() {
    appState.data = null;
    appState.prefs.inspectorActivo = null;
  });

  testWidgets('Elegir un inspector lo deja activo en el teléfono', (t) async {
    await _abrir(t, const ElegirInspectorDialog(obligatorio: true));
    expect(find.text('CANCELAR'), findsNothing);
    await t.tap(find.text('Paul Perez'));
    await t.pumpAndSettle();
    expect(appState.prefs.inspectorActivo, 'Paul Perez');
    expect((await SharedPreferences.getInstance()).getString('pref_inspector'), 'Paul Perez');
    expect(find.byType(ElegirInspectorDialog), findsNothing);
  });

  testWidgets('Agregar un inspector nuevo: se registra, queda en la lista y activo', (t) async {
    String? enviado;
    await _abrir(t, ElegirInspectorDialog(obligatorio: true, agregar: (n) async {
      enviado = n;
      return (n, ['Dick Miranda', 'Paul Perez', n]);
    }));
    await t.tap(find.byKey(const ValueKey('agregar_inspector')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('nombre_inspector')), '12');
    await t.tap(find.byKey(const ValueKey('guardar_inspector')));
    await t.pumpAndSettle();
    expect(enviado, isNull);
    expect(find.text('Escriba nombre y apellido, solo con letras.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('nombre_inspector')), ' María   Peña ');
    await t.tap(find.byKey(const ValueKey('guardar_inspector')));
    await t.pumpAndSettle();
    expect(enviado, 'María Peña');
    expect(appState.prefs.inspectorActivo, 'María Peña');
    expect(appState.data!.config.inspectores, contains('María Peña'));
  });

  testWidgets('Sin conexión al agregar: avisa y no cambia el inspector', (t) async {
    await _abrir(t, ElegirInspectorDialog(obligatorio: true, agregar: (n) async => throw Exception('red')));
    await t.tap(find.byKey(const ValueKey('agregar_inspector')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('nombre_inspector')), 'Ana Ruiz');
    await t.tap(find.byKey(const ValueKey('guardar_inspector')));
    await t.pumpAndSettle();
    expect(find.textContaining('Sin conexión'), findsOneWidget);
    expect(appState.prefs.inspectorActivo, isNull);
  });
}
