/**
 * COMESA QUALITY CONTROL — Backend (Google Apps Script)
 * ------------------------------------------------------------------
 * - Lee dinámicamente el Google Sheets de "Solicitud de Liberación" (PCP).
 * - Escribe SOLO en celdas autorizadas de Control de Calidad (lista blanca).
 * - Identifica solicitudes con huellas digitales + base auxiliar (sin columnas ID).
 * - Detecta nuevas filas y envía notificaciones push (Firebase Cloud Messaging).
 *
 * Reglas innegociables implementadas:
 *   · Nunca elimina filas, columnas ni hojas del Excel original.
 *   · Nunca usa clear(), deleteRow(), deleteColumn() sobre el original.
 *   · v1.8: escribe las columnas de Calidad de UNA fila en una sola operación (escribirBloqueCalidad_),
 *     solo si todo el bloque está en la lista blanca; si no, celda por celda (writeQcCell_).
 *   · Nunca sobrescribe una celda que contenga fórmula.
 *   · Si una columna o una solicitud no puede identificarse inequívocamente, NO escribe.
 */

var QC = {
  VERSION: '1.9.0',
  TZ: 'America/Lima',
  TOPIC: 'nuevas_solicitudes',
  CANAL_ANDROID: 'nuevas_solicitudes',
  // Hoja original de PCP y copia de prueba (se elige con la propiedad MODO).
  SHEET_ID_ORIGINAL: '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0',
  SHEET_ID_PRUEBA: '1k7WU2mX62Zs2OonfcZNHzhtA4T1DMMWqqCd7v0MRLoc',
  AUX_NAME: 'COMESA QC - Base Auxiliar (no editar)',
  MAX_HEADER_SCAN: 10,
  MAX_NOTIF_INDIVIDUALES: 5,
  MAX_IDS_LOTE: 60,
  // Un envío en curso nunca dura más que el límite de ejecución de Apps Script (6 min).
  // Pasado este plazo, un ENVIANDO es de una ejecución interrumpida y se recupera.
  ENVIO_TIMEOUT_MS: 10 * 60 * 1000,
  // Escaneo cada 1 minuto con presupuesto diario (cuota gratuita de disparadores: 90 min/día).
  ESCANEO_MINUTOS: 1,
  // Una solicitud nueva se notifica cuando su contenido se mantuvo igual en dos escaneos seguidos
  // (PCP terminó de escribirla). Evita avisos por filas a medio llenar o corregidas al momento.
  ESTABLE_MS: 50 * 1000,
  // Una fila cuyo contenido cambia en el MISMO lugar (y que estaba activa en el escaneo anterior) es
  // una corrección de PCP, no una solicitud nueva: conserva su ID, su hora de detección y su aviso.
  PRESUPUESTO_MS_DIA: 70 * 60 * 1000,   // al superar 70 min/día se escanea cada 5 min hasta el día siguiente
  CACHE_TTL_S: 6 * 3600,               // instantáneas para consultas incrementales (máximo de CacheService)
  CACHE_TROZO: 90000,
  FORMULA_LOOKBACK: 300,
  // v1.5.0 · CUOTA: detector por cola + verificación completa periódica.
  COLA_FILAS: 60,                       // filas finales que se comparan en cada revisión
  VERIF_COMPLETA_MS: 15 * 60 * 1000,    // verificación completa de columnas clave (ediciones o movimientos en medio)
  ARRANQUE_MS_EST: 400,                 // arranque del script que Google cuenta y el contador interno no ve
  CACHE_COMPARTIDA_S: 45,
  FORMATO_FILAS: 2,                    // v1.9.0: sube SOLO si cambia la forma de las filas que recibe la app
  TAREAS_CADA_MIN: 5,                   // tareas remotas de CONFIG (antes: cada minuto)
  DISPARADOR_CADA_MIN: 60,              // verificación del disparador único (antes: cada minuto)               // respuesta «sin cambios» compartida entre teléfonos
  NOTIF_INICIO: '07:00',                // horario predeterminado de avisos ordinarios (Lima)
  NOTIF_FIN: '18:00'
};

/* v1.5.0 · Memoria por ejecución (evita abrir la base auxiliar y leer CONFIG varias veces). */
var __memo = {};
function reiniciarMemo_() { __memo = {}; }

/** Alias normalizados por campo lógico. El orden de columnas NO importa. */
var FIELD_ALIASES = {
  FECHA: ['FECHA', 'FECHA SOLICITUD', 'FECHA DE SOLICITUD'],
  HORA_SOL: ['HORA SOLICITUD', 'HORA DE SOLICITUD'],
  SOLICITADO_POR: ['SOLICITADO POR'],
  OT: ['OT', 'O T', 'ORDEN DE TRABAJO', 'N OT', 'NRO OT', 'N DE OT'],
  ITEM: ['ITEM', 'ITEMS'],
  CODIGO: ['CODIGO', 'COD', 'CODIGO PIEZA'],
  DESCRIPCION: ['DESCRIPCION'],
  CLIENTE: ['CLIENTE'],
  ALEACION: ['ALEACION', 'MATERIAL'],
  CANT: ['CANT', 'CANTIDAD', 'CANT SOLICITADA', 'CANTIDAD SOLICITADA'],
  PESO_UNIT: ['PESO UNIT', 'PESO UNITARIO'],
  PESO_TOTAL: ['PESO TOTAL'],
  PROCESO: ['PROCESO'],
  CANT_LIB: ['CANTIDAD LIBERADA', 'CANT LIBERADA', 'CANT LIB'],
  CANT_OBS: ['CANTIDAD OBSERVADA', 'CANT OBSERVADA', 'CANT OBS'],
  PESO_LIB: ['PESO LIBERADO'],
  ESTADO: ['ESTADO'],
  FECHA_LIB: ['FECHA LIBERADO', 'FECHA LIBERADA', 'FECHA DE LIBERACION'],
  HORA_LIB: ['HORA LIBERADA', 'HORA LIBERADO', 'HORA DE LIBERACION'],
  LIB_POR: ['LIBERADO POR'],
  OBS: ['OBSERVACION', 'OBSERVACIONES'],
  UBICACION: ['UBICACION'],
  AREA: ['AREA']          // v1.8.2: solo lectura, si PCP agrega una columna ÁREA
};

/** LISTA BLANCA: únicos campos que el backend puede escribir en el original. */
var QC_WRITABLE = ['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS', 'PESO_LIB'];
/** Campos que deben reconocerse sin ambigüedad para habilitar la escritura. */
var QC_REQUIRED_FOR_WRITE = ['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS', 'CANT'];
/** Campos PCP que forman la huella digital de una solicitud. */
var KEY_FIELDS = ['FECHA', 'SOLICITADO_POR', 'OT', 'ITEM', 'CODIGO', 'DESCRIPCION', 'CANT'];
/** Una fila se considera "solicitud completa" cuando tiene estos campos. */
var READY_FIELDS = ['OT', 'CODIGO', 'CANT'];

var DEFAULT_CONFIG = {
  INSPECTORES: 'Jesús Ccala;Dick Miranda;Victor Terry;Levi Dominguez;Paul Perez',
  RESPALDO_CORREO: '',
  ORGANIZAR_RESPALDOS: '',
  ESTADO_LIBERADO: 'Liberado',
  ESTADO_OBSERVADO: 'Observado',
  ESTADO_PARCIAL: 'Liberado',
  ESTADOS_PENDIENTES: ';Por Liberar',
  PALABRAS_FUNDICION: 'FUNDICION;MODELERIA;MOLDEO;COLADO',
  PALABRAS_METALMECANICA: 'MONTAJE;MAESTRANZA;MESTRANZA;TORNERIA;MECANIZADO;SOLDADURA;CALDERERIA;MAQUINADO',
  HORAS_NUEVA: '24',
  NOTIF_INICIO: '07:00',      // v1.5.0: horario de avisos ordinarios (solo se cambia aquí, en CONFIG)
  NOTIF_FIN: '18:00',
  // v1.8 · Protección de las columnas de Calidad (N–U) en modo ADVERTENCIA: PCP ve un aviso antes de editarlas.
  PROTEGER_COLUMNAS_CALIDAD: 'SI',
  PROBAR_TELEGRAM: ''          // v1.8 · escribir SI → getMe/getChat de los dos grupos (sin enviar mensajes); resultado aquí y en LOG
};

// ENVIO_INICIO: fecha-hora (ms epoch) en que se marcó ENVIANDO; ENVIO_PREVIO: estado anterior al envío.
var REG_COLS = ['ID', 'HUELLA', 'CLAVE', 'FILA', 'PRIMERA_VEZ', 'NOTIFICADO', 'ESTADO_REG', 'OT', 'CODIGO',
  'ENVIO_INICIO', 'ENVIO_PREVIO', 'DETECTADO_LIMA', 'ULTIMO_CAMBIO'];
// ULTIMO_CAMBIO: ms epoch del último cambio de contenido visto (para la espera de estabilidad).
// DETECTADO_LIMA: fecha-hora (America/Lima) en que el sistema vio la solicitud por PRIMERA vez. Se fija una
// sola vez y nunca se sobrescribe (no depende de la fecha/hora que PCP escribe en las columnas A y B).
var RESP_COLS = ['FECHA', 'MOTIVO', 'RESULTADO', 'ARCHIVO_ID', 'URL', 'HOJAS', 'FILAS', 'HUELLA_MD5',
  'LEGIBLE', 'RESTAURACION', 'SEGUNDOS', 'DETALLE'];
var HIST_COLS = ['REGISTRADO_EN', 'ID', 'FILA', 'OT', 'CODIGO', 'DESCRIPCION', 'CANT_SOLICITADA',
  'CANT_LIBERADA', 'CANT_OBSERVADA', 'FECHA', 'HORA', 'INSPECTOR', 'OBSERVACION', 'ESTADO',
  'VALORES_PREVIOS', 'RESULTADO', 'DETALLE'];

/* =================================================================
 * ENDPOINTS HTTP (Web App)
 * ================================================================= */

function doGet(e) {
  reiniciarMemo_();
  return handle_(function () {
    var p = (e && e.parameter) || {};
    checkKey_(p.key);
    registrarVersionApp_(p.app, p.ins, p.action);   // v1.6: versiones en uso (actualización coordinada)
    return rutaLectura_(p);
  });
}

/** v1.7 · Acciones de solo lectura. Se aceptan por GET (apps anteriores) y por POST (v1.7+, sin la clave en la URL). */
var ACCIONES_LECTURA = ['ping', 'data', 'cambios', 'historial', 'diagnostico', 'dashboard', 'respaldos', 'verificarRespaldo',
  'evidencias', 'fotoEvidencia'];
function rutaLectura_(p) {
    switch (p.action || 'ping') {
      case 'ping': return { ok: true, version: QC.VERSION, modo: modo_(), serverTime: nowIso_() };
      case 'data': return apiData_();
      case 'cambios': return apiCambios_(String(p.base || ''), p.fresco === '1' || p.fresco === true);
      case 'historial': return apiHistorial_(Number(p.limit) || 300);
      case 'diagnostico': return apiDiagnostico_();
      case 'dashboard': return apiDashboard_(p);                 // v1.4.0: solo lectura
      case 'respaldos': return apiRespaldos_();                  // v1.4.0: solo lectura
      case 'verificarRespaldo': return apiVerificarRespaldo_();  // v1.4.0: lee el respaldo, no lo modifica
      case 'evidencias': return apiEvidencias_(p);               // v1.8: índice de fotografías (paginado)
      case 'fotoEvidencia': return apiFotoEvidencia_(p);         // v1.8: una fotografía desde Telegram (vía backend)
      default: throw qcErr_('ACCION_DESCONOCIDA', 'Acción no soportada: ' + p.action);
    }
}

function doPost(e) {
  reiniciarMemo_();
  return handle_(function () {
    var body = {};
    try { body = JSON.parse((e && e.postData && e.postData.contents) || '{}'); }
    catch (x) { throw qcErr_('JSON_INVALIDO', 'Cuerpo JSON inválido.'); }
    // v1.8 · Página web de evidencias (proyecto aparte): se autentica con la clave de servicio derivada,
    // nunca con la clave de la app. Solo lectura de evidencias.
    if (String(body.action || '').indexOf('web') === 0) return rutaWebEvidencias_(body);
    checkKey_(body.key);                // v1.7: autenticar ANTES de invalidar cachés
    registrarVersionApp_(body.app, body.ins, body.action);
    if (ACCIONES_LECTURA.indexOf(String(body.action || '')) >= 0) return rutaLectura_(body);
    if (body.action === 'subirEvidencias') return apiSubirEvidencias_(body);   // v1.8: fuera del bloqueo de liberaciones
    invalidarCompartida_();             // una escritura cambia los datos: ningún teléfono recibe «sin cambios» viejo
    switch (body.action) {
      case 'liberar': try { return apiLiberar_(body); } finally { invalidarCompartida_(); }
      case 'setInspectores': return apiSetInspectores_(body);
      default: throw qcErr_('ACCION_DESCONOCIDA', 'Acción no soportada: ' + body.action);
    }
  });
}

function handle_(fn) {
  var out;
  try { out = fn(); }
  catch (err) {
    out = { ok: false, code: err.qcCode || 'ERROR_INTERNO', message: err.message || String(err) };
    if (err.qcExtra) Object.keys(err.qcExtra).forEach(function (k) { out[k] = err.qcExtra[k]; });
    if (!err.qcCode) logAux_('ERROR', String(err && err.stack || err));
  }
  return ContentService.createTextOutput(JSON.stringify(out)).setMimeType(ContentService.MimeType.JSON);
}

/* =================================================================
 * API: DATOS (visor inteligente)
 * ================================================================= */

function apiData_() {
  return withLock_(function () {
    var e = estadoActual_();
    return respuestaCompleta_(e);
  });
}

/**
 * Consulta INCREMENTAL para la app (v1.3.0+). La app envía la versión que ya tiene (base):
 *  - si nada cambió → respuesta mínima {sinCambios:true}
 *  - si cambiaron filas → solo esas filas (cambios) y las claves que ya no existen (eliminados)
 *  - si cambió la estructura (encabezados, configuración) o la base no está en caché → respuesta completa.
 * Siempre se lee el Excel en el momento: la exactitud no depende de la caché.
 */
function apiCambios_(base, fresco) {
  // v1.5.0: si otro teléfono acaba de consultar y nada cambió, se responde «sin cambios» sin leer el Excel.
  // v1.8.4: EXCEPTO en la verificación obligatoria antes de liberar (fresco): ahí siempre se lee el Excel. Antes, una
  // corrección de PCP (cantidad, datos del PDF) hecha dentro de esos 45 s no se veía: la app «verificaba» la versión
  // vieja, el backend rechazaba con SOLICITUD_MODIFICADA y cada reintento volvía a fallar mientras duraba la caché.
  var comp = fresco ? null : leerCompartida_();
  if (base && comp && comp.v === base) {
    return { ok: true, version: QC.VERSION, datosVersion: base, sinCambios: true, modo: modo_(), serverTime: nowIso_(),
      resumen: comp.r, backend: QC.VERSION, compartida: true };
  }
  return withLock_(function () {
    var e = estadoActual_();
    var resumen = resumenRapido_(e);
    guardarCompartida_(e.version, resumen);
    if (base && base === e.version) {
      return { ok: true, version: QC.VERSION, datosVersion: e.version, sinCambios: true, modo: modo_(), serverTime: nowIso_(),
        resumen: resumen, backend: QC.VERSION };
    }
    var prev = base && String(base).split('.')[0] === e.meta ? leerInstantanea_(base) : null;
    if (!prev) { var full = respuestaCompleta_(e); full.completo = true; return full; }
    var cambios = e.filas.filter(function (r) { return prev[r.k] !== e.hashes[r.k]; });
    var eliminados = Object.keys(prev).filter(function (k) { return !(k in e.hashes); });
    return { ok: true, version: QC.VERSION, datosVersion: e.version, base: base, completo: false, cambios: cambios, eliminados: eliminados,
      modo: modo_(), serverTime: nowIso_(), resumen: resumen, backend: QC.VERSION,
      hoja: { nombre: e.ctx.sheetName, filaEncabezado: e.ctx.headerRow, ultimaFila: e.ctx.lastRow } };
  });
}

/** Lee el Excel, reconcilia IDs y arma las filas que ve la app, con su huella por fila y la versión global. */
function estadoActual_() {
  var ctx = loadSource_({ soloMostrados: true });
  var reg = syncRegistry_(ctx);
  var cfg = getConfig_();
  var horasNueva = Number(cfg.HORAS_NUEVA) || 24;
  var limite = Date.now() - horasNueva * 3600 * 1000;
  var hashes = {};
  var filas = ctx.rows.map(function (r) {
    var o = filaApp_(reg.byFila[r.fila], r.fila, r.display, r.huella, r.ready, cfg, limite);
    hashes[o.k] = o.h;
    return o;
  });
  var pc = publicConfig_(cfg);
  // v1.9.0 · La versión del backend ya NO forma parte de «meta»: un despliegue no obliga a los teléfonos a descargar
  // de nuevo las ~3 300 filas (1,5 MB, 13-35 s). Solo cambia si cambia el formato de las filas (QC.FORMATO_FILAS).
  var meta = md5_(JSON.stringify([QC.FORMATO_FILAS, modo_(), ctx.headers, ctx.fields, pc, ctx.missingForWrite, ctx.warnings, ctx.sheetName])).slice(0, 12);
  var version = meta + '.' + md5_(filas.map(function (o) { return o.k + ':' + hashes[o.k]; }).join('|')).slice(0, 16);
  guardarInstantanea_(version, hashes);
  return { ctx: ctx, cfg: cfg, publicCfg: pc, filas: filas, hashes: hashes, meta: meta, version: version };
}

/**
 * v1.9.0 · Fila tal como la ve la app (sincronización y respuesta de liberar usan EXACTAMENTE esta forma).
 * «h» es su huella de contenido (hash rápido en JavaScript; antes, un MD5 de Utilities por cada una de las ~3 300 filas).
 */
function filaApp_(rec, fila, display, huella, ready, cfg, limite) {
  if (limite == null) limite = Date.now() - (Number((cfg || {}).HORAS_NUEVA) || 24) * 3600 * 1000;
  var o = {
    id: rec ? rec.ID : null,
    fila: fila,
    huella: huella,
    lista: ready,
    nuevo: !!(rec && rec.NOTIFICADO !== 'BASE' && Number(rec.PRIMERA_VEZ) >= limite),
    d: rec ? (rec.DETECTADO_LIMA || fechaLima_(Number(rec.PRIMERA_VEZ))) : '',   // hora de detección del sistema
    b: !!(rec && rec.NOTIFICADO === 'BASE'),                                     // existía en la línea base
    m: rec && Number(rec.ULTIMO_CAMBIO) > Number(rec.PRIMERA_VEZ) ? fechaLima_(Number(rec.ULTIMO_CAMBIO)) : '', // última modificación detectada
    v: display
  };
  o.k = o.id || ('f' + o.fila);
  o.h = hashRapido_(JSON.stringify([o.fila, o.huella, o.lista, o.nuevo, o.d, o.b, o.m, o.v]));
  return o;
}

