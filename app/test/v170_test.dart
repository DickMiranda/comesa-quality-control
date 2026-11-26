// Pruebas v1.7: clasificación por área, filtros (sin alterar registros), horario de detección,
// apertura inmediata de la ventana de pendientes, números regionales y compatibilidad de lectura.
import 'package:comesa_qc/api.dart' show versionAlMenos;
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/prefs.dart';
import 'package:comesa_qc/procesos.dart';
import 'package:comesa_qc/state.dart';
import 'package:comesa_qc/sync.dart';
import 'package:comesa_qc/widgets/filtro_areas.dart';
import 'package:comesa_qc/widgets/pendientes_modal.dart' show listoParaResumen, pendientesOrdenadas;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const cols = ['FECHA', 'HORA_SOL', 'OT', 'CODIGO', 'CANT', 'PROCESO', 'ESTADO', 'CANT_LIB', 'LIB_POR'];

Map<String, dynamic> hoja(List<List<String>> filas) => {
      'ok': true, 'backend': '1.6.0', 'modo': 'PRODUCCION', 'hoja': {'nombre': '2026'},
      'columnas': [for (var i = 0; i < cols.length; i++) {'indice': i, 'nombre': cols[i], 'campo': cols[i]}],
      'campos': {for (var i = 0; i < cols.length; i++) cols[i]: i},
      'escrituraHabilitada': true,
      'config': {'inspectores': ['A'], 'estadoLiberado': 'Liberado', 'estadoObservado': 'Observado', 'estadosPendientes': ['', 'Por Liberar']},
      'filas': [
        for (var i = 0; i < filas.length; i++) {'id': 'id$i', 'fila': i + 2, 'huella': 'h$i', 'lista': true, 'nuevo': false, 'v': filas[i]},
      ],
    };

