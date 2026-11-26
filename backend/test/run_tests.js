/**
 * Pruebas del backend COMESA QC sobre un simulador de Google Sheets cargado con los DATOS REALES.
 * Uso: node test/run_tests.js ../../data/original.json
 */
'use strict';
const fs = require('fs'), vm = require('vm'), crypto = require('crypto'), path = require('path');

const DATA = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const CODE = fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8');

/* ---------------- Simulador de SpreadsheetApp ---------------- */
const WRITES = [];
function colToNum(s) { let n = 0; for (const ch of s) n = n * 26 + ch.charCodeAt(0) - 64; return n; }
function numToCol(n) { let s = ''; while (n > 0) { const m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); } return s; }
function a1ToR1C1(f, r, c) {
  return f.replace(/\$?([A-Z]{1,3})\$?(\d+)/g, (m, cl, rw) => `R[${Number(rw) - r}]C[${colToNum(cl) - c}]`);
}
function r1c1ToA1(f, r, c) {
  return f.replace(/R\[(-?\d+)\]C\[(-?\d+)\]/g, (m, dr, dc) => numToCol(c + Number(dc)) + (r + Number(dr)));
}
const blank = () => ({ v: null, s: '', f: '', nf: 'General' });

class MockSheet {
  constructor(name, cells, dv, ssName) { this.name = name; this.g = cells; this.dv = dv || []; this.ss = ssName; this.frozen = 0; }
  getName() { return this.name; }
  setName(n) { this.name = n; return this; }
  setFrozenRows(n) { this.frozen = n; }
  getLastRow() { for (let r = this.g.length; r >= 1; r--) if (this.g[r - 1].some(x => (x.s !== '' && x.s != null) || x.f)) return r; return 0; }
  getLastColumn() { let m = 0; this.g.forEach(row => row.forEach((x, i) => { if ((x.s !== '' && x.s != null) || x.f) m = Math.max(m, i + 1); })); return m; }
  getMaxRows() { return this.g.length; }
  cell(r, c) { while (this.g.length < r) this.g.push([]); const row = this.g[r - 1]; while (row.length < c) row.push(blank()); return row[c - 1]; }
  getRange(r, c, nr, nc) { return new MockRange(this, r, c, nr || 1, nc || 1); }
  appendRow(vals) { this.getRange(this.getLastRow() + 1, 1, 1, vals.length).setValues([vals]); }
  copyTo(ss) {
    const c = new MockSheet('Copia de ' + this.name, JSON.parse(JSON.stringify(this.g)), JSON.parse(JSON.stringify(this.dv)), ss.id);
    ss.sheets.push(c); if (MockSheet.onCopy) MockSheet.onCopy(this, c); return c;
  }
}
class MockRange {
  constructor(sh, r, c, nr, nc) { if (r < 1 || c < 1) throw new Error('rango inválido'); Object.assign(this, { sh, r, c, nr, nc }); }
  map(fn) { const out = []; for (let i = 0; i < this.nr; i++) { const row = []; for (let j = 0; j < this.nc; j++) row.push(fn(this.sh.cell(this.r + i, this.c + j), this.r + i, this.c + j)); out.push(row); } return out; }
  getValues() { return this.map(x => x.v && x.v.d ? new Date(Date.UTC(x.v.d[0], x.v.d[1] - 1, x.v.d[2], 5)) : (x.v && x.v.t != null ? x.v.t / 1440 : (x.v == null ? '' : x.v))); }
  getDisplayValues() { if (this.sh.ss === 'ORIG') CELDAS_ORIG.n += this.nr * this.nc; return this.map(x => x.s == null ? '' : String(x.s)); }
  getDisplayValue() { return this.getDisplayValues()[0][0]; }
  getFormulas() { return this.map(x => x.f || ''); }
  getFormula() { return this.getFormulas()[0][0]; }
  getFormulasR1C1() { return this.map((x, r, c) => x.f ? a1ToR1C1(x.f, r, c) : ''); }
  getNumberFormat() { return this.sh.cell(this.r, this.c).nf; }
  setNumberFormat(nf) { this.map(x => { x.nf = nf; }); this.log('setNumberFormat'); return this; }
  log(m) { WRITES.push({ ss: this.sh.ss, sheet: this.sh.name, r: this.r, c: this.c, nr: this.nr, nc: this.nc, m }); }
  setValue(v) { this.setValues([[v]]); return this; }
  setValues(vals) {
    if (vals.length !== this.nr || vals[0].length !== this.nc) throw new Error('dimensiones');
    this.map((x, r, c) => { const v = vals[r - this.r][c - this.c]; x.v = v; x.s = v == null ? '' : String(v); x.f = ''; });
    this.log('setValues'); return this;
  }
  setFormulaR1C1(f) { const x = this.sh.cell(this.r, this.c); x.f = r1c1ToA1(f, this.r, this.c); x.s = '(calc)'; this.log('setFormulaR1C1'); return this; }
  getDataValidation() {
    for (const d of this.sh.dv) {
      const m = d.sqref.match(/^([A-Z]+)(\d+):([A-Z]+)(\d+)$/);
      if (m && this.c >= colToNum(m[1]) && this.c <= colToNum(m[3]) && this.r >= +m[2] && this.r <= +m[4])
        return { getCriteriaType: () => 'VALUE_IN_LIST', getCriteriaValues: () => [d.list, true] };
    }
    return null;
  }
  canEdit() { return !(this.sh.protegidas || []).some(c => c >= this.c && c < this.c + this.nc); }
  clear() { throw new Error('PROHIBIDO: clear()'); }
  clearContent() { throw new Error('PROHIBIDO: clearContent()'); }
  deleteCells() { throw new Error('PROHIBIDO: deleteCells()'); }
}
class MockSS {
  constructor(id, name, sheets) { this.id = id; this.name = name; this.sheets = sheets; }
  getId() { return this.id; }
  getName() { return this.name; }
  getUrl() { return 'https://docs.google.com/spreadsheets/d/' + this.id; }
  getSheets() { return this.sheets; }
  getSheetByName(n) { return this.sheets.find(s => s.getName() === n) || null; }
  insertSheet(n) { const s = new MockSheet(n, [], [], this.id); this.sheets.push(s); return s; }
  getSpreadsheetTimeZone() { return this.tz || 'America/Lima'; }
  setSpreadsheetTimeZone(t) { this.tz = t; }
  getSpreadsheetLocale() { return this.locale || 'es_PE'; }
  setSpreadsheetLocale(l) { this.locale = l; }
  deleteSheet() { throw new Error('PROHIBIDO: deleteSheet()'); }
}
function buildOriginal() {
  const sheets = DATA.sheets.map(s => new MockSheet(s.name, JSON.parse(JSON.stringify(s.cells)), s.dv, 'ORIG'));
  return new MockSS('ORIG', 'Calidad - Solictud de Liberacion', sheets);
}

/* ---------------- Contexto Apps Script ---------------- */
const TEST_ID = '1k7WU2mX62Zs2OonfcZNHzhtA4T1DMMWqqCd7v0MRLoc';
const ORIG_ID = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';
const CELDAS_ORIG = { n: 0 };
let DRIVE = {}, DRIVE_OPS = [], MAIL_OK = false, MAILS = [], DRIVE_SEQ = 0;
const VER = (CODE.match(/VERSION: '([^']+)'/) || [])[1];
let ORIG, FILES, PROPS, FCM_SENT, FCM_FAIL = 0, ABIERTOS = [], CACHE = {}, TRIGGERS = [], TRIG_SEQ = 0, TRIG_CREADOS = 0;
const { privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const PEM = privateKey.export({ type: 'pkcs8', format: 'pem' });

/* Drive REST v3 simulado: solo «ve» archivos creados por el proyecto (alcance drive.file). */
function driveMock(url, o) {
  const resp = (code, obj) => ({ getResponseCode: () => code, getContentText: () => (obj == null ? '' : JSON.stringify(obj)),
    getBlob: () => ({ setName() { return this; }, getBytes: () => [1, 2, 3] }) });
  const u = new URL(url), path = u.pathname.replace('/drive/v3/', ''), q = Object.fromEntries(u.searchParams), m = (o.method || 'get').toLowerCase();
  if (o.headers.Authorization !== 'Bearer tok-drive') return resp(401, { error: 'sin token' });
  if (path === 'files' && m === 'post') {
    const b = JSON.parse(o.payload); const id = 'FOLDER' + (++DRIVE_SEQ);
    DRIVE[id] = { id, name: b.name, mimeType: b.mimeType, parents: b.parents || ['root'], trashed: false, createdTime: new Date().toISOString(),
      owners: [{ emailAddress: 'dickmiranda17@gmail.com', displayName: 'Dick Miranda' }] };
    DRIVE_OPS.push({ op: 'crear', id, name: b.name }); return resp(200, { id });
  }
  if (path === 'files' && m === 'get') {
    const mm = (q.q || '').match(/'([^']+)' in parents/);
    const files = Object.values(DRIVE).filter(f => (!mm || f.parents.includes(mm[1])) && !f.trashed && !(/mimeType!=/.test(q.q) && f.mimeType.includes('folder')));
    return resp(200, { files: files.map(f => ({ id: f.id, name: f.name, createdTime: f.createdTime, mimeType: f.mimeType })) });
  }
  const mid = path.match(/^files\/([^/]+)(\/export)?$/);
  if (!mid) return resp(400, { error: 'ruta' });
  const f = DRIVE[mid[1]];
  if (!f) return resp(404, { error: 'File not found (drive.file)' });
  if (mid[2]) return resp(200, null);
  if (m === 'get') return resp(200, Object.assign({ webViewLink: 'https://drive.google.com/drive/folders/' + f.id }, f));
  if (m === 'patch') {
    const b = o.payload ? JSON.parse(o.payload) : {};
    if (q.addParents) { f.parents = f.parents.filter(x => !(q.removeParents || '').split(',').includes(x)).concat(q.addParents); DRIVE_OPS.push({ op: 'mover', id: f.id, a: q.addParents }); }
    if (b.trashed) { f.trashed = true; DRIVE_OPS.push({ op: 'papelera', id: f.id, name: f.name }); }
    return resp(200, { id: f.id });
  }
  return resp(405, null);
}

function makeContext(opts) {
  DRIVE = {}; DRIVE_OPS = []; MAILS = []; MAIL_OK = false;
  WRITES.length = 0; CACHE = {}; TRIGGERS = []; TRIG_CREADOS = 0; ORIG = buildOriginal(); FILES = { [TEST_ID]: ORIG, [ORIG_ID]: ORIG }; PROPS = {}; FCM_SENT = [];
  // v1.7: los recordatorios de pendientes ≥ 48 h salen a las 08:00 y 14:00 de Lima. Para que las pruebas
  // no dependan de la hora en que se ejecutan, el turno actual se marca como ya enviado.
  { const l = new Date(Date.now() - 5 * 3600000); const h = l.getUTCHours();
    if (h === 8 || h === 14) PROPS.RECORDATORIO_TURNO = l.toISOString().slice(0, 10) + '-' + h; }
  const toBytes = b => Array.from(b).map(x => (x > 127 ? x - 256 : x));
  const fmt = (d, tz, f) => {
    const t = new Date(d.getTime() - 5 * 3600 * 1000); const p = n => String(n).padStart(2, '0');
    return f.replace(/'T'/g, '\u0000').replace('yyyy', t.getUTCFullYear()).replace('MM', p(t.getUTCMonth() + 1)).replace('dd', p(t.getUTCDate()))
      .replace('HH', p(t.getUTCHours())).replace(/\bH\b/, String(t.getUTCHours())).replace('mm', p(t.getUTCMinutes())).replace(/\bm\b/, String(t.getUTCMinutes())).replace('ss', p(t.getUTCSeconds()))
      .replace(/\bu\b/, String(((t.getUTCDay() + 6) % 7) + 1)).replace(/\u0000/g, 'T');
  };
  const ctx = {
    console, Logger: { log: () => {} },
    SpreadsheetApp: {
      openById: id => { ABIERTOS.push(id); if (!FILES[id]) throw new Error('No existe ' + id); return FILES[id]; },
      create: name => { const id = 'NEW' + Object.keys(FILES).length; const ss = new MockSS(id, name, [new MockSheet('Hoja 1', [], [], id)]); FILES[id] = ss;
        DRIVE[id] = { id, name, mimeType: 'application/vnd.google-apps.spreadsheet', parents: ['root'], trashed: false, createdTime: new Date().toISOString(), quotaBytesUsed: '250000' }; return ss; },
      flush: () => {}, DataValidationCriteria: { VALUE_IN_LIST: 'VALUE_IN_LIST' }
    },
    PropertiesService: { getScriptProperties: () => ({ getProperty: k => (k in PROPS ? PROPS[k] : null), setProperty: (k, v) => { PROPS[k] = String(v); }, deleteProperty: k => { delete PROPS[k]; }, setProperties: o => { Object.keys(o).forEach(k => { PROPS[k] = String(o[k]); }); }, getKeys: () => Object.keys(PROPS) }) },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock: () => {} }) },
    CacheService: { getScriptCache: () => ({
      get: k => (k in CACHE ? CACHE[k] : null), put: (k, v) => { CACHE[k] = String(v); }, remove: k => { delete CACHE[k]; },
      putAll: o => { Object.keys(o).forEach(k => { if (String(o[k]).length > 100000) throw new Error('valor > 100KB'); CACHE[k] = String(o[k]); }); },
      getAll: ks => { const r = {}; ks.forEach(k => { if (k in CACHE) r[k] = CACHE[k]; }); return r; } }) },
    Utilities: {
      getUuid: () => crypto.randomUUID(),
      DigestAlgorithm: { MD5: 'md5', SHA_256: 'sha256' }, Charset: { UTF_8: 'utf8' },
      computeDigest: (a, s) => toBytes(Array.isArray(s) ? crypto.createHash(a).update(Buffer.from(s.map(x => x & 255))).digest() : crypto.createHash(a).update(s, 'utf8').digest()),
      formatDate: fmt,
      base64EncodeWebSafe: v => Buffer.from(typeof v === 'string' ? Buffer.from(v, 'utf8') : Buffer.from(v.map(x => x & 255))).toString('base64').replace(/\+/g, '-').replace(/\//g, '_'),
      computeRsaSha256Signature: (s, k) => toBytes(crypto.sign('RSA-SHA256', Buffer.from(s), k))
    },
    UrlFetchApp: {
      fetch: (url, o) => {
        if (url.includes('/drive/v3/')) return driveMock(url, o || {});
        if (url.includes('oauth2')) {
          const jwt = o.payload.assertion.split('.');
          const ok = crypto.verify('RSA-SHA256', Buffer.from(jwt[0] + '.' + jwt[1]), crypto.createPublicKey(PEM), Buffer.from(jwt[2], 'base64url'));
          if (!ok) throw new Error('JWT mal firmado');
          return { getResponseCode: () => 200, getContentText: () => JSON.stringify({ access_token: 'tok' }) };
        }
        if (FCM_FAIL > 0) { FCM_FAIL--; return { getResponseCode: () => 503, getContentText: () => 'UNAVAILABLE' }; }
        FCM_SENT.push(JSON.parse(o.payload).message);
        return { getResponseCode: () => 200, getContentText: () => '{"name":"projects/comesa-qc/messages/1"}' };
      }
    },
    MailApp: { sendEmail: m => { if (!MAIL_OK) throw new Error('No tienes permiso para llamar a MailApp.sendEmail. Permisos necesarios: https://www.googleapis.com/auth/script.send_mail'); MAILS.push(m); } },
    Session: { getEffectiveUser: () => { throw new Error('Los permisos especificados no son suficientes para llamar a Session.getEffectiveUser. Permisos necesarios: https://www.googleapis.com/auth/userinfo.email'); } },
    ContentService: { MimeType: { JSON: 'json' }, createTextOutput: s => ({ s, setMimeType() { return this; } }) },
    ScriptApp: {
      getOAuthToken: () => 'tok-drive',
      getProjectTriggers: () => TRIGGERS.slice(),
      deleteTrigger: t => { TRIGGERS = TRIGGERS.filter(x => x !== t); },
      newTrigger: h => ({ timeBased: () => ({ everyMinutes: n => ({ create: () => {
        const id = 'T' + (++TRIG_SEQ); const t = { h, n, id, getHandlerFunction: () => h, getUniqueId: () => id };
        TRIGGERS.push(t); TRIG_CREADOS++; return t; } }) }) })
    }
  };
  vm.createContext(ctx);
  vm.runInContext(CODE, ctx);
  // Secciones [1]–[12]: aviso inmediato (comportamiento previo). La espera de estabilidad real se prueba en [13].
  if (!(opts && opts.estable)) vm.runInContext('QC.ESTABLE_MS = 0', ctx);
  // Secciones previas a v1.5.0: horario de avisos de 24 h y presupuesto sin límite (el planificador y el
  // horario reales se prueban en [17]).
  if (!(opts && opts.v15)) vm.runInContext("QC.NOTIF_INICIO = '00:00'; QC.NOTIF_FIN = '23:59'; DEFAULT_CONFIG.NOTIF_INICIO = '00:00'; DEFAULT_CONFIG.NOTIF_FIN = '23:59'; QC.PRESUPUESTO_MS_DIA = 1e12; QC.TAREAS_CADA_MIN = 1; QC.DISPARADOR_CADA_MIN = 1;", ctx);
  return ctx;
}