/** cyrb53: hash de 53 bits, determinista y ~100 veces más rápido que Utilities.computeDigest por fila. */
function hashRapido_(str) {
  var h1 = 0xdeadbeef, h2 = 0x41c6ce57;
  for (var i = 0, ch; i < str.length; i++) {
    ch = str.charCodeAt(i);
    h1 = Math.imul(h1 ^ ch, 2654435761);
    h2 = Math.imul(h2 ^ ch, 1597334677);
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
  return (4294967296 * (2097151 & h2) + (h1 >>> 0)).toString(36);
}

function filaAppDesdeDirecta_(dir) {
  return filaApp_(dir.rec, dir.row.fila, dir.row.display, dir.row.huella, hasAll_(dir.row.display, dir.ctx.fields, READY_FIELDS), getConfig_());
}

/**
 * v1.9.0 · Para liberar: lee SOLO la fila del registro si su contenido sigue siendo el que vio el inspector
 * (huella de la fila = huella guardada = huella enviada). Devuelve null en cualquier otro caso → reconciliación completa.
 */
function filaDirectaLiberacion_(id, huella) {
  if (!id || !huella) return null;
  var dir = filaDirectaRegistro_(id, true);
  if (!dir || !dir.row || !dir.rec || dir.rec.ESTADO_REG !== 'ACTIVO' || dir.rec.HUELLA !== huella || dir.row.huella !== huella) return null;
  // Filas idénticas: solo la reconciliación completa puede garantizar que es la pieza correcta.
  if (dir.mismaHuella !== 1) return null;
  return dir;
}

function resumenRapido_(e) { return { liberacionesHoy: countLiberacionesHoy_(), total: e.filas.length }; }

function respuestaCompleta_(e) {
  var ctx = e.ctx;
  return {
    ok: true,
    version: QC.VERSION,
    datosVersion: e.version,
    backend: QC.VERSION,
    modo: modo_(),
    serverTime: nowIso_(),
    hoja: { nombre: ctx.sheetName, filaEncabezado: ctx.headerRow, ultimaFila: ctx.lastRow },
    columnas: ctx.headers,
    campos: ctx.fields,
    advertencias: ctx.warnings,
    escrituraHabilitada: ctx.missingForWrite.length === 0,
    faltantesEscritura: ctx.missingForWrite,
    config: e.publicCfg,
    resumen: resumenRapido_(e),
    filas: e.filas
  };
}

/** Instantánea {clave: huella} en CacheService (en trozos < 100 KB), compartida por todos los celulares. */
function guardarInstantanea_(version, hashes) {
  try {
    var cache = CacheService.getScriptCache();
    if (cache.get('snap_' + version)) return;
    var txt = JSON.stringify(hashes), n = Math.ceil(txt.length / QC.CACHE_TROZO), obj = {};
    for (var i = 0; i < n; i++) obj['snap_' + version + '_' + i] = txt.slice(i * QC.CACHE_TROZO, (i + 1) * QC.CACHE_TROZO);
    obj['snap_' + version] = String(n);
    cache.putAll(obj, QC.CACHE_TTL_S);
  } catch (e) { /* sin caché: la próxima consulta será completa */ }
}

function leerInstantanea_(version) {
  try {
    var cache = CacheService.getScriptCache();
    var n = Number(cache.get('snap_' + version) || 0);
    if (!n) return null;
    var keys = []; for (var i = 0; i < n; i++) keys.push('snap_' + version + '_' + i);
    var got = cache.getAll(keys), txt = '';
    for (var j = 0; j < n; j++) { if (got[keys[j]] == null) return null; txt += got[keys[j]]; }
    return JSON.parse(txt);
  } catch (e) { return null; }
}

/**
 * v1.6 · Versiones de COMESA QC en uso, para la actualización coordinada de los teléfonos.
 * Solo un identificador ALEATORIO de instalación + versión (sin nombres ni datos del teléfono).
 * Escrituras limitadas: como máximo 1 cada 30 min por instalación (CacheService). Nunca falla la consulta.
 * Las solicitudes SIN versión (APK anteriores a v1.6) quedan registradas como «última solicitud de app antigua».
 */
function registrarVersionApp_(app, ins, accion) {
  try {
    var cache = CacheService.getScriptCache();
    if (!app) {
      if (['cambios', 'data', 'liberar'].indexOf(String(accion || '')) < 0) return;
      if (cache.get('APP_ANTIGUA_VISTA')) return;
      cache.put('APP_ANTIGUA_VISTA', '1', 600);
      setProp_('APP_ANTIGUA_ULTIMA', nowIso_());
      return;
    }
    app = String(app).slice(0, 20);
    if (/^diag/i.test(app)) return;                       // herramientas de diagnóstico: no son teléfonos
    ins = String(ins || 'sin-id').replace(/[^A-Za-z0-9-]/g, '').slice(0, 40) || 'sin-id';
    if (cache.get('APPV_' + ins) === app) return;
    cache.put('APPV_' + ins, app, 1800);
    var m = {};
    try { m = JSON.parse(prop_('APPS_VISTAS') || '{}') || {}; } catch (e) { m = {}; }
    m[ins] = [app, nowIso_()];
    var claves = Object.keys(m);
    while (claves.length > 30) {               // se descarta la instalación vista hace más tiempo
      var vieja = claves[0];
      claves.forEach(function (x) { if (String(m[x][1]) < String(m[vieja][1])) vieja = x; });
      delete m[vieja];
      claves = Object.keys(m);
    }
    setProp_('APPS_VISTAS', JSON.stringify(m));
  } catch (e) { /* la telemetría nunca afecta la operación */ }
}

function resumenVersionesApp_() {
  var m = {};
  try { m = JSON.parse(prop_('APPS_VISTAS') || '{}') || {}; } catch (e) { m = {}; }
  return {
    // (la app las ordena por fecha)
    instalaciones: Object.keys(m).map(function (k) { return { id: k.slice(0, 8), version: m[k][0], ultimaVez: m[k][1] }; }),
    ultimaSolicitudAppAntigua: prop_('APP_ANTIGUA_ULTIMA') || '',
    exigirVerificacionCompleta: String(getConfig_().EXIGIR_VERIFICACION_COMPLETA || 'NO')
  };
}

function apiDiagnostico_() {
  var ctx = loadSource_();
  return {
    aplicaciones: resumenVersionesApp_(),
    ok: true, version: QC.VERSION, modo: modo_(), archivo: ctx.ss.getName(), archivoId: ctx.ss.getId(),
    hoja: ctx.sheetName, filaEncabezado: ctx.headerRow,
    totalFilas: ctx.rows.length, campos: ctx.fields, advertencias: ctx.warnings,
    escrituraHabilitada: ctx.missingForWrite.length === 0, faltantesEscritura: ctx.missingForWrite,
    columnas: ctx.headers,
    cuota: { usoHoyMs: Number(prop_('USO_MS_' + Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyyMMdd')) || 0),
      presupuestoMs: QC.PRESUPUESTO_MS_DIA, disparadorMinutos: prop_('DISPARADOR_MINUTOS') || '',
      disparadores: ScriptApp.getProjectTriggers().filter(function (t) { return t.getHandlerFunction() === 'revisarNuevasSolicitudes'; }).length },
    erroresRecientes: erroresRecientes_(10),
    respaldo: (function () { var f = filasRespaldos_().filter(function (r) { return r.RESULTADO === 'OK'; }).pop(); return f ? { fecha: f.FECHA, motivo: f.MOTIVO } : null; })(),
    fcmConfigurado: !!prop_('FCM_SERVICE_ACCOUNT'),
    telegram: diagnosticoTelegram_(),
    escaneo: resumenEscaneo_(Date.now()),
    entorno: entornoPruebas_() ? 'PRUEBAS' : 'PRODUCCION_REAL'
  };
}

/* =================================================================
 * API: REGISTRAR LIBERACIÓN (escritura segura)
 * ================================================================= */

function apiLiberar_(b) {
  var cfg = getConfig_();
  var inspectores = splitList_(cfg.INSPECTORES);

  // ---------- 1. Validación de entrada ----------
  var lib = toNum_(b.cantLiberada), obs = toNum_(b.cantObservada);
  if (!isFinite(lib) || lib < 0 || !isFinite(obs) || obs < 0)
    throw qcErr_('CANTIDAD_INVALIDA', 'Las cantidades deben ser números mayores o iguales a 0.');
  if (lib + obs <= 0) throw qcErr_('CANTIDAD_INVALIDA', 'Ingrese al menos una cantidad liberada u observada.');
  if (inspectores.indexOf(String(b.inspector || '')) < 0)
    throw qcErr_('INSPECTOR_INVALIDO', 'El inspector no pertenece a la lista configurada.');
  if (!/^\d{4}-\d{2}-\d{2}$/.test(String(b.fecha || ''))) throw qcErr_('FECHA_INVALIDA', 'Fecha inválida (AAAA-MM-DD).');
  if (!/^\d{2}:\d{2}$/.test(String(b.hora || ''))) throw qcErr_('HORA_INVALIDA', 'Hora inválida (HH:MM).');
  validarFechaHoraReal_(b.fecha, b.hora);    // v1.7: fecha/hora existentes y no futuras, ANTES de cualquier escritura
  if (!b.id || !b.huella) throw qcErr_('ID_FALTANTE', 'Falta el identificador de la solicitud.');
  var observacion = String(b.observacion == null ? '' : b.observacion).trim().slice(0, 500);

  // v1.9.0 · Identificador de operación generado por el TELÉFONO: si la app reintenta (sin red, app cerrada,
  // doble toque) se reconoce la misma operación y NUNCA se registra dos veces.
  var idCliente = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(b.idOperacion || '')) ? String(b.idOperacion) : null;
  var tLib0 = Date.now(), tiempos = {};

  return withLock_(function () {
    tiempos.espera = Date.now() - tLib0;
    if (idCliente) {
      var ya = operacionHistorial_(idCliente);
      if (ya) {
        if (ya.resultado === 'OK' || ya.resultado === 'MODIFICADA_DURANTE_ESCRITURA' || ya.resultado === 'RECUPERADA') {
          var dYa = filaDirectaRegistro_(ya.id), filaYa = dYa && dYa.row ? filaAppDesdeDirecta_(dYa) : null;
          return { ok: true, duplicado: true, escrita: true, idOperacion: idCliente, estado: filaYa ? filaYa.v[dYa.ctx.fields.ESTADO] : '',
            fila: dYa && dYa.row ? dYa.row.fila : null, filaApp: filaYa,
            message: 'Esta liberación ya estaba registrada (no se repitió).' };
        }
        throw qcErr_('OPERACION_INTERRUMPIDA_PENDIENTE', 'La operación ' + idCliente.slice(0, 8) + ' quedó ' + ya.resultado +
          '. No se escribió nada nuevo. Revise qué quedó escrito y complétela de forma explícita.');
      }
    }
    // ---------- 2. Releer la fila y reconciliar identificadores ----------
    // v1.9.0 · Atajo: si la fila guardada del registro sigue siendo la misma solicitud (misma huella que vio el
    // inspector), se lee SOLO esa fila (antes: las ~5 000 filas del Excel + el registro completo, 3-8 s).
    // Si no coincide (PCP editó, insertó o movió filas), se usa la reconciliación completa de siempre.
    var tA = Date.now();
    var dir = filaDirectaLiberacion_(b.id, b.huella), ctx, reg = null, rec, row = null, candidatos;
    if (dir) { ctx = dir.ctx; rec = dir.rec; row = dir.row; candidatos = [row]; tiempos.lectura = 'una fila'; }
    else { ctx = loadSource_(); tiempos.lectura = 'completa'; }
    tiempos.leer = Date.now() - tA;
    if (ctx.missingForWrite.length)
      throw qcErr_('COLUMNA_NO_RECONOCIDA', 'No se reconocen las columnas: ' + ctx.missingForWrite.join(', ') +
        '. No se escribió nada. Revise los encabezados del Excel.');
    if (!dir) {
    reg = syncRegistry_(ctx);
    rec = reg.byId[b.id];
    if (!rec || rec.ESTADO_REG !== 'ACTIVO') {
      invalidarCompartida_();
      throw qcErr_('SOLICITUD_NO_ENCONTRADA', 'La solicitud ya no se encuentra en el Excel. Actualice y revise con PCP.');
    }
    if (rec.HUELLA !== b.huella) {
      invalidarCompartida_();   // v1.8.4: la próxima consulta de cualquier teléfono lee la versión corregida
      // v1.6: si la app envió lo que verificó, se informa exactamente qué cambió (solo lectura).
      var difsHuella = b.pcp ? verificarPcpCompleto_(ctx, rec.FILA, b) : null;
      throw qcErr_('SOLICITUD_MODIFICADA', 'PCP modificó esta solicitud' +
        (difsHuella && difsHuella.length ? ': ' + difsHuella.join('; ') + '. No se escribió nada' : '') + '. Actualice la lista antes de registrar.');
    }
    candidatos = ctx.rows.filter(function (r) { return r.huella === rec.HUELLA; });
    if (candidatos.length === 1) row = candidatos[0];
    else if (candidatos.length > 1 && rec._match === 'HUELLA_FILA') row = reg.rowByFila[rec.FILA];
    if (!row || row.huella !== rec.HUELLA)
      throw qcErr_('IDENTIFICACION_AMBIGUA', 'Existen ' + candidatos.length + ' filas idénticas y su posición cambió. ' +
        'No se escribió nada. Solicite revisión.');
    }

    // ---------- 3. Control de concurrencia (otro inspector pudo registrar antes) ----------
    var F = ctx.fields;
    var prevLibTxt = String(row.display[F.CANT_LIB]).trim(), prevObsTxt = String(row.display[F.CANT_OBS]).trim();
    if (b.previo && (String(b.previo.lib || '').trim() !== prevLibTxt || String(b.previo.obs || '').trim() !== prevObsTxt)) {
      if (candidatos.length > 1)
        throw qcErr_('IDENTIFICACION_AMBIGUA', 'Hay ' + candidatos.length + ' filas idénticas y no coinciden con lo que usted vio. ' +
          'No se escribió nada. Solicite revisión a PCP.');
      throw qcErr_('CONFLICTO', 'Los valores de esta solicitud cambiaron (liberada: "' + prevLibTxt + '", observada: "' +
        prevObsTxt + '"). Actualice y vuelva a intentar.');
    }

    // ---------- 3b. v1.6 · Operación interrumpida sin resolver en esta solicitud ----------
    // Si una liberación anterior quedó ESCRITURA_PARCIAL / INCOMPLETA_DETECTADA / EN_CURSO, no se acepta otra
    // hasta que el inspector la complete EXPLÍCITAMENTE (b.recuperaOperacion) viendo qué quedó escrito.
    // Así la recuperación queda enlazada a la operación original y nunca se registra dos veces sin saberlo.
    // (Las cantidades del Excel son totales: completar escribe el total indicado, no lo suma.)
    var pendientesOp = operacionesPendientes_(rec.ID);
    if (pendientesOp.length) {
      var idsPend = pendientesOp.map(function (p) { return p.idOperacion; });
      if (!b.recuperaOperacion || idsPend.indexOf(String(b.recuperaOperacion)) < 0) {
        var ep = qcErr_('OPERACION_INTERRUMPIDA_PENDIENTE', 'Esta solicitud tiene una liberación interrumpida sin resolver (operación ' +
          idsPend.map(function (x) { return x.slice(0, 8); }).join(', ') + '). No se escribió nada. ' +
          'Revise qué quedó escrito y complete esa operación de forma explícita.');
        ep.qcExtra = { operacionesPendientes: pendientesOp.map(function (p) {
          return { idOperacion: p.idOperacion, resultado: p.resultado, registradoEn: p.registradoEn, inspector: p.inspector, detalle: p.detalle };
        }) };
        throw ep;
      }
    }

    // ---------- 4. Validación contra cantidad solicitada ----------
    var cant = toNum_(row.values[F.CANT]);
    if (!isFinite(cant) || cant <= 0)
      throw qcErr_('CANTIDAD_SOLICITADA_INVALIDA', 'La cantidad solicitada ("' + row.display[F.CANT] +
        '") no es numérica. Revise con PCP.');
    if (lib + obs > cant + 1e-9)
      throw qcErr_('EXCEDE_SOLICITADO', 'Liberada (' + lib + ') + observada (' + obs + ') supera lo solicitado (' + cant + ').');

    // ---------- 5. Estado según convenciones del Excel ----------
    var estado = obs > 0 ? cfg.ESTADO_OBSERVADO : (lib >= cant ? cfg.ESTADO_LIBERADO : cfg.ESTADO_PARCIAL);

    var sh = ctx.sheet, fila = row.fila;
    var estadoRange = sh.getRange(fila, F.ESTADO + 1);
    estado = matchValidation_(estadoRange, estado);

    // ---------- 5b. v1.6 · Verificación COMPLETA de las columnas de PCP (dentro del bloqueo) ----------
    // Se relee el encabezado y la fila INMEDIATAMENTE antes de escribir y se compara, texto exacto, con
    // lo que el inspector verificó en la app (mapa b.pcp). Cualquier diferencia → no se escribe nada.
    // Nota: Google Sheets no ofrece transacciones atómicas frente a ediciones manuales de PCP; el
    // bloqueo del script no detiene a una persona editando. La relectura del paso 7 detecta los
    // cambios ocurridos durante la escritura (sin revertir nada).
    var difsPcp = verificarPcpCompleto_(ctx, fila, b);
    if (difsPcp === null && String(cfg.EXIGIR_VERIFICACION_COMPLETA || '').toUpperCase() === 'SI')
      throw qcErr_('APP_DESACTUALIZADA', 'Esta versión de COMESA QC no envía la verificación completa de los datos de PCP. ' +
        'Actualice la aplicación. No se escribió nada.');
    if (difsPcp && difsPcp.length) invalidarCompartida_();
    if (difsPcp && difsPcp.length)
      throw qcErr_('SOLICITUD_MODIFICADA', 'PCP modificó esta solicitud: ' + difsPcp.join('; ') +
        '. No se escribió nada. Actualice y revise los datos.');

    // ---------- 5c. v1.6 · Bitácora de la operación: queda EN_CURSO en HISTORIAL ANTES de escribir ----------
    // Google Sheets no ofrece transacciones atómicas: si falla a mitad de la escritura pueden quedar solo
    // algunas celdas de Calidad escritas. La fila EN_CURSO, con un ID único, permite identificar la operación,
    // saber qué celdas llegaron a escribirse y cuáles no, y recuperarla sin duplicar ni sobrescribir.
    // No se reintenta ni se revierte nada automáticamente.
    var previos = {};
    QC_WRITABLE.forEach(function (f) { if (F[f] != null) previos[f] = row.display[F[f]]; });
    var prevObsNota = String(row.display[F.OBS] == null ? '' : row.display[F.OBS]).trim();
    var plan = ['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR'];
    if (observacion !== prevObsNota) plan.push('OBS');
    if (F.PESO_LIB != null) plan.push('PESO_LIB');
    var idOp = idCliente || Utilities.getUuid();
    var tE = Date.now();
    var histFila = appendHistorial_([
      txt_(nowIso_()), rec.ID, fila, txt_(row.display[F.OT]), txt_(row.display[F.CODIGO]),
      txt_(F.DESCRIPCION != null ? row.display[F.DESCRIPCION] : ''), cant, lib, obs, txt_(b.fecha), txt_(b.hora),
      txt_(b.inspector), txt_(observacion), txt_(estado), txt_(JSON.stringify(previos)), 'EN_CURSO',
      'Operación ' + idOp + ' · iniciada · celdas previstas: ' + plan.join(', ') +
        (pendientesOp.length ? ' · completa la operación interrumpida ' + pendientesOp.map(function (p) { return p.idOperacion; }).join(', ') : '')
    ]);
    indiceOpsAgregar_(idOp, histFila, rec.ID);

    // ---------- 6. Escritura celda por celda (lista blanca) ----------
    var antes = null;
    // Números de serie de Sheets: independientes de la zona horaria (evita desfases en horas).
    var fechaDate = dateSerial_(b.fecha);
    var horaDate = timeSerial_(b.hora);
    var res = { escritos: [], omitidos: [], sinCambio: [] };
    var alteradas = [];
    try {
      antes = snapshotRow_(sh, fila, ctx.lastCol);
      // v1.8 · Escritura ÚNICA de las columnas de Calidad (N–T) en una sola llamada a Sheets: reduce a una
      // operación la ventana en la que PCP podía mover o pegar la fila a mitad del registro (caso fila 2850).
      escribirBloqueCalidad_(ctx, fila, {
        CANT_LIB: qtyCell_(lib, prevLibTxt), CANT_OBS: qtyCell_(obs, prevObsTxt), ESTADO: estado,
        FECHA_LIB: fechaDate, HORA_LIB: horaDate, LIB_POR: String(b.inspector)
      }, { FECHA_LIB: 'dd/mm/yyyy', HORA_LIB: 'hh:mm' }, res);
      // OBS (columna U) va aparte: conserva el hipervínculo «VER EVIDENCIA FOTOGRÁFICA» si el registro lo tiene.
      if (observacion !== prevObsNota) escribirObs_(ctx, fila, observacion, rec.ID, res);
      if (F.PESO_LIB != null) ensurePesoFormula_(ctx, fila, res);

      SpreadsheetApp.flush();

      // ---------- 7. Verificación de integridad (nada de PCP cambió) ----------
      var despues = snapshotRow_(sh, fila, ctx.lastCol);
      var permitidas = {};
      QC_WRITABLE.forEach(function (f) { if (F[f] != null) permitidas[F[f]] = true; });
      for (var c = 0; c < ctx.lastCol; c++) {
        if (permitidas[c]) continue;
        var fa = antes.formulas[c], fd = despues.formulas[c];
        if (fa !== fd || (!fa && String(antes.values[c]) !== String(despues.values[c]))) alteradas.push(ctx.headers[c].nombre);
      }
    } catch (errEsc) {
      throw escrituraInterrumpida_(ctx, row, fila, idOp, histFila, plan, previos, antes, res, errEsc);
    }
    // v1.6 · Opción A aprobada: se DETECTA, se registra y se alerta. No se revierte nada.
    var resultado = alteradas.length ? 'MODIFICADA_DURANTE_ESCRITURA' : 'OK';
    if (alteradas.length) {
      logAux_('MODIFICADA_DURANTE_ESCRITURA', 'Fila ' + fila + ' · OT ' + txt_(row.display[F.OT]) + ' · columnas: ' + alteradas.join(', ') +
        ' · inspector ' + txt_(b.inspector) + ' · la liberación quedó escrita; revisar con PCP.');
      alertaSistema_('Liberación con cambios simultáneos de PCP',
        'Fila ' + fila + ' · OT ' + txt_(row.display[F.OT]) + ': PCP modificó ' + alteradas.join(', ') + ' mientras se registraba. Revise.',
        'MOD_ESCRITURA_' + fila);
    }

    // ---------- 8. Historial: se completa la fila EN_CURSO de esta operación ----------
    var detalleFinal = 'Operación ' + idOp + ' · Escritos: ' + res.escritos.join(', ') +
      (res.sinCambio.length ? ' | Sin cambio: ' + res.sinCambio.join(', ') : '') +
      (res.omitidos.length ? ' | Omitidos: ' + res.omitidos.join('; ') : '') +
      (alteradas.length ? ' | MODIFICADA DURANTE LA ESCRITURA: ' + alteradas.join(', ') : '') +
      (difsPcp === null ? ' | Verificación completa: no enviada (app anterior a v1.6)' : ' | Verificación completa: OK') +
      (pendientesOp.length ? ' | Completa la operación interrumpida ' + pendientesOp.map(function (p) { return p.idOperacion; }).join(', ') : '');
    tiempos.escribir = Date.now() - tE;
    try { actualizarHistorial_(histFila, idOp, resultado, detalleFinal); }
    catch (eh) {
      // El Excel YA quedó escrito correctamente; solo falló el cierre del historial. La fila queda EN_CURSO
      // y la revisión periódica la marcará para verificar. No se reintenta la liberación.
      logAux_('ERROR', 'Operación ' + idOp + ' · fila ' + fila + ' escrita, pero no se pudo cerrar HISTORIAL: ' + String(eh && eh.message || eh));
    }

    // La operación interrumpida queda enlazada a la que la completó (nunca se borra ni se reescribe su detalle).
    pendientesOp.forEach(function (p) {
      try { actualizarHistorial_(p.n, p.idOperacion, 'RECUPERADA', p.detalle + ' | Completada por la operación ' + idOp + ' (' + nowIso_() + ')'); }
      catch (er) { logAux_('ERROR', 'No se pudo marcar RECUPERADA la operación ' + p.idOperacion + ': ' + er); }
      logAux_('OPERACION_RECUPERADA', 'Operación ' + p.idOperacion + ' completada por ' + idOp + ' · fila ' + fila);
    });

    // v1.9.0 · La fila YA ESCRITA, con el mismo formato que la sincronización: la app la aplica al instante
    // (la pieza sale de Pendientes sin esperar la siguiente consulta). Es lo que confirmó el servidor, no una suposición.
    var filaApp = null;
    try {
      var dNueva = sh.getRange(fila, 1, 1, ctx.lastCol).getDisplayValues()[0];
      if (F.OBS != null && dNueva[F.OBS] && tieneLineaEnlace_(dNueva[F.OBS])) dNueva[F.OBS] = obsSinEnlace_(dNueva[F.OBS]);
      filaApp = filaApp_(rec, fila, dNueva, fingerprint_(dNueva, F), hasAll_(dNueva, F, READY_FIELDS), cfg);
    } catch (eFa) { filaApp = null; }
    tiempos.total = Date.now() - tLib0;
    return {
      ok: resultado === 'OK', code: resultado === 'OK' ? undefined : 'MODIFICADA_DURANTE_ESCRITURA', escrita: true,
      filaApp: filaApp, tiempos: tiempos,
      idOperacion: idOp, operacionesCompletadas: pendientesOp.map(function (p) { return p.idOperacion; }),
      message: resultado === 'OK' ? 'Liberación registrada en el Excel (fila ' + fila + ').' :
        'La liberación SE REGISTRÓ en la fila ' + fila + ', pero durante la escritura cambiaron: ' + alteradas.join(', ') +
        '. Revise los datos con PCP. No se revirtió nada.',
      columnasModificadas: alteradas,
      fila: fila, estado: estado, escritos: res.escritos, omitidos: res.omitidos
    };
  });
}

/**
 * v1.6 · Compara, texto exacto, las columnas de PCP de la fila con lo que verificó la app.
 * Devuelve null si la app no envió la verificación (APK anterior), [] si todo coincide, o la lista
 * de diferencias (valores, columnas nuevas, eliminadas o movidas). Solo lectura.
 */
function verificarPcpCompleto_(ctx, fila, b) {
  if (!b || !b.pcp || typeof b.pcp !== 'object') return null;
  var sh = ctx.sheet;
  var hdr = sh.getRange(ctx.headerRow, 1, 1, ctx.lastCol).getDisplayValues()[0];
  var vals = sh.getRange(fila, 1, 1, ctx.lastCol).getDisplayValues()[0];
  var qc = {};
  QC_WRITABLE.forEach(function (f) { qc[f] = true; });
  var actuales = [], porNombre = {}, difs = [];
  for (var c = 0; c < hdr.length; c++) {
    var nombre = String(hdr[c] == null ? '' : hdr[c]).replace(/\s+/g, ' ').trim() || ('Columna ' + colLetter_(c + 1));
    var campo = null;
    for (var f in FIELD_ALIASES) if (FIELD_ALIASES[f].indexOf(norm_(nombre)) >= 0) { campo = f; break; }
    if (campo && qc[campo]) continue;
    var clave = nombre, k = 2;
    while (porNombre.hasOwnProperty(clave)) clave = nombre + ' #' + (k++);
    porNombre[clave] = String(vals[c] == null ? '' : vals[c]).trim();
    actuales.push(clave);
  }
  var enviados = Object.keys(b.pcp);
  actuales.forEach(function (n) {
    if (!Object.prototype.hasOwnProperty.call(b.pcp, n)) { difs.push(n + ' (columna nueva)'); return; }
    var antes = String(b.pcp[n] == null ? '' : b.pcp[n]).trim();
    if (antes !== porNombre[n]) difs.push(n + ': «' + antes + '» → «' + porNombre[n] + '»');
  });
  enviados.forEach(function (n) { if (!porNombre.hasOwnProperty(n)) difs.push(n + ' (columna eliminada)'); });
  if (Array.isArray(b.pcpOrden) && !difs.length) {
    var ordenApp = b.pcpOrden.map(String).join('|'), ordenAhora = actuales.join('|');
    if (ordenApp !== ordenAhora) difs.push('Columnas de PCP movidas (orden distinto al verificado)');
  }
  return difs;
}

/** ÚNICO punto de escritura sobre el Excel original. */
function writeQcCell_(ctx, field, fila, value, res, numberFormat) {
  if (QC_WRITABLE.indexOf(field) < 0) throw qcErr_('CAMPO_NO_AUTORIZADO', 'Campo no autorizado: ' + field);
  var col = ctx.fields[field];
  if (col == null) throw qcErr_('COLUMNA_NO_RECONOCIDA', 'No se encontró la columna para ' + field);
  if (fila <= ctx.headerRow) throw qcErr_('FILA_INVALIDA', 'Fila inválida.');
  // Doble verificación: el encabezado actual de esa columna sigue siendo el esperado.
  var hdr = norm_(ctx.sheet.getRange(ctx.headerRow, col + 1).getDisplayValue());
  if (FIELD_ALIASES[field].indexOf(hdr) < 0)
    throw qcErr_('COLUMNA_CAMBIO', 'El encabezado de la columna ' + field + ' cambió durante la operación. No se escribió.');
  if (value === null) { if (res.sinCambio) res.sinCambio.push(field); return; } // nada que escribir
  var rg = ctx.sheet.getRange(fila, col + 1);
  if (rg.getFormula()) { res.omitidos.push(field + ' (tiene fórmula, no se sobrescribe)'); return; }
  rg.setValue(value);
  res.escritos.push(field);            // v1.6: se anota apenas Sheets acepta el valor (bitácora de escritura)
  if (numberFormat) {
    var nf = String(rg.getNumberFormat() || '');
    if (nf === '' || nf === 'General' || nf === '0' || nf === '0.###############') rg.setNumberFormat(numberFormat);
  }
}

/** PESO LIBERADO: respeta la fórmula existente; si la fila nueva no la tiene, copia la de la fila superior. */
function ensurePesoFormula_(ctx, fila, res) {
  var col = ctx.fields.PESO_LIB;
  var rg = ctx.sheet.getRange(fila, col + 1);
  if (rg.getFormula()) { res.omitidos.push('PESO_LIB (fórmula existente, se recalcula sola)'); return; }
  if (String(rg.getDisplayValue()).trim() !== '') { res.omitidos.push('PESO_LIB (valor manual existente, no se modifica)'); return; }
  var desde = Math.max(ctx.headerRow + 1, fila - QC.FORMULA_LOOKBACK);
  if (desde >= fila) { res.omitidos.push('PESO_LIB (sin fórmula de referencia)'); return; }
  var arr = ctx.sheet.getRange(desde, col + 1, fila - desde, 1).getFormulasR1C1();
  for (var i = arr.length - 1; i >= 0; i--) {
    if (arr[i][0]) {
      if (QC_WRITABLE.indexOf('PESO_LIB') < 0) return;
      var hdr = norm_(ctx.sheet.getRange(ctx.headerRow, col + 1).getDisplayValue());
      if (FIELD_ALIASES.PESO_LIB.indexOf(hdr) < 0) throw qcErr_('COLUMNA_CAMBIO', 'Cambió el encabezado de PESO LIBERADO.');
      rg.setFormulaR1C1(arr[i][0]);
      res.escritos.push('PESO_LIB (fórmula de la fila ' + (desde + i) + ')');
      return;
    }
  }
  res.omitidos.push('PESO_LIB (sin fórmula de referencia)');
}

/** Si la celda ESTADO tiene lista desplegable, usa exactamente el valor permitido. */
function matchValidation_(range, estado) {
  var dv = range.getDataValidation();
  if (!dv) return estado;
  if (String(dv.getCriteriaType()) !== String(SpreadsheetApp.DataValidationCriteria.VALUE_IN_LIST)) return estado;
  var vals = dv.getCriteriaValues()[0] || [];
  for (var i = 0; i < vals.length; i++) if (norm_(vals[i]) === norm_(estado)) return vals[i];
  throw qcErr_('ESTADO_NO_VALIDO', 'El estado "' + estado + '" no está en la lista del Excel (' + vals.join(', ') + ').');
}

function qtyCell_(n, prevTxt) {
  if (n === 0) return prevTxt === '' ? null : ''; // convención del Excel: 0 se deja en blanco
  return n;
}

function snapshotRow_(sh, fila, lastCol) {
  var rg = sh.getRange(fila, 1, 1, lastCol);
  return { values: rg.getValues()[0], formulas: rg.getFormulas()[0] };
}

/* =================================================================
 * LECTURA DINÁMICA DEL EXCEL
 * ================================================================= */

function loadSource_(opts) {
  opts = opts || {};
  var id = modo_() === 'PRODUCCION' ? QC.SHEET_ID_ORIGINAL : QC.SHEET_ID_PRUEBA;
  id = prop_('SHEET_ID') || id;
  var ss = SpreadsheetApp.openById(id);
  var found = findSheet_(ss);
  var sh = found.sheet, hd = found.header;
  var lastRow = sh.getLastRow(), lastCol = sh.getLastColumn();
  var rows = [], disp = [];
  if (lastRow > hd.row) {
    var rg = sh.getRange(hd.row + 1, 1, lastRow - hd.row, lastCol);
    disp = rg.getDisplayValues();
    var vals = opts.soloMostrados ? disp : rg.getValues();   // las escrituras siempre leen getValues()
    var F = hd.fields;
    // v1.8 · La línea del hipervínculo de evidencias no forma parte de la observación: se quita al leer
    // (la app, las comparaciones y la verificación trabajan con el texto original de Calidad).
    if (F.OBS != null) for (var j = 0; j < disp.length; j++) {
      var o = disp[j][F.OBS];
      if (o && tieneLineaEnlace_(o)) disp[j][F.OBS] = obsSinEnlace_(o);
    }
    for (var i = 0; i < disp.length; i++) {
      var d = disp[i];
      if (!hasAny_(d, F, ['OT', 'CODIGO', 'DESCRIPCION'])) continue;
      rows.push({
        fila: hd.row + 1 + i,
        values: vals[i],
        display: d,
        ready: hasAll_(d, F, READY_FIELDS),
        huella: fingerprint_(d, F),
        clave: normField_(d, F, 'OT') + '|' + normField_(d, F, 'CODIGO')
      });
    }
  }
  var missing = QC_REQUIRED_FOR_WRITE.filter(function (f) { return hd.fields[f] == null; });
  return {
    ss: ss, sheet: sh, sheetName: sh.getName(), headerRow: hd.row, lastRow: lastRow, lastCol: lastCol,
    headers: hd.headers, fields: hd.fields, warnings: hd.warnings, missingForWrite: missing, rows: rows, disp: disp
  };
}

function findSheet_(ss) {
  var wanted = prop_('SHEET_NAME');
  var sheets = wanted ? [ss.getSheetByName(wanted)] : ss.getSheets();
  if (wanted && !sheets[0]) throw qcErr_('HOJA_NO_ENCONTRADA', 'No existe la hoja "' + wanted + '".');
  var best = null;
  sheets.forEach(function (sh) {
    var lc = sh.getLastColumn(), lr = Math.min(sh.getLastRow(), QC.MAX_HEADER_SCAN);
    if (lc < 1 || lr < 1) return;
    var top = sh.getRange(1, 1, lr, lc).getDisplayValues();
    var hd = detectHeader_(top);
    if (!hd || hd.fields.OT == null) return;
    var score = hd.score * 100000 + sh.getLastRow();
    if (!best || score > best.score) best = { sheet: sh, header: hd, score: score };
  });
  if (!best) throw qcErr_('ENCABEZADOS_NO_ENCONTRADOS', 'No se encontró una hoja con encabezados reconocibles (OT, Código, etc.).');
  return best;
}

function detectHeader_(top) {
  var best = null;
  for (var r = 0; r < top.length; r++) {
    var m = mapHeaders_(top[r]);
    if (m.score >= 4 && (!best || m.score > best.score)) { m.row = r + 1; best = m; }
  }
  return best;
}

function mapHeaders_(cells) {
  var byField = {}, headers = [];
  for (var c = 0; c < cells.length; c++) {
    var name = String(cells[c] == null ? '' : cells[c]).replace(/\s+/g, ' ').trim();
    var n = norm_(name), field = null;
    for (var f in FIELD_ALIASES) if (FIELD_ALIASES[f].indexOf(n) >= 0) { field = f; break; }
    headers.push({ indice: c, nombre: name || ('Columna ' + colLetter_(c + 1)), normalizado: n, campo: field });
    if (field) (byField[field] = byField[field] || []).push(c);
  }
  var fields = {}, warnings = [], score = 0;
  Object.keys(byField).forEach(function (f) {
    if (byField[f].length === 1) { fields[f] = byField[f][0]; score++; }
    else {
      warnings.push('El campo ' + f + ' aparece en varias columnas (' + byField[f].map(function (i) { return colLetter_(i + 1); })
        .join(', ') + '); no se usará para escribir.');
      byField[f].forEach(function (i) { headers[i].campo = null; headers[i].ambiguo = f; });
    }
  });
  QC_REQUIRED_FOR_WRITE.forEach(function (f) {
    if (fields[f] == null && !byField[f]) warnings.push('No se reconoce la columna ' + f + ' (¿cambió de nombre?).');
  });
  return { fields: fields, headers: headers, warnings: warnings, score: score };
}

function fingerprint_(d, F) {
  var parts = KEY_FIELDS.map(function (f) { return normField_(d, F, f); });
  return md5_(parts.join('|'));
}

/* =================================================================
 * BASE AUXILIAR: identificadores internos e historial
 * ================================================================= */

function aux_() {
  var id = prop_('AUX_ID');
  if (id && __memo.aux && __memo.auxId === id) return __memo.aux;
  if (id) { try { __memo.aux = SpreadsheetApp.openById(id); __memo.auxId = id; return __memo.aux; } catch (e) { /* se recrea */ } }
  var ss = SpreadsheetApp.create(prop_('AUX_NAME') || QC.AUX_NAME);
  setProp_('AUX_ID', ss.getId());
  ensureAuxSheets_(ss);
  return ss;
}

function ensureAuxSheets_(ss) {
  var spec = { REGISTROS: REG_COLS, HISTORIAL: HIST_COLS, CONFIG: ['CLAVE', 'VALOR'], LOG: ['FECHA', 'TIPO', 'DETALLE'],
    RESPALDOS: RESP_COLS, ALIAS: ALIAS_COLS, ESTADISTICA: ESTAD_COLS, FOTOS: FOTOS_COLS };
  Object.keys(spec).forEach(function (name) {
    var sh = ss.getSheetByName(name);
    if (!sh) { sh = ss.insertSheet(name); sh.getRange(1, 1, 1, spec[name].length).setValues([spec[name]]); sh.setFrozenRows(1); }
    else if (sh.getLastColumn() < spec[name].length) {
      // Hoja auxiliar de una versión anterior: se agregan solo los encabezados nuevos (a la derecha).
      var desde = Math.max(1, sh.getLastColumn() + 1);
      sh.getRange(1, desde, 1, spec[name].length - desde + 1).setValues([spec[name].slice(desde - 1)]);
    }
  });
  var cfg = ss.getSheetByName('CONFIG');
  var existing = cfg.getLastRow() > 1 ? cfg.getRange(2, 1, cfg.getLastRow() - 1, 1).getValues().map(function (r) { return r[0]; }) : [];
  Object.keys(DEFAULT_CONFIG).forEach(function (k) {
    if (existing.indexOf(k) < 0) cfg.appendRow([k, DEFAULT_CONFIG[k]]);
  });
}

function auxSheet_(name) {
  var ss = aux_();
  var sh = ss.getSheetByName(name);
  if (!sh) { ensureAuxSheets_(ss); sh = ss.getSheetByName(name); }
  return sh;
}

function loadRegistry_() {
  var sh = auxSheet_('REGISTROS');
  if (sh.getLastColumn() < REG_COLS.length) ensureAuxSheets_(aux_()); // migración automática de versiones previas
  var n = sh.getLastRow() - 1;
  if (n <= 0) return [];
  var crudo = sh.getRange(2, 1, n, REG_COLS.length).getValues();
  __memo.regPrevio = crudo.map(function (r) { return JSON.stringify(r.map(function (v) { return v instanceof Date ? v.getTime() : v; })); });
  return crudo.map(function (r) {
    var o = {};
    REG_COLS.forEach(function (k, i) { o[k] = r[i]; });
    o.FILA = Number(o.FILA);
    if (o.DETECTADO_LIMA instanceof Date) o.DETECTADO_LIMA = Utilities.formatDate(o.DETECTADO_LIMA, QC.TZ, 'yyyy-MM-dd HH:mm:ss');
    o.DETECTADO_LIMA = String(o.DETECTADO_LIMA || '').replace(/^'/, '');
    return o;
  });
}

function saveRegistry_(list) {
  if (!list.length) return;
  var sh = auxSheet_('REGISTROS'); // hoja auxiliar propia (no es el Excel de PCP)
  var filas = list.map(function (o) { return REG_COLS.map(function (k) { return o[k] == null ? '' : o[k]; }); });
  // v1.5.0: escribe SOLO los bloques de filas que cambiaron (antes se reescribían ~2.700 filas en cada escaneo).
  var previo = __memo.regPrevio;   // instantánea leída por loadRegistry_ en esta ejecución
  var sello = function (r) { return JSON.stringify(r.map(function (v) { return v instanceof Date ? v.getTime() : v; })); };
  if (!previo || previo.length > filas.length) {
    sh.getRange(2, REG_COLS.indexOf('DETECTADO_LIMA') + 1, filas.length, 1).setNumberFormat('@');
    sh.getRange(2, 1, filas.length, REG_COLS.length).setValues(filas);
  } else {
    var i = 0, bloques = 0;
    while (i < filas.length) {
      if (i < previo.length && previo[i] === sello(filas[i])) { i++; continue; }
      var j = i;
      while (j < filas.length && !(j < previo.length && previo[j] === sello(filas[j]))) j++;
      if (i >= previo.length) sh.getRange(i + 2, REG_COLS.indexOf('DETECTADO_LIMA') + 1, j - i, 1).setNumberFormat('@');
      sh.getRange(i + 2, 1, j - i, REG_COLS.length).setValues(filas.slice(i, j));
      bloques++; i = j;
    }
    __memo.bloquesEscritos = (__memo.bloquesEscritos || 0) + bloques;
  }
  __memo.regPrevio = filas.map(sello);
}

/**
 * Reconciliación fila ↔ identificador interno.
 * 1) misma huella y misma fila; 2) misma huella en otra fila (PCP ordenó/insertó filas);
 * 3) misma fila y misma clave OT|Código (PCP corrigió un dato); 4) solicitud nueva.
 */
function syncRegistry_(ctx) {
  resetRegistryIfSheetChanged_();
  var reg = loadRegistry_();
  var baseline = reg.length === 0;
  var now = Date.now(), changed = false, used = {};
  var byHuella = {};
  reg.forEach(function (r) { (byHuella[r.HUELLA] = byHuella[r.HUELLA] || []).push(r); });
  var assigned = {};
  var rowsReady = ctx.rows.filter(function (r) { return r.ready; });
  reg.forEach(function (r) { r._prevActivo = r.ESTADO_REG === 'ACTIVO'; });

  function assign(row, rec, how) {
    used[rec.ID] = true; assigned[row.fila] = rec; rec._match = how;
    if (rec.FILA !== row.fila || rec.HUELLA !== row.huella || rec.ESTADO_REG !== 'ACTIVO' || rec.CLAVE !== row.clave) {
      if (rec.HUELLA !== row.huella || rec.CLAVE !== row.clave) rec.ULTIMO_CAMBIO = now;
      rec.FILA = row.fila; rec.HUELLA = row.huella; rec.CLAVE = row.clave; rec.ESTADO_REG = 'ACTIVO'; changed = true;
    }
  }
  rowsReady.forEach(function (row) {
    var hit = (byHuella[row.huella] || []).filter(function (r) { return !used[r.ID] && r.FILA === row.fila; })[0];
    if (hit) assign(row, hit, 'HUELLA_FILA');
  });
  rowsReady.forEach(function (row) {
    if (assigned[row.fila]) return;
    var hit = (byHuella[row.huella] || []).filter(function (r) { return !used[r.ID]; })[0];
    if (hit) assign(row, hit, 'HUELLA');
  });
  rowsReady.forEach(function (row) {
    if (assigned[row.fila]) return;
    var hit = reg.filter(function (r) { return !used[r.ID] && r.FILA === row.fila && r.CLAVE === row.clave; })[0];
    if (hit) assign(row, hit, 'FILA_CLAVE');
  });
  var F = ctx.fields;
  // Corrección en el mismo lugar: la fila estaba activa en el escaneo anterior y ahora su contenido cambió
  // (PCP corrigió OT/código, o terminó de escribir una fila copiada). No es una solicitud nueva.
  var correcciones = [];
  rowsReady.forEach(function (row) {
    if (assigned[row.fila]) return;
    var hit = reg.filter(function (r) { return !used[r.ID] && r._prevActivo && r.FILA === row.fila; })[0];
    if (!hit) return;
    var antes = hit.OT + '/' + hit.CODIGO;
    assign(row, hit, 'EDICION');
    hit.OT = row.display[F.OT]; hit.CODIGO = row.display[F.CODIGO];
    if (hit.NOTIFICADO === 'SI' || hit.NOTIFICADO === 'BASE') correcciones.push('fila ' + row.fila + ': ' + antes + ' → ' + hit.OT + '/' + hit.CODIGO);
  });
  if (correcciones.length) logAux_('CORRECCION_PCP', 'Filas corregidas por PCP (sin nuevo aviso): ' + correcciones.join(', '));
  rowsReady.forEach(function (row) {
    if (assigned[row.fila]) return;
    var rec = {
      ID: Utilities.getUuid(), HUELLA: row.huella, CLAVE: row.clave, FILA: row.fila, PRIMERA_VEZ: now,
      NOTIFICADO: baseline ? 'BASE' : 'NO', ESTADO_REG: 'ACTIVO',
      OT: row.display[F.OT], CODIGO: row.display[F.CODIGO],
      DETECTADO_LIMA: fechaLima_(now), ULTIMO_CAMBIO: now
    };
    if (!baseline) { setProp_('PEND_NOTIF', '1'); __memo.nuevas = (__memo.nuevas || 0) + 1; } // el escaneo rápido no debe saltarse esta solicitud
    reg.push(rec); used[rec.ID] = true; assigned[row.fila] = rec; rec._match = 'NUEVO'; changed = true;
  });
  // v1.5.0: duplicados exactos (misma huella en dos filas activas) → el aviso queda en REVISION (no se
  // notifica) hasta que PCP los diferencie; se registra para revisión. Al diferenciarse vuelve a NO.
  if (!baseline) {
    var porHuella = {};
    reg.forEach(function (r) { if (used[r.ID]) (porHuella[r.HUELLA] = porHuella[r.HUELLA] || []).push(r); });
    var revisar = [];
    var primero = {};                     // el registro más antiguo de cada huella conserva su estado
    Object.keys(porHuella).forEach(function (h) {
      primero[h] = porHuella[h].slice().sort(function (a, b) { return (Number(a.PRIMERA_VEZ) || 0) - (Number(b.PRIMERA_VEZ) || 0) || a.FILA - b.FILA; })[0].ID;
    });
    reg.forEach(function (r) {
      if (!used[r.ID]) return;
      var dup = porHuella[r.HUELLA].length > 1 && primero[r.HUELLA] !== r.ID;
      if (dup && r.NOTIFICADO === 'NO') { r.NOTIFICADO = 'REVISION'; changed = true; revisar.push('fila ' + r.FILA + ' ' + r.OT + '/' + r.CODIGO); }
      else if (!dup && r.NOTIFICADO === 'REVISION') { r.NOTIFICADO = 'NO'; r.ULTIMO_CAMBIO = now; changed = true; setProp_('PEND_NOTIF', '1'); }
    });
    if (revisar.length) logAux_('DUPLICADO_REVISION', 'Filas idénticas a otra solicitud activa: no se notifican hasta que se diferencien → ' + revisar.join(', '));
  }
  reg.forEach(function (r) {
    if (!used[r.ID] && r.ESTADO_REG !== 'NO_ENCONTRADO') { r.ESTADO_REG = 'NO_ENCONTRADO'; changed = true; }
    if (!r.DETECTADO_LIMA && Number(r.PRIMERA_VEZ)) { r.DETECTADO_LIMA = fechaLima_(Number(r.PRIMERA_VEZ)); changed = true; }
  });
  if (changed) { saveRegistry_(reg); invalidarCompartida_(); }
  var byId = {}, byFila = {}, rowByFila = {};
  reg.forEach(function (r) { byId[r.ID] = r; });
  Object.keys(assigned).forEach(function (f) { byFila[f] = assigned[f]; });
  ctx.rows.forEach(function (r) { rowByFila[r.fila] = r; });
  return { list: reg, byId: byId, byFila: byFila, rowByFila: rowByFila };
}

/** Si se cambia de la copia de prueba al original, se reinicia la línea base (sin notificaciones masivas). */
function resetRegistryIfSheetChanged_() {
  var current = modo_() + ':' + (prop_('SHEET_ID') || '');
  var prev = prop_('REG_SHEET');
  if (prev === current) return;
  var ss = aux_();
  var sh = ss.getSheetByName('REGISTROS');
  if (sh && sh.getLastRow() > 1) sh.setName('REGISTROS_' + Utilities.formatDate(new Date(), QC.TZ, 'yyyyMMdd_HHmmss'));
  ensureAuxSheets_(ss);
  setProp_('REG_SHEET', current);
}

/** Agrega una fila al historial como TEXTO plano (evita que Sheets convierta '2026-11-20' o '09:45' en fecha). */
function appendHistorial_(row) {
  var sh = auxSheet_('HISTORIAL');
  var n = sh.getLastRow() + 1;
  var rg = sh.getRange(n, 1, 1, row.length);
  rg.setNumberFormat('@');
  rg.setValues([row.map(function (v) { return String(v == null ? '' : v); })]);
  return n;
}

/** v1.6 · Operaciones de una solicitud (ID del registro) que quedaron sin cerrar. Solo lectura de HISTORIAL. */
var RESULTADOS_PENDIENTES = ['EN_CURSO', 'ESCRITURA_PARCIAL', 'INCOMPLETA_DETECTADA'];

/**
 * v1.7 · Índice de operaciones ABIERTAS (Propiedades del script, no hojas): {idOp: {n: fila HISTORIAL, id: solicitud}}.
 * Permite encontrar una operación pendiente aunque haya quedado más atrás de las últimas 500 filas.
 * Se agrega al crear la fila EN_CURSO y se quita cuando la operación queda cerrada.
 */
function indiceOps_() {
  try { var o = JSON.parse(prop_('OPS_ABIERTAS') || '{}'); return o && typeof o === 'object' ? o : {}; } catch (e) { return {}; }
}
function guardarIndiceOps_(o) {
  try { if (Object.keys(o).length) setProp_('OPS_ABIERTAS', JSON.stringify(o)); else deleteProp_('OPS_ABIERTAS'); }
  catch (e) { logAux_('ERROR', 'Índice de operaciones abiertas: ' + String(e && e.message || e)); }
}
function indiceOpsAgregar_(idOp, n, recId) { var o = indiceOps_(); o[idOp] = { n: n, id: String(recId) }; guardarIndiceOps_(o); }
function indiceOpsQuitar_(idOp) { var o = indiceOps_(); if (o[idOp]) { delete o[idOp]; guardarIndiceOps_(o); } }

function filaOperacion_(sh, n, vals) {
  var iId = HIST_COLS.indexOf('ID'), iR = HIST_COLS.indexOf('RESULTADO'), iD = HIST_COLS.indexOf('DETALLE'), iI = HIST_COLS.indexOf('INSPECTOR');
  var m = String(vals[iD]).match(/^Operación (\S+)/);
  return m ? { n: n, idOperacion: m[1], recId: String(vals[iId]), resultado: vals[iR], registradoEn: vals[0], inspector: vals[iI], detalle: vals[iD] } : null;
}

function operacionesPendientes_(recId) {
  var sh = auxSheet_('HISTORIAL'), last = sh.getLastRow(), out = [], vistos = {};
  var agregar = function (op) {
    if (!op || vistos[op.idOperacion] || op.recId !== String(recId) || RESULTADOS_PENDIENTES.indexOf(op.resultado) < 0) return;
    vistos[op.idOperacion] = true;
    out.push(op);
  };
  // 1) Índice de operaciones abiertas (cualquier antigüedad).
  var idx = indiceOps_();
  Object.keys(idx).forEach(function (k) {
    var e = idx[k];
    if (String(e.id) !== String(recId) || !(e.n > 1 && e.n <= last)) return;
    var op = filaOperacion_(sh, e.n, sh.getRange(e.n, 1, 1, HIST_COLS.length).getDisplayValues()[0]);
    if (op && op.idOperacion === k) agregar(op);
  });
  // 2) Respaldo: últimas 500 filas (operaciones anteriores al índice).
  var take = Math.min(500, last - 1);
  if (take > 0) {
    var ini = last - take + 1, vals = sh.getRange(ini, 1, take, HIST_COLS.length).getDisplayValues();
    vals.forEach(function (r, i) { agregar(filaOperacion_(sh, ini + i, r)); });
  }
  return out.sort(function (a, b) { return b.n - a.n; });   // la más reciente primero
}

/**
 * v1.6 · Completa RESULTADO y DETALLE de la fila de HISTORIAL de una operación (solo base auxiliar).
 * Comprueba que la fila sea la de esa operación (ID en DETALLE); si no, la busca entre las últimas 500.
 */
function actualizarHistorial_(n, idOp, resultado, detalle) {
  var sh = auxSheet_('HISTORIAL');
  var iR = HIST_COLS.indexOf('RESULTADO'), iD = HIST_COLS.indexOf('DETALLE');
  var esLa = function (k) { return String(sh.getRange(k, iD + 1).getDisplayValue()).indexOf('Operación ' + idOp) === 0; };
  if (!(n > 1 && esLa(n))) {
    n = 0;
    var last = sh.getLastRow(), take = Math.min(500, last - 1);
    if (take > 0) {
      var det = sh.getRange(last - take + 1, iD + 1, take, 1).getDisplayValues();
      for (var i = det.length - 1; i >= 0; i--) if (String(det[i][0]).indexOf('Operación ' + idOp) === 0) { n = last - take + 1 + i; break; }
    }
    if (!n) throw new Error('No se encontró en HISTORIAL la operación ' + idOp);
  }
  sh.getRange(n, iR + 1, 1, 2).setValues([[String(resultado), String(detalle)]]);
  if (RESULTADOS_PENDIENTES.indexOf(String(resultado)) < 0) indiceOpsQuitar_(idOp);
}

/**
 * v1.6 · Fallo durante la escritura de las celdas de Calidad. Relee la fila (solo lectura), determina
 * qué celdas llegaron a escribirse y cuáles no, cierra la operación como ESCRITURA_PARCIAL, registra
 * LOG y alerta, y devuelve el error para la app. NO reintenta ni revierte nada.
 */
function escrituraInterrumpida_(ctx, row, fila, idOp, histFila, plan, previos, antes, res, errEsc) {
  var F = ctx.fields, escritas = res.escritos.map(function (x) { return String(x).split(' ')[0]; });
  var pcpCambiadas = [], relectura = 'OK';
  try {
    var ahora = snapshotRow_(ctx.sheet, fila, ctx.lastCol);
    var disp = ctx.sheet.getRange(fila, 1, 1, ctx.lastCol).getDisplayValues()[0];
    QC_WRITABLE.forEach(function (f) {
      if (F[f] == null || escritas.indexOf(f) >= 0) return;
      if (String(disp[F[f]]).trim() !== String(previos[f] == null ? '' : previos[f]).trim()) escritas.push(f);
    });
    if (antes) {
      var qc = {}; QC_WRITABLE.forEach(function (f) { if (F[f] != null) qc[F[f]] = true; });
      for (var c = 0; c < ctx.lastCol; c++) {
        if (qc[c]) continue;
        if (antes.formulas[c] !== ahora.formulas[c] || (!antes.formulas[c] && String(antes.values[c]) !== String(ahora.values[c])))
          pcpCambiadas.push(ctx.headers[c].nombre);
      }
    }
  } catch (e2) { relectura = 'no se pudo releer la fila: ' + String(e2 && e2.message || e2); }
  var omitidas = res.omitidos.map(function (x) { return String(x).split(' ')[0]; });
  var noEscritas = plan.filter(function (f) {
    return escritas.indexOf(f) < 0 && omitidas.indexOf(f) < 0 && res.sinCambio.indexOf(f) < 0;
  });
  var causa = String(errEsc && errEsc.message || errEsc);
  var det = 'Operación ' + idOp + ' · INTERRUMPIDA: ' + causa +
    ' | Escritas: ' + (escritas.length ? escritas.join(', ') : 'ninguna') +
    ' | No escritas: ' + (noEscritas.length ? noEscritas.join(', ') : 'ninguna') +
    (res.sinCambio.length ? ' | Sin cambio: ' + res.sinCambio.join(', ') : '') +
    (omitidas.length ? ' | Omitidas: ' + omitidas.join(', ') : '') +
    ' | Relectura: ' + relectura +
    (pcpCambiadas.length ? ' | PCP cambió durante la operación: ' + pcpCambiadas.join(', ') : '') +
    ' | No se reintentó ni se revirtió nada.';
  // Sin ninguna celda escrita (y relectura confirmada) no hay nada que recuperar: FALLIDA_SIN_ESCRITURA.
  var parcial = escritas.length > 0 || relectura !== 'OK';
  try { actualizarHistorial_(histFila, idOp, parcial ? 'ESCRITURA_PARCIAL' : 'FALLIDA_SIN_ESCRITURA', det); }
  catch (e3) { logAux_('ERROR', 'No se pudo cerrar HISTORIAL de la operación ' + idOp + ' (queda EN_CURSO): ' + e3); }
  var ot = txt_(row.display[F.OT]);
  logAux_(parcial ? 'ESCRITURA_PARCIAL' : 'ESCRITURA_FALLIDA', 'Fila ' + fila + ' · OT ' + ot + ' · ' + det);
  if (parcial) alertaSistema_('Liberación interrumpida: revisar', 'Fila ' + fila + ' · OT ' + ot + ' · operación ' + idOp.slice(0, 8) +
    ': quedaron escritas ' + (escritas.length ? escritas.join(', ') : 'ninguna') + '.', 'PARCIAL_' + idOp.slice(0, 8));
  var err = qcErr_(parcial ? 'ESCRITURA_PARCIAL' : 'ESCRITURA_FALLIDA', escritas.length ?
    'La escritura en el Excel quedó INCOMPLETA. Se escribieron: ' + escritas.join(', ') + '. No se escribieron: ' +
      (noEscritas.length ? noEscritas.join(', ') : 'ninguna') + '. No vuelva a registrar con este formulario: ' +
      'el administrador debe revisar la operación ' + idOp.slice(0, 8) + ' antes de completar la fila.' :
    (parcial ? 'Google Sheets falló durante la escritura y no se pudo confirmar qué quedó escrito (operación ' + idOp.slice(0, 8) + '). ' +
      'No vuelva a registrar con este formulario: revise la solicitud.' :
    'Google Sheets falló antes de escribir. No se escribió ninguna celda (operación ' + idOp.slice(0, 8) + '). ' +
      'Actualice los datos y vuelva a registrar.'));
  err.qcExtra = { idOperacion: idOp, fila: fila, celdasEscritas: escritas, celdasNoEscritas: noEscritas,
    celdasSinCambio: res.sinCambio, celdasOmitidas: omitidas, pcpCambiadas: pcpCambiadas, escrituraParcial: parcial };
  return err;
}

/**
 * v1.6 · Revisión periódica (cada 5 min, desde tareasRemotas_): operaciones que siguen EN_CURSO más de
 * 10 min (más que el máximo de ejecución de Apps Script) se marcan INCOMPLETA_DETECTADA con las celdas de
 * Calidad que difieren de VALORES_PREVIOS. Solo LEE el Excel; escribe únicamente en la base auxiliar.
 */
function revisarOperacionesEnCurso_(ahoraMs) {
  var sh = auxSheet_('HISTORIAL'), last = sh.getLastRow(), n = last - 1;
  if (n <= 0) return [];
  var take = Math.min(n, 300), ini = last - take + 1;
  var vals = sh.getRange(ini, 1, take, HIST_COLS.length).getDisplayValues();
  var iR = HIST_COLS.indexOf('RESULTADO'), iP = HIST_COLS.indexOf('VALORES_PREVIOS'), out = [], src = null;
  // v1.7: además de las últimas 300 filas, las operaciones del índice de abiertas que estén más atrás.
  var filas = vals.map(function (r, i) { return { n: ini + i, r: r }; });
  var idx = indiceOps_();
  Object.keys(idx).forEach(function (k) {
    var e = idx[k];
    if (e.n > 1 && e.n < ini) filas.unshift({ n: e.n, r: sh.getRange(e.n, 1, 1, HIST_COLS.length).getDisplayValues()[0] });
  });
  filas.forEach(function (x) {
    var r = x.r;
    if (r[iR] !== 'EN_CURSO') return;
    var t = Date.parse(String(r[0]) + '-05:00');
    if (isFinite(t) && (ahoraMs || Date.now()) - t < 10 * 60000) return;
    var idOp = (String(r[iR + 1]).match(/^Operación (\S+)/) || [])[1] || '';
    var fila = Number(r[2]), cambiadas = [], nota = '';
    try {
      if (!src) { var ss = SpreadsheetApp.openById(prop_('SHEET_ID') || (modo_() === 'PRODUCCION' ? QC.SHEET_ID_ORIGINAL : QC.SHEET_ID_PRUEBA)); src = findSheet_(ss); }
      var prev = JSON.parse(r[iP] || '{}'), F = src.header.fields;
      var disp = src.sheet.getRange(fila, 1, 1, src.sheet.getLastColumn()).getDisplayValues()[0];
      QC_WRITABLE.forEach(function (f) {
        if (F[f] != null && String(disp[F[f]]).trim() !== String(prev[f] == null ? '' : prev[f]).trim()) cambiadas.push(f);
      });
      nota = 'celdas de Calidad distintas de los valores previos: ' + (cambiadas.length ? cambiadas.join(', ') : 'ninguna');
    } catch (e) { nota = 'no se pudo releer la fila: ' + String(e && e.message || e); }
    var det = r[iR + 1] + ' | Detectada por la revisión periódica · ' + nota + ' · revise la fila ' + fila + '. No se corrigió nada.';
    sh.getRange(x.n, iR + 1, 1, 2).setValues([['INCOMPLETA_DETECTADA', det]]);
    logAux_('ESCRITURA_PARCIAL', 'Operación ' + idOp + ' sin cerrar · fila ' + fila + ' · OT ' + r[3] + ' · ' + nota);
    alertaSistema_('Liberación sin confirmar: revisar', 'Fila ' + fila + ' · OT ' + r[3] + ' · ' + nota, 'INCOMPLETA_' + idOp.slice(0, 8));
    out.push(fila);
  });
  return out;
}

function apiHistorial_(limit) {
  var sh = auxSheet_('HISTORIAL');
  var n = sh.getLastRow() - 1;
  if (n <= 0) return { ok: true, items: [] };
  var take = Math.min(n, Math.max(1, limit));
  var vals = sh.getRange(sh.getLastRow() - take + 1, 1, take, HIST_COLS.length).getDisplayValues();
  var items = vals.reverse().map(function (r) {
    var o = {}; HIST_COLS.forEach(function (k, i) { o[k] = r[i]; }); return o;
  });
  return { ok: true, items: items };
}

function countLiberacionesHoy_() {
  var sh = auxSheet_('HISTORIAL');
  var n = sh.getLastRow() - 1;
  if (n <= 0) return 0;
  var hoy = Utilities.formatDate(new Date(), QC.TZ, 'yyyy-MM-dd');
  var take = Math.min(n, 1000);
  var vals = sh.getRange(sh.getLastRow() - take + 1, 1, take, HIST_COLS.length).getDisplayValues();
  var iR = HIST_COLS.indexOf('RESULTADO');
  // v1.6: también cuenta las liberaciones escritas con alerta (MODIFICADA_DURANTE_ESCRITURA).
  return vals.filter(function (r) { return String(r[0]).slice(0, 10) === hoy && (r[iR] === 'OK' || r[iR] === 'MODIFICADA_DURANTE_ESCRITURA'); }).length;
}

function logAux_(tipo, detalle) {
  try { auxSheet_('LOG').appendRow([nowIso_(), tipo, String(detalle).slice(0, 2000)]); } catch (e) { /* sin bloqueo */ }
}

/* =================================================================
 * CONFIGURACIÓN (lista de inspectores editable)
 * ================================================================= */

function getConfig_() {
  if (__memo.cfg) return JSON.parse(__memo.cfg);
  var sh = auxSheet_('CONFIG');
  var cfg = {};
  Object.keys(DEFAULT_CONFIG).forEach(function (k) { cfg[k] = DEFAULT_CONFIG[k]; });
  if (sh.getLastRow() > 1) sh.getRange(2, 1, sh.getLastRow() - 1, 2).getValues().forEach(function (r) {
    if (r[0]) cfg[String(r[0]).trim()] = String(r[1] == null ? '' : r[1]);
  });
  __memo.cfg = JSON.stringify(cfg);
  // El horario se guarda también en una propiedad: el planificador lo consulta cada minuto sin abrir CONFIG.
  var h = JSON.stringify(normalizarHorario_(cfg.NOTIF_INICIO, cfg.NOTIF_FIN));
  if (prop_('HORARIO_NOTIF') !== h) setProp_('HORARIO_NOTIF', h);
  return cfg;
}

function publicConfig_(cfg) {
  return {
    inspectores: splitList_(cfg.INSPECTORES),
    estadoLiberado: cfg.ESTADO_LIBERADO,
    estadoObservado: cfg.ESTADO_OBSERVADO,
    estadosPendientes: String(cfg.ESTADOS_PENDIENTES).split(';').map(function (s) { return s.trim(); }),
    palabrasFundicion: splitList_(cfg.PALABRAS_FUNDICION),
    palabrasMetalmecanica: splitList_(cfg.PALABRAS_METALMECANICA),
    horarioNotificaciones: (function () { var h = normalizarHorario_(cfg.NOTIF_INICIO, cfg.NOTIF_FIN);
      return { inicio: h.inicio, fin: h.fin, zona: QC.TZ, predeterminado: h.predeterminado, advertencia: h.advertencia || '' }; })()
  };
}

function apiSetInspectores_(b) {
  var list = (b.inspectores || []).map(function (s) { return String(s).replace(/[;\n]/g, ' ').trim(); })
    .filter(function (s) { return s.length >= 3 && s.length <= 60; });
  var uniq = list.filter(function (s, i) { return list.indexOf(s) === i; });
  if (uniq.length < 1 || uniq.length > 20) throw qcErr_('LISTA_INVALIDA', 'La lista debe tener entre 1 y 20 nombres.');
  return withLock_(function () {
    var sh = auxSheet_('CONFIG');
    var keys = sh.getRange(2, 1, Math.max(1, sh.getLastRow() - 1), 1).getValues();
    for (var i = 0; i < keys.length; i++) {
      if (keys[i][0] === 'INSPECTORES') { sh.getRange(i + 2, 2).setValue(uniq.join(';')); delete __memo.cfg; break; }
    }
    logAux_('CONFIG', 'Inspectores: ' + uniq.join(';'));
    return { ok: true, inspectores: uniq };
  });
}

/* =================================================================
 * NOTIFICACIONES (disparador cada 5 minutos)
 * ================================================================= */

/**
 * Disparador cada 5 minutos: detecta solicitudes nuevas de PCP y envía push FCM al topic.
 * Estados de NOTIFICADO en la base auxiliar:
 *   BASE (existía al instalar) · NO (pendiente) · ENVIANDO · SI · REINTENTO_1 · REINTENTO_2 · ERROR
 * Anti-duplicados: (1) se marca ENVIANDO antes de enviar; (2) cada aviso lleva tag = ID interno,
 * por lo que Android reemplaza (no duplica) una notificación repetida de la misma solicitud.
 * Solo LEE el Excel original: no escribe nada en él.
 */
function revisarNuevasSolicitudes() {
  reiniciarMemo_();
  var t0 = Date.now();
  // Entorno de pruebas: la medición se detiene sola (la cuota diaria de activadores es de la CUENTA y se comparte).
  if (entornoPruebas_() && t0 > Number(prop_('PRUEBAS_HASTA') || 0)) { detenerPruebas(); return; }
  var min = minutoDelDia_(t0);
  var plan = { ejecutar: true, nivel: 'NORMAL', intervalo: 1 };
  var r = { tipo: 'OMITIDA', motivo: '' };
  try {
    // Mantenimiento del disparador: cada hora (antes: cada minuto) o tras un despliegue.
    if (min % QC.DISPARADOR_CADA_MIN === 0 || prop_('DISPARADOR_VER') !== QC.VERSION) {
      try { asegurarDisparador_(); setProp_('DISPARADOR_VER', QC.VERSION); } catch (e) { logAux_('DISPARADOR_ERROR', String(e && e.stack || e)); }
    }
    plan = planificarRevision_(t0);
    // Tareas remotas de CONFIG: como máximo cada 5 min (antes: cada minuto).
    if (min % QC.TAREAS_CADA_MIN === 0) { try { tareasRemotas_(); } catch (e) { logAux_('TAREA_REMOTA_ERROR', String(e && e.stack || e)); } }
    if (!plan.ejecutar) { r.motivo = plan.motivo; return; }
    try { respaldoDiarioSiCorresponde_(); } catch (e) { logAux_('RESPALDO_ERROR', String(e && e.stack || e)); }
    r = escanearYNotificar_(t0);
    if (plan.nivel === 'NORMAL' || plan.nivel === 'ELEVADO') {      // no esenciales: se suspenden en nivel crítico
      try { organizarRespaldosSiCorresponde_(); } catch (e) { logAux_('RESPALDO_ORGANIZACION_ERROR', String(e && e.message || e)); }
      try { recordatorioPendientesSiCorresponde_(Date.now()); } catch (e) { logAux_('RECORDATORIO_ERROR', String(e && e.message || e)); }
      try { correoSemanalSiCorresponde_(Date.now()); } catch (e) { logAux_('CORREO_RESPALDO_ERROR', String(e && e.message || e)); }
    }
  } catch (e) {
    r = { tipo: 'FALLIDA', motivo: String(e && e.message || e).slice(0, 200) };
    logAux_('ESCANEO_ERROR', String(e && e.stack || e));
  } finally {
    registrarEjecucion_(t0, Date.now(), plan, r);
  }
}

/**
 * Escaneo: primero una lectura LIVIANA (solo columnas clave de PCP) que detecta si pudo haber
 * solicitudes nuevas o cambios de identificación. Si nada cambió y no hay avisos pendientes, termina.
 */
function escanearYNotificar_(t0) {
  var ahora0 = t0 || Date.now();
  var hor = horarioNotif_(ahora0);
  var det;
  try { det = detectarCambios_(ahora0); } catch (e) { det = { accion: 'COMPLETO', motivo: 'DETECTOR_ERROR' }; }
  var pend0 = prop_('PEND_NOTIF');
  var necesita = det.accion === 'COMPLETO' || pend0 === '1' || (pend0 === 'DIFERIDO' && hor.enHorario);
  if (!necesita) return { tipo: det.verificado ? 'VERIFICACION' : 'RAPIDA', motivo: det.motivo };
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) return { tipo: 'OCUPADA', motivo: 'otra ejecución en curso' };   // no es un error
  var salida = { tipo: 'COMPLETA', motivo: pend0 === 'DIFERIDO' && hor.enHorario && det.accion !== 'COMPLETO' ? 'INICIO_HORARIO' : det.motivo };
  try { (function () {
    var ctx = loadSource_({ soloMostrados: true });
    var reg = syncRegistry_(ctx);
    guardarEstadoDetector_(ctx, Date.now());
    var ahora = Date.now();
    var F0 = ctx.fields, cfg0 = getConfig_();
    var pendEstados = String(cfg0.ESTADOS_PENDIENTES).split(';').map(norm_);
    var sigue = function (r) {            // ¿la solicitud sigue PENDIENTE en el Excel en este momento?
      var row = reg.rowByFila[r.FILA];
      if (!row || F0.ESTADO == null) return true;
      return pendEstados.indexOf(norm_(row.display[F0.ESTADO])) >= 0;
    };

    // 1) Recuperación: un ENVIANDO cuya fecha-hora de inicio supera el plazo pertenece a una
    //    ejecución interrumpida (todo envío ocurre dentro del bloqueo, que se libera al morir la
    //    ejecución). Cuenta como un intento: REINTENTO_1 → REINTENTO_2 → ERROR (sin bucles).
    //    Si el aviso alcanzó a salir, el reenvío lleva la misma etiqueta (tag) y Android lo
    //    reemplaza en vez de duplicarlo.
    var recuperadas = [];
    reg.list.forEach(function (r) {
      if (r.NOTIFICADO !== 'ENVIANDO') return;
      var inicio = r.ENVIO_INICIO instanceof Date ? r.ENVIO_INICIO.getTime() : (Number(r.ENVIO_INICIO) || 0); // sin fecha: vencido
      if (ahora - inicio < QC.ENVIO_TIMEOUT_MS) return;
      r.NOTIFICADO = siguienteIntento_(r.ENVIO_PREVIO || 'NO');
      recuperadas.push(r.OT + '/' + r.CODIGO + ' → ' + r.NOTIFICADO);
    });
    if (recuperadas.length) {
      saveRegistry_(reg.list);
      logAux_('FCM_RECUPERADO', 'Envíos interrumpidos recuperados: ' + recuperadas.join(', '));
    }

    // v1.5.0: una solicitud liberada u observada antes del aviso ya no se notifica (NO_REQUERIDO).
    var noReq = [];
    reg.list.forEach(function (r) {
      if (r.ESTADO_REG === 'ACTIVO' && esPendienteNotif_(r.NOTIFICADO) && !sigue(r)) { r.NOTIFICADO = 'NO_REQUERIDO'; noReq.push(r.OT + '/' + r.CODIGO); }
    });
    if (noReq.length) { saveRegistry_(reg.list); logAux_('FCM_NO_REQUERIDO', 'Atendidas antes del aviso (no se notifican): ' + noReq.join(', ')); }
    var pend = reg.list.filter(function (r) {
      if (r.ESTADO_REG !== 'ACTIVO' || !esPendienteNotif_(r.NOTIFICADO)) return false;
      if (r.NOTIFICADO !== 'NO') return true; // reintentos: sin espera
      var cambio = Number(r.ULTIMO_CAMBIO) || Number(r.PRIMERA_VEZ) || 0;
      return ahora - cambio >= QC.ESTABLE_MS;  // aún se está escribiendo: se avisa en el próximo escaneo
    });
    var quedan = function () {
      var hay = reg.list.some(function (r) { return r.ESTADO_REG === 'ACTIVO' && (esPendienteNotif_(r.NOTIFICADO) || r.NOTIFICADO === 'ENVIANDO'); });
      // Fuera de horario las pendientes de aviso no necesitan escaneo completo hasta el inicio del horario.
      setProp_('PEND_NOTIF', hay ? (hor.enHorario ? '1' : 'DIFERIDO') : '0');
      resumenNotificaciones_(reg.list);
    };
    if (!pend.length) { quedan(); return; }
    if (!hor.enHorario) {                 // v1.5.0: fuera de horario se registra, no se avisa
      if (prop_('DIFERIDO_LOG') !== hor.proximoInicio) {
        setProp_('DIFERIDO_LOG', hor.proximoInicio);
        logAux_('FCM_DIFERIDO', pend.length + ' solicitud(es) detectadas fuera del horario ' + hor.inicio + '–' + hor.fin + '; se avisará desde ' + hor.proximoInicio);
      }
      quedan();
      return;
    }
    var diferidas = pend0 === 'DIFERIDO';
    if (!prop_('FCM_SERVICE_ACCOUNT')) {
      logAux_('FCM', 'Falta la propiedad FCM_SERVICE_ACCOUNT: ' + pend.length + ' solicitudes nuevas esperan aviso.');
      quedan();
      return;
    }
    // 2) Marca ANTES de enviar, con fecha-hora de inicio y estado previo.
    pend.forEach(function (r) { r.ENVIO_PREVIO = r.NOTIFICADO; r.ENVIO_INICIO = new Date(ahora); r.NOTIFICADO = 'ENVIANDO'; });
    saveRegistry_(reg.list);

    // 3) Envío: hasta 5 avisos individuales; desde 6, un aviso agrupado con los IDs.
    //    v1.5.0: lo acumulado fuera de horario sale en UN solo aviso agrupado al iniciar el horario.
    var grupos = (diferidas && pend.length > 1) || pend.length > QC.MAX_NOTIF_INDIVIDUALES ? [pend] : pend.map(function (r) { return [r]; });
    grupos.forEach(function (g) {
      var res;
      if (g.length === 1) {
        var n = contenidoNotificacion_(g[0], reg.rowByFila[g[0].FILA], ctx.fields);
        res = sendFcm_(n.titulo, n.cuerpo, n.datos, String(g[0].ID));
      } else {
        var l = contenidoLote_(g, reg.rowByFila, ctx.fields, diferidas);
        res = sendFcm_(l.titulo, l.cuerpo, l.datos, 'lote_' + Utilities.formatDate(new Date(), QC.TZ, 'yyyyMMdd_HHmm'));
      }
      g.forEach(function (r) { r.NOTIFICADO = res.ok ? 'SI' : siguienteIntento_(r.ENVIO_PREVIO); });
      __memo.fcmOk = (__memo.fcmOk || 0) + (res.ok ? 1 : 0); __memo.fcmErr = (__memo.fcmErr || 0) + (res.ok ? 0 : 1);
      logAux_(res.ok ? 'FCM_OK' : 'FCM_ERROR', (res.ok ? 'Enviado: ' : 'Fallo: ') + g.map(function (r) { return r.OT + '/' + r.CODIGO; }).join(', ') +
        (res.ok ? '' : ' | ' + res.detalle));
    });
    saveRegistry_(reg.list);
    quedan();
  })(); } finally { lock.releaseLock(); }
  return salida;
}

/* ---------- Contenido de notificaciones: hora del Excel (A/B) vs. hora de detección del sistema ---------- */

function camposSolicitud_(rec, row, F) {
  var v = function (f) { return row && F[f] != null ? String(row.display[F[f]] || '').trim() : ''; };
  var detMs = Number(rec.PRIMERA_VEZ) || Date.now();
  var excelMs = instanteExcel_(v('FECHA'), v('HORA_SOL'), detMs);
  return {
    ot: v('OT') || String(rec.OT || ''), item: v('ITEM'), codigo: v('CODIGO') || String(rec.CODIGO || ''),
    descripcion: v('DESCRIPCION'), solicitadoPor: v('SOLICITADO_POR'), fechaExcel: v('FECHA'), horaExcel: v('HORA_SOL'),
    ubicacion: v('UBICACION'),
    detectado: rec.DETECTADO_LIMA || fechaLima_(detMs), detMs: detMs,
    retrasoMin: excelMs == null ? null : Math.round((detMs - excelMs) / 60000)
  };
}

function textoRetraso_(min) {
  if (min == null) return '';
  if (min < 0) return ' (hora del Excel posterior a la detección)';
  if (min < 60) return ' (+' + min + ' min)';
  return ' (+' + Math.floor(min / 60) + ' h ' + (min % 60) + ' min)';
}

function contenidoNotificacion_(rec, row, F) {
  var c = camposSolicitud_(rec, row, F);
  var det = Utilities.formatDate(new Date(c.detMs), QC.TZ, 'dd/MM HH:mm');
  var excel = (c.fechaExcel || 's/f') + ' ' + (c.horaExcel || 's/h');
  // v1.8 · Formato compacto: solo código, OT, ubicación, solicitante, hora del Excel y hora de detección.
  var cuerpo = ['COD: ' + c.codigo + '   OT: ' + c.ot,
    c.ubicacion ? 'UBICACIÓN: ' + c.ubicacion : '',
    c.solicitadoPor ? 'SOLICITADO: ' + c.solicitadoPor : '',
    'EXCEL: ' + excel + '   DETECTADO: ' + det + textoRetraso_(c.retrasoMin)].filter(String).join('\n');
  return {
    titulo: 'ALERTA DE LIBERACIÓN',
    cuerpo: cuerpo,
    datos: { tipo: 'nueva', id: String(rec.ID), fila: String(rec.FILA), ot: c.ot, item: c.item, codigo: c.codigo,
      descripcion: c.descripcion.slice(0, 120), solicitadoPor: c.solicitadoPor, fechaExcel: c.fechaExcel, horaExcel: c.horaExcel,
      detectado: c.detectado, retrasoMin: c.retrasoMin == null ? '' : String(c.retrasoMin), ubicacion: c.ubicacion }
  };
}

function contenidoLote_(g, rowByFila, F, fueraHorario) {
  var lineas = g.slice(0, 3).map(function (r) {
    var c = camposSolicitud_(r, rowByFila[r.FILA], F);
    return 'COD ' + c.codigo + ' · OT ' + c.ot + (c.ubicacion ? ' · ' + c.ubicacion : '') + ' · Excel ' + (c.horaExcel || 's/h');
  });
  if (g.length > 3) lineas.push('… y ' + (g.length - 3) + ' más');
  lineas.push('Detectadas: ' + Utilities.formatDate(new Date(), QC.TZ, 'dd/MM HH:mm'));
  return {
    titulo: g.length + (fueraHorario ? ' SOLICITUDES RECIBIDAS FUERA DE HORARIO' : ' NUEVAS SOLICITUDES DE LIBERACIÓN'),
    cuerpo: lineas.join('\n'),
    datos: { tipo: 'lote', cantidad: String(g.length), detectado: fechaLima_(Date.now()),
      ids: g.slice(0, QC.MAX_IDS_LOTE).map(function (x) { return String(x.ID); }).join(',') }
  };
}

/* ---------- Escaneo rápido, disparador único y presupuesto de cuota ---------- */

/** Firma de las columnas que identifican solicitudes (no incluye las de Calidad). Solo lectura. */
function firmaClave_() {
  try {
    var id = modo_() === 'PRODUCCION' ? QC.SHEET_ID_ORIGINAL : QC.SHEET_ID_PRUEBA;
    id = prop_('SHEET_ID') || id;
    var found = findSheet_(SpreadsheetApp.openById(id));
    var sh = found.sheet, F = found.header.fields;
    var cols = KEY_FIELDS.concat(READY_FIELDS).map(function (f) { return F[f]; }).filter(function (c) { return c != null; });
    if (!cols.length) return '';
    var c0 = Math.min.apply(null, cols), c1 = Math.max.apply(null, cols);
    var lr = sh.getLastRow();
    var d = lr > found.header.row ? sh.getRange(found.header.row + 1, c0 + 1, lr - found.header.row, c1 - c0 + 1).getDisplayValues() : [];
    return md5_(modo_() + '|' + sh.getName() + '|' + JSON.stringify(F) + '|' + lr + '|' + d.map(function (r) { return r.join('\u0001'); }).join('\u0002'));
  } catch (e) { return ''; }   // ante cualquier duda, escaneo completo
}

/** Exactamente UN disparador de revisarNuevasSolicitudes, cada QC.ESCANEO_MINUTOS. Crea antes de borrar. */
function asegurarDisparador_() {
  var mios = ScriptApp.getProjectTriggers().filter(function (t) { return t.getHandlerFunction() === 'revisarNuevasSolicitudes'; });
  var deseado = String(QC.ESCANEO_MINUTOS);
  if (mios.length === 1 && prop_('DISPARADOR_MINUTOS') === deseado) return;
  var nuevo = ScriptApp.newTrigger('revisarNuevasSolicitudes').timeBased().everyMinutes(QC.ESCANEO_MINUTOS).create();
  mios.forEach(function (t) { if (t.getUniqueId() !== nuevo.getUniqueId()) ScriptApp.deleteTrigger(t); });
  setProp_('DISPARADOR_MINUTOS', deseado);
  logAux_('DISPARADOR', 'Disparador único cada ' + deseado + ' min (antes: ' + mios.length + ' disparador(es))');
}

function presupuestoPermite_(ms) {
  var usado = Number(prop_('USO_MS_' + Utilities.formatDate(new Date(ms), QC.TZ, 'yyyyMMdd')) || 0);
  if (usado < QC.PRESUPUESTO_MS_DIA) return true;
  return Number(Utilities.formatDate(new Date(ms), QC.TZ, 'm')) % 5 === 0;   // modo ahorro: cada 5 min
}

function sumarPresupuesto_(ms) {
  var k = 'USO_MS_' + Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyyMMdd');
  setProp_(k, String(Number(prop_(k) || 0) + ms));
}

function esPendienteNotif_(n) { return n === 'NO' || n === 'REINTENTO_1' || n === 'REINTENTO_2'; }
function siguienteIntento_(n) { return n === 'NO' ? 'REINTENTO_1' : (n === 'REINTENTO_1' ? 'REINTENTO_2' : 'ERROR'); }

/** Envía un mensaje FCM HTTP v1 al topic general. Devuelve {ok, detalle}; nunca lanza excepción. */
function sendFcm_(title, body, data, tag, opts) {
  opts = opts || {};
  try {
    var sa = JSON.parse(prop_('FCM_SERVICE_ACCOUNT'));
    var token = fcmAccessToken_(sa);
    var msg = {
      message: {
        topic: opts.topic || QC.TOPIC,
        notification: { title: title, body: body },
        data: data,
        android: {
          priority: 'HIGH',
          ttl: '86400s',
          notification: {
            channel_id: opts.canal || QC.CANAL_ANDROID,
            icon: 'ic_stat_comesa',
            color: '#2E9E5B',
            tag: tag,
            default_sound: true,
            notification_priority: 'PRIORITY_HIGH'
          }
        }
      }
    };
    var resp = UrlFetchApp.fetch('https://fcm.googleapis.com/v1/projects/' + sa.project_id + '/messages:send', {
      method: 'post', contentType: 'application/json', headers: { Authorization: 'Bearer ' + token },
      payload: JSON.stringify(msg), muteHttpExceptions: true
    });
    var code = resp.getResponseCode();
    if (code === 401) CacheService.getScriptCache().remove('fcm_token');
    return code === 200 ? { ok: true, detalle: resp.getContentText() } : { ok: false, detalle: 'HTTP ' + code + ': ' + resp.getContentText().slice(0, 500) };
  } catch (e) {
    return { ok: false, detalle: String(e) };
  }
}

/** Verifica las credenciales del backend con Firebase (no envía ninguna notificación). */
function verificarFCM() {
  var raw = prop_('FCM_SERVICE_ACCOUNT');
  if (!raw) { Logger.log('Falta la propiedad FCM_SERVICE_ACCOUNT.'); return; }
  var sa = JSON.parse(raw);
  CacheService.getScriptCache().remove('fcm_token');
  fcmAccessToken_(sa);
  var triggers = ScriptApp.getProjectTriggers().filter(function (t) { return t.getHandlerFunction() === 'revisarNuevasSolicitudes'; });
  Logger.log('OK: credenciales válidas. Proyecto Firebase: %s | Cuenta: %s | Disparador cada 5 min: %s',
    sa.project_id, sa.client_email, triggers.length ? 'activo' : 'NO EXISTE (ejecute instalar)');
}

/**
 * Envía UN aviso push real al topic con la solicitud más reciente del Excel,
 * para comprobar la cadena completa (backend → FCM → celulares). Opcional.
 */
function enviarNotificacionDePrueba() {
  var ctx = loadSource_();
  var reg = syncRegistry_(ctx);
  var last = ctx.rows.filter(function (r) { return r.ready; }).pop();
  var rec = last && reg.byFila[last.fila];
  if (!rec) { Logger.log('No hay solicitudes completas en la hoja.'); return; }
  var res = sendFcm_('COMESA QC (prueba de configuración)', 'OT ' + rec.OT + '. Código ' + rec.CODIGO + '. Pulse para ver el detalle.',
    { tipo: 'nueva', id: String(rec.ID), fila: String(rec.FILA), ot: String(rec.OT), codigo: String(rec.CODIGO) }, 'prueba_' + rec.ID);
  Logger.log(res.ok ? 'Enviado a todos los dispositivos suscritos: ' + res.detalle : 'ERROR: ' + res.detalle);
}

function fcmAccessToken_(sa) {
  var cache = CacheService.getScriptCache();
  var cached = cache.get('fcm_token');
  if (cached) return cached;
  var now = Math.floor(Date.now() / 1000);
  var enc = function (o) { return Utilities.base64EncodeWebSafe(JSON.stringify(o)).replace(/=+$/, ''); };
  var unsigned = enc({ alg: 'RS256', typ: 'JWT' }) + '.' + enc({
    iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600
  });
  var sig = Utilities.base64EncodeWebSafe(Utilities.computeRsaSha256Signature(unsigned, sa.private_key)).replace(/=+$/, '');
  var resp = UrlFetchApp.fetch('https://oauth2.googleapis.com/token', {
    method: 'post', muteHttpExceptions: true,
    payload: { grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: unsigned + '.' + sig }
  });
  var j = JSON.parse(resp.getContentText());
  if (!j.access_token) throw new Error('No se obtuvo token FCM: ' + resp.getContentText());
  cache.put('fcm_token', j.access_token, 3000);
  return j.access_token;
}

/* =================================================================
 * INSTALACIÓN (ejecutar manualmente desde el editor)
 * ================================================================= */

/** 1) Ejecutar una vez. Crea la base auxiliar, la clave de la app y el disparador. */
function instalar() {
  if (!prop_('MODO')) setProp_('MODO', 'PRUEBA');
  if (!prop_('APP_KEY')) setProp_('APP_KEY', Utilities.getUuid().replace(/-/g, ''));
  ensureAuxSheets_(aux_());
  setProp_('DISPARADOR_MINUTOS', '');
  asegurarDisparador_();                                            // un único disparador, cada QC.ESCANEO_MINUTOS
  var d = apiDiagnostico_();
  withLock_(function () { syncRegistry_(loadSource_()); }); // línea base: no notifica lo existente
  // v1.7: la clave no se escribe completa en el registro de ejecución (visible para los editores del proyecto).
  Logger.log('MODO: %s | APP_KEY: %s | AUX: %s', prop_('MODO'), mascaraClave_(prop_('APP_KEY')), aux_().getUrl());
  Logger.log('Hoja: %s | Encabezado fila %s | Filas: %s | Escritura habilitada: %s',
    d.hoja, d.filaEncabezado, d.totalFilas, d.escrituraHabilitada);
  Logger.log('Advertencias: %s', JSON.stringify(d.advertencias));
}

/**
 * Verificación PREVIA al paso a producción. SOLO LECTURA: no cambia MODO, no toca REGISTROS
 * y no escribe en ningún Excel. Abre el ORIGINAL e informa:
 *   hoja y encabezados detectados, columnas de Calidad reconocidas, total de filas, últimas
 *   solicitudes, pendientes, y si la cuenta del backend PUEDE EDITAR (Range.canEdit) cada
 *   columna autorizada de Calidad (incluye rangos protegidos).
 */
function verificarProduccion() {
  var ss = SpreadsheetApp.openById(QC.SHEET_ID_ORIGINAL);
  var found = findSheet_(ss);
  var sh = found.sheet, hd = found.header;
  var lastRow = sh.getLastRow();
  var n = Math.max(0, lastRow - hd.row);
  var F = hd.fields;
  var faltan = QC_REQUIRED_FOR_WRITE.filter(function (f) { return F[f] == null; });
  var permisos = {};
  QC_WRITABLE.forEach(function (f) {
    if (F[f] == null) { permisos[f] = 'COLUMNA NO RECONOCIDA'; return; }
    permisos[f] = n > 0 && sh.getRange(hd.row + 1, F[f] + 1, n, 1).canEdit() ? 'PUEDE EDITAR' : 'SIN PERMISO';
  });
  var pend = 0, ultimas = [];
  if (n > 0) {
    var disp = sh.getRange(hd.row + 1, 1, n, sh.getLastColumn()).getDisplayValues();
    var pendientes = splitList_(DEFAULT_CONFIG.ESTADOS_PENDIENTES).map(norm_).concat(['']);
    disp.forEach(function (d) {
      if (hasAll_(d, F, READY_FIELDS) && pendientes.indexOf(norm_(d[F.ESTADO])) >= 0) pend++;
    });
    ultimas = disp.slice(-5).map(function (d) { return d[F.FECHA] + ' | OT ' + d[F.OT] + ' | ' + d[F.CODIGO] + ' | ' + d[F.ESTADO]; });
  }
  var ok = faltan.length === 0 && Object.keys(permisos).every(function (k) { return permisos[k] === 'PUEDE EDITAR'; });
  var r = {
    resultado: ok ? 'LISTO PARA PRODUCCION' : 'NO ACTIVAR PRODUCCION',
    modoActual: modo_(), cuentaBackend: 'propietario del proyecto Apps Script (ejecuta como USER_DEPLOYING)',
    archivo: ss.getName(), hoja: sh.getName(), filaEncabezado: hd.row, filasConDatos: n,
    pendientesPorLiberar: pend, columnasCalidadNoReconocidas: faltan, permisosEscritura: permisos,
    advertencias: hd.warnings, ultimasSolicitudes: ultimas
  };
  Logger.log(JSON.stringify(r, null, 2));
  return r;
}

/**
 * Tareas remotas controladas desde la hoja CONFIG de la base auxiliar (las ejecuta el disparador
 * de 5 minutos, que siempre corre el código más reciente). Permiten administrar el backend sin
 * abrir el editor de Apps Script:
 *   VERIFICAR_PRODUCCION = SI → ejecuta verificarProduccion() (solo lectura) y registra el resultado en LOG.
 *   ACTIVAR_PRODUCCION   = SI → vuelve a verificar y SOLO si el resultado es "LISTO PARA PRODUCCION"
 *                               cambia MODO a PRODUCCION. Si no, no cambia nada y registra el motivo.
 * Cada tarea se ejecuta una vez: su valor pasa a "HECHO …" o "RECHAZADO …".
 */
function tareasRemotas_() {
  try { revisarOperacionesEnCurso_(); } catch (e) { logAux_('ERROR', 'revisarOperacionesEnCurso_: ' + String(e && e.message || e)); }
  var cfg = getConfig_();
  var si = function (k) { return String(cfg[k] || '').trim().toUpperCase() === 'SI'; };
  try { tareasEvidencias_(cfg, si); } catch (ev) { logAux_('ERROR', 'tareasEvidencias_: ' + String(ev && ev.message || ev)); }
  if (si('VERIFICAR_PRODUCCION')) {
    setConfig_('VERIFICAR_PRODUCCION', 'EN CURSO ' + nowIso_());
    var v = verificarProduccion();
    logAux_('VERIFICACION_PRODUCCION', JSON.stringify(v));
    setConfig_('VERIFICAR_PRODUCCION', 'HECHO ' + nowIso_() + ' → ' + v.resultado);
  }
  if (si('RESPALDAR_AHORA')) {
    setConfig_('RESPALDAR_AHORA', 'EN CURSO ' + nowIso_());
    var b = respaldarOriginal_('MANUAL', { pruebaRestauracion: true });
    setConfig_('RESPALDAR_AHORA', (b.ok ? 'HECHO ' : 'FALLÓ ') + nowIso_() + ' → ' + b.resultado + ' ' + (b.url || ''));
  }
  if (si('ORGANIZAR_RESPALDOS')) {
    // v1.4.0: ordena los respaldos existentes en la carpeta dedicada (mover, nunca borrar) y aplica retención.
    setConfig_('ORGANIZAR_RESPALDOS', 'EN CURSO ' + nowIso_());
    deleteProp_('RESPALDOS_ORG_INTENTO');
    var res = 'OK';
    try { organizarRespaldosSiCorresponde_(); aplicarRetencion_(Date.now()); }
    catch (eo) { res = 'FALLÓ: ' + String(eo.message || eo).slice(0, 160); }
    setConfig_('ORGANIZAR_RESPALDOS', 'HECHO ' + nowIso_() + ' → ' + (prop_('RESPALDOS_ORGANIZADOS') === QC.VERSION ? 'carpeta organizada' : res));
  }
  if (si('PREPARAR_PRODUCCION')) {
    // Procedimiento previo SIN activar: respaldo PRE_PRODUCCION + restauración + verificación. Nunca cambia MODO.
    setConfig_('PREPARAR_PRODUCCION', 'EN CURSO ' + nowIso_());
    var modoAntes = modo_();
    var pr = respaldarOriginal_('PRE_PRODUCCION', { pruebaRestauracion: true });
    var pv = verificarProduccion();
    logAux_('PREPARACION_PRODUCCION', JSON.stringify({ respaldo: pr.resultado, archivoId: pr.archivoId, restauracion: pr.restauracion,
      verificacion: pv.resultado, modoAntes: modoAntes, modoDespues: modo_() }));
    setConfig_('PREPARAR_PRODUCCION', 'HECHO ' + nowIso_() + ' → respaldo ' + pr.resultado + ', verificación ' + pv.resultado +
      ', MODO ' + modo_() + ' (sin cambios)');
  }
  if (si('ACTIVAR_PRODUCCION')) {
    setConfig_('ACTIVAR_PRODUCCION', 'EN CURSO ' + nowIso_());
    // Regla: sin copia de seguridad íntegra y restaurable del original, NO se activa producción.
    var r = respaldarOriginal_('PRE_PRODUCCION', { pruebaRestauracion: true });
    if (!r.ok) {
      logAux_('PRODUCCION_RECHAZADA', 'Respaldo previo fallido: ' + JSON.stringify(r));
      setConfig_('ACTIVAR_PRODUCCION', 'RECHAZADO ' + nowIso_() + ' → respaldo previo fallido (ver LOG y RESPALDOS)');
      return;
    }
    var w = verificarProduccion();
    if (w.resultado !== 'LISTO PARA PRODUCCION') {
      logAux_('PRODUCCION_RECHAZADA', JSON.stringify(w));
      setConfig_('ACTIVAR_PRODUCCION', 'RECHAZADO ' + nowIso_() + ' → ' + w.resultado + ' (ver LOG)');
      return;
    }
    withLock_(function () { setProp_('MODO', 'PRODUCCION'); });
    logAux_('PRODUCCION_ACTIVADA', 'MODO=PRODUCCION. Respaldo previo: ' + r.url + ' | verificación: ' + JSON.stringify(w));
    setConfig_('ACTIVAR_PRODUCCION', 'HECHO ' + nowIso_() + ' → MODO PRODUCCION (respaldo ' + r.archivoId + ')');
  }
}

/* =================================================================
 * COPIAS DE SEGURIDAD DEL SHEET ORIGINAL (solo LECTURA del original)
 * -----------------------------------------------------------------
 * - Copia cada hoja del original a un Google Sheets NUEVO (Sheet.copyTo: valores, fórmulas,
 *   formatos y validaciones), con la misma configuración regional y zona horaria.
 * - Verifica integridad: reabre la copia por ID y compara una huella MD5 de cada celda
 *   (fórmula si la tiene; si no, valor mostrado) y las dimensiones, contra el original.
 * - Prueba de restauración (opcional): restaura la copia en OTRO Sheets nuevo y vuelve a comparar.
 *   Nunca se restaura sobre el original.
 * - Incluye una copia del HISTORIAL de liberaciones de la app (historial independiente).
 * - Registra cada respaldo en la hoja RESPALDOS de la base auxiliar. v1.4.0: carpeta dedicada y retención
 *   de 30 días (solo respaldos/pruebas de COMESA QC más antiguos van a la papelera; nunca el último íntegro).
 * ================================================================= */

var RESPALDO_PREFIJO = 'COMESA QC - RESPALDO Calidad Solicitud de Liberacion ';

/** Huella de una hoja: dimensiones + MD5 de cada celda (fórmula o valor mostrado). */
function huellaHoja_(sh) {
  var lr = sh.getLastRow(), lc = sh.getLastColumn();
  if (lr < 1 || lc < 1) return { filas: Math.max(lr, 0), columnas: Math.max(lc, 0), md5: md5_('vacia') };
  var rg = sh.getRange(1, 1, lr, lc);
  var d = rg.getDisplayValues(), f = rg.getFormulas();
  var partes = [];
  for (var i = 0; i < lr; i++) {
    var fila = [];
    for (var j = 0; j < lc; j++) fila.push(f[i][j] ? 'F:' + f[i][j] : 'V:' + d[i][j]);
    partes.push(fila.join('\u0001'));
  }
  return { filas: lr, columnas: lc, md5: md5_(partes.join('\u0002')) };
}

/** Huella de lo que se VE: dimensiones + MD5 de los valores mostrados de todas las celdas. */
function huellaValores_(sh) {
  var lr = sh.getLastRow(), lc = sh.getLastColumn();
  if (lr < 1 || lc < 1) return { filas: Math.max(lr, 0), columnas: Math.max(lc, 0), md5: md5_('vacia') };
  var d = sh.getRange(1, 1, lr, lc).getDisplayValues();
  return { filas: lr, columnas: lc, md5: md5_(d.map(function (r) { return r.join('\u0001'); }).join('\u0002')) };
}

function mismaHuella_(a, b) { return a.filas === b.filas && a.columnas === b.columnas && a.md5 === b.md5; }

function respaldarOriginal_(motivo, opts) {
  if (entornoPruebas_()) return { ok: false, resultado: 'NO_PERMITIDO', motivo: 'ENTORNO_PRUEBAS', detalle: ['El entorno de pruebas no accede al Excel original.'] };
  opts = opts || {};
  var t0 = Date.now();
  var out = { ok: false, motivo: motivo, resultado: 'FALLIDO', archivoId: '', url: '', hojas: [], legible: false, restauracion: 'NO SOLICITADA', detalle: [] };
  try {
    var src = SpreadsheetApp.openById(QC.SHEET_ID_ORIGINAL);           // solo lectura
    var sello = Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyy-MM-dd HHmm');
    var dst = SpreadsheetApp.create(RESPALDO_PREFIJO + sello + ' (' + motivo + ')');
    out.archivoId = dst.getId(); out.url = dst.getUrl();
    try { moverA_(out.archivoId, carpetaRespaldos_()); }           // v1.4.0: carpeta dedicada (si falla, queda en Mi unidad)
    catch (em) { out.detalle.push('No se movió a la carpeta de respaldos: ' + (em.message || em)); }
    dst.setSpreadsheetLocale(src.getSpreadsheetLocale());
    dst.setSpreadsheetTimeZone(src.getSpreadsheetTimeZone());
    var info = dst.getSheets()[0];
    info.setName('INFO_RESPALDO');

    var huellas = {};
    src.getSheets().forEach(function (sh) {
      var nombre = sh.getName();
      var antes = huellaHoja_(sh);
      var antesVal = huellaValores_(sh);
      var copia = sh.copyTo(dst);                                      // copyTo lee el original, escribe en la copia
      copia.setName(nombre);
      // Capa VALORES: lo que se VE en cada celda, como texto. Preserva resultados que una copia no
      // recalcula igual (p. ej. funciones =AI(...) o externas). Se escribe en el RESPALDO, nunca en el original.
      var lr = sh.getLastRow(), lc = sh.getLastColumn();
      var cv = copia.copyTo(dst);
      cv.setName(nombre + ' (VALORES)');
      if (lr > 0 && lc > 0) {
        var rgv = cv.getRange(1, 1, lr, lc);
        rgv.setNumberFormat('@');
        rgv.setValues(sh.getRange(1, 1, lr, lc).getDisplayValues());
      }
      huellas[nombre] = { antes: antes, antesVal: antesVal, hoja: sh };
    });
    var hist = auxSheet_('HISTORIAL');                                  // historial independiente de la app
    var ch = hist.copyTo(dst);
    ch.setName('HISTORIAL_APP');
    SpreadsheetApp.flush();

    // Legibilidad e integridad: reabrir la copia por ID y comparar con el original
    var re = SpreadsheetApp.openById(out.archivoId);
    var todoOk = true, filas = 0;
    Object.keys(huellas).forEach(function (nombre) {
      var c = re.getSheetByName(nombre);
      var hc = c ? huellaHoja_(c) : null;
      var ok = !!hc && mismaHuella_(hc, huellas[nombre].antes);
      if (!ok && hc) {                                                  // PCP pudo editar durante la copia: comparar con el estado actual
        var ahora = huellaHoja_(huellas[nombre].hoja);
        ok = mismaHuella_(hc, ahora);
        if (ok) out.detalle.push(nombre + ': el original cambió durante la copia; la copia coincide con su estado actual');
      }
      if (!ok) { todoOk = false; out.detalle.push(nombre + ': la huella de la copia NO coincide con el original'); }
      // Capa VALORES: debe reproducir exactamente lo que se ve en el original
      var cvv = re.getSheetByName(nombre + ' (VALORES)');
      var hv = cvv ? huellaValores_(cvv) : null;
      var okv = !!hv && mismaHuella_(hv, huellas[nombre].antesVal);
      if (!okv && hv) {
        okv = mismaHuella_(hv, huellaValores_(huellas[nombre].hoja));
        if (okv) out.detalle.push(nombre + ' (VALORES): el original cambió durante la copia; coincide con su estado actual');
      }
      if (!okv) { todoOk = false; out.detalle.push(nombre + ' (VALORES): los valores mostrados NO coinciden con el original'); }
      out.hojas.push({ hoja: nombre, filas: hc ? hc.filas : 0, columnas: hc ? hc.columnas : 0, md5: hc ? hc.md5 : '',
        md5Valores: hv ? hv.md5 : '', integra: ok && okv });
      filas += hc ? hc.filas : 0;
    });
    out.legible = todoOk && out.hojas.length === src.getSheets().length;
    if (!out.legible) out.detalle.push('Copia incompleta o ilegible');

    // Prueba de restauración en un Sheets NUEVO (nunca sobre el original)
    if (opts.pruebaRestauracion && out.legible) {
      var rest = SpreadsheetApp.create('COMESA QC - PRUEBA DE RESTAURACION ' + sello + ' (puede archivarse)');
      rest.setSpreadsheetLocale(re.getSpreadsheetLocale());
      rest.setSpreadsheetTimeZone(re.getSpreadsheetTimeZone());
      var rok = true;
      out.hojas.forEach(function (h) {
        var r = re.getSheetByName(h.hoja).copyTo(rest);
        r.setName(h.hoja);
        if (huellaHoja_(r).md5 !== h.md5) rok = false;
      });
      out.restauracion = rok ? 'OK ' + rest.getId() : 'FALLÓ ' + rest.getId();
      try { moverA_(rest.getId(), subcarpetaPruebas_()); } catch (em2) { out.detalle.push('Prueba no movida: ' + (em2.message || em2)); }
      if (!rok) out.detalle.push('La restauración de prueba no reproduce la copia');
    }

    info.getRange(1, 1, 9, 2).setValues([
      ['Respaldo de', src.getName() + ' (' + QC.SHEET_ID_ORIGINAL + ')'],
      ['Fecha (Lima)', sello],
      ['Motivo', motivo],
      ['Hojas', out.hojas.map(function (h) { return h.hoja + ' ' + h.filas + 'x' + h.columnas; }).join(', ')],
      ['Huellas MD5', out.hojas.map(function (h) { return h.hoja + ' fórmulas=' + h.md5 + ' valores=' + h.md5Valores; }).join(', ')],
      ['Íntegro y legible', out.legible ? 'SI' : 'NO'],
      ['Prueba de restauración', out.restauracion],
      ['Incluye', 'Cada hoja del original (fórmulas, formatos, validaciones) + "<hoja> (VALORES)" con lo que se ve en cada celda + HISTORIAL_APP'],
      ['Restaurar', 'Abrir este archivo → clic derecho en la pestaña → Copiar en → hoja de cálculo destino. No editar este respaldo.']
    ]);
    out.ok = out.legible && (!opts.pruebaRestauracion || out.restauracion.indexOf('OK') === 0);
    out.resultado = out.ok ? 'OK' : 'FALLIDO';
    out.filas = filas;
  } catch (e) {
    out.detalle.push(String(e && e.message || e));
  }
  out.segundos = Math.round((Date.now() - t0) / 1000);
  try {
    var rs = auxSheet_('RESPALDOS');
    var rg = rs.getRange(rs.getLastRow() + 1, 1, 1, RESP_COLS.length);
    rg.setNumberFormat('@');
    rg.setValues([[nowIso_(), motivo, out.resultado, out.archivoId, out.url, out.hojas.length, String(out.filas || 0),
      out.hojas.map(function (h) { return h.hoja + ' F=' + h.md5 + ' V=' + h.md5Valores; }).join(' '), out.legible ? 'SI' : 'NO', out.restauracion,
      String(out.segundos), out.detalle.join(' | ')].map(String)]);
  } catch (e2) { out.detalle.push('No se pudo registrar en RESPALDOS: ' + e2); out.ok = false; }
  logAux_(out.ok ? 'RESPALDO_OK' : 'RESPALDO_FALLIDO', JSON.stringify(out));
  if (out.ok) setProp_('ULTIMO_RESPALDO_OK', String(Date.now()));
  else alertaSistema_('RESPALDO FALLIDO (' + motivo + ')', 'El respaldo del Excel original no pudo completarse o verificarse: ' +
    (out.detalle.join(' | ') || 'ver LOG').slice(0, 300), 'respaldo');
  return out;
}

/** Respaldo diario automático: una vez por día (Lima) a partir de las 22:00; reintenta cada 30 min si falla. */
function respaldoDiarioSiCorresponde_() {
  if (entornoPruebas_()) return;      // el entorno de pruebas nunca lee ni respalda el Excel original
  var ahora = new Date(Date.now());
  var hoy = Utilities.formatDate(ahora, QC.TZ, 'yyyy-MM-dd');
  var hora = Number(Utilities.formatDate(ahora, QC.TZ, 'H'));
  if (hora < 22) return;
  var ultOk = Number(prop_('ULTIMO_RESPALDO_OK') || 0);
  if (ultOk && Utilities.formatDate(new Date(ultOk), QC.TZ, 'yyyy-MM-dd') === hoy) return;
  var ultIntento = Number(prop_('ULTIMO_RESPALDO_INTENTO') || 0);
  if (Date.now() - ultIntento < 30 * 60 * 1000) return;
  setProp_('ULTIMO_RESPALDO_INTENTO', String(Date.now()));
  var r = respaldarOriginal_('DIARIO', { pruebaRestauracion: false });
  if (r.ok) { try { aplicarRetencion_(Date.now()); } catch (e) { logAux_('RESPALDO_RETENCION_ERROR', String(e && e.message || e)); } }
}

/** Actualiza el valor de una clave EXISTENTE en CONFIG (base auxiliar). */
function setConfig_(clave, valor) {
  delete __memo.cfg;
  var sh = auxSheet_('CONFIG');
  var n = sh.getLastRow() - 1;
  if (n <= 0) return;
  var keys = sh.getRange(2, 1, n, 1).getValues();
  for (var i = 0; i < keys.length; i++) {
    if (String(keys[i][0]).trim() === clave) { sh.getRange(i + 2, 2).setValue(valor); return; }
  }
}

/** 2) Para pasar al Excel original cuando las pruebas estén conformes. */
function activarProduccion() { setProp_('MODO', 'PRODUCCION'); Logger.log(JSON.stringify(apiDiagnostico_())); }
function volverAPrueba() { setProp_('MODO', 'PRUEBA'); Logger.log(JSON.stringify(apiDiagnostico_())); }
function probarConexion() { Logger.log(JSON.stringify(apiDiagnostico_(), null, 2)); }

/* =================================================================
 * UTILIDADES
 * ================================================================= */

function withLock_(fn) {
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw qcErr_('OCUPADO', 'El servidor está ocupado, intente nuevamente.');
  try { return fn(); } finally { lock.releaseLock(); }
}

/** v1.7 · «abcd…(32)»: identifica la clave sin revelarla. La completa está en Propiedades del script. */
function mascaraClave_(k) { k = String(k || ''); return k ? k.slice(0, 4) + '…(' + k.length + ' caracteres)' : '(sin clave)'; }

function checkKey_(k) {
  var key = prop_('APP_KEY');
  if (!key) throw qcErr_('NO_INSTALADO', 'Backend no instalado: ejecute instalar().');
  if (String(k || '') !== key) throw qcErr_('CLAVE_INVALIDA', 'Clave de aplicación inválida.');
}

function modo_() { return prop_('ENTORNO') !== 'PRUEBAS' && prop_('MODO') === 'PRODUCCION' ? 'PRODUCCION' : 'PRUEBA'; }
function entornoPruebas_() { return prop_('ENTORNO') === 'PRUEBAS'; }
function prop_(k) { return PropertiesService.getScriptProperties().getProperty(k); }
function setProp_(k, v) { PropertiesService.getScriptProperties().setProperty(k, v); }
function deleteProp_(k) { PropertiesService.getScriptProperties().deleteProperty(k); }
function qcErr_(code, msg) { var e = new Error(msg); e.qcCode = code; return e; }
function nowIso_() { return Utilities.formatDate(new Date(), QC.TZ, "yyyy-MM-dd'T'HH:mm:ss"); }

function norm_(s) {
  return String(s == null ? '' : s).normalize('NFD').replace(/[̀-ͯ]/g, '')
    .toUpperCase().replace(/[^A-Z0-9]+/g, ' ').trim();
}
function normField_(d, F, f) { return F[f] == null ? '' : norm_(d[F[f]]); }
function hasAny_(d, F, list) { return list.some(function (f) { return F[f] != null && String(d[F[f]]).trim() !== ''; }); }
function hasAll_(d, F, list) { return list.every(function (f) { return F[f] != null && String(d[F[f]]).trim() !== ''; }); }
function splitList_(s) { return String(s || '').split(';').map(function (x) { return x.trim(); }).filter(String); }

/**
 * v1.7 · Número desde texto con formatos regionales (misma regla que la app):
 *  «1,922.00» / «1.922,50»: el último separador es el decimal; solo coma: «1,922» (grupos de 3) = miles,
 *  «1,5» = decimal; solo punto: siempre decimal. Vacío = 0; texto no numérico = NaN.
 */
function toNum_(v) {
  if (typeof v === 'number') return v;
  var s = String(v == null ? '' : v).trim().replace(/[\s\u00A0]/g, '');
  if (s === '') return 0;
  var c = s.lastIndexOf(','), pt = s.lastIndexOf('.');
  if (c >= 0 && pt >= 0) s = c > pt ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '');
  else if (c >= 0) s = /^-?\d{1,3}(,\d{3})+$/.test(s) ? s.replace(/,/g, '') : s.replace(',', '.');
  return /^-?\d+(\.\d+)?$/.test(s) ? Number(s) : NaN;
}

function md5_(s) {
  var bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.MD5, s, Utilities.Charset.UTF_8);
  return bytes.map(function (b) { var h = (b & 0xff).toString(16); return h.length === 1 ? '0' + h : h; }).join('');
}

