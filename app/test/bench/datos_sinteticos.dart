// Datos SINTÉTICOS con la forma de la respuesta real del backend (hoja 2026: 2 764 filas,
// ~1,36 MB). No contienen datos de PCP: textos inventados con tildes y longitudes similares.
import 'dart:convert';

const columnasSinteticas = [
  'FECHA', 'HORA', 'OT', 'ITEM', 'CODIGO', 'DESCRIPCION', 'CLIENTE', 'ALEACION', 'PROCESO', 'CANT', 'PESO',
  'UBICACION', 'SOLICITANTE', 'ESTADO', 'CANT_LIB', 'CANT_OBS', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS',
  'PESO_LIB', 'PRIORIDAD',
];

Map<String, dynamic> respuestaSintetica({int filas = 2764}) {
  const procesos = ['Acabados - Fundición', 'Montaje', 'Maestranza', 'Moldeo', 'Tratamiento térmico'];
  const estados = ['Liberado', 'Observado', '', 'Por Liberar', 'Liberado', 'Liberado'];
  const clientes = ['Minera Andina S.A.', 'Cementos del Sur', 'Fundición Pacífico', 'Energía Norte SAC'];
  return {
    'ok': true,
    'version': '1.5.0',
    'backend': '1.5.0',
    'modo': 'PRODUCCION',
    'serverTime': '2026-11-21T09:00:00-05:00',
    'datosVersion': 'm1.v1',
    'hoja': {'nombre': '2026'},
    'columnas': [
      for (var i = 0; i < columnasSinteticas.length; i++)
        {'indice': i, 'nombre': columnasSinteticas[i], 'campo': columnasSinteticas[i]},
    ],
    'campos': {for (var i = 0; i < columnasSinteticas.length; i++) columnasSinteticas[i]: i},
    'escrituraHabilitada': true,
    'config': {
      'inspectores': ['Inspector Uno', 'Inspector Dos'],
      'estadoLiberado': 'Liberado',
      'estadoObservado': 'Observado',
      'estadosPendientes': ['', 'Por Liberar'],
      'palabrasFundicion': ['FUNDICION', 'MODELERIA', 'MOLDEO'],
      'palabrasMetalmecanica': ['MONTAJE', 'MAESTRANZA'],
    },
    'resumen': {'liberacionesHoy': 3},
    'filas': [
      for (var i = 0; i < filas; i++)
        {
          'id': 'id${i.toString().padLeft(6, '0')}',
          'k': 'k$i',
          'fila': i + 2,
          'huella': 'h${(i * 7919).toRadixString(16)}',
          'lista': true,
          'nuevo': i % 97 == 0,
          'd': '2026-11-${(i % 28 + 1).toString().padLeft(2, '0')} 08:${(i % 60).toString().padLeft(2, '0')}:00',
          'b': i < 2700,
          'm': '',
          'v': [
            '${i % 28 + 1}/11/2026', '${7 + i % 11}:${(i % 60).toString().padLeft(2, '0')}',
            '${(i % 900).toString().padLeft(4, '0')}-2026', '${i % 12 + 1}', '11${i % 90}-1${i % 50}-R',
            'Pieza fundida de acero al manganeso número $i', clientes[i % clientes.length], 'ASTM A128 Gr. ${'BCD'[i % 3]}',
            procesos[i % procesos.length], '${i % 20 + 1}', '${(i % 500) + 12}.5', 'Patio ${i % 6 + 1}',
            'Planificación PCP', estados[i % estados.length], '${i % 20}', '${i % 3}', '${i % 28 + 1}/11/2026',
            '${8 + i % 10}:15', 'Inspector ${i % 2 == 0 ? 'Uno' : 'Dos'}', i % 9 == 0 ? 'Rechupe en mazarota lado B' : '',
            '${(i % 500) + 10}', i % 13 == 0 ? 'ALTA' : '',
          ],
        },
    ],
  };
}

String jsonSintetico({int filas = 2764}) => jsonEncode(respuestaSintetica(filas: filas));