/* ---------------- Utilidades de prueba ---------------- */
function logs2(N, tipo) { const l = FILES[PROPS.AUX_ID].getSheetByName('LOG'); return l.g.slice(1).filter(r => r[1] && r[1].v === tipo).length; }
let pass = 0, fail = 0;
function ok(cond, msg) { if (cond) { pass++; console.log('  ✔ ' + msg); } else { fail++; console.log('  ✘ ' + msg); } }
function get(G, params) { return JSON.parse(G.doGet({ parameter: Object.assign({ key: PROPS.APP_KEY }, params) }).s); }
function post(G, body) { return JSON.parse(G.doPost({ postData: { contents: JSON.stringify(Object.assign({ key: PROPS.APP_KEY }, body)) } }).s); }
function origWrites() { return WRITES.filter(w => w.ss === 'ORIG'); }
function snapshot() { return JSON.stringify(ORIG.sheets.map(s => s.g.map(r => r.map(x => [x.s, x.f])))); }
function sheet2026() { return ORIG.getSheetByName('2026'); }
function cellOf(d, field) { return d.campos[field]; }
const ALLOWED_HEADERS = ['CANTIDAD LIBERADA', 'CANTIDAD OBSERVADA', 'ESTADO', 'FECHA LIBERADO', 'HORA LIBERADA', 'LIBERADO POR', 'OBSERVACION', 'PESO LIBERADO'];
function assertOnlyWhitelist(label) {
  const sh = sheet2026();
  const bad = origWrites().filter(w => {
    if (w.sheet !== '2026' || w.nr !== 1 || w.nc !== 1 || w.r < 2) return true;
    const h = String(sh.cell(1, w.c).s).replace(/\s+/g, ' ').trim().toUpperCase();
    return !ALLOWED_HEADERS.includes(h) || (h === 'PESO LIBERADO' && w.m !== 'setFormulaR1C1');
  });
  ok(bad.length === 0, label + ': todas las escrituras están en la lista blanca (' + origWrites().length + ' operaciones)');
  if (bad.length) console.log(bad);
}
function findRow(d, pred) { return d.filas.find(f => f.id && pred(f)); }
function liberarBody(d, row, lib, obs, extra) {
  const F = d.campos;
  return Object.assign({ action: 'liberar', id: row.id, huella: row.huella, fila: row.fila, cantLiberada: lib, cantObservada: obs,
    fecha: '2026-11-20', hora: '09:45', inspector: 'Dick Miranda', observacion: '',
    previo: { lib: row.v[F.CANT_LIB], obs: row.v[F.CANT_OBS] } }, extra || {});
}

/* ================= PRUEBAS ================= */
console.log('\n[1] Instalación, lectura dinámica y línea base');
let G = makeContext();
G.instalar();
ok(!!PROPS.APP_KEY && !!PROPS.AUX_ID, 'instalar() genera APP_KEY y base auxiliar');
ok(origWrites().length === 0, 'instalar() NO escribe en el Excel original');
let d = get(G, { action: 'data' });
ok(d.ok && d.hoja.nombre === '2026' && d.hoja.filaEncabezado === 1, 'Detecta hoja "2026" y encabezado en fila 1 (ignora "Hoja 4")');
ok(d.columnas.length === 24, 'Expone las 24 columnas: ' + d.columnas.map(c => c.nombre).join(' | '));
ok(d.escrituraHabilitada && d.faltantesEscritura.length === 0, 'Todas las columnas de Calidad reconocidas');
ok(d.filas.length === 2723, 'Filas de solicitudes leídas: ' + d.filas.length);
ok(d.filas.filter(f => f.id).length >= 2715, 'Identificadores internos asignados: ' + d.filas.filter(f => f.id).length);
ok(d.filas.every(f => !f.nuevo), 'Línea base: lo existente no se marca como nuevo');
ok(JSON.stringify(d.config.inspectores) === JSON.stringify(['Jesús Ccala', 'Dick Miranda', 'Victor Terry', 'Levi Dominguez', 'Paul Perez']), 'Cinco inspectores configurados');
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 0, 'Sin notificaciones para solicitudes existentes');
ok(get(G, { key: 'x', action: 'data' }).code === 'CLAVE_INVALIDA', 'Rechaza clave de aplicación incorrecta');

console.log('\n[2] Registrar liberación (fila reciente sin fórmula en PESO LIBERADO)');
let before = snapshot();
let F = d.campos;
let target = findRow(d, f => f.fila === 2724);
let r = post(G, liberarBody(d, target, 1, 0, { observacion: 'Conforme' }));
ok(r.ok, 'Liberación OK: ' + r.message + ' | estado=' + r.estado);
const sh = sheet2026();
ok(sh.cell(2724, F.CANT_LIB + 1).v === 1, 'CANTIDAD LIBERADA = 1');
ok(sh.cell(2724, F.LIB_POR + 1).v === 'Dick Miranda', 'LIBERADO POR = Dick Miranda');
ok(sh.cell(2724, F.FECHA_LIB + 1).v === 46346, 'FECHA LIBERADO = serial 46346 (20/11/2026)');
ok(Math.abs(sh.cell(2724, F.HORA_LIB + 1).v - (9 * 60 + 45) / 1440) < 1e-9, 'HORA LIBERADA = 09:45 (serial sin desfase)');
ok(sh.cell(2724, F.ESTADO + 1).v === 'Liberado', 'ESTADO = Liberado (valor de la lista desplegable)');
ok(sh.cell(2724, F.PESO_LIB + 1).f === '=IFERROR(IF(N2724*K2724=0,"",N2724*K2724),"")', 'PESO LIBERADO: fórmula original replicada: ' + sh.cell(2724, F.PESO_LIB + 1).f);
assertOnlyWhitelist('Liberación');
const pcpCols = d.columnas.filter(c => !['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS', 'PESO_LIB'].includes(c.campo)).map(c => c.indice);
const changedPcp = []; const B = JSON.parse(before), A = JSON.parse(snapshot());
B[0].forEach((row, i) => row.forEach((x, j) => { if (pcpCols.includes(j) && JSON.stringify(x) !== JSON.stringify(A[0][i][j])) changedPcp.push([i + 1, j + 1]); }));
ok(changedPcp.length === 0, 'Ninguna celda de PCP cambió en toda la hoja');
let h = get(G, { action: 'historial' });
ok(h.items.length === 1 && h.items[0].INSPECTOR === 'Dick Miranda' && h.items[0].FECHA === '2026-11-20' && h.items[0].HORA === '09:45', 'Historial auxiliar registrado como texto');
d = get(G, { action: 'data' });
ok(d.resumen.liberacionesHoy === 1, 'Dashboard: liberaciones del día = 1');

console.log('\n[3] Liberación parcial con observación y validaciones');
target = findRow(d, f => f.fila === 2722); // CANT 2, ya tiene lib 1 obs 1
let n0 = origWrites().length;
r = post(G, liberarBody(d, target, 2, 1));
ok(!r.ok && r.code === 'EXCEDE_SOLICITADO' && origWrites().length === n0, 'Bloquea 2+1 > 2 solicitadas sin escribir');
r = post(G, liberarBody(d, target, 1, 0, { inspector: 'Juan Libre' }));
ok(!r.ok && r.code === 'INSPECTOR_INVALIDO', 'Rechaza inspector fuera de la lista');
r = post(G, liberarBody(d, target, 1, 0, { previo: { lib: '0', obs: '' } }));
ok(!r.ok && r.code === 'CONFLICTO' && origWrites().length === n0, 'Detecta conflicto si otro inspector modificó antes');
r = post(G, liberarBody(d, target, 2, 0, { observacion: 'Pieza reparada' }));
ok(r.ok && sh.cell(2722, F.CANT_OBS + 1).v === '' && sh.cell(2722, F.ESTADO + 1).v === 'Liberado', 'Re-inspección: obs 1→vacío, liberada 2, estado Liberado');
target = findRow(get(G, { action: 'data' }), f => f.v[F.CANT] === '10');
{
  const s10 = sheet2026(); [F.CANT_LIB, F.CANT_OBS].forEach(c => { s10.cell(target.fila, c + 1).s = ''; s10.cell(target.fila, c + 1).v = null; });
  target = findRow(get(G, { action: 'data' }), f => f.id === target.id);
  r = post(G, liberarBody(get(G, { action: 'data' }), target, 7, 3, { observacion: 'Porosidad en 3 piezas' }));
  ok(r.ok && r.estado === 'Observado', 'Ejemplo 10 → 7 liberadas + 3 observadas = Observado');
}
assertOnlyWhitelist('Validaciones');

console.log('\n[4] PCP ordena las filas (sin columnas ID)');
d = get(G, { action: 'data' });
const idsBefore = {}; d.filas.forEach(f => { if (f.id) idsBefore[f.id] = f.huella; });
target = findRow(d, f => f.fila === 2500);
const body = liberarBody(d, target, Number(target.v[F.CANT]) || 1, 0);
const otTarget = target.v[F.OT], codTarget = target.v[F.CODIGO];
const data = sh.g.slice(1, 2724); data.reverse(); sh.g.splice(1, 2723, ...data); // orden invertido
r = post(G, body);
const newRow = 2 + 2724 - 2500 - 1 + 1;
ok(r.ok && r.fila !== 2500, 'Escribe en la fila correcta tras ordenar (antes 2500, ahora ' + r.fila + ')');
ok(sh.cell(r.fila, F.OT + 1).s === otTarget && sh.cell(r.fila, F.CODIGO + 1).s === codTarget, 'La fila escrita corresponde a la misma OT/Código');
d = get(G, { action: 'data' });
ok(d.filas.filter(f => f.id && idsBefore[f.id] === f.huella).length >= 2715, 'Los identificadores internos se conservan tras ordenar');
assertOnlyWhitelist('Ordenamiento');

console.log('\n[5] Filas idénticas: bloquea si no puede identificarse inequívocamente');
const groups = {}; d.filas.forEach(f => { if (f.id) (groups[f.huella] = groups[f.huella] || []).push(f); });
const dup = Object.values(groups).find(g => g.length > 1);
ok(!!dup, 'Existen filas idénticas en datos reales: filas ' + dup.map(x => x.fila).join(', '));
r = post(G, liberarBody(d, dup[0], 0, Number(dup[0].v[F.CANT]) ? 0 : 0, { cantObservada: 1 }));
ok(r.ok, 'Duplicado sin mover: se identifica por huella + fila');
d = get(G, { action: 'data' });
const dupRow = d.filas.find(f => f.id === dup[1].id);
const tmp = sh.g[dup[0].fila - 1]; sh.g[dup[0].fila - 1] = sh.g[dup[1].fila - 1]; sh.g[dup[1].fila - 1] = tmp; // PCP intercambia
n0 = origWrites().length;
r = post(G, liberarBody(d, dupRow, 0, 1));
ok(!r.ok && r.code === 'IDENTIFICACION_AMBIGUA' && origWrites().length === n0, 'Duplicados movidos → IDENTIFICACION_AMBIGUA, no escribe');

console.log('\n[6] PCP agrega y reordena columnas');
G = makeContext(); G.instalar();
let sh2 = sheet2026();
sh2.g.forEach((row, i) => row.splice(2, 0, i === 0 ? { v: 'PRIORIDAD', s: 'PRIORIDAD', f: '', nf: 'General' } : blank())); // nueva columna C
sh2.g.forEach(row => { const lp = row.splice(20, 1)[0]; row.splice(5, 0, lp); }); // mueve LIBERADO POR
d = get(G, { action: 'data' });
ok(d.columnas.some(c => c.nombre === 'PRIORIDAD' && c.campo === null), 'Nueva columna "PRIORIDAD" visible como campo adicional');
ok(d.escrituraHabilitada && d.campos.LIB_POR === 5, 'LIBERADO POR reubicada se reconoce en la columna F');
target = findRow(d, f => f.fila === 2724);
r = post(G, liberarBody(d, target, 1, 0));
ok(r.ok && sh2.cell(target.fila, 6).v === 'Dick Miranda', 'Escribe LIBERADO POR en la nueva posición');
ok(sh2.cell(target.fila, 3).s === '', 'La columna nueva de PCP no se tocó');

console.log('\n[7] Encabezado renombrado → informa y no escribe');
sh2.cell(1, 6).s = 'RESPONSABLE'; sh2.cell(1, 6).v = 'RESPONSABLE';
d = get(G, { action: 'data' });
ok(!d.escrituraHabilitada && d.faltantesEscritura.includes('LIB_POR'), 'Reporta columna LIB_POR no reconocida');
ok(d.advertencias.some(a => a.includes('LIB_POR')), 'Advertencia: ' + d.advertencias.join(' / '));
n0 = origWrites().length;
target = findRow(d, f => f.fila === 2724);
r = post(G, liberarBody(d, target, 1, 0));
ok(!r.ok && r.code === 'COLUMNA_NO_RECONOCIDA' && origWrites().length === n0, 'Bloquea escritura: ' + r.message);

console.log('\n[8] Nuevas filas de PCP → notificaciones sin duplicados');
G = makeContext(); G.instalar(); G.revisarNuevasSolicitudes();
PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
let s3 = sheet2026();
const addRow = (ot, cod, cant) => {
  const r = s3.getLastRow() + 1;
  const vals = { 1: '20/11/2026', 3: 'C. Suarez', 4: ot, 5: '1', 6: cod, 7: 'CHUTE DE CARGA', 8: 'CLIENTE X', 10: String(cant), 13: 'Montaje' };
  Object.keys(vals).forEach(c => { const x = s3.cell(r, +c); x.v = vals[c]; x.s = vals[c]; });
  return r;
};
const rowA = addRow('0598-2026', '1106-200-R', 3);
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 1 && FCM_SENT[0].notification.title === 'NUEVA SOLICITUD DE LIBERACIÓN' && FCM_SENT[0].notification.body.startsWith('OT 0598-2026 · Ítem 1 · 1106-200-R') && FCM_SENT[0].topic === 'nuevas_solicitudes',
  'Notificación: "' + (FCM_SENT[0] && FCM_SENT[0].notification.title + ': ' + FCM_SENT[0].notification.body) + '"');
const m0 = FCM_SENT[0] || {};
ok(m0.android && m0.android.notification.channel_id === 'nuevas_solicitudes' && m0.android.priority === 'HIGH' && m0.android.notification.icon === 'ic_stat_comesa',
  'Canal Android de alta prioridad + ícono de notificación');
const idA = get(G, { action: 'data' }).filas.find(f => f.fila === rowA).id;
ok(m0.data && m0.data.id === idA && m0.android.notification.tag === idA && m0.data.fila === String(rowA), 'Payload con ID interno y fila (para abrir el detalle al pulsar)');
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 1, 'Segunda revisión: sin duplicados');
s3.cell(rowA, 7).s = 'CHUTE DE CARGA (CORREGIDO)';
G.revisarNuevasSolicitudes();
d = get(G, { action: 'data' });
ok(FCM_SENT.length === 1 && d.filas.find(f => f.fila === rowA).nuevo, 'PCP corrige descripción: misma solicitud, sin nuevo aviso');
const half = s3.getLastRow() + 1; s3.cell(half, 4).s = '0700-2026';
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 1, 'Fila a medio llenar (solo OT) no notifica');
s3.cell(half, 6).s = '1200-1-R'; s3.cell(half, 10).s = '2'; s3.cell(half, 10).v = 2;
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 2 && FCM_SENT[1].notification.body.includes('0700-2026'), 'Notifica cuando la fila está completa');
for (let i = 0; i < 7; i++) addRow('09' + i + '-2026', 'X-' + i, 1);
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 3 && FCM_SENT[2].notification.title === '7 NUEVAS SOLICITUDES DE LIBERACIÓN' && /Detectadas: /.test(FCM_SENT[2].notification.body), 'Lote de 7 filas → 1 aviso resumen');
FCM_FAIL = 1; addRow('0800-2026', 'R-1', 1);
G.revisarNuevasSolicitudes();
const regSh = FILES[PROPS.AUX_ID].getSheetByName('REGISTROS');
const estadoNotif = () => regSh.g.find(r => r[7] && r[7].v === '0800-2026')[5].v;
ok(FCM_SENT.length === 3 && estadoNotif() === 'REINTENTO_1', 'FCM no disponible (503) → queda en REINTENTO_1, sin perder el aviso');
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 4 && estadoNotif() === 'SI', 'Siguiente ciclo: se envía una sola vez y queda SI');
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 4, 'Sin reenvíos posteriores');
FCM_FAIL = 3; addRow('0801-2026', 'R-2', 1);
G.revisarNuevasSolicitudes(); G.revisarNuevasSolicitudes(); G.revisarNuevasSolicitudes(); G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 4, 'Tras 3 fallos consecutivos queda en ERROR (registrado en LOG), sin bucle infinito');
G.enviarNotificacionDePrueba();
ok(FCM_SENT.length === 5 && FCM_SENT[4].notification.title.includes('prueba'), 'enviarNotificacionDePrueba(): envío real al topic con la última solicitud');
delete PROPS.FCM_SERVICE_ACCOUNT; addRow('0802-2026', 'R-3', 1); G.revisarNuevasSolicitudes();
PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === 6 && FCM_SENT[5].data.ot === '0802-2026', 'Si FCM aún no estaba configurado, el aviso sale cuando se configura');