function fechaLima_(ms) { return Utilities.formatDate(new Date(Number(ms)), QC.TZ, 'yyyy-MM-dd HH:mm:ss'); }

/** Interpreta FECHA/HORA escritas por PCP ("20/11", "20/11/2026", "20-11", "7:40") como instante en Lima. */
function instanteExcel_(fecha, hora, refMs) {
  var m = String(fecha || '').trim().match(/^(\d{1,2})[\/\-.](\d{1,2})(?:[\/\-.](\d{2,4}))?/);
  var h = String(hora || '').trim().match(/^(\d{1,2})[:.](\d{2})/);
  if (!m || !h) return null;
  var ref = new Date(Number(refMs));
  var anio = m[3] ? Number(m[3]) : Number(Utilities.formatDate(ref, QC.TZ, 'yyyy'));
  if (anio < 100) anio += 2000;
  var ms = Date.UTC(anio, Number(m[2]) - 1, Number(m[1]), Number(h[1]) + 5, Number(h[2]));  // Lima = UTC-5 (sin horario de verano)
  if (!m[3] && ms - Number(refMs) > 30 * 86400000) ms = Date.UTC(anio - 1, Number(m[2]) - 1, Number(m[1]), Number(h[1]) + 5, Number(h[2]));
  return isNaN(ms) ? null : ms;
}

