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
 *   · Nunca usa clear(), deleteRow(), deleteColumn(), setValues() sobre el original.
 *   · Solo escribe celda por celda mediante writeQcCell_(), que valida la lista blanca.
 *   · Nunca sobrescribe una celda que contenga fórmula.
 *   · Si una columna o una solicitud no puede identificarse inequívocamente, NO escribe.
 */

var QC = {
  VERSION: '1.3.0',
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
  FORMULA_LOOKBACK: 300
};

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
  UBICACION: ['UBICACION']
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
  ESTADO_LIBERADO: 'Liberado',
  ESTADO_OBSERVADO: 'Observado',
  ESTADO_PARCIAL: 'Liberado',
  ESTADOS_PENDIENTES: ';Por Liberar',
  PALABRAS_FUNDICION: 'FUNDICION;MODELERIA;MOLDEO;COLADO',
  PALABRAS_METALMECANICA: 'MONTAJE;MAESTRANZA;MESTRANZA;TORNERIA;MECANIZADO;SOLDADURA;CALDERERIA;MAQUINADO',
  HORAS_NUEVA: '24'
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
  return handle_(function () {
    var p = (e && e.parameter) || {};
    checkKey_(p.key);
    switch (p.action || 'ping') {
      case 'ping': return { ok: true, version: QC.VERSION, modo: modo_(), serverTime: nowIso_() };
      case 'data': return apiData_();
      case 'cambios': return apiCambios_(String(p.base || ''));
      case 'historial': return apiHistorial_(Number(p.limit) || 300);
      case 'diagnostico': return apiDiagnostico_();
      default: throw qcErr_('ACCION_DESCONOCIDA', 'Acción no soportada: ' + p.action);
    }
  });
}

