// v1.5.1 · Etiquetas ÚNICAS de las marcas de tiempo. Toda pantalla y reporte debe usarlas.
//
// Reglas (no negociables):
//  1. Hora DECLARADA: solo lo que Operaciones escribe en las columnas A y B del Excel PCP.
//  2. Referencia de DETECCIÓN: cuando COMESA QC detectó (o notificó) la solicitud. Es una
//     referencia del sistema, NO la hora de creación.
//  3. Hora de SINCRONIZACIÓN: cuando este teléfono recibió y confirmó datos del servidor. No dice
//     nada sobre cuándo se creó una solicitud.
//  4. Hora REAL DE CREACIÓN: solo podría mostrarse como verificada con evidencia técnica confiable
//     del instante exacto de creación del registro. Hoy NO existe esa evidencia (no hay activadores
//     autorizados en el Excel y Google Sheets no guarda la hora de creación de cada fila), por eso
//     siempre es «HORA REAL DE CREACIÓN: NO VERIFICABLE».
//  5. Ninguna otra hora (detección, notificación, sincronización, declarada, consulta) sustituye
//     a la hora real de creación, y nunca se usan «hora comprobada», «hora verificada» ni
//     «registro verificado» para referirse a ellas.
import 'models.dart';

const kEtiquetaHoraReal = 'HORA REAL DE CREACIÓN';
const kNoVerificable = 'NO VERIFICABLE';

/// Texto obligatorio cuando no hay evidencia técnica de la creación del registro.
const kHoraRealNoVerificable = '$kEtiquetaHoraReal: $kNoVerificable';

const kHoraRealMotivo = 'No hay activadores de auditoría autorizados sobre el Excel de PCP y Google Sheets no '
    'registra la hora de creación de cada fila. No se estima ni se inventa ninguna hora.';

/// v1.6: la hora real en que PCP modificó una celda tampoco es verificable.
const kEtiquetaModificacionReal = 'HORA REAL DE MODIFICACIÓN EN EL EXCEL';
const kModificacionRealNoVerificable = '$kEtiquetaModificacionReal: $kNoVerificable';

const kEtiquetaDeclarada = 'Hora declarada (Excel, columnas A y B)';
const kEtiquetaDeteccion = 'Referencia de detección';
const kEtiquetaSincronizacion = 'Última sincronización';
const kAclaracionReferencia = 'no es la hora real de creación';

/// «20/11/2026 10:35:12» a partir de «2026-11-20 10:35:12» (Lima). Texto vacío → '—'.
String fmtMarcaLima(String iso) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):?(\d{2})?').firstMatch(iso.trim());
  if (m == null) return iso.trim().isEmpty ? '—' : iso.trim();
  return '${m.group(3)}/${m.group(2)}/${m.group(1)} ${m.group(4)}:${m.group(5)}${m.group(6) != null ? ':${m.group(6)}' : ''}';
}

/// Valor de la referencia de detección de una solicitud (sin la etiqueta).
String valorDeteccion(Solicitud s) {
  if (s.lineaBase || s.detectado.trim().isEmpty) {
    return 'no disponible (ya existía al iniciar producción)';
  }
  return fmtMarcaLima(s.detectado);
}

/// «Referencia de detección: 20/11/2026 10:35:12».
String textoDeteccion(Solicitud s) => '$kEtiquetaDeteccion: ${valorDeteccion(s)}';

/// «Hora declarada (Excel, columnas A y B): 20/11 08:00» o «sin fecha ni hora».
String textoDeclarada(String fecha, String hora) {
  final t = [fecha.trim(), hora.trim()].where((x) => x.isNotEmpty).join(' ');
  return '$kEtiquetaDeclarada: ${t.isEmpty ? 'sin fecha ni hora' : t}';
}

/// Estado de la hora real de creación de una solicitud.
/// No existe en los datos ninguna evidencia técnica de creación: el resultado es SIEMPRE
/// [kHoraRealNoVerificable], aunque haya referencia de detección, modificación o sincronización.
String horaRealCreacion(Solicitud s) => kHoraRealNoVerificable;

/// v1.6 · Fecha de HISTORIAL («2026-11-21» o «21/11/2026») → «21/11/2026». Otro texto se deja igual.
String fmtFechaDMA(String s) {
  final t = s.trim();
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(t);
  if (iso != null) return '${iso.group(3)!.padLeft(2, '0')}/${iso.group(2)!.padLeft(2, '0')}/${iso.group(1)}';
  final dma = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(t);
  if (dma != null) return '${dma.group(1)!.padLeft(2, '0')}/${dma.group(2)!.padLeft(2, '0')}/${dma.group(3)}';
  return t;
}

/// v1.6 · Hora «9:05» o «09:05:33» → «09:05» (HH:mm). Otro texto se deja igual.
String fmtHoraHM(String s) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s.trim());
  if (m == null) return s.trim();
  return '${m.group(1)!.padLeft(2, '0')}:${m.group(2)}';
}


/// v1.7 · Formato compacto de las listas de pendientes (el detalle conserva las etiquetas completas).
String textoHoraExcel(String fecha, String hora) {
  final t = [fecha.trim(), hora.trim()].where((x) => x.isNotEmpty).join(' ');
  return 'Hora Excel: ${t.isEmpty ? '—' : t}';
}

String textoHoraDetectado(Solicitud s) =>
    'Hora detectado: ${s.lineaBase || s.detectado.trim().isEmpty ? '—' : fmtMarcaLima(s.detectado)}';
