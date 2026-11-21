// Pruebas v1.6 (fase A): clasificación EXACTA por proceso, contadores, selección recordada y
// modificaciones de PCP (valores anteriores y actuales). Sin backend, sin Excel.
import 'dart:io';

import 'package:comesa_qc/cambios_pcp.dart';
import 'package:comesa_qc/etiquetas_tiempo.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/procesos.dart';
import 'package:comesa_qc/screens/liberar.dart' show cambiosEnFila;
import 'package:comesa_qc/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const cols = ['FECHA', 'HORA_SOL', 'OT', 'CODIGO', 'CANT', 'PROCESO', 'ESTADO', 'CANT_LIB', 'LIB_POR', 'UBICACION'];

Map<String, dynamic> hoja(List<List<String>> filas, {List<String> columnas = cols}) => {
      'ok': true, 'backend': '1.5.0', 'modo': 'PRODUCCION', 'hoja': {'nombre': '2026'},
      'columnas': [for (var i = 0; i < columnas.length; i++) {'indice': i, 'nombre': columnas[i], 'campo': columnas[i]}],
      'campos': {for (var i = 0; i < columnas.length; i++) columnas[i]: i},
      'escrituraHabilitada': true,
      'config': {
        'inspectores': ['A'], 'estadoLiberado': 'Liberado', 'estadoObservado': 'Observado', 'estadosPendientes': ['', 'Por Liberar'],
        // Palabras clave antiguas: ya NO deben influir en la clasificación.
        'palabrasFundicion': ['FUNDICION', 'MODELERIA', 'MOLDEO'],
        'palabrasMetalmecanica': ['MONTAJE', 'MAESTRANZA', 'MECANIZADO', 'TORNERIA'],
      },
      'filas': [
        for (var i = 0; i < filas.length; i++)
          {'id': 'id$i', 'fila': i + 2, 'huella': 'h$i', 'lista': true, 'nuevo': false, 'v': filas[i]},
      ],
    };

