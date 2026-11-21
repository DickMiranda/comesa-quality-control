// Pruebas v1.5.1: arranque progresivo, migración de la caché y carga sin conexión.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comesa_qc/cache_local.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/state.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/widgets/estado_sync.dart';
import 'package:comesa_qc/widgets/pendientes_modal.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bench/datos_sinteticos.dart';

/// Preferencias reales de un teléfono con v1.5.0 (lo que NO se debe perder).
Map<String, Object> prefsV150({String? cache}) => {
      if (cache != null) 'cache_data': cache,
      'backend_url': 'https://127.0.0.1:9/macros/s/prueba/exec', // puerto cerrado → sin conexión
      'app_key': 'clave-de-prueba',
      'theme': 2,
      'ultimo_inspector': 'Dick Miranda',
      'pref_inspector': 'Dick Miranda',
      'pref_inicio': 1,
      'pref_modal': true,
      'push_activo': true,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // HTTP simulado (400): nunca sale a Internet
  late Directory dir;
  late CacheLocal cache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qc_cache_');
    cache = CacheLocal(directorio: () async => dir);
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('Migración de la caché (SharedPreferences → archivo)', () {
    test('migra sin perder datos, borra la copia antigua y conserva preferencias e inspector', () async {
      final txt = jsonSintetico(filas: 400);
      SharedPreferences.setMockInitialValues(prefsV150(cache: txt));
      final p = await SharedPreferences.getInstance();
      expect(await cache.migrarSiHaceFalta(p), isTrue);
      final f = File('${dir.path}/${CacheLocal.nombreArchivo}');
      expect(await f.readAsString(), txt, reason: 'contenido idéntico byte a byte');
      expect(p.getString(clavePrefsAntigua), isNull);
      expect(p.getString('ultimo_inspector'), 'Dick Miranda');
      expect(p.getString('pref_inspector'), 'Dick Miranda');
      expect(p.getInt('theme'), 2);
      expect(p.getInt('pref_inicio'), 1);
      expect(p.getString('app_key'), 'clave-de-prueba');
      expect(File('${f.path}.tmp').existsSync(), isFalse, reason: 'sin temporales');
      // Segunda vez: nada que migrar.
      expect(await cache.migrarSiHaceFalta(p), isFalse);
    });

    test('si el archivo no se puede escribir, la caché antigua se conserva intacta', () async {
      final txt = jsonSintetico(filas: 10);
      SharedPreferences.setMockInitialValues(prefsV150(cache: txt));
      final p = await SharedPreferences.getInstance();
      final roto = CacheLocal(directorio: () async => throw const FileSystemException('sin acceso'));
      expect(await roto.migrarSiHaceFalta(p), isFalse);
      expect(p.getString(clavePrefsAntigua), txt);
    });

    test('caché antigua dañada: se descarta (como en v1.5.0) sin tocar otras preferencias', () async {
      SharedPreferences.setMockInitialValues(prefsV150(cache: '{"filas": [cortado'));
      final p = await SharedPreferences.getInstance();
      expect(await cache.migrarSiHaceFalta(p), isFalse);
      expect(p.getString(clavePrefsAntigua), isNull);
      expect(File('${dir.path}/${CacheLocal.nombreArchivo}').existsSync(), isFalse);
      expect(p.getString('ultimo_inspector'), 'Dick Miranda');
    });

    test('si ya existe el archivo, no se sobrescribe con la copia antigua', () async {
      await cache.guardar(respuestaSintetica(filas: 5));
      SharedPreferences.setMockInitialValues(prefsV150(cache: jsonSintetico(filas: 3)));
      final p = await SharedPreferences.getInstance();
      await cache.migrarSiHaceFalta(p);
      expect((await cache.leer())!.data.filas.length, 5);
      expect(p.getString(clavePrefsAntigua), isNull);
    });
  });

  group('Lectura y escritura del archivo', () {
    test('la caché leída en el isolate equivale a construir los datos directamente', () async {
      final raw = respuestaSintetica(filas: 500);
      await cache.guardar(raw);
      final c = (await cache.leer())!;
      final directo = SheetData.fromJson(jsonDecode(jsonEncode(raw)) as Map<String, dynamic>);
      expect(c.data.filas.length, 500);
      for (final e in EstadoQC.values) {
        expect(c.data.contar(e), directo.contar(e), reason: '$e');
      }
      expect(c.raw['datosVersion'], 'm1.v1', reason: 'permite la consulta incremental');
      expect(c.data.filas.map((s) => s.categoria).toList(), directo.filas.map((s) => s.categoria).toList());
    });

    test('archivo dañado o vacío → null (se descarga de nuevo)', () async {
      final f = File('${dir.path}/${CacheLocal.nombreArchivo}');
      await f.writeAsString('{"filas": [');
      expect(await cache.leer(), isNull);
      await f.writeAsString('');
      expect(await cache.leer(), isNull);
    });

    test('el texto de búsqueda se calcula al buscar y da el mismo resultado', () {
      final d = SheetData.fromJson(respuestaSintetica(filas: 50));
      final s = d.filas[9];
      expect(s.textoBusqueda, normalizar(s.v.join(' ')));
      expect(Filtro(texto: 'rechupe mazarota').aplicar(d).map((x) => x.id), contains(s.id));
    });
  });

  group('Arranque progresivo y sin conexión', () {
    test('init no lee la caché; después se carga, se rotula «sin confirmar» y sigue sin conexión', () async {
      await cache.guardar(respuestaSintetica(filas: 320));
      SharedPreferences.setMockInitialValues(prefsV150());
      final a = AppState(cache: cache);
      await a.init();
      expect(a.data, isNull, reason: 'la primera pantalla no espera la caché');
      expect(a.cargandoCache, isTrue);
      expect(a.ultimoInspector, 'Dick Miranda');
      expect(a.prefs.inspectorActivo, 'Dick Miranda');
      expect(a.themeMode.index, 2);

      await a.cargarDatosLocales();
      expect(a.data!.filas.length, 320);
      expect(a.desdeCache, isTrue);
      expect(a.datosSinConfirmar, isTrue);

      // Espera el primer resultado del servidor (aquí: HTTP 400 simulado → sin conexión).
      for (var i = 0; i < 100 && a.sync.estado == EstadoConexion.inicial; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(a.sync.estado, EstadoConexion.sinConexion);
      expect(a.sync.ultimaOk, isNull);
      expect(a.data!.filas.length, 320, reason: 'se conservan los últimos datos');
      expect(a.datosSinConfirmar, isTrue);
      final (_, _, texto) = descripcionEstado(a);
      expect(texto, contains('sin confirmar'));
      expect(texto, contains('Sin conexión'));
      a.sync.detener();
    });

    test('la carga de datos locales es idempotente (primera pantalla + respaldo de 3 s)', () async {
      await cache.guardar(respuestaSintetica(filas: 20));
      SharedPreferences.setMockInitialValues(prefsV150());
      final a = AppState(cache: cache);
      await a.init();
      await Future.wait([a.cargarDatosLocales(), a.cargarDatosLocales()]);
      await a.cargarDatosLocales();
      expect(a.data!.filas.length, 20);
      expect(a.cargandoCache, isFalse);
      a.sync.detener();
    });

    test('sin conexión y sin datos guardados: nunca se informa «cero pendientes»', () {
      final vacio = SheetData.fromJson(respuestaSintetica(filas: 0));
      expect(modoResumen(data: null, confirmadoConServidor: false, sincronizando: false), ModoResumen.sinDatos);
      expect(modoResumen(data: vacio, confirmadoConServidor: false, sincronizando: false),
          ModoResumen.sinPendientesNoConfirmado);
      expect(modoResumen(data: vacio, confirmadoConServidor: true, sincronizando: false),
          ModoResumen.sinPendientesConfirmado);
    });

    test('la hora de los datos guardados se muestra; sin registro se dice explícitamente', () {
      expect(fechaHoraDatos(DateTime(2026, 11, 20, 18, 5)), '20/11 18:05');
      expect(fechaHoraDatos(null), 'fecha no registrada');
    });
  });

  group('SyncEngine v1.5.1', () {
    test('no consulta hasta que la caché está lista; confirma solo después de aplicar los datos', () {
      fakeAsync((fa) {
        final cacheLista = Completer<void>();
        final aplicado = Completer<void>();
        final bases = <String?>[];
        late SyncEngine s;
        s = SyncEngine(
          listo: () => cacheLista.future,
          consultar: (b) async {
            bases.add(b);
            return {'ok': true, 'datosVersion': 'v2', 'filas': <Map<String, dynamic>>[]};
          },
          alAplicar: (_, __) => aplicado.future,
        );
        s.raw = {'datosVersion': 'v1', 'filas': <Map<String, dynamic>>[]};
        s.iniciar();
        fa.flushMicrotasks();
        expect(bases, isEmpty, reason: 'espera la caché');
        cacheLista.complete();
        fa.flushMicrotasks();
        expect(bases, ['v1'], reason: 'primera consulta incremental con la versión de la caché');
        expect(s.ultimaOk, isNull, reason: 'datos aún no aplicados → no se marcan como confirmados');
        expect(s.estado, EstadoConexion.inicial);
        aplicado.complete();
        fa.flushMicrotasks();
        expect(s.ultimaOk, isNotNull);
        expect(s.estado, EstadoConexion.enLinea);
        s.detener();
      });
    });

    test('si aplicar los datos falla, no se marcan como confirmados', () {
      fakeAsync((fa) {
        final s = SyncEngine(
          consultar: (b) async => {'ok': true, 'datosVersion': 'v2', 'filas': <Map<String, dynamic>>[]},
          alAplicar: (_, __) async => throw const FormatException('datos inválidos'),
        );
        s.iniciar();
        fa.flushMicrotasks();
        expect(s.ultimaOk, isNull);
        expect(s.estado, EstadoConexion.sinConexion);
        expect(s.raw, isNull, reason: 'no se adopta una versión que no se pudo aplicar');
        s.detener();
      });
    });
  });
}
