// v1.5.1: definidos en etiquetas_tiempo.dart (única fuente de las etiquetas de tiempo).
export 'etiquetas_tiempo.dart' show kHoraRealNoVerificable, kHoraRealMotivo;

/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.9.2';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';


/// v1.9.2 · Página web para iPhone y PC (no contiene claves: el acceso se da desde la propia página).
const kVersionWebUrl = 'https://dickmiranda.github.io/comesa-qc-web/';

/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Versión web para iPhone y PC: en Ajustes → «Versión web» están el enlace y el código QR.',
  'Botón «Todo conforme» al liberar: completa la cantidad con un toque.',
  'Inicio renovado: pendientes con las de 24 h o más, las tres que más esperan (un toque abre la solicitud) y cifras del día.',
  'Apertura más rápida: al entrar se muestran enseguida los últimos datos del servidor, con su hora, y se confirman con el Excel sin hacerlo esperar.',
  'Liberación inmediata: al pulsar GUARDAR el formulario se cierra al instante y la pieza sale de Pendientes; '
      'queda LIBERADA cuando el servidor lo confirma (aviso verde). Sin señal, se reintenta sola sin duplicar.',
  'Panel «Liberaciones en envío» en Pendientes: estado de cada envío, reintento y motivo si no se registró.',
  'Sincronización más rápida: ya no se descargan las ~3 300 filas al abrir la app cada mañana ni tras cada actualización.',
  'Búsqueda en Pendientes por OT, código, descripción, ubicación, solicitante y más; filtros que se recuerdan y «Limpiar filtros».',
  'Se retiraron el «Horario de detección» del teléfono y las copias de seguridad automáticas del Excel.',
];