function txt_(v) { return String(v == null ? '' : v); }

function dateSerial_(ymd) {
  var p = ymd.split('-').map(Number);
  var d = new Date(Date.UTC(p[0], p[1] - 1, p[2]));
  if (d.getUTCFullYear() !== p[0] || d.getUTCMonth() !== p[1] - 1 || d.getUTCDate() !== p[2]) throw qcErr_('FECHA_INVALIDA', 'Fecha inexistente.');
  return Math.round((d.getTime() - Date.UTC(1899, 11, 30)) / 86400000);
}

/** v1.7 · Fecha y hora reales (existen) y no posteriores al momento actual en Lima (tolerancia 10 min). */
function validarFechaHoraReal_(fecha, hora) {
  dateSerial_(String(fecha));
  timeSerial_(String(hora));
  var ahora = Utilities.formatDate(new Date(Date.now() + 10 * 60000), QC.TZ, 'yyyy-MM-dd HH:mm');
  if (String(fecha) + ' ' + String(hora) > ahora) throw qcErr_('FECHA_FUTURA', 'La fecha y hora de liberación no pueden ser posteriores al momento actual.');
}

function timeSerial_(hm) {
  var p = hm.split(':').map(Number);
  if (p[0] > 23 || p[1] > 59) throw qcErr_('HORA_INVALIDA', 'Hora inexistente.');
  return (p[0] * 60 + p[1]) / 1440;
}

function colLetter_(n) {
  var s = '';
  while (n > 0) { var m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); }
  return s;
}

/* =================================================================
 * v1.4.0 · DASHBOARD GERENCIAL (SOLO LECTURA)
 * -----------------------------------------------------------------
 * Una lectura del Excel original + agregación en el servidor. Al celular viajan unos KB.
 * No escribe en el Excel ni en el registro (usa loadRegistry_, nunca syncRegistry_).
 * Definiciones oficiales (no configurables desde la app):
 *  · Universo del período = solicitudes completas (OT + código + cantidad) cuya FECHA (col. A) está en el período.
 *  · % liberación = liberadas ÷ universo · % observación = observadas ÷ universo.
 *  · Atendidas = estado Liberado u Observado con FECHA LIBERADO dentro del período.
 *  · Antigüedad oficial = desde la fecha y hora DECLARADAS (col. A y B); la detección se informa aparte.
 *  · Inspector = campo «LIBERADO POR»: variantes con las mismas letras se agrupan; sin dato → «SIN REGISTRO».
 * ================================================================= */

var ALIAS_COLS = ['TIPO', 'VARIANTE', 'NOMBRE_OFICIAL'];
var DASH_CACHE_S = 60;
var HORA_REAL_MOTIVO = 'HORA REAL DE REGISTRO NO VERIFICABLE: no hay activadores de auditoría autorizados; ' +
  'Google Sheets no ofrece la hora de creación de cada fila (el historial de revisiones no identifica filas).';