/// Valores DISTINTOS de la columna PROCESO en el Excel real (copia del 21/11/2026) → área esperada.
const valoresReales = {
  'Acabados - Fundición': 'acabados', 'Acabados - Fundicion': 'acabados', 'Acabados': 'acabados',
  'Modeleria': 'modeleria', 'Montaje': 'montaje', 'montaje': 'montaje', 'Montaje: liberar 3pm': 'montaje',
  'Maestranza': 'maestranza', 'maestranza': 'maestranza', 'Mestranza': 'maestranza',
  'Torneria': 'torneria', 'Mecanizado': 'mecanizado',
  'Terceros': 'terceros', 'Terceros - Pre mecanizado': 'terceros', 'Almacen': 'almacen',
  'Despacho': 'sinClasificar', 'Compra': 'sinClasificar', 'Marub': 'sinClasificar', '': 'sinClasificar',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Clasificación por área (columna PROCESO)', () {
    test('todas las variantes reales del Excel', () {
      valoresReales.forEach((v, a) => expect(areaDeProceso(v).clave, a, reason: '«$v»'));
    });

    test('variantes de escritura de Fundición son la misma área', () {
      for (final v in ['Acabado-Fundición', 'Acabados Fundición', 'ACABADOS - FUNDICIÓN', 'acabados_fundicion', ' Acabados ', 'Acabado']) {
        expect(areaDeProceso(v).clave, 'acabados', reason: v);
        expect(clasificarProceso(v), Categoria.fundicion, reason: v);
      }
      for (final v in ['Modelería', 'MODELERIA', 'modeleria ']) {
        expect(areaDeProceso(v).clave, 'modeleria', reason: v);
      }
    });

    test('no se adivina: texto parcial o desconocido queda SIN CLASIFICAR', () {
      for (final v in ['Fundición', 'Pre montaje', 'Montaje soldado', 'Mecanizado CNC', 'Acabados fundición extra', 'Calidad']) {
        expect(areaDeProceso(v), areaSinClasificar, reason: v);
      }
    });

    test('Terceros y Almacén quedan fuera del filtro predeterminado de Calidad', () {
      expect(areasElegibles, {'acabados', 'modeleria', 'montaje', 'maestranza', 'torneria', 'mecanizado'});
      expect(areasElegibles.contains('terceros') || areasElegibles.contains('almacen') || areasElegibles.contains('sinClasificar'), isFalse);
    });

    test('cada solicitud está en una sola área y los conteos suman el total', () {
      final d = SheetData.fromJson(hoja([for (final v in valoresReales.keys) ['21/11', '08:00', 'OT', 'C', '1', v, '', '', '']]));
      final c = contarPorArea(d.filas);
      expect(c.values.fold<int>(0, (a, b) => a + b), d.filas.length);
      expect(c['acabados'], 3);
      expect(c['maestranza'], 3);
      expect(c['sinClasificar'], 4);
    });
  });

  group('Filtro de áreas', () {
    test('sector: marca todas sus áreas o las quita', () {
      var sel = <String>{};
      sel = alternarSector(sel, Categoria.fundicion);
      expect(sel, {'acabados', 'modeleria'});
      sel = alternarArea(sel, 'modeleria');
      expect(sel, {'acabados'});
      sel = alternarSector(sel, Categoria.fundicion); // parcial → completa
      expect(sel, {'acabados', 'modeleria'});
      sel = alternarSector(sel, Categoria.fundicion);
      expect(sel, isEmpty);
    });

    test('lo que queda fuera del filtro se informa por sector (no desaparece sin aviso)', () {
      final f = fueraDelFiltro({'acabados': 4, 'montaje': 2, 'terceros': 1, 'almacen': 1, 'sinClasificar': 3}, Set.of(areasElegibles));
      expect(f, {Categoria.excluida: 2, Categoria.sinClasificar: 3});
    });

    test('filtrar NO altera los registros', () {
      final raw = hoja([
        ['21/11', '08:00', 'A', 'C1', '1', 'Acabados', '', '', ''],
        ['21/11', '08:00', 'B', 'C2', '1', 'Terceros', '', '', ''],
        ['21/11', '08:00', 'C', 'C3', '2', 'Montaje', 'Liberado', '2', 'A'],
      ]);
      final d = SheetData.fromJson(raw);
      final antes = [for (final s in d.filas) [...s.v]];
      final f = Filtro(areas: {'acabados'});
      expect(f.aplicar(d).map((s) => s.id), ['id0']);
      expect(Filtro(areas: Set.of(areasElegibles)).aplicar(d).length, 2);
      expect(Filtro().aplicar(d).length, 3, reason: 'sin filtro de área se ve todo');
      expect([for (final s in d.filas) s.v], antes);
      expect(d.filas.length, 3);
    });

    test('ventana de pendientes: solo pendientes de las áreas elegidas, más antigua primero', () {
      final d = SheetData.fromJson(hoja([
        ['20/11/2026', '08:00', 'A', 'C1', '1', 'Acabados', '', '', ''],
        ['21/11/2026', '08:00', 'B', 'C2', '1', 'Terceros', '', '', ''],
        ['19/11/2026', '08:00', 'C', 'C3', '1', 'Montaje', '', '', ''],
        ['18/11/2026', '08:00', 'D', 'C4', '1', 'Montaje', 'Liberado', '1', 'A'],
      ]));
      final l = pendientesOrdenadas(d, DateTime.utc(2026, 11, 21, 15), areas: Set.of(areasElegibles));
      expect(l.map((x) => d.val(x.$1, 'OT')), ['C', 'A']);
    });

    test('la selección se recuerda en el teléfono', () async {
      SharedPreferencesMock.iniciar();
      final a = AppState();
      await a.prefs.cargar();
      expect(a.areasPendientes, areasElegibles, reason: 'predeterminado: áreas elegibles');
      await a.setAreasPendientes({'montaje'});
      await a.setAreasLiberaciones({'acabados', 'modeleria'});
      final b = AppState();
      await b.prefs.cargar();
      expect(b.areasPendientes, {'montaje'});
      expect(b.areasLiberaciones, {'acabados', 'modeleria'});
    });
  });

  group('Horario de detección (hora de Perú)', () {
    const h = HorarioDeteccion(activo: true, inicio: 7 * 60, fin: 18 * 60);
    test('dentro / fuera', () {
      expect(h.dentro(DateTime(2026, 11, 26, 6, 59)), isFalse);
      expect(h.dentro(DateTime(2026, 11, 26, 7, 0)), isTrue);
      expect(h.dentro(DateTime(2026, 11, 26, 17, 59)), isTrue);
      expect(h.dentro(DateTime(2026, 11, 26, 18, 0)), isFalse);
      expect(const HorarioDeteccion(activo: false, inicio: 420, fin: 1080).dentro(DateTime(2026, 11, 26, 2)), isTrue);
    });
    test('horario que cruza la medianoche', () {
      const n = HorarioDeteccion(activo: true, inicio: 22 * 60, fin: 6 * 60);
      expect(n.dentro(DateTime(2026, 11, 26, 23)), isTrue);
      expect(n.dentro(DateTime(2026, 11, 26, 5, 59)), isTrue);
      expect(n.dentro(DateTime(2026, 11, 26, 12)), isFalse);
    });
    test('tiempo hasta el próximo inicio', () {
      expect(h.hastaInicio(DateTime(2026, 11, 26, 6, 30)), const Duration(minutes: 30));
      expect(h.hastaInicio(DateTime(2026, 11, 26, 19, 0)), const Duration(hours: 12));
      expect(h.hastaInicio(DateTime(2026, 11, 26, 9, 0)), Duration.zero);
    });

    test('fuera del horario no hay consultas periódicas; al entrar se reanudan; manual siempre funciona', () {
      fakeAsync((fa) {
        var consultas = 0;
        var dentro = false;
        final s = SyncEngine(
          consultar: (b) async {
            consultas++;
            return {'ok': true, 'filas': <Map<String, dynamic>>[], 'datosVersion': 'v1', 'columnas': [], 'campos': {}};
          },
          alAplicar: (_, __) {},
          enHorario: () => dentro,
          hastaHorario: () => const Duration(hours: 2),
        );
        s.iniciar(); // abrir la app: consulta aunque esté fuera del horario (no se pierde nada)
        fa.elapse(const Duration(seconds: 1));
        expect(consultas, 1);
        fa.elapse(const Duration(minutes: 30));
        expect(consultas, 1, reason: 'fuera del horario: sin consultas cada 60 s');
        s.sincronizar(); // deslizar para actualizar
        fa.elapse(const Duration(seconds: 1));
        expect(consultas, 2);
        dentro = true;
        fa.elapse(const Duration(hours: 2));
        expect(consultas, 3, reason: 'al llegar el inicio del horario se reanuda');
        fa.elapse(const Duration(minutes: 5));
        expect(consultas, 8, reason: 'dentro del horario: cada 60 s');
        s.detener();
      });
    });
  });

  group('Ventana de pendientes: apertura inmediata', () {
    test('con datos guardados se abre sin esperar al servidor', () {
      expect(listoParaResumen(cargandoCache: false, hayDatos: true, respondio: false), isTrue);
      expect(listoParaResumen(cargandoCache: true, hayDatos: true, respondio: false), isFalse, reason: 'aún se lee la caché');
      expect(listoParaResumen(cargandoCache: false, hayDatos: false, respondio: false), isFalse, reason: 'sin datos: espera al servidor');
      expect(listoParaResumen(cargandoCache: false, hayDatos: false, respondio: true), isTrue);
    });

    test('tiempo de clasificación y orden de 2 800 filas (medido)', () {
      final filas = [
        for (var i = 0; i < 2800; i++)
          ['${(i % 28) + 1}/11/2026', '08:00', 'OT$i', 'C$i', '1', valoresReales.keys.elementAt(i % valoresReales.length), i % 9 == 0 ? '' : 'Liberado', '', '']
      ];
      final sw = Stopwatch()..start();
      final d = SheetData.fromJson(hoja(filas));
      final l = pendientesOrdenadas(d, DateTime.utc(2026, 11, 26, 15), areas: Set.of(areasElegibles));
      final ms = sw.elapsedMilliseconds;
      // ignore: avoid_print
      print('2 800 filas: construcción + clasificación + pendientes ordenadas en $ms ms (${l.length} pendientes elegibles)');
      expect(ms, lessThan(3000));
    });
  });

  group('Números con formato regional', () {
    test('parseNum', () {
      final casos = {'1,922.00': 1922.0, '1.922,50': 1922.5, '1,5': 1.5, '0,25': .25, '12,345,678': 12345678.0, '1,922': 1922.0,
        '1.922': 1.922, '7': 7.0, ' 3 ': 3.0, '-2,5': -2.5};
      casos.forEach((t, e) => expect(parseNum(t), e, reason: t));
      for (final t in ['', 'abc', '1,2,3', '1.2.3']) {
        expect(parseNum(t), isNull, reason: t);
      }
    });
  });

  group('Compatibilidad de lectura', () {
    test('POST de lecturas solo con backend 1.7.0 o posterior', () {
      expect(versionAlMenos('1.7.0', '1.7.0'), isTrue);
      expect(versionAlMenos('1.10.0', '1.7.0'), isTrue);
      expect(versionAlMenos('2.0', '1.7.0'), isTrue);
      expect(versionAlMenos('1.6.0', '1.7.0'), isFalse);
      expect(versionAlMenos('1.5.1', '1.7.0'), isFalse);
    });
  });
}

/// Inicializa SharedPreferences en memoria.
class SharedPreferencesMock {
  static void iniciar() => SharedPreferences.setMockInitialValues({});
}
