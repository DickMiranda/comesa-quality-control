// Pruebas v1.8.4: subida en paralelo sin duplicados ni pérdidas, medición real (guardado, inicio, confirmación),
// interruptor del enlace en el Excel, aviso «FOTOGRAFÍAS ENVIÁNDOSE» + «IR A PENDIENTES», colores por antigüedad,
// legibilidad en tema claro/oscuro y retiro de funciones administrativas del APK operativo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comesa_qc/evidencias.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/prefs.dart';
import 'package:comesa_qc/theme.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/widgets/recuadro_tiempos.dart';
import 'package:comesa_qc/widgets/recuadro_cantidad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Backend simulado con respuestas que se liberan a mano (para medir simultaneidad).
class BancoLento {
  final archivos = <String, List<int>>{};
  String? estado;
  final llamadas = <Map<String, dynamic>>[];
  final pendientes = <Completer<Map<String, dynamic>>>[];
  final enTelegram = <String>{};
  int enCurso = 0, maxSimultaneos = 0;
  DateTime reloj = DateTime(2026, 11, 26, 10);

  ColaEvidencias cola() => ColaEvidencias(
        subir: (l, fotos) async {
          llamadas.add({'idOperacion': l.idOperacion, 'tipo': l.tipo, 'enlaceExcel': l.enlaceExcel, 'n': fotos.length});
          enCurso++;
          if (enCurso > maxSimultaneos) maxSimultaneos = enCurso;
          final c = Completer<Map<String, dynamic>>();
          pendientes.add(c);
          try {
            return await c.future;
          } finally {
            enCurso--;
          }
        },
        leer: (r) async => archivos[r] ?? (throw Exception('no existe $r')),
        borrar: (r) async => archivos.remove(r),
        guardarEstado: (j) async => estado = j,
        cargarEstado: () async => estado,
        reloj: () => reloj,
      );

  LoteEvidencia lote(String op, String tipo, int n, {bool enlace = false, int? ms, DateTime? creado}) {
    final rutas = [for (var i = 1; i <= n; i++) '/evid/${op}_${tipo}_$i.jpg'];
    for (final r in rutas) {
      archivos[r] = [0xFF, 0xD8, 0xFF, 0xE0, ...utf8.encode(r)];
    }
    return LoteEvidencia(idOperacion: op, idRegistro: 'R-$op', tipo: tipo, codigo: '102-45', ot: '0199-2026', rutas: rutas,
        subidoPor: 'Paul Perez', enlaceExcel: enlace, msGuardado: ms, creado: creado);
  }

  /// Responde a la llamada [i] (ok de Telegram o un error).
  void responder(int i, Map<String, dynamic> r) => pendientes[i].complete(r);
  /// Índice de la llamada de ese tipo (los envíos en paralelo pueden llegar en cualquier orden).
  int de(String tipo) => llamadas.indexWhere((x) => x['tipo'] == tipo);
  /// Como el backend real: la primera llamada de una operación + tipo llega a Telegram; las demás responden «duplicado».
  final telegram = <String>[];
  void responderTodo() {
    for (var i = 0; i < pendientes.length; i++) {
      if (pendientes[i].isCompleted) continue;
      final k = '${llamadas[i]['idOperacion']}|${llamadas[i]['tipo']}';
      final dup = telegram.contains(k);
      if (!dup) telegram.add(k);
      pendientes[i].complete({'ok': true, 'duplicado': dup});
    }
  }
}

