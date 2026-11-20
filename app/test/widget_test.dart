import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/state.dart';
import 'package:flutter_test/flutter_test.dart';

// Pruebas de la lógica del visor con la estructura real del Excel (hoja 2026).
Map<String, dynamic> _json() => {
      'ok': true,
      'version': '1.0.0',
      'modo': 'PRUEBA',
      'hoja': {'nombre': '2026'},
      'columnas': [
        {'indice': 0, 'nombre': 'FECHA', 'campo': 'FECHA'},
        {'indice': 1, 'nombre': 'OT', 'campo': 'OT'},
        {'indice': 2, 'nombre': 'Codigo', 'campo': 'CODIGO'},
        {'indice': 3, 'nombre': 'CANT', 'campo': 'CANT'},
        {'indice': 4, 'nombre': 'PROCESO', 'campo': 'PROCESO'},
        {'indice': 5, 'nombre': 'ESTADO', 'campo': 'ESTADO'},
        {'indice': 6, 'nombre': 'PRIORIDAD', 'campo': null},
      ],
      'campos': {'FECHA': 0, 'OT': 1, 'CODIGO': 2, 'CANT': 3, 'PROCESO': 4, 'ESTADO': 5},
      'escrituraHabilitada': true,
      'config': {
        'inspectores': ['Jesús Ccala', 'Dick Miranda'],
        'estadoLiberado': 'Liberado',
        'estadoObservado': 'Observado',
        'estadosPendientes': ['', 'Por Liberar'],
        'palabrasFundicion': ['FUNDICION', 'MODELERIA'],
        'palabrasMetalmecanica': ['MONTAJE', 'MAESTRANZA'],
      },
      'resumen': {'liberacionesHoy': 2},
      'filas': [
        {'id': 'a', 'fila': 2, 'huella': 'h1', 'lista': true, 'nuevo': false,
         'v': ['08/06/2026', '0308-2026', '1113-113-R', '2', 'Montaje', 'Observado', '']},
        {'id': 'b', 'fila': 3, 'huella': 'h2', 'lista': true, 'nuevo': true,
         'v': ['20/11/2026', '0597-2026', '1106-114-R', '10', 'Acabados - Fundición', '', 'ALTA']},
        {'id': 'c', 'fila': 4, 'huella': 'h3', 'lista': true, 'nuevo': false,
         'v': ['09/06/2026', '0186-2026', '1129-191M-D', '5', 'montaje ', 'Liberado ', '']},
      ],
    };

void main() {
  test('normaliza encabezados y textos', () {
    expect(normalizar('HORA \nLIBERADA'), 'HORA LIBERADA');
    expect(normalizar('Acabados - Fundición'), 'ACABADOS FUNDICION');
  });

  test('clasifica estado y categoría con las convenciones del Excel', () {
    final d = SheetData.fromJson(_json());
    expect(d.contar(EstadoQC.observado), 1);
    expect(d.contar(EstadoQC.pendiente), 1);
    expect(d.contar(EstadoQC.liberado), 1); // "Liberado " con espacio
    expect(d.filas[1].categoria, Categoria.fundicion);
    expect(d.filas[2].categoria, Categoria.metalmecanica);
    expect(d.nuevas, 1);
  });

  test('filtros, búsqueda y orden', () {
    final d = SheetData.fromJson(_json());
    expect(Filtro(texto: '0597').aplicar(d).single.id, 'b');
    expect(Filtro(campos: {'CODIGO': '191m'}).aplicar(d).single.id, 'c');
    expect(Filtro(categoria: Categoria.metalmecanica).aplicar(d).length, 2);
    expect(Filtro(orden: 'fecha_desc').aplicar(d).first.id, 'b');
    expect(Filtro(soloNuevas: true).aplicar(d).single.id, 'b');
  });
}
