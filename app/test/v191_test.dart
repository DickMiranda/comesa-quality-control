// Pruebas v1.9.1: compatibilidad Android 1.9.0 ↔ backend 1.8.3 (y 1.9.0), sin perder liberaciones, evidencias ni trazabilidad.
//
// ⚠ ESTADO: escritas para `flutter test` (se ejecutan en la compilación de CI, `pruebas-app.yml`). En el entorno donde se
// redactaron NO hay Flutter ni Dart, así que NO se han podido ejecutar allí; no se declaran como aprobadas hasta que CI las ejecute.
//
// El servidor simulado de este archivo reproduce las reglas REALES de escritura de `backend/Code.gs`:
//  · 1.8.3: NO reconoce el idOperacion del teléfono (usa un UUID propio), se protege con `previo` (CONFLICTO) y bloquea con
//    OPERACION_INTERRUMPIDA_PENDIENTE; HISTORIAL guarda REGISTRADO_EN, ID, INSPECTOR, FECHA, HORA, CANT_*, RESULTADO, DETALLE
//    («Operación <uuid> · …»). Esos campos se verificaron contra el Code.gs real en `backend/test/contrato_conciliacion.js`.
//  · 1.9.0: además reconoce el idOperacion y responde «duplicado».
import 'dart:async';

import 'package:comesa_qc/cola_liberaciones.dart';
import 'package:comesa_qc/compat_backend.dart';
import 'package:comesa_qc/conciliacion.dart';
import 'package:comesa_qc/liberaciones_servicio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reloj controlado por la prueba (el del servidor y el del teléfono son el mismo: diferencia cero).
class Reloj {
  DateTime t = DateTime.utc(2026, 12, 22, 18, 0, 0);
  DateTime ahora() => t;
  void avanzar(Duration d) => t = t.add(d);
}

