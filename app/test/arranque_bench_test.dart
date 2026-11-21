// Medición comparativa v1.5.0 vs v1.5.1 del trabajo de arranque (máquina virtual de CI, NO un
// celular). Imprime líneas «MEDICION|…» que se leen del registro de GitHub Actions.
//   · v1.5.0: jsonDecode + construcción de las 2 764 filas en el HILO PRINCIPAL, antes de la
//     primera pantalla (código literal de v1.5.0 en test/bench/models_v150.dart).
//   · v1.5.1: lectura del archivo + decodificación y construcción en un isolate; se mide cuánto
//     queda bloqueado el hilo principal (mayor pausa del bucle de eventos).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comesa_qc/cache_local.dart';
import 'package:comesa_qc/models.dart' as nuevo;
import 'package:comesa_qc/state.dart' show Filtro;
import 'package:flutter_test/flutter_test.dart';

import 'bench/datos_sinteticos.dart';
import 'bench/models_v150.dart' as v150;

const repeticiones = 7;

int mediana(List<int> l) => (List<int>.of(l)..sort())[l.length ~/ 2];

/// Ejecuta [f] mientras un temporizador de 1 ms mide la pausa más larga del hilo principal.
Future<(int total, int bloqueoMax)> conMonitor(Future<void> Function() f) async {
  var ultimo = DateTime.now();
  var maxGap = 0;
  final t = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final ahora = DateTime.now();
    final gap = ahora.difference(ultimo).inMilliseconds;
    if (gap > maxGap) maxGap = gap;
    ultimo = ahora;
  });
  final sw = Stopwatch()..start();
  await f();
  sw.stop();
  // Último tramo hasta el fin (por si el bloqueo ocurrió al final).
  final gapFinal = DateTime.now().difference(ultimo).inMilliseconds;
  t.cancel();
  return (sw.elapsedMilliseconds, maxGap > gapFinal ? maxGap : gapFinal);
}

void main() {
  test('medición de arranque v1.5.0 vs v1.5.1 (VM de CI)', () async {
    final txt = jsonSintetico();
    final kb = (utf8.encode(txt).length / 1024).round();
    // ignore: avoid_print
    print('MEDICION|datos|${nuevo.SheetData.fromJson(jsonDecode(txt) as Map<String, dynamic>).filas.length} filas · $kb KB');

    // Calentamiento (JIT) de ambos caminos.
    for (var i = 0; i < 2; i++) {
      v150.SheetData.fromJson(Map<String, dynamic>.from(jsonDecode(txt) as Map));
      nuevo.SheetData.fromJson(Map<String, dynamic>.from(jsonDecode(txt) as Map));
    }

    // v1.5.0: todo en el hilo principal (bloqueo = duración completa).
    final antesDecode = <int>[], antesBuild = <int>[], antesTotal = <int>[];
    for (var i = 0; i < repeticiones; i++) {
      final sw = Stopwatch()..start();
      final raw = Map<String, dynamic>.from(jsonDecode(txt) as Map);
      final d1 = sw.elapsedMilliseconds;
      v150.SheetData.fromJson(raw);
      antesDecode.add(d1);
      antesBuild.add(sw.elapsedMilliseconds - d1);
      antesTotal.add(sw.elapsedMilliseconds);
    }

    // v1.5.1: archivo + isolate.
    final dir = await Directory.systemTemp.createTemp('qc_bench_');
    final cache = CacheLocal(directorio: () async => dir);
    await cache.guardar(Map<String, dynamic>.from(jsonDecode(txt) as Map));
    await cache.leer(); // calentamiento del isolate
    final despuesTotal = <int>[], despuesBloqueo = <int>[];
    for (var i = 0; i < repeticiones; i++) {
      final (total, bloqueo) = await conMonitor(() async {
        final c = await cache.leer();
        expect(c!.data.filas.length, 2764);
      });
      despuesTotal.add(total);
      despuesBloqueo.add(bloqueo);
    }

    // Construcción en el hilo principal v1.5.1 (sin texto de búsqueda) — referencia.
    final soloBuildNuevo = <int>[];
    for (var i = 0; i < repeticiones; i++) {
      final raw = Map<String, dynamic>.from(jsonDecode(txt) as Map);
      final sw = Stopwatch()..start();
      nuevo.SheetData.fromJson(raw);
      soloBuildNuevo.add(sw.elapsedMilliseconds);
    }

    // Respuesta completa del servidor aplicada (construirDatos en isolate).
    final aplicarBloqueo = <int>[];
    for (var i = 0; i < repeticiones; i++) {
      final raw = Map<String, dynamic>.from(jsonDecode(txt) as Map);
      final (_, bloqueo) = await conMonitor(() async => construirDatos(raw));
      aplicarBloqueo.add(bloqueo);
    }

    // Primera búsqueda (ahora calcula el texto de búsqueda a demanda).
    final d = nuevo.SheetData.fromJson(Map<String, dynamic>.from(jsonDecode(txt) as Map));
    final sw = Stopwatch()..start();
    final r = Filtro(texto: 'rechupe').aplicar(d);
    final primeraBusqueda = sw.elapsedMilliseconds;
    sw.reset();
    Filtro(texto: 'mazarota').aplicar(d);
    final segundaBusqueda = sw.elapsedMilliseconds;
    expect(r, isNotEmpty);

    await dir.delete(recursive: true);

    void p(String k, Object v) => print('MEDICION|$k|$v'); // ignore: avoid_print
    p('v1.5.0 jsonDecode hilo principal (mediana ms)', mediana(antesDecode));
    p('v1.5.0 construir filas hilo principal (mediana ms)', mediana(antesBuild));
    p('v1.5.0 total bloqueante antes de la 1a pantalla (mediana ms)', mediana(antesTotal));
    p('v1.5.1 construir filas sin texto de busqueda (mediana ms, referencia)', mediana(soloBuildNuevo));
    p('v1.5.1 leer cache archivo+isolate total (mediana ms, no bloquea)', mediana(despuesTotal));
    p('v1.5.1 bloqueo maximo hilo principal al leer cache (mediana ms)', mediana(despuesBloqueo));
    p('v1.5.1 bloqueo maximo al aplicar respuesta completa (mediana ms)', mediana(aplicarBloqueo));
    p('v1.5.1 primera busqueda (calcula texto, ms)', primeraBusqueda);
    p('v1.5.1 busquedas siguientes (ms)', segundaBusqueda);
    p('muestras', '$repeticiones · v1.5.0 total=$antesTotal · v1.5.1 bloqueo=$despuesBloqueo');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
