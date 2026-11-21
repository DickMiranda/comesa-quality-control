// v1.6 · Clasificación de solicitudes por PROCESO (columna PROCESO del Excel PCP).
//
// Regla aprobada el 21/11/2026: coincidencia EXACTA después de normalizar (mayúsculas, sin tildes,
// signos y espacios unificados). NO se buscan palabras sueltas dentro del texto ni se supone nada:
// todo valor que no esté en el catálogo —incluido el vacío— queda en SIN CLASIFICAR.
// El Excel no se modifica: la normalización es solo para comparar.
import 'models.dart';

/// Catálogo aprobado. Ampliarlo requiere confirmación expresa del responsable de Calidad.
const catalogoProcesos = <String, Categoria>{
  'ACABADOS FUNDICION': Categoria.fundicion,
  'MONTAJE': Categoria.metalmecanica,
};

/// Clasifica el valor ORIGINAL de la columna PROCESO.
Categoria clasificarProceso(String? valorExcel) => catalogoProcesos[normalizar(valorExcel)] ?? Categoria.sinClasificar;

/// Selección del usuario en Inicio / Pendientes (null = TODAS).
enum SeleccionProceso { todas, fundicion, metalmecanica, sinClasificar }

const nombresSeleccion = {
  SeleccionProceso.fundicion: 'FUNDICIÓN',
  SeleccionProceso.metalmecanica: 'METAL MECÁNICA',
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

/// ¿La solicitud pertenece a la selección?
bool enSeleccion(Solicitud s, SeleccionProceso sel) {
  final c = categoriaDe(sel);
  return c == null || s.categoria == c;
}

/// Conteo por categoría. [todas] es la suma exacta de las tres categorías (cada solicitud está en una sola).
class ConteoProcesos {
  final int fundicion, metalmecanica, sinClasificar;
  const ConteoProcesos(this.fundicion, this.metalmecanica, this.sinClasificar);
  int get todas => fundicion + metalmecanica + sinClasificar;
  int de(SeleccionProceso s) => switch (s) {
        SeleccionProceso.todas => todas,
        SeleccionProceso.fundicion => fundicion,
        SeleccionProceso.metalmecanica => metalmecanica,
        SeleccionProceso.sinClasificar => sinClasificar,
      };
}

ConteoProcesos contarPorProceso(Iterable<Solicitud> l) {
  var f = 0, m = 0, sc = 0;
  for (final s in l) {
    switch (s.categoria) {
      case Categoria.fundicion:
        f++;
      case Categoria.metalmecanica:
        m++;
      case Categoria.sinClasificar:
        sc++;
    }
  }
  return ConteoProcesos(f, m, sc);
}

/// Pendientes válidas: mismo criterio que la pantalla Pendientes y el backend (solicitud completa
/// y estado pendiente). Así TODAS coincide con el total de la pantalla Pendientes.
Iterable<Solicitud> pendientesValidas(SheetData d) => d.filas.where((s) => s.lista && s.estado == EstadoQC.pendiente);
