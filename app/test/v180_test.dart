// Pruebas v1.8: cola de evidencias (envío después del registro, reintentos, sin duplicados, sin mezclar
// tipos), compresión (escala de calidad), legibilidad de textos en el tema claro y la API de evidencias.
import 'dart:convert';
import 'dart:io';

import 'package:comesa_qc/evidencias.dart';
import 'package:comesa_qc/evidencias_segundo_plano.dart';
import 'package:comesa_qc/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cola con almacenamiento en memoria y un «backend» simulado.
class Banco {
  final archivos = <String, List<int>>{};
  String? estado;
  final llamadas = <Map<String, dynamic>>[];
  final respuestas = <Object>[]; // Map (respuesta) o Exception (sin respuesta)
  final enTelegram = <String>{}; // operación|tipo que «Telegram» ya recibió
  DateTime reloj = DateTime(2026, 11, 26, 10);

  ColaEvidencias cola() => ColaEvidencias(
        subir: (l, fotos) async {
          llamadas.add({'idOperacion': l.idOperacion, 'tipo': l.tipo, 'id': l.idRegistro, 'fotos': fotos, 'subidoPor': l.subidoPor});
          // Backend simulado: como el real, nunca reenvía a Telegram una operación + tipo ya recibida.
          final k = '${l.idOperacion}|${l.tipo}';
          final Object r;
          if (respuestas.isNotEmpty) {
            r = respuestas.removeAt(0);
          } else if (enTelegram.contains(k)) {
            r = {'ok': true, 'duplicado': true};
          } else {
            enTelegram.add(k);
            r = {'ok': true, 'duplicado': false};
          }
          if (r is Exception) throw r;
          return Map<String, dynamic>.from(r as Map);
        },
        leer: (r) async => archivos[r] ?? (throw Exception('no existe $r')),
        borrar: (r) async => archivos.remove(r),
        guardarEstado: (j) async => estado = j,
        cargarEstado: () async => estado,
        reloj: () => reloj,
      );

  LoteEvidencia lote(String op, String tipo, int n) {
    final rutas = [for (var i = 1; i <= n; i++) '/evid/${op}_${tipo}_$i.jpg'];
    for (final r in rutas) {
      archivos[r] = [0xFF, 0xD8, 0xFF, 0xE0, ...utf8.encode(r)];
    }
    return LoteEvidencia(idOperacion: op, idRegistro: 'R-$op', tipo: tipo, codigo: '102-45', ot: '0199-2026', rutas: rutas, subidoPor: 'Paul Perez');
  }
}

