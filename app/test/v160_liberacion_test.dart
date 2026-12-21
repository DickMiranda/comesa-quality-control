// v1.6 · Etapa 1: ninguna liberación se envía con información desactualizada.
// Simula cambios de PCP en CADA columna, conflicto con otro inspector, solicitud eliminada,
// pérdida de conexión, confirmación lenta y cambio entre la última consulta y el envío.
import 'dart:convert';

import 'package:comesa_qc/api.dart';
import 'package:comesa_qc/cambios_pcp.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/verificacion_liberacion.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Los 24 encabezados reales de la hoja 2026 (campo lógico o null si la app no lo mapea).
const encabezados = <(String, String?)>[
  ('FECHA', 'FECHA'), ('HORA SOLICITUD', 'HORA_SOL'), ('SOLICITADO POR', 'SOLICITADO_POR'), ('OT', 'OT'), ('ITEM', 'ITEM'),
  ('Codigo', 'CODIGO'), ('DESCRIPCION', 'DESCRIPCION'), ('CLIENTE', 'CLIENTE'), ('ALEACION', 'ALEACION'), ('CANT', 'CANT'),
  ('PESO UNIT', 'PESO_UNIT'), ('PESO TOTAL', 'PESO_TOTAL'), ('PROCESO', 'PROCESO'), ('CANTIDAD LIBERADA', 'CANT_LIB'),
  ('CANTIDAD OBSERVADA', 'CANT_OBS'), ('PESO LIBERADO', 'PESO_LIB'), ('ESTADO', 'ESTADO'), ('FECHA LIBERADO', 'FECHA_LIB'),
  ('HORA LIBERADA', 'HORA_LIB'), ('LIBERADO POR', 'LIB_POR'), ('OBSERVACION', 'OBS'), ('UBICACION', 'UBICACION'),
  ('PCP', null), ('DESPACHOS', null),
];
const calidad = {'CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'};

List<String> filaBase() => [
      '21/11', '8:00', 'H. Ruiz', '0580-2026', '4', '1136-305-R', 'CASQUILLO DE BRONCE', 'COMPAÑIA MINERA', 'SAE-64', '2',
      '122', '244.00', 'Terceros', '', '', '', 'Por Liberar', '', '', '', '', 'Patio 2', 'X', '',
    ];

SheetData hoja(List<String> fila, {String huella = 'h1', bool incluir = true}) => SheetData.fromJson({
      'ok': true, 'backend': '1.5.0', 'modo': 'PRODUCCION', 'hoja': {'nombre': '2026'},
      'columnas': [for (var i = 0; i < encabezados.length; i++) {'indice': i, 'nombre': encabezados[i].$1, 'campo': encabezados[i].$2}],
      'campos': {for (var i = 0; i < encabezados.length; i++) if (encabezados[i].$2 != null) encabezados[i].$2!: i},
      'escrituraHabilitada': true,
      'config': {'inspectores': ['Jesús Ccala'], 'estadoLiberado': 'Liberado', 'estadoObservado': 'Observado', 'estadosPendientes': ['', 'Por Liberar']},
      'filas': [
        if (incluir) {'id': 'sol-1', 'fila': 2730, 'huella': huella, 'lista': true, 'nuevo': false, 'v': fila},
        {'id': 'otra', 'fila': 2731, 'huella': 'h9', 'lista': true, 'nuevo': false, 'v': filaBase()},
      ],
    });

LiberacionResult okServidor() => LiberacionResult(true, '', 'Liberación registrada en el Excel (fila 2730).', const [], const [], 'Liberado');

/// Ejecuta el flujo completo con datos «frescos» = [actual] y cuenta los envíos.
Future<(ResultadoFlujo, int)> correr(SheetData abierta, SheetData? actual,
    {bool conexion = true, LiberacionResult Function()? servidor}) async {
  var envios = 0;
  final r = await flujoLiberacion(
    verificar: () => verificarAntesDeLiberar(
      dAbierta: abierta,
      sAbierta: abierta.filas.first,
      obtenerDatosFrescos: () async => conexion,
      datosActuales: () => actual,
    ),
    confirmar: () async => true,
    enviar: () async {
      envios++;
      return (servidor ?? okServidor)();
    },
  );
  return (r, envios);
}