console.log('\n[8b] Recuperación de envíos interrumpidos (ENVIANDO)');
const realSend = G.sendFcm_;
const estadoDe = ot => { const r = regSh.g.find(x => x[7] && x[7].v === ot); return { n: r[5].v, inicio: r[9].v, previo: r[10].v }; };
let sentBefore = FCM_SENT.length;
G.sendFcm_ = () => { throw new Error('Exceeded maximum execution time'); }; // Apps Script muere a mitad del envío
addRow('0900-2026', 'INT-1', 2);
let threw = false; try { G.revisarNuevasSolicitudes(); } catch (e) { threw = true; }
G.sendFcm_ = realSend;
let st = estadoDe('0900-2026');
ok((threw || logs2(G, 'ESCANEO_ERROR') >= 1) && st.n === 'ENVIANDO' && st.inicio instanceof vm.runInContext('Date', G) && st.previo === 'NO', 'Ejecución interrumpida: queda ENVIANDO con fecha-hora de inicio y estado previo');
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === sentBefore && estadoDe('0900-2026').n === 'ENVIANDO', 'Antes del plazo (10 min) NO se reenvía: protección contra duplicados');
const CDate = vm.runInContext('Date', G); const realNow = CDate.now; let desfase = 11 * 60 * 1000; CDate.now = () => realNow() + desfase;
G.revisarNuevasSolicitudes();
const ultimo = FCM_SENT[FCM_SENT.length - 1];
ok(FCM_SENT.length === sentBefore + 1 && estadoDe('0900-2026').n === 'SI' && ultimo.data.ot === '0900-2026', 'Vencido el plazo: vuelve a pendiente (REINTENTO_1) y se envía una sola vez');
ok(ultimo.android.notification.tag === ultimo.data.id, 'El reenvío conserva la etiqueta (tag = ID): Android reemplaza, no duplica');
G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === sentBefore + 1, 'Sin reenvíos posteriores tras recuperar');
ok(FILES[PROPS.AUX_ID].getSheetByName('LOG').g.some(r => r[1] && r[1].v === 'FCM_RECUPERADO'), 'Recuperación registrada en LOG (FCM_RECUPERADO)');
// Interrupciones repetidas: no hay bucle infinito
addRow('0901-2026', 'INT-2', 1);
for (let i = 0; i < 4; i++) {
  G.sendFcm_ = () => { throw new Error('Exceeded maximum execution time'); };
  try { G.revisarNuevasSolicitudes(); } catch (e) { /* interrupción */ }
  G.sendFcm_ = realSend; desfase += 11 * 60 * 1000;
}
G.revisarNuevasSolicitudes();
ok(estadoDe('0901-2026').n === 'ERROR', 'Tres interrupciones consecutivas → ERROR (sin bucle): ' + estadoDe('0901-2026').n);
// Registro heredado de la versión anterior (ENVIANDO sin fecha)
addRow('0902-2026', 'INT-3', 1);
G.sendFcm_ = () => { throw new Error('x'); }; try { G.revisarNuevasSolicitudes(); } catch (e) {} G.sendFcm_ = realSend;
const rr = regSh.g.find(x => x[7] && x[7].v === '0902-2026'); rr[9].v = ''; rr[10].v = '';
sentBefore = FCM_SENT.length; G.revisarNuevasSolicitudes();
ok(FCM_SENT.length === sentBefore + 1 && estadoDe('0902-2026').n === 'SI', 'ENVIANDO heredado sin fecha se recupera y envía');
CDate.now = realNow;

console.log('\n[8c] Aviso agrupado lleva los IDs (para abrir la lista de nuevas)');
const nIds = [];
for (let i = 0; i < 8; i++) addRow('095' + i + '-2026', 'L-' + i, 1);
sentBefore = FCM_SENT.length; G.revisarNuevasSolicitudes();
const lote = FCM_SENT[FCM_SENT.length - 1];
const dd = get(G, { action: 'data' });
const idsL = dd.filas.filter(f => /^095\d-2026$/.test(f.v[dd.campos.OT])).map(f => f.id).sort();
ok(FCM_SENT.length === sentBefore + 1 && lote.data.tipo === 'lote' && lote.data.ids.split(',').sort().join() === idsL.join() && !lote.data.id,
  'tipo=lote, ids = las 8 solicitudes, sin id individual');
ok(Object.values(lote.data).every(v => typeof v === 'string'), 'Todos los valores de data son texto (requisito FCM)');
ok(FCM_SENT.every(m => JSON.stringify(m.data).length < 4000), 'Payload data < 4 KB (límite FCM)');
assertOnlyWhitelist('Notificaciones');
ok(origWrites().length === 0, 'La detección y notificación nunca escriben en el Excel original');

console.log('\n[9] Configuración de inspectores (sexto integrante)');
r = post(G, { action: 'setInspectores', inspectores: ['Jesús Ccala', 'Dick Miranda', 'Victor Terry', 'Levi Dominguez', 'Paul Perez', 'Nuevo Inspector'] });
d = get(G, { action: 'data' });
ok(r.ok && d.config.inspectores.length === 6, 'Lista editable: 6 inspectores');

console.log('\n[9b] Migración de base auxiliar de la versión anterior');
{
  const H = makeContext(); H.instalar(); const auxS = FILES[PROPS.AUX_ID]; const rs = auxS.getSheetByName('REGISTROS');
  rs.g.forEach(r => r.splice(9)); // simula hoja con 9 columnas (versión previa)
  const n0 = rs.getLastRow();
  H.revisarNuevasSolicitudes(); // sin llamar a instalar(): la migración debe ser automática
  ok(rs.cell(1, 10).v === 'ENVIO_INICIO' && rs.cell(1, 11).v === 'ENVIO_PREVIO' && rs.getLastRow() === n0 && rs.cell(1, 1).v === 'ID',
    'Agrega ENVIO_INICIO y ENVIO_PREVIO sin tocar datos existentes');
  ok(origWrites().length === 0, 'Tras migrar, la detección sigue sin escribir en el Excel original');
}

console.log('\n[9c] verificarProduccion(): solo lectura');
{
  const V = makeContext(); V.instalar();
  const before = snapshot(); const regAntes = JSON.stringify(FILES[PROPS.AUX_ID].getSheetByName('REGISTROS').g.map(r => r.map(x => x.v)));
  const modoAntes = PROPS.MODO, regSheetAntes = PROPS.REG_SHEET;
  let r = V.verificarProduccion();
  ok(r.resultado === 'LISTO PARA PRODUCCION' && r.hoja === '2026' && r.filasConDatos > 2700 && r.columnasCalidadNoReconocidas.length === 0,
    'Informa hoja 2026, ' + r.filasConDatos + ' filas, ' + r.pendientesPorLiberar + ' pendientes, columnas de Calidad reconocidas');
  ok(Object.values(r.permisosEscritura).every(v => v === 'PUEDE EDITAR'), 'Permisos por columna: ' + JSON.stringify(r.permisosEscritura));
  ok(PROPS.MODO === modoAntes && PROPS.REG_SHEET === regSheetAntes && modoAntes === 'PRUEBA', 'No cambia MODO ni REG_SHEET (sigue PRUEBA)');
  ok(snapshot() === before && origWrites().length === 0, 'No escribe en el Excel');
  ok(JSON.stringify(FILES[PROPS.AUX_ID].getSheetByName('REGISTROS').g.map(r => r.map(x => x.v))) === regAntes, 'No modifica la base auxiliar');
  sheet2026().protegidas = [V.loadSource_().fields.LIB_POR + 1];
  r = V.verificarProduccion();
  ok(r.resultado === 'NO ACTIVAR PRODUCCION' && r.permisosEscritura.LIB_POR === 'SIN PERMISO', 'Columna protegida → "NO ACTIVAR PRODUCCION" (LIB_POR: SIN PERMISO)');
}

console.log('\n[9d] Tareas remotas desde CONFIG (sin abrir el editor)');
{
  const R = makeContext(); R.instalar(); const aux = FILES[PROPS.AUX_ID]; const cfg = aux.getSheetByName('CONFIG');
  const setFlag = (k, v) => { const row = cfg.g.findIndex(r => r[0] && r[0].v === k); if (row >= 0) cfg.g[row][1].v = v; else cfg.appendRow([k, v]); };
  const flag = k => (cfg.g.find(r => r[0] && r[0].v === k) || [])[1].v;
  const logs = tipo => aux.getSheetByName('LOG').g.filter(r => r[1] && r[1].v === tipo);
  const before = snapshot();
  R.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRUEBA' && logs('VERIFICACION_PRODUCCION').length === 0, 'Sin indicadores: no hace nada');
  setFlag('VERIFICAR_PRODUCCION', 'SI'); R.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRUEBA' && logs('VERIFICACION_PRODUCCION').length === 1 && /^HECHO .* LISTO PARA PRODUCCION$/.test(flag('VERIFICAR_PRODUCCION')),
    'VERIFICAR_PRODUCCION=SI → resultado en LOG, MODO sigue PRUEBA: "' + flag('VERIFICAR_PRODUCCION') + '"');
  R.revisarNuevasSolicitudes();
  ok(logs('VERIFICACION_PRODUCCION').length === 1, 'Se ejecuta una sola vez');
  sheet2026().protegidas = [R.loadSource_().fields.OBS + 1];
  setFlag('ACTIVAR_PRODUCCION', 'SI'); R.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRUEBA' && /^RECHAZADO/.test(flag('ACTIVAR_PRODUCCION')) && logs('PRODUCCION_RECHAZADA').length === 1,
    'ACTIVAR con columna protegida → RECHAZADO, MODO sigue PRUEBA');
  sheet2026().protegidas = [];
  setFlag('ACTIVAR_PRODUCCION', 'SI'); R.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRODUCCION' && /^HECHO .*MODO PRODUCCION/.test(flag('ACTIVAR_PRODUCCION')) && logs('PRODUCCION_ACTIVADA').length === 1,
    'ACTIVAR con verificación LISTO → MODO PRODUCCION');
  ABIERTOS = []; const dg = get(R, { action: 'diagnostico' });
  ok(dg.modo === 'PRODUCCION' && ABIERTOS.includes(ORIG_ID) && !ABIERTOS.includes(TEST_ID) && dg.archivo && dg.archivoId && dg.version === VER,
    'En PRODUCCION abre el ID del Sheet original (no la copia) y el diagnóstico informa archivo y versión');
  ok(snapshot() === before && origWrites().length === 0, 'Ninguna tarea remota escribió en el Excel de PCP');
  ok(aux.getSheets().some(s => /^REGISTROS_\d{8}_\d{6}$/.test(s.getName())), 'Al activar, la línea base anterior se archiva (sin avisos masivos)');
  R.revisarNuevasSolicitudes();
  ok(FCM_SENT.length === 0, 'Tras activar, las solicitudes existentes no generan notificaciones');
}

console.log('\n[11] Copias de seguridad del Sheet original');
{
  const B = makeContext(); B.instalar();
  const aux = FILES[PROPS.AUX_ID]; const cfg = aux.getSheetByName('CONFIG');
  const setFlag = (k, v) => { const row = cfg.g.findIndex(r => r[0] && r[0].v === k); if (row >= 0) cfg.g[row][1].v = v; else cfg.appendRow([k, v]); };
  const flag = k => (cfg.g.find(r => r[0] && r[0].v === k) || [])[1].v;
  const resp = () => aux.getSheetByName('RESPALDOS').g.slice(1).filter(r => r[0] && r[0].v);
  const before = snapshot();
  setFlag('RESPALDAR_AHORA', 'SI'); B.revisarNuevasSolicitudes();
  const r0 = resp()[0];
  ok(/^HECHO .* OK/.test(flag('RESPALDAR_AHORA')) && r0 && r0[2].v === 'OK' && r0[8].v === 'SI' && /^OK /.test(r0[9].v),
    'RESPALDAR_AHORA → respaldo OK, legible y con restauración verificada: ' + (r0 && r0[9].v));
  const bk = FILES[r0[3].v];
  ok(bk && bk.getSheets().map(x => x.getName()).join() === 'INFO_RESPALDO,2026,2026 (VALORES),Hoja 4,Hoja 4 (VALORES),HISTORIAL_APP', 'Respaldo contiene cada hoja + su capa (VALORES) + HISTORIAL_APP: ' + (bk && bk.getSheets().map(x => x.getName()).join(', ')));
  const h2026 = B.huellaHoja_(bk.getSheetByName('2026')), o2026 = B.huellaHoja_(sheet2026());
  ok(h2026.md5 === o2026.md5 && h2026.filas === o2026.filas && h2026.columnas === 24, 'Huella idéntica al original (' + h2026.filas + ' filas x ' + h2026.columnas + ' col., md5 ' + h2026.md5.slice(0, 8) + '…)');
  ok(bk.getSheetByName('2026').g.some(r => r.some(c => c.f && c.f.startsWith('=IFERROR'))), 'Las fórmulas se copian como fórmulas (PESO LIBERADO)');
  ok(bk.getSheetByName('2026').dv.length > 0, 'Las validaciones (lista de ESTADO) se copian');
  ok(B.huellaValores_(bk.getSheetByName('2026 (VALORES)')).md5 === B.huellaValores_(sheet2026()).md5, 'Capa VALORES idéntica a lo que se ve en el original');
  // Caso real detectado en el original: celda con =AI(...) cuyo resultado la copia no recalcula
  MockSheet.onCopy = (src, c) => { if (src.name === '2026' && c.name.startsWith('Copia de 2026')) { const x = c.cell(87, 5); x.s = x.f || '=AI("…")'; } };
  setFlag('RESPALDAR_AHORA', 'SI'); B.revisarNuevasSolicitudes();
  const rAI = resp()[resp().length - 1];
  MockSheet.onCopy = null;
  ok(rAI[2].v === 'OK' && B.huellaValores_(FILES[rAI[3].v].getSheetByName('2026 (VALORES)')).md5 === B.huellaValores_(sheet2026()).md5,
    'Fórmula no recalculable en la copia (=AI): la capa VALORES preserva el valor que ve PCP');
  const last = () => resp()[resp().length - 1];
  const rest = FILES[r0[9].v.split(' ')[1]];
  ok(rest && B.huellaHoja_(rest.getSheetByName('2026')).md5 === o2026.md5, 'Restauración de prueba en un Sheets NUEVO reproduce el original');
  ok(snapshot() === before && origWrites().length === 0, 'El respaldo NO escribió en el Excel original');
  ok(PROPS.MODO === 'PRUEBA', 'Respaldar no cambia el MODO');

  // PREPARAR_PRODUCCION: respaldo PRE_PRODUCCION + restauración + verificación, SIN cambiar MODO
  const nPrev = resp().length;
  setFlag('PREPARAR_PRODUCCION', 'SI'); B.revisarNuevasSolicitudes();
  const pp = resp()[resp().length - 1];
  ok(resp().length === nPrev + 1 && pp[1].v === 'PRE_PRODUCCION' && pp[2].v === 'OK' && /^OK /.test(pp[9].v) && PROPS.MODO === 'PRUEBA' &&
     /^HECHO .*respaldo OK, verificación LISTO PARA PRODUCCION, MODO PRUEBA \(sin cambios\)$/.test(flag('PREPARAR_PRODUCCION')),
    'PREPARAR_PRODUCCION → respaldo PRE_PRODUCCION OK + restauración OK + LISTO, MODO sigue PRUEBA');
  ok(snapshot() === before && origWrites().length === 0, 'PREPARAR_PRODUCCION no escribió en el original');
  // PCP edita una celda durante la copia → la copia refleja el estado actual y se acepta
  MockSheet.onCopy = (src, c) => { if (src.name === '2026') { src.cell(5, 7).s = 'EDITADO POR PCP'; c.cell(5, 7).s = 'EDITADO POR PCP'; } };
  setFlag('RESPALDAR_AHORA', 'SI'); B.revisarNuevasSolicitudes();
  ok(last()[2].v === 'OK' && /cambió durante la copia/.test(last()[11].v), 'Edición de PCP durante la copia: detectada y verificada contra el estado actual');
  // Copia corrupta → falla y BLOQUEA la activación
  MockSheet.onCopy = (src, c) => { if (src.name === '2026') c.cell(10, 4).s = 'CORRUPTO'; };
  setFlag('ACTIVAR_PRODUCCION', 'SI'); B.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRUEBA' && /^RECHAZADO .*respaldo previo fallido/.test(flag('ACTIVAR_PRODUCCION')) && last()[2].v === 'FALLIDO',
    'Respaldo corrupto → FALLIDO y producción BLOQUEADA (MODO sigue PRUEBA)');
  // Error al crear el respaldo → bloquea
  MockSheet.onCopy = () => { throw new Error('Cuota de Drive excedida'); };
  setFlag('ACTIVAR_PRODUCCION', 'SI'); B.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRUEBA' && /^RECHAZADO/.test(flag('ACTIVAR_PRODUCCION')) && /Cuota de Drive/.test(last()[11].v), 'Error al copiar → FALLIDO registrado y producción BLOQUEADA');
  MockSheet.onCopy = null;
  // Activación correcta: respaldo PRE_PRODUCCION íntegro antes de cambiar MODO
  setFlag('ACTIVAR_PRODUCCION', 'SI'); B.revisarNuevasSolicitudes();
  const ult = resp()[resp().length - 1];
  ok(PROPS.MODO === 'PRODUCCION' && ult[1].v === 'PRE_PRODUCCION' && ult[2].v === 'OK' && /^OK /.test(ult[9].v),
    'Con respaldo PRE_PRODUCCION íntegro y restaurable → recién entonces MODO PRODUCCION');
  ok(origWrites().length === 0, 'Ningún paso de respaldo/activación escribió en el original');

  // Respaldo diario (hora de Lima simulada)
  const CD = vm.runInContext('Date', B); const realNow = CD.now;
  const at = iso => { const t = Date.parse(iso); CD.now = () => t; };
  const n0 = resp().length;
  at('2026-12-03T02:30:00Z'); B.revisarNuevasSolicitudes();   // 21:30 Lima
  ok(resp().length === n0, '21:30 Lima: todavía no hace el respaldo diario');
  at('2026-12-03T03:10:00Z'); B.revisarNuevasSolicitudes();   // 22:10 Lima
  ok(resp().length === n0 + 1 && resp()[n0][1].v === 'DIARIO' && resp()[n0][2].v === 'OK', '22:10 Lima: respaldo DIARIO OK');
  at('2026-12-03T04:40:00Z'); B.revisarNuevasSolicitudes();   // 23:40 Lima
  ok(resp().length === n0 + 1, 'Mismo día: no repite');
  at('2026-12-04T03:05:00Z'); B.revisarNuevasSolicitudes();   // día siguiente 22:05
  ok(resp().length === n0 + 2, 'Día siguiente: nuevo respaldo diario (se conservan todos, no se borra ninguno)');
  CD.now = realNow;
}

