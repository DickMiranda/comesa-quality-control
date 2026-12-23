// v1.9.1 · Apertura rápida (respuesta preliminar del servidor) y cambio de clave de la app.
import 'dart:async';

import 'package:comesa_qc/api.dart';
import 'package:comesa_qc/sync.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> fila(String k, String h, [String estado = 'Pendiente']) => {'k': k, 'id': k, 'fila': int.parse(k.substring(1)), 'h': h, 'v': [estado]};

void main() {
  late DateTime t;
  late List<String> llamadas;
  late List<(bool preliminar, bool cambiaron)> aplicado;

  setUp(() {
    t = DateTime(2026, 12, 23, 8, 40);
    llamadas = [];
    aplicado = [];
  });

  SyncEngine motor({required Consulta rapido, required Consulta normal, Consulta? fresco}) {
    late SyncEngine s;
    s = SyncEngine(
      consultar: (b) {
        llamadas.add('normal:$b');
        return normal(b);
      },
      consultarRapido: (b) {
        llamadas.add('rapido:$b');
        return rapido(b);
      },
      consultarFresco: fresco == null
          ? null
          : (b) {
              llamadas.add('fresco:$b');
              return fresco(b);
            },
      alAplicar: (_, c) => aplicado.add((s.aplicandoPreliminar, c)),
      reloj: () => t,
    );
    addTearDown(s.detener);
    return s;
  }

  Map<String, dynamic> guardado() => {'ok': true, 'datosVersion': 'm.v1', 'serverTime': '2026-12-23T08:36:00', 'filas': [fila('f1', 'a'), fila('f2', 'b')]};
  Map<String, dynamic> prelim(Map<String, dynamic> m) => {'ok': true, 'preliminar': true, 'leidoEn': '2026-12-23T08:38:00', 'serverTime': '2026-12-23T08:38:00', ...m};

  test('al abrir: muestra lo preliminar ANTES de que responda el Excel y no lo da por sincronizado', () async {
    final excel = Completer<Map<String, dynamic>>();
    final s = motor(
      rapido: (_) async => prelim({'base': 'm.v1', 'datosVersion': 'm.v2', 'cambios': [fila('f2', 'c', 'Liberado')], 'eliminados': []}),
      normal: (_) => excel.future,
    )..raw = guardado();
    final f = s.sincronizar();
    await Future<void>.delayed(Duration.zero);
    expect(aplicado, [(true, true)]);
    expect((s.raw!['filas'] as List)[1]['h'], 'c');
    expect(s.preliminarEn, '2026-12-23T08:38:00');
    expect(s.sincronizando, isTrue);
    expect(s.ultimaOk, isNull, reason: 'aún no está confirmado con el Excel');
    expect(s.inicioUltimaOk, isNull, reason: 'no sirve como dato fresco para liberar');
    expect(s.estado, isNot(EstadoConexion.enLinea));
    excel.complete({'ok': true, 'sinCambios': true, 'datosVersion': 'm.v2', 'serverTime': '2026-12-23T08:40:20'});
    await f;
    expect(llamadas, ['rapido:m.v1', 'normal:m.v2'], reason: 'la confirmación es incremental sobre lo preliminar');
    expect(s.estado, EstadoConexion.enLinea);
    expect(s.ultimaOk, isNotNull);
    expect(s.preliminarEn, isNull);
    expect(aplicado.last, (false, false));
  });

  test('backend 1.8.3 (ignora «rapido»): una sola consulta, igual que antes', () async {
    final s = motor(rapido: (_) async => {'ok': true, 'sinCambios': true, 'datosVersion': 'm.v1'}, normal: (_) async => fail('no debe repetir la consulta'))..raw = guardado();
    await s.sincronizar();
    expect(llamadas, ['rapido:m.v1']);
    expect(s.estado, EstadoConexion.enLinea);
    expect(s.preliminarEn, isNull);
  });

  test('la verificación antes de liberar (fresco) nunca pide ni acepta la respuesta inmediata', () async {
    final s = motor(rapido: (_) async => fail('no'), normal: (_) async => fail('no'), fresco: (_) async => {'ok': true, 'sinCambios': true, 'datosVersion': 'm.v1'})..raw = guardado();
    await s.sincronizar(fresco: true);
    expect(llamadas, ['fresco:m.v1']);
    expect(s.ultimaOk, isNotNull);
  });

  test('no retrocede: una lectura del servidor anterior a los datos del teléfono se descarta', () async {
    final s = motor(
      rapido: (_) async => {...prelim({'base': 'm.v1', 'datosVersion': 'm.v0', 'cambios': [fila('f2', 'viejo')], 'eliminados': []}), 'leidoEn': '2026-12-23T08:20:00'},
      normal: (_) async => {'ok': true, 'sinCambios': true, 'datosVersion': 'm.v1'},
    )..raw = guardado();
    await s.sincronizar();
    expect((s.raw!['filas'] as List)[1]['h'], 'b');
    expect(llamadas, ['rapido:m.v1', 'normal:m.v1']);
  });

  test('si falla la confirmación: quedan los datos, pero «sin conexión», nunca «en línea»', () async {
    final s = motor(rapido: (_) async => prelim({'datosVersion': 'm.v1', 'sinCambios': true}), normal: (_) async => throw TimeoutException('sin red'))..raw = guardado();
    await s.sincronizar();
    expect(s.estado, EstadoConexion.sinConexion);
    expect(s.ultimaOk, isNull);
    expect((s.raw!['filas'] as List).length, 2);
  });

  test('teléfono sin datos: la lista completa aparece con la respuesta inmediata', () async {
    final excel = Completer<Map<String, dynamic>>();
    final s = motor(rapido: (_) async => prelim({...guardado(), 'preliminar': true, 'leidoEn': '2026-12-23T08:38:00'}), normal: (_) => excel.future);
    final f = s.sincronizar();
    await Future<void>.delayed(Duration.zero);
    expect((s.raw!['filas'] as List).length, 2);
    expect(s.raw!.containsKey('preliminar'), isFalse, reason: 'no se guarda la marca en la caché');
    excel.complete({'ok': true, 'sinCambios': true, 'datosVersion': 'm.v1'});
    await f;
  });

  test('la consulta periódica (cada 60 s) no la usa; tras 2 min sin sincronizar, sí', () async {
    final s = motor(rapido: (_) async => prelim({'datosVersion': 'm.v1', 'sinCambios': true}), normal: (_) async => {'ok': true, 'sinCambios': true, 'datosVersion': 'm.v1'})..raw = guardado();
    await s.sincronizar();
    llamadas.clear();
    t = t.add(const Duration(seconds: 60));
    await s.sincronizar();
    expect(llamadas, ['normal:m.v1']);
    llamadas.clear();
    t = t.add(const Duration(minutes: 10));
    await s.sincronizar();
    expect(llamadas, ['rapido:m.v1', 'normal:m.v1']);
  });

  test('cambio de clave: manda la del APK nuevo; una clave escrita a mano después se respeta', () {
    String v(String? g, String c, String? u) => AppConfig.claveVigente(guardada: g, compilada: c, ultimaCompilada: u);
    expect(v(null, 'NUEVA', null), 'NUEVA');
    expect(v('VIEJA', 'NUEVA', null), 'NUEVA');
    expect(v('VIEJA', 'NUEVA', 'VIEJA'), 'NUEVA');
    expect(v('A_MANO', 'NUEVA', 'NUEVA'), 'A_MANO');
    expect(v('GUARDADA', '', null), 'GUARDADA', reason: 'APK compilado sin clave');
  });
}