function apiDashboard_(p) {
  p = p || {};
  var filtros = {};
  ['desde', 'hasta', 'proceso', 'inspector', 'cliente', 'estado', 'solicitante', 'ot'].forEach(function (k) {
    filtros[k] = String(p[k] == null ? '' : p[k]).trim().slice(0, 80);
  });
  var cache = CacheService.getScriptCache();
  var clave = 'dash_' + md5_(JSON.stringify([QC.VERSION, filtros])).slice(0, 20);
  var hit = cache.get(clave);
  if (hit) { var o = JSON.parse(hit); o.cache = true; return o; }
  var out = calcularDashboard_(leerSolicitudesDashboard_(), filtros, Date.now());
  var s = JSON.stringify(out);
  if (s.length < 95000) cache.put(clave, s, DASH_CACHE_S);
  return out;
}

function esFecha_(v) { return Object.prototype.toString.call(v) === '[object Date]' && !isNaN(v.getTime()); }

/** Fecha de una celda: valor Date (preferido) o texto dd/mm[/aaaa] con el año de la hoja. */
function fechaCelda_(val, txt, anio, tz) {
  if (esFecha_(val)) {
    var y = Number(Utilities.formatDate(val, tz, 'yyyy'));
    if (y >= 2000) return { ymd: Utilities.formatDate(val, tz, 'yyyy-MM-dd'), ok: true };
    return { ymd: '', ok: false };                                  // p. ej. una HORA escrita en la columna de fecha
  }
  var m = String(txt || '').trim().match(/^(\d{1,2})[\/\-.](\d{1,2})(?:[\/\-.](\d{2,4}))?$/);
  if (!m) return { ymd: '', ok: false };
  var a = m[3] ? Number(m[3]) : anio; if (a < 100) a += 2000;
  var d = new Date(Date.UTC(a, Number(m[2]) - 1, Number(m[1])));
  if (d.getUTCMonth() !== Number(m[2]) - 1 || d.getUTCDate() !== Number(m[1])) return { ymd: '', ok: false };
  return { ymd: a + '-' + ('0' + m[2]).slice(-2) + '-' + ('0' + m[1]).slice(-2), ok: true };
}

/** Instante (ms) de una fecha yyyy-MM-dd y hora H:MM de Lima. Sin hora válida → 00:00 (horaOk=false). */
function instanteLima_(ymd, hora) {
  if (!ymd) return { ms: null, horaOk: false };
  var p = ymd.split('-').map(Number);
  var h = String(hora || '').trim().match(/^(\d{1,2})[:.](\d{2})/);
  var hh = h ? Number(h[1]) : 0, mm = h ? Number(h[2]) : 0;
  if (hh > 23 || mm > 59) { hh = 0; mm = 0; h = null; }
  return { ms: Date.UTC(p[0], p[1] - 1, p[2], hh + 5, mm), horaOk: !!h };
}

function claveNombre_(s) { return norm_(s).replace(/ /g, ''); }

function cargarAlias_() {
  var out = { INSPECTOR: {}, PROCESO: {}, CLIENTE: {} };
  try {
    var sh = auxSheet_('ALIAS');
    if (sh.getLastRow() < 2) return out;
    sh.getRange(2, 1, sh.getLastRow() - 1, 3).getDisplayValues().forEach(function (r) {
      var t = norm_(r[0]), v = r[1], n = String(r[2] || '').trim();
      if (!out[t] || !v || !n) return;
      out[t][t === 'INSPECTOR' ? claveNombre_(v) : norm_(v)] = n;
    });
  } catch (e) { /* sin alias: se usa la normalización determinista */ }
  return out;
}

function leerSolicitudesDashboard_() {
  var ctx = loadSource_({ soloMostrados: true });
  var F = ctx.fields, cfg = getConfig_();
  var tz = ctx.ss.getSpreadsheetTimeZone() || QC.TZ;
  var n = ctx.lastRow - ctx.headerRow;
  var colVals = function (f) {                                     // solo 2 columnas con getValues (fechas reales)
    if (F[f] == null || n <= 0) return [];
    return ctx.sheet.getRange(ctx.headerRow + 1, F[f] + 1, n, 1).getValues().map(function (r) { return r[0]; });
  };
  var vF = colVals('FECHA'), vFL = colVals('FECHA_LIB');
  var reg = {};
  loadRegistry_().forEach(function (r) { if (r.ESTADO_REG === 'ACTIVO') reg[r.FILA] = r; });
  var pend = String(cfg.ESTADOS_PENDIENTES).split(';').map(norm_);
  var lib = norm_(cfg.ESTADO_LIBERADO), obs = norm_(cfg.ESTADO_OBSERVADO);
  var anio = /^\d{4}$/.test(ctx.sheetName) ? Number(ctx.sheetName) : Number(Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyy'));
  var sol = [];
  ctx.rows.forEach(function (r) {
    if (!r.ready) return;
    var d = r.display, i = r.fila - ctx.headerRow - 1;
    var v = function (f) { return F[f] == null ? '' : String(d[F[f]] == null ? '' : d[F[f]]).trim(); };
    var e = norm_(v('ESTADO'));
    var estado = e === lib ? 'LIBERADO' : (e === obs ? 'OBSERVADO' : (pend.indexOf(e) >= 0 ? 'PENDIENTE' : 'OTRO'));
    var fe = fechaCelda_(vF[i], v('FECHA'), anio, tz), fl = fechaCelda_(vFL[i], v('FECHA_LIB'), anio, tz);
    var rec = reg[r.fila];
    sol.push({
      fila: r.fila, ot: v('OT'), item: v('ITEM'), codigo: v('CODIGO'), descripcion: v('DESCRIPCION').slice(0, 140),
      cliente: v('CLIENTE'), proceso: v('PROCESO'), solicitante: v('SOLICITADO_POR'),
      estado: estado, estadoTxt: v('ESTADO'),
      fecha: fe.ymd, fechaTxt: v('FECHA'), hora: v('HORA_SOL'),
      fechaLib: fl.ymd, fechaLibTxt: v('FECHA_LIB'), horaLib: v('HORA_LIB'),
      insp: v('LIB_POR'), cantObs: toNum_(v('CANT_OBS')) > 0,
      detectado: rec ? String(rec.DETECTADO_LIMA || '') : '', base: !rec || rec.NOTIFICADO === 'BASE'
    });
  });
  return {
    sol: sol, alias: cargarAlias_(),
    fuente: { archivo: ctx.ss.getName(), id: ctx.ss.getId(), hoja: ctx.sheetName, ultimaFila: ctx.lastRow, modo: modo_() },
    leidoMs: Date.now()
  };
}

/** Cálculo PURO de indicadores (probado contra un cálculo independiente en Python). */
function calcularDashboard_(data, f, nowMs) {
  f = f || {};
  var alias = data.alias || { INSPECTOR: {}, PROCESO: {}, CLIENTE: {} };
  var H = 3600000;
  var hoy = Utilities.formatDate(new Date(nowMs), QC.TZ, 'yyyy-MM-dd');
  // Nombres: clave determinista + nombre visible (alias oficial o variante más frecuente)
  var nombres = { INSPECTOR: {}, PROCESO: {}, CLIENTE: {}, SOLICITANTE: {} };
  function clave(tipo, s) { return !s ? '' : (tipo === 'INSPECTOR' || tipo === 'SOLICITANTE' ? claveNombre_(s) : norm_(s)); }
  data.sol.forEach(function (s) {
    [['INSPECTOR', s.insp], ['PROCESO', s.proceso], ['CLIENTE', s.cliente], ['SOLICITANTE', s.solicitante]].forEach(function (x) {
      var k = clave(x[0], x[1]); if (!k) return;
      var m = nombres[x[0]][k] = nombres[x[0]][k] || {};
      m[x[1]] = (m[x[1]] || 0) + 1;
    });
    s.kI = clave('INSPECTOR', s.insp); s.kP = clave('PROCESO', s.proceso); s.kC = clave('CLIENTE', s.cliente);
    s.kS = clave('SOLICITANTE', s.solicitante);
    var di = instanteLima_(s.fecha, s.hora); s.declMs = di.ms; s.horaOk = di.horaOk;
    var li = instanteLima_(s.fechaLib, s.horaLib); s.libMs = li.ms; s.horaLibOk = li.horaOk;
    s.detMs = s.detectado ? instanteLima_(s.detectado.slice(0, 10), s.detectado.slice(11, 16)).ms : null;
  });
  function visible(tipo, k) {
    if (!k) return tipo === 'INSPECTOR' ? 'SIN REGISTRO' : 'SIN DATO';
    if (alias[tipo] && alias[tipo][k]) return alias[tipo][k];
    var m = nombres[tipo][k] || {}, best = '', bn = -1;
    Object.keys(m).forEach(function (n) { if (m[n] > bn) { bn = m[n]; best = n; } });
    return best || k;
  }
  var enRango = function (ymd) { return !!ymd && (!f.desde || ymd >= f.desde) && (!f.hasta || ymd <= f.hasta); };
  var hayPeriodo = !!(f.desde || f.hasta);
  var base = function (s) {
    return (!f.proceso || s.kP === f.proceso) && (!f.inspector || s.kI === f.inspector) && (!f.cliente || s.kC === f.cliente) &&
      (!f.estado || s.estado === f.estado) && (!f.solicitante || s.kS === f.solicitante) &&
      (!f.ot || s.ot.toUpperCase().indexOf(f.ot.toUpperCase()) >= 0);
  };
  var filtradas = data.sol.filter(base);
  var universo = filtradas.filter(function (s) { return hayPeriodo ? enRango(s.fecha) : true; });
  var cuenta = function (arr, fn) { var c = 0; arr.forEach(function (x) { if (fn(x)) c++; }); return c; };
  var pct = function (a, b) { return b ? Math.round(a / b * 1000) / 10 : 0; };
  var edadH = function (s) { var t = s.declMs != null ? s.declMs : s.detMs; return t == null ? null : (nowMs - t) / H; };

  var lib = cuenta(universo, function (s) { return s.estado === 'LIBERADO'; });
  var obs = cuenta(universo, function (s) { return s.estado === 'OBSERVADO'; });
  var pen = cuenta(universo, function (s) { return s.estado === 'PENDIENTE'; });
  var atendidas = filtradas.filter(function (s) {
    return (s.estado === 'LIBERADO' || s.estado === 'OBSERVADO') && (hayPeriodo ? enRango(s.fechaLib) : !!s.fechaLib);
  });
  var tiempos = atendidas.filter(function (s) { return s.declMs != null && s.horaOk && s.libMs != null && s.horaLibOk; })
    .map(function (s) { return (s.libMs - s.declMs) / H; });
  var tiemposOk = tiempos.filter(function (h) { return h >= 0; }).sort(function (a, b) { return a - b; });
  var prom = tiemposOk.length ? tiemposOk.reduce(function (a, b) { return a + b; }, 0) / tiemposOk.length : null;
  var mediana = tiemposOk.length ? tiemposOk[Math.floor((tiemposOk.length - 1) / 2)] : null;

  // Pendientes actuales (todas las fechas, con los demás filtros) → antigüedad desde lo DECLARADO
  var pendAct = filtradas.filter(function (s) { return s.estado === 'PENDIENTE'; }).map(function (s) {
    var e = edadH(s);
    return { fila: s.fila, ot: s.ot, item: s.item, codigo: s.codigo, descripcion: s.descripcion, cliente: s.cliente,
      proceso: visible('PROCESO', s.kP), solicitante: s.solicitante, fecha: s.fechaTxt, fechaYmd: s.fecha, hora: s.hora, detectado: s.detectado,
      horas: e == null ? null : Math.round(e * 10) / 10,
      horasDeteccion: s.detMs == null ? null : Math.round((nowMs - s.detMs) / H * 10) / 10,
      origenEdad: s.declMs != null ? (s.horaOk ? 'DECLARADA' : 'DECLARADA_SIN_HORA') : (s.detMs != null ? 'DETECCION' : 'SIN_DATO') };
  }).sort(function (a, b) { return (b.horas || 0) - (a.horas || 0); });
  var tramo = function (h) { return h == null ? 'SIN_DATO' : (h < 24 ? 'MENOS_24' : (h < 48 ? 'H24_48' : (h < 72 ? 'H48_72' : 'MAS_72'))); };
  var tramos = { MENOS_24: 0, H24_48: 0, H48_72: 0, MAS_72: 0, SIN_DATO: 0 };
  pendAct.forEach(function (p) { p.tramo = tramo(p.horas); tramos[p.tramo]++; });
  // v1.5.0: pendientes por FECHA DECLARADA (col. A) — mismos criterios que la pantalla «Liberaciones pendientes».
  var ayer = Utilities.formatDate(new Date(nowMs - 86400000), QC.TZ, 'yyyy-MM-dd');
  var porDiaMap = {};
  pendAct.forEach(function (p) { var k = p.fechaYmd || ''; porDiaMap[k] = (porDiaMap[k] || 0) + 1; });
  var porDia = Object.keys(porDiaMap).sort(function (a, b) { return a === '' ? 1 : (b === '' ? -1 : (a < b ? -1 : 1)); })
    .map(function (k) { return { fecha: k, etiqueta: k ? k.slice(8) + '/' + k.slice(5, 7) + '/' + k.slice(0, 4) : 'Fecha no disponible', n: porDiaMap[k] }; });
  var conteosDia = {
    hoy: cuenta(pendAct, function (p) { return p.fechaYmd === hoy; }),
    ayer: cuenta(pendAct, function (p) { return p.fechaYmd === ayer; }),
    anteriores: cuenta(pendAct, function (p) { return !!p.fechaYmd && p.fechaYmd < ayer; }),
    posteriores: cuenta(pendAct, function (p) { return !!p.fechaYmd && p.fechaYmd > hoy; }),
    sinFecha: cuenta(pendAct, function (p) { return !p.fechaYmd; }),
    mas48: cuenta(pendAct, function (p) { return p.horas != null && p.horas >= 48; }),
    mas72: cuenta(pendAct, function (p) { return p.horas != null && p.horas >= 72; })
  };
  var antiguasPeriodo = cuenta(universo, function (s) { var e = edadH(s); return s.estado === 'PENDIENTE' && e != null && e >= 48; });

  // Agrupadores
  function agrupar(arr, keyFn, nameFn) {
    var m = {};
    arr.forEach(function (s) { var k = keyFn(s); (m[k] = m[k] || { k: k, n: nameFn(s), total: 0, LIBERADO: 0, OBSERVADO: 0, PENDIENTE: 0, OTRO: 0 }); m[k].total++; m[k][s.estado]++; });
    return Object.keys(m).map(function (k) { return m[k]; }).sort(function (a, b) { return b.total - a.total || (a.n < b.n ? -1 : 1); });
  }
  function semana(ymd) {                                            // lunes de la semana (ISO)
    var p = ymd.split('-').map(Number), d = new Date(Date.UTC(p[0], p[1] - 1, p[2]));
    var w = (d.getUTCDay() + 6) % 7; d.setUTCDate(d.getUTCDate() - w);
    return d.toISOString().slice(0, 10);
  }
  function serie(arr, fechaFn, gran) {
    var m = {};
    arr.forEach(function (s) { var y = fechaFn(s); if (!y) return; var k = gran === 'dia' ? y : (gran === 'semana' ? semana(y) : y.slice(0, 7)); m[k] = (m[k] || 0) + 1; });
    var ks = Object.keys(m).sort();
    if (gran === 'dia' && ks.length) {                              // días consecutivos (máx. 92) con ceros explícitos
      var out = [], d0 = new Date(ks[0] + 'T00:00:00Z'), d1 = new Date(ks[ks.length - 1] + 'T00:00:00Z');
      if ((d1 - d0) / 86400000 <= 92) {
        for (var d = d0; d <= d1; d = new Date(d.getTime() + 86400000)) { var k = d.toISOString().slice(0, 10); out.push({ k: k, v: m[k] || 0 }); }
        return out;
      }
      ks = ks.slice(-92);
    }
    return ks.map(function (k) { return { k: k, v: m[k] }; });
  }
  var liberadasAt = atendidas.filter(function (s) { return s.estado === 'LIBERADO'; });
  var observadasAt = atendidas.filter(function (s) { return s.estado === 'OBSERVADO'; });
  var fLib = function (s) { return s.fechaLib; };
  var todasLib = filtradas.filter(function (s) { return s.estado === 'LIBERADO'; });
  var todasObs = filtradas.filter(function (s) { return s.estado === 'OBSERVADO'; });

  var insp = agrupar(liberadasAt, function (s) { return s.kI; }, function (s) { return visible('INSPECTOR', s.kI); })
    .map(function (g) { return { k: g.k, n: g.n, v: g.total, conRegistro: !!g.k }; });
  var clientes = agrupar(universo, function (s) { return s.kC; }, function (s) { return visible('CLIENTE', s.kC); });
  var topCli = clientes.slice(0, 10);
  if (clientes.length > 10) {
    var otros = { k: '__OTROS__', n: 'OTROS (' + (clientes.length - 10) + ' clientes)', total: 0, LIBERADO: 0, OBSERVADO: 0, PENDIENTE: 0, OTRO: 0 };
    clientes.slice(10).forEach(function (c) { ['total', 'LIBERADO', 'OBSERVADO', 'PENDIENTE', 'OTRO'].forEach(function (x) { otros[x] += c[x]; }); });
    topCli.push(otros);
  }

  // Trazabilidad temporal: la hora REAL no es verificable; se compara lo DECLARADO con la DETECCIÓN
  var conDet = universo.filter(function (s) { return !s.base && s.detMs != null && s.declMs != null && s.horaOk; })
    .map(function (s) { return { ot: s.ot, codigo: s.codigo, solicitante: s.solicitante, cliente: s.cliente, proceso: visible('PROCESO', s.kP),
      declarada: s.fechaTxt + ' ' + s.hora, detectado: s.detectado, difMin: Math.round((s.detMs - s.declMs) / 60000) }; })
    .sort(function (a, b) { return Math.abs(b.difMin) - Math.abs(a.difMin); });
  var difs = conDet.map(function (x) { return x.difMin; });
  var auditoria = {
    horaRealVerificadas: 0, horaRealNoVerificables: universo.length, motivo: HORA_REAL_MOTIVO,
    comparadas: conDet.length,
    mayor30: cuenta(difs, function (d) { return d > 30; }), mayor60: cuenta(difs, function (d) { return d > 60; }),
    mayor120: cuenta(difs, function (d) { return d > 120; }),
    negativas: cuenta(difs, function (d) { return d < 0; }),
    promedioMin: difs.length ? Math.round(difs.reduce(function (a, b) { return a + b; }, 0) / difs.length) : null,
    distribucion: [['0–30 min', function (d) { return d >= 0 && d <= 30; }], ['30–60 min', function (d) { return d > 30 && d <= 60; }],
      ['1–2 h', function (d) { return d > 60 && d <= 120; }], ['> 2 h', function (d) { return d > 120; }], ['Declarada posterior', function (d) { return d < 0; }]]
      .map(function (x) { return { k: x[0], v: cuenta(difs, x[1]) }; }),
    lista: conDet.slice(0, 30),
    nota: 'Diferencia = hora de DETECCIÓN por COMESA QC − hora DECLARADA por Operaciones (columnas A y B). No es la hora real de registro.'
  };

  var calidad = {
    atendidasSinFechaLib: cuenta(filtradas, function (s) { return (s.estado === 'LIBERADO' || s.estado === 'OBSERVADO') && !s.fechaLib; }),
    fechaLibInvalida: cuenta(filtradas, function (s) { return s.fechaLibTxt && !s.fechaLib; }),
    fechaSolicitudInvalida: cuenta(filtradas, function (s) { return !s.fecha; }),
    fechaSolicitudFutura: cuenta(filtradas, function (s) { return s.fecha && s.fecha > hoy; }),
    liberadasSinInspector: cuenta(filtradas, function (s) { return s.estado === 'LIBERADO' && !s.kI; }),
    estadoNoReconocido: cuenta(filtradas, function (s) { return s.estado === 'OTRO'; }),
    variantesInspector: Object.keys(nombres.INSPECTOR).reduce(function (a, k) { return a + Object.keys(nombres.INSPECTOR[k]).length; }, 0),
    inspectoresAgrupados: Object.keys(nombres.INSPECTOR).length,
    sinHoraSolicitud: cuenta(filtradas, function (s) { return s.fecha && !s.horaOk; }),
    tiemposNegativos: tiempos.length - tiemposOk.length
  };
  var opciones = function (tipo, campo) {
    var m = {};
    data.sol.forEach(function (s) { var k = s[campo]; if (k) m[k] = (m[k] || 0) + 1; });
    return Object.keys(m).map(function (k) { return { k: k, n: visible(tipo, k), c: m[k] }; }).sort(function (a, b) { return b.c - a.c; });
  };
  return {
    ok: true, version: QC.VERSION, modo: data.fuente.modo,
    generado: fechaLima_(nowMs), corte: fechaLima_(data.leidoMs),
    fuente: data.fuente, filtros: f, periodo: { desde: f.desde || '', hasta: f.hasta || '', todo: !hayPeriodo },
    definiciones: {
      universo: 'Solicitudes completas (OT, código y cantidad) con FECHA de solicitud (col. A) dentro del período.',
      pctLiberacion: 'Liberadas ÷ total de solicitudes del período.',
      pctObservacion: 'Observadas ÷ total de solicitudes del período.',
      atendidas: 'Liberadas u observadas cuya FECHA LIBERADO está dentro del período.',
      antiguedad: 'Horas transcurridas desde la fecha y hora DECLARADAS (col. A y B). Si falta la hora se usa 00:00.',
      pendientesAntiguas: 'Pendientes del período con 48 h o más desde lo declarado.',
      inspector: 'Campo LIBERADO POR del Excel. Variantes con las mismas letras se agrupan; sin dato = SIN REGISTRO.',
      tiempoAtencion: 'Desde fecha/hora declarada hasta FECHA y HORA LIBERADO (solo filas con ambas horas válidas).'
    },
    kpi: {
      total: universo.length, liberadas: lib, observadas: obs, pendientes: pen,
      otros: universo.length - lib - obs - pen,
      pctLiberacion: pct(lib, universo.length), pctObservacion: pct(obs, universo.length),
      liberadasConObsParcial: cuenta(universo, function (s) { return s.estado === 'LIBERADO' && s.cantObs; }),
      pendientesAntiguas: antiguasPeriodo, atendidasPeriodo: atendidas.length,
      tiempoAtencionPromH: prom == null ? null : Math.round(prom * 10) / 10,
      tiempoAtencionMedianaH: mediana == null ? null : Math.round(mediana * 10) / 10,
      tiempoAtencionMuestra: tiemposOk.length
    },
    graficos: {
      estados: ['LIBERADO', 'OBSERVADO', 'PENDIENTE', 'OTRO'].map(function (e) { return { k: e, v: cuenta(universo, function (s) { return s.estado === e; }) }; }),
      liberacionesDia: serie(liberadasAt, fLib, 'dia'),
      liberacionesSemana: serie(liberadasAt, fLib, 'semana'),
      liberacionesMes: serie(liberadasAt, fLib, 'mes'),
      tendenciaMes: serie(todasLib, fLib, 'mes'),
      tendenciaObservadasMes: serie(todasObs, fLib, 'mes'),
      porInspector: insp,
      porProceso: agrupar(universo, function (s) { return s.kP; }, function (s) { return visible('PROCESO', s.kP); }).slice(0, 12),
      porCliente: topCli,
      antiguedad: [['MENOS_24', '< 24 h'], ['H24_48', '24–48 h'], ['H48_72', '48–72 h'], ['MAS_72', '> 72 h'], ['SIN_DATO', 'Sin fecha']]
        .map(function (x) { return { k: x[0], n: x[1], v: tramos[x[0]] }; }),
      observadasSemana: serie(observadasAt, fLib, 'semana'),
      observadasMes: serie(observadasAt, fLib, 'mes')
    },
    pendientes: { total: pendAct.length, tramos: tramos, porDia: porDia, conteos: conteosDia, hoy: hoy, ayer: ayer, lista: pendAct.slice(0, 200) },
    auditoria: auditoria, calidad: calidad,
    opciones: { procesos: opciones('PROCESO', 'kP'), inspectores: opciones('INSPECTOR', 'kI'),
      clientes: opciones('CLIENTE', 'kC'), solicitantes: opciones('SOLICITANTE', 'kS'),
      estados: ['LIBERADO', 'OBSERVADO', 'PENDIENTE', 'OTRO'] }
  };
}

/* =================================================================
 * v1.4.0 · CENTRO DE SEGURIDAD Y RESPALDOS
 * -----------------------------------------------------------------
 * Drive REST v3 con el token del propio proyecto (alcance drive.file: solo archivos creados por
 * COMESA QC). Nunca toca el Excel original. Mover = cambiar de carpeta (no borra). Retención: solo
 * respaldos y pruebas de restauración de COMESA QC con más de 30 días van a la PAPELERA
 * (recuperable 30 días). El último respaldo íntegro jamás se elimina. No existe restauración
 * automática: restaurar es un procedimiento manual, autorizado y verificado.
 * ================================================================= */

var RESP_CARPETA = 'COMESA QC – Respaldos';
var RESP_SUBCARPETA = 'Pruebas de restauración';
var RESP_RETENCION_DIAS = 30;
var PRUEBA_PREFIJO = 'COMESA QC - PRUEBA DE RESTAURACION ';
var MIME_CARPETA = 'application/vnd.google-apps.folder';

function driveApi_(method, path, query, body) {
  var qs = query ? '?' + Object.keys(query).map(function (k) { return k + '=' + encodeURIComponent(query[k]); }).join('&') : '';
  var o = { method: method, headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() }, muteHttpExceptions: true };
  if (body) { o.contentType = 'application/json'; o.payload = JSON.stringify(body); }
  var r = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/' + path + qs, o);
  var c = r.getResponseCode(), t = r.getContentText();
  if (c >= 300) throw qcErr_('DRIVE_' + c, 'Drive ' + method.toUpperCase() + ' ' + path.split('?')[0] + ' → HTTP ' + c + ': ' + String(t).slice(0, 200));
  return t ? JSON.parse(t) : {};
}

function crearCarpeta_(nombre, padre) {
  var b = { name: nombre, mimeType: MIME_CARPETA,
    description: 'Respaldos automáticos de COMESA QUALITY CONTROL. No editar. Restaurar solo mediante procedimiento autorizado.' };
  if (padre) b.parents = [padre];
  return driveApi_('post', 'files', { fields: 'id' }, b).id;
}

/** Carpeta dedicada (se crea una sola vez). */
function carpetaRespaldos_() {
  var id = prop_('CARPETA_RESPALDOS');
  if (id) {
    try { var f = driveApi_('get', 'files/' + id, { fields: 'id,trashed' }); if (!f.trashed) return id; } catch (e) { /* se recrea */ }
  }
  id = crearCarpeta_(RESP_CARPETA, null);
  setProp_('CARPETA_RESPALDOS', id);
  setProp_('CARPETA_PRUEBAS', crearCarpeta_(RESP_SUBCARPETA, id));
  logAux_('RESPALDO_CARPETA', 'Carpeta dedicada creada: https://drive.google.com/drive/folders/' + id);
  return id;
}

function subcarpetaPruebas_() {
  var raiz = carpetaRespaldos_(), id = prop_('CARPETA_PRUEBAS');
  if (id) { try { if (!driveApi_('get', 'files/' + id, { fields: 'trashed' }).trashed) return id; } catch (e) { /* se recrea */ } }
  id = crearCarpeta_(RESP_SUBCARPETA, raiz); setProp_('CARPETA_PRUEBAS', id); return id;
}

/** Mueve (no copia ni borra) un archivo de COMESA QC a la carpeta indicada. */
function moverA_(fileId, carpeta) {
  var f = driveApi_('get', 'files/' + fileId, { fields: 'parents,trashed' });
  if (f.trashed) return false;
  var padres = f.parents || [];
  if (padres.length === 1 && padres[0] === carpeta) return false;
  var q = { addParents: carpeta, fields: 'id' };
  var quitar = padres.filter(function (x) { return x !== carpeta; });
  if (quitar.length) q.removeParents = quitar.join(',');
  driveApi_('patch', 'files/' + fileId, q, {});
  return true;
}

function filasRespaldos_() {
  var rs = auxSheet_('RESPALDOS');
  if (rs.getLastRow() < 2) return [];
  return rs.getRange(2, 1, rs.getLastRow() - 1, RESP_COLS.length).getDisplayValues().map(function (r) {
    var o = {}; RESP_COLS.forEach(function (k, i) { o[k] = r[i]; }); return o;
  });
}
function idPrueba_(rest) { var m = String(rest || '').match(/^(?:OK|FALLÓ) (\S+)/); return m ? m[1] : ''; }

/** Una vez: ordena los respaldos existentes (raíz de Mi unidad) dentro de la carpeta dedicada. */
function organizarRespaldosSiCorresponde_() {
  if (prop_('RESPALDOS_ORGANIZADOS') === QC.VERSION) return;
  if (Date.now() - Number(prop_('RESPALDOS_ORG_INTENTO') || 0) < 6 * 3600000) return;   // si falla, reintenta cada 6 h (sin LOG cada minuto)
  setProp_('RESPALDOS_ORG_INTENTO', String(Date.now()));
  var raiz = carpetaRespaldos_(), sub = subcarpetaPruebas_(), movidos = 0, errores = [];
  filasRespaldos_().forEach(function (r) {
    [[r.ARCHIVO_ID, raiz], [idPrueba_(r.RESTAURACION), sub]].forEach(function (x) {
      if (!x[0]) return;
      try { if (moverA_(x[0], x[1])) movidos++; } catch (e) { errores.push(x[0] + ': ' + e.message); }
    });
  });
  logAux_(errores.length ? 'RESPALDO_ORGANIZACION_PARCIAL' : 'RESPALDO_ORGANIZACION',
    movidos + ' archivo(s) movido(s) a «' + RESP_CARPETA + '» (no se eliminó ninguno)' + (errores.length ? ' | ' + errores.join(' | ') : ''));
  if (!errores.length) setProp_('RESPALDOS_ORGANIZADOS', QC.VERSION);
}

/** Retención: conserva todo lo de los últimos 30 días; lo anterior va a la papelera (nunca el último íntegro). */
function aplicarRetencion_(nowMs) {
  var limite = nowMs - RESP_RETENCION_DIAS * 86400000;
  var ok = filasRespaldos_().filter(function (r) { return r.RESULTADO === 'OK'; });
  var proteger = ok.length ? ok[ok.length - 1].ARCHIVO_ID : '';
  var enviados = [];
  [carpetaRespaldos_(), subcarpetaPruebas_()].forEach(function (carpeta) {
    var tok = '';
    do {
      var q = { q: "'" + carpeta + "' in parents and trashed=false", fields: 'nextPageToken,files(id,name,createdTime,mimeType)', pageSize: 200 };
      if (tok) q.pageToken = tok;
      var r = driveApi_('get', 'files', q);
      (r.files || []).forEach(function (f) {
        if (f.mimeType === MIME_CARPETA || f.id === proteger) return;
        if (f.name.indexOf(RESPALDO_PREFIJO) !== 0 && f.name.indexOf(PRUEBA_PREFIJO) !== 0) return;  // solo archivos de COMESA QC
        if (Date.parse(f.createdTime) >= limite) return;
        driveApi_('patch', 'files/' + f.id, { fields: 'id' }, { trashed: true });
        enviados.push(f.name);
      });
      tok = r.nextPageToken || '';
    } while (tok);
  });
  if (enviados.length) logAux_('RESPALDO_RETENCION', enviados.length + ' archivo(s) con más de ' + RESP_RETENCION_DIAS +
    ' días enviados a la papelera (recuperables 30 días): ' + enviados.join(', '));
  return enviados.length;
}

function tamanoArchivo_(id) {
  try { var f = driveApi_('get', 'files/' + id, { fields: 'quotaBytesUsed,size' }); return Number(f.size || f.quotaBytesUsed || 0) || null; }
  catch (e) { return null; }
}

function apiRespaldos_() {
  var filas = filasRespaldos_();
  var ok = filas.filter(function (r) { return r.RESULTADO === 'OK'; });
  var ult = filas[filas.length - 1] || null, ultOk = ok[ok.length - 1] || null;
  var conPrueba = filas.filter(function (r) { return /^(OK|FALLÓ) /.test(r.RESTAURACION); });
  var ultPrueba = conPrueba[conPrueba.length - 1] || null;
  var out = {
    ok: true, version: QC.VERSION, generado: nowIso_(),
    carpeta: null, propietario: '', disponibles: null, errores: [],
    ultimo: ult && { fecha: ult.FECHA, motivo: ult.MOTIVO, resultado: ult.RESULTADO, url: ult.URL, legible: ult.LEGIBLE,
      filas: ult.FILAS, huella: ult.HUELLA_MD5, detalle: ult.DETALLE },
    ultimoOk: ultOk && { fecha: ultOk.FECHA, motivo: ultOk.MOTIVO, url: ultOk.URL, archivoId: ultOk.ARCHIVO_ID, filas: ultOk.FILAS,
      huella: ultOk.HUELLA_MD5, tamanoBytes: tamanoArchivo_(ultOk.ARCHIVO_ID) },
    ultimaPruebaRestauracion: ultPrueba && { fecha: ultPrueba.FECHA, resultado: ultPrueba.RESTAURACION.indexOf('OK') === 0 ? 'OK' : 'FALLÓ',
      archivoId: idPrueba_(ultPrueba.RESTAURACION) },
    ultimaVerificacion: JSON.parse(prop_('RESPALDO_ULT_VERIF') || 'null'),
    registrados: filas.length, registradosOk: ok.length,
    historial: filas.slice(-15).reverse().map(function (r) {
      return { fecha: r.FECHA, motivo: r.MOTIVO, resultado: r.RESULTADO, url: r.URL, legible: r.LEGIBLE,
        restauracion: r.RESTAURACION.split(' ')[0] || '', segundos: r.SEGUNDOS };
    }),
    politica: {
      diario: 'Automático todos los días desde las 22:00 (Lima); reintenta cada 30 min si falla.',
      retencionDias: RESP_RETENCION_DIAS,
      retencion: 'Se conservan todos los respaldos de los últimos ' + RESP_RETENCION_DIAS + ' días. Los más antiguos van a la papelera de Drive (recuperables 30 días más). El último respaldo íntegro nunca se elimina.',
      integridad: 'Huella MD5 de cada celda (fórmulas) y de los valores mostrados; se compara con el original al crear y al verificar.',
      original: 'El respaldo es un archivo NUEVO; el Excel original solo se lee. No existe restauración automática.',
      restauracion: 'Procedimiento manual, autorizado y verificado: abrir el respaldo → pestaña → «Copiar en» → hoja destino nueva; verificar huellas antes de usarla.'
    },
    correoSemanal: estadoCorreo_(),
    original: { id: QC.SHEET_ID_ORIGINAL, modo: modo_() }
  };
  try {
    var id = carpetaRespaldos_();
    var c = driveApi_('get', 'files/' + id, { fields: 'id,name,owners(emailAddress,displayName),webViewLink' });
    var own = (c.owners || [])[0] || {};
    out.propietario = own.emailAddress || '';
    out.carpeta = { id: id, nombre: c.name, url: c.webViewLink || ('https://drive.google.com/drive/folders/' + id),
      ubicacion: 'Google Drive › Mi unidad' + (own.emailAddress ? ' (' + own.emailAddress + ')' : '') + ' › ' + c.name,
      organizada: prop_('RESPALDOS_ORGANIZADOS') === QC.VERSION };
    var n = 0, tok = '';
    do {
      var q = { q: "'" + id + "' in parents and trashed=false and mimeType!='" + MIME_CARPETA + "'", fields: 'nextPageToken,files(id)', pageSize: 200 };
      if (tok) q.pageToken = tok;
      var r = driveApi_('get', 'files', q); n += (r.files || []).length; tok = r.nextPageToken || '';
    } while (tok);
    out.disponibles = n;
  } catch (e) {
    var msg = String(e.message || e);
    var apiOff = /has not been used|is disabled|accessNotConfigured|SERVICE_DISABLED/i.test(msg);
    out.errores.push(apiOff ? 'La API de Google Drive no está habilitada en el proyecto de Apps Script: no se puede consultar ni ordenar la carpeta.' : msg);
    out.apiDriveDeshabilitada = apiOff;
    if (prop_('RESPALDOS_ORGANIZADOS') !== QC.VERSION) {
      out.ubicacionSinApi = 'Raíz de «Mi unidad» de la cuenta propietaria del backend (verificado en la auditoría del 20/11/2026; ' +
        'los respaldos aún no se han movido a la carpeta dedicada).';
    }
  }
  try {
    var o = SpreadsheetApp.openById(QC.SHEET_ID_ORIGINAL);
    out.original.nombre = o.getName(); out.original.conectado = true;
  } catch (e2) { out.original.conectado = false; out.errores.push('Excel original: ' + e2.message); }
  out.independiente = out.correoSemanal.estado === 'OK';
  out.advertenciaIndependencia = out.independiente ? '' :
    'Los respaldos están en la MISMA cuenta de Google que el backend (una sola cuenta). La copia independiente semanal por correo aún no está activa: ' + out.correoSemanal.detalle;
  return out;
}

