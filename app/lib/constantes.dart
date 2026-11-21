/// Versión de la app (se muestra en Ajustes).
const kAppVersion = '1.5.1';

/// Enlace OFICIAL del Excel de PCP (único archivo oficial). No usar enlaces de respaldos.
const kExcelOficialId = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const kExcelOficialUrl = 'https://docs.google.com/spreadsheets/d/$kExcelOficialId/edit';

/// Texto obligatorio cuando no existe evidencia del instante real de registro.
const kHoraRealNoVerificable = 'HORA REAL DE REGISTRO NO VERIFICABLE';
const kHoraRealMotivo = 'No hay activadores de auditoría autorizados sobre el Excel de PCP y Google Sheets no '
    'registra la hora de creación de cada fila. No se estima ni se inventa ninguna hora.';

/// Novedades que se muestran una vez tras actualizar.
const kNovedades = [
  'Apertura más rápida: la pantalla Inicio aparece de inmediato con los datos guardados en el teléfono.',
  'Los datos guardados se marcan «sin confirmar», con su fecha y hora, hasta que responde el servidor.',
  'El resumen de pendientes ya no espera 8 segundos: se actualiza solo cuando llegan los datos.',
  'Diagnóstico muestra los tiempos de arranque medidos en este celular.',
];
