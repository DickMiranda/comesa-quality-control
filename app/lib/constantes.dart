// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.6.0';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';


/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Inicio: pendientes por proceso (Fundición, Metal mecánica, Todas y Sin clasificar), con clasificación exacta de la columna PROCESO.',
  'La selección de proceso se recuerda y la búsqueda por OT o código se conserva al cambiar.',
  'Detalle: resumen de tiempos al inicio y trazabilidad completa al final, con las modificaciones de PCP (valores anteriores y actuales).',
  'Aviso al inspector cuando PCP modificó una solicitud pendiente, también si cambia mientras registra la liberación.',
];
