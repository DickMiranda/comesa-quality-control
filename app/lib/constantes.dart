// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.7.0';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';


/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Ventana de pendientes: se abre al instante con los datos guardados y se actualiza en segundo plano.',
  'Filtros por sector y área (Fundición; Metalmecánica / Maestranza) en Pendientes y Liberaciones; se recuerdan.',
  'Dashboard gerencial con lectura ejecutiva: gestión de Calidad, solicitudes en espera y contexto.',
  'Nuevo menú Ajustes, temas profesionales y horario de detección configurable.',
];
