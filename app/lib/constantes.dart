// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.8.4';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';


/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Guardar con fotos ya no hace esperar: aviso «FOTOGRAFÍAS ENVIÁNDOSE» con «IR A PENDIENTES»; la subida sigue en segundo plano.',
  'Subida más rápida: fotos de 1600 px (~700 KB) y liberación + observación se envían a la vez.',
  'Ajustes → «Adjuntar enlace fotográfico al Excel al liberar» (activado/desactivado).',
  'Colores: pendiente < 24 h amarillo, ≥ 24 h rojo, observado rojo intenso, liberado verde.',
  'Textos legibles en tema claro y oscuro (filtros, menús, búsquedas y ventanas).',
  'Evidencias: «Historial de subidas» y «Búsqueda de evidencias» (también por inspector).',
];