void main() {
  group('Cola de evidencias', () {
    test('Envía después de registrar, en un lote por tipo, y borra las fotos del teléfono solo al confirmarse', () async {
      final b = Banco();
      final c = b.cola();
      await c.encolar(b.lote('op1', tipoLiberacion, 3));
      await c.encolar(b.lote('op1', tipoObservacion, 2));
      expect(c.pendientes, 2);
      expect(c.fotosPendientes, 5);
      final n = await c.procesar();
      expect(n, 2);
      // v1.8.4: los dos lotes viajan en paralelo (el orden de llegada puede variar).
      expect(b.llamadas.map((x) => x['tipo']).toSet(), {tipoLiberacion, tipoObservacion}, reason: 'cada tipo viaja por separado');
      final lib = b.llamadas.firstWhere((x) => x['tipo'] == tipoLiberacion);
      expect((lib['fotos'] as List).length, 3);
      expect(base64Decode((lib["fotos"] as List).first as String).sublist(0, 3), [0xFF, 0xD8, 0xFF]);
      expect(b.llamadas.every((x) => x['idOperacion'] == 'op1' && x['id'] == 'R-op1'), isTrue);
      expect(b.archivos, isEmpty, reason: 'enviadas → se liberan del teléfono');
      expect(c.lotes.every((l) => l.estado == 'ENVIADO'), isTrue);
    });

    test('No duplica: el mismo lote (operación + tipo) no se encola dos veces y un enviado no se reenvía', () async {
      final b = Banco();
      final c = b.cola();
      await c.encolar(b.lote('op2', tipoLiberacion, 1));
      await c.encolar(b.lote('op2', tipoLiberacion, 1));
      expect(c.lotes.length, 1);
      await c.procesar();
      await c.procesar(forzar: true);
      expect(b.llamadas.length, 1);
    });

    test('«duplicado» del backend cuenta como enviado (ya estaba en Telegram)', () async {
      final b = Banco()..respuestas.add({'ok': true, 'duplicado': true});
      final c = b.cola();
      await c.encolar(b.lote('op3', tipoObservacion, 2));
      await c.procesar();
      expect(c.lotes.single.estado, 'ENVIADO');
      expect(c.lotes.single.ultimoError, contains('sin duplicar'));
    });

    test('Sin conexión o Telegram caído → sigue PENDIENTE con espera creciente; luego se envía', () async {
      final b = Banco()
        ..respuestas.addAll([Exception('SocketException: sin red'), {'ok': false, 'code': 'TELEGRAM_ERROR', 'message': 'Telegram no aceptó'}]);
      final c = b.cola();
      await c.encolar(b.lote('op4', tipoLiberacion, 2));
      await c.procesar();
      LoteEvidencia l() => c.lotes.single;
      expect(l().estado, 'PENDIENTE');
      expect(l().etiqueta, 'PENDIENTE');
      expect(l().intentos, 1);
      expect(l().proximoIntento, b.reloj.add(const Duration(minutes: 1)));
      expect(b.archivos.length, 2, reason: 'las fotos no se borran sin confirmación');
      await c.procesar();
      expect(b.llamadas.length, 1, reason: 'respeta la espera');
      b.reloj = b.reloj.add(const Duration(minutes: 1));
      await c.procesar();
      expect(l().intentos, 2);
      expect(l().proximoIntento, b.reloj.add(const Duration(minutes: 2)));
      b.reloj = b.reloj.add(const Duration(minutes: 2));
      await c.procesar();
      expect(l().estado, 'ENVIADO');
      expect(l().etiqueta, 'ENVIADA');
      expect(b.llamadas.length, 3);
    });

    test('Medición: segundos desde GUARDAR hasta el inicio del envío y hasta la confirmación', () async {
      final b = Banco();
      final c = b.cola();
      final l0 = b.lote('m1', tipoObservacion, 1);
      final guardado = b.reloj;
      await c.encolar(LoteEvidencia(idOperacion: l0.idOperacion, idRegistro: l0.idRegistro, tipo: l0.tipo, codigo: l0.codigo, ot: l0.ot,
          rutas: l0.rutas, subidoPor: l0.subidoPor, creado: guardado));
      b.reloj = guardado.add(const Duration(milliseconds: 300));
      await c.procesar(forzar: true);
      final l = c.lotes.single;
      expect(l.segundosHastaInicio, closeTo(0.3, 0.001));
      expect(l.segundosHastaConfirmacion, closeTo(0.3, 0.001));
      expect(kReservaCaduca, const Duration(seconds: 75));
    });

    test('Espera máxima de 30 minutos', () {
      final c = Banco().cola();
      expect([1, 2, 3, 4, 5, 6, 9].map((i) => c.esperaTrasIntento(i).inMinutes), [1, 2, 4, 8, 16, 30, 30]);
    });

    test('Error definitivo (TIPO_NO_CORRESPONDE) → ERROR visible; reintentar a mano o descartar', () async {
      final b = Banco()..respuestas.add({'ok': false, 'code': 'TIPO_NO_CORRESPONDE', 'message': 'La operación no tiene cantidad observada'});
      final c = b.cola();
      await c.encolar(b.lote('op5', tipoObservacion, 1));
      await c.procesar();
      expect(c.lotes.single.estado, 'ERROR');
      expect(c.conError, 1);
      await c.procesar(forzar: true);
      expect(b.llamadas.length, 1, reason: 'un ERROR no se reintenta solo');
      await c.reintentar(c.lotes.single.id);
      expect(c.lotes.single.estado, 'ENVIADO');
      await c.encolar(b.lote('op6', tipoLiberacion, 2));
      await c.descartar('op6|$tipoLiberacion');
      expect(c.lotes.where((l) => l.idOperacion == 'op6'), isEmpty);
      expect(b.archivos.keys.where((k) => k.contains('op6')), isEmpty);
    });

    test('La cola sobrevive al cierre de la app (estado persistente) y limpia enviados de más de 7 días', () async {
      final b = Banco();
      final c1 = b.cola();
      await c1.encolar(b.lote('op7', tipoLiberacion, 1));
      final c2 = b.cola();
      await c2.cargar();
      expect(c2.pendientes, 1);
      await c2.procesar();
      b.reloj = b.reloj.add(const Duration(days: 8));
      final c3 = b.cola();
      await c3.cargar();
      expect(c3.lotes, isEmpty);
    });
  });

  group('v1.8.2 · Responsable de las fotos y envío sin confirmaciones', () {
    test('El inspector que adjunta las fotos viaja con el lote y sobrevive al cierre de la app', () async {
      final b = Banco();
      final c1 = b.cola();
      await c1.encolar(b.lote('op9', tipoObservacion, 2));
      final c2 = b.cola();
      await c2.cargar();
      expect(c2.lotes.single.subidoPor, 'Paul Perez');
      await c2.procesar();
      expect(b.llamadas.single['subidoPor'], 'Paul Perez');
      expect(LoteEvidencia.fromJson({'idOperacion': 'x', 'idRegistro': 'y', 'tipo': tipoLiberacion}).subidoPor, '',
          reason: 'lotes guardados por v1.8.0 siguen funcionando');
    });

    test('Tras guardar, las fotos se encolan y se envían en segundo plano sin una segunda confirmación', () {
      final src = File('lib/screens/liberar.dart').readAsStringSync();
      final i = src.indexOf('Future<int> _encolarFotos(');
      final cuerpo = src.substring(i, src.indexOf('Future<void> _alerta(', i));
      expect(cuerpo.contains('showDialog'), isFalse, reason: 'sin diálogo para subir fotos');
      expect(cuerpo.contains('colaEvidencias.procesar(forzar: true)'), isTrue, reason: 'subida inmediata en segundo plano');
      expect(cuerpo.contains('subidoPor: appState.prefs.inspectorActivo ?? _inspector'), isTrue);
      expect(src.contains('VERIFICANDO Y GUARDANDO'), isFalse);
      // v1.8.2 · Un solo toque: sin «Confirmar registro» y las fotos se encolan ANTES de recargar la lista.
      expect(src.contains('Confirmar registro'), isFalse);
      expect(src.contains('confirmar: () async => mounted'), isTrue);
      final iCola = src.indexOf('nFotos = await _encolarFotos(esc.idOperacion)'), iRec = src.indexOf('unawaited(appState.sync.sincronizar(nueva: true))');
      expect(iCola > 0 && iRec > iCola, isTrue, reason: 'la cola arranca antes de la recarga completa');
      for (final d in ['registrada', 'registradaConAlerta', 'recuperada']) {
        expect(src.contains('r.desenlace == DesenlaceLiberacion.$d'), isTrue);
      }
      // No queda ningún otro diálogo de confirmación en las pantallas de registro.
      for (final f in Directory('lib/screens').listSync().whereType<File>()) {
        expect(f.readAsStringSync().contains("Text('Confirmar registro')"), isFalse, reason: f.path);
      }
    });
  });

  group('v1.8.2 · Segundo plano (WorkManager): app minimizada o cerrada, sin duplicados', () {
    test('Mientras se envía el lote queda ENVIANDO (visible); «ENVIADA» solo con la confirmación del backend', () async {
      final b = Banco();
      final c = b.cola();
      await c.encolar(b.lote('s1', tipoObservacion, 2));
      String? durante;
      final c2 = ColaEvidencias(
        subir: (l, f) async {
          final otro = b.cola();
          await otro.cargar();
          durante = otro.lotes.single.etiqueta;
          return {'ok': false, 'code': 'TELEGRAM_ERROR', 'message': 'sin confirmación'};
        },
        leer: (r) async => b.archivos[r]!, borrar: (r) async => b.archivos.remove(r),
        guardarEstado: (j) async => b.estado = j, cargarEstado: () async => b.estado, reloj: () => b.reloj);
      await c2.procesar();
      expect(durante, 'ENVIANDO', reason: 'otro ejecutor ve la reserva mientras dura el envío');
      await c2.cargar();
      expect(c2.lotes.single.etiqueta, 'PENDIENTE', reason: 'sin confirmación de Telegram no se marca enviada');
      expect(b.archivos.length, 2);
    });

    test('App cerrada a mitad del envío → la tarea de fondo lo retoma tras 3 min y el backend evita el duplicado', () async {
      final b = Banco();
      final app = b.cola();
      await app.encolar(b.lote('s2', tipoObservacion, 3));
      // La app reserva el lote y muere antes de terminar (proceso cerrado por Android o por el usuario).
      final reservado = (jsonDecode(b.estado!) as List).cast<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      reservado.first['estado'] = 'ENVIANDO';
      reservado.first['enviandoDesde'] = b.reloj.toIso8601String();
      reservado.first['actualizado'] = b.reloj.millisecondsSinceEpoch + 1;
      b.estado = jsonEncode(reservado);
      // Tarea de fondo antes de 3 min: no envía (la reserva puede seguir viva) y pide a Android reintentar.
      final fondo1 = await ejecutarSubidaSegundoPlano(cola: b.cola(), avisar: (_) async {});
      expect(fondo1, isFalse);
      expect(b.llamadas, isEmpty);
      // Pasada la caducidad (75 s) la reserva se considera abandonada: se envía. El backend ya tenía las fotos → «duplicado».
      b.reloj = b.reloj.add(const Duration(minutes: 4));
      b.respuestas.add({'ok': true, 'duplicado': true});
      final avisos = <LoteEvidencia>[];
      final fondo2 = await ejecutarSubidaSegundoPlano(cola: b.cola(), avisar: (l) async => avisos.addAll(l));
      expect(fondo2, isTrue, reason: 'nada pendiente → la tarea termina');
      expect(b.llamadas.length, 1);
      final fin = b.cola();
      await fin.cargar();
      expect(fin.lotes.single.etiqueta, 'ENVIADA');
      expect(fin.lotes.single.ultimoError, contains('sin duplicar'));
      expect(avisos.single.codigo, '102-45');
      expect(b.archivos, isEmpty);
    });

    test('App abierta y tarea de fondo a la vez → un solo envío (reserva compartida)', () async {
      final b = Banco();
      final app = b.cola(), fondo = b.cola();
      await app.encolar(b.lote('s3', tipoLiberacion, 1));
      await Future.wait([app.procesar(forzar: true), fondo.procesar(forzar: true)]);
      expect(b.enTelegram.length, 1, reason: 'Telegram recibe el lote una sola vez (reserva compartida + backend idempotente)');
      expect(b.llamadas.length, lessThanOrEqualTo(2));
      final fin = b.cola();
      await fin.cargar();
      expect(fin.lotes.single.etiqueta, 'ENVIADA');
    });

    test('Minimizada o cerrada sin conexión → la tarea de fondo devuelve «reintentar» y luego envía', () async {
      final b = Banco()..respuestas.add(Exception('SocketException: sin red'));
      await b.cola().encolar(b.lote('s4', tipoObservacion, 2));
      expect(await ejecutarSubidaSegundoPlano(cola: b.cola(), avisar: (_) async {}), isFalse);
      expect(await ejecutarSubidaSegundoPlano(cola: b.cola(), avisar: (_) async {}), isTrue);
      expect(b.llamadas.length, 2);
      expect(b.llamadas.last['tipo'], tipoObservacion);
      expect(b.llamadas.last['id'], 'R-s4', reason: 'la asociación con el registro se conserva');
    });

    test('Lo hecho por la app y por la tarea de fondo nunca se pisa (fusión por lote)', () async {
      final b = Banco();
      final app = b.cola();
      await app.encolar(b.lote('s5', tipoLiberacion, 1));
      await app.encolar(b.lote('s6', tipoObservacion, 1));
      final fondo = b.cola();
      await fondo.procesar(forzar: true);          // la tarea envía s5 y s6
      await app.encolar(b.lote('s7', tipoObservacion, 1)); // la app, con su copia vieja en memoria, agrega s7
      final fin = b.cola();
      await fin.cargar();
      expect(fin.lotes.map((l) => '${l.idOperacion}:${l.etiqueta}').toList(), ['s5:ENVIADA', 's6:ENVIADA', 's7:PENDIENTE']);
    });

    test('Android: tarea registrada con condición de red y reintentos exponenciales', () {
      final src = File('lib/evidencias_segundo_plano.dart').readAsStringSync();
      expect(src.contains("@pragma('vm:entry-point')"), isTrue);
      expect(src.contains('NetworkType.connected'), isTrue);
      expect(src.contains('BackoffPolicy.exponential'), isTrue);
      expect(src.contains('registerPeriodicTask'), isTrue);
      expect(File('lib/screens/liberar.dart').readAsStringSync().contains('PlanificadorEvidencias.programar(lote.id)'), isTrue);
    });
  });

  group('Compresión de fotografías', () {
    test('Calidad decreciente hasta ~1 MB, sin bajar de 60', () {
      expect(siguienteCalidad(600 * 1024, 88), isNull);
      expect(siguienteCalidad(800 * 1024, 88), isNull, reason: 'margen del 15 %');
      expect(siguienteCalidad(2 * 1024 * 1024, 88), 82);
      expect(siguienteCalidad(2 * 1024 * 1024, 64), 60);
      expect(siguienteCalidad(5 * 1024 * 1024, 60), isNull, reason: 'no se destruye el detalle');
      expect(kLadoMayorFoto, 1600);
      expect(kMaxFotosRegistro, 5);
    });
    test('Solo JPG', () {
      expect(esJpeg([0xFF, 0xD8, 0xFF, 0xE1]), isTrue);
      expect(esJpeg([0x89, 0x50, 0x4E, 0x47]), isFalse);
    });
  });

  group('Legibilidad (tema claro y oscuro)', () {
    double contraste(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
      return (hi + .05) / (lo + .05);
    }

    test('sobre(): texto oscuro en fondos claros (ámbar, celeste) y blanco en oscuros', () {
      expect(sobre(ambar), isNot(Colors.white));
      expect(sobre(Colors.lightBlue), isNot(Colors.white));
      expect(sobre(azulComesa), Colors.white);
      expect(sobre(rojo), Colors.white);
      for (final c in [ambar, verdeComesa, rojo, azulComesa, Colors.blueGrey, Colors.deepOrange, const Color(0xFF0277BD), Colors.lightBlue]) {
        expect(contraste(sobre(c), c), greaterThanOrEqualTo(3.0), reason: 'contraste sobre $c');
      }
    });

    test('Barra superior y botones: texto blanco legible en los 4 temas (claro y oscuro)', () {
      for (final tema in paletas.keys) {
        for (final b in Brightness.values) {
          final t = buildTheme(b, tema: tema);
          expect(contraste(Colors.white, t.appBarTheme.backgroundColor!), greaterThanOrEqualTo(4.5), reason: '$tema $b AppBar');
          final fb = t.filledButtonTheme.style!.backgroundColor!.resolve({})!;
          expect(contraste(Colors.white, fb), greaterThanOrEqualTo(3.0), reason: '$tema $b botón');
          expect(contraste(t.colorScheme.onSurface, t.colorScheme.surface), greaterThanOrEqualTo(4.5), reason: '$tema $b texto');
        }
      }
    });
  });
}
