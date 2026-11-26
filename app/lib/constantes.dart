// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.8.2';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';


/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Fotografías en liberaciones y observaciones (cámara o galería, hasta 5 por registro); se envían solas después de guardar.',
  'Liberaciones → grupo Calidad Comesa 2026; observaciones → grupo de Evidencias. Nunca se mezclan.',
  'Nueva galería de evidencias (Ajustes → Evidencias fotográficas) con búsqueda por código, OT, fecha, ubicación y tipo.',
  'Registro más ágil: confirmación breve al guardar. Avisos de nuevas solicitudes más compactos (código, OT, ubicación).',
  'Telegram indica quién liberó o registró y quién subió las fotos; si falta la ubicación se usa el proceso.',
];