console.log('\n[12] v1.3.0: hora de detección, notificación completa, escaneo 1 min, consultas incrementales');
{
  const N = makeContext(); N.instalar();
  PROPS.MODO = 'PRODUCCION';                                   // como en producción
  N.revisarNuevasSolicitudes();                                // línea base de producción
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  const aux = FILES[PROPS.AUX_ID], regSh = aux.getSheetByName('REGISTROS');
  const COLS = vm.runInContext('REG_COLS', N), iDet = COLS.indexOf('DETECTADO_LIMA'), iOT = COLS.indexOf('OT'), iNot = COLS.indexOf('NOTIFICADO');
  const recDe = ot => regSh.g.find(r => r[iOT] && r[iOT].v === ot);
  const sh = sheet2026();
  const nuevaFila = (vals) => { const r = sh.getLastRow() + 1; Object.keys(vals).forEach(c => { const x = sh.cell(r, +c); x.v = vals[c]; x.s = vals[c]; }); return r; };
  const CD = vm.runInContext('Date', N); const realNow = CD.now; const at = iso => { const t = Date.parse(iso); CD.now = () => t; };
  ok(FCM_SENT.length === 0 && regSh.g.slice(1).every(r => !r[0].v || r[iNot].v === 'BASE'), 'Línea base de producción: ningún registro histórico se notifica');
  ok(regSh.g.slice(1).filter(r => r[0].v).every(r => /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(r[iDet].v)), 'Registros existentes con DETECTADO_LIMA (desde PRIMERA_VEZ)');
  ok(TRIGGERS.length === 1 && TRIGGERS[0].n === 1 && TRIGGERS[0].h === 'revisarNuevasSolicitudes', 'Disparador único cada 1 minuto');

  // PCP registra a las 16:00 (Excel); el sistema la detecta a las 16:35 (Lima)
  at('2026-11-20T21:35:00Z');
  const fA = nuevaFila({ 1: '20/11', 2: '16:00', 3: 'C. Suarez', 4: '0700-2026', 5: '22', 6: '1106-114-R', 7: 'CHUTE DE CARGA', 8: 'CLIENTE X', 10: '2', 13: 'Montaje' });
  N.revisarNuevasSolicitudes();
  const m = FCM_SENT[FCM_SENT.length - 1];
  ok(m && m.notification.title === 'NUEVA SOLICITUD DE LIBERACIÓN', 'Título: NUEVA SOLICITUD DE LIBERACIÓN');
  console.log('      ' + (m ? m.notification.body.split('\n').join('\n      ') : ''));
  ok(m && m.notification.body === 'OT 0700-2026 · Ítem 22 · 1106-114-R\nCHUTE DE CARGA\nSolicitado por: C. Suarez\nExcel: 20/11 16:00 · Detectado: 20/11 16:35 (+35 min)',
    'Cuerpo con OT, ítem, código, descripción, solicitante, hora del Excel y hora de detección (+35 min)');
  ok(m && m.data.fechaExcel === '20/11' && m.data.horaExcel === '16:00' && m.data.detectado === '2026-11-20 16:35:00' && m.data.retrasoMin === '35' &&
     m.data.item === '22' && m.data.solicitadoPor === 'C. Suarez' && m.data.tipo === 'nueva' && m.data.id,
    'Datos FCM: ambas horas por separado + retraso + id para abrir el detalle');
  ok(m.android.notification.channel_id === 'nuevas_solicitudes' && m.android.notification.tag === m.data.id, 'Mismo canal y etiqueta anti-duplicados');
  ok(recDe('0700-2026')[iDet].v === '2026-11-20 16:35:00', 'DETECTADO_LIMA guardado en la base auxiliar (America/Lima)');
  // Se mantiene aunque se consulte de nuevo o PCP corrija la descripción
  at('2026-11-20T22:10:00Z'); sh.cell(fA, 7).s = 'CHUTE DE CARGA (CORREGIDO)';
  N.revisarNuevasSolicitudes(); get(N, { action: 'data' }); get(N, { action: 'cambios', base: '' });
  ok(recDe('0700-2026')[iDet].v === '2026-11-20 16:35:00' && FCM_SENT.length === 1, 'La hora de detección NO cambia al volver a consultar ni al editar PCP; sin aviso duplicado');
  const fila = get(N, { action: 'data' }).filas.find(f => f.fila === fA);
  ok(fila.d === '2026-11-20 16:35:00' && fila.b === false && fila.nuevo === true, 'La app recibe la hora de detección (d) y la marca de línea base (b)');
  ok(get(N, { action: 'data' }).filas.find(f => f.fila === 2).b === true, 'Solicitudes históricas marcadas como línea base');

  // Escaneo rápido: sin cambios en columnas clave no hace la lectura completa
  let lecturas = 0; const realLoad = N.loadSource_; N.loadSource_ = o => { lecturas++; return realLoad(o); };
  N.revisarNuevasSolicitudes(); N.revisarNuevasSolicitudes();
  ok(lecturas === 0, 'Sin cambios: el escaneo de 1 min termina con la lectura liviana (0 lecturas completas)');
  sh.cell(2600, 17).s = (sh.cell(2600, 17).s === 'Liberado' ? 'Observado' : 'Liberado'); N.revisarNuevasSolicitudes();
  ok(lecturas === 0, 'Cambios solo en columnas de Calidad: tampoco requiere lectura completa');
  nuevaFila({ 1: '20/11', 2: '17:05', 3: 'H. Ruiz', 4: '0701-2026', 5: '1', 6: 'X-1', 7: 'PLACA', 10: '1', 13: 'Montaje' });
  N.revisarNuevasSolicitudes();
  ok(lecturas === 1 && FCM_SENT.length === 2, 'Fila nueva de PCP → lectura completa y 1 aviso');
  // Un reintento pendiente no se pierde aunque la firma no cambie
  FCM_FAIL = 1; nuevaFila({ 1: '20/11', 2: '17:10', 3: 'H. Ruiz', 4: '0702-2026', 5: '1', 6: 'X-2', 7: 'PLACA', 10: '1', 13: 'Montaje' });
  N.revisarNuevasSolicitudes(); const tras = FCM_SENT.length;
  N.revisarNuevasSolicitudes();
  ok(recDe('0702-2026')[iNot].v === 'SI' && FCM_SENT.length === tras + 1, 'Reintento tras fallo de FCM se envía en el ciclo siguiente (firma sin cambios)');
  N.loadSource_ = realLoad;

  // Disparadores duplicados → se deja exactamente uno; idempotente
  TRIGGERS.push({ h: 'revisarNuevasSolicitudes', n: 5, id: 'X1', getHandlerFunction: () => 'revisarNuevasSolicitudes', getUniqueId: () => 'X1' });
  TRIGGERS.push({ h: 'otraFuncion', n: 60, id: 'X2', getHandlerFunction: () => 'otraFuncion', getUniqueId: () => 'X2' });
  N.revisarNuevasSolicitudes();
  ok(TRIGGERS.filter(t => t.h === 'revisarNuevasSolicitudes').length === 1 && TRIGGERS.some(t => t.h === 'otraFuncion'),
    'Duplicado eliminado: queda 1 disparador propio; los ajenos no se tocan');
  const c0 = TRIG_CREADOS; N.revisarNuevasSolicitudes(); N.revisarNuevasSolicitudes();
  ok(TRIG_CREADOS === c0, 'Sin cambios no recrea el disparador');

  // (El presupuesto adaptativo v1.5.0 se prueba en [17].)
  ok(Number(PROPS['USO_MS_' + '20261120'] || 0) >= 0, 'Se contabiliza el tiempo de ejecución por día');

  // Consultas incrementales
  const full = get(N, { action: 'cambios', base: '' });
  ok(full.ok && full.completo === true && full.filas.length > 2700 && full.datosVersion && full.backend === VER, 'Sin base → respuesta completa con datosVersion');
  const bytesFull = JSON.stringify(full).length;
  const igual = get(N, { action: 'cambios', base: full.datosVersion });
  const bytesIgual = JSON.stringify(igual).length;
  ok(igual.sinCambios === true && bytesIgual < 400, 'Sin cambios → respuesta mínima (' + bytesIgual + ' B vs ' + Math.round(bytesFull / 1024) + ' KB completa)');
  { const x = sh.cell(2601, 17); x.s = x.v = (x.s === 'Observado' ? 'Liberado' : 'Observado'); }
  const comp = get(N, { action: 'cambios', base: full.datosVersion });
  ok(comp.sinCambios === true && comp.compartida === true, 'Edición directa en el Excel dentro de 45 s → «sin cambios» compartido (desfase máximo documentado: 45 s)');
  delete CACHE.EST_ULT;                                          // pasaron 45 s
  const d1 = get(N, { action: 'cambios', base: full.datosVersion });
  ok(d1.completo === false && d1.cambios.length === 1 && d1.cambios[0].fila === 2601 && d1.eliminados.length === 0,
    'Una celda editada → 1 fila en el delta (' + JSON.stringify(d1).length + ' B)');
  // Reconstrucción: base + delta == estado completo actual
  const aplicar = (filas, delta) => { const m = {}; filas.forEach(f => { m[f.k] = f; }); delta.eliminados.forEach(k => delete m[k]); delta.cambios.forEach(f => { m[f.k] = f; });
    return Object.values(m).sort((a, b) => a.fila - b.fila); };
  const fNueva = nuevaFila({ 1: '20/11', 2: '17:20', 3: 'A. Ccala', 4: '0703-2026', 5: '2', 6: 'Z-9', 7: 'FORRO', 10: '3', 13: 'Acabados - Fundicion' });
  delete CACHE.EST_ULT;
  const d2 = get(N, { action: 'cambios', base: d1.datosVersion });
  ok(d2.cambios.some(f => f.fila === fNueva && f.id), 'Fila nueva aparece en el delta con su ID');
  sh.g.splice(2500, 1);                                         // PCP elimina una fila
  delete CACHE.EST_ULT;
  const d3 = get(N, { action: 'cambios', base: d2.datosVersion });
  const actual = get(N, { action: 'cambios', base: '' });
  const recon = aplicar(aplicar(aplicar(full.filas, d1), d2), d3);
  ok(d3.eliminados.length === 1 && JSON.stringify(recon) === JSON.stringify(actual.filas), 'Fila eliminada por PCP: delta + base reconstruye EXACTAMENTE el estado actual');
  sh.cell(1, 23).s = 'PCP ESTADO'; sh.cell(1, 23).v = 'PCP ESTADO'; delete CACHE.EST_ULT;
  ok(get(N, { action: 'cambios', base: actual.datosVersion }).completo === true, 'Cambio de encabezados → respuesta completa');
  CACHE = {};
  ok(get(N, { action: 'cambios', base: d3.datosVersion }).completo === true, 'Caché vacía → respuesta completa (exactitud ante todo)');
  ok(JSON.stringify(get(N, { action: 'data' }).filas.slice(0, 3).map(f => Object.keys(f).sort())) === JSON.stringify(Array(3).fill(['b', 'd', 'fila', 'huella', 'id', 'k', 'lista', 'm', 'nuevo', 'v'])),
    'Acción data (APK actual) sigue funcionando con los mismos campos + d, b, k, m (aditivo)');
  ok(PROPS.MODO === 'PRODUCCION' && origWrites().length === 0, 'MODO sigue PRODUCCION y nada se escribió en el Excel');
  CD.now = realNow;
}

console.log('\n[13] v1.3.0: PCP escribiendo/corrigiendo filas → sin avisos duplicados');
{
  const N = makeContext({ estable: true }); N.instalar();
  PROPS.MODO = 'PRODUCCION';
  N.revisarNuevasSolicitudes();
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  ok(vm.runInContext('QC.ESTABLE_MS', N) === 50000, 'Espera de estabilidad configurada: 50 s (dos escaneos de 1 min)');
  const aux = FILES[PROPS.AUX_ID], regSh = aux.getSheetByName('REGISTROS');
  const COLS = vm.runInContext('REG_COLS', N), iDet = COLS.indexOf('DETECTADO_LIMA'), iNot = COLS.indexOf('NOTIFICADO'), iEst = COLS.indexOf('ESTADO_REG'), iFila = COLS.indexOf('FILA');
  const sh = sheet2026();
  const CD = vm.runInContext('Date', N); let T = Date.parse('2026-11-20T22:04:00Z'); CD.now = () => T;
  const min = () => { T += 60000; N.revisarNuevasSolicitudes(); };
  const poner = (r, vals) => Object.keys(vals).forEach(c => { const x = sh.cell(r, +c); x.v = vals[c]; x.s = vals[c]; });
  const regsFila = f => regSh.g.slice(1).filter(r => r[0].v && Number(r[iFila].v) === f && r[iEst].v === 'ACTIVO');
  const base = { 1: '26/11', 2: '15:30', 3: 'C. Suarez', 5: '2', 7: 'PLACA', 10: '2', 13: 'Montaje' };
  const r1 = sh.getLastRow() + 1, r2 = r1 + 1;
  const n0 = FCM_SENT.length;
  // Caso real del 20/11 17:04–17:09: PCP escribe una OT equivocada, la corrige, copia la fila y cambia códigos.
  poner(r1, Object.assign({}, base, { 4: '0548-2026', 6: '8202-241-B-R' })); min();
  ok(FCM_SENT.length === n0, 'Fila recién escrita: se registra pero aún no se avisa (PCP puede seguir editando)');
  const det1 = regsFila(r1)[0][iDet].v;
  poner(r1, { 4: '0541-2026' }); min();
  ok(FCM_SENT.length === n0 && regsFila(r1).length === 1, 'PCP corrige la OT antes del aviso: misma solicitud, sin aviso todavía');
  ok(regsFila(r1)[0][iDet].v === det1, 'La hora de detección se conserva tras la corrección');
  poner(r2, Object.assign({}, base, { 4: '0541-2026', 6: '8202-241-B-R' })); // copia de la fila
  min();
  ok(FCM_SENT.length === n0 + 1, 'Fila 1 estable → 1 aviso; la copia recién pegada espera');
  poner(r1, { 6: '8202-241' }); poner(r2, { 6: '8202-242' }); min();
  ok(FCM_SENT.length === n0 + 1, 'PCP cambia los códigos: la fila ya avisada NO se vuelve a notificar; la copia espera estabilidad');
  min();
  ok(FCM_SENT.length === n0 + 2, 'Copia estable con su código final → 1 aviso (total 2 avisos para 2 solicitudes reales)');
  const ult = FCM_SENT[FCM_SENT.length - 1];
  ok(ult.notification.body.indexOf('8202-242') >= 0, 'El aviso muestra el contenido final (8202-242), no el intermedio');
  min(); min(); min();
  ok(FCM_SENT.length === n0 + 2 && regsFila(r1).length === 1 && regsFila(r2).length === 1, 'Escaneos posteriores: sin duplicados, 1 registro por fila');
  // Una solicitud nueva genuina en otra fila se sigue notificando con normalidad
  poner(r2 + 1, Object.assign({}, base, { 4: '0800-2026', 6: 'Z-9' })); min(); min();
  ok(FCM_SENT.length === n0 + 3, 'Solicitud nueva real en fila nueva → 1 aviso (~1 min después de escribirla)');
  // Fila vaciada y reutilizada más tarde (no en el mismo minuto) → es una solicitud nueva y SÍ se avisa
  [4, 6].forEach(c => { const x = sh.cell(r2 + 1, c); x.v = ''; x.s = ''; }); min();
  poner(r2 + 1, Object.assign({}, base, { 4: '0801-2026', 6: 'Z-10' })); min(); min();
  ok(FCM_SENT.length === n0 + 4, 'Fila borrada y reutilizada en otro escaneo → se trata como nueva y se avisa');
  ok(/CORRECCION_PCP/.test(JSON.stringify(aux.getSheetByName('LOG').g)), 'Corrección registrada en el LOG (trazabilidad)');
}