/** Verifica (solo lectura) que el último respaldo íntegro siga coincidiendo con sus huellas registradas. */
function apiVerificarRespaldo_() {
  var ok = filasRespaldos_().filter(function (r) { return r.RESULTADO === 'OK'; });
  var r = ok[ok.length - 1];
  var res = { fecha: nowIso_(), respaldo: r ? r.FECHA : '', archivoId: r ? r.ARCHIVO_ID : '', hojas: [], resultado: 'SIN RESPALDOS' };
  if (r) {
    try {
      var ss = SpreadsheetApp.openById(r.ARCHIVO_ID);
      var todo = true;
      var rx = /(.+?) F=([0-9a-f]{32})(?: V=([0-9a-f]{32}))?(?: |$)/g, m;
      while ((m = rx.exec(String(r.HUELLA_MD5))) !== null) {
        var sh = ss.getSheetByName(m[1]), sv = ss.getSheetByName(m[1] + ' (VALORES)');
        var hf = sh ? huellaHoja_(sh).md5 : '', hv = sv ? huellaValores_(sv).md5 : '';
        var okF = hf === m[2], okV = !m[3] || hv === m[3];
        if (!okF || !okV) todo = false;
        res.hojas.push({ hoja: m[1], formulas: okF ? 'COINCIDE' : 'NO COINCIDE', valores: m[3] ? (okV ? 'COINCIDE' : 'NO COINCIDE') : 'NO REGISTRADO' });
      }
      res.resultado = res.hojas.length && todo ? 'VERIFICADO' : 'NO COINCIDE';
    } catch (e) { res.resultado = 'ERROR'; res.detalle = String(e.message || e); }
  }
  setProp_('RESPALDO_ULT_VERIF', JSON.stringify(res));
  logAux_(res.resultado === 'VERIFICADO' ? 'RESPALDO_VERIFICADO' : 'RESPALDO_VERIFICACION_FALLIDA', JSON.stringify(res));
  if (res.resultado !== 'VERIFICADO') alertaSistema_('VERIFICACIÓN DE RESPALDO: ' + res.resultado,
    'El último respaldo (' + res.respaldo + ') no pasó la verificación de integridad. Revise Seguridad y copias de respaldo.', 'verif');
  return { ok: true, verificacion: res };
}

/* ---------- Copia independiente semanal por correo (requiere autorizar el envío de correo) ---------- */

function estadoCorreo_() {
  var cfg = getConfig_();
  var dest = String(cfg.RESPALDO_CORREO || '').trim();
  var e = JSON.parse(prop_('CORREO_ESTADO') || 'null');
  if (!dest) return { estado: 'NO CONFIGURADO', destino: '', detalle: 'falta indicar el correo destino (CONFIG → RESPALDO_CORREO).' };
  var enmasc = dest.replace(/^(.{2}).*(@.*)$/, '$1***$2');
  if (!e) return { estado: 'PENDIENTE', destino: enmasc, detalle: 'se enviará el próximo lunes desde las 07:00.' };
  return { estado: e.ok ? 'OK' : 'ERROR', destino: enmasc, ultimo: e.fecha, sha256: e.sha256 || '',
    detalle: e.ok ? 'último envío ' + e.fecha : (e.detalle || 'error') };
}

function correoSemanalSiCorresponde_(nowMs) {
  if (entornoPruebas_()) return;
  var d = new Date(nowMs);
  // v1.5.0: primero el día y la hora (sin abrir CONFIG); antes se leía CONFIG cada minuto.
  if (Utilities.formatDate(d, QC.TZ, 'u') !== '1' || Number(Utilities.formatDate(d, QC.TZ, 'H')) < 7) return;
  if (prop_('CORREO_SEMANA') === Utilities.formatDate(d, QC.TZ, 'yyyy-MM-dd')) return;
  var cfg = getConfig_();
  var dest = String(cfg.RESPALDO_CORREO || '').trim();
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(dest)) return;
  var semana = Utilities.formatDate(d, QC.TZ, 'yyyy-MM-dd');
  if (prop_('CORREO_SEMANA') === semana) return;
  if (nowMs - Number(prop_('CORREO_INTENTO') || 0) < 6 * 3600000) return;   // como máximo un intento cada 6 h
  setProp_('CORREO_INTENTO', String(nowMs));
  var ok = filasRespaldos_().filter(function (r) { return r.RESULTADO === 'OK'; });
  var r = ok[ok.length - 1];
  var est = { fecha: nowIso_(), ok: false };
  try {
    if (!r) throw new Error('no hay respaldo íntegro para enviar');
    var resp = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/' + r.ARCHIVO_ID +
      '/export?mimeType=' + encodeURIComponent('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
      { headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() }, muteHttpExceptions: true });
    if (resp.getResponseCode() !== 200) throw new Error('exportación HTTP ' + resp.getResponseCode());
    var blob = resp.getBlob().setName('COMESA_QC_Respaldo_' + r.FECHA.slice(0, 10) + '.xlsx');
    var sha = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, blob.getBytes())
      .map(function (b) { var h = (b & 0xff).toString(16); return h.length === 1 ? '0' + h : h; }).join('');
    MailApp.sendEmail({ to: dest, subject: 'COMESA QC · Copia independiente semanal del Excel de PCP (' + r.FECHA.slice(0, 10) + ')',
      body: 'Copia semanal independiente generada automáticamente por COMESA QUALITY CONTROL.\n\nRespaldo: ' + r.FECHA + ' (' + r.MOTIVO +
        ')\nHuellas: ' + r.HUELLA_MD5 + '\nSHA-256 del adjunto: ' + sha + '\n\nNo responda este correo.', attachments: [blob] });
    est.ok = true; est.sha256 = sha; setProp_('CORREO_SEMANA', semana);
    logAux_('CORREO_RESPALDO_OK', 'Copia semanal enviada a ' + dest + ' · SHA-256 ' + sha);
  } catch (e) {
    est.detalle = /permiso|permission|authoriz|autoriz/i.test(String(e)) ?
      'falta autorizar el envío de correo en el proyecto Apps Script (procedimiento en el informe).' : String(e.message || e);
    logAux_('CORREO_RESPALDO_ERROR', est.detalle);
  }
  setProp_('CORREO_ESTADO', JSON.stringify(est));
}

/* ---------- Alertas del sistema y recordatorios (un aviso por evento; nunca masivos) ---------- */

function alertaSistema_(titulo, cuerpo, clave) {
  if (entornoPruebas_()) return;
  try {
    var k = 'ALERTA_' + clave + '_' + Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyyMMdd');
    if (prop_(k) || !prop_('FCM_SERVICE_ACCOUNT')) return;
    setProp_(k, '1');
    var r = sendFcm_(titulo, cuerpo, { tipo: 'alerta', clave: clave }, 'alerta_' + clave, { topic: 'alertas_sistema', canal: 'alertas_sistema' });
    logAux_(r.ok ? 'ALERTA_ENVIADA' : 'ALERTA_ERROR', titulo + (r.ok ? '' : ' | ' + r.detalle));
  } catch (e) { logAux_('ALERTA_ERROR', String(e)); }
}

/** 08:00 y 14:00 (Lima): UN aviso resumen si hay pendientes con 48 h o más (tema «recordatorios»). */
function recordatorioPendientesSiCorresponde_(nowMs) {
  if (entornoPruebas_()) return;
  var d = new Date(nowMs), h = Number(Utilities.formatDate(d, QC.TZ, 'H'));
  if (h !== 8 && h !== 14) return;
  var turno = Utilities.formatDate(d, QC.TZ, 'yyyy-MM-dd') + '-' + h;
  if (prop_('RECORDATORIO_TURNO') === turno || !prop_('FCM_SERVICE_ACCOUNT')) return;
  setProp_('RECORDATORIO_TURNO', turno);
  var dash = calcularDashboard_(leerSolicitudesDashboard_(), {}, nowMs);
  var viejos = dash.pendientes.lista.filter(function (p) { return p.horas != null && p.horas >= 48; });
  if (!viejos.length) { logAux_('RECORDATORIO', 'Sin pendientes de 48 h o más (' + turno + ')'); return; }
  var lineas = viejos.slice(0, 3).map(function (p) { return 'OT ' + p.ot + ' · ' + p.codigo + ' · ' + Math.floor(p.horas / 24) + ' d ' + Math.round(p.horas % 24) + ' h'; });
  if (viejos.length > 3) lineas.push('… y ' + (viejos.length - 3) + ' más');
  var r = sendFcm_(viejos.length + (viejos.length === 1 ? ' SOLICITUD PENDIENTE' : ' SOLICITUDES PENDIENTES') + ' CON MÁS DE 48 H',
    lineas.join('\n'), { tipo: 'recordatorio', cantidad: String(viejos.length) }, 'recordatorio_' + turno, { topic: 'recordatorios', canal: 'recordatorios' });
  logAux_(r.ok ? 'RECORDATORIO' : 'RECORDATORIO_ERROR', viejos.length + ' pendientes ≥ 48 h (' + turno + ')' + (r.ok ? '' : ' | ' + r.detalle));
}

/** Errores recientes del LOG (para Diagnóstico). Sin credenciales. */
function erroresRecientes_(n) {
  try {
    var sh = auxSheet_('LOG'), last = sh.getLastRow();
    if (last < 2) return [];
    var take = Math.min(last - 1, 300);
    return sh.getRange(last - take + 1, 1, take, 3).getDisplayValues()
      .filter(function (r) { return /ERROR|FALL|RECHAZ/.test(r[1]); }).slice(-n).reverse()
      .map(function (r) { return { fecha: r[0], tipo: r[1], detalle: String(r[2]).replace(/(key|token|private_key|Bearer)[^,\s]*/gi, '[oculto]').slice(0, 240) }; });
  } catch (e) { return []; }
}

/* =================================================================
 * v1.5.0 · OPTIMIZACIÓN DE CUOTA, HORARIO DE AVISOS Y MONITOREO
 * -----------------------------------------------------------------
 * Medido en v1.4.0: 5,3 s por ejecución sin cambios (leía ~27.650 celdas cada minuto).
 * Ahora cada minuto solo se compara: n.º de filas, fila de encabezado y las últimas QC.COLA_FILAS
 * filas de las columnas clave. Cada QC.VERIF_COMPLETA_MS se verifica el bloque completo (ediciones
 * o movimientos en medio de la hoja). Cualquier diferencia → reconciliación completa (ID + huella),
 * igual que antes. Todo el estado vive en propiedades / caché / base auxiliar: nada en el Excel.
 * ================================================================= */

var ESTAD_COLS = ['HORA', 'EJECUTADAS', 'OMITIDAS', 'FALLIDAS', 'OCUPADAS', 'MS_TOTAL', 'MS_PROMEDIO', 'MS_MAXIMO',
  'RAPIDAS', 'VERIFICACIONES', 'COMPLETAS', 'NUEVAS', 'FCM_OK', 'FCM_ERROR', 'NIVEL', 'INTERVALO_MIN', 'USO_DIA_MIN'];

/* ---------- Respuesta «sin cambios» compartida entre teléfonos ---------- */
function invalidarCompartida_() { try { CacheService.getScriptCache().remove('EST_ULT'); } catch (e) { /* caché opcional */ } }
function leerCompartida_() { try { var c = CacheService.getScriptCache().get('EST_ULT'); return c ? JSON.parse(c) : null; } catch (e) { return null; } }
function guardarCompartida_(v, r) { try { CacheService.getScriptCache().put('EST_ULT', JSON.stringify({ v: v, r: r }), QC.CACHE_COMPARTIDA_S); } catch (e) { /* opcional */ } }

/* ---------- Horario de avisos ordinarios (Lima) ---------- */
function hhmm_(s) {
  var m = String(s || '').trim().match(/^(\d{1,2}):(\d{2})$/);
  if (!m || Number(m[1]) > 23 || Number(m[2]) > 59) return null;
  return Number(m[1]) * 60 + Number(m[2]);
}
function normalizarHorario_(ini, fin) {
  var a = hhmm_(ini), b = hhmm_(fin);
  var defA = hhmm_(QC.NOTIF_INICIO), defB = hhmm_(QC.NOTIF_FIN);
  var adv = '';
  if (a == null || b == null || a >= b) {
    if (String(ini || '') + String(fin || '') !== '') adv = 'Horario inválido en CONFIG («' + ini + '»–«' + fin + '»): se usa ' + QC.NOTIF_INICIO + '–' + QC.NOTIF_FIN + '.';
    a = defA; b = defB;
  }
  var f = function (m) { return ('0' + Math.floor(m / 60)).slice(-2) + ':' + ('0' + (m % 60)).slice(-2); };
  return { inicio: f(a), fin: f(b), ini: a, finMin: b, predeterminado: a === defA && b === defB, advertencia: adv };
}
function minutoDelDia_(ms) { var d = new Date(ms); return Number(Utilities.formatDate(d, QC.TZ, 'H')) * 60 + Number(Utilities.formatDate(d, QC.TZ, 'm')); }
function horarioNotif_(ms) {
  var h;
  try { h = JSON.parse(prop_('HORARIO_NOTIF') || 'null'); } catch (e) { h = null; }
  if (!h || h.ini == null) h = normalizarHorario_(QC.NOTIF_INICIO, QC.NOTIF_FIN);
  var m = minutoDelDia_(ms);
  var en = m >= h.ini && m < h.finMin;
  var hoy = Utilities.formatDate(new Date(ms), QC.TZ, 'yyyy-MM-dd');
  var manana = Utilities.formatDate(new Date(ms + 86400000), QC.TZ, 'yyyy-MM-dd');
  return { enHorario: en, inicio: h.inicio, fin: h.fin, iniMin: h.ini, finMin: h.finMin,
    proximoInicio: (m < h.ini ? hoy : manana) + ' ' + h.inicio };
}

/* ---------- Planificador adaptativo de revisiones ---------- */
function estadisticaDia_(dia) { try { return JSON.parse(prop_('ESTAD_' + dia) || 'null') || {}; } catch (e) { return {}; } }

/**
 * Decide si esta ejecución revisa el Excel. Un solo disparador cada 1 min; el intervalo efectivo
 * se ajusta según la cuota proyectada al final del día (no se crean ni borran disparadores):
 *   NORMAL ≤ 60 % → 1 min · ELEVADO ≤ 85 % → 3 min · CRÍTICO > 85 % o ya usado ≥ 85 % → 5 min ·
 *   AGOTADO ≥ 100 % → 10 min. Fuera del horario de avisos: mínimo 5 min (se detecta y registra).
 *   El primer minuto del horario siempre se revisa (avisos diferidos).
 */
function planificarRevision_(ms) {
  var dia = Utilities.formatDate(new Date(ms), QC.TZ, 'yyyyMMdd');
  var usado = Number(prop_('USO_MS_' + dia) || 0);
  var st = estadisticaDia_(dia);
  var prom = st.ejec ? st.ms / st.ejec : 1500;
  var hor = horarioNotif_(ms);
  var m = minutoDelDia_(ms);
  var restan = function (desde, hasta) { return Math.max(0, hasta - Math.max(desde, m)); };
  var minHorario = restan(hor.iniMin, hor.finMin), minNoche = (1440 - m) - minHorario;
  var B = QC.PRESUPUESTO_MS_DIA;
  var proyeccion = usado + prom * (minHorario + minNoche / 5) + QC.ARRANQUE_MS_EST * (1440 - m);
  var nivel, intervalo;
  if (usado >= B) { nivel = 'AGOTADO'; intervalo = 10; }
  else if (usado >= 0.85 * B || proyeccion > B) { nivel = 'CRITICO'; intervalo = 5; }
  else if (proyeccion > 0.6 * B) { nivel = 'ELEVADO'; intervalo = 3; }
  else { nivel = 'NORMAL'; intervalo = 1; }
  if (!hor.enHorario) intervalo = Math.max(intervalo, 5);
  var ejecutar = m % intervalo === 0 || m === hor.iniMin;
  return { ejecutar: ejecutar, nivel: nivel, intervalo: intervalo, proyeccionMs: Math.round(proyeccion), usadoMs: usado,
    promedioMs: Math.round(prom), enHorario: hor.enHorario, motivo: ejecutar ? '' : 'intervalo ' + intervalo + ' min (' + nivel + ')' };
}

/* ---------- Detector de cambios por cola + verificación completa periódica ---------- */
function idFuente_() { return prop_('SHEET_ID') || (modo_() === 'PRODUCCION' ? QC.SHEET_ID_ORIGINAL : QC.SHEET_ID_PRUEBA); }

function columnasClave_(F) {
  var cols = KEY_FIELDS.concat(READY_FIELDS).map(function (f) { return F[f]; }).filter(function (c) { return c != null; });
  return cols.length ? { c0: Math.min.apply(null, cols), c1: Math.max.apply(null, cols) } : null;
}
function hashBloque_(filas2d, c0, c1) { return md5_(filas2d.map(function (r) { return r.slice(c0, c1 + 1).join('\u0001'); }).join('\u0002')); }

/** Tras cada reconciliación completa: guarda lo que se leyó (encabezado, n.º de filas, cola, bloque clave). */
function guardarEstadoDetector_(ctx, ms) {
  var cc = columnasClave_(ctx.fields);
  if (!cc) return;
  var cab = ctx.sheet.getRange(ctx.headerRow, 1, 1, ctx.lastCol).getDisplayValues()[0];
  var disp = ctx.disp || [];
  var desde = Math.max(0, disp.length - QC.COLA_FILAS);
  var est = {
    id: idFuente_(), hoja: ctx.sheetName, fila: ctx.headerRow, lc: ctx.lastCol, lr: ctx.lastRow, c0: cc.c0, c1: cc.c1,
    cab: md5_(cab.join('\u0001')), cola: hashBloque_(disp.slice(desde), cc.c0, cc.c1), bloque: hashBloque_(disp, cc.c0, cc.c1)
  };
  setProp_('DETECTOR', JSON.stringify(est));
  setProp_('VERIF_COMPLETA', String(ms));
}

/**
 * ¿Hay que reconciliar? Lecturas: getLastRow/Column + 1 fila de encabezado + ~600 celdas de la cola.
 * Cada 15 min, además, el bloque clave completo. Ante cualquier duda → COMPLETO (nunca se omite).
 */
function detectarCambios_(ms) {
  var est;
  try { est = JSON.parse(prop_('DETECTOR') || 'null'); } catch (e) { est = null; }
  if (!est || est.id !== idFuente_()) return { accion: 'COMPLETO', motivo: 'SIN_ESTADO' };
  var sh = SpreadsheetApp.openById(est.id).getSheetByName(est.hoja);
  if (!sh) return { accion: 'COMPLETO', motivo: 'HOJA' };
  var lr = sh.getLastRow(), lc = sh.getLastColumn();
  if (lc !== est.lc) return { accion: 'COMPLETO', motivo: 'COLUMNAS' };
  if (md5_(sh.getRange(est.fila, 1, 1, lc).getDisplayValues()[0].join('\u0001')) !== est.cab) return { accion: 'COMPLETO', motivo: 'ENCABEZADO' };
  if (lr !== est.lr) return { accion: 'COMPLETO', motivo: 'FILAS' };          // filas agregadas, insertadas o eliminadas
  var n = lr - est.fila;
  if (n <= 0) return { accion: 'NADA', motivo: 'SIN_FILAS' };
  var desde = Math.max(est.fila + 1, lr - QC.COLA_FILAS + 1);
  var w = est.c1 - est.c0 + 1;
  var cola = sh.getRange(desde, est.c0 + 1, lr - desde + 1, w).getDisplayValues();
  if (hashBloque_(cola, 0, w - 1) !== est.cola) return { accion: 'COMPLETO', motivo: 'COLA' };
  if (ms - Number(prop_('VERIF_COMPLETA') || 0) >= QC.VERIF_COMPLETA_MS) {
    var bloque = sh.getRange(est.fila + 1, est.c0 + 1, n, w).getDisplayValues();
    setProp_('VERIF_COMPLETA', String(ms));
    if (hashBloque_(bloque, 0, w - 1) !== est.bloque) return { accion: 'COMPLETO', motivo: 'VERIFICACION' };
    return { accion: 'NADA', motivo: 'VERIFICADO', verificado: true };
  }
  return { accion: 'NADA', motivo: 'SIN_CAMBIOS' };
}

/* ---------- Estadísticas de ejecución (propiedades; resumen por hora en la base auxiliar) ---------- */
function registrarEjecucion_(t0, t1, plan, r) {
  try {
    var dur = t1 - t0, d = new Date(t0);
    var dia = Utilities.formatDate(d, QC.TZ, 'yyyyMMdd'), hora = Utilities.formatDate(d, QC.TZ, 'yyyy-MM-dd HH:00');
    var st = estadisticaDia_(dia);
    ['ejec', 'omit', 'fallos', 'ocupadas', 'ms', 'max', 'rapidas', 'verif', 'completas', 'nuevas', 'fcmOk', 'fcmErr'].forEach(function (k) { st[k] = st[k] || 0; });
    var ejecutada = r.tipo !== 'OMITIDA';
    if (ejecutada) { st.ejec++; st.ms += dur; st.max = Math.max(st.max, dur); } else st.omit++;
    if (r.tipo === 'FALLIDA') st.fallos++;
    if (r.tipo === 'OCUPADA') st.ocupadas++;
    if (r.tipo === 'RAPIDA') st.rapidas++;
    if (r.tipo === 'VERIFICACION') st.verif++;
    if (r.tipo === 'COMPLETA') st.completas++;
    st.nuevas += __memo.nuevas || 0; st.fcmOk += __memo.fcmOk || 0; st.fcmErr += __memo.fcmErr || 0;
    st.nivel = plan.nivel; st.intervalo = plan.intervalo; st.proyeccionMs = plan.proyeccionMs;
    st.ult = { fin: fechaLima_(t1), ms: dur, tipo: r.tipo, motivo: r.motivo || '' };
    if (r.tipo !== 'FALLIDA' && ejecutada) st.ultOk = fechaLima_(t1);
    // Acumulador por hora → una fila en la hoja ESTADISTICA de la base auxiliar al cambiar la hora.
    var acc;
    try { acc = JSON.parse(prop_('ESTAD_HORA') || 'null'); } catch (e) { acc = null; }
    var props = {};
    if (acc && acc.hora !== hora) {
      try {
        auxSheet_('ESTADISTICA').appendRow([acc.hora, acc.ejec, acc.omit, acc.fallos, acc.ocupadas, acc.ms, acc.ejec ? Math.round(acc.ms / acc.ejec) : 0,
          acc.max, acc.rapidas, acc.verif, acc.completas, acc.nuevas, acc.fcmOk, acc.fcmErr, acc.nivel, acc.intervalo, Math.round((acc.usoDia || 0) / 600) / 100]);
      } catch (e2) { /* opcional */ }
      acc = null;
    }
    acc = acc || { hora: hora, ejec: 0, omit: 0, fallos: 0, ocupadas: 0, ms: 0, max: 0, rapidas: 0, verif: 0, completas: 0, nuevas: 0, fcmOk: 0, fcmErr: 0 };
    if (ejecutada) { acc.ejec++; acc.ms += dur; acc.max = Math.max(acc.max, dur); } else acc.omit++;
    if (r.tipo === 'FALLIDA') acc.fallos++;
    if (r.tipo === 'OCUPADA') acc.ocupadas++;
    if (r.tipo === 'RAPIDA') acc.rapidas++;
    if (r.tipo === 'VERIFICACION') acc.verif++;
    if (r.tipo === 'COMPLETA') acc.completas++;
    acc.nuevas += __memo.nuevas || 0; acc.fcmOk += __memo.fcmOk || 0; acc.fcmErr += __memo.fcmErr || 0;
    acc.nivel = plan.nivel; acc.intervalo = plan.intervalo;
    var uso = Number(prop_('USO_MS_' + dia) || 0) + dur + QC.ARRANQUE_MS_EST;   // incluye el arranque estimado
    acc.usoDia = uso;
    props['USO_MS_' + dia] = String(uso);
    props['ESTAD_' + dia] = JSON.stringify(st);
    props['ESTAD_HORA'] = JSON.stringify(acc);
    PropertiesService.getScriptProperties().setProperties(props);
    if (st.ejec === 1 && st.omit === 0) limpiarEstadisticasAntiguas_(d);
    if (plan.nivel === 'CRITICO' || plan.nivel === 'AGOTADO') {
      if (prop_('CUOTA_ALERTA') !== dia + plan.nivel) { setProp_('CUOTA_ALERTA', dia + plan.nivel); logAux_('CUOTA_' + plan.nivel, 'Cuota ' + Math.round(uso / 60000) + ' min de ' + QC.PRESUPUESTO_MS_DIA / 60000 + ' · revisión cada ' + plan.intervalo + ' min hasta recuperar el ritmo.'); }
    }
  } catch (e) { /* las estadísticas nunca detienen el escaneo */ }
}

function limpiarEstadisticasAntiguas_(d) {
  var p = PropertiesService.getScriptProperties(), keys = p.getKeys ? p.getKeys() : [];
  var limite = Utilities.formatDate(new Date(d.getTime() - 8 * 86400000), QC.TZ, 'yyyyMMdd');
  keys.forEach(function (k) { var m = k.match(/^(?:ESTAD|USO_MS)_(\d{8})$/); if (m && m[1] < limite) p.deleteProperty(k); });
}

/** Conteo de avisos por estado (se guarda tras cada reconciliación; Diagnóstico lo lee sin abrir el Excel). */
function resumenNotificaciones_(list) {
  var c = {};
  list.forEach(function (r) { if (r.ESTADO_REG === 'ACTIVO' && r.NOTIFICADO !== 'BASE') c[r.NOTIFICADO] = (c[r.NOTIFICADO] || 0) + 1; });
  setProp_('RESUMEN_NOTIF', JSON.stringify(c));
}

function resumenEscaneo_(ms) {
  var dia = Utilities.formatDate(new Date(ms), QC.TZ, 'yyyyMMdd');
  var st = estadisticaDia_(dia), plan = planificarRevision_(ms), hor = horarioNotif_(ms);
  var uso = Number(prop_('USO_MS_' + dia) || 0), B = QC.PRESUPUESTO_MS_DIA;
  var riesgo = plan.proyeccionMs > B ? 'ALTO' : (plan.proyeccionMs > 0.6 * B ? 'MEDIO' : 'BAJO');
  var n; try { n = JSON.parse(prop_('RESUMEN_NOTIF') || '{}'); } catch (e) { n = {}; }
  return {
    usoHoyMs: uso, presupuestoMs: B, pctUsado: Math.round(uso / B * 1000) / 10, proyeccionMs: plan.proyeccionMs, riesgo: riesgo,
    nivel: plan.nivel, intervaloMin: plan.intervalo, ejecutadas: st.ejec || 0, omitidas: st.omit || 0, fallidas: st.fallos || 0,
    ocupadas: st.ocupadas || 0, promedioMs: st.ejec ? Math.round(st.ms / st.ejec) : null, maximoMs: st.ejec ? (st.max || 0) : null,
    rapidas: st.rapidas || 0, verificaciones: st.verif || 0, completas: st.completas || 0, nuevasDetectadas: st.nuevas || 0,
    fcmOk: st.fcmOk || 0, fcmError: st.fcmErr || 0, ultima: st.ult || null, ultimaExitosa: st.ultOk || '',
    pendientesAviso: (n.NO || 0) + (n.REINTENTO_1 || 0) + (n.REINTENTO_2 || 0), avisosEnviando: n.ENVIANDO || 0,
    avisosFallidos: n.ERROR || 0, avisosNoRequeridos: n.NO_REQUERIDO || 0, avisosEnviados: n.SI || 0,
    diferidos: prop_('PEND_NOTIF') === 'DIFERIDO',
    horario: { inicio: hor.inicio, fin: hor.fin, zona: QC.TZ, enHorario: hor.enHorario, proximoInicio: hor.proximoInicio },
    alerta: riesgo === 'ALTO' ? 'Consumo elevado: la proyección supera el presupuesto diario; la revisión se espacia automáticamente.' : ''
  };
}

/* ---------- Entorno de pruebas (proyecto Apps Script SEPARADO, sobre la copia de prueba) ---------- */

/** Ejecutar UNA vez desde el editor del proyecto de PRUEBAS. Nunca accede al Excel original. */
function instalarPruebas() {
  var p = PropertiesService.getScriptProperties();
  if (p.getProperty('MODO') === 'PRODUCCION' && p.getProperty('ENTORNO') !== 'PRUEBAS') throw new Error('Este proyecto está en PRODUCCIÓN: instalarPruebas() no se ejecuta aquí.');
  p.setProperties({ ENTORNO: 'PRUEBAS', MODO: 'PRUEBA', SHEET_ID: QC.SHEET_ID_PRUEBA, AUX_NAME: 'COMESA QC PRUEBAS - Base Auxiliar (no editar)',
    PRUEBAS_HASTA: String(Date.now() + 3 * 3600000) });   // medición máxima: 3 horas
  instalar();
  logAux_('ENTORNO_PRUEBAS', 'Entorno de pruebas instalado sobre la copia ' + QC.SHEET_ID_PRUEBA);
}

/** Detiene las mediciones del entorno de pruebas (elimina SOLO su propio disparador). */
function detenerPruebas() {
  if (!entornoPruebas_()) throw new Error('Solo en el entorno de pruebas.');
  ScriptApp.getProjectTriggers().forEach(function (t) { if (t.getHandlerFunction() === 'revisarNuevasSolicitudes') ScriptApp.deleteTrigger(t); });
}

/* =================================================================
 * v1.8 · ESCRITURA ÚNICA DE LAS COLUMNAS DE CALIDAD (N–T)
 * ================================================================= */

/**
 * Escribe en UNA sola llamada (Range.setValues) las celdas de Calidad indicadas de una fila.
 * Solo si TODO el bloque contiguo entre la primera y la última columna son columnas de la lista blanca
 * (sin OBS, que va aparte); si no, escribe celda por celda con writeQcCell_ (comportamiento previo).
 * Las celdas con fórmula del bloque se reescriben con su MISMA fórmula (no se sobrescriben con valores) y las
 * que no cambian conservan su valor actual. valores[f] === null → «sin cambio».
 */
function escribirBloqueCalidad_(ctx, fila, valores, formatos, res) {
  var F = ctx.fields, campos = Object.keys(valores);
  if (fila <= ctx.headerRow) throw qcErr_('FILA_INVALIDA', 'Fila inválida.');
  var porCol = {};
  QC_WRITABLE.forEach(function (f) { if (F[f] != null) porCol[F[f]] = f; });
  var cols = campos.map(function (f) {
    if (QC_WRITABLE.indexOf(f) < 0) throw qcErr_('CAMPO_NO_AUTORIZADO', 'Campo no autorizado: ' + f);
    if (F[f] == null) throw qcErr_('COLUMNA_NO_RECONOCIDA', 'No se encontró la columna para ' + f);
    return F[f];
  });
  var c0 = Math.min.apply(null, cols), c1 = Math.max.apply(null, cols), ancho = c1 - c0 + 1, c;
  var contiguo = true;
  for (c = c0; c <= c1; c++) if (porCol[c] == null || porCol[c] === 'OBS') contiguo = false;
  if (!contiguo) {
    campos.forEach(function (f) { writeQcCell_(ctx, f, fila, valores[f], res, formatos && formatos[f]); });
    return 'CELDA_POR_CELDA';
  }
  // Doble verificación: los encabezados del bloque siguen siendo los esperados (una sola lectura).
  var hdrs = ctx.sheet.getRange(ctx.headerRow, c0 + 1, 1, ancho).getDisplayValues()[0];
  for (c = c0; c <= c1; c++) {
    if (FIELD_ALIASES[porCol[c]].indexOf(norm_(hdrs[c - c0])) < 0)
      throw qcErr_('COLUMNA_CAMBIO', 'El encabezado de la columna ' + porCol[c] + ' cambió durante la operación. No se escribió.');
  }
  var rg = ctx.sheet.getRange(fila, c0 + 1, 1, ancho);
  var actuales = rg.getValues()[0], formulas = rg.getFormulas()[0];
  var salida = [], escritos = [];
  for (c = c0; c <= c1; c++) {
    var f = porCol[c], j = c - c0, pedido = Object.prototype.hasOwnProperty.call(valores, f);
    if (formulas[j]) {
      salida.push(formulas[j]);
      if (pedido) res.omitidos.push(f + ' (tiene fórmula, no se sobrescribe)');
    } else if (pedido && valores[f] !== null) {
      salida.push(valores[f]); escritos.push(f);
    } else {
      salida.push(actuales[j]);
      if (pedido) res.sinCambio.push(f);
    }
  }
  // Formato de fecha/hora solo en celdas sin formato propio (antes de escribir: un formato no altera datos).
  Object.keys(formatos || {}).forEach(function (f) {
    if (escritos.indexOf(f) < 0) return;
    var celda = ctx.sheet.getRange(fila, F[f] + 1), nf = String(celda.getNumberFormat() || '');
    if (nf === '' || nf === 'General' || nf === '0' || nf === '0.###############') celda.setNumberFormat(formatos[f]);
  });
  rg.setValues([salida]);
  escritos.forEach(function (f) { res.escritos.push(f); });   // bitácora: el bloque quedó aceptado completo
  return 'BLOQUE';
}