function doPost(e) {
  return handle_(function () {
    var body = {};
    try { body = JSON.parse((e && e.postData && e.postData.contents) || '{}'); }
    catch (x) { throw qcErr_('JSON_INVALIDO', 'Cuerpo JSON inválido.'); }
    checkKey_(body.key);
    switch (body.action) {
      case 'liberar': return apiLiberar_(body);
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
function apiCambios_(base) {
  return withLock_(function () {
    var e = estadoActual_();
    var resumen = resumenRapido_(e);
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
    var rec = reg.byFila[r.fila];
    var o = {
      id: rec ? rec.ID : null,
      fila: r.fila,
      huella: r.huella,
      lista: r.ready,
      nuevo: !!(rec && rec.NOTIFICADO !== 'BASE' && Number(rec.PRIMERA_VEZ) >= limite),
      d: rec ? (rec.DETECTADO_LIMA || fechaLima_(Number(rec.PRIMERA_VEZ))) : '',   // hora de detección del sistema
      b: !!(rec && rec.NOTIFICADO === 'BASE'),                                     // existía en la línea base
      v: r.display
    };
    o.k = o.id || ('f' + o.fila);
    hashes[o.k] = md5_(JSON.stringify([o.fila, o.huella, o.lista, o.nuevo, o.d, o.b, o.v])).slice(0, 16);
    return o;
  });
  var pc = publicConfig_(cfg);
  var meta = md5_(JSON.stringify([QC.VERSION, modo_(), ctx.headers, ctx.fields, pc, ctx.missingForWrite, ctx.warnings, ctx.sheetName])).slice(0, 12);
  var version = meta + '.' + md5_(filas.map(function (o) { return o.k + ':' + hashes[o.k]; }).join('|')).slice(0, 16);
  guardarInstantanea_(version, hashes);
  return { ctx: ctx, cfg: cfg, publicCfg: pc, filas: filas, hashes: hashes, meta: meta, version: version };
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

function apiDiagnostico_() {
  var ctx = loadSource_();
  return {
    ok: true, version: QC.VERSION, modo: modo_(), archivo: ctx.ss.getName(), archivoId: ctx.ss.getId(),
    hoja: ctx.sheetName, filaEncabezado: ctx.headerRow,
    totalFilas: ctx.rows.length, campos: ctx.fields, advertencias: ctx.warnings,
    escrituraHabilitada: ctx.missingForWrite.length === 0, faltantesEscritura: ctx.missingForWrite,
    columnas: ctx.headers,
    cuota: { usoHoyMs: Number(prop_('USO_MS_' + Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyyMMdd')) || 0),
      presupuestoMs: QC.PRESUPUESTO_MS_DIA, disparadorMinutos: prop_('DISPARADOR_MINUTOS') || '',
      disparadores: ScriptApp.getProjectTriggers().filter(function (t) { return t.getHandlerFunction() === 'revisarNuevasSolicitudes'; }).length }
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
  if (!b.id || !b.huella) throw qcErr_('ID_FALTANTE', 'Falta el identificador de la solicitud.');
  var observacion = String(b.observacion == null ? '' : b.observacion).trim().slice(0, 500);

  return withLock_(function () {
    // ---------- 2. Releer la hoja y reconciliar identificadores ----------
    var ctx = loadSource_();
    if (ctx.missingForWrite.length)
      throw qcErr_('COLUMNA_NO_RECONOCIDA', 'No se reconocen las columnas: ' + ctx.missingForWrite.join(', ') +
        '. No se escribió nada. Revise los encabezados del Excel.');
    var reg = syncRegistry_(ctx);
    var rec = reg.byId[b.id];
    if (!rec || rec.ESTADO_REG !== 'ACTIVO')
      throw qcErr_('SOLICITUD_NO_ENCONTRADA', 'La solicitud ya no se encuentra en el Excel. Actualice y revise con PCP.');
    if (rec.HUELLA !== b.huella)
      throw qcErr_('SOLICITUD_MODIFICADA', 'PCP modificó esta solicitud. Actualice la lista antes de registrar.');
    var candidatos = ctx.rows.filter(function (r) { return r.huella === rec.HUELLA; });
    var row = null;
    if (candidatos.length === 1) row = candidatos[0];
    else if (candidatos.length > 1 && rec._match === 'HUELLA_FILA') row = reg.rowByFila[rec.FILA];
    if (!row || row.huella !== rec.HUELLA)
      throw qcErr_('IDENTIFICACION_AMBIGUA', 'Existen ' + candidatos.length + ' filas idénticas y su posición cambió. ' +
        'No se escribió nada. Solicite revisión.');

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

    // ---------- 6. Escritura celda por celda (lista blanca) ----------
    var antes = snapshotRow_(sh, fila, ctx.lastCol);
    // Números de serie de Sheets: independientes de la zona horaria (evita desfases en horas).
    var fechaDate = dateSerial_(b.fecha);
    var horaDate = timeSerial_(b.hora);
    var res = { escritos: [], omitidos: [] };

    writeQcCell_(ctx, 'CANT_LIB', fila, qtyCell_(lib, prevLibTxt), res);
    writeQcCell_(ctx, 'CANT_OBS', fila, qtyCell_(obs, prevObsTxt), res);
    writeQcCell_(ctx, 'ESTADO', fila, estado, res);
    writeQcCell_(ctx, 'FECHA_LIB', fila, fechaDate, res, 'dd/mm/yyyy');
    writeQcCell_(ctx, 'HORA_LIB', fila, horaDate, res, 'hh:mm');
    writeQcCell_(ctx, 'LIB_POR', fila, String(b.inspector), res);
    var prevObsNota = String(row.display[F.OBS] == null ? '' : row.display[F.OBS]).trim();
    if (observacion !== prevObsNota) writeQcCell_(ctx, 'OBS', fila, observacion, res);
    if (F.PESO_LIB != null) ensurePesoFormula_(ctx, fila, res);

    SpreadsheetApp.flush();

    // ---------- 7. Verificación de integridad (nada de PCP cambió) ----------
    var despues = snapshotRow_(sh, fila, ctx.lastCol);
    var permitidas = {};
    QC_WRITABLE.forEach(function (f) { if (F[f] != null) permitidas[F[f]] = true; });
    var alteradas = [];
    for (var c = 0; c < ctx.lastCol; c++) {
      if (permitidas[c]) continue;
      var fa = antes.formulas[c], fd = despues.formulas[c];
      if (fa !== fd || (!fa && String(antes.values[c]) !== String(despues.values[c]))) alteradas.push(ctx.headers[c].nombre);
    }
    var resultado = alteradas.length ? 'ALERTA_INTEGRIDAD' : 'OK';
    if (alteradas.length) logAux_('ALERTA_INTEGRIDAD', 'Fila ' + fila + ' columnas: ' + alteradas.join(', '));

    // ---------- 8. Historial en base auxiliar ----------
    var previos = {};
    QC_WRITABLE.forEach(function (f) { if (F[f] != null) previos[f] = row.display[F[f]]; });
    appendHistorial_([
      txt_(nowIso_()), rec.ID, fila, txt_(row.display[F.OT]), txt_(row.display[F.CODIGO]),
      txt_(F.DESCRIPCION != null ? row.display[F.DESCRIPCION] : ''), cant, lib, obs, txt_(b.fecha), txt_(b.hora),
      txt_(b.inspector), txt_(observacion), txt_(estado), txt_(JSON.stringify(previos)), resultado,
      'Escritos: ' + res.escritos.join(', ') + (res.omitidos.length ? ' | Omitidos: ' + res.omitidos.join('; ') : '')
    ]);

    return {
      ok: resultado === 'OK', code: resultado === 'OK' ? undefined : 'ALERTA_INTEGRIDAD',
      message: resultado === 'OK' ? 'Liberación registrada en el Excel (fila ' + fila + ').' :
        'Se detectó un cambio inesperado en: ' + alteradas.join(', ') + '. Revise el Excel.',
      fila: fila, estado: estado, escritos: res.escritos, omitidos: res.omitidos
    };
  });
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
  if (value === null) return; // nada que escribir
  var rg = ctx.sheet.getRange(fila, col + 1);
  if (rg.getFormula()) { res.omitidos.push(field + ' (tiene fórmula, no se sobrescribe)'); return; }
  rg.setValue(value);
  if (numberFormat) {
    var nf = String(rg.getNumberFormat() || '');
    if (nf === '' || nf === 'General' || nf === '0' || nf === '0.###############') rg.setNumberFormat(numberFormat);
  }
  res.escritos.push(field);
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
  var rows = [];
  if (lastRow > hd.row) {
    var rg = sh.getRange(hd.row + 1, 1, lastRow - hd.row, lastCol);
    var disp = rg.getDisplayValues();
    var vals = opts.soloMostrados ? disp : rg.getValues();   // las escrituras siempre leen getValues()
    var F = hd.fields;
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
    headers: hd.headers, fields: hd.fields, warnings: hd.warnings, missingForWrite: missing, rows: rows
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
  if (id) { try { return SpreadsheetApp.openById(id); } catch (e) { /* se recrea */ } }
  var ss = SpreadsheetApp.create(QC.AUX_NAME);
  setProp_('AUX_ID', ss.getId());
  ensureAuxSheets_(ss);
  return ss;
}

function ensureAuxSheets_(ss) {
  var spec = { REGISTROS: REG_COLS, HISTORIAL: HIST_COLS, CONFIG: ['CLAVE', 'VALOR'], LOG: ['FECHA', 'TIPO', 'DETALLE'],
    RESPALDOS: RESP_COLS };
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
  return sh.getRange(2, 1, n, REG_COLS.length).getValues().map(function (r) {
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
  sh.getRange(2, REG_COLS.indexOf('DETECTADO_LIMA') + 1, list.length, 1).setNumberFormat('@');
  sh.getRange(2, 1, list.length, REG_COLS.length).setValues(list.map(function (o) {
    return REG_COLS.map(function (k) { return o[k] == null ? '' : o[k]; });
  }));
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
    if (!baseline) setProp_('PEND_NOTIF', '1'); // el escaneo rápido no debe saltarse esta solicitud
    reg.push(rec); used[rec.ID] = true; assigned[row.fila] = rec; rec._match = 'NUEVO'; changed = true;
  });
  reg.forEach(function (r) {
    if (!used[r.ID] && r.ESTADO_REG !== 'NO_ENCONTRADO') { r.ESTADO_REG = 'NO_ENCONTRADO'; changed = true; }
    if (!r.DETECTADO_LIMA && Number(r.PRIMERA_VEZ)) { r.DETECTADO_LIMA = fechaLima_(Number(r.PRIMERA_VEZ)); changed = true; }
  });
  if (changed) saveRegistry_(reg);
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
  var rg = sh.getRange(sh.getLastRow() + 1, 1, 1, row.length);
  rg.setNumberFormat('@');
  rg.setValues([row.map(function (v) { return String(v == null ? '' : v); })]);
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
  return vals.filter(function (r) { return String(r[0]).slice(0, 10) === hoy && r[iR] === 'OK'; }).length;
}

function logAux_(tipo, detalle) {
  try { auxSheet_('LOG').appendRow([nowIso_(), tipo, String(detalle).slice(0, 2000)]); } catch (e) { /* sin bloqueo */ }
}

/* =================================================================
 * CONFIGURACIÓN (lista de inspectores editable)
 * ================================================================= */

function getConfig_() {
  var sh = auxSheet_('CONFIG');
  var cfg = {};
  Object.keys(DEFAULT_CONFIG).forEach(function (k) { cfg[k] = DEFAULT_CONFIG[k]; });
  if (sh.getLastRow() > 1) sh.getRange(2, 1, sh.getLastRow() - 1, 2).getValues().forEach(function (r) {
    if (r[0]) cfg[String(r[0]).trim()] = String(r[1] == null ? '' : r[1]);
  });
  return cfg;
}

function publicConfig_(cfg) {
  return {
    inspectores: splitList_(cfg.INSPECTORES),
    estadoLiberado: cfg.ESTADO_LIBERADO,
    estadoObservado: cfg.ESTADO_OBSERVADO,
    estadosPendientes: String(cfg.ESTADOS_PENDIENTES).split(';').map(function (s) { return s.trim(); }),
    palabrasFundicion: splitList_(cfg.PALABRAS_FUNDICION),
    palabrasMetalmecanica: splitList_(cfg.PALABRAS_METALMECANICA)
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
      if (keys[i][0] === 'INSPECTORES') { sh.getRange(i + 2, 2).setValue(uniq.join(';')); break; }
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
  var t0 = Date.now();
  try { asegurarDisparador_(); } catch (e) { logAux_('DISPARADOR_ERROR', String(e && e.stack || e)); }
  if (!presupuestoPermite_(t0)) return;          // cuota: pasa a cada 5 min si el día se acerca al límite
  try {
    try { tareasRemotas_(); } catch (e) { logAux_('TAREA_REMOTA_ERROR', String(e && e.stack || e)); }
    try { respaldoDiarioSiCorresponde_(); } catch (e) { logAux_('RESPALDO_ERROR', String(e && e.stack || e)); }
    escanearYNotificar_();
  } finally {
    sumarPresupuesto_(Date.now() - t0);
  }
}

/**
 * Escaneo: primero una lectura LIVIANA (solo columnas clave de PCP) que detecta si pudo haber
 * solicitudes nuevas o cambios de identificación. Si nada cambió y no hay avisos pendientes, termina.
 */
function escanearYNotificar_() {
  var firma = firmaClave_();
  if (firma && firma === prop_('SCAN_FIRMA') && prop_('PEND_NOTIF') !== '1') return;
  withLock_(function () {
    var ctx = loadSource_({ soloMostrados: true });
    var reg = syncRegistry_(ctx);
    var ahora = Date.now();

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

    var pend = reg.list.filter(function (r) {
      if (r.ESTADO_REG !== 'ACTIVO' || !esPendienteNotif_(r.NOTIFICADO)) return false;
      if (r.NOTIFICADO !== 'NO') return true; // reintentos: sin espera
      var cambio = Number(r.ULTIMO_CAMBIO) || Number(r.PRIMERA_VEZ) || 0;
      return ahora - cambio >= QC.ESTABLE_MS;  // aún se está escribiendo: se avisa en el próximo escaneo
    });
    var quedan = function () {
      var hay = reg.list.some(function (r) { return r.ESTADO_REG === 'ACTIVO' && (esPendienteNotif_(r.NOTIFICADO) || r.NOTIFICADO === 'ENVIANDO'); });
      setProp_('PEND_NOTIF', hay ? '1' : '0');
      if (firma) setProp_('SCAN_FIRMA', firma);
    };
    if (!pend.length) { quedan(); return; }
    if (!prop_('FCM_SERVICE_ACCOUNT')) {
      logAux_('FCM', 'Falta la propiedad FCM_SERVICE_ACCOUNT: ' + pend.length + ' solicitudes nuevas esperan aviso.');
      quedan();
      return;
    }
    // 2) Marca ANTES de enviar, con fecha-hora de inicio y estado previo.
    pend.forEach(function (r) { r.ENVIO_PREVIO = r.NOTIFICADO; r.ENVIO_INICIO = new Date(ahora); r.NOTIFICADO = 'ENVIANDO'; });
    saveRegistry_(reg.list);

    // 3) Envío: hasta 5 avisos individuales; desde 6, un aviso agrupado con los IDs.
    var grupos = pend.length <= QC.MAX_NOTIF_INDIVIDUALES ? pend.map(function (r) { return [r]; }) : [pend];
    grupos.forEach(function (g) {
      var res;
      if (g.length === 1) {
        var n = contenidoNotificacion_(g[0], reg.rowByFila[g[0].FILA], ctx.fields);
        res = sendFcm_(n.titulo, n.cuerpo, n.datos, String(g[0].ID));
      } else {
        var l = contenidoLote_(g, reg.rowByFila, ctx.fields);
        res = sendFcm_(l.titulo, l.cuerpo, l.datos, 'lote_' + Utilities.formatDate(new Date(), QC.TZ, 'yyyyMMdd_HHmm'));
      }
      g.forEach(function (r) { r.NOTIFICADO = res.ok ? 'SI' : siguienteIntento_(r.ENVIO_PREVIO); });
      logAux_(res.ok ? 'FCM_OK' : 'FCM_ERROR', (res.ok ? 'Enviado: ' : 'Fallo: ') + g.map(function (r) { return r.OT + '/' + r.CODIGO; }).join(', ') +
        (res.ok ? '' : ' | ' + res.detalle));
    });
    saveRegistry_(reg.list);
    quedan();
  });
}

/* ---------- Contenido de notificaciones: hora del Excel (A/B) vs. hora de detección del sistema ---------- */

function camposSolicitud_(rec, row, F) {
  var v = function (f) { return row && F[f] != null ? String(row.display[F[f]] || '').trim() : ''; };
  var detMs = Number(rec.PRIMERA_VEZ) || Date.now();
  var excelMs = instanteExcel_(v('FECHA'), v('HORA_SOL'), detMs);
  return {
    ot: v('OT') || String(rec.OT || ''), item: v('ITEM'), codigo: v('CODIGO') || String(rec.CODIGO || ''),
    descripcion: v('DESCRIPCION'), solicitadoPor: v('SOLICITADO_POR'), fechaExcel: v('FECHA'), horaExcel: v('HORA_SOL'),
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
  var cuerpo = ['OT ' + c.ot + (c.item ? ' · Ítem ' + c.item : '') + ' · ' + c.codigo,
    c.descripcion ? c.descripcion.slice(0, 90) : '',
    c.solicitadoPor ? 'Solicitado por: ' + c.solicitadoPor : '',
    'Excel: ' + excel + ' · Detectado: ' + det + textoRetraso_(c.retrasoMin)].filter(String).join('\n');
  return {
    titulo: 'NUEVA SOLICITUD DE LIBERACIÓN',
    cuerpo: cuerpo,
    datos: { tipo: 'nueva', id: String(rec.ID), fila: String(rec.FILA), ot: c.ot, item: c.item, codigo: c.codigo,
      descripcion: c.descripcion.slice(0, 120), solicitadoPor: c.solicitadoPor, fechaExcel: c.fechaExcel, horaExcel: c.horaExcel,
      detectado: c.detectado, retrasoMin: c.retrasoMin == null ? '' : String(c.retrasoMin) }
  };
}

function contenidoLote_(g, rowByFila, F) {
  var lineas = g.slice(0, 3).map(function (r) {
    var c = camposSolicitud_(r, rowByFila[r.FILA], F);
    return 'OT ' + c.ot + ' · ' + c.codigo + ' · Excel ' + (c.horaExcel || 's/h');
  });
  if (g.length > 3) lineas.push('… y ' + (g.length - 3) + ' más');
  lineas.push('Detectadas: ' + Utilities.formatDate(new Date(), QC.TZ, 'dd/MM HH:mm'));
  return {
    titulo: g.length + ' NUEVAS SOLICITUDES DE LIBERACIÓN',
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
function sendFcm_(title, body, data, tag) {
  try {
    var sa = JSON.parse(prop_('FCM_SERVICE_ACCOUNT'));
    var token = fcmAccessToken_(sa);
    var msg = {
      message: {
        topic: QC.TOPIC,
        notification: { title: title, body: body },
        data: data,
        android: {
          priority: 'HIGH',
          ttl: '86400s',
          notification: {
            channel_id: QC.CANAL_ANDROID,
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
  Logger.log('MODO: %s | APP_KEY: %s | AUX: %s', prop_('MODO'), prop_('APP_KEY'), aux_().getUrl());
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
  var cfg = getConfig_();
  var si = function (k) { return String(cfg[k] || '').trim().toUpperCase() === 'SI'; };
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
 * - Registra cada respaldo en la hoja RESPALDOS de la base auxiliar. No borra respaldos.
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
  opts = opts || {};
  var t0 = Date.now();
  var out = { ok: false, motivo: motivo, resultado: 'FALLIDO', archivoId: '', url: '', hojas: [], legible: false, restauracion: 'NO SOLICITADA', detalle: [] };
  try {
    var src = SpreadsheetApp.openById(QC.SHEET_ID_ORIGINAL);           // solo lectura
    var sello = Utilities.formatDate(new Date(Date.now()), QC.TZ, 'yyyy-MM-dd HHmm');
    var dst = SpreadsheetApp.create(RESPALDO_PREFIJO + sello + ' (' + motivo + ')');
    out.archivoId = dst.getId(); out.url = dst.getUrl();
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
  return out;
}

/** Respaldo diario automático: una vez por día (Lima) a partir de las 22:00; reintenta cada 30 min si falla. */
function respaldoDiarioSiCorresponde_() {
  var ahora = new Date(Date.now());
  var hoy = Utilities.formatDate(ahora, QC.TZ, 'yyyy-MM-dd');
  var hora = Number(Utilities.formatDate(ahora, QC.TZ, 'H'));
  if (hora < 22) return;
  var ultOk = Number(prop_('ULTIMO_RESPALDO_OK') || 0);
  if (ultOk && Utilities.formatDate(new Date(ultOk), QC.TZ, 'yyyy-MM-dd') === hoy) return;
  var ultIntento = Number(prop_('ULTIMO_RESPALDO_INTENTO') || 0);
  if (Date.now() - ultIntento < 30 * 60 * 1000) return;
  setProp_('ULTIMO_RESPALDO_INTENTO', String(Date.now()));
  respaldarOriginal_('DIARIO', { pruebaRestauracion: false });
}

/** Actualiza el valor de una clave EXISTENTE en CONFIG (base auxiliar). */
function setConfig_(clave, valor) {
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

function checkKey_(k) {
  var key = prop_('APP_KEY');
  if (!key) throw qcErr_('NO_INSTALADO', 'Backend no instalado: ejecute instalar().');
  if (String(k || '') !== key) throw qcErr_('CLAVE_INVALIDA', 'Clave de aplicación inválida.');
}

function modo_() { return prop_('MODO') === 'PRODUCCION' ? 'PRODUCCION' : 'PRUEBA'; }
function prop_(k) { return PropertiesService.getScriptProperties().getProperty(k); }
function setProp_(k, v) { PropertiesService.getScriptProperties().setProperty(k, v); }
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

function toNum_(v) {
  if (typeof v === 'number') return v;
  var s = String(v == null ? '' : v).trim().replace(/,/g, '');
  if (s === '') return 0;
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