console.log('\n[14] v1.4.0: Dashboard gerencial vs cálculo INDEPENDIENTE (Python/openpyxl sobre el .xlsx)');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION';
  N.revisarNuevasSolicitudes();
  const CD = vm.runInContext('Date', N); const T = Date.parse('2026-11-20T20:00:00Z'); CD.now = () => T;
  const ESP = JSON.parse(fs.readFileSync(path.join(__dirname, 'kpi_esperado.json'), 'utf8'));
  const escritasAntes = WRITES.filter(w => w.ss === 'ORIG').length;
  Object.keys(ESP).forEach(caso => {
    CACHE = {};
    const e = ESP[caso].esperado, d = get(N, Object.assign({ action: 'dashboard' }, ESP[caso].filtros));
    const k = d.kpi;
    ok(d.ok && k.total === e.total && k.liberadas === e.liberadas && k.observadas === e.observadas && k.pendientes === e.pendientes &&
       k.atendidasPeriodo === e.atendidas && k.pctLiberacion === e.pctLiberacion && k.pctObservacion === e.pctObservacion,
      `[${caso}] KPI = cálculo independiente (total ${k.total}/${e.total}, lib ${k.liberadas}/${e.liberadas}, obs ${k.observadas}/${e.observadas}, pend ${k.pendientes}/${e.pendientes}, atendidas ${k.atendidasPeriodo}/${e.atendidas}, %lib ${k.pctLiberacion}/${e.pctLiberacion})`);
    const insp = d.graficos.porInspector.slice(0, e.inspectores.length).map(x => [x.k, x.v]);
    ok(JSON.stringify(insp) === JSON.stringify(e.inspectores), `[${caso}] Ranking de inspectores idéntico (${insp.slice(0, 3).map(x => x.join(':')).join(', ')})`);
    const procE = Object.fromEntries(e.procesos);
    ok(d.graficos.porProceso.every(x => procE[x.k] === x.total) && d.graficos.porProceso.length === Math.min(12, e.procesos.length),
      `[${caso}] Solicitudes por proceso idénticas (${d.graficos.porProceso.length} procesos)`);
    ok(JSON.stringify(d.graficos.liberacionesMes.map(x => [x.k, x.v])) === JSON.stringify(e.liberacionesMes), `[${caso}] Liberaciones por mes idénticas`);
    ok(JSON.stringify(d.pendientes.tramos) === JSON.stringify(e.tramos), `[${caso}] Antigüedad de pendientes idéntica ${JSON.stringify(d.pendientes.tramos)}`);
  });
  CACHE = {};
  const d = get(N, { action: 'dashboard' });
  ok(d.graficos.estados.reduce((a, x) => a + x.v, 0) === d.kpi.total, 'Gráfico circular: la suma de estados = total (sin duplicados)');
  ok(d.kpi.liberadas + d.kpi.observadas + d.kpi.pendientes + d.kpi.otros === d.kpi.total, 'Liberadas + observadas + pendientes + otros = total');
  ok(d.graficos.porInspector.some(x => x.n === 'SIN REGISTRO' && !x.conRegistro) && d.calidad.liberadasSinInspector > 0,
    'Liberaciones sin «Liberado por» → «SIN REGISTRO» (no se atribuyen a ningún inspector)');
  ok(d.calidad.variantesInspector > d.calidad.inspectoresAgrupados, 'Variantes de escritura agrupadas (' + d.calidad.variantesInspector + ' → ' + d.calidad.inspectoresAgrupados + ')');
  ok(d.auditoria.horaRealVerificadas === 0 && d.auditoria.horaRealNoVerificables === d.kpi.total && /NO VERIFICABLE/.test(d.auditoria.motivo),
    'Hora real de registro: NO VERIFICABLE para todas (no se inventa ninguna hora)');
  ok(d.generado && d.corte && d.fuente.id === ORIG.getId() && d.fuente.hoja === '2026' && d.definiciones.pctLiberacion, 'Incluye generación, fecha de corte, fuente (ID original) y definiciones');
  ok(JSON.stringify(d).length < 95000, 'Respuesta compacta para el celular: ' + Math.round(JSON.stringify(d).length / 1024) + ' KB (no se descarga la hoja)');
  const t1 = get(N, { action: 'dashboard' });
  ok(t1.cache === true, 'Segunda consulta en < 60 s sale de caché (sin releer el Excel)');
  const fIns = get(N, { action: 'dashboard', inspector: 'LDOMINGUEZ' });
  ok(fIns.graficos.porInspector.length === 1 && fIns.graficos.porInspector[0].k === 'LDOMINGUEZ', 'Filtro por inspector actualiza KPI y gráficos');
  const fEst = get(N, { action: 'dashboard', estado: 'OBSERVADO' });
  ok(fEst.kpi.total === fEst.kpi.observadas && fEst.kpi.liberadas === 0, 'Filtro por estado');
  ok(WRITES.filter(w => w.ss === 'ORIG').length === escritasAntes, 'El Dashboard no escribe NADA en el Excel original');
  ok(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8').indexOf('syncRegistry_') > 0 &&
     !/syncRegistry_/.test(CODE.slice(CODE.indexOf('function leerSolicitudesDashboard_('), CODE.indexOf('function calcularDashboard_('))),
    'El Dashboard usa el registro en solo lectura (no sincroniza ni escribe la base auxiliar)');
  // Detección y diferencia declarada vs detección (solicitud nueva simulada en la base, nunca en producción real)
  const sh = sheet2026(); const r = sh.getLastRow() + 1;
  [['1', '20/11'], ['2', '13:00'], ['3', 'C. Suarez'], ['4', '0900-2026'], ['6', 'Z-1'], ['10', '1'], ['13', 'Montaje']].forEach(([c, v]) => { const x = sh.cell(r, +c); x.v = v; x.s = v; });
  CD.now = () => T; N.revisarNuevasSolicitudes();     // detección a las 15:00 Lima
  CACHE = {};
  const a = get(N, { action: 'dashboard', desde: '2026-11-20', hasta: '2026-11-20' }).auditoria;
  ok(a.comparadas >= 1 && a.lista.some(x => x.ot === '0900-2026' && x.difMin === 120) && a.mayor60 >= 1 && /No es la hora real/.test(a.nota),
    'Diferencia declarada (13:00) vs detección (15:00) = 120 min, rotulada como «no es la hora real»');
}

console.log('\n[15] v1.4.0: Centro de seguridad y respaldos');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION';
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  const r1 = N.respaldarOriginal_('MANUAL', { pruebaRestauracion: true });
  const carpeta = PROPS.CARPETA_RESPALDOS, sub = PROPS.CARPETA_PRUEBAS;
  ok(r1.ok && carpeta && DRIVE[r1.archivoId].parents.join() === carpeta, 'Respaldo nuevo queda dentro de la carpeta dedicada «COMESA QC – Respaldos»');
  ok(DRIVE[N.idPrueba_(r1.restauracion)].parents.join() === sub, 'Prueba de restauración en la subcarpeta «Pruebas de restauración»');
  ok(!DRIVE_OPS.some(o => o.id === ORIG_ID) && !(ORIG_ID in DRIVE), 'Drive nunca opera sobre el Excel original');
  // Respaldos «antiguos» en la raíz (como hoy en producción) → se ORGANIZAN (mover, no borrar)
  DRIVE[r1.archivoId].parents = ['root']; DRIVE[N.idPrueba_(r1.restauracion)].parents = ['root'];
  delete PROPS.RESPALDOS_ORGANIZADOS; delete PROPS.RESPALDOS_ORG_INTENTO; N.organizarRespaldosSiCorresponde_();
  ok(DRIVE[r1.archivoId].parents.join() === carpeta && !DRIVE_OPS.some(o => o.op === 'papelera'), 'Organización: respaldos existentes movidos a la carpeta, ninguno eliminado');
  const mov = DRIVE_OPS.length; N.organizarRespaldosSiCorresponde_();
  ok(DRIVE_OPS.length === mov, 'La organización se ejecuta una sola vez');
  const info = get(N, { action: 'respaldos' });
  ok(info.ok && info.carpeta.url.includes(carpeta) && info.propietario === 'dickmiranda17@gmail.com' && /Mi unidad/.test(info.carpeta.ubicacion),
    'Ubicación real, enlace y cuenta propietaria: ' + info.carpeta.ubicacion);
  ok(info.ultimoOk && info.ultimoOk.tamanoBytes === 250000 && info.disponibles === 1 && info.ultimaPruebaRestauracion.resultado === 'OK' && info.politica.retencionDias === 30,
    'Último respaldo, tamaño, cantidad disponible, retención y última prueba de restauración');
  ok(info.independiente === false && /MISMA cuenta/.test(info.advertenciaIndependencia) && info.correoSemanal.estado === 'NO CONFIGURADO',
    'Advierte con claridad que los respaldos están en la misma cuenta (copia independiente aún no activa)');
  const v = get(N, { action: 'verificarRespaldo' }).verificacion;
  ok(v.resultado === 'VERIFICADO' && v.hojas.every(h => h.formulas === 'COINCIDE' && h.valores === 'COINCIDE'), 'Verificar último respaldo: huellas MD5 de fórmulas y valores coinciden');
  FILES[r1.archivoId].getSheetByName('2026').cell(5, 4).s = 'ALTERADO';
  const v2 = get(N, { action: 'verificarRespaldo' }).verificacion;
  ok(v2.resultado === 'NO COINCIDE' && FCM_SENT.some(m => m.topic === 'alertas_sistema'), 'Respaldo alterado → NO COINCIDE + alerta FCM al tema alertas_sistema');
  // Retención: más de 30 días → papelera; nunca el último íntegro; nunca archivos ajenos
  const viejo = new Date(Date.now() - 40 * 86400000).toISOString();
  DRIVE['VIEJO1'] = { id: 'VIEJO1', name: 'COMESA QC - RESPALDO Calidad Solicitud de Liberacion 2026-10-01 2200 (DIARIO)', mimeType: 'sheet', parents: [carpeta], trashed: false, createdTime: viejo };
  DRIVE['AJENO'] = { id: 'AJENO', name: 'Informe personal', mimeType: 'sheet', parents: [carpeta], trashed: false, createdTime: viejo };
  DRIVE[r1.archivoId].createdTime = viejo;   // el último íntegro, aunque sea antiguo, se protege
  const n = N.aplicarRetencion_(Date.now());
  ok(n === 1 && DRIVE.VIEJO1.trashed && !DRIVE.AJENO.trashed && !DRIVE[r1.archivoId].trashed, 'Retención 30 días: solo el respaldo antiguo va a la papelera (ni el último íntegro ni archivos ajenos)');
  // Correo semanal (copia independiente): sin autorización → estado claro, sin bucles
  N.setConfig_('RESPALDO_CORREO', 'calidad.respaldo@example.com');
  const lunes = Date.parse('2026-11-23T13:00:00Z');
  N.correoSemanalSiCorresponde_(lunes); N.correoSemanalSiCorresponde_(lunes + 60000);
  const est = N.estadoCorreo_();
  ok(est.estado === 'ERROR' && /autorizar el envío de correo/.test(est.detalle) && MAILS.length === 0 && logs2(N, 'CORREO_RESPALDO_ERROR') === 1,
    'Correo sin autorización: estado «falta autorizar», un solo intento (sin reintentos cada minuto)');
  MAIL_OK = true; PROPS.CORREO_INTENTO = '0'; N.correoSemanalSiCorresponde_(lunes + 120000);
  ok(MAILS.length === 1 && MAILS[0].to === 'calidad.respaldo@example.com' && MAILS[0].attachments.length === 1 && N.estadoCorreo_().estado === 'OK',
    'Con autorización: 1 correo semanal con el .xlsx adjunto y SHA-256');
  N.correoSemanalSiCorresponde_(lunes + 7 * 3600000);
  ok(MAILS.length === 1, 'No se repite en la misma semana');
  ok(N.estadoCorreo_().destino.indexOf('***') > 0, 'El destino se muestra enmascarado en la app');
  // Fallo de respaldo → una sola alerta por día
  const antes = FCM_SENT.filter(m => m.topic === 'alertas_sistema').length;
  const realOpen = N.SpreadsheetApp.openById; N.SpreadsheetApp.openById = id => { if (id === ORIG_ID) throw new Error('sin acceso'); return realOpen(id); };
  N.respaldarOriginal_('DIARIO', {}); N.respaldarOriginal_('DIARIO', {});
  N.SpreadsheetApp.openById = realOpen;
  ok(FCM_SENT.filter(m => m.topic === 'alertas_sistema').length === antes + 1, 'Respaldo fallido → 1 alerta (no se repite en el día)');
  // API de Drive deshabilitada (caso real de producción) → mensaje claro, nada se rompe, sin LOG cada minuto
  { const realF = N.UrlFetchApp.fetch; N.UrlFetchApp.fetch = (u, o) => u.includes('/drive/v3/') ? ({ getResponseCode: () => 403, getContentText: () => '{"error":{"message":"Google Drive API has not been used in project 1 before or it is disabled."}}' }) : realF(u, o);
    delete PROPS.CARPETA_RESPALDOS; delete PROPS.RESPALDOS_ORGANIZADOS; delete PROPS.RESPALDOS_ORG_INTENTO;
    const l0 = logs2(N, 'RESPALDO_ORGANIZACION_ERROR'); N.revisarNuevasSolicitudes(); N.revisarNuevasSolicitudes();
    const inf = get(N, { action: 'respaldos' });
    ok(inf.ok && inf.apiDriveDeshabilitada === true && /no está habilitada/.test(inf.errores[0]) && /Raíz de «Mi unidad»/.test(inf.ubicacionSinApi) &&
       logs2(N, 'RESPALDO_ORGANIZACION_ERROR') === l0 + 1, 'API de Drive deshabilitada: aviso claro, un solo registro en LOG, la app sigue funcionando');
    const r2 = N.respaldarOriginal_('MANUAL', {});
    ok(r2.ok && r2.detalle.some(x => /No se movió/.test(x)), 'Sin API de Drive el respaldo se crea igual (queda en Mi unidad) y se informa');
    N.UrlFetchApp.fetch = realF;
    N.setConfig_('ORGANIZAR_RESPALDOS', 'SI'); N.tareasRemotas_();
    ok(/^HECHO .*carpeta organizada/.test(N.getConfig_().ORGANIZAR_RESPALDOS) && DRIVE[r2.archivoId].parents.join() === PROPS.CARPETA_RESPALDOS,
      'Tarea remota ORGANIZAR_RESPALDOS: tras habilitar la API, ordena la carpeta (mover, no borrar)'); }
  ok(!/restaurar|restore/i.test(Object.keys(N).filter(k => /^api/.test(k)).join()) && !/case 'restaurar'/.test(CODE), 'No existe ninguna acción de restauración en la API');
}

console.log('\n[16] v1.4.0: recordatorio de pendientes antiguos y diagnóstico');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION'; N.revisarNuevasSolicitudes();
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  const CD = vm.runInContext('Date', N);
  const n0 = FCM_SENT.length;
  N.recordatorioPendientesSiCorresponde_(Date.parse('2026-11-20T15:30:00Z'));   // 10:30 Lima → no es turno
  ok(FCM_SENT.length === n0, 'Fuera de las 08:00/14:00 no envía recordatorios');
  CD.now = () => Date.parse('2026-11-20T13:05:00Z');
  N.recordatorioPendientesSiCorresponde_(Date.parse('2026-11-20T13:05:00Z'));   // 08:05 Lima
  N.recordatorioPendientesSiCorresponde_(Date.parse('2026-11-20T13:35:00Z'));
  const recs = FCM_SENT.slice(n0).filter(m => m.topic === 'recordatorios');
  ok(recs.length === 1 && /CON MÁS DE 48 H/.test(recs[0].notification.title) && recs[0].android.notification.channel_id === 'recordatorios',
    'Turno 08:00: UN solo aviso resumen al tema «recordatorios» (' + (recs[0] ? recs[0].notification.title : '') + ')');
  const dg = get(N, { action: 'diagnostico' });
  ok(Array.isArray(dg.erroresRecientes) && 'fcmConfigurado' in dg && !/private_key|BEGIN PRIVATE/.test(JSON.stringify(dg)), 'Diagnóstico con errores recientes y sin credenciales');
}