Future<void> esperarLlamadas(BancoLento b, int n) async {
  for (var i = 0; i < 200 && b.llamadas.length < n; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  group('P1 · Subida de fotografías: paralela, sin duplicados, ENVIADA solo con confirmación', () {
    test('Liberación y observación de la misma operación se envían A LA VEZ (antes, una tras otra)', () async {
      final b = BancoLento();
      final c = b.cola();
      await c.encolar(b.lote('op1', tipoLiberacion, 3));
      await c.encolar(b.lote('op1', tipoObservacion, 2));
      final f = c.procesar();
      await esperarLlamadas(b, 2);
      expect(b.llamadas.length, 2, reason: 'el segundo lote no espera a que termine el primero');
      expect(b.maxSimultaneos, 2);
      expect(c.lotes.every((l) => l.etiqueta == 'ENVIANDO'), isTrue, reason: 'estado real mientras sube');
      b.responder(1, {'ok': true});
      b.responder(0, {'ok': true});
      expect(await f, 2);
      expect(c.lotes.every((l) => l.etiqueta == 'ENVIADA'), isTrue);
      expect(b.archivos, isEmpty, reason: 'las fotos se borran solo tras guardar ENVIADA');
    });

    test('Nunca más de ${ColaEvidencias.kEnviosSimultaneos} envíos simultáneos; todos los lotes terminan', () async {
      final b = BancoLento();
      final c = b.cola();
      for (var i = 0; i < 5; i++) {
        await c.encolar(b.lote('op$i', tipoObservacion, 1));
      }
      final f = c.procesar();
      for (var k = 0; k < 5; k++) {
        await esperarLlamadas(b, k + 1);
        b.responder(k, {'ok': true});
      }
      expect(await f, 5);
      expect(b.maxSimultaneos, lessThanOrEqualTo(2));
      expect(c.lotes.where((l) => l.estado == 'ENVIADO').length, 5);
    });

    test('Un lote falla (sin red) mientras el otro se confirma: ninguno pisa el estado del otro', () async {
      final b = BancoLento();
      final c = b.cola();
      await c.encolar(b.lote('opA', tipoLiberacion, 2));
      await c.encolar(b.lote('opA', tipoObservacion, 1));
      final f = c.procesar();
      await esperarLlamadas(b, 2);
      b.pendientes[b.de(tipoLiberacion)].completeError(Exception('SocketException: sin red'));
      b.responder(b.de(tipoObservacion), {'ok': true});
      await f;
      final lib = c.lotes.firstWhere((l) => l.tipo == tipoLiberacion), obs = c.lotes.firstWhere((l) => l.tipo == tipoObservacion);
      expect(lib.etiqueta, 'PENDIENTE');
      expect(lib.intentos, 1);
      expect(lib.proximoIntento, isNotNull, reason: 'reintento automático con espera');
      expect(b.archivos.keys.where((k) => k.contains(tipoLiberacion)).length, 2, reason: 'sin confirmación no se borra nada');
      expect(obs.etiqueta, 'ENVIADA');
      // Lo guardado en el almacén coincide (lo que leería la tarea de fondo de Android).
      final guardado = (jsonDecode(b.estado!) as List).map((e) => LoteEvidencia.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      expect({for (final l in guardado) l.tipo: l.estado}, {tipoLiberacion: 'PENDIENTE', tipoObservacion: 'ENVIADO'});
    });

    test('App y tarea de fondo a la vez, con envíos en paralelo: cada lote se envía UNA sola vez', () async {
      final b = BancoLento();
      final app = b.cola(), fondo = b.cola();
      await app.encolar(b.lote('opD', tipoLiberacion, 1));
      await app.encolar(b.lote('opD', tipoObservacion, 1));
      final f1 = app.procesar(forzar: true), f2 = fondo.procesar(forzar: true);
      await esperarLlamadas(b, 2);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(b.llamadas.length, 2, reason: 'la reserva con marca única hace ceder al otro ejecutor');
      for (var k = 0; k < 20 && !(b.pendientes.every((c) => c.isCompleted)); k++) {
        b.responderTodo();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future.wait([f1, f2]);
      expect(b.telegram.length, 2, reason: 'Telegram recibe cada lote UNA sola vez');
      await app.cargar();
      expect(app.lotes.every((l) => l.estado == 'ENVIADO'), isTrue);
    });

    test('Medición real: guardado, inicio de la subida y confirmación (desde el toque en GUARDAR)', () async {
      final b = BancoLento();
      final c = b.cola();
      final t0 = b.reloj;
      await c.encolar(b.lote('opM', tipoObservacion, 1, ms: 1850, creado: t0));
      b.reloj = t0.add(const Duration(milliseconds: 1900));
      final f = c.procesar(forzar: true);
      await esperarLlamadas(b, 1);
      b.reloj = t0.add(const Duration(milliseconds: 6400));
      b.responder(0, {'ok': true});
      await f;
      final l = c.lotes.single;
      expect(l.segundosGuardado, closeTo(1.85, 1e-9));
      expect(l.segundosHastaInicio, closeTo(1.9, 1e-9));
      expect(l.segundosHastaConfirmacion, closeTo(6.4, 1e-9));
      final j = LoteEvidencia.fromJson(l.toJson());
      expect(j.msGuardado, 1850, reason: 'la medición sobrevive al cierre de la app');
    });

    test('Liberar: GUARDAR → el backend confirma → fotos a la cola y envío inmediato; aviso con «IR A PENDIENTES»', () {
      final src = File('lib/screens/liberar.dart').readAsStringSync();
      final g = src.substring(src.indexOf('Future<void> _guardar()'), src.indexOf('Future<void> _mostrarDesenlace('));
      // v1.9.0 · Flujo directo (solo para completar una operación interrumpida): fotos antes de la nueva sincronización.
      expect(g.indexOf('_encolarFotos(esc.idOperacion)') < g.indexOf('appState.sync.sincronizar(nueva: true)'), isTrue,
          reason: 'no se espera a recargar la lista para iniciar la subida');
      // v1.9.0 · Flujo normal asíncrono: fotos guardadas con la operación y enviadas SOLO tras la confirmación.
      expect(g.contains('return _guardarAsincrono(lib, obs)'), isTrue);
      final asin = src.substring(src.indexOf('Future<void> _guardarAsincrono('), src.indexOf('Future<void> _guardar()'));
      expect(asin.contains('colaLiberaciones.encolar(op)'), isTrue);
      expect(asin.contains("PlanificadorEvidencias.programar('lib-\$id', retraso:"), isTrue, reason: 'respaldo de Android si se cierra la app, sin competir con la app abierta');
      expect(asin.contains('popUntil((r) => r.isFirst)'), isTrue, reason: 'vuelve de inmediato a la lista');
      expect(g.contains('_t0 = DateTime.now()'), isTrue, reason: 'se mide desde el toque en GUARDAR');
      final aviso = src.substring(src.indexOf('void avisoFotografiasEnviandose('));
      expect(aviso.contains('FOTOGRAFÍAS ENVIÁNDOSE'), isTrue);
      expect(aviso.contains('puede seguir liberando'), isTrue);
      expect(aviso.contains('subiendo en segundo plano'), isTrue);
      expect(aviso.contains("label: 'IR A PENDIENTES'"), isTrue);
      expect(aviso.contains('onPressed: irAPendientes'), isTrue);
      expect(aviso.contains('showDialog'), isFalse, reason: 'aviso breve, sin ventana que obligue a esperar');
      final enc = src.substring(src.indexOf('Future<int> _encolarFotos('), src.indexOf('Future<void> _alerta('));
      expect(enc.contains('PlanificadorEvidencias.programar(lote.id)'), isTrue, reason: 'cola persistente de WorkManager');
      expect(enc.contains('enlaceExcel: tipo == tipoLiberacion && appState.prefs.enlaceExcelLiberar'), isTrue);
      final main = File('lib/main.dart').readAsStringSync();
      expect(main.contains('void irAPendientes()'), isTrue);
      expect(main.contains('popUntil((r) => r.isFirst)'), isTrue, reason: 'cierra formulario y detalle de inmediato');
      expect(main.contains('pestanaPedida.value = 1'), isTrue, reason: 'pestaña 1 = Pendientes');
    });
  });

  group('P2 · Interruptor «Adjuntar enlace fotográfico al Excel al liberar»', () {
    test('Activado por defecto, se guarda en el teléfono y viaja con cada lote', () async {
      SharedPreferences.setMockInitialValues({});
      final p = Preferencias();
      await p.cargar();
      expect(p.enlaceExcelLiberar, isTrue);
      p.enlaceExcelLiberar = false;
      await p.guardar();
      final p2 = Preferencias();
      await p2.cargar();
      expect(p2.enlaceExcelLiberar, isFalse);
      final b = BancoLento();
      final c = b.cola();
      await c.encolar(b.lote('opE', tipoLiberacion, 1, enlace: true));
      await c.encolar(b.lote('opF', tipoLiberacion, 1));
      final f = c.procesar();
      await esperarLlamadas(b, 2);
      b.responder(0, {'ok': true});
      b.responder(1, {'ok': true});
      await f;
      expect({for (final x in b.llamadas) x['idOperacion']: x['enlaceExcel']}, {'opE': true, 'opF': false});
      expect(LoteEvidencia.fromJson({'idOperacion': 'x', 'idRegistro': 'y', 'tipo': tipoLiberacion}).enlaceExcel, isFalse,
          reason: 'lotes guardados por versiones anteriores: sin enlace adicional');
    });

    test('La API envía el interruptor al backend', () {
      final api = File('lib/api.dart').readAsStringSync();
      expect(api.contains("'enlaceExcel': enlaceExcel"), isTrue);
      final aj = File('lib/screens/ajustes.dart').readAsStringSync();
      expect(aj.contains('Adjuntar enlace fotográfico al Excel al liberar'), isTrue);
    });
  });

  group('P3 · Colores de estado (sin alterar el estado real)', () {
    test('Pendiente < 24 h amarillo, ≥ 24 h rojo (cambio exacto a las 24 h); observado rojo intenso; liberado verde', () {
      expect(colorSemaforo(EstadoQC.pendiente, const Duration(hours: 23, minutes: 59)), amarilloPendiente);
      expect(colorSemaforo(EstadoQC.pendiente, const Duration(hours: 24)), rojoPendiente);
      expect(colorSemaforo(EstadoQC.pendiente, const Duration(days: 5)), rojoPendiente);
      expect(colorSemaforo(EstadoQC.observado, const Duration(days: 5)), rojoIntenso);
      expect(colorSemaforo(EstadoQC.liberado, const Duration(days: 5)), verdeComesa);
      expect(rojoIntenso.computeLuminance() < rojoPendiente.computeLuminance(), isTrue, reason: 'observado más intenso');
    });

    test('Las listas se redibujan cada minuto (el color cambia solo al cumplir 24 h)', () {
      for (final f in ['lib/screens/pendientes.dart', 'lib/screens/solicitudes.dart']) {
        final s = File(f).readAsStringSync();
        expect(s.contains('Timer.periodic(const Duration(minutes: 1)'), isTrue, reason: f);
      }
      expect(File('lib/screens/solicitudes.dart').readAsStringSync().contains('colorSemaforo(s.estado, antiguedad('), isTrue);
    });
  });

  group('P4 · Tema claro y oscuro: ningún texto blanco sobre fondo blanco', () {
    double contraste(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
      return (hi + .05) / (lo + .05);
    }

    test('Menús, listas desplegables, ventanas, búsquedas, campos y chips: contraste ≥ 4.5 en los 4 temas', () {
      for (final tema in paletas.keys) {
        for (final br in Brightness.values) {
          final t = buildTheme(br, tema: tema);
          final r = '$tema $br';
          final texto = t.textTheme.bodyMedium!.color!;
          final panel = t.dialogTheme.backgroundColor!;
          expect(contraste(texto, t.scaffoldBackgroundColor), greaterThanOrEqualTo(4.5), reason: '$r fondo');
          expect(contraste(t.popupMenuTheme.textStyle!.color!, t.popupMenuTheme.color!), greaterThanOrEqualTo(4.5), reason: '$r menú');
          expect(contraste(t.dropdownMenuTheme.textStyle!.color!, t.dropdownMenuTheme.menuStyle!.backgroundColor!.resolve({})!),
              greaterThanOrEqualTo(4.5), reason: '$r lista desplegable');
          expect(contraste(t.dialogTheme.titleTextStyle!.color!, panel), greaterThanOrEqualTo(4.5), reason: '$r ventana');
          expect(contraste(t.dialogTheme.contentTextStyle!.color!, panel), greaterThanOrEqualTo(4.5), reason: '$r ventana');
          expect(contraste(texto, t.inputDecorationTheme.fillColor!), greaterThanOrEqualTo(4.5), reason: '$r búsqueda/campo');
          expect(contraste(t.inputDecorationTheme.hintStyle!.color!, t.inputDecorationTheme.fillColor!), greaterThanOrEqualTo(3.0), reason: '$r pista');
          expect(contraste(t.chipTheme.labelStyle!.color!, t.chipTheme.backgroundColor!), greaterThanOrEqualTo(4.5), reason: '$r chip');
          expect(contraste(t.chipTheme.secondaryLabelStyle!.color!, t.chipTheme.selectedColor!), greaterThanOrEqualTo(4.5), reason: '$r chip seleccionado');
          expect(contraste(t.listTileTheme.textColor!, panel), greaterThanOrEqualTo(4.5), reason: '$r lista');
          expect(contraste(t.searchBarTheme.textStyle!.resolve({})!.color!, t.searchBarTheme.backgroundColor!.resolve({})!),
              greaterThanOrEqualTo(4.5), reason: '$r buscador');
          final des = t.popupMenuTheme.labelTextStyle!.resolve({WidgetState.disabled})!.color!;
          expect(des.opacity, lessThan(1), reason: '$r deshabilitado se distingue');
          expect(br == Brightness.light ? texto.computeLuminance() < .2 : texto.computeLuminance() > .5, isTrue,
              reason: '$r: oscuro sobre claro / claro sobre oscuro');
        }
      }
    });

    testWidgets('Texto de estado legible en ambos temas (amarillo oscurecido en claro, rojo intenso aclarado en oscuro)', (t) async {
      late Color enClaro, enOscuro;
      await t.pumpWidget(Theme(data: buildTheme(Brightness.light), child: Builder(builder: (c) {
        enClaro = tonoLegible(c, amarilloPendiente);
        return const SizedBox();
      })));
      await t.pumpWidget(Theme(key: const Key('oscuro'), data: buildTheme(Brightness.dark), child: Builder(builder: (c) {
        enOscuro = tonoLegible(c, rojoIntenso);
        return const SizedBox();
      })));
      expect(contraste(enClaro, Colors.white), greaterThanOrEqualTo(4.5));
      expect(contraste(enOscuro, paletas['comesa']!.tarjetaOscura), greaterThanOrEqualTo(4.5));
    });
  });

  group('P5 · Evidencias: historial de subidas y búsqueda', () {
    test('Dos apartados; búsqueda por código/OT, fecha, ubicación, inspector y tipo; imágenes bajo demanda', () {
      final s = File('lib/screens/evidencias.dart').readAsStringSync();
      expect(s.contains("text: 'Historial de subidas'"), isTrue);
      expect(s.contains("text: 'Búsqueda de evidencias'"), isTrue);
      for (final k in ["'q':", "'desde':", "'hasta':", "'ubicacion':", "'inspector':", "'tipo':"]) {
        expect(s.contains(k), isTrue, reason: k);
      }
      expect(s.contains('getFotoEvidencia'), isTrue, reason: 'las imágenes se piden al abrir cada tarjeta');
    });
  });


  group('1 · Liberación tras editar la solicitud (PDF): verificación SIN la respuesta compartida', () {
    test('La verificación antes de liberar usa la consulta fresca; la sincronización normal no', () async {
      final normal = <String?>[], fresca = <String?>[];
      Map<String, dynamic> resp(String v) => {'ok': true, 'datosVersion': v, 'filas': <Map<String, dynamic>>[], 'columnas': [], 'campos': {}};
      final e = SyncEngine(
        consultar: (b) async { normal.add(b); return resp('v1'); },
        consultarFresco: (b) async { fresca.add(b); return resp('v2'); },
        alAplicar: (_, __) {},
      );
      await e.sincronizar();
      await e.sincronizar(fresco: true);
      await e.sincronizar();
      expect(normal.length, 2);
      expect(fresca.length, 1, reason: 'solo la consulta pedida como fresca salta la caché compartida');
      e.detener();
    });

    test('La app pide fresco=1 al verificar, y tras un rechazo del servidor relee el Excel', () {
      expect(File('lib/api.dart').readAsStringSync().contains("if (fresco) 'fresco': '1'"), isTrue);
      final st = File('lib/state.dart').readAsStringSync();
      expect(st.contains('consultarFresco: (b) => api.getCambios(b, fresco: true'), isTrue);
      final g = st.substring(st.indexOf('Future<bool> obtenerDatosFrescos'));
      expect(g.substring(0, 900).contains('sincronizar(fresco: true)'), isTrue);
      final lib = File('lib/screens/liberar.dart').readAsStringSync();
      final r = lib.substring(lib.indexOf('case DesenlaceLiberacion.rechazadaCerrarFormulario:'));
      expect(r.substring(0, 900).contains('sincronizar(fresco: true)'), isTrue);
    });
  });

  group('2 · Aviso tras guardar y medición separada', () {
    test('Texto exacto «LIBERACIÓN REGISTRADA — FOTOGRAFÍAS ENVIÁNDOSE» con «IR A PENDIENTES»', () {
      final src = File('lib/screens/liberar.dart').readAsStringSync();
      expect(src.contains("'LIBERACIÓN REGISTRADA — FOTOGRAFÍAS ENVIÁNDOSE'"), isTrue);
      expect(src.contains("label: 'IR A PENDIENTES'"), isTrue);
    });
    test('Registro, encolado, inicio y confirmación se miden por separado y sobreviven al cierre de la app', () {
      final l = LoteEvidencia(idOperacion: 'o', idRegistro: 'r', tipo: tipoLiberacion, codigo: 'C', ot: 'O', rutas: const ['/x'], msGuardado: 4200, msEncolado: 35);
      final j = LoteEvidencia.fromJson(l.toJson());
      expect(j.segundosGuardado, 4.2);
      expect(j.segundosEncolado, closeTo(0.035, 1e-9));
    });
  });

  group('4 · Pendientes compacto', () {
    test('La tarjeta muestra solo lote, código, lugar, solicitante, hora del Excel y el recuadro de cantidad', () {
      final src = File('lib/screens/pendientes.dart').readAsStringSync();
      final it = src.substring(src.indexOf('class _Item extends StatelessWidget'));
      final cuerpo = it.substring(0, it.indexOf('\n}\n'));
      // v1.9.0 · Se agregan la DESCRIPCIÓN (una línea) y el avance parcial (lib/obs) para leer mejor la pieza.
      for (final k in ["v('OT')", "v('CODIGO')", "v('UBICACION')", "v('SOLICITADO_POR')", "v('FECHA')", "v('HORA_SOL')", "RecuadroCantidad(cantidad: v('CANT')",
          "v('DESCRIPCION')", "v('CANT_LIB')"]) {
        expect(cuerpo.contains(k), isTrue, reason: k);
      }
      for (final k in ["'CLIENTE'", 'textoHoraDetectado']) {
        expect(cuerpo.contains(k), isFalse, reason: 'no se repite: $k');
      }
    });
    testWidgets('Recuadro de cantidad visible y legible', (t) async {
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: const Scaffold(body: Center(child: RecuadroCantidad(cantidad: '32', color: amarilloPendiente)))));
      expect(find.text('32'), findsOneWidget);
      expect(find.text('CANT'), findsOneWidget);
      final sz = t.getSize(find.byKey(const ValueKey('recuadro_cantidad')));
      expect(sz.height, lessThan(44), reason: 'pequeño, no ocupa demasiado');
    });
  });

  group('5-6 · Tiempos compactos', () {
    test('HORA EXCEL y HORA DETECTADA; sin dato → aviso breve (no se inventan horas)', () {
      final d = SheetData.fromJson({
        'columnas': [{'indice': 0, 'nombre': 'FECHA', 'campo': 'FECHA'}, {'indice': 1, 'nombre': 'HORA', 'campo': 'HORA_SOL'}],
        'campos': {'FECHA': 0, 'HORA_SOL': 1}, 'config': {},
        'filas': [
          {'id': 'a', 'fila': 2, 'huella': 'h', 'lista': true, 'v': ['28/11', '10:00'], 'd': '2026-11-28 10:04:11', 'b': false},
          {'id': 'b', 'fila': 3, 'huella': 'h', 'lista': true, 'v': ['', ''], 'd': '', 'b': true},
        ],
      });
      expect(horaExcel(d, d.filas[0]), '28/11 10:00');
      expect(horaDetectada(d.filas[0]), isNot(contains('no disponible')));
      expect(horaExcel(d, d.filas[1]), 'sin dato en el Excel');
      expect(horaDetectada(d.filas[1]), 'no disponible (ya existía)');
    });
    test('Al FINAL del detalle y del formulario; detalles ocultos inicialmente', () {
      final det = File('lib/screens/detalle.dart').readAsStringSync();
      expect(det.indexOf('RecuadroTiempos(d: d, s: s)') > det.indexOf("'TODOS LOS CAMPOS DEL EXCEL"), isTrue, reason: 'al final');
      expect(det.contains('_ResumenTiempos'), isFalse, reason: 'sin resumen al comienzo');
      final lib = File('lib/screens/liberar.dart').readAsStringSync();
      expect(lib.indexOf('RecuadroTiempos(d: d, s: s)') > lib.indexOf("'GUARDAR LIBERACIÓN'"), isTrue, reason: 'al final del formulario');
      final rt = File('lib/widgets/recuadro_tiempos.dart').readAsStringSync();
      expect(rt.contains('bool _abierto = false;'), isTrue, reason: 'detalles ocultos al inicio');
      expect(rt.contains("'HORA EXCEL'") && rt.contains("'HORA DETECTADA'"), isTrue);
    });
  });

  group('P8 · Fotografías eliminadas en Telegram', () {
    test('La galería no muestra miniaturas antiguas: estado por foto, caché con vigencia y olvido de la foto eliminada', () {
      final s = File('lib/screens/evidencias.dart').readAsStringSync();
      expect(s.contains("code == 'FOTO_ELIMINADA'"), isTrue);
      expect(s.contains('await olvidar(idFoto)'), isTrue, reason: 'borra la copia local (memoria y disco)');
      expect(s.contains('static const vigencia = Duration(minutes: 15)'), isTrue, reason: 'la copia local no se usa indefinidamente');
      expect(s.contains('lastModified()) < vigencia'), isTrue);
      expect(s.contains("'Evidencia no disponible'"), isTrue, reason: 'aviso visible');
      expect(s.contains('Las demás fotografías del registro se conservan'), isTrue);
      expect(s.contains('fotoDisponible(fotos[i]) ? _Foto('), isTrue, reason: 'no se pide la imagen de una foto ELIMINADA');
      expect(s.contains('fotoDisponible(widget.fotos[i])'), isTrue, reason: 'también en el visor a pantalla completa');
    });
  });

  group('P7 · Seguridad: el APK operativo no tiene funciones administrativas ni muestra credenciales', () {
    test('Sin centro de respaldos/restauración, sin conexión técnica ni edición de la lista de inspectores', () {
      expect(File('lib/screens/respaldos.dart').existsSync(), isFalse);
      final todo = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync()).join('\n');
      expect(todo.contains('RespaldosScreen'), isFalse);
      expect(todo.contains("'action': 'respaldos'"), isFalse);
      expect(todo.contains("'action': 'verificarRespaldo'"), isFalse);
      expect(todo.contains('restaurar'), isFalse);
      final aj = File('lib/screens/ajustes.dart').readAsStringSync();
      expect(aj.contains('Clave de la aplicación (APP_KEY)'), isFalse);
      expect(aj.contains('URL del backend'), isFalse);
      expect(aj.contains('setInspectores'), isFalse);
      expect(File('lib/screens/mas.dart').readAsStringSync().contains("'Respaldos'"), isFalse);
    });

    test('Los secretos del backend (Telegram, Google) no están en el código de la app', () {
      final todo = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync()).join('\n');
      expect(RegExp(r'\d{8,10}:[A-Za-z0-9_-]{30,}').hasMatch(todo), isFalse, reason: 'token de bot de Telegram');
      expect(todo.contains('api.telegram.org'), isFalse);
      expect(todo.contains('PRIVATE KEY'), isFalse);
    });
  });
}