/// Los 16 valores DISTINTOS de la columna PROCESO del Excel (lectura del 21/11/2026), tal como se escriben.
const valoresReales = {
  'Acabados - Fundición': Categoria.fundicion,
  'Acabados - Fundicion ': Categoria.fundicion,
  'Montaje': Categoria.metalmecanica,
  'montaje ': Categoria.metalmecanica,
  'Montaje ': Categoria.metalmecanica,
  'montaje': Categoria.metalmecanica,
  'Terceros': Categoria.sinClasificar,
  'Modeleria': Categoria.sinClasificar,
  'Modeleria ': Categoria.sinClasificar,
  '': Categoria.sinClasificar,
  'maestranza': Categoria.sinClasificar,
  'Maestranza': Categoria.sinClasificar,
  'Despacho': Categoria.sinClasificar,
  'Acabados': Categoria.sinClasificar,
  'Torneria': Categoria.sinClasificar,
  'Compra': Categoria.sinClasificar,
  'Montaje: liberar 3pm': Categoria.sinClasificar,
  'Terceros - Pre mecanizado': Categoria.sinClasificar,
  'Almacen': Categoria.sinClasificar,
  'Mestranza': Categoria.sinClasificar,
  'Mecanizado': Categoria.sinClasificar,
  'Marub': Categoria.sinClasificar,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Catálogo exacto de procesos', () {
    test('todas las variantes reales del Excel', () {
      valoresReales.forEach((v, esperado) => expect(clasificarProceso(v), esperado, reason: '«$v»'));
    });

    test('normaliza mayúsculas, tildes, signos y espacios (sin tocar el valor original)', () {
      for (final v in ['  ACABADOS   FUNDICIÓN ', 'acabados-fundicion', 'Acabados_Fundición', 'ACABADOS\nFUNDICION']) {
        expect(clasificarProceso(v), Categoria.fundicion, reason: v);
      }
      for (final v in ['MONTAJE', ' montaje\t', 'Montáje']) {
        expect(clasificarProceso(v), Categoria.metalmecanica, reason: v);
      }
    });

    test('sin palabras sueltas: coincidencias parciales quedan SIN CLASIFICAR', () {
      for (final v in ['Fundición', 'Montaje soldado', 'Pre montaje', 'Acabados fundición extra', 'Mecanizado', 'Fundicion acabados']) {
        expect(clasificarProceso(v), Categoria.sinClasificar, reason: v);
      }
    });

    test('las palabras clave de CONFIG ya no clasifican', () {
      final d = SheetData.fromJson(hoja([
        ['20/11', '08:00', 'A', 'C', '1', 'Modeleria', '', '', '', ''],
        ['20/11', '08:00', 'B', 'C', '1', 'Terceros - Pre mecanizado', '', '', '', ''],
      ]));
      expect(d.filas.map((s) => s.categoria), everyElement(Categoria.sinClasificar));
    });
  });

  group('Contadores', () {
    SheetData datos() => SheetData.fromJson(hoja([
          for (var i = 0; i < 30; i++) ['21/11', '08:00', 'F$i', 'C$i', '1', 'Acabados - Fundición', '', '', '', ''],
          for (var i = 0; i < 5; i++) ['21/11', '09:00', 'M$i', 'C$i', '1', 'Montaje', 'Por Liberar', '', '', ''],
          ['21/11', '09:00', 'X1', 'C', '1', 'Acabados', '', '', '', ''],
          ['21/11', '09:00', 'X2', 'C', '1', '', '', '', '', ''],
          ['21/11', '09:00', 'L1', 'C', '1', 'Montaje', 'Liberado', '1', 'A', ''],     // no pendiente
          ['21/11', '09:00', 'L2', 'C', '1', 'Acabados - Fundición', 'Observado', '', 'A', ''],
        ]));

    test('pendientes por proceso y TODAS = suma exacta (sin duplicar ni perder)', () {
      final d = datos();
      final c = contarPorProceso(pendientesValidas(d));
      expect([c.fundicion, c.metalmecanica, c.sinClasificar, c.todas], [30, 5, 2, 37]);
      expect(c.todas, pendientesValidas(d).length);
      expect(c.todas, d.contar(EstadoQC.pendiente), reason: 'todas las filas de prueba están completas');
    });

    test('cada solicitud pertenece a exactamente una selección (además de TODAS)', () {
      final d = datos();
      for (final s in d.filas) {
        final en = [SeleccionProceso.fundicion, SeleccionProceso.metalmecanica, SeleccionProceso.sinClasificar]
            .where((sel) => enSeleccion(s, sel))
            .length;
        expect(en, 1);
        expect(enSeleccion(s, SeleccionProceso.todas), isTrue);
      }
    });

    test('el filtro de listas usa la misma clasificación', () {
      final d = datos();
      expect(Filtro(estado: EstadoQC.pendiente, categoria: Categoria.fundicion).aplicar(d).length, 30);
      expect(Filtro(estado: EstadoQC.pendiente, categoria: Categoria.sinClasificar).aplicar(d).length, 2);
      // La búsqueda por OT se combina con el proceso.
      expect(Filtro(texto: 'M3', categoria: Categoria.metalmecanica).aplicar(d).single.fila, 35);
      expect(Filtro(texto: 'M3', categoria: Categoria.fundicion).aplicar(d), isEmpty);
    });
  });

  group('Selección recordada', () {
    test('se guarda en el teléfono y se recupera al reabrir', () async {
      SharedPreferences.setMockInitialValues({'pref_inspector': 'Dick Miranda'});
      final a = AppState();
      await a.init();
      expect(a.proceso, SeleccionProceso.todas, reason: 'valor por defecto');
      await a.setProceso(SeleccionProceso.metalmecanica);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final b = AppState();
      await b.init();
      expect(b.proceso, SeleccionProceso.metalmecanica);
      expect(b.prefs.inspectorActivo, 'Dick Miranda', reason: 'no se pierden otras preferencias');
    });

    test('un valor guardado desconocido vuelve a TODAS', () {
      expect(seleccionDesdeTexto('otra_cosa'), SeleccionProceso.todas);
      expect(seleccionDesdeTexto(null), SeleccionProceso.todas);
    });
  });

  group('Modificaciones de PCP', () {
    final antes = SheetData.fromJson(hoja([
      ['20/11', '08:00', '0598-2026', '1106-114-R', '2', 'Acabados - Fundición', '', '', '', 'Patio 1'],
      ['20/11', '08:30', '0599-2026', '1106-115-R', '1', 'Montaje', '', '', '', ''],
    ]));

    test('registra valores anteriores y actuales solo de columnas de PCP', () {
      final despues = SheetData.fromJson(hoja([
        ['20/11', '08:00', '0598-2026', '1106-114-R', '4', 'Acabados - Fundición', '', '', '', 'Patio 3'], // PCP cambió CANT y UBICACION
        ['20/11', '08:30', '0599-2026', '1106-115-R', '1', 'Montaje', 'Liberado', '1', 'A', ''],          // solo Calidad
      ]));
      final c = detectarCambiosPcp(antes, despues, DateTime(2026, 11, 21, 10, 40));
      expect(c.length, 1);
      expect(c.single.id, 'id0');
      expect(c.single.campos.map((x) => '${x.nombre}:${x.antes}>${x.despues}'), ['CANT:2>4', 'UBICACION:Patio 1>Patio 3']);
    });

    test('si cambia la estructura de columnas no se inventan cambios', () {
      final otra = SheetData.fromJson(hoja([
        ['20/11', '08:00', '0598-2026', '1106-114-R', '9', 'Montaje', '', '', '', '', 'extra'],
      ], columnas: [...cols, 'NUEVA']));
      expect(detectarCambiosPcp(antes, otra, DateTime(2026)), isEmpty);
    });

    test('registro local: se conserva, limita y filtra por solicitud', () async {
      final dir = await Directory.systemTemp.createTemp('qc_cambios_');
      final r = RegistroCambiosPcp(directorio: () async => dir);
      CambioPcp cambio(String id, DateTime t) => CambioPcp(
          id: id, fila: 2, ot: 'OT', codigo: 'C', recibidoEn: t, detectadoServidor: '2026-11-21 10:35:00',
          campos: const [CambioCampo('CANT', '2', '4')]);
      await r.agregar([cambio('a', DateTime(2026, 11, 21)), cambio('b', DateTime(2026, 11, 21))], ahora: DateTime(2026, 11, 21));
      final r2 = RegistroCambiosPcp(directorio: () async => dir);
      await r2.cargar();
      expect(r2.de('a').single.campos.single.despues, '4');
      expect(r2.de('a').single.detectadoServidor, '2026-11-21 10:35:00');
      await r2.agregar([cambio('c', DateTime(2027, 2, 28))], ahora: DateTime(2027, 3, 1)); // > 60 días
      expect(r2.de('a'), isEmpty);
      expect(r2.total, 1);
      await dir.delete(recursive: true);
    });

    test('cambios mientras se registra: compara la fila con la que se abrió el formulario', () {
      final ahora = SheetData.fromJson(hoja([
        ['20/11', '08:00', '0598-2026', '1106-114-R', '3', 'Acabados - Fundición', 'Liberado', '2', 'A', 'Patio 1'],
      ]));
      final c = cambiosEnFila(antes, antes.filas[0], ahora, ahora.filas[0]);
      expect(c.map((x) => x.nombre), ['CANT'], reason: 'ESTADO, CANT_LIB y LIB_POR son de Calidad: no cuentan');
    });
  });

  group('Historial: formato DD/MM/AAAA y HH:mm', () {
    test('fechas', () {
      expect(fmtFechaDMA('2026-11-21'), '21/11/2026');
      expect(fmtFechaDMA('2026-1-5'), '05/01/2026');
      expect(fmtFechaDMA('5/1/2026'), '05/01/2026');
      expect(fmtFechaDMA('texto libre'), 'texto libre', reason: 'no se inventa una fecha');
    });
    test('horas', () {
      expect(fmtHoraHM('9:05'), '09:05');
      expect(fmtHoraHM('10:15'), '10:15');
      expect(fmtHoraHM('10:14:53'), '10:14');
      expect(fmtHoraHM('—'), '—');
    });
  });
}
