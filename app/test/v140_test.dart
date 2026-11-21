// Pruebas v1.4.0: resumen de pendientes, períodos, reporte PDF/Excel, diagnóstico sin credenciales.
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/prefs.dart';
import 'package:comesa_qc/reporte.dart';
import 'package:comesa_qc/screens/diagnostico.dart';
import 'package:comesa_qc/widgets/pendientes_modal.dart';
import 'package:excel/excel.dart' as xl;
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> hoja({required List<List<String>> filas}) => {
      'ok': true,
      'backend': '1.4.0',
      'modo': 'PRODUCCION',
      'hoja': {'nombre': '2026'},
      'columnas': [
        {'indice': 0, 'nombre': 'FECHA', 'campo': 'FECHA'},
        {'indice': 1, 'nombre': 'HORA SOLICITUD', 'campo': 'HORA_SOL'},
        {'indice': 2, 'nombre': 'OT', 'campo': 'OT'},
        {'indice': 3, 'nombre': 'Codigo', 'campo': 'CODIGO'},
        {'indice': 4, 'nombre': 'CANT', 'campo': 'CANT'},
        {'indice': 5, 'nombre': 'ESTADO', 'campo': 'ESTADO'},
      ],
      'campos': {'FECHA': 0, 'HORA_SOL': 1, 'OT': 2, 'CODIGO': 3, 'CANT': 4, 'ESTADO': 5},
      'config': {'estadoLiberado': 'Liberado', 'estadoObservado': 'Observado', 'estadosPendientes': ['', 'Por Liberar']},
      'filas': [
        for (var i = 0; i < filas.length; i++)
          {'id': 'id$i', 'fila': i + 2, 'huella': 'h$i', 'lista': true, 'nuevo': false, 'v': filas[i], 'd': '2026-11-20 16:05:00', 'b': false}
      ],
    };

/// Respuesta de ejemplo del backend (estructura real de action=dashboard; datos ficticios SOLO para la prueba).
Map<String, dynamic> dashboardMuestra() => {
      'ok': true, 'version': '1.4.0', 'modo': 'PRODUCCION', 'generado': '2026-11-20 18:00:00', 'corte': '2026-11-20 17:59:58',
      'fuente': {'archivo': 'Calidad - Solictud de Liberacion', 'id': 'X', 'hoja': '2026', 'ultimaFila': 10, 'modo': 'PRODUCCION'},
      'filtros': {'desde': '2026-11-01', 'hasta': '2026-11-20', 'proceso': 'MONTAJE'},
      'periodo': {'desde': '2026-11-01', 'hasta': '2026-11-20', 'todo': false},
      'definiciones': {'universo': 'U', 'pctLiberacion': 'L ÷ U'},
      'kpi': {'total': 10, 'liberadas': 7, 'observadas': 2, 'pendientes': 1, 'otros': 0, 'pctLiberacion': 70.0, 'pctObservacion': 20.0,
        'liberadasConObsParcial': 1, 'pendientesAntiguas': 1, 'atendidasPeriodo': 9, 'tiempoAtencionPromH': 5.5, 'tiempoAtencionMedianaH': 4.0, 'tiempoAtencionMuestra': 8},
      'graficos': {
        'estados': [{'k': 'LIBERADO', 'v': 7}, {'k': 'OBSERVADO', 'v': 2}, {'k': 'PENDIENTE', 'v': 1}, {'k': 'OTRO', 'v': 0}],
        'liberacionesDia': [{'k': '2026-11-19', 'v': 3}, {'k': '2026-11-20', 'v': 4}],
        'liberacionesSemana': [{'k': '2026-11-16', 'v': 7}],
        'liberacionesMes': [{'k': '2026-11', 'v': 7}],
        'tendenciaMes': [{'k': '2026-10', 'v': 20}, {'k': '2026-11', 'v': 7}],
        'tendenciaObservadasMes': [{'k': '2026-11', 'v': 2}],
        'porInspector': [{'k': 'DMIRANDA', 'n': 'D.Miranda', 'v': 5, 'conRegistro': true}, {'k': '', 'n': 'SIN REGISTRO', 'v': 2, 'conRegistro': false}],
        'porProceso': [{'k': 'MONTAJE', 'n': 'Montaje', 'total': 10, 'LIBERADO': 7, 'OBSERVADO': 2, 'PENDIENTE': 1, 'OTRO': 0}],
        'porCliente': [{'k': 'C', 'n': 'Cliente → Ñandú', 'total': 10, 'LIBERADO': 7, 'OBSERVADO': 2, 'PENDIENTE': 1, 'OTRO': 0}],
        'antiguedad': [{'k': 'MENOS_24', 'n': '< 24 h', 'v': 0}, {'k': 'MAS_72', 'n': '> 72 h', 'v': 1}],
        'observadasSemana': [], 'observadasMes': [{'k': '2026-11', 'v': 2}],
      },
      'pendientes': {'total': 1, 'tramos': {'MENOS_24': 0, 'H24_48': 0, 'H48_72': 0, 'MAS_72': 1, 'SIN_DATO': 0},
        'lista': [{'ot': '0598-2026', 'codigo': 'X-1', 'proceso': 'Montaje', 'solicitante': 'C. Suarez', 'fecha': '15/11', 'hora': '08:00', 'horas': 130.5, 'tramo': 'MAS_72'}]},
      'auditoria': {'horaRealVerificadas': 0, 'horaRealNoVerificables': 10, 'comparadas': 1, 'mayor30': 1, 'mayor60': 1, 'mayor120': 0, 'promedioMin': 65,
        'distribucion': [], 'lista': [{'ot': '0598-2026', 'codigo': 'X-1', 'solicitante': 'C. Suarez', 'declarada': '20/11 15:00', 'detectado': '2026-11-20 16:05:00', 'difMin': 65}],
        'nota': 'Diferencia = detección − declarada. No es la hora real de registro.'},
      'calidad': {'atendidasSinFechaLib': 1, 'variantesInspector': 3, 'inspectoresAgrupados': 1},
      'opciones': {},
    };