void main() {
  final abierta = hoja(filaBase());

  group('Cambio de PCP en cada columna (después de abrir el formulario)', () {
    for (var i = 0; i < encabezados.length; i++) {
      final (nombre, campo) = encabezados[i];
      if (calidad.contains(campo)) continue;
      test('cambia $nombre → bloqueado, sin envío', () async {
        final f = filaBase();
        f[i] = f[i].isEmpty ? 'NUEVO' : '${f[i]} *';
        final (r, envios) = await correr(abierta, hoja(f));
        expect(r.desenlace, DesenlaceLiberacion.bloqueadaModificada);
        expect(envios, 0, reason: 'no se envía nada al servidor');
        expect(r.cerrarFormulario, isTrue);
        final c = r.verificacion!.cambiosPcp.single;
        expect(c.nombre, nombre);
        expect(c.antes, filaBase()[i]);
        expect(c.despues, f[i], reason: 'se muestra el valor anterior y el actual');
      });
    }

    test('solo cambia la huella del servidor (datos clave) → bloqueado', () async {
      final (r, envios) = await correr(abierta, hoja(filaBase(), huella: 'h2'));
      expect(r.desenlace, DesenlaceLiberacion.bloqueadaModificada);
      expect(envios, 0);
    });

    test('PCP mueve o elimina una columna → bloqueado', () async {
      final sinUbic = SheetData.fromJson({
        ...{
          'ok': true, 'hoja': {'nombre': '2026'}, 'escrituraHabilitada': true,
          'config': {'estadosPendientes': ['', 'Por Liberar']},
        },
        'columnas': [for (var i = 0; i < 21; i++) {'indice': i, 'nombre': encabezados[i].$1, 'campo': encabezados[i].$2}],
        'campos': {for (var i = 0; i < 21; i++) if (encabezados[i].$2 != null) encabezados[i].$2!: i},
        'filas': [{'id': 'sol-1', 'fila': 2730, 'huella': 'h1', 'lista': true, 'nuevo': false, 'v': filaBase().sublist(0, 21)}],
      });
      final (r, envios) = await correr(abierta, sinUbic);
      expect(r.desenlace, DesenlaceLiberacion.bloqueadaModificada);
      expect(r.verificacion!.cambiosPcp.map((c) => c.despues), everyElement('(columna eliminada)'));
      expect(envios, 0);
    });
  });

  group('Otros casos', () {
    for (final campo in calidad) {
      test('otro inspector cambió $campo → conflicto, sin envío', () async {
        final i = encabezados.indexWhere((e) => e.$2 == campo);
        final f = filaBase();
        f[i] = '${f[i]}1';
        final (r, envios) = await correr(abierta, hoja(f));
        expect(r.desenlace, DesenlaceLiberacion.bloqueadaConflicto);
        expect(r.verificacion!.cambiosCalidad.single.nombre, encabezados[i].$1);
        expect(envios, 0);
      });
    }

    test('la solicitud ya no está → bloqueado, sin envío', () async {
      final (r, envios) = await correr(abierta, hoja(filaBase(), incluir: false));
      expect(r.desenlace, DesenlaceLiberacion.bloqueadaNoEncontrada);
      expect(envios, 0);
    });

    test('sin conexión → no se registra y se explica', () async {
      final (r, envios) = await correr(abierta, abierta, conexion: false);
      expect(r.desenlace, DesenlaceLiberacion.bloqueadaSinConexion);
      expect(r.cerrarFormulario, isFalse, reason: 'se conserva lo escrito en el formulario');
      expect(envios, 0);
    });

    test('la consulta de datos frescos lanza error → sin conexión, sin envío', () async {
      var envios = 0;
      final r = await flujoLiberacion(
        verificar: () => verificarAntesDeLiberar(
            dAbierta: abierta, sAbierta: abierta.filas.first, obtenerDatosFrescos: () async => throw Exception('red'), datosActuales: () => abierta),
        confirmar: () async => true,
        enviar: () async {
          envios++;
          return okServidor();
        },
      );
      expect(r.desenlace, DesenlaceLiberacion.bloqueadaSinConexion);
      expect(envios, 0);
    });

    test('sin cambios → se confirma y se envía UNA sola vez', () async {
      final (r, envios) = await correr(abierta, hoja(filaBase()));
      expect(r.desenlace, DesenlaceLiberacion.registrada);
      expect(envios, 1);
    });

    test('el inspector cancela la confirmación → no se envía', () async {
      var envios = 0;
      final r = await flujoLiberacion(
        verificar: () async => const ResultadoVerificacion(TipoVerificacion.listo),
        confirmar: () async => false,
        enviar: () async {
          envios++;
          return okServidor();
        },
      );
      expect(r.desenlace, DesenlaceLiberacion.cancelada);
      expect(envios, 0);
    });
  });

  group('Ventana entre la última consulta y el envío', () {
    test('confirmación lenta (> 20 s) y PCP cambia mientras tanto → se reverifica y se bloquea', () async {
      var t = DateTime(2026, 11, 21, 11, 0, 0);
      var llamadas = 0, envios = 0;
      final cambiada = filaBase()..[9] = '3';
      final r = await flujoLiberacion(
        reloj: () => t,
        verificar: () async {
          llamadas++;
          return evaluarVersion(abierta, abierta.filas.first, llamadas == 1 ? abierta : hoja(cambiada));
        },
        confirmar: () async {
          t = t.add(const Duration(seconds: 45)); // el inspector tardó en confirmar
          return true;
        },
        enviar: () async {
          envios++;
          return okServidor();
        },
      );
      expect(llamadas, 2);
      expect(r.desenlace, DesenlaceLiberacion.bloqueadaModificada);
      expect(r.verificacion!.cambiosPcp.single.nombre, 'CANT');
      expect(envios, 0);
    });

    test('confirmación rápida → una sola verificación', () async {
      var llamadas = 0;
      final r = await flujoLiberacion(
        reloj: () => DateTime(2026),
        verificar: () async {
          llamadas++;
          return const ResultadoVerificacion(TipoVerificacion.listo);
        },
        confirmar: () async => true,
        enviar: () async => okServidor(),
      );
      expect(llamadas, 1);
      expect(r.desenlace, DesenlaceLiberacion.registrada);
    });

    for (final code in ['SOLICITUD_MODIFICADA', 'SOLICITUD_NO_ENCONTRADA', 'CONFLICTO', 'IDENTIFICACION_AMBIGUA']) {
      test('PCP cambia después de la última consulta → el servidor rechaza $code → se cierra el formulario', () async {
        final (r, envios) = await correr(abierta, hoja(filaBase()),
            servidor: () => LiberacionResult(false, code, 'PCP modificó esta solicitud.', const [], const [], ''));
        expect(envios, 1);
        expect(r.desenlace, DesenlaceLiberacion.rechazadaCerrarFormulario);
        expect(r.cerrarFormulario, isTrue);
      });
    }

    test('la app envía la huella y los valores previos de la versión ABIERTA (el servidor compara dentro del bloqueo)', () async {
      Map<String, dynamic>? enviado;
      final cfg = AppConfig()
        ..url = 'https://script.google.com/macros/s/prueba/exec'
        ..key = 'k';
      final api = ApiClient(cfg);
      final r = await http.runWithClient(
        () => api.liberar(
            s: abierta.filas.first, d: abierta, cantLiberada: 2, cantObservada: 0, fecha: '2026-11-21', hora: '11:00',
            inspector: 'Jesús Ccala', observacion: ''),
        () => MockClient((req) async {
          enviado = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'ok': false, 'code': 'SOLICITUD_MODIFICADA', 'message': 'PCP modificó esta solicitud.'}), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
      expect(enviado!['huella'], 'h1');
      expect(enviado!['id'], 'sol-1');
      expect(enviado!['previo'], {'lib': '', 'obs': ''});
      // Etapa 2: la app envía las 16 columnas de PCP verificadas y su orden (el backend compara dentro del bloqueo).
      final pcp = Map<String, dynamic>.from(enviado!['pcp'] as Map);
      expect(pcp.length, 16);
      expect(pcp['CANT'], '2');
      expect(pcp['CLIENTE'], 'COMPAÑIA MINERA');
      expect(pcp.keys, isNot(contains('CANTIDAD LIBERADA')));
      expect((enviado!['pcpOrden'] as List).first, 'FECHA');
      expect(enviado!['app'], '1.9.0', reason: 'versión para la actualización coordinada');
      expect(enviado!.containsKey('ins'), isTrue);
      expect(r.ok, isFalse);
      expect(codigosCerrarFormulario.contains(r.code), isTrue);
    });
  });

  test('SyncEngine registra cuándo EMPEZÓ la consulta confirmada (datos frescos)', () {
    fakeAsync((fa) {
      final inicio = DateTime(2026, 11, 21, 11, 0, 0);
      final s = SyncEngine(
        reloj: () => inicio.add(fa.elapsed),
        consultar: (b) async {
          await Future<void>.delayed(const Duration(seconds: 3));
          return {'ok': true, 'datosVersion': 'v1', 'filas': <Map<String, dynamic>>[]};
        },
        alAplicar: (_, __) {},
      );
      s.iniciar();
      fa.elapse(const Duration(seconds: 4));
      expect(s.inicioUltimaOk, inicio);
      expect(s.ultimaOk, inicio.add(const Duration(seconds: 3)));
      s.detener();
    });
  });

  group('Etapa 2 (lado app)', () {
    test('mapa de PCP: 16 columnas, sin las 8 de Calidad, en orden y con nombres normalizados', () {
      final (m, orden) = mapaPcp(abierta, abierta.filas.first);
      expect(m.length, 16);
      expect(orden, [for (final e in encabezados) if (!calidad.contains(e.$2)) e.$1]);
      expect(m['HORA SOLICITUD'], '8:00');
    });

    test('encabezados repetidos se distinguen con « #2»', () {
      final d = SheetData.fromJson({
        'ok': true, 'hoja': {'nombre': '2026'}, 'config': {},
        'columnas': [
          {'indice': 0, 'nombre': 'OT', 'campo': 'OT'},
          {'indice': 1, 'nombre': 'NOTA', 'campo': null},
          {'indice': 2, 'nombre': 'NOTA', 'campo': null},
        ],
        'campos': {'OT': 0},
        'filas': [{'id': 'a', 'fila': 2, 'huella': 'h', 'lista': true, 'nuevo': false, 'v': ['1', 'x', 'y']}],
      });
      final (m, orden) = mapaPcp(d, d.filas.first);
      expect(orden, ['OT', 'NOTA', 'NOTA #2']);
      expect(m['NOTA #2'], 'y');
    });

    test('el servidor escribió pero detectó cambios de PCP durante la escritura → «registrada con alerta»', () async {
      final (r, envios) = await correr(abierta, hoja(filaBase()),
          servidor: () => LiberacionResult(false, 'MODIFICADA_DURANTE_ESCRITURA', 'La liberación SE REGISTRÓ…', const [], const [], 'Liberado',
              escrita: true));
      expect(envios, 1);
      expect(r.desenlace, DesenlaceLiberacion.registradaConAlerta);
      expect(r.cerrarFormulario, isTrue);
    });

    test('la respuesta del servidor con «escrita: true» se interpreta como escrita', () async {
      final cfg = AppConfig()
        ..url = 'https://script.google.com/macros/s/prueba/exec'
        ..key = 'k';
      final r = await http.runWithClient(
        () => ApiClient(cfg).liberar(
            s: abierta.filas.first, d: abierta, cantLiberada: 2, cantObservada: 0, fecha: '2026-11-21', hora: '11:00',
            inspector: 'Jesús Ccala', observacion: ''),
        () => MockClient((req) async => http.Response(
            jsonEncode({'ok': false, 'code': 'MODIFICADA_DURANTE_ESCRITURA', 'escrita': true, 'message': 'x'}), 200,
            headers: {'content-type': 'application/json; charset=utf-8'})),
      );
      expect(r.escrita, isTrue);
      expect(r.ok, isFalse);
    });

    test('un rechazo (APP_DESACTUALIZADA, SOLICITUD_MODIFICADA) nunca se interpreta como escrito', () async {
      for (final code in ['APP_DESACTUALIZADA', 'SOLICITUD_MODIFICADA', 'CONFLICTO']) {
        final cfg = AppConfig()
          ..url = 'https://script.google.com/macros/s/prueba/exec'
          ..key = 'k';
        final r = await http.runWithClient(
          () => ApiClient(cfg).liberar(
              s: abierta.filas.first, d: abierta, cantLiberada: 2, cantObservada: 0, fecha: '2026-11-21', hora: '11:00',
              inspector: 'Jesús Ccala', observacion: ''),
          () => MockClient((req) async => http.Response(jsonEncode({'ok': false, 'code': code, 'message': 'x'}), 200,
              headers: {'content-type': 'application/json; charset=utf-8'})),
        );
        expect(r.escrita, isFalse, reason: code);
      }
    });
  });

  group('v1.6 · Escrituras interrumpidas (Google Sheets falla durante la escritura)', () {
    Future<LiberacionResult> respuestaApi(Map<String, dynamic> j, {String? recupera, void Function(Map<String, dynamic>)? ver}) {
      final cfg = AppConfig()
        ..url = 'https://script.google.com/macros/s/prueba/exec'
        ..key = 'k';
      return http.runWithClient(
        () => ApiClient(cfg).liberar(
            s: abierta.filas.first, d: abierta, cantLiberada: 1, cantObservada: 0, fecha: '2026-11-21', hora: '11:00',
            inspector: 'Jesús Ccala', observacion: '', recuperaOperacion: recupera),
        () => MockClient((req) async {
          if (ver != null) ver(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
    }

    const idOp = '3a0ba1b3-1111-4222-8333-944455556666';
    final parcial = {
      'ok': false, 'code': 'ESCRITURA_PARCIAL', 'message': 'La escritura en el Excel quedó INCOMPLETA.',
      'idOperacion': idOp, 'fila': 2730, 'celdasEscritas': ['CANT_LIB'], 'celdasNoEscritas': ['ESTADO', 'FECHA_LIB'], 'escrituraParcial': true,
    };

    test('la respuesta ESCRITURA_PARCIAL trae ID y celdas escritas / no escritas, y no se toma como escrita', () async {
      final r = await respuestaApi(parcial);
      expect(r.idOperacion, idOp);
      expect(r.celdasEscritas, ['CANT_LIB']);
      expect(r.celdasNoEscritas, ['ESTADO', 'FECHA_LIB']);
      expect(r.escrita, isFalse);
    });

    test('ESCRITURA_PARCIAL → desenlace «interrumpida», cierra el formulario y NO reintenta (1 envío)', () async {
      final r0 = await respuestaApi(parcial);
      final (r, envios) = await correr(abierta, hoja(filaBase()), servidor: () => r0);
      expect(envios, 1);
      expect(r.desenlace, DesenlaceLiberacion.interrumpida);
      expect(r.cerrarFormulario, isTrue);
    });

    test('ESCRITURA_FALLIDA (nada escrito) → no cierra el formulario y no reintenta', () async {
      final r0 = await respuestaApi({'ok': false, 'code': 'ESCRITURA_FALLIDA', 'message': 'No se escribió ninguna celda', 'idOperacion': idOp});
      final (r, envios) = await correr(abierta, hoja(filaBase()), servidor: () => r0);
      expect(envios, 1);
      expect(r.desenlace, DesenlaceLiberacion.fallidaSinEscritura);
      expect(r.cerrarFormulario, isFalse);
    });

    final pendiente = {
      'ok': false, 'code': 'OPERACION_INTERRUMPIDA_PENDIENTE', 'message': 'Esta solicitud tiene una liberación interrumpida sin resolver.',
      'operacionesPendientes': [
        {'idOperacion': idOp, 'resultado': 'ESCRITURA_PARCIAL', 'registradoEn': '2026-11-21T10:00:00', 'inspector': 'Jesús Ccala',
          'detalle': 'Operación $idOp · INTERRUMPIDA'},
      ],
    };

    test('operación pendiente sin confirmación del inspector → no se envía nada más', () async {
      final r0 = await respuestaApi(pendiente);
      expect(r0.pendientes.single.idOperacion, idOp);
      var recuperaciones = 0;
      final r = await flujoLiberacion(
        verificar: () async => const ResultadoVerificacion(TipoVerificacion.listo),
        confirmar: () async => true,
        enviar: () async => r0,
        confirmarRecuperacion: (_) async => false,
        enviarRecuperacion: (_) async {
          recuperaciones++;
          return okServidor();
        },
      );
      expect(recuperaciones, 0);
      expect(r.envios, 1);
      expect(r.desenlace, DesenlaceLiberacion.pendienteRecuperacion);
    });

    test('el inspector completa la operación → un solo envío adicional con el ID exacto', () async {
      final r0 = await respuestaApi(pendiente);
      final usados = <String>[];
      final r = await flujoLiberacion(
        verificar: () async => const ResultadoVerificacion(TipoVerificacion.listo),
        confirmar: () async => true,
        enviar: () async => r0,
        confirmarRecuperacion: (p) async => p.pendientes.isNotEmpty,
        enviarRecuperacion: (id) async {
          usados.add(id);
          return okServidor();
        },
      );
      expect(usados, [idOp]);
      expect(r.envios, 2);
      expect(r.desenlace, DesenlaceLiberacion.recuperada);
      expect(r.cerrarFormulario, isTrue);
    });

    test('si la recuperación vuelve a fallar a mitad, se informa como interrumpida (sin tercer envío)', () async {
      final r0 = await respuestaApi(pendiente);
      final rp = await respuestaApi(parcial);
      var n = 0;
      final r = await flujoLiberacion(
        verificar: () async => const ResultadoVerificacion(TipoVerificacion.listo),
        confirmar: () async => true,
        enviar: () async => r0,
        confirmarRecuperacion: (_) async => true,
        enviarRecuperacion: (_) async {
          n++;
          return rp;
        },
      );
      expect(n, 1);
      expect(r.desenlace, DesenlaceLiberacion.interrumpida);
    });

    test('recuperaOperacion se envía SOLO cuando se indica', () async {
      Map<String, dynamic>? normal, recup;
      await respuestaApi({'ok': true}, ver: (b) => normal = b);
      await respuestaApi({'ok': true}, recupera: idOp, ver: (b) => recup = b);
      expect(normal!.containsKey('recuperaOperacion'), isFalse);
      expect(recup!['recuperaOperacion'], idOp);
    });
  });
}