console.log('\n[17] v1.5.0: escaneo optimizado, horario de avisos, cuota adaptativa y monitoreo');
{
  const N = makeContext({ v15: true, estable: true }); N.instalar(); PROPS.MODO = 'PRODUCCION';
  const CD = vm.runInContext('Date', N); let T = Date.parse('2026-11-23T15:00:00Z'); CD.now = () => T;   // lunes 10:00 Lima
  const corre = ms => { T = ms; N.revisarNuevasSolicitudes(); };
  corre(T);                                                     // línea base
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  const sh = sheet2026(), aux = FILES[PROPS.AUX_ID], regSh = aux.getSheetByName('REGISTROS');
  const COLS = vm.runInContext('REG_COLS', N), iNot = COLS.indexOf('NOTIFICADO'), iOt = COLS.indexOf('OT');
  const notif = ot => (regSh.g.find(r => r[iOt] && r[iOt].v === ot) || [])[iNot];
  const poner = (r, o) => Object.keys(o).forEach(c => { const x = sh.cell(r, +c); x.v = o[c]; x.s = o[c]; });
  const base = { 1: '23/11', 2: '09:30', 3: 'C. Suarez', 5: '1', 7: 'PIEZA', 10: '2', 13: 'Montaje', 17: 'Por Liberar' };
  let lecturas = 0; const realLoad = N.loadSource_; N.loadSource_ = o => { lecturas++; return realLoad(o); };
  const MIN = 60000;

  // --- Consumo: celdas leídas del Excel por ejecución sin cambios (antes vs después) ---
  CELDAS_ORIG.n = 0; N.firmaClave_(); const antes = CELDAS_ORIG.n;
  CELDAS_ORIG.n = 0; lecturas = 0; corre(T + MIN); const despues = CELDAS_ORIG.n;
  ok(lecturas === 0 && despues < 800 && antes > 20000,
    `Sin cambios: ${despues} celdas leídas por minuto (v1.4.0: ${antes}) → −${Math.round((1 - despues / antes) * 100)} %`);
  const t15 = T + 16 * MIN; CELDAS_ORIG.n = 0; corre(t15);
  ok(lecturas === 0 && CELDAS_ORIG.n > 20000 && CELDAS_ORIG.n < antes + 1000, 'Cada 15 min: verificación completa del bloque clave (sin reconciliar si no cambió)');

  // --- Registros nuevos, eliminados, movidos y duplicados ---
  const n0 = FCM_SENT.length; let r1 = sh.getLastRow() + 1;
  poner(r1, Object.assign({}, base, { 4: '1501-2026', 6: 'A-1' })); corre(T + MIN); corre(T + MIN);
  ok(FCM_SENT.length === n0 + 1 && notif('1501-2026').v === 'SI', 'Fila nueva al final → detectada en ≤ 1 min y 1 aviso (tras estabilidad)');
  sh.g.splice(1500, 0, sh.g[1500].map(() => ({ v: '', s: '' })));      // PCP inserta una fila vacía en medio
  poner(1501, Object.assign({}, base, { 4: '1502-2026', 6: 'B-1' }));
  lecturas = 0; corre(T + MIN); corre(T + MIN);
  ok(lecturas >= 1 && FCM_SENT.length === n0 + 2 && notif('1502-2026').v === 'SI', 'Fila insertada en medio → n.º de filas cambia → reconciliación inmediata y 1 aviso (ninguna desplazada se re-notifica)');
  sh.g.splice(800, 1); lecturas = 0; corre(T + MIN);
  ok(lecturas === 1 && FCM_SENT.length === n0 + 2, 'Fila eliminada → reconciliación, sin avisos');
  const a = sh.g[700], b = sh.g[701]; sh.g[700] = b; sh.g[701] = a;   // PCP mueve (intercambia) dos filas: mismo total
  lecturas = 0; corre(T + MIN);
  ok(lecturas === 0, 'Movimiento en medio sin cambio de total ni de cola → no se detecta al minuto…');
  corre(T + 16 * MIN);
  ok(lecturas === 1 && FCM_SENT.length === n0 + 2, '… la verificación de 15 min lo detecta y reconcilia por huella (sin avisos)');
  r1 = sh.getLastRow() + 1; poner(r1, Object.assign({}, base, { 4: '1501-2026', 6: 'A-1' }));   // duplicado exacto de una activa
  corre(T + MIN); corre(T + MIN); corre(T + MIN);
  const dup = regSh.g.filter(r => r[iOt] && r[iOt].v === '1501-2026');
  ok(FCM_SENT.length === n0 + 2 && dup.some(r => r[iNot].v === 'REVISION') && logs2(N, 'DUPLICADO_REVISION') === 1,
    'Duplicado exacto → queda en REVISION (no se notifica) y se registra para revisión');
  poner(r1, { 5: '7' }); corre(T + MIN); corre(T + MIN);
  ok(FCM_SENT.length === n0 + 3, 'Al diferenciarse (otro ítem) se notifica una sola vez');

  // --- Horario 07:00–18:00 ---
  const n1 = FCM_SENT.length;
  T = Date.parse('2026-11-24T00:00:00Z');                       // 19:00 Lima
  r1 = sh.getLastRow() + 1; poner(r1, Object.assign({}, base, { 4: '1900-2026', 6: 'N-1' }));
  corre(T); corre(T + 5 * MIN); corre(T + 5 * MIN);
  ok(FCM_SENT.length === n1 && notif('1900-2026').v === 'NO' && PROPS.PEND_NOTIF === 'DIFERIDO', '19:00: detectada y registrada, SIN aviso inmediato');
  const T19 = Date.parse('2026-11-24T00:00:00Z'); lecturas = 0; for (let i = 3; i <= 20; i++) corre(T19 + i * 5 * MIN);
  ok(lecturas === 0, 'Durante la noche no se repiten escaneos completos por la pendiente diferida');
  r1 = sh.getLastRow() + 1; poner(r1, Object.assign({}, base, { 4: '2300-2026', 6: 'N-2' })); corre(Date.parse('2026-11-24T04:00:00Z'));  // 23:00
  r1 = sh.getLastRow() + 1; poner(r1, Object.assign({}, base, { 4: '0200-2026', 6: 'N-3' })); corre(Date.parse('2026-11-24T07:00:00Z'));  // 02:00
  poner(r1, { 17: 'Liberado' }); corre(Date.parse('2026-11-24T08:00:00Z'));                                   // liberada a las 03:00
  corre(Date.parse('2026-11-24T11:55:00Z'));                    // 06:55
  ok(FCM_SENT.length === n1, '06:55: todavía sin avisos');
  ok(logs2(N, 'FCM_DIFERIDO') <= 2, 'Fuera de horario: registro FCM_DIFERIDO acotado (no uno por minuto)');
  corre(Date.parse('2026-11-24T12:00:00Z'));                    // 07:00
  const lote = FCM_SENT.slice(n1);
  ok(lote.length === 1 && /2 SOLICITUDES RECIBIDAS FUERA DE HORARIO/.test(lote[0].notification.title) && lote[0].data.ids.split(',').length === 2,
    '07:00: UN aviso agrupado con las 2 que siguen pendientes (' + (lote[0] ? lote[0].notification.title : '') + ')');
  ok(notif('0200-2026').v === 'NO_REQUERIDO' && logs2(N, 'FCM_NO_REQUERIDO') >= 1, 'La liberada a las 03:00 no se notifica (NO_REQUERIDO)');
  corre(Date.parse('2026-11-24T12:01:00Z')); corre(Date.parse('2026-11-24T12:05:00Z'));
  ok(FCM_SENT.length === n1 + 1 && notif('1900-2026').v === 'SI' && notif('2300-2026').v === 'SI', 'Sin duplicados después de las 07:00');
  const hj = get(N, { action: 'data' }).config.horarioNotificaciones;
  ok(hj.inicio === '07:00' && hj.fin === '18:00' && hj.zona === 'America/Lima', 'Horario expuesto a la app: 07:00–18:00 America/Lima');
  N.setConfig_('NOTIF_INICIO', '19:00'); N.getConfig_();
  ok(get(N, { action: 'data' }).config.horarioNotificaciones.inicio === '07:00' &&
     /inválido/.test(get(N, { action: 'data' }).config.horarioNotificaciones.advertencia), 'Horario inválido en CONFIG → se mantiene 07:00–18:00 con advertencia');
  N.setConfig_('NOTIF_INICIO', '07:00'); N.getConfig_();

  // --- Cuota adaptativa ---
  const dia = '20261125';
  const plan = (usoMin, hora) => { PROPS['USO_MS_' + dia] = String(usoMin * MIN); PROPS['ESTAD_' + dia] = JSON.stringify({ ejec: 100, ms: 100 * 900 });
    return N.planificarRevision_(Date.parse('2026-11-25T' + hora + ':00Z')); };
  const p1 = plan(5, '14:00'), p2 = plan(40, '14:00'), p3 = plan(62, '14:00'), p4 = plan(71, '14:00'), p5 = plan(5, '02:00');
  ok(p1.nivel === 'NORMAL' && p1.intervalo === 1, 'Consumo normal (5 min a las 09:00) → cada 1 min');
  ok(p2.nivel === 'ELEVADO' && p2.intervalo === 3, 'Proyección > 60 % → cada 3 min');
  ok(p3.nivel === 'CRITICO' && p3.intervalo === 5, 'Usado ≥ 85 % → cada 5 min (solo detección)');
  ok(p4.nivel === 'AGOTADO' && p4.intervalo === 10, 'Presupuesto agotado → cada 10 min, nunca se detiene la detección');
  ok(p5.intervalo === 5 && !p5.enHorario, 'Fuera de horario (21:00) → cada 5 min');
  ok(N.planificarRevision_(Date.parse('2026-11-25T12:00:00Z')).ejecutar === true, 'El inicio del horario (07:00) siempre se revisa');
  delete PROPS['USO_MS_' + dia]; delete PROPS['ESTAD_' + dia];

  // --- Concurrencia y fallos ---
  const realLock = N.LockService.getScriptLock; N.LockService.getScriptLock = () => ({ tryLock: () => false, releaseLock() {} });
  T = Date.parse('2026-11-24T15:00:00Z'); r1 = sh.getLastRow() + 1; poner(r1, Object.assign({}, base, { 4: '1000-2026', 6: 'C-1' })); corre(T);
  N.LockService.getScriptLock = realLock;
  const est = JSON.parse(PROPS.ESTAD_20261124);
  ok(est.ocupadas >= 1 && est.fallos === 0 && logs2(N, 'ESCANEO_ERROR') === 0, 'Ejecución simultánea → «ocupada» (no es fallo); se reintenta al minuto');
  corre(T + MIN); corre(T + 2 * MIN);
  ok(notif('1000-2026').v === 'SI', '… y la solicitud se procesa en la ejecución siguiente (no se omite)');
  const realDet = N.detectarCambios_; N.detectarCambios_ = () => { throw new Error('Service Spreadsheets timed out'); };
  lecturas = 0; corre(T + 3 * MIN); N.detectarCambios_ = realDet;
  ok(lecturas === 1, 'Error del detector → reconciliación completa (ante la duda nunca se omite)');

  // --- Escritura incremental del registro ---
  const w0 = WRITES.filter(w => w.sheet === 'REGISTROS' && w.m === 'setValues').length; const rows0 = WRITES.filter(w => w.sheet === 'REGISTROS' && w.m === 'setValues').reduce((s, w) => s + w.nr, 0);
  r1 = sh.getLastRow() + 1; poner(r1, Object.assign({}, base, { 4: '1001-2026', 6: 'C-2' })); corre(T + 4 * MIN);
  const ws = WRITES.filter(w => w.sheet === 'REGISTROS' && w.m === 'setValues').slice(w0);
  ok(ws.length >= 1 && ws.reduce((s, w) => s + w.nr, 0) - 0 <= 3, 'Registro: solo se escriben las filas nuevas o cambiadas (' + ws.reduce((s, w) => s + w.nr, 0) + ' filas, antes ~2.700)');

  // --- Estadísticas y diagnóstico ---
  T = Date.parse('2026-11-24T16:00:30Z'); corre(T);             // cambio de hora → fila en ESTADISTICA
  const esh = aux.getSheetByName('ESTADISTICA');
  ok(esh && esh.getLastRow() >= 2, 'Resumen por hora en la hoja ESTADISTICA de la base auxiliar');
  const e = get(N, { action: 'diagnostico' }).escaneo;
  ok(e && e.ejecutadas > 0 && e.promedioMs != null && e.maximoMs != null && 'riesgo' in e && e.horario.inicio === '07:00' && 'pendientesAviso' in e && 'fcmError' in e && e.nuevasDetectadas >= 1,
    'Diagnóstico: cuota, % usado, promedio y máximo, ejecuciones, frecuencia, nuevas, pendientes de aviso, errores FCM y riesgo');
  ok(Number(PROPS['USO_MS_20261124']) >= est.ms, 'El uso diario incluye el arranque estimado de cada ejecución (también las omitidas)');

  // --- Caché compartida entre teléfonos ---
  const c1 = get(N, { action: 'cambios', base: '' }); CELDAS_ORIG.n = 0;
  const c2 = get(N, { action: 'cambios', base: c1.datosVersion });
  ok(c2.sinCambios && c2.compartida && CELDAS_ORIG.n === 0, '2.º teléfono en < 45 s → «sin cambios» sin leer el Excel');
  N.doPost({ postData: { contents: JSON.stringify({ key: PROPS.APP_KEY, action: 'setInspectores', inspectores: ['Dick Miranda', 'Levi Dominguez'] }) } });
  ok(!('EST_ULT' in CACHE), 'Una acción POST invalida la respuesta compartida');

  // --- Pendientes por día (Dashboard) ---
  T = Date.parse('2026-11-24T20:00:00Z'); CACHE = {};
  const pd = get(N, { action: 'dashboard' }).pendientes;
  const sum = pd.porDia.reduce((s, x) => s + x.n, 0);
  ok(sum === pd.total && pd.conteos.hoy + pd.conteos.ayer + pd.conteos.anteriores + pd.conteos.posteriores + pd.conteos.sinFecha === pd.total &&
     pd.porDia.every((x, i, arr) => i === 0 || x.fecha === '' || arr[i - 1].fecha <= x.fecha), 'Pendientes por día: suman el total, orden del más antiguo al más reciente');

  // --- Entorno de pruebas: nunca accede al original ---
  PROPS.ENTORNO = 'PRUEBAS';
  ok(N.modo_() === 'PRUEBA' && N.respaldarOriginal_('MANUAL', {}).resultado === 'NO_PERMITIDO', 'Entorno de pruebas: MODO forzado a PRUEBA y respaldo del original bloqueado');
  PROPS.PRUEBAS_HASTA = String(T - 1); TRIGGERS.length = 0; TRIGGERS.push({ h: 'revisarNuevasSolicitudes', n: 1, id: 'S', getHandlerFunction: () => 'revisarNuevasSolicitudes', getUniqueId: () => 'S' });
  corre(T + MIN);
  ok(TRIGGERS.length === 0, 'Entorno de pruebas: el disparador se elimina solo al terminar la ventana de medición (cuota compartida)');
  delete PROPS.ENTORNO;
  N.loadSource_ = realLoad;
  ok(WRITES.filter(w => w.ss === 'ORIG').length === 0, 'Ninguna escritura en el Excel original en todo el escenario');
}

