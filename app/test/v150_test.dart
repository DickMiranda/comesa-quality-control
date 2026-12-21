// Pruebas v1.5.0: pendientes agrupados por día, conteos (mismos criterios que el backend) y horario.
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/screens/pendientes.dart';
import 'package:flutter_test/flutter_test.dart';

SheetData datos(List<List<String>> filas) => SheetData.fromJson({
      'ok': true,
      'backend': '1.5.0',
      'modo': 'PRODUCCION',
      'hoja': {'nombre': '2026'},
      'columnas': [
        for (final (i, c) in ['FECHA', 'HORA_SOL', 'OT', 'CODIGO', 'CANT', 'ESTADO', 'PROCESO', 'CLIENTE'].indexed) {'indice': i, 'nombre': c, 'campo': c}
      ],
      'campos': {'FECHA': 0, 'HORA_SOL': 1, 'OT': 2, 'CODIGO': 3, 'CANT': 4, 'ESTADO': 5, 'PROCESO': 6, 'CLIENTE': 7},
      'config': {
        'estadoLiberado': 'Liberado',
        'estadoObservado': 'Observado',
        'estadosPendientes': ['', 'Por Liberar'],
        'horarioNotificaciones': {'inicio': '07:00', 'fin': '18:00', 'zona': 'America/Lima'},
      },
      'filas': [
        for (var i = 0; i < filas.length; i++)
          {'id': 'id$i', 'fila': i + 2, 'huella': 'h$i', 'lista': filas[i][4].isNotEmpty, 'nuevo': false, 'v': filas[i], 'd': '', 'b': true}
      ],
    });

void main() {
  final hoyLima = DateTime(2026, 11, 21, 10, 0);          // sábado 21/11 10:00 Lima
  final ahoraUtc = DateTime.utc(2026, 11, 21, 15, 0);
  final d = datos([
    ['20/11', '09:00', 'A', 'X1', '1', 'Por Liberar', 'Montaje', 'C1'],     // ayer
    ['20/11', '16:00', 'B', 'X2', '1', '', 'Fundicion', 'C2'],              // ayer
    ['21/11', '08:00', 'C', 'X3', '1', 'Por Liberar', 'Montaje', 'C1'],     // hoy
    ['14/11', '07:30', 'D', 'X4', '1', 'Por Liberar', 'Montaje', 'C1'],     // anterior (> 7 días)
    ['18/11', '10:00', 'E', 'X5', '1', 'Por Liberar', 'Montaje', 'C3'],     // anterior (≤ 7 días)
    ['', '', 'F', 'X6', '1', 'Por Liberar', 'Montaje', 'C1'],               // fecha no disponible
    ['31/02', '', 'G', 'X7', '1', 'Por Liberar', 'Montaje', 'C1'],          // fecha inválida → no disponible
    ['26/11', '15:30', 'H', 'X8', '1', 'Por Liberar', 'Montaje', 'C1'],     // posterior a hoy
    ['19/11', '10:00', 'I', 'X9', '1', 'Liberado', 'Montaje', 'C1'],        // liberada: no cuenta
    ['19/11', '10:00', 'J', 'X10', '', 'Por Liberar', 'Montaje', 'C1'],     // incompleta: no cuenta
  ]);
  final l = pendientesReales(d, ahoraUtc);

  test('solo cuentan las pendientes completas (mismo criterio que el backend)', () {
    expect(l.length, 8);
  });

  test('conteos: hoy, ayer, anteriores, sin fecha, posteriores, > 48 h y > 72 h', () {
    final c = contarPendientes(l, hoyLima);
    expect(c.total, 8);
    expect(c.hoy, 1);
    expect(c.ayer, 2);
    expect(c.anteriores, 2);
    expect(c.posteriores, 1);
    expect(c.sinFecha, 2);
    expect(c.hoy + c.ayer + c.anteriores + c.posteriores + c.sinFecha, c.total);
    expect(c.mas72, 2);   // 14/11 07:30 y 18/11 10:00 (73 h)
    expect(c.mas48, 2);
  });

  test('grupos ordenados del más antiguo al más reciente; «Fecha no disponible» al final', () {
    final g = agruparPorDia(l, hoyLima, d: d);
    expect(g.map((x) => x.etiqueta).toList(), [
      'SÁBADO 14/11/2026',
      'MIÉRCOLES 18/11/2026',
      'AYER — 20/11/2026',
      'HOY — 21/11/2026',
      'POSTERIOR A HOY — 26/11/2026',
      'FECHA NO DISPONIBLE',
    ]);
    expect(g[2].items.length, 2);
    expect(d.val(g[2].items.first.s, 'OT'), 'A');           // dentro del día: la más antigua primero
    expect(g.last.items.length, 2);
  });

  test('filtros: hoy, ayer, últimos 7 días, más antiguas, proceso, cliente y búsqueda por OT/código', () {
    int n(List<GrupoDia> g) => g.fold(0, (a, x) => a + x.items.length);
    expect(n(agruparPorDia(l, hoyLima, d: d, filtro: FiltroDia.hoy)), 1);
    expect(n(agruparPorDia(l, hoyLima, d: d, filtro: FiltroDia.ayer)), 2);
    expect(n(agruparPorDia(l, hoyLima, d: d, filtro: FiltroDia.ultimos7)), 4);   // 18, 20, 20, 21
    expect(n(agruparPorDia(l, hoyLima, d: d, filtro: FiltroDia.antiguas)), 1);   // 14/11
    expect(n(agruparPorDia(l, hoyLima, d: d, proceso: 'fundicion')), 1);
    expect(n(agruparPorDia(l, hoyLima, d: d, cliente: 'C3')), 1);
    expect(n(agruparPorDia(l, hoyLima, d: d, texto: 'x3')), 1);
    // v1.9.0 · La búsqueda recorre TODOS los campos y exige todas las palabras (en cualquier orden).
    expect(n(agruparPorDia(l, hoyLima, d: d, texto: 'x2')), 1);
    expect(n(agruparPorDia(l, hoyLima, d: d, texto: 'c3 montaje')), 1);
    expect(n(agruparPorDia(l, hoyLima, d: d, texto: 'fundición')), 1, reason: 'sin tildes');
    expect(n(agruparPorDia(l, hoyLima, d: d, texto: 'montaje zzz')), 0);
  });

  test('fecha declarada estricta: vacía o inválida → null (no se inventa)', () {
    expect(fechaTexto('', 2026), isNull);
    expect(fechaTexto('31/02', 2026), isNull);
    expect(fechaTexto('11:30', 2026), isNull);
    expect(fechaTexto('20/11', 2026), DateTime(2026, 11, 20));
    expect(fechaTexto('5/1/27', 2026), DateTime(2027, 1, 5));
  });

  test('horario de notificaciones: estado y próximo envío', () {
    final h = d.config.horario;
    expect(h.informado, isTrue);
    expect(h.enHorario(DateTime(2026, 11, 21, 6, 59)), isFalse);
    expect(h.enHorario(DateTime(2026, 11, 21, 7, 0)), isTrue);
    expect(h.enHorario(DateTime(2026, 11, 21, 18, 0)), isFalse);
    expect(h.proximoInicio(DateTime(2026, 11, 21, 19, 0)), DateTime(2026, 11, 22, 7, 0));
    expect(h.proximoInicio(DateTime(2026, 11, 21, 5, 0)), DateTime(2026, 11, 21, 7, 0));
    expect(const HorarioNotif().informado, isFalse);
  });
}