void main() {
  group('Resumen de pendientes al iniciar', () {
    test('una falla de conexión NUNCA se muestra como «0 pendientes»', () {
      expect(modoResumen(data: null, confirmadoConServidor: false, sincronizando: false), ModoResumen.sinDatos);
      expect(modoResumen(data: null, confirmadoConServidor: false, sincronizando: true), ModoResumen.cargando);
      final cero = SheetData.fromJson(hoja(filas: [['20/11', '08:00', '0598-2026', 'X', '1', 'Liberado']]));
      expect(modoResumen(data: cero, confirmadoConServidor: false, sincronizando: false), ModoResumen.sinPendientesNoConfirmado);
      expect(modoResumen(data: cero, confirmadoConServidor: true, sincronizando: false), ModoResumen.sinPendientesConfirmado);
    });

    test('con pendientes: total y orden por antigüedad declarada (cerrar no modifica datos)', () {
      final d = SheetData.fromJson(hoja(filas: [
        ['20/11', '15:00', 'A', 'X', '1', 'Por Liberar'],
        ['17/11', '08:00', 'B', 'Y', '1', ''],
        ['19/11', '10:00', 'C', 'Z', '1', 'Liberado'],
      ]));
      final antes = d.filas.map((s) => s.v.join('|')).toList();
      expect(modoResumen(data: d, confirmadoConServidor: true, sincronizando: false), ModoResumen.conPendientes);
      final ahora = DateTime.utc(2026, 11, 20, 21); // 16:00 Lima
      final l = pendientesOrdenadas(d, ahora);
      expect(l.length, 2);
      expect(d.val(l.first.$1, 'OT'), 'B');
      expect(l.first.$2!.$1.inHours, 80);            // 17/11 08:00 → 20/11 16:00
      expect(l.last.$2!.$1.inMinutes, 60);
      expect(d.filas.map((s) => s.v.join('|')).toList(), antes);
      expect(colorAntiguedad(const Duration(hours: 80)).value, isNot(colorAntiguedad(const Duration(hours: 2)).value));
    });

    test('antigüedad sin hora declarada usa 00:00 y lo indica', () {
      final d = SheetData.fromJson(hoja(filas: [['20/11', '', 'A', 'X', '1', '']]));
      final a = antiguedad(d, d.filas.first, DateTime.utc(2026, 11, 20, 17))!;
      expect(a.$1.inHours, 12);
      expect(a.$2, contains('sin hora'));
    });
  });

  group('Períodos del Dashboard (hora de Lima)', () {
    final hoy = DateTime(2026, 11, 20); // viernes
    test('hoy, semana, mes, mes anterior y año', () {
      expect(rangoPeriodo('hoy', hoy), ('2026-11-20', '2026-11-20'));
      expect(rangoPeriodo('semana', hoy), ('2026-11-16', '2026-11-20'));
      expect(rangoPeriodo('mes', hoy), ('2026-11-01', '2026-11-20'));
      expect(rangoPeriodo('mesAnterior', hoy), ('2026-10-01', '2026-10-31'));
      expect(rangoPeriodo('anio', hoy), ('2026-01-01', '2026-11-20'));
      expect(rangoPeriodo('todo', hoy), ('', ''));
      expect(rangoPeriodo('mesAnterior', DateTime(2026, 1, 15)), ('2025-12-01', '2025-12-31'));
    });
  });

  group('Reporte gerencial', () {
    final d = dashboardMuestra();
    final gen = DateTime(2026, 11, 20, 18, 0);
    test('el resumen ejecutivo usa solo cifras de la respuesta', () {
      final r = resumenEjecutivo(d).join(' ');
      expect(r, contains('10 solicitudes'));
      expect(r, contains('7 liberadas (70.0 %)'));
      expect(r, contains('HORA REAL DE CREACIÓN: NO VERIFICABLE para 10'));
    });
    test('PDF válido (encabezado %PDF) con caracteres fuera de Latin-1 saneados', () async {
      final b = await construirPdf(d, nombresFiltros: const {'proceso': 'Montaje'}, generadoLima: gen);
      expect(String.fromCharCodes(b.take(5)), '%PDF-');
      expect(b.length, greaterThan(3000));
      expect(pdfTxt('a → b ≥ 3 – ok'), 'a -> b >= 3 - ok');
      expect(pdfTxt('Ñandú · Línea'), 'Ñandú · Línea');
    });
    test('Excel de indicadores con hojas y valores reales', () {
      final b = construirExcel(d, nombresFiltros: const {}, generadoLima: gen);
      final x = xl.Excel.decodeBytes(b);
      expect(x.tables.keys, containsAll(['Resumen', 'KPI', 'Estados', 'Inspectores', 'Pendientes', 'Trazabilidad', 'Definiciones']));
      expect(x.tables.keys, isNot(contains('Sheet1')));
      final kpi = x.tables['KPI']!.rows;
      final total = kpi.firstWhere((r) => '${r.first?.value}'.contains('Total de solicitudes'));
      expect(total[1]?.value, isA<xl.IntCellValue>());
      expect((total[1]!.value as xl.IntCellValue).value, 10);
      final resumen = x.tables['Resumen']!.rows.map((r) => r.map((c) => '${c?.value ?? ''}').join('|')).join('\n');
      expect(resumen, contains('2026-11-20 17:59:58'));   // fecha de corte
      expect(resumen, contains('Del 01/11/2026 al 20/11/2026'));
    });
  });

  group('Diagnóstico sin credenciales', () {
    test('oculta APP_KEY, URL del backend, tokens y claves privadas', () {
      const t = 'URL https://script.google.com/macros/s/AKfycbxABC123_-/exec key=SECRETA token: abc '
          '-----BEGIN PRIVATE KEY-----\nMIIE\n-----END PRIVATE KEY----- y APPKEY123';
      final s = sinCredenciales(t, appKey: 'APPKEY123');
      expect(s, isNot(contains('AKfycbxABC123')));
      expect(s, isNot(contains('SECRETA')));
      expect(s, isNot(contains('MIIE')));
      expect(s, isNot(contains('APPKEY123')));
      expect(s, contains('[oculto]'));
    });
  });

  test('textoDuracion', () {
    expect(textoDuracion(const Duration(minutes: 12)), '12 min');
    expect(textoDuracion(const Duration(minutes: 125)), '2 h 5 min');
    expect(textoDuracion(const Duration(hours: 50)), '2 d 2 h');
  });
}

