// Clasificación de solicitudes por la columna PROCESO del Excel PCP.
//
// v1.7 · El Excel tiene UN solo campo con esta información (columna M «PROCESO», el área que solicita).
// No existe una columna de sector: el sector se deduce del área con el catálogo de abajo, aprobado en
// los requerimientos v1.7 (26/11/2026). Coincidencia EXACTA después de normalizar (mayúsculas, sin
// tildes, signos y espacios unificados, y sin la nota que PCP agrega después de «:»). No se buscan
// palabras sueltas dentro del texto: todo valor que no esté en el catálogo —incluido el vacío— queda
// en SIN CLASIFICAR. El Excel no se modifica: la normalización es solo para comparar.
import 'models.dart';

/// Área reconocida (clave estable, nombre visible, sector).
class Area {
  final String clave, nombre;
  final Categoria sector;
  const Area(this.clave, this.nombre, this.sector);
}

const areaSinClasificar = Area('sinClasificar', 'Sin clasificar', Categoria.sinClasificar);

/// Áreas en el orden en que se muestran.
const areas = <Area>[
  Area('acabados', 'Acabados Fundición', Categoria.fundicion),
  Area('modeleria', 'Modelería', Categoria.fundicion),
  Area('montaje', 'Montaje', Categoria.metalmecanica),
  Area('maestranza', 'Maestranza', Categoria.metalmecanica),
  Area('torneria', 'Tornería', Categoria.metalmecanica),
  Area('mecanizado', 'Mecanizado', Categoria.metalmecanica),
  Area('terceros', 'Terceros', Categoria.excluida),
  Area('almacen', 'Almacén', Categoria.excluida),
  areaSinClasificar,
];

final _porClave = {for (final a in areas) a.clave: a};
Area areaPorClave(String clave) => _porClave[clave] ?? areaSinClasificar;

/// Catálogo: valor normalizado → área. «Acabados», «Acabado-Fundición», «Acabados Fundición» y
/// «Acabados - Fundición» son la misma área.
const catalogoProcesos = <String, String>{
  'ACABADOS': 'acabados',
  'ACABADO': 'acabados',
  'ACABADOS FUNDICION': 'acabados',
  'ACABADO FUNDICION': 'acabados',
  'MODELERIA': 'modeleria',
  'MONTAJE': 'montaje',
  'MAESTRANZA': 'maestranza',
  'MESTRANZA': 'maestranza', // error de escritura frecuente en el Excel
  'TORNERIA': 'torneria',
  'MECANIZADO': 'mecanizado',
  'TERCEROS': 'terceros',
  'ALMACEN': 'almacen',
};

/// Normaliza para comparar: quita la nota posterior a «:» («Montaje: liberar 3pm» → «MONTAJE»).
String normalizarProceso(String? valorExcel) {
  final t = (valorExcel ?? '');
  final i = t.indexOf(':');
  return normalizar(i >= 0 ? t.substring(0, i) : t);
}

/// Área del valor ORIGINAL de la columna PROCESO. «Terceros - …» se reconoce como Terceros.
Area areaDeProceso(String? valorExcel) {
  final n = normalizarProceso(valorExcel);
  final c = catalogoProcesos[n];
  if (c != null) return _porClave[c]!;
  if (n.startsWith('TERCEROS ')) return _porClave['terceros']!;
  return areaSinClasificar;
}

/// Sector del valor ORIGINAL de la columna PROCESO.
Categoria clasificarProceso(String? valorExcel) => areaDeProceso(valorExcel).sector;

/// Áreas elegibles para Calidad (selección predeterminada): Fundición y Metalmecánica / Maestranza.
final Set<String> areasElegibles = {
  for (final a in areas)
    if (a.sector == Categoria.fundicion || a.sector == Categoria.metalmecanica) a.clave,
};

Set<String> areasDeSector(Categoria c) => {for (final a in areas) if (a.sector == c) a.clave};

/// ¿La solicitud pertenece a la selección de áreas?
bool enAreas(Solicitud s, Set<String> sel) => sel.contains(s.area);

/// Conteo por área de una lista (las áreas sin solicitudes devuelven 0).
Map<String, int> contarPorArea(Iterable<Solicitud> l) {
  final m = <String, int>{for (final a in areas) a.clave: 0};
  for (final s in l) {
    m[s.area] = (m[s.area] ?? 0) + 1;
  }
  return m;
}

// ---- Compatibilidad (v1.6): selección por sector ----

enum SeleccionProceso { todas, fundicion, metalmecanica, sinClasificar }

const nombresSeleccion = {
  SeleccionProceso.fundicion: 'FUNDICIÓN',
  SeleccionProceso.metalmecanica: 'METALMECÁNICA / MAESTRANZA',
  SeleccionProceso.todas: 'TODAS',
  SeleccionProceso.sinClasificar: 'SIN CLASIFICAR',
};

Categoria? categoriaDe(SeleccionProceso s) => switch (s) {
      SeleccionProceso.todas => null,
      SeleccionProceso.fundicion => Categoria.fundicion,
      SeleccionProceso.metalmecanica => Categoria.metalmecanica,
      SeleccionProceso.sinClasificar => Categoria.sinClasificar,
    };

SeleccionProceso seleccionDesdeTexto(String? t) =>
    SeleccionProceso.values.firstWhere((e) => e.name == t, orElse: () => SeleccionProceso.todas);

bool enSeleccion(Solicitud s, SeleccionProceso sel) {
  final c = categoriaDe(sel);
  return c == null || s.categoria == c;
}

/// Conteo por sector. [todas] es la suma exacta (cada solicitud está en un solo sector).
class ConteoProcesos {
  final int fundicion, metalmecanica, sinClasificar, excluida;
  const ConteoProcesos(this.fundicion, this.metalmecanica, this.sinClasificar, [this.excluida = 0]);
  int get todas => fundicion + metalmecanica + sinClasificar + excluida;
  int de(SeleccionProceso s) => switch (s) {
        SeleccionProceso.todas => todas,
        SeleccionProceso.fundicion => fundicion,
        SeleccionProceso.metalmecanica => metalmecanica,
        SeleccionProceso.sinClasificar => sinClasificar,
      };
}

ConteoProcesos contarPorProceso(Iterable<Solicitud> l) {
  var f = 0, m = 0, sc = 0, ex = 0;
  for (final s in l) {
    switch (s.categoria) {
      case Categoria.fundicion:
        f++;
      case Categoria.metalmecanica:
        m++;
      case Categoria.sinClasificar:
        sc++;
      case Categoria.excluida:
        ex++;
    }
  }
  return ConteoProcesos(f, m, sc, ex);
}

/// Pendientes válidas: mismo criterio que la pantalla Pendientes y el backend (solicitud completa
/// y estado pendiente).
Iterable<Solicitud> pendientesValidas(SheetData d) => d.filas.where((s) => s.lista && s.estado == EstadoQC.pendiente);
