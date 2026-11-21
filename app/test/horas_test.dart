// v1.5.1 · Las horas de detección, notificación o sincronización NUNCA se presentan como hora
// real de creación. Pruebas de etiquetas + revisión del código fuente de lib/.
import 'dart:convert';
import 'dart:io';

import 'package:comesa_qc/cache_local.dart';
import 'package:comesa_qc/constantes.dart';
import 'package:comesa_qc/etiquetas_tiempo.dart' as et;
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/state.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/widgets/estado_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bench/datos_sinteticos.dart';

/// Expresiones prohibidas para describir una hora que no tiene evidencia técnica de creación.
final prohibidas = [
  RegExp(r'hora\s+comprobada', caseSensitive: false),
  RegExp(r'hora\s+verificada', caseSensitive: false),
  RegExp(r'registro\s+verificado', caseSensitive: false),
  RegExp(r'hora\s+real\s+de\s+registro', caseSensitive: false), // término anterior, ambiguo
  RegExp(r'creada\s+a\s+las|creado\s+a\s+las', caseSensitive: false),
];

void sinAfirmarCreacion(String texto) {
  for (final r in prohibidas) {
    expect(r.hasMatch(texto), isFalse, reason: '«$texto» contiene «${r.pattern}»');
  }
  // Si menciona la hora real de creación, debe ser exactamente como NO VERIFICABLE.
  final t = texto.toUpperCase();
  if (t.contains('HORA REAL DE CREACIÓN')) {
    expect(t, contains('NO VERIFICABLE'), reason: texto);
  }
}

Solicitud fila(SheetData d, int i) => d.filas[i];