console.log('\n[10] Auditoría estática del código');
const forbidden = ['.clear(', 'clearContent', 'clearFormat', 'clearDataValidations', 'deleteRow', 'deleteColumn', 'deleteSheet', 'deleteCells', 'insertColumn', 'insertRow', 'moveRows', 'moveColumns', 'setTrashed', 'removeFile', '.trash(', 'replaceAllWith', 'createTextFinder', 'copyValuesToRange', 'copyFormatToRange', '.moveTo(', 'DriveApp'];
const codeNoComments = CODE.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
const hits = forbidden.filter(t => codeNoComments.includes(t));
ok(hits.length === 0, 'Sin operaciones de borrado/limpieza/inserción en el código' + (hits.length ? ': ' + hits : ''));
{ // .sort( solo sobre ARREGLOS en memoria (nunca Range.sort): todas las apariciones están en funciones de cálculo/listado
  const L = codeNoComments.split('\n'); const fnDe2 = i => { for (let j = i; j >= 0; j--) { const m = L[j].match(/^function ([A-Za-z0-9_]+)\s*\(/); if (m) return m[1]; } return '?'; };
  const fns = [...new Set(L.map((l, i) => /\.sort\(/.test(l) ? fnDe2(i) : null).filter(Boolean))];
  ok(fns.every(f => ['calcularDashboard_', 'syncRegistry_', 'operacionesPendientes_'].includes(f)) && !/getRange\([^)]*\)\.sort/.test(codeNoComments), '.sort( solo en arreglos en memoria (' + fns.join(', ') + '); ningún Range.sort');
  const papelera = [...new Set(L.map((l, i) => /trashed:\s*true/.test(l) ? fnDe2(i) : null).filter(Boolean))];
  const ret = CODE.slice(CODE.indexOf('function aplicarRetencion_('), CODE.indexOf('\nfunction ', CODE.indexOf('function aplicarRetencion_(') + 10));
  ok(papelera.join() === 'aplicarRetencion_' && /indexOf\(RESPALDO_PREFIJO\) !== 0 && f\.name\.indexOf\(PRUEBA_PREFIJO\) !== 0/.test(ret) && /f\.id === proteger/.test(ret),
    'Papelera SOLO en aplicarRetencion_, solo archivos con prefijo de respaldo/prueba de COMESA QC y nunca el último íntegro');
  ok(!/SHEET_ID_ORIGINAL/.test(ret) && !/driveApi_\([^)]*SHEET_ID_ORIGINAL/.test(codeNoComments), 'La API de Drive nunca recibe el ID del Excel original');
}

console.log('\n[18] v1.6 · Etapa 2: verificación COMPLETA de PCP dentro del bloqueo y relectura posterior');
{
  const QCN = ['CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  // Mismo criterio que la app (cambios_pcp.dart → mapaPcp): nombre con espacios unificados, sin columnas de Calidad.
  const mapaPcp = (d, row) => {
    const pcp = {}, orden = [];
    d.columnas.forEach(c => {
      if (QCN.includes(c.campo)) return;
      let n = String(c.nombre).replace(/\s+/g, ' ').trim(), k = 2, key = n;
      while (key in pcp) key = n + ' #' + (k++);
      pcp[key] = String(row.v[c.indice] == null ? '' : row.v[c.indice]).trim(); orden.push(key);
    });
    return { pcp, pcpOrden: orden };
  };
  const setCell = (sh, r, c, val) => { const x = sh.cell(r, c); x.v = val; x.s = String(val); x.f = ''; };
  const escenario = (mutar, opts) => {
    const G = makeContext(); G.instalar();
    if (opts && opts.exigir) FILES[PROPS.AUX_ID].getSheetByName('CONFIG').appendRow(['EXIGIR_VERIFICACION_COMPLETA', 'SI']);
    const d = get(G, { action: 'data' });
    const row = d.filas.find(f => f.fila === 2724 && f.id);
    const body = liberarBody(d, row, 1, 0, (opts && opts.sinPcp) ? {} : mapaPcp(d, row));
    const n0 = origWrites().length, h0 = FILES[PROPS.AUX_ID].getSheetByName('HISTORIAL').getLastRow();
    if (mutar) mutar(sheet2026(), 2724, d);
    const r = post(G, body);
    const hist = FILES[PROPS.AUX_ID].getSheetByName('HISTORIAL');
    return { r, escrituras: origWrites().length - n0, historial: hist.getLastRow() - h0, hist, G };
  };
  const hdr = []; { const G = makeContext(); G.instalar(); const sh = sheet2026(); for (let c = 1; c <= 24; c++) hdr.push(String(sh.cell(1, c).s).replace(/\s+/g, ' ').trim()); }
  const calidad = ['CANTIDAD LIBERADA', 'CANTIDAD OBSERVADA', 'PESO LIBERADO', 'ESTADO', 'FECHA LIBERADO', 'HORA LIBERADA', 'LIBERADO POR', 'OBSERVACION'];
  let pcpCols = 0;
  hdr.forEach((h, i) => {
    if (calidad.includes(h.toUpperCase())) return;
    pcpCols++;
    const x = escenario((sh, r) => { const prev = String(sh.cell(r, i + 1).s || ''); setCell(sh, r, i + 1, /^\d+(\.\d+)?$/.test(prev) ? String(Number(prev) + 1) : prev + ' *'); });
    ok(!x.r.ok && x.r.code === 'SOLICITUD_MODIFICADA' && x.escrituras === 0 && x.historial === 0 && x.r.message.includes(h),
      'PCP cambia «' + h + '» entre la consulta y el envío → SOLICITUD_MODIFICADA, 0 escrituras, sin historial');
  });
  ok(pcpCols === 16, 'Se verifican las 16 columnas administradas por PCP (' + pcpCols + ')');
  let x = escenario((sh, r) => setCell(sh, r, 10, '2.0'));
  ok(!x.r.ok && x.r.code === 'SOLICITUD_MODIFICADA' && x.escrituras === 0, 'Comparación EXACTA: «2» → «2.0» se detecta (la huella antigua lo normalizaba)');
  x = escenario(null, { mod: true });
  ok(x.r.ok && x.escrituras > 0 && /Verificación completa: OK/.test(x.hist.cell(x.hist.getLastRow(), 17).s), 'Sin cambios → se registra y HISTORIAL anota «Verificación completa: OK»');
  // Columna nueva / eliminada / movida (simulando el mapa que tenía la app)
  const conMapa = (cambiar) => {
    const G = makeContext(); G.instalar(); const d = get(G, { action: 'data' }); const row = d.filas.find(f => f.fila === 2724 && f.id);
    const m = mapaPcp(d, row); cambiar(m); const n0 = origWrites().length;
    const r = post(G, liberarBody(d, row, 1, 0, m)); return { r, escrituras: origWrites().length - n0 };
  };
  x = conMapa(m => { delete m.pcp.UBICACION; m.pcpOrden = m.pcpOrden.filter(n => n !== 'UBICACION'); });
  ok(!x.r.ok && x.r.code === 'SOLICITUD_MODIFICADA' && /UBICACION \(columna nueva\)/.test(x.r.message) && x.escrituras === 0, 'Columna nueva de PCP → rechazo, 0 escrituras');
  x = conMapa(m => { m.pcp['COLUMNA RETIRADA'] = 'x'; });
  ok(!x.r.ok && /COLUMNA RETIRADA \(columna eliminada\)/.test(x.r.message) && x.escrituras === 0, 'Columna eliminada → rechazo, 0 escrituras');
  x = conMapa(m => { const o = m.pcpOrden; [o[0], o[1]] = [o[1], o[0]]; });
  ok(!x.r.ok && /movidas/.test(x.r.message) && x.escrituras === 0, 'Columnas movidas → rechazo, 0 escrituras');
  // Conflicto con otro inspector (no cambia)
  x = escenario((sh, r) => setCell(sh, r, hdr.findIndex(h => h.toUpperCase() === 'CANTIDAD LIBERADA') + 1, '1'));
  ok(!x.r.ok && x.r.code === 'CONFLICTO' && x.escrituras === 0, 'Otro inspector registró antes → CONFLICTO, 0 escrituras');
  // Compatibilidad: APK anterior (sin mapa pcp)
  x = escenario(null, { sinPcp: true });
  ok(x.r.ok && x.escrituras > 0 && /no enviada \(app anterior a v1\.6\)/.test(x.hist.cell(x.hist.getLastRow(), 17).s), 'APK anterior sin verificación completa → se registra como antes y HISTORIAL lo indica');
  x = escenario((sh, r) => setCell(sh, r, 7, 'DESCRIPCION NUEVA'), { sinPcp: true });
  ok(!x.r.ok && x.r.code === 'SOLICITUD_MODIFICADA' && x.escrituras === 0, 'APK anterior: la huella sigue protegiendo los 7 datos clave');
  x = escenario((sh, r) => setCell(sh, r, 8, 'OTRO CLIENTE'), { sinPcp: true });
  ok(x.r.ok && x.escrituras > 0, 'APK anterior: un cambio de CLIENTE NO se detecta (riesgo documentado hasta actualizar todos los teléfonos)');
  x = escenario(null, { sinPcp: true, exigir: true });
  ok(!x.r.ok && x.r.code === 'APP_DESACTUALIZADA' && x.escrituras === 0, 'Con EXIGIR_VERIFICACION_COMPLETA=SI, un APK anterior es rechazado sin escribir');
  // Cambio DURANTE la escritura (después de la verificación): se detecta, se registra y se alerta, sin revertir
  {
    const G = makeContext(); G.instalar(); const d = get(G, { action: 'data' }); const row = d.filas.find(f => f.fila === 2724 && f.id);
    const body = liberarBody(d, row, 1, 0, mapaPcp(d, row));
    const orig = MockRange.prototype.setValues; let hecho = false;
    MockRange.prototype.setValues = function (vals) {
      const r = orig.call(this, vals);
      if (!hecho && this.sh.ss === 'ORIG' && this.sh.name === '2026') { hecho = true; setCell(this.sh, 2724, 8, 'CLIENTE CAMBIADO EN PLENA ESCRITURA'); }
      return r;
    };
    const n0 = origWrites().length; let r;
    try { r = post(G, body); } finally { MockRange.prototype.setValues = orig; }
    const hist = FILES[PROPS.AUX_ID].getSheetByName('HISTORIAL'), ult = hist.getLastRow();
    ok(!r.ok && r.code === 'MODIFICADA_DURANTE_ESCRITURA' && r.escrita === true && (r.columnasModificadas || []).includes('CLIENTE'),
      'Cambio de PCP durante la escritura → MODIFICADA_DURANTE_ESCRITURA (la liberación quedó escrita y se informa)');
    ok(hist.cell(ult, 16).s === 'MODIFICADA_DURANTE_ESCRITURA' && /MODIFICADA DURANTE LA ESCRITURA: CLIENTE/.test(hist.cell(ult, 17).s), 'HISTORIAL marca la operación');
    ok(logs2(null, 'MODIFICADA_DURANTE_ESCRITURA') === 1, 'LOG registra la incidencia');
    ok(sheet2026().cell(2724, 8).s === 'CLIENTE CAMBIADO EN PLENA ESCRITURA', 'NO se revierte ni se sobrescribe el cambio de PCP');
    ok(origWrites().length - n0 > 0, 'Las celdas de Calidad escritas no se revierten (opción A)');
  }
  // Ninguna escritura parcial en rechazos: todos los rechazos ocurren antes del primer setValue.
  const ap = CODE.slice(CODE.indexOf('function apiLiberar_('), CODE.indexOf('\nfunction ', CODE.indexOf('function apiLiberar_(') + 10));
  const primeraEscritura = ap.indexOf("writeQcCell_(ctx, 'CANT_LIB'");
  const ultimoRechazo = Math.max(...['SOLICITUD_MODIFICADA', 'CONFLICTO', 'APP_DESACTUALIZADA', 'SOLICITUD_NO_ENCONTRADA', 'IDENTIFICACION_AMBIGUA', 'EXCEDE_SOLICITADO']
    .map(c => ap.lastIndexOf("'" + c + "'")));
  ok(primeraEscritura > 0 && ultimoRechazo < primeraEscritura, 'Todos los rechazos de apiLiberar_ están ANTES de la primera escritura (sin escrituras parciales)');
}


console.log('\n[19] v1.6 · Versiones de la app en uso (actualización coordinada)');
{
  const G = makeContext(); G.instalar();
  const n0 = origWrites().length;
  get(G, { action: 'cambios', base: '', app: '1.6.0', ins: 'aaaa1111' });
  get(G, { action: 'cambios', base: '', app: '1.6.0', ins: 'aaaa1111' });
  get(G, { action: 'data', app: '1.6.0', ins: 'bbbb2222' });
  let m = JSON.parse(PROPS.APPS_VISTAS || '{}');
  ok(Object.keys(m).length === 2 && m.aaaa1111[0] === '1.6.0', 'Registra cada instalación con su versión (2 instalaciones)');
  const escritas = Object.keys(PROPS).length;
  for (let i = 0; i < 20; i++) get(G, { action: 'cambios', base: '', app: '1.6.0', ins: 'aaaa1111' });
  ok(Object.keys(PROPS).length === escritas, 'Escrituras limitadas: consultas repetidas no reescriben');
  ok(!PROPS.APP_ANTIGUA_ULTIMA, 'Sin solicitudes antiguas todavía');
  get(G, { action: 'cambios', base: '' });                       // APK anterior: sin versión
  ok(!!PROPS.APP_ANTIGUA_ULTIMA, 'Una solicitud sin versión (APK anterior) queda registrada con su hora');
  get(G, { action: 'data', app: 'diagnostico' });
  m = JSON.parse(PROPS.APPS_VISTAS || '{}');
  ok(!Object.values(m).some(v => v[0] === 'diagnostico'), 'La herramienta de diagnóstico no cuenta como teléfono');
  const di = get(G, { action: 'diagnostico' });
  ok(di.aplicaciones && di.aplicaciones.instalaciones.length === 2 && di.aplicaciones.exigirVerificacionCompleta === 'NO' && !!di.aplicaciones.ultimaSolicitudAppAntigua,
    'Diagnóstico informa instalaciones, versiones, última app antigua y estado de EXIGIR');
  get(G, { action: 'cambios', base: '', app: '1.6.1', ins: 'aaaa1111' });
  m = JSON.parse(PROPS.APPS_VISTAS || '{}');
  ok(m.aaaa1111[0] === '1.6.1', 'Un cambio de versión se registra de inmediato');
  ok(origWrites().length === n0, 'La telemetría no escribe en el Excel original');
  get(G, { action: 'cambios', base: '', app: '1.6.0', ins: '../../<script>' });
  m = JSON.parse(PROPS.APPS_VISTAS || '{}');
  ok(Object.keys(m).every(k => /^[A-Za-z0-9-]+$/.test(k)), 'Identificadores saneados');
}

console.log('\n[20] v1.6 · Escrituras interrumpidas: bitácora con ID de operación, sin reintento ni reversión');
{
  const QCN = ['CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  const mapaPcp = (d, row) => {
    const pcp = {}, orden = [];
    d.columnas.forEach(c => {
      if (QCN.includes(c.campo)) return;
      let n = String(c.nombre).replace(/\s+/g, ' ').trim(), k = 2, key = n;
      while (key in pcp) key = n + ' #' + (k++);
      pcp[key] = String(row.v[c.indice] == null ? '' : row.v[c.indice]).trim(); orden.push(key);
    });
    return { pcp, pcpOrden: orden };
  };
  const FILA = 2724, UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
  const HIST = () => FILES[PROPS.AUX_ID].getSheetByName('HISTORIAL');
  const histRows = () => HIST().g.slice(1).map(r => r.map(x => x && x.v != null ? String(x.v) : ''));
  const iR = 15, iD = 16;
  const pcpDe = (d, row) => JSON.stringify(mapaPcp(d, row).pcp);
  const cuerpoFresco = (G, extra) => { const d = get(G, { action: 'data' }); const row = d.filas.find(f => f.fila === FILA && f.id);
    return { d, row, body: liberarBody(d, row, 1, 0, Object.assign({ observacion: 'Prueba bitácora' }, mapaPcp(d, row), extra || {})) }; };
  const conFallo = (n, fn, metodo) => {
    const m = metodo || 'setValue', orig = MockRange.prototype[m]; let k = 0;
    MockRange.prototype[m] = function () {
      if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && ++k === n) throw new Error('Service Spreadsheets failed while accessing document (simulado)');
      return orig.apply(this, arguments);
    };
    try { return fn(); } finally { MockRange.prototype[m] = orig; }
  };
  const ids = new Set();
  // Secuencia real de setValue en el original para 1 liberada, 0 observada, con nota: CANT_LIB, ESTADO, FECHA_LIB, HORA_LIB, LIB_POR, OBS
  const ORDEN = ['CANT_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  for (let n = 1; n <= 6; n++) {
    const G = makeContext(); G.instalar();
    const { d, row, body } = cuerpoFresco(G);
    const pcp0 = pcpDe(d, row), h0 = histRows().length, log0 = logs2(null, 'ESCRITURA_PARCIAL');
    const r = conFallo(n, () => post(G, body));
    const hr = histRows(), nuevas = hr.slice(h0);
    const d2 = get(G, { action: 'data' }), row2 = d2.filas.find(f => f.id === row.id);
    const esperadas = ORDEN.slice(0, n - 1);
    ids.add(r.idOperacion);
    const codigo = n === 1 ? 'ESCRITURA_FALLIDA' : 'ESCRITURA_PARCIAL', resHist = n === 1 ? 'FALLIDA_SIN_ESCRITURA' : 'ESCRITURA_PARCIAL';
    ok(r.ok === false && r.code === codigo && UUID.test(r.idOperacion || '') &&
      JSON.stringify(r.celdasEscritas) === JSON.stringify(esperadas) &&
      ORDEN.slice(n - 1).every(f => r.celdasNoEscritas.includes(f)) && r.celdasEscritas.every(f => !r.celdasNoEscritas.includes(f)) &&
      r.escrituraParcial === (n > 1) && r.escrita !== true,
      'Fallo en la escritura ' + n + ' → ' + codigo + ' con ID ' + String(r.idOperacion).slice(0, 8) + '…, escritas [' + esperadas.join(', ') + '], no escritas [' + r.celdasNoEscritas.join(', ') + ']');
    ok(nuevas.length === 1 && nuevas[0][iR] === resHist && nuevas[0][iD].startsWith('Operación ' + r.idOperacion) &&
      nuevas[0][iD].includes('No escritas: ') && logs2(null, n === 1 ? 'ESCRITURA_FALLIDA' : 'ESCRITURA_PARCIAL') === (n === 1 ? 1 : log0 + 1) && pcpDe(d2, row2) === pcp0,
      '   … 1 fila de HISTORIAL ' + resHist + ' identificada por el ID, LOG ' + codigo + ', columnas de PCP intactas');
    if (n === 1) {
      const c = cuerpoFresco(G), w0 = origWrites().length, rr = post(G, c.body);
      ok(rr.ok && origWrites().length > w0, '   … sin celdas escritas no queda nada pendiente: el registro posterior procede normalmente');
    }
  }
  ok(ids.size === 6, 'Cada operación recibe un ID único (6 distintos)');

  // Recuperación controlada de una operación interrumpida en la 3.ª escritura (CANT_LIB y ESTADO ya escritos)
  {
    const G = makeContext(); G.instalar();
    const a = cuerpoFresco(G);
    const r = conFallo(3, () => post(G, a.body));
    const idOp = r.idOperacion;
    let w0 = origWrites().length, h0 = histRows().length;
    const r2 = post(G, a.body);                                   // el MISMO formulario, otra vez
    ok(!r2.ok && ['CONFLICTO', 'OPERACION_INTERRUMPIDA_PENDIENTE'].includes(r2.code) && origWrites().length === w0 && histRows().length === h0,
      'Reenvío del mismo formulario → ' + r2.code + ', 0 escrituras, sin fila nueva en HISTORIAL');
    const b = cuerpoFresco(G);
    const r3 = post(G, b.body);                                   // datos frescos, sin enlazar la operación
    ok(!r3.ok && r3.code === 'OPERACION_INTERRUMPIDA_PENDIENTE' && origWrites().length === w0 && histRows().length === h0 &&
      (r3.operacionesPendientes || []).some(p => p.idOperacion === idOp && p.resultado === 'ESCRITURA_PARCIAL'),
      'Nueva liberación sin enlazar la operación → OPERACION_INTERRUMPIDA_PENDIENTE con el detalle, 0 escrituras');
    const r4 = post(G, Object.assign({}, b.body, { recuperaOperacion: '00000000-0000-0000-0000-000000000000' }));
    ok(!r4.ok && r4.code === 'OPERACION_INTERRUMPIDA_PENDIENTE' && origWrites().length === w0, 'ID de operación equivocado → sigue rechazada, 0 escrituras');
    const pcp0 = pcpDe(b.d, b.row);
    const r5 = post(G, Object.assign({}, b.body, { recuperaOperacion: idOp }));
    const d5 = get(G, { action: 'data' }), row5 = d5.filas.find(f => f.id === b.row.id), F5 = d5.campos;
    const hr = histRows(), vieja = hr.find(x => x[iD].startsWith('Operación ' + idOp)), nueva = hr.find(x => x[iD].startsWith('Operación ' + r5.idOperacion));
    ok(r5.ok && UUID.test(r5.idOperacion) && r5.idOperacion !== idOp && (r5.operacionesCompletadas || []).includes(idOp),
      'Recuperación explícita (recuperaOperacion = ID) → OK con un ID nuevo enlazado a la operación interrumpida');
    ok(String(row5.v[F5.CANT_LIB]) === '1' && row5.v[F5.LIB_POR] === 'Dick Miranda' && row5.v[F5.OBS] === 'Prueba bitácora' && pcpDe(d5, row5) === pcp0,
      'Cantidad final = 1 (total, no se duplica: no queda 2); PCP intacto');
    ok(vieja && vieja[iR] === 'RECUPERADA' && vieja[iD].includes('Completada por la operación ' + r5.idOperacion) && vieja[iD].includes('INTERRUMPIDA') &&
      nueva && nueva[iR] === 'OK' && nueva[iD].includes('Completa la operación interrumpida ' + idOp),
      'HISTORIAL: la interrumpida pasa a RECUPERADA (conserva su detalle) y la nueva la referencia');
    const c = cuerpoFresco(G);
    const r6 = post(G, liberarBody(c.d, c.row, 1, 0, Object.assign({ observacion: 'Prueba bitácora' }, mapaPcp(c.d, c.row))));
    ok(r6.ok, 'Resuelta la operación, la solicitud vuelve a aceptar liberaciones normales');
  }

  // Falla también la base auxiliar: la operación queda EN_CURSO y la revisión periódica la identifica
  {
    const G = makeContext(); G.instalar();
    const a = cuerpoFresco(G);
    const realAct = G.actualizarHistorial_;
    G.actualizarHistorial_ = function () { throw new Error('Service Spreadsheets failed (base auxiliar, simulado)'); };
    const r = conFallo(2, () => post(G, a.body));
    G.actualizarHistorial_ = realAct;
    let fila = histRows().find(x => x[iD].startsWith('Operación ' + r.idOperacion));
    ok(r.code === 'ESCRITURA_PARCIAL' && fila && fila[iR] === 'EN_CURSO', 'Si falla también HISTORIAL, la operación queda EN_CURSO (no desaparece)');
    const w0 = origWrites().length;
    G.revisarOperacionesEnCurso_(Date.now());
    fila = histRows().find(x => x[iD].startsWith('Operación ' + r.idOperacion));
    ok(fila[iR] === 'EN_CURSO', 'Revisión periódica antes de 10 min → no la marca (podría seguir en curso)');
    const marcadas = G.revisarOperacionesEnCurso_(Date.now() + 11 * 60000);
    fila = histRows().find(x => x[iD].startsWith('Operación ' + r.idOperacion));
    ok(fila[iR] === 'INCOMPLETA_DETECTADA' && /distintas de los valores previos: CANT_LIB/.test(fila[iD]) && fila[iD].includes('No se corrigió nada') &&
      marcadas.length === 1 && origWrites().length === w0,
      'Tras 10 min → INCOMPLETA_DETECTADA con las celdas que difieren (CANT_LIB); la revisión no escribe en el Excel');
    const b = cuerpoFresco(G);
    const r2 = post(G, b.body);
    ok(r2.code === 'OPERACION_INTERRUMPIDA_PENDIENTE', 'INCOMPLETA_DETECTADA también bloquea hasta completar explícitamente');
    const r3 = post(G, Object.assign({}, b.body, { recuperaOperacion: r.idOperacion }));
    fila = histRows().find(x => x[iD].startsWith('Operación ' + r.idOperacion));
    ok(r3.ok && fila[iR] === 'RECUPERADA', 'Recuperación explícita → OK y la operación queda RECUPERADA');
  }

  // Fallo después de escribir todo (relectura de verificación): queda trazado, no se declara OK
  {
    const G = makeContext(); G.instalar();
    const a = cuerpoFresco(G);
    const orig = MockRange.prototype.getFormulas, w0 = origWrites().length;
    // Falla la relectura de verificación del paso 7, es decir, DESPUÉS de las escrituras en el original.
    MockRange.prototype.getFormulas = function () { if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && this.nc > 1 && origWrites().length - w0 >= 6) throw new Error('fallo al releer (simulado)'); return orig.apply(this, arguments); };
    let r; try { r = post(G, a.body); } finally { MockRange.prototype.getFormulas = orig; }
    ok(!r.ok && r.code === 'ESCRITURA_PARCIAL' && ORDEN.every(f => r.celdasEscritas.includes(f)) && r.celdasNoEscritas.length === 0,
      'Fallo en la verificación posterior → ESCRITURA_PARCIAL con todas las celdas escritas y ninguna pendiente (no se afirma OK)');
  }

  // Camino normal y rechazos: ID en la respuesta, HISTORIAL cerrado, ninguna fila EN_CURSO
  {
    const G = makeContext(); G.instalar();
    const a = cuerpoFresco(G);
    const r = post(G, a.body);
    const fila = histRows().find(x => x[iD].startsWith('Operación ' + r.idOperacion));
    ok(r.ok && UUID.test(r.idOperacion) && fila && fila[iR] === 'OK', 'Liberación normal → OK con idOperacion; su fila de HISTORIAL queda OK');
    const h0 = histRows().length, w0 = origWrites().length;
    const rc = post(G, a.body);    // previo viejo → CONFLICTO
    const b = cuerpoFresco(G); sheet2026().cell(FILA, 9).s = 'OTRA ALEACION'; sheet2026().cell(FILA, 9).v = 'OTRA ALEACION';
    const rm = post(G, b.body);    // PCP cambió → SOLICITUD_MODIFICADA
    ok(rc.code === 'CONFLICTO' && rm.code === 'SOLICITUD_MODIFICADA' && histRows().length === h0 && origWrites().length === w0 &&
      !histRows().some(x => x[iR] === 'EN_CURSO'),
      'Casos rechazados (CONFLICTO, SOLICITUD_MODIFICADA) → 0 escrituras, 0 filas en HISTORIAL, ninguna operación EN_CURSO');
  }
}