/** OBS (columna U): conserva el hipervínculo de evidencias si el registro ya lo tiene. */
function escribirObs_(ctx, fila, texto, recId, res) {
  var url = prop_('EVIDENCIAS_URL'), enl = url && registroConEnlace_(recId) ? enlacesRegistro_(url, recId) : null;
  if (!enl) return writeQcCell_(ctx, 'OBS', fila, texto, res);
  var col = ctx.fields.OBS;
  if (col == null) throw qcErr_('COLUMNA_NO_RECONOCIDA', 'No se encontró la columna para OBS');
  var hdr = norm_(ctx.sheet.getRange(ctx.headerRow, col + 1).getDisplayValue());
  if (FIELD_ALIASES.OBS.indexOf(hdr) < 0) throw qcErr_('COLUMNA_CAMBIO', 'El encabezado de la columna OBS cambió durante la operación. No se escribió.');
  var rg = ctx.sheet.getRange(fila, col + 1);
  if (rg.getFormula()) { res.omitidos.push('OBS (tiene fórmula, no se sobrescribe)'); return; }
  if (!enl.urls.length) return writeQcCell_(ctx, 'OBS', fila, texto, res);   // todas las fotos eliminadas: sin enlace
  aplicarEnlaceCelda_(rg, texto, enl.urls, enl.nums);
  res.escritos.push('OBS');
}

/* =================================================================
 * v1.8 · EVIDENCIAS FOTOGRÁFICAS: Telegram como repositorio, índice FOTOS en la base auxiliar
 * -----------------------------------------------------------------
 *  · Un bot, dos destinos independientes (Propiedades del script):
 *      TG_CHAT_LIBERACIONES  → solo liberaciones   (mensaje: «COD x OT: y N UND»)
 *      TG_CHAT_OBSERVACIONES → solo observaciones  (mensaje: «OBSERVACIÓN DE CALIDAD / COD / OT / UBICACIÓN»)
 *  · TELEGRAM_BOT_TOKEN solo en Propiedades del script. Nunca en respuestas, registros ni enlaces.
 *  · Deduplicación por ID de operación + tipo; reintentos ante 429/5xx; migración grupo→supergrupo.
 * ================================================================= */

var EVID_TEXTO = '📷 Foto';   // v1.8.2: texto del enlace en la columna OBSERVACIÓN (antes «📷 VER EVIDENCIA FOTOGRÁFICA»)
// Línea de enlaces al final de la celda: «📷 Foto», «📷 Foto 1  📷 Foto 2 …» o el texto anterior de v1.8.1.
var EVID_LINEA_RE = /\n?📷 (VER EVIDENCIA FOTOGRÁFICA|Foto(?: \d+)?(?:\s+📷 Foto \d+)*)\s*$/;
var FOTOS_COLS = ['ID_FOTO', 'ID_REGISTRO', 'ID_OPERACION', 'TIPO', 'CODIGO', 'OT', 'UBICACION', 'PROCESO', 'OBSERVACION',
  'FECHA', 'INSPECTOR', 'CHAT_ID', 'MESSAGE_ID', 'FILE_ID', 'FILE_ID_MINI', 'ORDEN', 'ESTADO', 'ENLACE_EXCEL', 'DETALLE',
  'TOKEN_ENLACE',     // v1.8.2: token del enlace de la página (por registro)
  'SUBIDO_POR'];      // v1.8.2: inspector activo del teléfono que adjuntó las fotos
var TG = {
  CHAT_LIB_DEF: '-1003286835867',      // Calidad Comesa 2026 (supergrupo)
  CHAT_OBS_DEF: '-5411486368',         // EVIDENCIAS DE OBSERVACIONES – COMESA
  MAX_FOTOS: 5, MAX_BYTES: 4 * 1024 * 1024, INTENTOS: 3, ESPERA_MS: 1500,
  EN_PROCESO_MS: 5 * 60 * 1000, CACHE_MINI_S: 6 * 3600
};
var TIPOS_EVID = { LIBERACION: 'TG_CHAT_LIBERACIONES', OBSERVACION: 'TG_CHAT_OBSERVACIONES' };
var SERVICIO_WEB_SAL = 'COMESA-EVIDENCIAS-WEB-v1';

function obsSinEnlace_(s) {
  return String(s == null ? '' : s).replace(EVID_LINEA_RE, '').replace(/\s+$/, '');
}
function tieneLineaEnlace_(s) { return EVID_LINEA_RE.test(String(s == null ? '' : s)); }
/** v1.8.2 · Formato de la celda con enlace: texto original + «📷 Foto» azul subrayado; centrado vertical, a la izquierda. */
function aplicarEnlaceCelda_(rg, texto, urls, nums) {
  // v1.8.4 · Sin URLs (todas las fotos eliminadas en Telegram): queda solo la observación original, sin «📷 Foto».
  rg.setRichTextValue(urls && urls.length ? obsConEnlace_(texto, urls, nums) : SpreadsheetApp.newRichTextValue().setText(obsSinEnlace_(texto)).build());
  rg.setVerticalAlignment('middle');
  rg.setHorizontalAlignment('left');
}
/**
 * v1.8.2 · Enlace de CAPACIDAD: la URL lleva un token aleatorio de 256 bits propio de UN registro (no su ID, no su
 * fila, nada derivado de credenciales). Quien no tiene el enlace no puede adivinarlo; cambiar la URL no lleva a otro
 * registro. La página no pide iniciar sesión: el enlace ES la autorización.
 */
function enlaceRegistro_(url, token, foto) { return url + (url.indexOf('?') >= 0 ? '&' : '?') + 't=' + token + (foto ? '&f=' + foto : ''); }
/** Enlaces del registro: uno por foto de OBSERVACIÓN (en el orden de la página), o uno solo si hay una foto. */
/** v1.8.4 · Foto que lleva enlace en la columna U: toda foto de OBSERVACIÓN y las de LIBERACIÓN subidas con el interruptor
 *  «Adjuntar enlace fotográfico al Excel al liberar» activado (ENLACE_EXCEL ≠ NO_APLICA). */
function fotoEnlazable_(f) { return f.TIPO === 'OBSERVACION' || (f.TIPO === 'LIBERACION' && !!f.ENLACE_EXCEL && f.ENLACE_EXCEL !== 'NO_APLICA'); }
/** Mismo orden que la página de evidencias (observaciones primero, luego por fecha y orden): «📷 Foto k» abre la foto k. */
function ordenFotosPagina_(a, c) {
  return a.TIPO === c.TIPO ? (a.FECHA === c.FECHA ? Number(a.ORDEN) - Number(c.ORDEN) : (a.FECHA < c.FECHA ? -1 : 1)) : (a.TIPO === 'OBSERVACION' ? -1 : 1);
}
function enlacesRegistro_(url, recId) {
  var token = tokenDeRegistro_(recId);
  var todas = leerFotos_().filas.filter(function (f) { return f.ID_REGISTRO === String(recId); }).sort(ordenFotosPagina_);
  // v1.8.4 · Solo fotos DISPONIBLES: las eliminadas en Telegram no se enlazan (la numeración sigue la de la página).
  var pos = [], hubo = false;
  todas.forEach(function (f, i) { if (fotoEnlazable_(f)) { hubo = true; if (f.ESTADO === 'DISPONIBLE' || !f.ESTADO) pos.push(i + 1); } });
  if (!token || !hubo) return null;
  var urls = [];
  if (pos.length === 1 && pos[0] === 1) urls.push(enlaceRegistro_(url, token));   // una sola foto enlazada y es la 1.ª: enlace simple
  else pos.forEach(function (k) { urls.push(enlaceRegistro_(url, token, k)); });
  return { token: token, urls: urls, nums: pos,
    obs: todas.some(function (f) { return f.TIPO === 'OBSERVACION'; }), lib: todas.some(function (f) { return f.TIPO === 'LIBERACION' && fotoEnlazable_(f); }) };
}
var TOKEN_ENLACE_RE = /^[0-9a-f]{64}$/;
function nuevoTokenEnlace_() {
  // Dos UUID v4 (generador aleatorio seguro de Apps Script) + resumen SHA-256 → 64 hex, imposible de predecir.
  var bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, Utilities.getUuid() + Utilities.getUuid() + Date.now(), Utilities.Charset.UTF_8);
  return bytes.map(function (b) { return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
}
/** Token ya asignado al registro (todas sus fotos comparten uno) o '' si aún no tiene. */
function tokenDeRegistro_(recId) {
  var f = leerFotos_().filas.filter(function (x) { return x.ID_REGISTRO === String(recId) && TOKEN_ENLACE_RE.test(x.TOKEN_ENLACE); })[0];
  return f ? f.TOKEN_ENLACE : '';
}
/** Texto original + línea «📷 Foto» (1 foto) o «📷 Foto 1  📷 Foto 2 …» (varias), cada una con su enlace, azul y subrayada. */
function textoEnlaces_(texto, n, nums) {
  var base = obsSinEnlace_(texto), partes = [];
  // v1.8.4: el número es la posición de la foto en la página («📷 Foto 3» abre la 3.ª aunque la 2.ª se haya eliminado).
  for (var k = 1; k <= n; k++) {
    var num = nums && nums[k - 1] ? nums[k - 1] : k;
    partes.push(n === 1 && num === 1 ? EVID_TEXTO : EVID_TEXTO + ' ' + num);
  }
  // v1.8.4: el enlace va en la MISMA línea que la observación (antes en una línea nueva, que quedaba oculta o desplazada
  // hacia abajo en filas de altura fija). La observación original se conserva tal cual.
  return { base: base, partes: partes, full: (base ? base + '  ' : '') + partes.join('  ') };
}
function obsConEnlace_(texto, urls, nums) {
  urls = Array.isArray(urls) ? urls : [urls];
  var t = textoEnlaces_(texto, urls.length, nums), pos = t.full.length - t.partes.join('  ').length;
  var estilo = SpreadsheetApp.newTextStyle().setForegroundColor('#1155CC').setUnderline(true).build();
  var b = SpreadsheetApp.newRichTextValue().setText(t.full);
  t.partes.forEach(function (p, k) { b = b.setLinkUrl(pos, pos + p.length, urls[k]).setTextStyle(pos, pos + p.length, estilo); pos += p.length + 2; });
  return b.build();
}
/** v1.8.2 · Ubicación a mostrar: UBICACIÓN; si está vacía, PROCESO; si ambos están vacíos, NO ESPECIFICADO. */
/**
 * v1.8.2 · Ubicación a mostrar, en este orden: UBICACIÓN; si está vacía, ÁREA (columna ÁREA si existe; si no, el área
 * que la app deduce de PROCESO con el catálogo v1.7, p. ej. «Acabados» → «Acabados Fundición»); si tampoco hay área,
 * PROCESO tal cual; si los tres están vacíos, NO ESPECIFICADO. Nunca «—» ni vacío.
 */
function ubicacionEfectiva_(ubicacion, proceso, areaColumna) {
  var u = String(ubicacion == null ? '' : ubicacion).trim(), p = String(proceso == null ? '' : proceso).trim();
  var a = String(areaColumna == null ? '' : areaColumna).trim() || areaDeProceso_(p);
  return u || a || p || 'NO ESPECIFICADO';
}
/** Catálogo de áreas de la app (procesos.dart, v1.7): mismo criterio de coincidencia exacta normalizada. */
var CATALOGO_AREAS = { 'ACABADOS': 'Acabados Fundición', 'ACABADO': 'Acabados Fundición', 'ACABADOS FUNDICION': 'Acabados Fundición',
  'ACABADO FUNDICION': 'Acabados Fundición', 'MODELERIA': 'Modelería', 'MONTAJE': 'Montaje', 'MAESTRANZA': 'Maestranza',
  'MESTRANZA': 'Maestranza', 'TORNERIA': 'Tornería', 'MECANIZADO': 'Mecanizado', 'TERCEROS': 'Terceros', 'ALMACEN': 'Almacén' };
function areaDeProceso_(proceso) {
  var t = String(proceso == null ? '' : proceso), i = t.indexOf(':');
  var n = norm_(i >= 0 ? t.slice(0, i) : t);
  if (CATALOGO_AREAS[n]) return CATALOGO_AREAS[n];
  return n.indexOf('TERCEROS ') === 0 ? 'Terceros' : '';
}
/** v1.8.2 · Quién adjuntó las fotos: solo un inspector de la lista configurada; si no, «No identificado» (nunca se inventa). */
function subidoPorValido_(nombre) {
  var n = String(nombre == null ? '' : nombre).trim();
  return n && splitList_(getConfig_().INSPECTORES).indexOf(n) >= 0 ? n : 'No identificado';
}
/**
 * v1.8.2 · Leyendas de Telegram. La primera línea de la liberación conserva el formato exacto «COD x OT: y N UND».
 * Los responsables salen del registro (HISTORIAL: LIBERADO POR) y del inspector activo del teléfono que subió las fotos.
 */
function textoTelegram_(tipo, op, datos, subidoPor) {
  var inspector = op.inspector || 'No identificado';
  if (tipo === 'LIBERACION') {
    return 'COD ' + op.codigo + ' OT: ' + op.ot + ' ' + fmtCant_(op.lib) + ' UND' +
      '\nLiberado por: ' + inspector + '\nFotos adjuntadas por: ' + subidoPor;
  }
  var cab = 'OBSERVACIÓN DE CALIDAD' +
    '\nCOD: ' + op.codigo +
    '\nOT: ' + op.ot +
    '\nUBICACIÓN: ' + ubicacionEfectiva_(datos.ubicacion, datos.proceso, datos.area) +
    '\nPROCESO: ' + (String(datos.proceso || '').trim() || 'NO ESPECIFICADO') +
    '\nDETALLE: ';
  var pie = '\nInspector responsable: ' + inspector + '\nFotos adjuntadas por: ' + subidoPor;
  // Texto EXACTO registrado en el APK (sin recortes); solo si superara el límite de Telegram (1 024) se acorta con «…».
  var det = String(op.observacion || '').replace(/^\s+|\s+$/g, '') || '(sin descripción)';
  var cupo = 1024 - cab.length - pie.length;
  if (det.length > cupo) det = det.slice(0, Math.max(0, cupo - 1)) + '…';
  return cab + det + pie;
}

function fmtCant_(n) { n = Number(n); return Math.round(n) === n ? String(n) : String(n).replace('.', ','); }

/* ----------------------------- Telegram ----------------------------- */

function tgToken_() {
  var t = prop_('TELEGRAM_BOT_TOKEN');
  if (!t) throw qcErr_('TELEGRAM_NO_CONFIGURADO', 'Falta TELEGRAM_BOT_TOKEN en las Propiedades del script del backend. Las fotografías quedan en cola en el teléfono.');
  return t;
}
function tgChat_(tipo) {
  var lib = prop_('TG_CHAT_LIBERACIONES') || TG.CHAT_LIB_DEF, obs = prop_('TG_CHAT_OBSERVACIONES') || TG.CHAT_OBS_DEF;
  if (lib === obs) throw qcErr_('TELEGRAM_CONFIG', 'TG_CHAT_LIBERACIONES y TG_CHAT_OBSERVACIONES no pueden ser el mismo chat.');
  return tipo === 'LIBERACION' ? lib : obs;
}
function tgSanear_(texto) {
  var s = String(texto == null ? '' : texto), t = prop_('TELEGRAM_BOT_TOKEN');
  return t ? s.split(t).join('<TOKEN>') : s;
}

/**
 * Llama a la Bot API. 429 → respeta retry_after; 5xx o red → retroceso exponencial; 4xx → sin reintento.
 * Si el grupo fue convertido en supergrupo (migrate_to_chat_id), actualiza la propiedad del tipo y reintenta una vez.
 */
function tgLlamar_(metodo, payload, tipo) {
  var url = 'https://api.telegram.org/bot' + tgToken_() + '/' + metodo, ultimo = null, migrado = false;
  for (var intento = 1; intento <= TG.INTENTOS; intento++) {
    var codigo, cuerpo;
    try {
      var resp = UrlFetchApp.fetch(url, { method: 'post', payload: payload, muteHttpExceptions: true });
      codigo = resp.getResponseCode();
      cuerpo = JSON.parse(resp.getContentText() || '{}');
    } catch (e) {
      ultimo = { ok: false, error_code: 0, description: 'Error de red: ' + tgSanear_(e && e.message || e) };
      if (intento < TG.INTENTOS) { Utilities.sleep(TG.ESPERA_MS * Math.pow(2, intento - 1)); continue; }
      break;
    }
    if (cuerpo.ok) { cuerpo.intentos = intento; cuerpo.chatUsado = payload.chat_id; return cuerpo; }
    ultimo = { ok: false, error_code: cuerpo.error_code || codigo, description: tgSanear_(cuerpo.description), parameters: cuerpo.parameters || null };
    var nuevo = cuerpo.parameters && cuerpo.parameters.migrate_to_chat_id;
    if (nuevo && tipo && !migrado) {
      migrado = true;
      setProp_(TIPOS_EVID[tipo], String(nuevo));
      logAux_('TELEGRAM_MIGRADO', 'El grupo de ' + tipo + ' pasó a supergrupo: ' + payload.chat_id + ' → ' + nuevo + ' (propiedad ' + TIPOS_EVID[tipo] + ' actualizada)');
      payload.chat_id = String(nuevo); intento--; continue;
    }
    if (!(codigo === 429 || codigo >= 500) || intento === TG.INTENTOS) break;
    var espera = cuerpo.parameters && cuerpo.parameters.retry_after ? cuerpo.parameters.retry_after * 1000 + 250 : TG.ESPERA_MS * Math.pow(2, intento - 1);
    Utilities.sleep(Math.min(espera, 30000));
  }
  return ultimo;
}

function tgTamanos_(msg) {
  var ps = (msg && msg.photo) || [];
  if (!ps.length) return null;
  var grande = ps[ps.length - 1], mini = ps[0];
  for (var i = 0; i < ps.length; i++) if (Math.max(ps[i].width || 0, ps[i].height || 0) >= 300) { mini = ps[i]; break; }
  return { file_id: grande.file_id, mini: mini.file_id };
}

/** Envía 1–5 fotos en UN mensaje (foto o álbum) con el texto como leyenda. Lanza error si Telegram lo rechaza. */
function tgEnviarFotos_(tipo, blobs, texto) {
  var chat = tgChat_(tipo), r;
  if (blobs.length === 1) {
    r = tgLlamar_('sendPhoto', { chat_id: chat, photo: blobs[0], caption: texto }, tipo);
  } else {
    var media = blobs.map(function (b, i) {
      var m = { type: 'photo', media: 'attach://f' + i };
      if (i === 0) m.caption = texto;
      return m;
    });
    var payload = { chat_id: chat, media: JSON.stringify(media) };
    blobs.forEach(function (b, i) { payload['f' + i] = b; });
    r = tgLlamar_('sendMediaGroup', payload, tipo);
  }
  if (!r || !r.ok) throw qcErr_('TELEGRAM_ERROR', 'Telegram no aceptó las fotografías (' + (r ? r.error_code + ' ' + r.description : 'sin respuesta') + '). Quedan en cola para reintentar.');
  var msgs = Array.isArray(r.result) ? r.result : [r.result];
  return {
    chat: String(r.chatUsado || chat), intentos: r.intentos,
    mensajes: msgs.map(function (m) { var t = tgTamanos_(m) || {}; return { message_id: m.message_id, file_id: t.file_id || '', mini: t.mini || '' }; })
  };
}

/** Descarga un archivo por file_id (getFile + descarga). El token nunca sale del backend. */
function tgDescargar_(fileId) {
  var g = tgLlamar_('getFile', { file_id: fileId });
  if (!g || !g.ok) return { ok: false, codigo: g ? g.error_code : 0, detalle: g ? g.description : '' };
  var resp = UrlFetchApp.fetch('https://api.telegram.org/file/bot' + tgToken_() + '/' + g.result.file_path, { muteHttpExceptions: true });
  if (resp.getResponseCode() !== 200) return { ok: false, codigo: resp.getResponseCode(), detalle: 'descarga fallida' };
  return { ok: true, bytes: resp.getBlob().getBytes() };
}

function diagnosticoTelegram_(probar) {
  var out = { configurado: !!prop_('TELEGRAM_BOT_TOKEN'),
    chatLiberaciones: prop_('TG_CHAT_LIBERACIONES') || TG.CHAT_LIB_DEF, chatObservaciones: prop_('TG_CHAT_OBSERVACIONES') || TG.CHAT_OBS_DEF,
    paginaEvidencias: !!prop_('EVIDENCIAS_URL') };
  if (!probar || !out.configurado) return out;
  var me = tgLlamar_('getMe', {});
  out.bot = me && me.ok ? '@' + me.result.username : 'ERROR ' + (me ? me.error_code + ' ' + me.description : '');
  ['LIBERACION', 'OBSERVACION'].forEach(function (t) {
    var c = tgLlamar_('getChat', { chat_id: tgChat_(t) }, t);
    out[t === 'LIBERACION' ? 'grupoLiberaciones' : 'grupoObservaciones'] = c && c.ok ? c.result.type + ' · ' + c.result.title + ' · ' + c.chatUsado :
      'ERROR ' + (c ? c.error_code + ' ' + c.description : '');
  });
  return out;
}

/* ----------------------------- Índice FOTOS ----------------------------- */

function leerFotos_() {
  var sh = auxSheet_('FOTOS'), n = sh.getLastRow() - 1;
  if (n <= 0) return { sh: sh, filas: [] };
  var vals = sh.getRange(2, 1, n, FOTOS_COLS.length).getDisplayValues();
  return { sh: sh, filas: vals.map(function (r, i) { var o = { _n: i + 2 }; FOTOS_COLS.forEach(function (k, j) { o[k] = String(r[j] == null ? '' : r[j]); }); return o; }) };
}
function fotosDeOperacion_(idOp, tipo) {
  return leerFotos_().filas.filter(function (f) { return f.ID_OPERACION === idOp && f.TIPO === tipo; });
}
/** Token del enlace si el registro ya tiene su enlace escrito en la columna OBS; '' si no. */
function registroConEnlace_(recId) {
  var f = leerFotos_().filas.filter(function (x) {
    return x.ID_REGISTRO === String(recId) && x.TIPO === 'OBSERVACION' && x.ENLACE_EXCEL === 'ESCRITO' && TOKEN_ENLACE_RE.test(x.TOKEN_ENLACE);
  })[0];
  return f ? f.TOKEN_ENLACE : '';
}
function guardarFotos_(filas) {
  var sh0 = auxSheet_('FOTOS');
  if (sh0.getLastColumn() < FOTOS_COLS.length) ensureAuxSheets_(aux_());   // v1.8.2: agrega TOKEN_ENLACE a la derecha
  var sh = sh0, n = sh.getLastRow() + 1, rg = sh.getRange(n, 1, filas.length, FOTOS_COLS.length);
  rg.setNumberFormat('@');
  rg.setValues(filas.map(function (r) { return r.map(function (v) { return String(v == null ? '' : v); }); }));
}
function marcarFotos_(pred, col, valor) {
  var L = leerFotos_(), j = FOTOS_COLS.indexOf(col) + 1, n = 0;
  L.filas.forEach(function (f) { if (pred(f)) { L.sh.getRange(f._n, j).setValue(valor); n++; } });
  return n;
}

/** Fila de HISTORIAL de una operación (por su ID). Solo lectura. */
function operacionHistorial_(idOp) {
  var sh = auxSheet_('HISTORIAL'), n = sh.getLastRow() - 1;
  if (n <= 0) return null;
  var iDet = HIST_COLS.indexOf('DETALLE'), det = sh.getRange(2, iDet + 1, n, 1).getValues(), pref = 'Operación ' + idOp;
  for (var i = n - 1; i >= 0; i--) {
    if (String(det[i][0]).indexOf(pref) !== 0) continue;
    var r = sh.getRange(i + 2, 1, 1, HIST_COLS.length).getValues()[0], o = {};
    HIST_COLS.forEach(function (k, j) { o[k] = r[j]; });
    return { n: i + 2, id: String(o.ID), ot: String(o.OT), codigo: String(o.CODIGO), lib: toNum_(o.CANT_LIBERADA) || 0,
      obs: toNum_(o.CANT_OBSERVADA) || 0, observacion: String(o.OBSERVACION || ''), inspector: String(o.INSPECTOR || ''),
      resultado: String(o.RESULTADO || ''), fecha: String(o.FECHA || ''), hora: String(o.HORA || '') };
  }
  return null;
}

/** Datos ACTUALES del registro en el Excel (ubicación, proceso, observación…), localizado por su ID interno. */
function datosRegistro_(recId) {
  var dir = filaDirectaRegistro_(recId);   // v1.8.4: una fila en vez de todo el Excel (más rápido al subir fotos)
  if (!dir) return null;
  var rec = dir.rec, ctx, row;
  if (dir.row) { ctx = dir.ctx; row = dir.row; }
  else {
    ctx = loadSource_({ soloMostrados: true });
    var cands = ctx.rows.filter(function (r) { return r.huella === rec.HUELLA; });
    row = cands.length === 1 ? cands[0] : cands.filter(function (r) { return r.fila === Number(rec.FILA); })[0];
  }
  if (!row) return { activo: false };
  var F = ctx.fields, v = function (f) { return F[f] == null ? '' : String(row.display[F[f]] == null ? '' : row.display[F[f]]).trim(); };
  return { activo: rec.ESTADO_REG === 'ACTIVO', fila: row.fila, codigo: v('CODIGO'), ot: v('OT'), proceso: v('PROCESO'),
    ubicacion: v('UBICACION'), area: v('AREA'), observacion: v('OBS'), estado: v('ESTADO'), fechaLib: v('FECHA_LIB'), horaLib: v('HORA_LIB'),
    libPor: v('LIB_POR'), descripcion: v('DESCRIPCION'), cantidad: v('CANT'), cantLib: v('CANT_LIB'), cantObs: v('CANT_OBS') };
}

/* ----------------------------- API: subir evidencias ----------------------------- */

/**
 * POST subirEvidencias {idOperacion, id, tipo: LIBERACION|OBSERVACION, fotos: [base64 JPG…]}
 * Solo para una operación que YA quedó registrada en el Excel (HISTORIAL OK). Idempotente: si esa operación y
 * ese tipo ya tienen fotos en el índice, responde «duplicado» sin volver a enviar.
 */
function apiSubirEvidencias_(b) {
  var tipo = String(b.tipo || '').toUpperCase(), idOp = String(b.idOperacion || '');
  if (!TIPOS_EVID[tipo]) throw qcErr_('TIPO_INVALIDO', 'Tipo de evidencia inválido (LIBERACION u OBSERVACION).');
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(idOp)) throw qcErr_('ID_OPERACION_INVALIDO', 'Falta el ID de la operación.');
  var fotos = Array.isArray(b.fotos) ? b.fotos : [];
  if (!fotos.length || fotos.length > TG.MAX_FOTOS) throw qcErr_('FOTOS_INVALIDAS', 'Envíe entre 1 y ' + TG.MAX_FOTOS + ' fotografías.');
  var blobs = fotos.map(function (f, i) {
    var bytes;
    try { bytes = Utilities.base64Decode(String(f)); } catch (e) { throw qcErr_('FOTO_INVALIDA', 'La fotografía ' + (i + 1) + ' no es válida.'); }
    if (bytes.length > TG.MAX_BYTES) throw qcErr_('FOTO_MUY_GRANDE', 'La fotografía ' + (i + 1) + ' supera ' + (TG.MAX_BYTES / 1048576) + ' MB.');
    if (bytes.length < 4 || (bytes[0] & 255) !== 0xFF || (bytes[1] & 255) !== 0xD8) throw qcErr_('FOTO_NO_JPG', 'La fotografía ' + (i + 1) + ' no es JPG.');
    return Utilities.newBlob(bytes, 'image/jpeg', 'evidencia_' + (i + 1) + '.jpg');
  });

  var op = operacionHistorial_(idOp);
  if (!op) throw qcErr_('OPERACION_NO_ENCONTRADA', 'La operación ' + idOp.slice(0, 8) + ' no está en el historial. No se envió ninguna fotografía.');
  if (['OK', 'MODIFICADA_DURANTE_ESCRITURA', 'RECUPERADA'].indexOf(op.resultado) < 0)
    throw qcErr_('OPERACION_NO_CONFIRMADA', 'La operación ' + idOp.slice(0, 8) + ' no quedó registrada correctamente (' + op.resultado + '). No se enviaron fotografías.');
  if (b.id && String(b.id) !== op.id) throw qcErr_('REGISTRO_NO_CORRESPONDE', 'Las fotografías no corresponden a esa solicitud. No se envió nada.');
  if (tipo === 'LIBERACION' && !(op.lib > 0)) throw qcErr_('TIPO_NO_CORRESPONDE', 'La operación no tiene cantidad liberada: las fotos no van al grupo de liberaciones.');
  if (tipo === 'OBSERVACION' && !(op.obs > 0)) throw qcErr_('TIPO_NO_CORRESPONDE', 'La operación no tiene cantidad observada: las fotos no van al grupo de observaciones.');

  // ---- Deduplicación (bloqueo propio: no detiene las liberaciones, que usan el bloqueo del script) ----
  var claveEnv = 'EVID_ENV_' + idOp + '_' + tipo, lock = LockService.getUserLock();
  if (!lock.tryLock(20000)) throw qcErr_('OCUPADO', 'El servidor está ocupado, se reintentará.');
  var pendienteIndice = null;
  try {
    var previas = fotosDeOperacion_(idOp, tipo);
    if (previas.length) return respuestaEvidencia_(tipo, previas, true);
    var marca = String(prop_(claveEnv) || '');
    if (marca.indexOf('ENVIADO|') === 0) pendienteIndice = JSON.parse(marca.slice(8));
    else if (marca && Date.now() - Number(marca) < TG.EN_PROCESO_MS)
      throw qcErr_('EVIDENCIA_EN_PROCESO', 'Las fotografías de esta operación se están enviando. Se reintentará en unos minutos.');
    else setProp_(claveEnv, String(Date.now()));
  } finally { lock.releaseLock(); }

  var filas = pendienteIndice;
  if (!filas) {
    try { tgToken_(); } catch (et) { deleteProp_(claveEnv); throw et; }
    var datos = null;
    try { datos = datosRegistro_(op.id); } catch (ed) { logAux_('ERROR', 'Evidencia ' + idOp.slice(0, 8) + ': no se pudieron leer los datos actuales: ' + ed); }
    datos = datos || {};
    var ubic = ubicacionEfectiva_(datos.ubicacion, datos.proceso, datos.area), subidoPor = subidoPorValido_(b.subidoPor);
    var texto = textoTelegram_(tipo, op, datos, subidoPor);
    var env;
    try { env = tgEnviarFotos_(tipo, blobs, texto); }
    catch (e) { deleteProp_(claveEnv); logAux_('EVIDENCIA_ERROR', tipo + ' · operación ' + idOp.slice(0, 8) + ' · ' + tgSanear_(e.message)); throw e; }
    var ahora = nowIso_(), token = tokenDeRegistro_(op.id) || nuevoTokenEnlace_();
    // v1.8.4 · Interruptor de Ajustes «Adjuntar enlace fotográfico al Excel al liberar» (lo envía la app con cada lote).
    var enlaceLib = tipo === 'LIBERACION' && (b.enlaceExcel === true || b.enlaceExcel === 'true');
    filas = env.mensajes.map(function (m, i) {
      return [Utilities.getUuid(), op.id, idOp, tipo, op.codigo, op.ot, ubic, datos.proceso || '', tipo === 'OBSERVACION' ? op.observacion : '',
        ahora, op.inspector, env.chat, m.message_id, m.file_id, m.mini, i + 1, 'DISPONIBLE', tipo === 'OBSERVACION' || enlaceLib ? 'PENDIENTE' : 'NO_APLICA',
        'Telegram: ' + env.mensajes.length + ' foto(s), ' + env.intentos + ' intento(s)', token, subidoPor];
    });
    // Enviadas: si el índice fallara, un reintento escribe el índice con estos datos y NO vuelve a enviar.
    setProp_(claveEnv, 'ENVIADO|' + JSON.stringify(filas));
  }
  try { guardarFotos_(filas); }
  catch (ei) {
    logAux_('ERROR', 'Fotos enviadas a Telegram pero no se pudo escribir el índice FOTOS (operación ' + idOp + '): ' + ei);
    throw qcErr_('INDICE_NO_GUARDADO', 'Las fotografías llegaron a Telegram, pero el índice no se guardó. Se reintentará sin volver a enviarlas.');
  }
  deleteProp_(claveEnv);
  logAux_('EVIDENCIA_ENVIADA', tipo + ' · COD ' + op.codigo + ' · OT ' + op.ot + ' · ' + filas.length + ' foto(s) · chat ' + filas[0][11] +
    ' · operación ' + idOp.slice(0, 8));
  var out = respuestaEvidencia_(tipo, fotosDeOperacion_(idOp, tipo), false);
  if (tipo === 'OBSERVACION' || (filas[0] && (filas[0][17] || filas[0].ENLACE_EXCEL) === 'PENDIENTE')) {
    try { out.enlaceExcel = escribirEnlaceEvidencia_(op.id); }
    catch (el) { out.enlaceExcel = 'PENDIENTE'; logAux_('ERROR', 'Enlace de evidencia (se reintentará): ' + String(el && el.message || el)); }
  }
  return out;
}

function respuestaEvidencia_(tipo, filas, duplicado) {
  return { ok: true, duplicado: duplicado, tipo: tipo, enviadas: filas.length, chatId: filas.length ? filas[0].CHAT_ID || filas[0][11] : '',
    mensajes: filas.map(function (f) { return Number(f.MESSAGE_ID || f[12]); }),
    enlaceExcel: (filas[0] && (filas[0].ENLACE_EXCEL || filas[0][17])) || (tipo === 'OBSERVACION' ? 'PENDIENTE' : 'NO_APLICA') };
}

/* ----------------------------- Hipervínculo en la columna OBSERVACIÓN ----------------------------- */

/**
 * Añade debajo de la observación original «📷 VER EVIDENCIA FOTOGRÁFICA» enlazado a la página de evidencias del
 * registro (por su ID interno, no por código ni fila). Solo escribe la celda OBS (lista blanca), conserva el texto
 * original y no toca ninguna otra columna. Si la página aún no está publicada, queda PENDIENTE.
 */
