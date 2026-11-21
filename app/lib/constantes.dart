/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.5.1';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';

/// Texto obligatorio cuando no existe evidencia del instante real de registro.
// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Apertura más rápida: la pantalla Inicio aparece de inmediato con los datos guardados en el teléfono.',
  'Los datos guardados se marcan «sin confirmar», con su fecha y hora, hasta que responde el servidor.',
  'El resumen de pendientes ya no espera 8 segundos: se actualiza solo cuando llegan los datos.',
  'Diagnóstico muestra los tiempos de arranque medidos en este celular.',
];
