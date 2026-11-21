/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.4.0';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';

/// Texto obligatorio cuando no existe evidencia del instante real de registro.
const kHoraRealNoVerificable = 'HORA REAL DE REGISTRO NO VERIFICABLE';
const kHoraRealMotivo = 'No hay activadores de auditoría autorizados sobre el Excel de PCP y Google Sheets no '
    'registra la hora de creación de cada fila. No se estima ni se inventa ninguna hora.';

/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Resumen de solicitudes pendientes al abrir la aplicación.',
  'Dashboard gerencial con KPI, 8 gráficos, filtros y reporte PDF / Excel.',
  'Centro de seguridad y copias de respaldo (ubicación real, verificación de integridad).',
  'Ajustes reorganizados: perfil, inicio, apariencia, notificaciones, sincronización y diagnóstico.',
  'Trazabilidad de tiempos: hora declarada, detección, modificaciones y estado de verificación.',
];
