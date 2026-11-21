/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.5.0';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';

/// Texto obligatorio cuando no existe evidencia del instante real de registro.
const kHoraRealNoVerificable = 'HORA REAL DE REGISTRO NO VERIFICABLE';
const kHoraRealMotivo = 'No hay activadores de auditoría autorizados sobre el Excel de PCP y Google Sheets no '
    'registra la hora de creación de cada fila. No se estima ni se inventa ninguna hora.';

/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Liberaciones pendientes agrupadas por día (fecha declarada), con conteos, filtros y resaltado de 24, 48 y 72 h.',
  'Horario de notificaciones 07:00–18:00: fuera de horario se registra y se avisa al iniciar el horario, sin duplicados.',
  'Backend optimizado: el consumo de cuota de Google baja de forma drástica (revisión por cola y verificación periódica).',
  'Diagnóstico con consumo de cuota, frecuencia, riesgo, ejecuciones y errores de Firebase.',
];