function escribirEnlaceEvidencia_(recId) {
  var url = prop_('EVIDENCIAS_URL');
  if (!url) return 'PENDIENTE';
  var esDelRegistro = function (f) { return f.ID_REGISTRO === String(recId) && fotoEnlazable_(f); };
  return withLock_(function () {
    // v1.8.4 · Atajo: se lee SOLO la fila guardada del registro (antes, todo el Excel). Si la fila no coincide
    // (PCP ordenó o movió filas), se usa la búsqueda completa de siempre.
    var dir = filaDirectaRegistro_(recId), ctx, row, F;
    if (dir && dir.rec && dir.rec.ESTADO_REG !== 'ACTIVO') { marcarFotos_(esDelRegistro, 'ENLACE_EXCEL', 'REGISTRO_NO_ENCONTRADO'); return 'REGISTRO_NO_ENCONTRADO'; }
    if (dir && dir.row) { ctx = dir.ctx; row = dir.row; }
    else {
      ctx = loadSource_();
      var reg = syncRegistry_(ctx), rec = reg.byId[recId];
      if (!rec || rec.ESTADO_REG !== 'ACTIVO') { marcarFotos_(esDelRegistro, 'ENLACE_EXCEL', 'REGISTRO_NO_ENCONTRADO'); return 'REGISTRO_NO_ENCONTRADO'; }
      var cands = ctx.rows.filter(function (r) { return r.huella === rec.HUELLA; });
      row = cands.length === 1 ? cands[0] : (rec._match === 'HUELLA_FILA' ? reg.rowByFila[rec.FILA] : null);
      if (!row || row.huella !== rec.HUELLA) return 'PENDIENTE';                 // ambiguo: se reintenta más tarde
    }
    F = ctx.fields;
    if (F.OBS == null) return 'PENDIENTE';
    var hdr = norm_(ctx.sheet.getRange(ctx.headerRow, F.OBS + 1).getDisplayValue());
    if (FIELD_ALIASES.OBS.indexOf(hdr) < 0) return 'PENDIENTE';
    var rg = ctx.sheet.getRange(row.fila, F.OBS + 1);
    if (rg.getFormula()) { marcarFotos_(esDelRegistro, 'ENLACE_EXCEL', 'CELDA_CON_FORMULA'); return 'CELDA_CON_FORMULA'; }
    var enl = enlacesRegistro_(url, recId);
    if (!enl) return 'PENDIENTE';
    var rt = rg.getRichTextValue(), texto = rt ? rt.getText() : rg.getDisplayValue();
    // v1.8.3/1.8.4: no se escribe el enlace si la fila ya no tiene lo que lo justifica: observación vigente (texto u
    // CANT_OBS > 0) para fotos de observación, o CANT_LIB > 0 para fotos de liberación. La celda queda intacta.
    var num = function (f) { var t = F[f] == null ? '' : String(row.display[F[f]] == null ? '' : row.display[F[f]]).trim(); return t ? toNum_(t) : 0; };
    var obsVigente = !!obsSinEnlace_(texto) || num('CANT_OBS') > 0, libVigente = num('CANT_LIB') > 0;
    if (!((enl.obs && obsVigente) || (enl.lib && libVigente))) {
      marcarFotos_(esDelRegistro, 'ENLACE_EXCEL', 'OMITIDO');
      logAux_('ENLACE_OMITIDO', 'Fila ' + row.fila + ' sin observación ni liberación vigente · registro ' + recId + ' · no se escribe el enlace');
      return 'OMITIDO';
    }
    if (!enl.urls.length) {
      // v1.8.4 · Todas las fotos enlazadas fueron eliminadas en Telegram: se quita SOLO la línea «📷 Foto», la
      // observación original queda intacta (mismo formato de alineación).
      if (tieneLineaEnlace_(texto)) {
        aplicarEnlaceCelda_(rg, texto, []);
        logAux_('ENLACE_RETIRADO', 'Fila ' + row.fila + ' · registro ' + recId + ' · todas sus fotos fueron eliminadas en Telegram');
      }
      marcarFotos_(esDelRegistro, 'ENLACE_EXCEL', 'SIN_FOTOS_DISPONIBLES');
      return 'SIN_FOTOS_DISPONIBLES';
    }
    var esperado = textoEnlaces_(texto, enl.urls.length, enl.nums).full;
    var actuales = rt ? (rt.getRuns() || []).map(function (run) { return run.getLinkUrl(); }).filter(String) : [];
    var yaEsta = texto === esperado && actuales.join('|') === enl.urls.join('|');
    if (!yaEsta) {
      aplicarEnlaceCelda_(rg, texto, enl.urls, enl.nums);
      logAux_('ENLACE_EVIDENCIA', 'Fila ' + row.fila + ' · OT ' + txt_(row.display[F.OT]) + ' · COD ' + txt_(row.display[F.CODIGO]) + ' · registro ' + recId);
    }
    marcarFotos_(esDelRegistro, 'ENLACE_EXCEL', 'ESCRITO');
    return 'ESCRITO';
  });
}

/**
 * v1.8.4 · Lee únicamente la fila guardada de un registro (FILA de REGISTROS) y comprueba su huella.
 * Devuelve { rec, ctx, row } si la fila sigue siendo la del registro; { rec } si no coincide (hay que buscar en todo
 * el Excel); null si el registro no existe. Evita leer las ~5 000 filas en cada subida de fotos.
 */
function filaDirectaRegistro_(recId, conValores) {
  var rec = null, regs = loadRegistry_();
  regs.forEach(function (r) { if (String(r.ID) === String(recId)) rec = r; });
  if (!rec) return null;
  // v1.9.0 · Cuántos registros activos comparten la huella (filas idénticas → la ruta rápida no aplica).
  var mismaHuella = regs.filter(function (r) { return r.ESTADO_REG === 'ACTIVO' && r.HUELLA === rec.HUELLA; }).length;
  var fila = Number(rec.FILA);
  var id = prop_('SHEET_ID') || (modo_() === 'PRODUCCION' ? QC.SHEET_ID_ORIGINAL : QC.SHEET_ID_PRUEBA);
  var ss = SpreadsheetApp.openById(id), found = findSheet_(ss), sh = found.sheet, hd = found.header;
  if (!(fila > hd.row) || fila > sh.getLastRow()) return { rec: rec };
  var lastCol = sh.getLastColumn(), rg = sh.getRange(fila, 1, 1, lastCol);
  var d = rg.getDisplayValues()[0], F = hd.fields, vals = conValores ? rg.getValues()[0] : d;
  if (F.OBS != null && d[F.OBS] && tieneLineaEnlace_(d[F.OBS])) d[F.OBS] = obsSinEnlace_(d[F.OBS]);
  if (fingerprint_(d, F) !== rec.HUELLA) return { rec: rec };
  return { rec: rec, mismaHuella: mismaHuella, ctx: { ss: ss, sheet: sh, sheetName: sh.getName(), headerRow: hd.row, lastRow: sh.getLastRow(), lastCol: lastCol, fields: F,
      headers: hd.headers, warnings: hd.warnings, missingForWrite: QC_REQUIRED_FOR_WRITE.filter(function (f) { return F[f] == null; }), rows: [] },
    row: { fila: fila, display: d, values: vals, huella: rec.HUELLA, ready: hasAll_(d, F, READY_FIELDS),
      clave: normField_(d, F, 'OT') + '|' + normField_(d, F, 'CODIGO') } };
}

/* ----------------------------- API: galería (app) ----------------------------- */

/** evidencias {tipo?, q? (código u OT), desde?, hasta? (AAAA-MM-DD), ubicacion?, pagina?, tam?} → agrupado por operación. */
function apiEvidencias_(p) {
  var tipo = String(p.tipo || '').toUpperCase(), q = norm_(p.q || ''), ub = norm_(p.ubicacion || ''), insp = norm_(p.inspector || '');
  var desde = String(p.desde || ''), hasta = String(p.hasta || '');
  var grupos = {}, orden = [];
  leerFotos_().filas.forEach(function (f) {
    if (tipo && f.TIPO !== tipo) return;
    if (q && norm_(f.CODIGO).indexOf(q) < 0 && norm_(f.OT).indexOf(q) < 0) return;
    if (ub && norm_(f.UBICACION).indexOf(ub) < 0) return;
    // v1.8.4 · Inspector: el responsable del registro o quien adjuntó las fotos.
    if (insp && norm_(f.INSPECTOR).indexOf(insp) < 0 && norm_(f.SUBIDO_POR || '').indexOf(insp) < 0) return;
    var dia = f.FECHA.slice(0, 10);
    if ((desde && dia < desde) || (hasta && dia > hasta)) return;
    var k = f.ID_OPERACION + '|' + f.TIPO;
    if (!grupos[k]) {
      grupos[k] = { idRegistro: f.ID_REGISTRO, idOperacion: f.ID_OPERACION, tipo: f.TIPO, codigo: f.CODIGO, ot: f.OT, ubicacion: f.UBICACION,
        proceso: f.PROCESO, observacion: f.OBSERVACION, fecha: f.FECHA, inspector: f.INSPECTOR, subidoPor: f.SUBIDO_POR || '', fotos: [] };
      orden.push(k);
    }
    grupos[k].fotos.push({ id: f.ID_FOTO, orden: Number(f.ORDEN) || 0, estado: f.ESTADO });
  });
  var items = orden.map(function (k) { var g = grupos[k]; g.fotos.sort(function (a, b) { return a.orden - b.orden; }); return g; })
    .sort(function (a, b) { return a.fecha < b.fecha ? 1 : (a.fecha > b.fecha ? -1 : 0); });
  var tam = Math.min(50, Math.max(1, Number(p.tam) || 20)), pagina = Math.max(1, Number(p.pagina) || 1);
  return { ok: true, total: items.length, pagina: pagina, tam: tam, items: items.slice((pagina - 1) * tam, pagina * tam) };
}

/** fotoEvidencia {idFoto, tam: 'mini'|'grande'} → {b64}. Recupera el archivo desde Telegram en el backend. */
function apiFotoEvidencia_(p) {
  var id = String(p.idFoto || ''), mini = String(p.tam || '') === 'mini';
  var f = leerFotos_().filas.filter(function (x) { return x.ID_FOTO === id; })[0];
  if (!f || (p.idRegistro && f.ID_REGISTRO !== String(p.idRegistro))) throw qcErr_('FOTO_NO_ENCONTRADA', 'Fotografía no encontrada.');
  // v1.8.4 · Una foto marcada ELIMINADA / NO_DISPONIBLE no se vuelve a pedir a Telegram ni se sirve desde la caché.
  if (f.ESTADO === 'ELIMINADA') throw qcErr_('FOTO_ELIMINADA', 'Esta fotografía fue eliminada del grupo de Telegram.');
  if (f.ESTADO === 'NO_DISPONIBLE') throw qcErr_('FOTO_NO_DISPONIBLE', 'La fotografía ya no se puede recuperar desde Telegram.');
  // Comprobación al consultar (como máximo una vez cada VERIF_FOTO_S por foto): Telegram no avisa al bot de los borrados.
  if (verificarFotoSiToca_(f) === 'ELIMINADA') throw qcErr_('FOTO_ELIMINADA', 'Esta fotografía fue eliminada del grupo de Telegram.');
  var ck = 'FOTO_' + (mini ? 'M_' : 'G_') + id, cache = null;
  try { cache = CacheService.getScriptCache().get(ck); } catch (e) { /* opcional */ }
  if (cache) return { ok: true, idFoto: id, mime: 'image/jpeg', b64: cache, cache: true };
  var d = tgDescargar_(mini ? (f.FILE_ID_MINI || f.FILE_ID) : f.FILE_ID);
  if (!d.ok) {
    if (d.codigo === 400 || d.codigo === 404) marcarFotoNoDisponible_(f, 'NO_DISPONIBLE', 'getFile/descarga ' + d.codigo);
    throw qcErr_('FOTO_NO_DISPONIBLE', 'La fotografía no está disponible en Telegram (' + d.codigo + ').');
  }
  var b64 = Utilities.base64Encode(d.bytes);
  if (b64.length < 95000) { try { CacheService.getScriptCache().put(ck, b64, TG.CACHE_MINI_S); } catch (e2) { /* opcional */ } }
  return { ok: true, idFoto: id, mime: 'image/jpeg', b64: b64, bytes: d.bytes.length };
}

/* ----------------------------- v1.8.4 · Fotografías eliminadas en Telegram ----------------------------- */
/*
 * La Bot API NO notifica al bot cuando un administrador borra un mensaje de un grupo (solo existe
 * «deleted_business_messages» para cuentas de empresa conectadas). Por eso la sincronización NO es instantánea:
 *   · al consultar una foto (app o página web) se comprueba si su mensaje sigue existiendo (máx. 1 vez cada 15 min);
 *   · una revisión periódica comprueba un lote de fotos cada hora, en rotación.
 * Comprobación sin efectos visibles: editMessageReplyMarkup sin teclado sobre el mensaje del propio bot. Si el mensaje
 * existe, Telegram responde «message is not modified» (o lo acepta sin cambios); si fue borrado, responde
 * «message to edit not found». SOLO esa respuesta marca ELIMINADA; cualquier otra deja el estado como estaba.
 * Nunca se borran filas del índice FOTOS ni registros del Excel; las demás fotos del registro no cambian.
 */
var VERIF_FOTO_S = 900, VERIF_LOTE = 20, VERIF_CADA_MS = 3600000;
var TG_MSG_BORRADO_RE = /message to edit not found|MESSAGE_ID_INVALID|message not found/i;

/** 'DISPONIBLE' | 'ELIMINADA' | 'DESCONOCIDO' (sin conclusión: no se cambia nada). */
function comprobarMensajeFoto_(f) {
  if (!f.CHAT_ID || !f.MESSAGE_ID || !prop_('TELEGRAM_BOT_TOKEN')) return 'DESCONOCIDO';
  var r = tgLlamar_('editMessageReplyMarkup', { chat_id: String(f.CHAT_ID), message_id: String(f.MESSAGE_ID) });
  if (!r) return 'DESCONOCIDO';
  if (r.ok) return 'DISPONIBLE';
  if (r.parameters && r.parameters.migrate_to_chat_id) return 'DESCONOCIDO';     // grupo migrado: no se concluye
  var desc = String(r.description || '');
  if (r.error_code === 400 && TG_MSG_BORRADO_RE.test(desc)) return 'ELIMINADA';
  if (r.error_code === 400 && /not modified|can't be edited|there is no reply markup/i.test(desc)) return 'DISPONIBLE';
  return 'DESCONOCIDO';
}

/** Comprueba la foto si no se comprobó en los últimos VERIF_FOTO_S segundos. Marca ELIMINADA si corresponde. */
function verificarFotoSiToca_(f) {
  var k = 'VERIF_' + f.ID_FOTO, c = null;
  try { c = CacheService.getScriptCache(); if (c.get(k)) return 'DISPONIBLE'; } catch (e) { c = null; }
  var res = comprobarMensajeFoto_(f);
  if (res === 'ELIMINADA') marcarFotoNoDisponible_(f, 'ELIMINADA', 'mensaje ' + f.MESSAGE_ID + ' borrado del grupo');
  else if (res === 'DISPONIBLE' && c) { try { c.put(k, '1', VERIF_FOTO_S); } catch (e2) { /* opcional */ } }
  return res;
}

/**
 * Marca UNA foto como ELIMINADA o NO_DISPONIBLE (solo su fila del índice), borra su copia en caché y, si tenía enlace
 * en la columna U, pide reescribir el enlace del registro sin esa foto (las demás fotos se conservan).
 */
function marcarFotoNoDisponible_(f, estado, motivo) {
  if (f.ESTADO === estado) return;
  marcarFotos_(function (x) { return x.ID_FOTO === f.ID_FOTO; }, 'ESTADO', estado);
  try { CacheService.getScriptCache().removeAll(['FOTO_M_' + f.ID_FOTO, 'FOTO_G_' + f.ID_FOTO, 'VERIF_' + f.ID_FOTO]); } catch (e) { /* opcional */ }
  if (fotoEnlazable_(f) && f.ENLACE_EXCEL === 'ESCRITO')
    marcarFotos_(function (x) { return x.ID_REGISTRO === f.ID_REGISTRO && fotoEnlazable_(x) && x.ENLACE_EXCEL === 'ESCRITO'; }, 'ENLACE_EXCEL', 'PENDIENTE');
  logAux_('EVIDENCIA_' + estado, f.TIPO + ' · COD ' + f.CODIGO + ' · OT ' + f.OT + ' · foto ' + f.ORDEN + ' · ' + motivo + ' · registro ' + f.ID_REGISTRO);
}

/** Revisión periódica: hasta VERIF_LOTE fotos DISPONIBLES por hora, en rotación (cursor en Propiedades). */
function revisarFotosEliminadas_() {
  var ult = Number(prop_('EVID_VERIF_ULT') || 0);
  if (Date.now() - ult < VERIF_CADA_MS) return null;
  setProp_('EVID_VERIF_ULT', String(Date.now()));
  var disp = leerFotos_().filas.filter(function (f) { return f.ESTADO === 'DISPONIBLE'; });
  if (!disp.length) return { revisadas: 0, eliminadas: 0 };
  var cursor = Number(prop_('EVID_VERIF_CURSOR') || 0) % disp.length, n = 0, elim = 0;
  for (var i = 0; i < Math.min(VERIF_LOTE, disp.length); i++) {
    var f = disp[(cursor + i) % disp.length], r = comprobarMensajeFoto_(f);
    n++;
    if (r === 'ELIMINADA') { marcarFotoNoDisponible_(f, 'ELIMINADA', 'revisión periódica'); elim++; }
  }
  setProp_('EVID_VERIF_CURSOR', String((cursor + n) % disp.length));
  if (elim) logAux_('REVISION_EVIDENCIAS', n + ' foto(s) revisada(s); ' + elim + ' eliminada(s) en Telegram');
  return { revisadas: n, eliminadas: elim };
}

/* ----------------------------- Servicio de la página web de evidencias ----------------------------- */

/** Clave de servicio de la página (HMAC-SHA256 de una sal con APP_KEY): no revela APP_KEY y no sirve para escribir. */
function claveServicioWeb_() {
  var k = prop_('APP_KEY');
  if (!k) throw qcErr_('NO_INSTALADO', 'Backend no instalado.');
  return Utilities.computeHmacSha256Signature(SERVICIO_WEB_SAL, k).map(function (b) { return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
}

/** v1.8.2 · Intentos con enlaces inválidos: se registran en LOG de forma resumida (1.º, 10.º, 100.º… por hora). */
function registrarEnlaceInvalido_(t) {
  try {
    var c = CacheService.getScriptCache(), k = 'ENL_INV_' + Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyyMMddHH');
    var n = Number(c.get(k) || 0) + 1;
    c.put(k, String(n), 3700);
    if (n === 1 || n === 10 || n === 100 || n === 1000)
      logAux_('EVIDENCIA_ENLACE_INVALIDO', n + ' intento(s) con enlace no válido en esta hora (último: ' + String(t || '').slice(0, 6) + '…)');
  } catch (e) { /* el registro es opcional */ }
}

/** Fotos del registro al que pertenece un token válido; null si el token no existe o no tiene el formato. */
function fotosDeToken_(t) {
  t = String(t || '');
  if (!TOKEN_ENLACE_RE.test(t)) return null;
  var fotos = leerFotos_().filas.filter(function (f) { return f.TOKEN_ENLACE === t; });
  if (!fotos.length) return null;
  var rec = fotos[0].ID_REGISTRO;
  // Defensa adicional: todas las filas del token deben ser del MISMO registro.
  return fotos.every(function (f) { return f.ID_REGISTRO === rec; }) ? fotos : null;
}

/**
 * Servicio de la página web de evidencias (proyecto aparte). Autenticado con la clave de servicio derivada; el
 * acceso del visitante se decide SOLO por el token del enlace: sin búsquedas, sin listados, sin acceso por ID.
 */
function rutaWebEvidencias_(b) {
  if (String(b.svc || '') !== claveServicioWeb_()) throw qcErr_('CLAVE_INVALIDA', 'Clave de servicio inválida.');
  if (b.action === 'webRegistrarUrl') {
    var url = String(b.url || '');
    if (!/^https:\/\/script\.google\.com\/(a\/macros\/[^\/]+|macros)\/s\/[A-Za-z0-9_-]+\/exec$/.test(url)) throw qcErr_('URL_INVALIDA', 'URL de la página inválida.');
    setProp_('EVIDENCIAS_URL', url);
    logAux_('EVIDENCIAS_URL', 'Página de evidencias publicada: ' + url);
    return { ok: true, url: url };
  }
  if (b.action !== 'webRegistro' && b.action !== 'webFoto') throw qcErr_('ACCION_DESCONOCIDA', 'Acción no soportada.');
  var fotos = fotosDeToken_(b.t);
  if (!fotos) {
    registrarEnlaceInvalido_(b.t);
    throw qcErr_('ENLACE_NO_VALIDO', 'El enlace no es válido. Ábralo nuevamente desde la columna OBSERVACIÓN del Excel PCP.');
  }
  if (b.action === 'webFoto') {
    var idFoto = String(b.idFoto || '');
    if (!fotos.some(function (f) { return f.ID_FOTO === idFoto; })) throw qcErr_('FOTO_NO_ENCONTRADA', 'Fotografía no encontrada.');
    return apiFotoEvidencia_({ idFoto: idFoto, tam: b.tam, idRegistro: fotos[0].ID_REGISTRO });
  }
  fotos.sort(ordenFotosPagina_);
  var datos = datosRegistro_(fotos[0].ID_REGISTRO) || {};
  var f0 = fotos.filter(function (f) { return f.TIPO === 'OBSERVACION'; })[0] || fotos[0];
  // Sin el ID interno del registro ni datos de otros registros: solo lo que se muestra en la página.
  return { ok: true, encontrado: true,
    registro: { codigo: datos.codigo || f0.CODIGO || '', ot: datos.ot || f0.OT || '', proceso: datos.proceso || f0.PROCESO || '',
      ubicacion: datos.fila ? ubicacionEfectiva_(datos.ubicacion, datos.proceso, datos.area) : ubicacionEfectiva_(f0.UBICACION, f0.PROCESO),
      observacion: datos.observacion || f0.OBSERVACION || '', estado: datos.estado || '',
      fecha: f0.FECHA || '', fechaLib: datos.fechaLib || '', horaLib: datos.horaLib || '', inspector: datos.libPor || f0.INSPECTOR || '',
      subidoPor: f0.SUBIDO_POR || '', descripcion: datos.descripcion || '', enExcel: datos.activo === true },
    fotos: fotos.map(function (f) { return { id: f.ID_FOTO, tipo: f.TIPO, orden: Number(f.ORDEN), fecha: f.FECHA, estado: f.ESTADO }; }) };
}

/* ----------------------------- Tareas periódicas (desde tareasRemotas_) ----------------------------- */

function tareasEvidencias_(cfg, si) {
  // Destinos visibles en Propiedades del script desde el primer arranque (editables sin tocar el código).
  if (!prop_('TG_CHAT_LIBERACIONES')) setProp_('TG_CHAT_LIBERACIONES', TG.CHAT_LIB_DEF);
  if (!prop_('TG_CHAT_OBSERVACIONES')) setProp_('TG_CHAT_OBSERVACIONES', TG.CHAT_OBS_DEF);
  if (si('PROBAR_TELEGRAM')) {
    setConfig_('PROBAR_TELEGRAM', 'EN CURSO ' + nowIso_());
    var dt = diagnosticoTelegram_(true);
    logAux_('PRUEBA_TELEGRAM', JSON.stringify(dt));
    setConfig_('PROBAR_TELEGRAM', 'HECHO ' + nowIso_() + ' → ' + (dt.configurado ? (dt.bot + ' | LIB: ' + dt.grupoLiberaciones + ' | OBS: ' + dt.grupoObservaciones) : 'falta TELEGRAM_BOT_TOKEN'));
  }
  if (prop_('EVIDENCIAS_URL') && prop_('MIGRA_ENLACES_182') !== 'OK') {
    try { logAux_('MIGRACION_ENLACES', migrarEnlaces182_()); setProp_('MIGRA_ENLACES_182', 'OK'); }
    catch (em) { logAux_('ERROR', 'Migración de enlaces 1.8.2: ' + String(em && em.message || em)); }
  }
  try { revisarFotosEliminadas_(); } catch (er) { logAux_('ERROR', 'Revisión de fotos eliminadas: ' + String(er && er.message || er)); }
  if (prop_('EVIDENCIAS_URL')) {
    var pend = {};
    leerFotos_().filas.forEach(function (f) { if (fotoEnlazable_(f) && f.ENLACE_EXCEL === 'PENDIENTE') pend[f.ID_REGISTRO] = true; });
    Object.keys(pend).slice(0, 5).forEach(function (id) {
      try { escribirEnlaceEvidencia_(id); } catch (e) { logAux_('ERROR', 'Enlace de evidencia ' + id + ': ' + String(e && e.message || e)); }
    });
  }
  var hoy = Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyyMMdd');
  if (prop_('PROT_CALIDAD_DIA') !== hoy) {
    setProp_('PROT_CALIDAD_DIA', hoy);
    try { var pr = asegurarProteccionCalidad_(String(cfg.PROTEGER_COLUMNAS_CALIDAD || 'SI').toUpperCase() !== 'NO'); if (pr !== 'VIGENTE') logAux_('PROTECCION_CALIDAD', pr); }
    catch (ep) { logAux_('ERROR', 'Protección de columnas de Calidad: ' + String(ep && ep.message || ep)); }
  }
  try { verificarConservacion_(Date.now()); } catch (ec) { logAux_('ERROR', 'verificarConservacion_: ' + String(ec && ec.message || ec)); }
}

/**
 * v1.8.2 · Una sola vez: asigna a cada registro con fotos su token de enlace (las fotos de v1.8.1 no lo tenían) y deja
 * PENDIENTES sus enlaces de la columna OBS, para reescribirlos con el nuevo formato (token + «📷 Foto»). Solo toca la
 * base auxiliar; la celda OBS la reescribe después escribirEnlaceEvidencia_ conservando la observación original.
 */
function migrarEnlaces182_() {
  var sh = auxSheet_('FOTOS');
  if (sh.getLastColumn() < FOTOS_COLS.length) ensureAuxSheets_(aux_());
  var L = leerFotos_(), cTok = FOTOS_COLS.indexOf('TOKEN_ENLACE') + 1, cEnl = FOTOS_COLS.indexOf('ENLACE_EXCEL') + 1, tokens = {}, n = 0, m = 0;
  L.filas.forEach(function (f) { if (TOKEN_ENLACE_RE.test(f.TOKEN_ENLACE)) tokens[f.ID_REGISTRO] = f.TOKEN_ENLACE; });
  L.filas.forEach(function (f) {
    if (!TOKEN_ENLACE_RE.test(f.TOKEN_ENLACE)) {
      var t = tokens[f.ID_REGISTRO] || (tokens[f.ID_REGISTRO] = nuevoTokenEnlace_());
      L.sh.getRange(f._n, cTok).setNumberFormat('@').setValue(t); n++;
    }
    if (f.TIPO === 'OBSERVACION' && f.ENLACE_EXCEL === 'ESCRITO') { L.sh.getRange(f._n, cEnl).setValue('PENDIENTE'); m++; }
  });
  return n + ' foto(s) con token asignado; ' + m + ' enlace(s) de la columna OBS por reescribir al formato «📷 Foto»';
}

/**
 * Protección en modo ADVERTENCIA de las columnas de Calidad (N–U), de la fila siguiente al encabezado hasta el final.
 * No bloquea a PCP (puede ordenar, mover y pegar), pero Sheets le muestra un aviso antes de modificar esas columnas.
 * El backend escribe sin aviso. activar=false quita SOLO la protección creada por COMESA QC.
 */
var PROT_DESC = 'COMESA QC · Columnas de Calidad';
function asegurarProteccionCalidad_(activar) {
  var ss = SpreadsheetApp.openById(idFuente_()), found = findSheet_(ss), sh = found.sheet, hd = found.header, F = hd.fields;
  var cols = QC_WRITABLE.map(function (f) { return F[f]; }).filter(function (c) { return c != null; });
  var c0 = Math.min.apply(null, cols), c1 = Math.max.apply(null, cols);
  var nuestras = sh.getProtections(SpreadsheetApp.ProtectionType.RANGE).filter(function (p) { return String(p.getDescription() || '').indexOf(PROT_DESC) === 0; });
  if (!activar) { nuestras.forEach(function (p) { p.remove(); }); return nuestras.length ? 'RETIRADA' : 'VIGENTE'; }
  if (c1 - c0 + 1 !== cols.length) return 'NO_CONTIGUAS';
  var filas = sh.getMaxRows() - hd.row, rango = sh.getRange(hd.row + 1, c0 + 1, filas, c1 - c0 + 1);
  var desc = PROT_DESC + ' (' + colLetter_(c0 + 1) + '–' + colLetter_(c1 + 1) + ')';
  if (nuestras.length) {
    var p = nuestras[0], r = p.getRange();
    if (r.getColumn() === c0 + 1 && r.getNumColumns() === c1 - c0 + 1 && r.getLastRow() >= sh.getMaxRows() && p.isWarningOnly()) return 'VIGENTE';
    p.setRange(rango); p.setDescription(desc); p.setWarningOnly(true);
    return 'ACTUALIZADA ' + desc;
  }
  var np = rango.protect();
  np.setDescription(desc);
  np.setWarningOnly(true);
  return 'CREADA ' + desc + ' (modo advertencia)';
}

/**
 * Cada 2 h: comprueba que las liberaciones confirmadas (OK) de las últimas 48 h SIGUEN en el Excel. Si PCP pegó
 * encima o movió la fila y la liberación desapareció (caso fila 2850), registra LIBERACION_NO_CONSERVADA y alerta.
 * Solo lectura del Excel; no corrige nada.
 */
function verificarConservacion_(ahoraMs) {
  if (ahoraMs - Number(prop_('CONSERV_ULT') || 0) < 2 * 3600000) return [];
  setProp_('CONSERV_ULT', String(ahoraMs));
  var sh = auxSheet_('HISTORIAL'), last = sh.getLastRow(), I = {};
  if (last < 2) return [];
  HIST_COLS.forEach(function (k, i) { I[k] = i; });
  var limite = Utilities.formatDate(new Date(ahoraMs - 48 * 3600000), QC.TZ, "yyyy-MM-dd'T'HH:mm:ss");
  // v1.8.1 · Sin límite fijo de filas: HISTORIAL se escribe en orden cronológico, así que se lee hacia atrás
  // por bloques (una lectura por bloque, no por fila) hasta llegar a un bloque cuya fila más antigua ya queda
  // fuera de la ventana de 48 h. Entra TODO lo registrado en la ventana, sean 50 o 5 000 operaciones.
  var ultimas = {}, fin = last, BLOQUE = QC.CONSERV_BLOQUE || 500;
  while (fin >= 2) {
    var ini = Math.max(2, fin - BLOQUE + 1);
    var vals = sh.getRange(ini, 1, fin - ini + 1, HIST_COLS.length).getValues();
    for (var i = vals.length - 1; i >= 0; i--) {
      var r = vals[i];
      if (String(r[I.REGISTRADO_EN]) < limite) continue;   // fuera de la ventana
      var id = String(r[I.ID]);
      if (!ultimas[id]) ultimas[id] = r;                    // leyendo hacia atrás, la primera vista es la vigente
    }
    if (String(vals[0][I.REGISTRADO_EN]) < limite) break;   // el bloque ya empieza antes de la ventana
    fin = ini - 1;
  }
  var avisadas = {}; try { avisadas = JSON.parse(prop_('CONSERV_AVISADAS') || '{}'); } catch (e) { avisadas = {}; }
  var ids = Object.keys(ultimas).filter(function (id) {
    var r = ultimas[id];
    return ['OK', 'MODIFICADA_DURANTE_ESCRITURA'].indexOf(String(r[I.RESULTADO])) >= 0 && !avisadas[String(r[I.DETALLE]).slice(10, 46)];
  });
  if (!ids.length) return [];
  var ctx = loadSource_({ soloMostrados: true }), reg = {}, F = ctx.fields, perdidas = [], porHuella = {};
  loadRegistry_().forEach(function (r) { reg[String(r.ID)] = r; });
  ctx.rows.forEach(function (x) { (porHuella[x.huella] = porHuella[x.huella] || []).push(x); });   // índice: sin recorrer la hoja por cada operación
  ids.forEach(function (id) {
    var r = ultimas[id], rec = reg[id], idOp = String(r[I.DETALLE]).slice(10, 46), motivo = '';
    if (!rec || rec.ESTADO_REG !== 'ACTIVO') motivo = 'la solicitud ya no se encuentra en el Excel';
    else {
      var cands = porHuella[rec.HUELLA] || [];
      var row = cands.length === 1 ? cands[0] : cands.filter(function (x) { return x.fila === Number(rec.FILA); })[0];
      if (!row) motivo = 'no se encontró la fila';
      else {
        var lib = toNum_(row.display[F.CANT_LIB]) || 0, obs = toNum_(row.display[F.CANT_OBS]) || 0;
        if (lib !== (toNum_(r[I.CANT_LIBERADA]) || 0) || obs !== (toNum_(r[I.CANT_OBSERVADA]) || 0) ||
            String(row.display[F.LIB_POR]).trim() !== String(r[I.INSPECTOR]).trim())
          motivo = 'fila ' + row.fila + ' muestra liberada «' + row.display[F.CANT_LIB] + '», observada «' + row.display[F.CANT_OBS] +
            '», liberado por «' + row.display[F.LIB_POR] + '»';
      }
    }
    if (!motivo) return;
    avisadas[idOp] = nowIso_();
    perdidas.push(idOp);
    var det = 'Operación ' + idOp + ' · OT ' + r[I.OT] + ' · COD ' + r[I.CODIGO] + ' · ' + r[I.CANT_LIBERADA] + ' lib / ' + r[I.CANT_OBSERVADA] +
      ' obs por ' + r[I.INSPECTOR] + ' (' + r[I.REGISTRADO_EN] + '): ' + motivo + '. No se corrigió nada: revisar con PCP.';
    logAux_('LIBERACION_NO_CONSERVADA', det);
    alertaSistema_('Liberación no conservada en el Excel', 'OT ' + r[I.OT] + ' · COD ' + r[I.CODIGO] + ': ' + motivo + '. Revise con PCP.', 'NOCONS_' + idOp.slice(0, 8));
  });
  var claves = Object.keys(avisadas); if (claves.length > 200) claves.slice(0, claves.length - 200).forEach(function (k) { delete avisadas[k]; });
  setProp_('CONSERV_AVISADAS', JSON.stringify(avisadas));
  return perdidas;
}