SheetData datosCon({String detectado = '2026-11-20 10:35:12', bool base = false, String modificado = ''}) {
  final raw = respuestaSintetica(filas: 1);
  final f = (raw['filas'] as List).first as Map<String, dynamic>;
  f['d'] = detectado;
  f['b'] = base;
  f['m'] = modificado;
  return SheetData.fromJson(raw);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Texto obligatorio', () {
    test('HORA REAL DE CREACIÓN: NO VERIFICABLE (exacto)', () {
      expect(kHoraRealNoVerificable, 'HORA REAL DE CREACIÓN: NO VERIFICABLE');
    });

    test('la hora real de creación es NO VERIFICABLE en todos los casos sin evidencia', () {
      for (final d in [
        datosCon(),                                           // con referencia de detección
        datosCon(base: true, detectado: ''),                  // línea base (datos históricos)
        datosCon(modificado: '2026-11-21 07:00:01'),          // con modificación detectada
        datosCon(detectado: ''),                              // sin ninguna marca
      ]) {
        expect(et.horaRealCreacion(d.filas.first), kHoraRealNoVerificable);
      }
    });
  });

  group('Referencia de detección (notificación) ≠ creación', () {
    test('se rotula expresamente como referencia, con su origen', () {
      final s = fila(datosCon(), 0);
      expect(et.textoDeteccion(s), 'Referencia de detección: 20/11/2026 10:35:12');
      expect(et.textoDeteccion(s), isNot(contains(kHoraRealNoVerificable)));
      sinAfirmarCreacion(et.textoDeteccion(s));
    });

    test('datos históricos (línea base) sin marca: no se inventa ninguna hora', () {
      final s = fila(datosCon(base: true, detectado: ''), 0);
      expect(et.textoDeteccion(s), 'Referencia de detección: no disponible (ya existía al iniciar producción)');
      expect(RegExp(r'\d{1,2}:\d{2}').hasMatch(et.textoDeteccion(s)), isFalse);
    });

    test('la antigüedad calculada desde la detección dice que no es la hora de creación', () {
      final raw = respuestaSintetica(filas: 1);
      final f = (raw['filas'] as List).first as Map<String, dynamic>;
      (f['v'] as List)[0] = '';                       // sin fecha declarada → se usa la referencia
      (f['v'] as List)[1] = '';
      final d = SheetData.fromJson(raw);
      final e = antiguedad(d, d.filas.first, DateTime.utc(2026, 11, 21, 15));
      expect(e!.$2, contains('referencia de detección'));
      expect(e.$2, contains('no es la hora real de creación'));
    });

    test('la hora declarada se rotula como declarada (columnas A y B)', () {
      expect(et.textoDeclarada('20/11', '08:00'), 'Hora declarada (Excel, columnas A y B): 20/11 08:00');
      expect(et.textoDeclarada('', ''), 'Hora declarada (Excel, columnas A y B): sin fecha ni hora');
    });
  });

  group('Hora de sincronización ≠ creación', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('qc_horas_'));
    tearDown(() async => dir.delete(recursive: true));

    test('todas las etiquetas de sincronización dicen «sincroniz…» y nunca afirman creación', () async {
      final cache = CacheLocal(directorio: () async => dir);
      await cache.guardar(respuestaSintetica(filas: 3));
      SharedPreferences.setMockInitialValues({
        'backend_url': 'https://127.0.0.1:9/x', 'app_key': 'k',
        claveConfirmado: DateTime.utc(2026, 11, 20, 23, 5).toIso8601String(),
      });
      final a = AppState(cache: cache);
      await a.init();
      final textos = <String>[descripcionEstado(a).$3];
      await a.cargarDatosLocales();
      textos.add(descripcionEstado(a).$3);
      for (var i = 0; i < 100 && a.sync.estado == EstadoConexion.inicial; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      textos.add(descripcionEstado(a).$3);                // sin conexión con datos guardados
      a.sync.ultimaOk = DateTime(2026, 11, 21, 10, 35, 12);
      a.sync.estado = EstadoConexion.enLinea;
      textos.add(descripcionEstado(a).$3);                // en línea
      a.sync.estado = EstadoConexion.sinConexion;
      textos.add(descripcionEstado(a).$3);                // sin conexión tras sincronizar
      a.sync.detener();

      for (final t in textos) {
        sinAfirmarCreacion(t);
        if (RegExp(r'\d{1,2}:\d{2}').hasMatch(t)) {
          expect(t, contains('sincroniz'), reason: 'una hora mostrada aquí debe decir que es de sincronización: «$t»');
        }
      }
      expect(textos[1], contains('última sincronización 20/11'));
      expect(textos[1], contains('sin confirmar'));
      expect(textos[3], 'En línea · sincronizado 10:35:12');
    });

    test('la caché migrada no convierte la hora de referencia ni la de sincronización en hora real', () async {
      final raw = respuestaSintetica(filas: 30);
      ((raw['filas'] as List)[0] as Map)['d'] = '2026-11-20 10:35:12';
      ((raw['filas'] as List)[1] as Map)
        ..['d'] = ''
        ..['b'] = true;
      final txt = jsonEncode(raw);
      SharedPreferences.setMockInitialValues({'cache_data': txt});
      final p = await SharedPreferences.getInstance();
      final cache = CacheLocal(directorio: () async => dir);
      expect(await cache.migrarSiHaceFalta(p), isTrue);
      final c = (await cache.leer())!;
      expect(jsonEncode(c.raw), txt, reason: 'ningún campo nuevo ni modificado');
      expect(c.data.filas[0].detectado, '2026-11-20 10:35:12');
      expect(c.data.filas[1].detectado, '');
      expect(c.data.filas[1].lineaBase, isTrue);
      expect(p.getString(claveConfirmado), isNull, reason: 'la migración no inventa una hora de sincronización');
      for (final s in c.data.filas) {
        expect(et.horaRealCreacion(s), kHoraRealNoVerificable);
      }
      expect(c.raw.toString().contains('verificad'), isFalse);
    });
  });

  test('revisión del código: ninguna etiqueta presenta una referencia como hora verificada', () {
    final archivos = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
    final hallazgos = <String>[];
    for (final f in archivos) {
      final lineas = f.readAsLinesSync();
      for (var i = 0; i < lineas.length; i++) {
        final l = lineas[i];
        if (l.trimLeft().startsWith('//')) continue; // comentarios: no se muestran al usuario
        for (final r in prohibidas) {
          if (r.hasMatch(l)) hallazgos.add('${f.path}:${i + 1}: $l');
        }
        // «HORA REAL …» solo puede existir en etiquetas_tiempo.dart (fuente única).
        if (!f.path.endsWith('etiquetas_tiempo.dart') && RegExp(r"'[^']*HORA REAL[^']*'").hasMatch(l)) {
          hallazgos.add('${f.path}:${i + 1}: literal «HORA REAL» fuera de etiquetas_tiempo.dart: $l');
        }
      }
    }
    expect(hallazgos, isEmpty, reason: hallazgos.join('\n'));
  });
}
