// Pruebas v1.9.0: liberaciones asíncronas (cola persistente, idempotencia, reintentos, dos ejecutores),
// sincronización que no se une a una consulta vieja, huellas del teléfono y fila confirmada.
import 'dart:async';
import 'dart:convert';

import 'package:comesa_qc/api.dart' show ApiException;
import 'package:comesa_qc/cola_liberaciones.dart';
import 'package:comesa_qc/evidencias.dart';
import 'package:comesa_qc/liberaciones_servicio.dart';
import 'package:comesa_qc/sync.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// Servidor simulado con la MISMA regla de idempotencia que el backend (idOperacion ya registrado → duplicado).
class ServidorSimulado {
  final Map<String, Map<String, dynamic>> registradas = {};
  int escrituras = 0, llamadas = 0;
  /// Comportamiento de la próxima llamada: 'ok', 'red' (excepción sin respuesta), 'red_despues' (escribe y se corta),
  /// 'rechazo', 'ocupado', 'interrumpida', 'http500'.
  final List<String> guion = [];
  Duration demora = Duration.zero;

  Future<Map<String, dynamic>> enviar(Map<String, dynamic> cuerpo) async {
    llamadas++;
    if (demora > Duration.zero) await Future<void>.delayed(demora);
    final modo = guion.isEmpty ? 'ok' : guion.removeAt(0);
    final id = '${cuerpo['idOperacion']}';
    if (modo == 'red') throw TimeoutException('sin señal');
    if (modo == 'http500') throw ApiException('HTTP_500', 'El servidor respondió 500.');
    if (modo == 'ocupado') return {'ok': false, 'code': 'OCUPADO', 'message': 'El servidor está ocupado'};
    if (modo == 'rechazo') return {'ok': false, 'code': 'SOLICITUD_MODIFICADA', 'message': 'PCP modificó esta solicitud'};
    if (modo == 'interrumpida') return {'ok': false, 'code': 'ESCRITURA_PARCIAL', 'message': 'quedó incompleta'};
    if (registradas.containsKey(id)) {
      return {'ok': true, 'duplicado': true, 'escrita': true, 'idOperacion': id, 'estado': 'Liberado', 'filaApp': registradas[id]};
    }
    escrituras++;
    final fila = {'id': cuerpo['id'], 'k': cuerpo['id'], 'fila': cuerpo['fila'], 'h': 'nuevo$escrituras', 'v': ['x']};
    registradas[id] = fila;
    if (modo == 'red_despues') throw TimeoutException('se cortó DESPUÉS de escribir');
    return {'ok': true, 'idOperacion': id, 'estado': 'Liberado', 'filaApp': fila};
  }
}

class Almacen {
  String? json;
}

/// v1.9.1 · Esta suite simula un backend 1.9.0 (idempotente): el reintento automático es seguro. La cola ya no lo supone
/// por defecto (sin saber la versión del backend no reenvía a ciegas); las pruebas con 1.8.3 están en v191_test.dart.
ColaLiberaciones nuevaCola(ServidorSimulado srv, Almacen alm, {DateTime Function()? reloj}) => ColaLiberaciones(
      enviar: srv.enviar,
      guardarEstado: (j) async => alm.json = j,
      cargarEstado: () async => alm.json,
      reloj: reloj,
    )..backendIdempotente = (() async => true);

OperacionLiberacion op(String reg, {String? id, List<String> fotos = const []}) => OperacionLiberacion(
      idOperacion: id ?? uuidV4(),
      idRegistro: reg,
      huella: 'hu',
      fila: 10,
      cuerpo: {'action': 'liberar', 'id': reg, 'fila': 10, 'cantLiberada': 1, 'cantObservada': 0},
      codigo: 'C-$reg',
      ot: 'OT-$reg',
      fotosLib: fotos,
    );