String limaIso(DateTime utc) {
  final l = utc.subtract(const Duration(hours: 5));
  String d(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${d(l.month)}-${d(l.day)}T${d(l.hour)}:${d(l.minute)}:${d(l.second)}';
}

String fmt(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

class Celda {
  String lib = '', obs = '', nota = '';
}

/// Backend simulado. [idempotente] = true → 1.9.0; false → 1.8.3.
class Backend {
  Backend({required this.idempotente, required this.reloj});
  bool idempotente;
  final DateTime Function() reloj;
  final Map<String, Celda> hoja = {};
  final List<Map<String, String>> hist = []; // más antiguas primero
  final List<String> guion = [];
  int llamadas = 0;
  final Completer<void> _nunca = Completer<void>();

  Celda celda(String reg) => hoja.putIfAbsent(reg, Celda.new);

  List<Map<String, String>> historial(int n) => hist.reversed.take(n).map((f) => Map<String, String>.from(f)).toList();

  Future<Map<String, dynamic>> enviar(Map<String, dynamic> c) async {
    llamadas++;
    final modo = guion.isEmpty ? 'ok' : guion.removeAt(0);
    final id = '${c['idOperacion']}'.toLowerCase();
    final reg = '${c['id']}';
    if (modo == 'perder_antes') throw TimeoutException('la petición nunca llegó');
    if (modo == 'colgar_antes') await _nunca.future;
    if (modo == 'rechazo') return {'ok': false, 'code': 'SOLICITUD_MODIFICADA', 'message': 'PCP modificó esta solicitud'};
    if (idempotente) {
      final ya = hist.where((f) => (f['DETALLE'] ?? '').startsWith('Operación $id'));
      if (ya.isNotEmpty && ya.first['RESULTADO'] == 'OK') {
        return {'ok': true, 'duplicado': true, 'escrita': true, 'idOperacion': id, 'estado': 'Liberado', 'filaApp': {'k': reg}};
      }
    }
    final cel = celda(reg);
    final previo = c['previo'] as Map?;
    if (previo != null && ('${previo['lib']}' != cel.lib || '${previo['obs']}' != cel.obs)) {
      return {'ok': false, 'code': 'CONFLICTO', 'message': 'Los valores de esta solicitud cambiaron'};
    }
    final recupera = '${c['recuperaOperacion'] ?? ''}'.toLowerCase();
    final pend = hist.where((f) => f['ID'] == reg && resultadosInterrumpida.contains(f['RESULTADO'])).toList();
    if (pend.isNotEmpty && !pend.any((f) => idEnDetalle(f['DETALLE'] ?? '') == recupera)) {
      return {'ok': false, 'code': 'OPERACION_INTERRUMPIDA_PENDIENTE', 'message': 'hay una operación interrumpida sin resolver'};
    }
    final idOp = idempotente ? id : uuidV4();
    final lib = (c['cantLiberada'] as num), obs = (c['cantObservada'] as num);
    final fila = <String, String>{
      'REGISTRADO_EN': limaIso(reloj()), 'ID': reg, 'INSPECTOR': '${c['inspector']}', 'FECHA': '${c['fecha']}', 'HORA': '${c['hora']}',
      'CANT_LIBERADA': fmt(lib), 'CANT_OBSERVADA': fmt(obs), 'OBSERVACION': '${c['observacion'] ?? ''}', 'ESTADO': 'Liberado',
      'RESULTADO': 'EN_CURSO', 'DETALLE': 'Operación $idOp · iniciada',
    };
    hist.add(fila);
    cel
      ..lib = fmt(lib)
      ..obs = fmt(obs);
    if (modo == 'colgar_despues') {
      fila['RESULTADO'] = 'OK';
      await _nunca.future;
    }
    if (modo == 'parcial' || modo == 'parcial_perdida') {
      fila['RESULTADO'] = 'ESCRITURA_PARCIAL'; // las cantidades se escribieron; la NOTA (OBS) no
      if (modo == 'parcial_perdida') throw TimeoutException('se cortó tras la escritura parcial');
      return {'ok': false, 'code': 'ESCRITURA_PARCIAL', 'message': 'quedó incompleta', 'idOperacion': idOp};
    }
    cel.nota = '${c['observacion'] ?? ''}';
    fila['RESULTADO'] = 'OK';
    for (final p in pend) {
      p['RESULTADO'] = 'RECUPERADA';
    }
    if (modo == 'perder_despues') throw TimeoutException('se cortó DESPUÉS de escribir');
    return {'ok': true, 'idOperacion': idOp, 'estado': 'Liberado', if (idempotente) 'filaApp': {'k': reg}};
  }
}

class Almacen {
  String? json;
}

ColaLiberaciones colaCon(Backend b, Almacen alm, Reloj r, {List<String>? borrados, bool Function()? idem}) => ColaLiberaciones(
      enviar: b.enviar,
      guardarEstado: (j) async => alm.json = j,
      cargarEstado: () async => alm.json,
      reloj: r.ahora,
      borrar: (ruta) async => borrados?.add(ruta),
    )
      ..backendIdempotente = (() async => idem != null ? idem() : b.idempotente)
      ..leerHistorial = ((n) async => b.historial(n))
      ..offsetReloj = (() async => Duration.zero);

OperacionLiberacion nuevaOp(Backend b, String reg,
    {double lib = 1, double obs = 0, String hora = '10:15', String nota = '', List<String> fotos = const []}) {
  final c = b.celda(reg);
  return OperacionLiberacion(
    idOperacion: uuidV4(),
    idRegistro: reg,
    huella: 'hu',
    fila: 10,
    cuerpo: {
      'action': 'liberar', 'id': reg, 'fila': 10, 'cantLiberada': lib, 'cantObservada': obs, 'inspector': 'JPEREZ',
      'fecha': '2026-12-22', 'hora': hora, 'observacion': nota, 'previo': {'lib': c.lib, 'obs': c.obs},
    },
    codigo: 'C-$reg',
    ot: 'OT-$reg',
    fotosLib: fotos,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const treinta = Duration(seconds: 31);

  group('Conciliación (función pura)', () {
    final t0 = DateTime.utc(2026, 12, 22, 18);
    OperacionAConciliar op0({DateTime? ultimo}) => OperacionAConciliar(
        idOperacion: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', idRegistro: 'R1', inspector: 'JPEREZ', fecha: '2026-12-22', hora: '10:15',
        cantLiberada: 1, cantObservada: 0, primerEnvio: t0, ultimoEnvio: ultimo ?? t0);
    Map<String, String> fila(DateTime t, {String res = 'OK', String det = 'Operación bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb · x', String lib = '1'}) => {
          'REGISTRADO_EN': limaIso(t), 'ID': 'R1', 'INSPECTOR': 'JPEREZ', 'FECHA': '2026-12-22', 'HORA': '10:15',
          'CANT_LIBERADA': lib, 'CANT_OBSERVADA': '0', 'RESULTADO': res, 'DETALLE': det, 'ESTADO': 'Liberado',
        };

    test('coincide por datos y por tiempo → escrita', () {
      final v = conciliar(op: op0(), historial: [fila(t0.add(const Duration(seconds: 2)))], reclamados: {}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.escrita);
      expect(v.idServidor, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
    });

    test('por ID de operación (backend 1.9.0) aunque los demás datos difieran', () {
      final f = fila(t0.subtract(const Duration(hours: 1)), det: 'Operación aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa · x', lib: '9');
      final v = conciliar(op: op0(), historial: [f], reclamados: {}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.escrita);
    });

    test('fila ANTERIOR al primer envío con los mismos totales NO es de esta operación (E4b)', () {
      final v = conciliar(op: op0(), historial: [fila(t0.subtract(const Duration(minutes: 5)))], reclamados: {}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.indeterminada);
    });

    test('fila reclamada por OTRA operación no se atribuye a esta', () {
      final v = conciliar(
          op: op0(), historial: [fila(t0.add(const Duration(seconds: 1)))], reclamados: {'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.indeterminada);
    });

    test('totales distintos → no coincide', () {
      final v = conciliar(op: op0(), historial: [fila(t0.add(const Duration(seconds: 1)), lib: '2')], reclamados: {}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.indeterminada);
    });

    test('escritura a medias → interrumpida', () {
      final v = conciliar(op: op0(), historial: [fila(t0.add(const Duration(seconds: 1)), res: 'ESCRITURA_PARCIAL')], reclamados: {}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.interrumpida);
    });

    test('sin fila: indeterminada hasta pasar el tiempo máximo; después, no escrita', () {
      expect(conciliar(op: op0(), historial: [], reclamados: {}, ahora: t0.add(const Duration(minutes: 3))).veredicto, Veredicto.indeterminada);
      expect(conciliar(op: op0(), historial: [], reclamados: {}, ahora: t0.add(const Duration(minutes: 8))).veredicto, Veredicto.noEscrita);
    });

    test('historial truncado: si la fila más antigua consultada es POSTERIOR al envío, la operación pudo quedar fuera → indeterminada', () {
      Map<String, String> otra(DateTime t, int i) =>
          fila(t, det: 'Operación cccccccc-cccc-4ccc-8ccc-${i.toString().padLeft(12, '0')}', lib: '5');
      final nuevas = [for (var i = 0; i < 300; i++) otra(t0.add(const Duration(minutes: 30)), i)];
      expect(conciliar(op: op0(), historial: nuevas, reclamados: {}, ahora: t0.add(const Duration(minutes: 8))).veredicto, Veredicto.indeterminada);
      final cubre = [for (var i = 0; i < 300; i++) otra(t0.subtract(const Duration(minutes: 10)), i)];
      expect(conciliar(op: op0(), historial: cubre, reclamados: {}, ahora: t0.add(const Duration(minutes: 8))).veredicto, Veredicto.noEscrita);
    });

    test('el servidor registró FALLIDA_SIN_ESCRITURA → no escrita de inmediato', () {
      final v = conciliar(op: op0(), historial: [fila(t0.add(const Duration(seconds: 1)), res: 'FALLIDA_SIN_ESCRITURA')], reclamados: {}, ahora: t0.add(treinta));
      expect(v.veredicto, Veredicto.noEscrita);
    });
  });

  group('1 · Liberación exitosa con backend 1.8.3', () {
    test('confirmada, una sola fila, cantidades escritas', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora);
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.hist.length, 1);
      expect(b.celda('R1').lib, '1');
      expect(c.operaciones.single.idServidor, isNotEmpty);
    });
  });

  group('2 · Respuesta perdida DESPUÉS de escribir (1.8.3)', () {
    test('queda pendiente de confirmación, se concilia con el HISTORIAL, sin reenviar ni «No registrada»', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_despues');
      final borrados = <String>[];
      final c = colaCon(b, Almacen(), r, borrados: borrados);
      final conf = <OperacionLiberacion>[];
      c.alConfirmar = (o) async => conf.add(o);
      await c.encolar(nuevaOp(b, 'R1', fotos: ['/f/1.jpg']));
      await c.procesar();
      var o = c.operaciones.single;
      expect(o.estado, EstadoOp.confirmando);
      expect(o.estado, isNot(EstadoOp.rechazada));
      expect(o.descartable, isFalse);
      expect(conf, isEmpty);
      r.avanzar(treinta);
      await c.procesar();
      o = c.operaciones.single;
      expect(o.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1, reason: 'no se reenvió');
      expect(b.hist.length, 1, reason: 'una sola fila: sin duplicado');
      expect(conf.single.fotosLib, ['/f/1.jpg'], reason: 'las fotos pasan a evidencias SOLO al confirmar');
      expect(borrados, isEmpty);
    });
  });

  group('3 · Petición que nunca llegó (1.8.3)', () {
    test('no se reenvía hasta pasar el tiempo máximo; luego se escribe una vez', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_antes');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmando);
      r.avanzar(treinta);
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmando, reason: 'aún pudo estar ejecutándose en el servidor');
      expect(b.llamadas, 1);
      r.avanzar(const Duration(minutes: 8));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 2);
      expect(b.hist.length, 1);
    });
  });

  group('4 · Reintento desde WorkManager (otra instancia de la cola, mismo almacenamiento)', () {
    test('la tarea de fondo concilia igual que la app: no reenvía y confirma', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_despues');
      final alm = Almacen();
      final app = colaCon(b, alm, r), fondo = colaCon(b, alm, r);
      await app.encolar(nuevaOp(b, 'R1'));
      await app.procesar();
      r.avanzar(treinta);
      await fondo.procesar(forzar: true);
      expect(fondo.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1);
      await app.cargar();
      expect(app.operaciones.single.estado, EstadoOp.confirmada);
      await app.procesar(forzar: true);
      expect(b.llamadas, 1);
      expect(b.hist.length, 1);
    });

    test('por defecto la cola NO se considera idempotente (nunca «true» sin saber la versión)', () async {
      final c = ColaLiberaciones(enviar: (_) async => {}, guardarEstado: (_) async {}, cargarEstado: () async => null);
      expect(await c.backendIdempotente(), isFalse);
    });

    test('la versión guardada decide, igual en app y tarea de fondo (misma fábrica)', () async {
      Future<ColaLiberaciones> con(String v) async {
        SharedPreferences.setMockInitialValues(v.isEmpty ? {} : {kClaveVersionBackend: v});
        return crearColaLiberaciones(() async => throw StateError('no se usa'));
      }

      expect(await (await con('')).backendIdempotente(), isFalse);
      expect(await (await con('1.8.3')).backendIdempotente(), isFalse);
      expect(await (await con('1.8.4')).backendIdempotente(), isFalse);
      expect(await (await con('1.9.0')).backendIdempotente(), isTrue);
      final c = await con('1.9.0');
      expect(c.leerHistorial, isNotNull);
      expect(c.refrescarBackend, isNotNull);
    });
  });

  group('5 · Reintento desde la aplicación abierta', () {
    test('«VERIFICAR» sobre una operación pendiente de confirmación NO reenvía antes de saber', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_antes');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      await c.reintentar(c.operaciones.single.idOperacion);
      expect(b.llamadas, 1);
      expect(c.operaciones.single.estado, EstadoOp.confirmando);
    });

    test('«VERIFICAR» cuando sí se escribió → confirmada, sin segunda escritura', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_despues');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      await c.reintentar(c.operaciones.single.idOperacion);
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1);
      expect(b.hist.length, 1);
    });

    test('un rechazo definitivo (respuesta del servidor, sin duda previa) sí es «No registrada» y se puede descartar', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('rechazo');
      final borrados = <String>[];
      final c = colaCon(b, Almacen(), r, borrados: borrados);
      await c.encolar(nuevaOp(b, 'R1', fotos: ['/f/1.jpg']));
      await c.procesar();
      final o = c.operaciones.single;
      expect(o.estado, EstadoOp.rechazada);
      expect(o.descartable, isTrue);
      expect(borrados, isEmpty, reason: 'las fotos se conservan mientras no se descarte');
    });
  });

  group('6 · Cambio de backend (versión) con una operación en duda', () {
    test('escrita por 1.9.0 con respuesta perdida; se revierte a 1.8.3 → se concilia POR ID, sin reenviar', () async {
      final r = Reloj(), b = Backend(idempotente: true, reloj: r.ahora)..guion.add('perder_despues');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.pendiente, reason: 'con 1.9.0 el reintento es seguro');
      expect(c.operaciones.single.dudosa, isTrue);
      b.idempotente = false; // reversión del backend a 1.8.3
      await c.procesar(forzar: true);
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1);
      expect(b.hist.length, 1);
    });

    test('escrita por 1.8.3 con respuesta perdida; se despliega 1.9.0 → se concilia (no se reenvía a un backend que no la conoce por ID)', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_despues');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(c.operaciones.single.dudosaSinId, isTrue);
      b.idempotente = true; // despliegue de 1.9.0
      await c.procesar(forzar: true);
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1);
      expect(b.hist.length, 1);
    });

    test('1.9.0 estable: sin respuesta se reintenta sola y el servidor responde «duplicado»', () async {
      final r = Reloj(), b = Backend(idempotente: true, reloj: r.ahora)..guion.add('perder_despues');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      r.avanzar(const Duration(minutes: 3));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(c.operaciones.single.duplicado, isTrue);
      expect(b.hist.length, 1);
    });
  });

  group('7 · Escritura parcial y recuperación (1.8.3)', () {
    test('respuesta perdida tras escritura parcial → INTERRUMPIDA (no rechazo); no se descarta; recuperación escribe la NOTA', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('parcial_perdida');
      final borrados = <String>[];
      final c = colaCon(b, Almacen(), r, borrados: borrados);
      var avisos = 0;
      c.alFallar = (_) => avisos++;
      await c.encolar(nuevaOp(b, 'R1', nota: 'Rebaba en brida', fotos: ['/f/1.jpg']));
      await c.procesar();
      r.avanzar(treinta);
      await c.procesar();
      final o = c.operaciones.single;
      expect(o.estado, EstadoOp.interrumpida);
      expect(o.estado, isNot(EstadoOp.rechazada));
      expect(avisos, 1);
      expect(b.celda('R1').nota, '', reason: 'la nota no llegó a escribirse');
      expect(await c.descartar(o.idOperacion), isFalse, reason: 'una interrumpida no se puede descartar');
      expect(borrados, isEmpty);
      expect(c.operaciones.single.cuerpo['observacion'], 'Rebaba en brida', reason: 'el formulario de recuperación parte de la nota original');
      // El inspector la completa de forma explícita (flujo v1.6): se envía con recuperaOperacion = ID interno del servidor.
      final resp = await b.enviar({...o.cuerpo, 'idOperacion': uuidV4(), 'recuperaOperacion': o.idServidor, 'previo': {'lib': '1', 'obs': '0'}});
      expect(resp['ok'], isTrue);
      expect(b.celda('R1').nota, 'Rebaba en brida');
      expect(b.hist.where((f) => f['RESULTADO'] == 'RECUPERADA').length, 1);
      expect(await c.descartar(o.idOperacion, borrarFotos: false, trasRecuperar: true), isTrue);
      expect(borrados, isEmpty, reason: 'las fotos pasan a evidencias, no se borran');
    });

    test('respuesta de escritura parcial recibida (no perdida) → INTERRUMPIDA directamente', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('parcial');
      final c = colaCon(b, Almacen(), r);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.interrumpida);
    });
  });

  group('8 · Conservación de fotografías', () {
    test('no se borra nada mientras la operación esté en cola, en duda, interrumpida o confirmada', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.addAll(['perder_antes']);
      final borrados = <String>[];
      final c = colaCon(b, Almacen(), r, borrados: borrados);
      final o = nuevaOp(b, 'R1', fotos: ['/f/1.jpg', '/f/2.jpg']);
      await c.encolar(o);
      expect(await c.descartar(o.idOperacion), isFalse, reason: 'en cola');
      await c.procesar();
      expect(await c.descartar(o.idOperacion), isFalse, reason: 'pendiente de confirmación');
      r.avanzar(const Duration(minutes: 8));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(await c.descartar(o.idOperacion), isFalse, reason: 'confirmada');
      expect(borrados, isEmpty);
    });
  });

  group('9 · Reinicio del teléfono con operaciones pendientes', () {
    test('cerrada a mitad del envío DESPUÉS de escribir: al reiniciar concilia y confirma, sin reenviar', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('colgar_despues');
      final alm = Almacen();
      final antes = colaCon(b, alm, r);
      await antes.encolar(nuevaOp(b, 'R1', fotos: ['/f/1.jpg']));
      unawaited(antes.procesar()); // queda colgada: el teléfono «se apaga» sin respuesta
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(alm.json, contains(EstadoOp.enviando));
      r.avanzar(const Duration(minutes: 3));
      final despues = colaLiberaciones_reiniciada(b, alm, r);
      await despues.procesar();
      expect(despues.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1, reason: 'no se reenvió');
      expect(b.hist.length, 1);
    });

    test('cerrada a mitad del envío ANTES de escribir: no reenvía hasta pasar el tiempo máximo; luego sí, una vez', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('colgar_antes');
      final alm = Almacen();
      final antes = colaCon(b, alm, r);
      await antes.encolar(nuevaOp(b, 'R1'));
      unawaited(antes.procesar());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      r.avanzar(const Duration(minutes: 3));
      final despues = colaLiberaciones_reiniciada(b, alm, r);
      await despues.procesar();
      expect(despues.operaciones.single.estado, EstadoOp.confirmando);
      expect(b.llamadas, 1);
      r.avanzar(const Duration(minutes: 8));
      await despues.procesar();
      expect(despues.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 2);
      expect(b.hist.length, 1);
    });

    test('dos envíos cortados a la vez y el HISTORIAL no responde: ambos conservan la duda (no se pierde al releer el almacenamiento)', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora);
      final alm = Almacen();
      final antes = colaCon(b, alm, r);
      for (final reg in ['R1', 'R2']) {
        await antes.encolar(nuevaOp(b, reg)
          ..estado = EstadoOp.enviando
          ..enviandoDesde = r.ahora()
          ..primerEnvio = r.ahora());
      }
      r.avanzar(const Duration(minutes: 3));
      final despues = colaLiberaciones_reiniciada(b, alm, r)..leerHistorial = ((n) async => throw TimeoutException('sin red'));
      await despues.procesar();
      await despues.cargar();
      expect(despues.operaciones.length, 2);
      for (final o in despues.operaciones) {
        expect(o.estado, EstadoOp.confirmando);
        expect(o.dudosaSinId, isTrue);
      }
      expect(b.llamadas, 0, reason: 'nada se reenvía sin verificar');
    });
  });

  group('10 · Dos liberaciones diferentes con los mismos totales', () {
    test('la segunda no se confunde con la fila de la primera (aunque estén a segundos y con los mismos datos)', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_despues');
      final c = colaCon(b, Almacen(), r);
      final o1 = nuevaOp(b, 'R1');
      await c.encolar(o1);
      await c.procesar();
      r.avanzar(const Duration(seconds: 1));
      await c.procesar(forzar: true);
      final s1 = c.operaciones.firstWhere((o) => o.idOperacion == o1.idOperacion).idServidor;
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      // Misma solicitud, mismos totales, mismo inspector, misma fecha y hora; la primera ya quedó escrita (previo = 1/0).
      b.guion.add('perder_antes');
      final o2 = nuevaOp(b, 'R1');
      expect(o2.cuerpo['previo'], {'lib': '1', 'obs': '0'});
      await c.encolar(o2);
      r.avanzar(const Duration(seconds: 1));
      await c.procesar();
      r.avanzar(treinta);
      await c.procesar();
      final x2 = c.operaciones.firstWhere((o) => o.idOperacion == o2.idOperacion);
      expect(x2.estado, EstadoOp.confirmando, reason: 'NO debe atribuirse la fila de la primera operación');
      r.avanzar(const Duration(minutes: 8));
      await c.procesar();
      expect(c.operaciones.firstWhere((o) => o.idOperacion == o2.idOperacion).estado, EstadoOp.confirmada);
      expect(b.hist.length, 2, reason: 'dos operaciones distintas = dos filas');
      expect(c.operaciones.firstWhere((o) => o.idOperacion == o2.idOperacion).idServidor, isNot(s1));
    });

    test('si la segunda SÍ se escribió y la respuesta se perdió, se asocia a SU fila, no a la de la primera', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora)..guion.add('perder_despues');
      final c = colaCon(b, Almacen(), r);
      final o1 = nuevaOp(b, 'R1');
      await c.encolar(o1);
      await c.procesar();
      r.avanzar(const Duration(seconds: 1));
      await c.procesar(forzar: true);
      final s1 = c.operaciones.firstWhere((o) => o.idOperacion == o1.idOperacion).idServidor;
      b.guion.add('perder_despues');
      final o2 = nuevaOp(b, 'R1');
      await c.encolar(o2);
      r.avanzar(const Duration(seconds: 1));
      await c.procesar();
      r.avanzar(const Duration(seconds: 1));
      await c.procesar(forzar: true);
      final x2 = c.operaciones.firstWhere((o) => o.idOperacion == o2.idOperacion);
      expect(x2.estado, EstadoOp.confirmada);
      expect(x2.idServidor, isNot(s1));
      expect(b.hist.length, 2);
      expect(b.llamadas, 2, reason: 'ninguna se reenvió');
    });
  });

  group('11 · Sin red y consultas innecesarias', () {
    test('backend 1.8.3 y el ping falla: la operación NO se envía (queda en cola) y no genera duda', () async {
      final r = Reloj(), b = Backend(idempotente: false, reloj: r.ahora);
      var pings = 0;
      final c = colaCon(b, Almacen(), r)
        ..refrescarBackend = (() async {
          pings++;
          throw TimeoutException('sin red');
        });
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(pings, 1, reason: 'sin recursión infinita');
      expect(b.llamadas, 0);
      expect(c.operaciones.single.estado, EstadoOp.pendiente);
      expect(c.operaciones.single.dudosa, isFalse);
      c.refrescarBackend = () async {}; // vuelve la red
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
      expect(b.llamadas, 1);
    });

    test('backend 1.9.0 con el ping caído: sí se intenta (el reintento es seguro)', () async {
      final r = Reloj(), b = Backend(idempotente: true, reloj: r.ahora);
      final c = colaCon(b, Almacen(), r)..refrescarBackend = (() async => throw TimeoutException('ping caído'));
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
    });

    test('no se consulta el servidor (ping) en cada tic: solo cuando hay algo que ya toca enviar', () async {
      final r = Reloj(), b = Backend(idempotente: true, reloj: r.ahora)..guion.add('perder_antes');
      var pings = 0;
      final c = colaCon(b, Almacen(), r)..refrescarBackend = (() async => pings++);
      await c.encolar(nuevaOp(b, 'R1'));
      await c.procesar();
      expect(pings, 1);
      await c.procesar(); // la operación espera su reintento (5 s): nada vence todavía
      await c.procesar();
      expect(pings, 1);
      r.avanzar(const Duration(seconds: 6));
      await c.procesar();
      expect(pings, 2);
      expect(c.operaciones.single.estado, EstadoOp.confirmada);
    });
  });
}

/// Cola «recién arrancada» tras reiniciar el teléfono: instancia nueva, mismo almacenamiento.
ColaLiberaciones colaLiberaciones_reiniciada(Backend b, Almacen alm, Reloj r) => colaCon(b, alm, r);