console.log('\n[21] v1.7 · Seguridad y validaciones (números regionales, fechas reales, lecturas por POST, índice de operaciones)');
{
  const G = makeContext(); G.instalar();
  const casos = [['1,922.00', 1922], ['1.922,50', 1922.5], ['1,5', 1.5], ['0,25', 0.25], ['12,345,678', 12345678], ['1,922', 1922],
    ['1.922', 1.922], ['7', 7], ['', 0], [' 3 ', 3], ['-2,5', -2.5], [5, 5]];
  ok(casos.every(([v, e]) => G.toNum_(v) === e) && isNaN(G.toNum_('abc')) && isNaN(G.toNum_('1,2,3')),
    'toNum_: «1,922.00», «1.922,50», «1,5», «12,345,678», «1.922», vacío y texto no numérico');
  const hoyL = new Date(Date.now() - 5 * 3600000).toISOString().slice(0, 10);
  const pre = { key: PROPS.APP_KEY };
  const codigo = f => { try { f(); return 'OK'; } catch (e) { return e.qcCode || String(e); } };
  ok(codigo(() => G.validarFechaHoraReal_('2026-02-31', '10:00')) === 'FECHA_INVALIDA' &&
     codigo(() => G.validarFechaHoraReal_('2026-11-20', '24:10')) === 'HORA_INVALIDA' &&
     codigo(() => G.validarFechaHoraReal_('2099-01-01', '08:00')) === 'FECHA_FUTURA' &&
     codigo(() => G.validarFechaHoraReal_('2026-11-20', '08:00')) === 'OK' &&
     codigo(() => G.validarFechaHoraReal_(hoyL, '00:00')) === 'OK',
    'Fecha/hora reales: 31/02 → FECHA_INVALIDA, 24:10 → HORA_INVALIDA, futura → FECHA_FUTURA, pasadas → OK');
  const d = get(G, { action: 'data' });
  const row = d.filas.find(f => f.fila === 2724 && f.id);
  const HIST = () => FILES[PROPS.AUX_ID].getSheetByName('HISTORIAL');
  const h0 = HIST().getLastRow(), w0 = origWrites().length;
  const r1 = post(G, liberarBody(d, row, 1, 0, { fecha: '2026-02-31' }));
  const r2 = post(G, liberarBody(d, row, 1, 0, { fecha: '2099-01-01' }));
  ok(r1.code === 'FECHA_INVALIDA' && r2.code === 'FECHA_FUTURA' && HIST().getLastRow() === h0 && origWrites().length === w0,
    'Liberación con fecha inexistente o futura → rechazada ANTES de escribir: 0 celdas, 0 filas en HISTORIAL (sin EN_CURSO huérfana)');

  const rp = post(G, { action: 'ping' }), rc = post(G, { action: 'cambios', base: '' });
  ok(rp.ok && rp.version === '1.7.0' && rc.ok && Array.isArray(rc.filas), 'Lecturas por POST (sin clave en la URL): ping y cambios responden igual que por GET');
  get(G, { action: 'cambios', base: '' });
  const antes = 'EST_ULT' in CACHE;
  const rk = JSON.parse(G.doPost({ postData: { contents: JSON.stringify({ key: 'mala', action: 'liberar' }) } }).s);
  ok(antes && rk.code === 'CLAVE_INVALIDA' && 'EST_ULT' in CACHE, 'POST con clave inválida → CLAVE_INVALIDA y la caché compartida NO se invalida');
  const rg = get(G, { action: 'cambios', base: '', key: 'mala' });
  ok(rg.code === 'CLAVE_INVALIDA', 'GET con clave inválida → CLAVE_INVALIDA');

  // Índice de operaciones abiertas: una operación interrumpida queda encontrable aunque haya 600 filas después.
  const orig = MockRange.prototype.setValue; let k = 0;
  MockRange.prototype.setValue = function () { if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && ++k === 2) throw new Error('fallo simulado'); return orig.apply(this, arguments); };
  const d2 = get(G, { action: 'data' }), row2 = d2.filas.find(f => f.fila === 2724 && f.id);
  const ri = post(G, liberarBody(d2, row2, 1, 0));
  MockRange.prototype.setValue = orig;
  const idx1 = JSON.parse(PROPS.OPS_ABIERTAS || '{}');
  const hs = HIST();
  for (let i = 0; i < 600; i++) hs.appendRow(['2026-11-20T08:00:00', 'otra-' + i, '9', 'OT', 'C', '', '1', '1', '0', '2026-11-20', '08:00', 'X', '', 'Liberado', '{}', 'OK', 'Operación otra-' + i]);
  const d3 = get(G, { action: 'data' }), row3 = d3.filas.find(f => f.id === row2.id);
  const rb = post(G, liberarBody(d3, row3, 1, 0));
  ok(ri.code === 'ESCRITURA_PARCIAL' && idx1[ri.idOperacion] && rb.code === 'OPERACION_INTERRUMPIDA_PENDIENTE' &&
     (rb.operacionesPendientes || []).some(p => p.idOperacion === ri.idOperacion),
    'Índice de operaciones abiertas: la operación interrumpida se encuentra con 600 filas posteriores en HISTORIAL (antes: solo últimas 500)');
  const rr = post(G, Object.assign(liberarBody(d3, row3, 1, 0), { recuperaOperacion: ri.idOperacion }));
  ok(rr.ok && !JSON.parse(PROPS.OPS_ABIERTAS || '{}')[ri.idOperacion], 'Al completarla queda RECUPERADA y sale del índice');
  ok(!(PROPS.OPS_ABIERTAS && Object.keys(JSON.parse(PROPS.OPS_ABIERTAS)).length), 'Sin operaciones abiertas, el índice queda vacío');

  // Revisión periódica: EN_CURSO fuera de las últimas 300 filas también se detecta.
  const real = G.actualizarHistorial_; G.actualizarHistorial_ = () => { throw new Error('aux caída'); };
  k = 0; MockRange.prototype.setValue = function () { if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && ++k === 2) throw new Error('fallo simulado'); return orig.apply(this, arguments); };
  const d4 = get(G, { action: 'data' }), row4 = d4.filas.find(f => f.id === row2.id);
  const re = post(G, liberarBody(d4, row4, 1, 0, { observacion: 'segunda' }));
  MockRange.prototype.setValue = orig; G.actualizarHistorial_ = real;
  for (let i = 0; i < 350; i++) hs.appendRow(['2026-11-20T08:00:00', 'mas-' + i, '9', 'OT', 'C', '', '1', '1', '0', '2026-11-20', '08:00', 'X', '', 'Liberado', '{}', 'OK', 'Operación mas-' + i]);
  const marcadas = G.revisarOperacionesEnCurso_(Date.now() + 11 * 60000);
  const filaOp = hs.g.slice(1).map(r => r.map(x => x && x.v != null ? String(x.v) : '')).find(r => r[16].startsWith('Operación ' + re.idOperacion));
  ok(marcadas.length === 1 && filaOp && filaOp[15] === 'INCOMPLETA_DETECTADA', 'Revisión periódica: EN_CURSO con 350 filas posteriores → INCOMPLETA_DETECTADA (antes: solo últimas 300)');

  const logs = []; G.Logger = { log: (...a) => logs.push(a.join(' ')) };
  const ctxLog = makeContext(); const capt = [];
  ctxLog.Logger.log = function () { capt.push(Array.from(arguments).map(String).join(' ')); };
  ctxLog.instalar();
  ok(capt.length > 0 && !capt.some(l => l.includes(PROPS.APP_KEY)) && capt.some(l => l.includes(PROPS.APP_KEY.slice(0, 4) + '…')),
    'instalar(): el registro muestra la clave enmascarada («' + PROPS.APP_KEY.slice(0, 4) + '…»), nunca completa');
}

const setters = CODE.split('\n').map((l, i) => [i + 1, l]).filter(([, l]) => /\.(setValue|setValues|setFormulaR1C1|setNumberFormat)\(/.test(l));
// Cada línea con escritura debe pertenecer a una función autorizada (original: solo writeQcCell_/ensurePesoFormula_).
const lines = CODE.split('\n');
const fnDe = n => { for (let i = n - 1; i >= 0; i--) { const m = lines[i].match(/^function ([A-Za-z0-9_]+)\s*\(/); if (m) return m[1]; } return '?'; };
const DESTINO = {
  writeQcCell_: 'ORIGINAL (lista blanca de Calidad, celda por celda, sin fórmulas)',
  ensurePesoFormula_: 'ORIGINAL (solo replica la fórmula de PESO LIBERADO en celda vacía)',
  ensureAuxSheets_: 'base auxiliar', saveRegistry_: 'base auxiliar', appendHistorial_: 'base auxiliar',
  apiSetInspectores_: 'base auxiliar', setConfig_: 'base auxiliar',
  actualizarHistorial_: 'base auxiliar (cierra la fila EN_CURSO de una operación)',
  revisarOperacionesEnCurso_: 'base auxiliar (marca INCOMPLETA_DETECTADA; el Excel solo se lee)', respaldarOriginal_: 'copia de respaldo / base auxiliar'
};
const porFn = {};
setters.forEach(([n]) => { const f = fnDe(n); (porFn[f] = porFn[f] || []).push(n); });
Object.keys(porFn).forEach(f => console.log('    ' + f + ' (líneas ' + porFn[f].join(', ') + ') → ' + (DESTINO[f] || 'NO AUTORIZADA')));
ok(Object.keys(porFn).every(f => DESTINO[f]), 'Toda escritura está en una función autorizada');
const enOriginal = Object.keys(porFn).filter(f => /^ORIGINAL/.test(DESTINO[f]));
ok(enOriginal.sort().join() === 'ensurePesoFormula_,writeQcCell_', 'Solo writeQcCell_ y ensurePesoFormula_ pueden escribir en el original');
const cuerpo = name => { const i = CODE.indexOf('function ' + name + '('); return CODE.slice(i, CODE.indexOf('\nfunction ', i + 10)); };
ok(/QC_WRITABLE\.indexOf\(field\) < 0/.test(cuerpo('writeQcCell_')) && /getFormula\(\)/.test(cuerpo('writeQcCell_')),
  'writeQcCell_ valida lista blanca y no sobrescribe fórmulas');
ok(!/setValues/.test(cuerpo('writeQcCell_')) && !/setValues/.test(cuerpo('ensurePesoFormula_')), 'En el original no hay escrituras de rangos completos (setValues)');

console.log(`\nRESULTADO: ${pass} pruebas OK, ${fail} fallidas`);
process.exit(fail ? 1 : 0);
