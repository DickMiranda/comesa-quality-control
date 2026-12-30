// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.9.3';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';


/// v1.9.2 · Página web para iPhone y PC (no contiene claves: el acceso se da desde la propia página).
const kVersionWebUrl = 'https://dickmiranda.github.io/comesa-qc-web/';

/// Novedades de la versión (Ajustes → Sistema).
const kNovedades = [
  'Al instalar o actualizar, la app pide elegir el inspector de este teléfono; ahí mismo se puede agregar uno nuevo.',
  'Excel: un solo «📷 Foto» por solicitud, que abre la página con todas sus fotografías.',
  'La página de evidencias distingue LIBERACIÓN de OBSERVACIÓN.',
];