void main() {
  group('UUID de operación', () {
    test('formato v4 aceptado por el backend y sin repetidos', () {
      final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      final ids = {for (var i = 0; i < 5000; i++) uuidV4()};
      expect(ids.length, 5000);
      expect(ids.every(re.hasMatch), isTrue);
    });
  });

  group('Clasificación de respuestas', () {
    test('confirmada / alerta / interrumpida / rechazo / reintento', () {
      expect(clasificarRespuesta({'ok': true}), ResultadoEnvio.confirmada);
      expect(clasificarRespuesta({'ok': true, 'duplicado': true}), ResultadoEnvio.confirmada);
      expect(clasificarRespuesta({'ok': false, 'code': 'MODIFICADA_DURANTE_ESCRITURA', 'escrita': true}), ResultadoEnvio.confirmadaConAlerta);
      expect(clasificarRespuesta({'ok': false, 'code': 'ESCRITURA_PARCIAL'}), ResultadoEnvio.interrumpida);
      expect(clasificarRespuesta({'ok': false, 'code': 'OPERACION_INTERRUMPIDA_PENDIENTE'}), ResultadoEnvio.interrumpida);
      expect(clasificarRespuesta({'ok': false, 'code': 'SOLICITUD_MODIFICADA'}), ResultadoEnvio.rechazada);
      expect(clasificarRespuesta({'ok': false, 'code': 'CONFLICTO'}), ResultadoEnvio.rechazada);
      expect(clasificarRespuesta({'ok': false, 'code': 'OCUPADO'}), ResultadoEnvio.reintentar);
      expect(clasificarRespuesta(null), ResultadoEnvio.reintentar);
    });
  });

  group('Cola de liberaciones', () {
    test('liberación individual: guardada ANTES de enviar, confirmada solo con la respuesta, fila devuelta', () async {
      final srv = ServidorSimulado(), alm = Almacen();
      final c = nuevaCola(srv, alm);
      final confirmadas = <OperacionLiberacion>[];
      c.alConfirmar = (o) async => confirmadas.add(o);
      final o = op('R1');
      expect(await c.encolar(o), isTrue);
      expect(alm.json, contains(o.idOperacion), reason: 'persistida antes del envío');
      expect(c.enCursoPara('R1'), isNotNull, reason: 'en envío: la pieza sale de Pendientes');
      expect(srv.escrituras, 0, reason: 'nada se marca como liberado antes de enviar');
      await c.procesar();
      expect(srv.escrituras, 1);
      expect(c.enCursoPara('R1'), isNull);
      expect(confirmadas.single.estado, EstadoOp.confirmada);
      expect(confirmadas.single.filaApp?['h'], 'nuevo1');
    });

    test('doble toque: la misma solicitud no se encola dos veces mientras está en envío', () async {
      final srv = ServidorSimulado(), alm = Almacen();
      final c = nuevaCola(srv, alm);
      expect(await c.encolar(op('R1')), isTrue);
      expect(await c.encolar(op('R1')), isFalse);
      await c.procesar();
      expect(srv.escrituras, 1);
    });

    test('mismo ID enviado dos veces (reintento): el servidor NO escribe dos veces', () async {
      final srv = ServidorSimulado(), alm = Almacen();
      final c = nuevaCola(srv, alm);
      final o = op('R1');
      await c.encolar(o);
      await c.procesar();
      await c.encolar(op('R1', id: o.idOperacion)); // mismo ID: no se duplica en la cola
      expect(c.operaciones.where((x) => x.idOperacion == o.idOperacion).length, 1);
      expect(await srv.enviar({...o.cuerpo, 'idOperacion': o.idOperacion}), containsPair('duplicado', true));
      expect(srv.escrituras, 1);
    });

    test('liberaciones consecutivas (10 piezas): todas confirmadas, sin duplicados, sin bloquear', () async {
      final srv = ServidorSimulado()..demora = const Duration(milliseconds: 20);
      final alm = Almacen();
      final c = nuevaCola(srv, alm);
      final sw = Stopwatch()..start();
      for (var i = 0; i < 10; i++) {
        expect(await c.encolar(op('R$i')), isTrue);
      }
      final tGuardar = sw.elapsedMilliseconds;
      await c.procesar();
      expect(srv.escrituras, 10);
      expect(c.operaciones.every((o) => o.estado == EstadoOp.confirmada), isTrue);
      // ignore: avoid_print
      print('MEDICION|v190|guardar 10 liberaciones en el teléfono: $tGuardar ms · confirmar 10 (servidor simulado 20 ms): ${sw.elapsedMilliseconds} ms');
    });

    test('pérdida de conexión: queda PENDIENTE y se reintenta sola con espera creciente', () async {
      var ahora = DateTime(2026, 12, 21, 10);
      final srv = ServidorSimulado()..guion.addAll(['red', 'red']);
      final alm = Almacen();
      final c = nuevaCola(srv, alm, reloj: () => ahora);
      await c.encolar(op('R1'));
      await c.procesar();
      final o = c.operaciones.single;
      expect(o.estado, EstadoOp.pendiente);
      expect(o.proximoIntento, ahora.add(const Duration(seconds: 5)));
      await c.procesar(); // antes de la espera: no reintenta
      expect(srv.llamadas, 1);
      ahora = ahora.add(const Duration(seconds: 6));
      await c.procesar();
      expect(srv.llamadas, 2);
      expect(c.operaciones.single.proximoIntento, ahora.add(const Duration(seconds: 10)));
      ahora = ahora.add(const Duration(seconds: 11));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(srv.escrituras, 1);
    });

    test('corte DESPUÉS de escribir: el reintento recibe «duplicado» (una sola escritura)', () async {
      var ahora = DateTime(2026, 12, 21, 10);
      final srv = ServidorSimulado()..guion.add('red_despues');
      final alm = Almacen();
      final c = nuevaCola(srv, alm, reloj: () => ahora);
      await c.encolar(op('R1'));
      await c.procesar();
      expect(srv.escrituras, 1);
      expect(c.operaciones.single.estado, EstadoOp.pendiente, reason: 'sin respuesta: no se da por confirmada');
      ahora = ahora.add(const Duration(seconds: 6));
      await c.procesar();
      final o = c.operaciones.single;
      expect(o.estado, EstadoOp.confirmada);
      expect(o.duplicado, isTrue);
      expect(srv.escrituras, 1, reason: 'el reintento no escribió otra vez');
    });

    test('HTTP 500 y servidor ocupado → reintento; rechazo de PCP → RECHAZADA y aviso (sin reintento automático)', () async {
      var ahora = DateTime(2026, 12, 21, 10);
      final srv = ServidorSimulado()..guion.addAll(['http500', 'ocupado', 'rechazo']);
      final alm = Almacen();
      final c = nuevaCola(srv, alm, reloj: () => ahora);
      final fallidas = <OperacionLiberacion>[];
      c.alFallar = fallidas.add;
      await c.encolar(op('R1'));
      for (var i = 0; i < 3; i++) {
        await c.procesar();
        ahora = ahora.add(const Duration(minutes: 3));
      }
      final o = c.operaciones.single;
      expect(o.estado, EstadoOp.rechazada);
      expect(o.mensaje, contains('PCP'));
      expect(fallidas.length, 1);
      await c.procesar();
      expect(srv.llamadas, 3, reason: 'un rechazo nunca se reintenta solo');
      expect(c.enCursoPara('R1'), isNull, reason: 'vuelve a Pendientes');
      expect(c.rechazadaPara('R1'), isNotNull);
    });

    test('backend anterior a 1.9.0: sin respuesta → PENDIENTE DE CONFIRMACIÓN (no «No registrada», no se reenvía a ciegas)', () async {
      final srv = ServidorSimulado()..guion.add('red_despues');
      final c = nuevaCola(srv, Almacen())..backendIdempotente = (() async => false);
      await c.encolar(op('R1'));
      await c.procesar();
      final o = c.operaciones.single;
      expect(o.estado, EstadoOp.confirmando);
      expect(o.estado, isNot(EstadoOp.rechazada));
      expect(o.descartable, isFalse);
      await c.procesar(forzar: true);
      expect(srv.llamadas, 1, reason: 'no se reenvía automáticamente sin poder verificar el HISTORIAL');
    });

    test('escritura interrumpida → INTERRUMPIDA (requiere decisión del inspector)', () async {
      final srv = ServidorSimulado()..guion.add('interrumpida');
      final c = nuevaCola(srv, Almacen());
      await c.encolar(op('R1'));
      await c.procesar();
      expect(c.interrumpidaPara('R1')?.estado, EstadoOp.interrumpida);
    });

    test('app cerrada a mitad del envío: la tarea de fondo retoma la reserva caducada (sin duplicar)', () async {
      var ahora = DateTime(2026, 12, 21, 10);
      final srv = ServidorSimulado();
      final alm = Almacen();
      final app = nuevaCola(srv, alm, reloj: () => ahora);
      final o = op('R1');
      await app.encolar(o);
      // Simula la app que reservó (ENVIANDO) y murió antes de recibir respuesta.
      final j = (jsonDecode(alm.json!) as List).cast<Map<String, dynamic>>();
      j.first['estado'] = EstadoOp.enviando;
      j.first['enviandoDesde'] = ahora.toIso8601String();
      j.first['actualizado'] = ahora.millisecondsSinceEpoch + 10;
      alm.json = jsonEncode(j);
      final fondo = nuevaCola(srv, alm, reloj: () => ahora);
      await fondo.procesar();
      expect(srv.llamadas, 0, reason: 'reserva vigente de otro ejecutor: no se envía');
      ahora = ahora.add(const Duration(minutes: 3));
      await fondo.procesar();
      expect(srv.escrituras, 1);
      await app.cargar();
      expect(app.operaciones.single.estado, EstadoOp.confirmada, reason: 'la app ve lo que confirmó la tarea de fondo');
    });

    test('app y tarea de fondo a la vez: una sola escritura', () async {
      final srv = ServidorSimulado()..demora = const Duration(milliseconds: 30);
      final alm = Almacen();
      final a = nuevaCola(srv, alm), b = nuevaCola(srv, alm);
      await a.encolar(op('R1'));
      await Future.wait([a.procesar(), b.procesar()]);
      expect(srv.escrituras, 1);
    });

    test('fotos: pasan a la cola de evidencias SOLO tras la confirmación, una vez', () async {
      final srv = ServidorSimulado()..guion.add('red');
      final alm = Almacen();
      final c = nuevaCola(srv, alm, reloj: () => DateTime(2026, 12, 21, 10));
      String? estadoEv;
      final ev = ColaEvidencias(
          subir: (l, f) async => {'ok': true},
          leer: (r) async => [0xFF, 0xD8, 0xFF],
          borrar: (_) async {},
          guardarEstado: (j) async => estadoEv = j,
          cargarEstado: () async => estadoEv);
      c.alConfirmar = (o) async => encolarFotosConfirmadas(o, ev, c);
      await c.encolar(op('R1', fotos: ['/tmp/a.jpg', '/tmp/b.jpg']));
      await c.procesar();
      await ev.cargar();
      expect(ev.lotes, isEmpty, reason: 'sin confirmación no se envían fotos');
      await c.reintentar(c.operaciones.single.idOperacion);
      await ev.cargar();
      expect(ev.lotes.single.rutas.length, 2);
      expect(ev.lotes.single.idOperacion, c.operaciones.single.idOperacion);
      await c.completarConfirmadas();
      await ev.cargar();
      expect(ev.lotes.length, 1, reason: 'no se duplican');
    });
  });

  group('Sincronización', () {
    test('«nueva»: no se une a una consulta que empezó ANTES de la liberación', () {
      fakeAsync((fa) {
        var n = 0;
        final s = SyncEngine(
          consultar: (b) async {
            n++;
            await Future<void>.delayed(const Duration(seconds: 2));
            return {'ok': true, 'filas': <Map<String, dynamic>>[], 'datosVersion': 'v$n', 'columnas': [], 'campos': {}};
          },
          alAplicar: (_, __) {},
        );
        s.sincronizar();                      // consulta en curso (empezó antes de liberar)
        fa.elapse(const Duration(milliseconds: 500));
        s.sincronizar(nueva: true);           // tras la confirmación
        s.sincronizar(nueva: true);           // varias confirmaciones comparten la siguiente
        fa.elapse(const Duration(seconds: 5));
        expect(n, 2, reason: 'una consulta extra, no dos');
        expect(s.inicioUltimaOk, isNotNull);
        s.detener();
      });
    });

    test('etiqueta de estado de una operación', () {
      final ahora = DateTime(2026, 12, 21, 10);
      final o = op('R1')
        ..estado = EstadoOp.pendiente
        ..intentos = 2
        ..proximoIntento = ahora.add(const Duration(seconds: 12));
      expect(etiquetaOperacion(o, ahora), 'Sin respuesta · reintento en 12 s');
      o.estado = EstadoOp.confirmada;
      expect(etiquetaOperacion(o, ahora), 'Confirmada');
    });
  });
}
