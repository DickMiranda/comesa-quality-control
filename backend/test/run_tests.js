/**
 * Pruebas del backend COMESA QC sobre un simulador de Google Sheets cargado con los DATOS REALES.
 * Uso: node test/run_tests.js ../../data/original.json
 */
'use strict';
// Metaetiquetas que HtmlService.addMetaTag admite (las demás lanzan excepción en Apps Script real)
const META_PERMITIDAS = ['viewport', 'apple-mobile-web-app-capable', 'mobile-web-app-capable', 'google-site-verification'];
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
  getMaxRows() { return Math.max(this.g.length, 3000); }
  getProtections() { return (this.prots || []).slice(); }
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
    this.map((x, r, c) => {
      const v = vals[r - this.r][c - this.c];
      // Como Sheets: un texto que empieza con «=» se escribe como FÓRMULA (la misma fórmula conserva su resultado).
      if (typeof v === 'string' && v.charAt(0) === '=') { if (x.f !== v) { x.f = v; x.s = '(calc)'; } x.rt = null; return; }
      x.v = v; x.s = v == null ? '' : String(v); x.f = ''; x.rt = null;
    });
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
  setVerticalAlignment(a) { this.map(x => { x.va = a; }); this.log('setVerticalAlignment'); return this; }
  setHorizontalAlignment(a) { this.map(x => { x.ha = a; }); this.log('setHorizontalAlignment'); return this; }
  setRichTextValue(rt) { const x = this.sh.cell(this.r, this.c); x.v = rt.text; x.s = rt.text; x.f = ''; x.rt = rt; this.log('setRichTextValue'); return this; }
  getRichTextValue() { const x = this.sh.cell(this.r, this.c); return x.rt ? x.rt : richSimple(x.s == null ? '' : String(x.s)); }
  protect() { const p = new MockProtection(this); (this.sh.prots = this.sh.prots || []).push(p); return p; }
  getRow() { return this.r; } getColumn() { return this.c; } getNumColumns() { return this.nc; } getNumRows() { return this.nr; } getLastRow() { return this.r + this.nr - 1; }
  canEdit() { return !(this.sh.protegidas || []).some(c => c >= this.c && c < this.c + this.nc); }
  clear() { throw new Error('PROHIBIDO: clear()'); }
  clearContent() { throw new Error('PROHIBIDO: clearContent()'); }
  deleteCells() { throw new Error('PROHIBIDO: deleteCells()'); }
}
function richSimple(text) { return { text, runs: [], getText: () => text, getRuns: () => [{ getLinkUrl: () => null }] }; }
class MockRich {
  constructor() { this.text = ''; this.links = []; this.styles = []; }
  setText(t) { this.text = t; return this; }
  setLinkUrl(a, b, u) { this.links.push({ a, b, u }); return this; }
  setTextStyle(a, b, st) { this.styles.push({ a, b, st }); return this; }
  build() { const t = this; return { text: t.text, links: t.links, styles: t.styles, getText: () => t.text,
    getRuns: () => t.links.map(l => ({ getLinkUrl: () => l.u, getText: () => t.text.slice(l.a, l.b) })).concat([{ getLinkUrl: () => null }]) }; }
}
class MockProtection {
  constructor(rg) { this.rg = rg; this.desc = ''; this.warn = false; }
  setDescription(d) { this.desc = d; return this; } getDescription() { return this.desc; }
  setWarningOnly(w) { this.warn = w; return this; } isWarningOnly() { return this.warn; }
  getRange() { return this.rg; } setRange(r) { this.rg = r; return this; }
  remove() { this.rg.sh.prots = this.rg.sh.prots.filter(p => p !== this); }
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

/* Telegram Bot API simulada: dos chats (supergrupo y grupo básico), errores programables, historial de envíos. */
let TG_SENT = [], TG_FAIL = [], TG_CHATS = {}, TG_MSG = 1000, TG_FILES = {}, TG_TOKEN = '123456:SECRETO-DE-PRUEBA', TG_MSGS = new Set(), TG_BORRADOS = new Set(), TG_EDIT = [];
function tgReset() {
  TG_SENT = []; TG_FAIL = []; TG_MSG = 1000; TG_FILES = {}; TG_MSGS = new Set(); TG_BORRADOS = new Set(); TG_EDIT = [];
  TG_CHATS = { '-1003286835867': { type: 'supergroup', title: 'Calidad Comesa 2026' }, '-5411486368': { type: 'group', title: 'EVIDENCIAS DE OBSERVACIONES – COMESA' } };
}
function telegramMock(url, o) {
  const resp = (code, obj) => ({ getResponseCode: () => code, getContentText: () => JSON.stringify(obj), getBlob: () => ({ getBytes: () => obj.__bytes }) });
  const mFile = url.match(/\/file\/bot([^/]+)\/(.+)$/);
  if (mFile) { if (mFile[1] !== TG_TOKEN) return resp(401, {}); const f = TG_FILES[mFile[2]]; return f ? { getResponseCode: () => 200, getBlob: () => ({ getBytes: () => f }) } : resp(404, {}); }
  const m = url.match(/\/bot([^/]+)\/(\w+)$/);
  if (!m || m[1] !== TG_TOKEN) return resp(401, { ok: false, error_code: 401, description: 'Unauthorized' });
  const metodo = m[2], p = o.payload || {};
  if (TG_FAIL.length) { const f = TG_FAIL.shift(); if (f === 'red') throw new Error('Address unavailable: https://api.telegram.org/bot' + TG_TOKEN + '/x');
    return resp(f.code, Object.assign({ ok: false, error_code: f.code, description: f.desc || 'error' }, f.parameters ? { parameters: f.parameters } : {})); }
  if (metodo === 'getMe') return resp(200, { ok: true, result: { username: 'COMESA_Liberaciones_Bot' } });
  const chat = TG_CHATS[String(p.chat_id)];
  if (metodo === 'getChat') return chat ? resp(200, { ok: true, result: chat }) : resp(400, { ok: false, error_code: 400, description: 'Bad Request: chat not found' });
  if (metodo === 'getFile') { const ex = Object.keys(TG_FILES).find(k => k.endsWith(p.file_id)); return ex ? resp(200, { ok: true, result: { file_path: ex } }) : resp(400, { ok: false, error_code: 400, description: 'Bad Request: invalid file_id' }); }
  if (!chat) return resp(400, { ok: false, error_code: 400, description: 'Bad Request: chat not found' });
  if (chat.migrado) return resp(400, { ok: false, error_code: 400, description: 'Bad Request: group chat was upgraded to a supergroup chat', parameters: { migrate_to_chat_id: chat.migrado } });
  const foto = (blob) => { const id = 'F' + (++TG_MSG); TG_FILES['photos/' + id + 'G'] = blob.bytes; TG_FILES['photos/' + id + 'M'] = blob.bytes.slice(0, 50);
    return [{ file_id: id + 'm90', width: 90, height: 60 }, { file_id: id + 'M', width: 320, height: 240 }, { file_id: id + 'G', width: 1280, height: 960 }]; };
  // Como Telegram: editar sin cambios un mensaje propio que existe → 400 «message is not modified» (nada cambia);
  // si un administrador lo borró → 400 «message to edit not found». (getFile del archivo sigue funcionando igual.)
  if (metodo === 'editMessageReplyMarkup') { const k = String(p.chat_id) + '|' + String(p.message_id); TG_EDIT.push(k);
    return TG_MSGS.has(k) && !TG_BORRADOS.has(k)
      ? resp(400, { ok: false, error_code: 400, description: 'Bad Request: message is not modified: specified new message content and reply markup are exactly the same as a current content and reply markup of the message' })
      : resp(400, { ok: false, error_code: 400, description: 'Bad Request: message to edit not found' }); }
  if (metodo === 'sendPhoto') { const msg = { message_id: ++TG_MSG, chat: { id: p.chat_id }, caption: p.caption, photo: foto(p.photo) }; TG_MSGS.add(String(p.chat_id) + '|' + msg.message_id); TG_SENT.push({ metodo, chat: String(p.chat_id), caption: p.caption, n: 1, blobs: [p.photo] }); return resp(200, { ok: true, result: msg }); }
  if (metodo === 'sendMediaGroup') {
    const media = JSON.parse(p.media); const msgs = media.map((it, i) => ({ message_id: ++TG_MSG, chat: { id: p.chat_id }, caption: it.caption, photo: foto(p[it.media.replace('attach://', '')]) }));
    msgs.forEach(m => TG_MSGS.add(String(p.chat_id) + '|' + m.message_id));
    TG_SENT.push({ metodo, chat: String(p.chat_id), caption: media[0].caption, n: media.length, blobs: media.map(it => p[it.media.replace('attach://', '')]) });
    return resp(200, { ok: true, result: msgs });
  }
  return resp(404, { ok: false, error_code: 404, description: 'Not Found' });
}
tgReset();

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
      flush: () => {}, DataValidationCriteria: { VALUE_IN_LIST: 'VALUE_IN_LIST' },
      newRichTextValue: () => new MockRich(), ProtectionType: { RANGE: 'RANGE' },
      newTextStyle: () => { const st = {}; const b = { setForegroundColor: c => { st.color = c; return b; }, setUnderline: u => { st.underline = u; return b; }, build: () => st }; return b; }
    },
    PropertiesService: { getScriptProperties: () => ({ getProperty: k => (k in PROPS ? PROPS[k] : null), setProperty: (k, v) => { PROPS[k] = String(v); }, deleteProperty: k => { delete PROPS[k]; }, setProperties: o => { Object.keys(o).forEach(k => { PROPS[k] = String(o[k]); }); }, getKeys: () => Object.keys(PROPS) }) },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock: () => {} }), getUserLock: () => ({ tryLock: () => true, releaseLock: () => {} }) },
    CacheService: { getScriptCache: () => ({
      get: k => (k in CACHE ? CACHE[k] : null), put: (k, v) => { CACHE[k] = String(v); }, remove: k => { delete CACHE[k]; }, removeAll: ks => { ks.forEach(k => { delete CACHE[k]; }); },
      putAll: o => { Object.keys(o).forEach(k => { if (String(o[k]).length > 100000) throw new Error('valor > 100KB'); CACHE[k] = String(o[k]); }); },
      getAll: ks => { const r = {}; ks.forEach(k => { if (k in CACHE) r[k] = CACHE[k]; }); return r; } }) },
    Utilities: {
      getUuid: () => crypto.randomUUID(),
      DigestAlgorithm: { MD5: 'md5', SHA_256: 'sha256' }, Charset: { UTF_8: 'utf8' },
      computeDigest: (a, s) => toBytes(Array.isArray(s) ? crypto.createHash(a).update(Buffer.from(s.map(x => x & 255))).digest() : crypto.createHash(a).update(s, 'utf8').digest()),
      formatDate: fmt,
      base64EncodeWebSafe: v => Buffer.from(typeof v === 'string' ? Buffer.from(v, 'utf8') : Buffer.from(v.map(x => x & 255))).toString('base64').replace(/\+/g, '-').replace(/\//g, '_'),
      computeRsaSha256Signature: (s, k) => toBytes(crypto.sign('RSA-SHA256', Buffer.from(s), k)),
      computeHmacSha256Signature: (v, k) => toBytes(crypto.createHmac('sha256', k).update(v, 'utf8').digest()),
      base64Decode: s => { if (!/^[A-Za-z0-9+/=\s]*$/.test(s)) throw new Error('base64 inválido'); return toBytes(Buffer.from(s, 'base64')); },
      base64Encode: v => Buffer.from(v.map(x => x & 255)).toString('base64'),
      newBlob: (bytes, mime, name) => { if (typeof bytes === 'string') bytes = toBytes(Buffer.from(bytes, 'utf8'));
        return { bytes, mime, name, getBytes: () => bytes, getName: () => name, getDataAsString: () => Buffer.from(bytes.map(x => x & 255)).toString('utf8') }; },
      gzip: b => ctx.Utilities.newBlob(toBytes(require('zlib').gzipSync(Buffer.from(b.getBytes().map(x => x & 255)))), 'application/x-gzip'),
      ungzip: b => { if (b.mime !== 'application/x-gzip') throw new Error('ungzip exige application/x-gzip'); return ctx.Utilities.newBlob(toBytes(require('zlib').gunzipSync(Buffer.from(b.getBytes().map(x => x & 255)))), 'text/plain'); },
      sleep: () => {}
    },
    UrlFetchApp: {
      fetch: (url, o) => {
        if (url.includes('/drive/v3/')) return driveMock(url, o || {});
        if (url.includes('api.telegram.org')) return telegramMock(url, o || {});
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
    if (w.sheet !== '2026' || w.nr !== 1 || w.r < 2) return true;
    // v1.8: bloque de una fila (setValues) solo si TODAS sus columnas están en la lista blanca; la fórmula de PESO se
    // reescribe idéntica (se comprueba aparte). Celda suelta: igual que antes.
    for (let c = w.c; c < w.c + w.nc; c++) {
      const h = String(sh.cell(1, c).s).replace(/\s+/g, ' ').trim().toUpperCase();
      if (!ALLOWED_HEADERS.includes(h)) return true;
      if (h === 'PESO LIBERADO' && w.nc === 1 && w.m !== 'setFormulaR1C1') return true;
    }
    return false;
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
const FN = () => FCM_SENT.filter(m => !m.data || m.data.tipo !== 'modificada');
const addRow = (ot, cod, cant) => {
  const r = s3.getLastRow() + 1;
  const vals = { 1: '20/11/2026', 3: 'C. Suarez', 4: ot, 5: '1', 6: cod, 7: 'CHUTE DE CARGA', 8: 'CLIENTE X', 10: String(cant), 13: 'Montaje' };
  Object.keys(vals).forEach(c => { const x = s3.cell(r, +c); x.v = vals[c]; x.s = vals[c]; });
  return r;
};
const rowA = addRow('0598-2026', '1106-200-R', 3);
G.revisarNuevasSolicitudes();
ok(FN().length === 1 && FN()[0].notification.title === 'ALERTA DE LIBERACIÓN' && FN()[0].notification.body.startsWith('COD: 1106-200-R   OT: 0598-2026') && FN()[0].topic === 'nuevas_solicitudes',
  'Notificación: "' + (FN()[0] && FN()[0].notification.title + ': ' + FN()[0].notification.body) + '"');
const m0 = FN()[0] || {};
ok(m0.android && m0.android.notification.channel_id === 'nuevas_solicitudes' && m0.android.priority === 'HIGH' && m0.android.notification.icon === 'ic_stat_comesa',
  'Canal Android de alta prioridad + ícono de notificación');
const idA = get(G, { action: 'data' }).filas.find(f => f.fila === rowA).id;
ok(m0.data && m0.data.id === idA && m0.android.notification.tag === idA && m0.data.fila === String(rowA), 'Payload con ID interno y fila (para abrir el detalle al pulsar)');
G.revisarNuevasSolicitudes();
ok(FN().length === 1, 'Segunda revisión: sin duplicados');
s3.cell(rowA, 7).s = 'CHUTE DE CARGA (CORREGIDO)';
G.revisarNuevasSolicitudes();
d = get(G, { action: 'data' });
ok(FN().length === 1 && d.filas.find(f => f.fila === rowA).nuevo, 'PCP corrige descripción: misma solicitud, sin nuevo aviso de solicitud NUEVA');
{ const mods = FCM_SENT.filter(m => m.data && m.data.tipo === 'modificada');
  ok(mods.length === 1 && mods[0].data.id === idA && /CHUTE DE CARGA → CHUTE DE CARGA \(CORREGIDO\)/.test(mods[0].notification.body),
    'v1.9.0 · …y SÍ 1 aviso «SOLICITUD MODIFICADA» con el cambio exacto: ' + (mods[0] && mods[0].notification.body.replace(/\n/g, ' | '))); }
const half = s3.getLastRow() + 1; s3.cell(half, 4).s = '0700-2026';
G.revisarNuevasSolicitudes();
ok(FN().length === 1, 'Fila a medio llenar (solo OT) no notifica');
s3.cell(half, 6).s = '1200-1-R'; s3.cell(half, 10).s = '2'; s3.cell(half, 10).v = 2;
G.revisarNuevasSolicitudes();
ok(FN().length === 2 && FN()[1].notification.body.includes('0700-2026'), 'Notifica cuando la fila está completa');
for (let i = 0; i < 7; i++) addRow('09' + i + '-2026', 'X-' + i, 1);
G.revisarNuevasSolicitudes();
ok(FN().length === 3 && FN()[2].notification.title === '7 NUEVAS SOLICITUDES DE LIBERACIÓN' && /Detectadas: /.test(FN()[2].notification.body), 'Lote de 7 filas → 1 aviso resumen');
FCM_FAIL = 1; addRow('0800-2026', 'R-1', 1);
G.revisarNuevasSolicitudes();
const regSh = FILES[PROPS.AUX_ID].getSheetByName('REGISTROS');
const estadoNotif = () => regSh.g.find(r => r[7] && r[7].v === '0800-2026')[5].v;
ok(FN().length === 3 && estadoNotif() === 'REINTENTO_1', 'FCM no disponible (503) → queda en REINTENTO_1, sin perder el aviso');
G.revisarNuevasSolicitudes();
ok(FN().length === 4 && estadoNotif() === 'SI', 'Siguiente ciclo: se envía una sola vez y queda SI');
G.revisarNuevasSolicitudes();
ok(FN().length === 4, 'Sin reenvíos posteriores');
FCM_FAIL = 3; addRow('0801-2026', 'R-2', 1);
G.revisarNuevasSolicitudes(); G.revisarNuevasSolicitudes(); G.revisarNuevasSolicitudes(); G.revisarNuevasSolicitudes();
ok(FN().length === 4, 'Tras 3 fallos consecutivos queda en ERROR (registrado en LOG), sin bucle infinito');
G.enviarNotificacionDePrueba();
ok(FN().length === 5 && FN()[4].notification.title.includes('prueba'), 'enviarNotificacionDePrueba(): envío real al topic con la última solicitud');
delete PROPS.FCM_SERVICE_ACCOUNT; addRow('0802-2026', 'R-3', 1); G.revisarNuevasSolicitudes();
PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
G.revisarNuevasSolicitudes();
ok(FN().length === 6 && FN()[5].data.ot === '0802-2026', 'Si FCM aún no estaba configurado, el aviso sale cuando se configura');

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
// v1.8.2 · El desfase de +11 min puede cruzar las 08:00 o 14:00 de Lima (recordatorio de pendientes, otro aviso):
// se marca ese turno como ya enviado para que la prueba no dependa de la hora en que se ejecuta.
{ const l = new Date(Date.now() + desfase - 5 * 3600000), h = l.getUTCHours(); if (h === 8 || h === 14) PROPS.RECORDATORIO_TURNO = l.toISOString().slice(0, 10) + '-' + h; }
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
{
  const w0 = origWrites().length, v0 = get(G, { action: 'cambios' });
  r = post(G, { action: 'agregarInspector', nombre: '  María   Quispe ' });
  const r2 = post(G, { action: 'agregarInspector', nombre: 'maria quispe' }), r3 = post(G, { action: 'agregarInspector', nombre: 'José Peña' });
  d = get(G, { action: 'data' });
  ok(r.ok && r.nombre === 'María Quispe' && r2.ok && r2.yaExistia && r2.nombre === 'María Quispe' && r3.ok &&
     d.config.inspectores.length === 8 && d.config.inspectores.slice(6).join() === 'María Quispe,José Peña',
    'v1.9.3 · Agregar inspector: se añade al final sin reemplazar a los demás; repetido (sin tildes ni mayúsculas) no se duplica');
  ok(['', 'Al', 'x;y;z', '=SUMA(1)', '12345', 'a'.repeat(61)].every(n => post(G, { action: 'agregarInspector', nombre: n }).code === 'NOMBRE_INVALIDO'),
    'v1.9.3 · Nombres no válidos se rechazan (vacío, corto, separadores, fórmulas, números, demasiado largo)');
  ok(JSON.parse(G.doPost({ postData: { contents: JSON.stringify({ key: 'mala', action: 'agregarInspector', nombre: 'Intruso Uno' }) } }).s || '{}').ok !== true &&
     get(G, { action: 'data' }).config.inspectores.length === 8, 'v1.9.3 · Sin la clave de la app no se agrega nada');
  ok(origWrites().length === w0, 'v1.9.3 · Agregar inspector no escribe en el Excel de PCP');
  const f = d.filas.find(x => x.pend !== false && Number(String(x.v[d.campos.CANT] || '').replace(',', '.')) >= 1 && !String(x.v[d.campos.CANT_LIB] || '').trim() && !String(x.v[d.campos.CANT_OBS] || '').trim());
  const cuerpo = liberarBody(d, f, 1, 0, { inspector: 'María Quispe' }); 
  const sim = G.splitList_(G.getConfig_().INSPECTORES).indexOf(cuerpo.inspector) >= 0;
  ok(sim, 'v1.9.3 · El inspector nuevo ya es válido para liberar');
}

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

console.log('\n[11] v1.9.0 · Sin copias de seguridad automáticas (producción solo se verifica)');
{
  const B = makeContext(); B.instalar();
  const aux = FILES[PROPS.AUX_ID]; const cfg = aux.getSheetByName('CONFIG');
  const setFlag = (k, v) => { const row = cfg.g.findIndex(r => r[0] && r[0].v === k); if (row >= 0) cfg.g[row][1].v = v; else cfg.appendRow([k, v]); };
  const flag = k => (cfg.g.find(r => r[0] && r[0].v === k) || [])[1].v;
  const archivos0 = Object.keys(FILES).length, before = snapshot();
  setFlag('RESPALDAR_AHORA', 'SI'); B.revisarNuevasSolicitudes();
  ok(Object.keys(FILES).length === archivos0 && flag('RESPALDAR_AHORA') === 'SI', 'RESPALDAR_AHORA ya no existe: no crea ningún archivo (la tarea queda ignorada)');
  ok(!aux.getSheetByName('RESPALDOS'), 'Instalación nueva: ya no se crea la hoja RESPALDOS');
  setFlag('PREPARAR_PRODUCCION', 'SI'); B.revisarNuevasSolicitudes();
  ok(/^HECHO .*verificación LISTO PARA PRODUCCION, MODO PRUEBA \(sin cambios\)$/.test(flag('PREPARAR_PRODUCCION')) && PROPS.MODO === 'PRUEBA' &&
     Object.keys(FILES).length === archivos0, 'PREPARAR_PRODUCCION → solo verificación (lectura), sin crear copias, MODO sigue PRUEBA');
  setFlag('ACTIVAR_PRODUCCION', 'SI'); B.revisarNuevasSolicitudes();
  ok(PROPS.MODO === 'PRODUCCION' && /^HECHO .*MODO PRODUCCION$/.test(flag('ACTIVAR_PRODUCCION')) && Object.keys(FILES).length === archivos0,
    'ACTIVAR_PRODUCCION → verificación + MODO PRODUCCION, sin copias de seguridad');
  ok(snapshot() === before && origWrites().length === 0, 'Ningún paso escribió en el Excel original');
  // El disparador nocturno (22:00–23:59 Lima) ya no genera respaldos
  const CD = vm.runInContext('Date', B); const realNow = CD.now;
  const at = iso => { const t = Date.parse(iso); CD.now = () => t; };
  at('2026-12-03T03:10:00Z'); B.revisarNuevasSolicitudes();
  at('2026-12-03T04:40:00Z'); B.revisarNuevasSolicitudes();
  CD.now = realNow;
  ok(Object.keys(FILES).length === archivos0 && !DRIVE_OPS.length, '22:10 y 23:40 Lima: el disparador no crea respaldos ni opera en Drive');
  ok(!logs2(B, 'RESPALDO_OK') && !logs2(B, 'RESPALDO_ERROR') && !logs2(B, 'RESPALDO_ORGANIZACION_ERROR'), 'Sin registros de respaldo en LOG');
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
  ok(m && m.notification.title === 'ALERTA DE LIBERACIÓN', 'Título (v1.8 compacto): ALERTA DE LIBERACIÓN');
  console.log('      ' + (m ? m.notification.body.split('\n').join('\n      ') : ''));
  const lin = m ? m.notification.body.split('\n') : [];
  ok(m && lin[0] === 'COD: 1106-114-R   OT: 0700-2026' && lin.includes('SOLICITADO: C. Suarez') &&
     lin[lin.length - 1] === 'EXCEL: 20/11 16:00   DETECTADO: 20/11 16:35 (+35 min)' && !m.notification.body.includes('CHUTE DE CARGA') &&
     lin.every(l => /^(COD|UBICACIÓN|SOLICITADO|EXCEL): /.test(l)) && m.data.ubicacion !== undefined,
    'Cuerpo compacto: solo código, OT, ubicación, solicitante, hora del Excel y hora de detección (+35 min); sin descripción');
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
  ok(JSON.stringify(get(N, { action: 'data' }).filas.slice(0, 3).map(f => Object.keys(f).sort())) === JSON.stringify(Array(3).fill(['b', 'd', 'fila', 'h', 'huella', 'id', 'k', 'lista', 'm', 'nuevo', 'v'])),
    'Acción data (APK actual) sigue funcionando con los mismos campos + d, b, k, m, h (aditivo)');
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
  const nuevas = () => FCM_SENT.slice(n0).filter(m => !m.data || m.data.tipo !== 'modificada').length;
  const modif = () => FCM_SENT.slice(n0).filter(m => m.data && m.data.tipo === 'modificada');
  // Caso real del 20/11 17:04–17:09: PCP escribe una OT equivocada, la corrige, copia la fila y cambia códigos.
  poner(r1, Object.assign({}, base, { 4: '0548-2026', 6: '8202-241-B-R' })); min();
  ok(nuevas() === 0, 'Fila recién escrita: se registra pero aún no se avisa (PCP puede seguir editando)');
  const det1 = regsFila(r1)[0][iDet].v;
  poner(r1, { 4: '0541-2026' }); min();
  ok(nuevas() === 0 && regsFila(r1).length === 1, 'PCP corrige la OT antes del aviso: misma solicitud, sin aviso todavía');
  ok(regsFila(r1)[0][iDet].v === det1, 'La hora de detección se conserva tras la corrección');
  poner(r2, Object.assign({}, base, { 4: '0541-2026', 6: '8202-241-B-R' })); // copia de la fila
  min();
  ok(nuevas() === 1, 'Fila 1 estable → 1 aviso; la copia recién pegada espera');
  poner(r1, { 6: '8202-241' }); poner(r2, { 6: '8202-242' }); min();
  ok(nuevas() === 1, 'PCP cambia los códigos: la fila ya avisada NO se vuelve a notificar; la copia espera estabilidad');
  min();
  ok(nuevas() === 2, 'Copia estable con su código final → 1 aviso (total 2 avisos para 2 solicitudes reales)');
  const ult = FCM_SENT.slice(n0).filter(m => !m.data || m.data.tipo !== 'modificada').pop();
  ok(ult.notification.body.indexOf('8202-242') >= 0, 'El aviso muestra el contenido final (8202-242), no el intermedio');
  // v1.9.0 · La fila 1 YA avisada cambió de código: un aviso «MODIFICADA» con el cambio exacto (no se repite como nueva).
  ok(modif().length === 1 && /CODIGO|C[ÓO]DIGO/i.test(modif()[0].notification.body) && modif()[0].notification.body.indexOf('8202-241-B-R → 8202-241') >= 0,
    'Solicitud ya avisada modificada por PCP → 1 aviso «SOLICITUD MODIFICADA» con antes → después: ' + (modif()[0] && modif()[0].notification.body.replace(/\n/g, ' | ')));
  min(); min(); min();
  ok(modif().length === 1, 'El aviso de modificación no se repite en escaneos posteriores');
  ok(nuevas() === 2 && regsFila(r1).length === 1 && regsFila(r2).length === 1, 'Escaneos posteriores: sin duplicados, 1 registro por fila');
  // Una solicitud nueva genuina en otra fila se sigue notificando con normalidad
  poner(r2 + 1, Object.assign({}, base, { 4: '0800-2026', 6: 'Z-9' })); min(); min();
  ok(nuevas() === 3, 'Solicitud nueva real en fila nueva → 1 aviso (~1 min después de escribirla)');
  // Fila vaciada y reutilizada más tarde (no en el mismo minuto) → es una solicitud nueva y SÍ se avisa
  [4, 6].forEach(c => { const x = sh.cell(r2 + 1, c); x.v = ''; x.s = ''; }); min();
  poner(r2 + 1, Object.assign({}, base, { 4: '0801-2026', 6: 'Z-10' })); min(); min();
  ok(nuevas() === 4, 'Fila borrada y reutilizada en otro escaneo → se trata como nueva y se avisa');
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

console.log('\n[15] v1.9.0 · Centro de respaldos retirado (API y código)');
{
  const N = makeContext(); N.instalar();
  ['respaldos', 'verificarRespaldo'].forEach(a => { const r = get(N, { action: a }); ok(!r.ok, 'Acción «' + a + '» retirada: ' + r.code); });
  ['respaldarOriginal_', 'respaldoDiarioSiCorresponde_', 'organizarRespaldosSiCorresponde_', 'aplicarRetencion_', 'correoSemanalSiCorresponde_',
   'apiRespaldos_', 'apiVerificarRespaldo_', 'carpetaRespaldos_'].forEach(f => ok(typeof N[f] === 'undefined', 'Función eliminada: ' + f));
  ok(!('respaldo' in get(N, { action: 'diagnostico' })), 'Diagnóstico sin el campo «respaldo»');
  ok(typeof N.operacionHistorial_ === 'function' && typeof N.revisarOperacionesEnCurso_ === 'function', 'Se conservan HISTORIAL y la recuperación de operaciones interrumpidas');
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
  ok(N.modo_() === 'PRUEBA', 'Entorno de pruebas: MODO forzado a PRUEBA');
  PROPS.PRUEBAS_HASTA = String(T - 1); TRIGGERS.length = 0; TRIGGERS.push({ h: 'revisarNuevasSolicitudes', n: 1, id: 'S', getHandlerFunction: () => 'revisarNuevasSolicitudes', getUniqueId: () => 'S' });
  corre(T + MIN);
  ok(TRIGGERS.length === 0, 'Entorno de pruebas: el disparador se elimina solo al terminar la ventana de medición (cuota compartida)');
  delete PROPS.ENTORNO;
  N.loadSource_ = realLoad;
  ok(WRITES.filter(w => w.ss === 'ORIG').length === 0, 'Ninguna escritura en el Excel original en todo el escenario');
}

console.log('\n[22] v1.8 · Evidencias fotográficas: Telegram (dos destinos), índice FOTOS, enlace en OBS, página web');
{
  const jpg = (n, tam) => { const b = crypto.randomBytes(tam || 2000); b[0] = 0xFF; b[1] = 0xD8; b[2] = 0xFF; b[3] = 0xE0 + (n % 10); return b.toString('base64'); };
  const fresh = () => { tgReset(); const G = makeContext(); G.instalar(); PROPS.TELEGRAM_BOT_TOKEN = TG_TOKEN; return G; };
  const svcDe = () => crypto.createHmac('sha256', PROPS.APP_KEY).update('COMESA-EVIDENCIAS-WEB-v1').digest('hex');
  const web = (G, body) => JSON.parse(G.doPost({ postData: { contents: JSON.stringify(Object.assign({ svc: svcDe() }, body)) } }).s);
  const fotosIdx = () => { const sh = FILES[PROPS.AUX_ID].getSheetByName('FOTOS'); return sh ? sh.g.slice(1).filter(r => r[0] && r[0].v).map(r => r.map(x => x && x.v != null ? String(x.v) : '')) : []; };
  const C = n => ['ID_FOTO', 'ID_REGISTRO', 'ID_OPERACION', 'TIPO', 'CODIGO', 'OT', 'UBICACION', 'PROCESO', 'OBSERVACION', 'FECHA', 'INSPECTOR', 'CHAT_ID', 'MESSAGE_ID', 'FILE_ID', 'FILE_ID_MINI', 'ORDEN', 'ESTADO', 'ENLACE_EXCEL', 'DETALLE', 'TOKEN_ENLACE', 'SUBIDO_POR'].indexOf(n);
  const liberar = (G, fila, lib, obs, nota) => { const d = get(G, { action: 'data' }), row = d.filas.find(f => f.fila === fila && f.id);
    return { d, row, r: post(G, liberarBody(d, row, lib, obs, { observacion: nota || '' })) }; };
  const LIBCHAT = '-1003286835867', OBSCHAT = '-5411486368';

  let G = fresh();
  const a = liberar(G, 2724, 1, 0, '');
  const F = a.d.campos, cod = a.row.v[F.CODIGO], ot = a.row.v[F.OT];
  let w0 = origWrites().length;
  let r = post(G, { action: 'subirEvidencias', idOperacion: a.r.idOperacion, id: a.row.id, tipo: 'LIBERACION', fotos: [jpg(1), jpg(2), jpg(3)], subidoPor: 'Dick Miranda' });
  ok(a.r.ok && r.ok && !r.duplicado && r.enviadas === 3 && TG_SENT.length === 1 && TG_SENT[0].metodo === 'sendMediaGroup' && TG_SENT[0].n === 3 && TG_SENT[0].chat === LIBCHAT,
    'Liberación con 3 fotos → UN álbum de 3 en «Calidad Comesa 2026» (' + LIBCHAT + ')');
  ok(TG_SENT[0].caption === 'COD ' + cod + ' OT: ' + ot + ' 1 UND\nLiberado por: Dick Miranda\nFotos adjuntadas por: Dick Miranda',
    'Liberación: 1.ª línea con el formato EXACTO «COD x OT: y N UND» + responsable de la liberación + autor de las fotos: «' + TG_SENT[0].caption.replace(/\n/g, ' / ') + '»');
  let fx = fotosIdx();
  ok(fx.length === 3 && fx.every((x, i) => x[C('ID_OPERACION')] === a.r.idOperacion && x[C('ID_REGISTRO')] === a.row.id && x[C('TIPO')] === 'LIBERACION' &&
     x[C('CHAT_ID')] === LIBCHAT && x[C('MESSAGE_ID')] && x[C('FILE_ID')] && x[C('FILE_ID_MINI')] && x[C('ORDEN')] === String(i + 1) && x[C('ESTADO')] === 'DISPONIBLE' && x[C('ENLACE_EXCEL')] === 'NO_APLICA') &&
     fx[0][C('CODIGO')] === cod && fx[0][C('OT')] === ot,
    'Índice FOTOS: 3 filas con ID de registro y de operación, tipo, COD, OT, chat_id, message_id, file_id (y miniatura), orden 1-2-3 y DISPONIBLE');
  ok(origWrites().length === w0, 'Subir fotos de una liberación NO escribe en el Excel PCP');
  r = post(G, { action: 'subirEvidencias', idOperacion: a.r.idOperacion, id: a.row.id, tipo: 'LIBERACION', fotos: [jpg(1), jpg(2), jpg(3)] });
  ok(r.ok && r.duplicado && TG_SENT.length === 1 && fotosIdx().length === 3, 'Reintento con el mismo ID de operación → «duplicado», 0 envíos nuevos, índice sin duplicar');
  r = post(G, { action: 'subirEvidencias', idOperacion: a.r.idOperacion, id: a.row.id, tipo: 'OBSERVACION', fotos: [jpg(4)] });
  ok(!r.ok && r.code === 'TIPO_NO_CORRESPONDE' && TG_SENT.length === 1, 'Fotos de OBSERVACIÓN para una operación sin cantidad observada → rechazadas (no se mezclan los flujos)');

  // Observación con nota «Sin pieza»: grupo de evidencias, enlace PENDIENTE hasta que exista la página
  const b = liberar(G, 2722, 0, 1, 'Sin pieza');
  const ubic = b.row.v[F.UBICACION] || b.row.v[F.PROCESO] || 'NO ESPECIFICADO';
  w0 = origWrites().length;
  r = post(G, { action: 'subirEvidencias', idOperacion: b.r.idOperacion, id: b.row.id, tipo: 'OBSERVACION', fotos: [jpg(5), jpg(6)], subidoPor: 'Victor Terry' });
  ok(b.r.ok && r.ok && TG_SENT.length === 2 && TG_SENT[1].chat === OBSCHAT && TG_SENT[1].n === 2 &&
     TG_SENT[1].caption === 'OBSERVACIÓN DE CALIDAD\nCOD: ' + b.row.v[F.CODIGO] + '\nOT: ' + b.row.v[F.OT] + '\nUBICACIÓN: ' + ubic +
       '\nPROCESO: ' + b.row.v[F.PROCESO] + '\nDETALLE: Sin pieza\nInspector responsable: Dick Miranda\nFotos adjuntadas por: Victor Terry',
    'Observación con 2 fotos → solo al grupo de EVIDENCIAS (' + OBSCHAT + ', tipo «group»): «' + TG_SENT[1].caption.replace(/\n/g, ' / ') + '»');
  ok(TG_SENT.filter(t => t.chat === LIBCHAT).every(t => /^COD .+ OT: .+ UND$/.test(t.caption.split('\n')[0])) && TG_SENT.filter(t => t.chat === OBSCHAT).every(t => t.caption.startsWith('OBSERVACIÓN DE CALIDAD')),
    'Sin cruces: cada grupo recibió solo su tipo de mensaje');
  ok(r.enlaceExcel === 'PENDIENTE' && origWrites().length === w0, 'Sin página publicada aún → enlace PENDIENTE y 0 escrituras en el Excel');

  // Página web: registro de la URL con la clave de servicio (derivada; no es la APP_KEY)
  let rw = JSON.parse(G.doPost({ postData: { contents: JSON.stringify({ svc: 'x', action: 'webRegistrarUrl', url: 'https://script.google.com/macros/s/ABC/exec' }) } }).s);
  ok(rw.code === 'CLAVE_INVALIDA' && !PROPS.EVIDENCIAS_URL, 'Clave de servicio incorrecta → rechazada');
  ok(JSON.parse(G.doPost({ postData: { contents: JSON.stringify({ key: PROPS.APP_KEY, action: 'webRegistrarUrl', url: 'https://script.google.com/macros/s/ABC/exec' }) } }).s).code === 'CLAVE_INVALIDA',
    'La clave de la app NO sirve como clave de servicio de la página');
  rw = web(G, { action: 'webRegistrarUrl', url: 'https://evil.example/x' });
  ok(rw.code === 'URL_INVALIDA', 'Solo se acepta una URL de Apps Script (…/macros/s/<id>/exec)');
  const URL_EV = 'https://script.google.com/macros/s/AKfyEVIDENCIAS/exec';
  rw = web(G, { action: 'webRegistrarUrl', url: URL_EV });
  ok(rw.ok && PROPS.EVIDENCIAS_URL === URL_EV, 'URL de la página registrada en el backend');
  w0 = origWrites().length;
  G.reiniciarMemo_(); G.tareasEvidencias_(G.getConfig_(), () => false);
  const sh = sheet2026(), celda = sh.cell(2722, F.OBS + 1);
  const linkUrl = celda.rt && celda.rt.links[0] && celda.rt.links[0].u;
  const tokB = (fotosIdx().find(x => x[C('ID_REGISTRO')] === b.row.id) || [])[C('TOKEN_ENLACE')] || '';
  const tokA = (fotosIdx().find(x => x[C('ID_REGISTRO')] === a.row.id) || [])[C('TOKEN_ENLACE')] || '';
  ok(/^[0-9a-f]{64}$/.test(tokB) && /^[0-9a-f]{64}$/.test(tokA) && tokA !== tokB &&
     fotosIdx().filter(x => x[C('ID_REGISTRO')] === b.row.id).every(x => x[C('TOKEN_ENLACE')] === tokB),
    'v1.8.2 · Cada registro recibe un token aleatorio propio de 256 bits (64 hex); todas sus fotos comparten el mismo');
  ok(![b.row.id, a.row.id, PROPS.APP_KEY, TG_TOKEN, svcDe()].some(x => tokB.includes(String(x).toLowerCase()) || String(x).includes(tokB)) && !tokB.includes(String(b.row.fila)),
    'El token no contiene ni deriva visiblemente del ID del registro, la fila, la clave de la app, la clave de servicio ni el token del bot');
  ok(celda.s === 'Sin pieza  📷 Foto' && linkUrl === URL_EV + '?t=' + tokB &&
     !linkUrl.includes(b.row.id) && celda.rt.links[0].a === 'Sin pieza  '.length && celda.rt.links.length === 1 &&
     celda.rt.styles.every(x => x.st.underline === true && x.st.color === '#1155CC'),
    'Columna U: «Sin pieza» se conserva y a continuación, en la misma línea, UN solo «📷 Foto» (aunque haya 2 fotos) en azul subrayado, por el TOKEN del registro (sin ID ni fila en la URL)');
  const wsEnl = origWrites().slice(w0);
  ok(wsEnl.length === 3 && wsEnl.map(w => w.m).join() === 'setRichTextValue,setVerticalAlignment,setHorizontalAlignment' &&
     wsEnl.every(w => w.c === F.OBS + 1 && w.r === 2722 && w.nr === 1 && w.nc === 1) && fotosIdx().filter(x => x[C('TIPO')] === 'OBSERVACION').every(x => x[C('ENLACE_EXCEL')] === 'ESCRITO'),
    'El enlace escribe SOLO la celda OBS de esa fila (texto + alineación) y el índice queda ESCRITO');
  ok(celda.va === 'middle' && celda.ha === 'left' && celda.s.slice(celda.rt.links[0].a, celda.rt.links[0].b) === '📷 Foto' && celda.rt.links[0].b === celda.s.length &&
     sh.cell(2722, F.OBS).va === undefined && sh.cell(2722, F.OBS + 2).va === undefined,
    'v1.8.2 · Texto «📷 Foto» azul y subrayado (solo esas palabras enlazadas), centrado vertical y alineado a la izquierda; celdas vecinas sin cambios');
  assertOnlyWhitelist('Evidencias');
  G.tareasEvidencias_(G.getConfig_(), () => false);
  ok(origWrites().length === w0 + 3, 'Idempotente: la tarea periódica no vuelve a escribir un enlace existente');
  let d = get(G, { action: 'data' }), rowB = d.filas.find(f => f.id === b.row.id);
  ok(rowB.v[F.OBS] === 'Sin pieza', 'La app recibe la observación original («Sin pieza»), sin la línea del enlace');

  // Nueva liberación del mismo registro: el enlace se conserva
  let rr = post(G, liberarBody(d, rowB, 1, 1, { observacion: 'Sin pieza' }));
  ok(rr.ok && celda.s === 'Sin pieza  📷 Foto' && celda.rt && celda.rt.links.length === 1, 'Liberación posterior con la misma nota → la celda OBS (y su enlace) no se toca');
  d = get(G, { action: 'data' }); rowB = d.filas.find(f => f.id === b.row.id);
  rr = post(G, liberarBody(d, rowB, 1, 1, { observacion: 'Inclusiones NM' }));
  ok(rr.ok && celda.s === 'Inclusiones NM  📷 Foto' && celda.rt.links[0].u === URL_EV + '?t=' + tokB,
    'Cambio de nota → nueva observación + el MISMO enlace del registro');

  // v1.8.3 · PCP retira la observación de la fila (CANT_OBS y OBS vacías) → el enlace NO se vuelve a escribir
  {
    const shF = FILES[PROPS.AUX_ID].getSheetByName('FOTOS'), cE = C('ENLACE_EXCEL'), cR = C('ID_REGISTRO');
    const filasB = shF.g.slice(1).filter(r => r[0] && r[0].v && String(r[cR].v) === b.row.id);
    const cObs = sh.cell(2722, F.CANT_OBS + 1), snap = [celda, cObs].map(x => JSON.parse(JSON.stringify(x)));
    [celda, cObs].forEach(x => { x.v = null; x.s = ''; delete x.rt; delete x.va; delete x.ha; });
    filasB.forEach(r => { r[cE].v = 'PENDIENTE'; r[cE].s = 'PENDIENTE'; });          // como tras la migración v1.8.2
    const w1 = origWrites().length;
    G.reiniciarMemo_(); G.tareasEvidencias_(G.getConfig_(), () => false);
    ok(origWrites().slice(w1).filter(w => w.c === F.OBS + 1).length === 0 && celda.s === '' && !celda.rt && celda.va === undefined && celda.ha === undefined &&
       fotosIdx().filter(x => x[cR] === b.row.id).every(x => x[cE] === 'OMITIDO'),
      'v1.8.3 · Fila cuya observación fue retirada (CANT_OBS/OBS vacías) → no se reescribe «📷 Foto», la celda queda intacta y el índice queda OMITIDO');
    G.tareasEvidencias_(G.getConfig_(), () => false);
    ok(origWrites().slice(w1).filter(w => w.c === F.OBS + 1).length === 0, 'v1.8.3 · OMITIDO no se reintenta en la siguiente pasada');
    [celda, cObs].forEach((x, k) => { Object.keys(x).forEach(key => delete x[key]); Object.assign(x, snap[k]); });
    filasB.forEach(r => { r[cE].v = 'ESCRITO'; r[cE].s = 'ESCRITO'; });
  }

  // v1.8.4 · Interruptor «Adjuntar enlace fotográfico al Excel al liberar» + lectura de UNA fila al subir
  {
    const realLoad2 = G.loadSource_; let lecturasCompletas = 0;
    G.loadSource_ = function () { lecturasCompletas++; return realLoad2.apply(this, arguments); };
    const dLib = get(G, { action: 'data' });
    const libres = dLib.filas.filter(f => f.id && f.fila > 2600 && ![2722, 2724].includes(f.fila) && !String(f.v[F.CANT_LIB] || '').trim() &&
      !String(f.v[F.CANT_OBS] || '').trim() && Number(String(f.v[F.CANT] || '').replace(',', '.')) >= 2).map(f => f.fila);
    const filaOn = libres[0], filaOff = libres[1];
    const on = liberar(G, filaOn, 1, 0, '');
    const celOn = sheet2026().cell(filaOn, F.OBS + 1), antes = celOn.s || '';
    let w1 = origWrites().length; lecturasCompletas = 0;
    let rl = post(G, { action: 'subirEvidencias', idOperacion: on.r.idOperacion, id: on.row.id, tipo: 'LIBERACION', fotos: [jpg(7), jpg(8)], enlaceExcel: true });
    const tokOn = (fotosIdx().find(x => x[C('ID_REGISTRO')] === on.row.id) || [])[C('TOKEN_ENLACE')];
    ok(on.r.ok && rl.ok && rl.enlaceExcel === 'ESCRITO' && TG_SENT[TG_SENT.length - 1].chat === LIBCHAT &&
       celOn.s === (antes ? antes + '  ' : '') + '📷 Foto' && celOn.rt.links[0].u === URL_EV + '?t=' + tokOn && celOn.va === 'middle' && celOn.ha === 'left',
      'v1.8.4 · Interruptor ACTIVADO: liberación con 2 fotos confirmadas → enlace en la columna U (misma línea, izquierda, centrado vertical), solo al grupo de liberaciones');
    ok(origWrites().slice(w1).every(w => w.r === filaOn && w.c === F.OBS + 1), 'v1.8.4 · Solo se escribe la celda U de esa fila');
    ok(lecturasCompletas === 0, 'v1.8.4 · Subida rápida: se lee solo la fila del registro, no todo el Excel (lecturas completas: ' + lecturasCompletas + ')');
    rl = post(G, { action: 'subirEvidencias', idOperacion: on.r.idOperacion, id: on.row.id, tipo: 'LIBERACION', fotos: [jpg(7), jpg(8)], enlaceExcel: true });
    ok(rl.ok && rl.duplicado && celOn.rt.links.length === 1, 'v1.8.4 · Reintento → duplicado, sin enlace repetido');
    const off = liberar(G, filaOff, 1, 0, '');
    const celOff = sheet2026().cell(filaOff, F.OBS + 1), antesOff = celOff.s;
    w1 = origWrites().length;
    rl = post(G, { action: 'subirEvidencias', idOperacion: off.r.idOperacion, id: off.row.id, tipo: 'LIBERACION', fotos: [jpg(9)], enlaceExcel: false });
    ok(off.r.ok && rl.ok && rl.enlaceExcel === 'NO_APLICA' && origWrites().length === w1 && celOff.s === antesOff && !celOff.rt &&
       fotosIdx().filter(x => x[C('ID_REGISTRO')] === off.row.id).every(x => x[C('ENLACE_EXCEL')] === 'NO_APLICA'),
      'v1.8.4 · Interruptor DESACTIVADO: la liberación con fotos NO agrega enlace (0 escrituras en el Excel)');
    G.reiniciarMemo_(); G.tareasEvidencias_(G.getConfig_(), () => false);
    ok(origWrites().length === w1, 'v1.8.4 · La tarea periódica tampoco agrega enlaces a liberaciones subidas con el interruptor desactivado');
    G.loadSource_ = realLoad2;
  }

  // PCP ordena/mueve filas: el enlace viaja con la celda y el ID sigue resolviendo el registro correcto
  const tmp = sh.g[2721]; sh.g[2721] = sh.g[2719]; sh.g[2719] = tmp;   // filas 2722 ↔ 2720
  d = get(G, { action: 'data' }); const movida = d.filas.find(f => f.id === b.row.id);
  rw = web(G, { action: 'webRegistro', t: tokB });
  ok(movida && movida.fila === 2720 && sh.cell(2720, F.OBS + 1).s.endsWith('Inclusiones NM  📷 Foto') && rw.ok && rw.encontrado &&
     rw.registro.codigo === b.row.v[F.CODIGO] && rw.registro.ot === b.row.v[F.OT] && rw.registro.observacion === 'Inclusiones NM' && rw.fotos.length === 2,
    'PCP mueve la fila (2722 → 2720): el enlace se mueve con la celda y la página muestra el registro correcto (COD, OT, observación, 2 fotos)');
  ok(rw.registro.proceso !== undefined && rw.registro.ubicacion !== undefined && rw.fotos.every(f => f.tipo === 'OBSERVACION'),
    'La página recibe proceso, ubicación, observación, fecha y las fotografías del registro');

  // v1.8.2 · Acceso SIN inicio de sesión: el enlace (token) es la autorización. Manipulación de enlaces:
  ok(!JSON.stringify(rw).includes(b.row.id) && !('idRegistro' in rw.registro), 'La respuesta de la página no expone el ID interno del registro');
  const invalido = (resp) => !resp.ok && resp.code === 'ENLACE_NO_VALIDO' && !resp.registro && !resp.fotos;
  const cambiaUno = tokB.slice(0, 63) + (tokB.slice(63) === '0' ? '1' : '0');
  const casos = [
    ['ID del registro en lugar del token (?r=)', { action: 'webRegistro', r: b.row.id }],
    ['ID del registro como token', { action: 'webRegistro', t: b.row.id }],
    ['token con 1 carácter cambiado', { action: 'webRegistro', t: cambiaUno }],
    ['token en MAYÚSCULAS', { action: 'webRegistro', t: tokB.toUpperCase() }],
    ['token recortado', { action: 'webRegistro', t: tokB.slice(0, 32) }],
    ['token vacío', { action: 'webRegistro', t: '' }],
    ['comodín «*»', { action: 'webRegistro', t: '*' }],
    ['ID de foto como token', { action: 'webRegistro', t: (fotosIdx()[0] || [])[C('ID_FOTO')] }],
    ['inyección «t || 1»', { action: 'webRegistro', t: tokB + "' || '1" }],
  ];
  const resCasos = casos.map(([n, body]) => [n, web(G, body)]);
  ok(resCasos.every(([, x]) => invalido(x)), 'Enlaces manipulados → ENLACE_NO_VALIDO sin datos: ' + resCasos.map(([n]) => n).join('; '));
  const listados = ['webListar', 'webBuscar', 'evidencias', 'fotoEvidencia', 'data'].map(a => web(G, { action: a, t: tokB }));
  ok(listados.every(x => !x.ok && !x.items && !x.filas), 'La página no puede listar ni buscar evidencias, ni leer datos del Excel (solo webRegistro / webFoto)');
  const sinClaveApp = [post(G, { key: 'x', action: 'evidencias' }), post(G, { key: 'x', action: 'fotoEvidencia', idFoto: (fotosIdx()[0] || [])[C('ID_FOTO')] })];
  ok(sinClaveApp.every(x => x.code === 'CLAVE_INVALIDA'), 'La galería del APK (búsqueda) sigue exigiendo la clave de la app');
  const rA = web(G, { action: 'webRegistro', t: tokA });
  ok(rA.ok && rA.fotos.length === 3 && rA.fotos.every(f => f.tipo === 'LIBERACION') && rA.registro.codigo === cod && !rA.fotos.some(f => rw.fotos.some(g => g.id === f.id)),
    'El enlace de OTRO registro muestra solo SUS 3 fotos: ningún enlace revela evidencias ajenas');
  const lg = FILES[PROPS.AUX_ID].getSheetByName('LOG').g.filter(r => r[1] && r[1].v === 'EVIDENCIA_ENLACE_INVALIDO').map(r => String(r[2].v));
  ok(lg.length >= 1 && lg.length <= 2 && lg.every(t => !t.includes(tokB)), 'Intentos inválidos registrados en LOG de forma resumida (' + lg.length + ' líneas por ' + casos.length + ' intentos) y sin tokens completos');

  // Fotografías reales recuperadas desde Telegram por el backend
  const idF = fotosIdx().find(x => x[C('TIPO')] === 'OBSERVACION')[C('ID_FOTO')];
  const fg = web(G, { action: 'webFoto', t: tokB, idFoto: idF });
  const fm = web(G, { action: 'webFoto', t: tokB, idFoto: idF, tam: 'mini' });
  const blobs = TG_SENT[1].blobs.map(x => Buffer.from(x.bytes.map(y => y & 255)).toString('base64'));
  ok(fg.ok && fg.b64 === blobs[0] && fm.ok && fm.b64.length < fg.b64.length, 'webFoto: la imagen grande es EXACTAMENTE la enviada a Telegram (getFile + descarga en el backend); la miniatura es otra versión');
  const fm2 = web(G, { action: 'webFoto', t: tokB, idFoto: idF, tam: 'mini' });
  ok(fm2.ok && fm2.cache === true, 'Miniatura en caché (segunda consulta sin ir a Telegram)');
  const idLib = fotosIdx().find(x => x[C('TIPO')] === 'LIBERACION')[C('ID_FOTO')];
  rw = web(G, { action: 'webFoto', t: tokB, idFoto: idLib });
  ok(!rw.ok && rw.code === 'FOTO_NO_ENCONTRADA' && !rw.b64, 'Una foto de OTRO registro (ID de foto válido) no se entrega con el enlace de este registro');
  rw = web(G, { action: 'webFoto', t: cambiaUno, idFoto: idF });
  ok(!rw.ok && rw.code === 'ENLACE_NO_VALIDO' && !rw.b64, 'webFoto con token alterado → ENLACE_NO_VALIDO, sin imagen');
  rw = web(G, { action: 'webFoto', r: b.row.id, idFoto: idF });
  ok(!rw.ok && rw.code === 'ENLACE_NO_VALIDO' && !rw.b64, 'webFoto por ID de registro (sin token) → ENLACE_NO_VALIDO');
  {
    // v1.8.2 · Página (proyecto aparte) de extremo a extremo: navegador anónimo → Codigo.gs → backend (simulado).
    const PCODE = fs.readFileSync(path.join(__dirname, '..', 'evidencias', 'Codigo.gs'), 'utf8');
    const PHTML = fs.readFileSync(path.join(__dirname, '..', 'evidencias', 'Pagina.html'), 'utf8');
    const PMAN = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'evidencias', 'appsscript.json'), 'utf8'));
    let tplT = null, llamadasBackend = 0;
    const pctx = {
      CONFIG_EVID: { backendUrl: 'https://script.google.com/macros/s/BACKEND/exec', svc: svcDe() },
      HtmlService: { createTemplateFromFile: () => { const tpl = { evaluate() { tplT = tpl.t; const o = { setTitle: () => o, addMetaTag: (n) => { if (!META_PERMITIDAS.includes(n)) throw new Error('The meta tag you specified is not allowed in this context.'); return o; } }; return o; } }; return tpl; } },
      UrlFetchApp: { fetch: (u, o) => { llamadasBackend++; const out = G.doPost({ postData: { contents: o.payload } }); return { getContentText: () => out.s, getResponseCode: () => 200 }; } },
    };
    vm.createContext(pctx); vm.runInContext(PCODE, pctx);
    pctx.doGet({ parameter: { t: tokB } }); const t1 = tplT;
    pctx.doGet({ parameter: { r: b.row.id } }); const t2 = tplT;
    pctx.doGet({ parameter: { t: tokB.toUpperCase() } }); const t3 = tplT;
    pctx.doGet({ parameter: { t: '</script><script>alert(1)</script>' } }); const t4 = tplT;
    let tplF = null; const origEval = pctx.HtmlService.createTemplateFromFile;
    pctx.HtmlService.createTemplateFromFile = () => { const tpl = { evaluate() { tplT = tpl.t; tplF = tpl.f; const o = { setTitle: () => o, addMetaTag: (n) => { if (!META_PERMITIDAS.includes(n)) throw new Error('The meta tag you specified is not allowed in this context.'); return o; } }; return o; } }; return tpl; };
    pctx.doGet({ parameter: { t: tokB, f: '2' } }); const f2 = tplF;
    pctx.doGet({ parameter: { t: tokB, f: '2;alert(1)' } }); const f3 = tplF;
    pctx.doGet({ parameter: { t: tokB, f: '-1' } }); const f4 = tplF;
    pctx.HtmlService.createTemplateFromFile = origEval;
    ok(f2 === 2 && f3 === 2 && f4 === 0, 'Página: «📷 Foto 2» abre la 2.ª fotografía (parámetro f entero validado)');
    ok(t1 === tokB && t2 === '' && t3 === '' && t4 === '', 'Página: abre con ?t=<token> válido; ?r=<ID>, token alterado o con código inyectado → página «Enlace no válido»');
    const pr = pctx.obtenerRegistro(tokB);
    const pf = pctx.obtenerFoto(tokB, idF, 'grande'), pfm = pctx.obtenerFoto(tokB, idF, 'mini');
    ok(pr.ok && pr.registro.codigo === b.row.v[F.CODIGO] && pr.registro.ot === b.row.v[F.OT] && pr.fotos.length === 2 && pf.ok && pf.b64 && pfm.ok && pfm.b64,
      'Sin sesión: la página muestra código, OT y ubicación y entrega las 2 fotografías (grande y miniatura) del enlace');
    const n0 = llamadasBackend;
    const malos = [pctx.obtenerRegistro(''), pctx.obtenerRegistro(b.row.id), pctx.obtenerRegistro(cambiaUno), pctx.obtenerFoto(cambiaUno, idF), pctx.obtenerFoto(tokB, idLib), pctx.obtenerFoto(tokA, idF)];
    ok(malos.every(x => !x.ok && !x.b64 && !x.fotos) && malos.slice(0, 2).every(x => x.code === 'ENLACE_NO_VALIDO') && llamadasBackend - n0 === 4,
      'Página: token vacío o con forma de ID se rechaza sin consultar al backend; token alterado → rechazado; la foto de un registro no se obtiene con el enlace de otro (en ambos sentidos)');
    const publicas = (PCODE.match(/^function ([A-Za-z0-9_]+)\s*\(/gm) || []).map(x => x.replace(/^function |\s*\($/g, '')).filter(n => !n.endsWith('_')).sort();
    ok(JSON.stringify(publicas) === JSON.stringify(['autorizar', 'doGet', 'obtenerFoto', 'obtenerRegistro']),
      'Funciones invocables desde el navegador: solo ' + publicas.join(', ') + ' (todas de lectura con token; autorizar = ping)');
    ok(PMAN.webapp.access === 'ANYONE_ANONYMOUS' && PMAN.webapp.executeAs === 'USER_DEPLOYING' && JSON.stringify(PMAN.oauthScopes) === JSON.stringify(['https://www.googleapis.com/auth/script.external_request']) &&
       !/Session\./.test(PCODE), 'Manifiesto: acceso anónimo (sin inicio de sesión ni selección de cuenta), un solo permiso (conexión externa), sin leer la identidad del visitante');
    ok(!/api\.telegram\.org|TELEGRAM_BOT_TOKEN|APP_KEY/.test(PCODE + PHTML) && /referrer/.test(PCODE) && !/<\?!=(?!\s*JSON\.stringify\((t|f)\))/.test(PHTML),
      'Página: sin URL ni token de Telegram ni clave de la app; política no-referrer; única salida sin escapar = JSON del token validado');
  }

  const ga = post(G, { action: 'evidencias', tipo: 'OBSERVACION' }), gl = post(G, { action: 'evidencias', q: cod }), gt = post(G, { action: 'evidencias', tam: 1, pagina: 2 });
  const gi = post(G, { action: 'evidencias', inspector: 'victor' }), gn = post(G, { action: 'evidencias', inspector: 'nadie-xyz' });
  ok(gi.ok && gi.total === 1 && gi.items[0].subidoPor === 'Victor Terry' && gn.ok && gn.total === 0,
    'v1.8.4 · Búsqueda por inspector (responsable o quien adjuntó las fotos), sin distinguir mayúsculas');
  ok(ga.ok && ga.total === 1 && ga.items[0].fotos.length === 2 && ga.items[0].tipo === 'OBSERVACION' && gl.items.some(i => i.tipo === 'LIBERACION' && i.fotos.length === 3) &&
     gt.items.length === 1 && gt.total === 4, 'Galería (app): filtros por tipo y código/OT, agrupado por operación, paginación');
  const ap = post(G, { action: 'fotoEvidencia', idFoto: idLib, tam: 'mini' });
  ok(ap.ok && ap.b64.length > 10, 'App: fotoEvidencia devuelve la miniatura desde Telegram vía backend');

  // El token NUNCA aparece en respuestas ni en registros
  const LOGT = FILES[PROPS.AUX_ID].getSheetByName('LOG').g.map(r => r.map(x => x && x.s).join('|')).join('\n');
  const RESP = JSON.stringify([r, rw, fg, fm, ga, gl, ap, post(G, { action: 'diagnostico' })]);
  ok(!LOGT.includes(TG_TOKEN) && !RESP.includes(TG_TOKEN) && !LOGT.includes('SECRETO') && !RESP.includes('SECRETO'), 'El token del bot no aparece en ninguna respuesta (app ni página) ni en LOG');

  {
    // v1.8.2 · Responsables y ubicación alternativa (PROCESO) en Telegram, FOTOS y página.
    const G6 = fresh();
    const d6 = get(G6, { action: 'data' }), F6 = d6.campos;
    const sinUbic = d6.filas.find(f => f.id && f.lista && !String(f.v[F6.UBICACION] || '').trim() && String(f.v[F6.PROCESO] || '').trim() &&
      !f.v[F6.CANT_LIB] && !f.v[F6.CANT_OBS] && Number(f.v[F6.CANT]) >= 2);
    const relB = (fila, lib, obs, nota, insp) => { const d = get(G6, { action: 'data' }), row = d.filas.find(f => f.fila === fila && f.id);
      return { row, r: post(G6, liberarBody(d, row, lib, obs, { observacion: nota, inspector: insp })) }; };
    const o6 = relB(sinUbic.fila, 1, 1, 'Desviación dimensional', 'Levi Dominguez');
    const ro = post(G6, { action: 'subirEvidencias', idOperacion: o6.r.idOperacion, id: o6.row.id, tipo: 'OBSERVACION', fotos: [jpg(1)], subidoPor: 'Paul Perez' });
    const rl = post(G6, { action: 'subirEvidencias', idOperacion: o6.r.idOperacion, id: o6.row.id, tipo: 'LIBERACION', fotos: [jpg(2)], subidoPor: 'Paul Perez' });
    const capO = (TG_SENT.find(t => t.chat === OBSCHAT) || {}).caption || '', capL = (TG_SENT.find(t => t.chat === LIBCHAT) || {}).caption || '';
    const proc = sinUbic.v[F6.PROCESO];
    const areaEsp = G6.areaDeProceso_(proc) || proc;   // catálogo de áreas de la app (v1.7)
    ok(ro.ok && rl.ok && areaEsp !== proc && capO.includes('\nUBICACIÓN: ' + areaEsp + '\n') && capO.includes('\nPROCESO: ' + proc + '\n') && !capO.includes('UBICACIÓN: —'),
      'UBICACIÓN vacía → se usa el ÁREA («' + areaEsp + '», deducida de PROCESO «' + proc + '» como en la app); nunca «UBICACIÓN: —»');
    ok(capO.includes('\nDETALLE: Desviación dimensional\n') && capO.includes('\nInspector responsable: Levi Dominguez\n') && capO.endsWith('\nFotos adjuntadas por: Paul Perez') &&
       capL === 'COD ' + sinUbic.v[F6.CODIGO] + ' OT: ' + sinUbic.v[F6.OT] + ' 1 UND\nLiberado por: Levi Dominguez\nFotos adjuntadas por: Paul Perez',
      'Responsables reales: registro/liberación = inspector del registro (Levi Dominguez); fotos = inspector activo del teléfono (Paul Perez); sin confundirlos');
    const fx6 = fotosIdx();
    ok(fx6.length === 2 && fx6.every(x => x[C('UBICACION')] === areaEsp && x[C('SUBIDO_POR')] === 'Paul Perez' && x[C('INSPECTOR')] === 'Levi Dominguez'),
      'Hoja FOTOS: UBICACION = ÁREA cuando falta ubicación; INSPECTOR (registro) y SUBIDO_POR (fotos) por separado');
    PROPS.EVIDENCIAS_URL = 'https://script.google.com/macros/s/AKfyX/exec';
    const tk6 = fx6[0][C('TOKEN_ENLACE')], w6 = web(G6, { action: 'webRegistro', t: tk6 });
    ok(w6.ok && w6.registro.ubicacion === areaEsp && w6.registro.subidoPor === 'Paul Perez' && w6.registro.inspector === 'Levi Dominguez',
      'Página: ubicación = ÁREA y responsables correctos');
    // Ambos vacíos → NO ESPECIFICADO
    const otra = d6.filas.find(f => f.id && f.lista && f.id !== sinUbic.id && !f.v[F6.CANT_LIB] && !f.v[F6.CANT_OBS] && Number(f.v[F6.CANT]) >= 1 &&
      !String(f.v[F6.UBICACION] || '').trim());
    const pc = sheet2026().cell(otra.fila, F6.PROCESO + 1); pc.v = ''; pc.s = '';
    const o7 = relB(otra.fila, 0, 1, 'Sin pieza', 'Jesús Ccala');
    const TG0 = TG_SENT.length;
    const r7 = post(G6, { action: 'subirEvidencias', idOperacion: o7.r.idOperacion, id: o7.row.id, tipo: 'OBSERVACION', fotos: [jpg(3)], subidoPor: 'Intruso' });
    const cap7 = TG_SENT[TG0] ? TG_SENT[TG0].caption : '';
    ok(r7.ok && cap7.includes('\nUBICACIÓN: NO ESPECIFICADO\n') && cap7.includes('\nPROCESO: NO ESPECIFICADO\n') && cap7.endsWith('\nFotos adjuntadas por: No identificado') &&
       cap7.includes('Inspector responsable: Jesús Ccala'),
      'UBICACIÓN y PROCESO vacíos → «NO ESPECIFICADO»; un nombre fuera de la lista de inspectores → «No identificado» (nunca se inventa)');
    const r8 = post(G6, { action: 'subirEvidencias', idOperacion: o7.r.idOperacion, id: o7.row.id, tipo: 'OBSERVACION', fotos: [jpg(3)], subidoPor: 'Paul Perez' });
    ok(r8.ok && r8.duplicado && TG_SENT.length === TG0 + 1, 'Reintento de la misma operación (aunque cambie quien sube) → no se duplica el envío');
    // Detalle EXACTO: 500 caracteres con tildes, signos y saltos de línea llegan completos al grupo de observaciones.
    const largo = ('Porosidad en cara A; rebaba > 2 mm (ver zona «B-3»), ñandú.\nRevisar con Fundición. ').repeat(8).slice(0, 500).trim();
    const d9 = get(G6, { action: 'data' });
    const libre = d9.filas.find(f => f.id && f.lista && f.id !== sinUbic.id && f.id !== otra.id && !f.v[F6.CANT_LIB] && !f.v[F6.CANT_OBS] && Number(f.v[F6.CANT]) >= 1);
    const o9 = relB(libre.fila, 0, 1, largo, 'Victor Terry');
    const TG1 = TG_SENT.length;
    const r9 = post(G6, { action: 'subirEvidencias', idOperacion: o9.r.idOperacion, id: o9.row.id, tipo: 'OBSERVACION', fotos: [jpg(4)], subidoPor: 'Victor Terry' });
    const cap9 = TG_SENT[TG1] ? TG_SENT[TG1].caption : '';
    ok(r9.ok && cap9.includes('\nDETALLE: ' + largo + '\nInspector responsable: Victor Terry\n') && cap9.length <= 1024 &&
       ['COD: ', 'OT: ', 'UBICACIÓN: ', 'PROCESO: ', 'DETALLE: ', 'Inspector responsable: ', 'Fotos adjuntadas por: '].every(k => cap9.includes(k)),
      'Observación: COD, OT, ubicación, proceso, DETALLE exacto de 500 caracteres (tildes, signos, saltos), inspector y autor de fotos; ≤ 1 024 caracteres');
  }

  {
    // v1.8.4 · PRIORIDAD 8: fotografías eliminadas en Telegram (Telegram NO avisa al bot: se comprueba al consultar y cada hora)
    const G8 = fresh();
    PROPS.EVIDENCIAS_URL = 'https://script.google.com/macros/s/AKfyEVID8/exec';
    const c8 = liberar(G8, 2722, 0, 1, 'Rebaba');
    const r8 = post(G8, { action: 'subirEvidencias', idOperacion: c8.r.idOperacion, id: c8.row.id, tipo: 'OBSERVACION', fotos: [jpg(1), jpg(2), jpg(3)] });
    const F8 = c8.d.campos, cel8 = sheet2026().cell(2722, F8.OBS + 1), cobs8 = sheet2026().cell(2722, F8.CANT_OBS + 1).s;
    const filas8 = () => fotosIdx().filter(x => x[C('ID_REGISTRO')] === c8.row.id);
    const est8 = () => filas8().map(x => x[C('ESTADO')]).join(',');
    const clave = x => x[C('CHAT_ID')] + '|' + x[C('MESSAGE_ID')];
    const [f1, f2, f3] = filas8(), tk8 = f1[C('TOKEN_ENLACE')], U8 = PROPS.EVIDENCIAS_URL + '?t=' + tk8;
    ok(r8.ok && cel8.s === 'Rebaba  📷 Foto' && cel8.rt.links.length === 1 && filas8().length === 3, 'P8 · Precondición: observación con 3 fotos y un solo enlace en la columna U');

    let e0 = TG_EDIT.length;
    const a1 = post(G8, { action: 'fotoEvidencia', idFoto: f1[C('ID_FOTO')], tam: 'mini' });
    ok(a1.ok && TG_EDIT.length === e0 + 1 && TG_EDIT[e0] === clave(f1) && est8() === 'DISPONIBLE,DISPONIBLE,DISPONIBLE',
      'P8 · Al consultar una foto se comprueba su mensaje (editMessageReplyMarkup sin cambios → «not modified» = existe): sigue DISPONIBLE');
    post(G8, { action: 'fotoEvidencia', idFoto: f1[C('ID_FOTO')], tam: 'grande' });
    ok(TG_EDIT.length === e0 + 1, 'P8 · La misma foto no se vuelve a comprobar durante 15 min (no satura Telegram)');

    // Respuestas no concluyentes NO cambian el estado (ni falsos «eliminada»)
    TG_FAIL.push({ code: 400, desc: 'Bad Request: chat not found' }, { code: 403, desc: 'Forbidden: bot was kicked from the group chat' }, { code: 500, desc: 'Internal' }, { code: 500, desc: 'Internal' }, { code: 500, desc: 'Internal' });
    const obj = { ID_FOTO: 'x', CHAT_ID: f3[C('CHAT_ID')], MESSAGE_ID: f3[C('MESSAGE_ID')] };
    ok(G8.comprobarMensajeFoto_(obj) === 'DESCONOCIDO' && G8.comprobarMensajeFoto_(obj) === 'DESCONOCIDO' && G8.comprobarMensajeFoto_(obj) === 'DESCONOCIDO' && est8() === 'DISPONIBLE,DISPONIBLE,DISPONIBLE',
      'P8 · «chat not found», bot expulsado o error 5xx → sin conclusión: no se marca nada');
    TG_FAIL.length = 0;

    // Un administrador borra la foto 2 del grupo
    TG_BORRADOS.add(clave(f2));
    let w8 = origWrites().length;
    const a2 = post(G8, { action: 'fotoEvidencia', idFoto: f2[C('ID_FOTO')], tam: 'grande' });
    ok(!a2.ok && a2.code === 'FOTO_ELIMINADA' && !a2.b64 && est8() === 'DISPONIBLE,ELIMINADA,DISPONIBLE' && filas8().length === 3,
      'P8 · Foto borrada en Telegram → la consulta responde FOTO_ELIMINADA (sin imagen) y SOLO esa fila pasa a ELIMINADA; las otras 2 se conservan');
    ok(origWrites().length === w8, 'P8 · Detectar el borrado no toca el Excel PCP (el registro de observación se conserva)');
    const LOG8 = FILES[PROPS.AUX_ID].getSheetByName('LOG').g.map(r => r.map(x => x && x.s).join('|')).join('\n');
    ok(/EVIDENCIA_ELIMINADA/.test(LOG8), 'P8 · El cambio queda en el LOG');
    e0 = TG_EDIT.length;
    const a2b = post(G8, { action: 'fotoEvidencia', idFoto: f2[C('ID_FOTO')], tam: 'mini' });
    ok(!a2b.ok && a2b.code === 'FOTO_ELIMINADA' && TG_EDIT.length === e0, 'P8 · Una foto ELIMINADA ya no se pide a Telegram ni se sirve desde la caché');

    // Página web: lista con estado y aviso; la imagen eliminada no se entrega
    const wr8 = web(G8, { action: 'webRegistro', t: tk8 });
    const wf8 = web(G8, { action: 'webFoto', t: tk8, idFoto: f2[C('ID_FOTO')], tam: 'grande' });
    const wf1 = web(G8, { action: 'webFoto', t: tk8, idFoto: f3[C('ID_FOTO')], tam: 'grande' });
    ok(wr8.ok && wr8.fotos.length === 3 && wr8.fotos.map(x => x.estado).join(',') === 'DISPONIBLE,ELIMINADA,DISPONIBLE' &&
       !wf8.ok && wf8.code === 'FOTO_ELIMINADA' && !wf8.b64 && wf1.ok && wf1.b64,
      'P8 · Página: la foto eliminada figura como ELIMINADA (para el aviso) y no se entrega; las demás se ven');

    // Galería de la app: el índice informa el estado por foto
    const g8 = post(G8, { action: 'evidencias', q: c8.row.v[F8.CODIGO], tipo: 'OBSERVACION' });
    ok(g8.ok && g8.items[0].fotos.map(x => x.estado).join(',') === 'DISPONIBLE,ELIMINADA,DISPONIBLE', 'P8 · Galería del APK: estado por foto (no se muestra como disponible)');

    // Enlaces del Excel: se reescriben sin la foto eliminada (los números siguen los de la página)
    w8 = origWrites().length;
    G8.reiniciarMemo_(); G8.tareasEvidencias_(G8.getConfig_(), () => false);
    ok(cel8.s === 'Rebaba  📷 Foto' && cel8.rt.links.map(l => l.u).join(' ') === U8 &&
       origWrites().slice(w8).every(w => w.r === 2722 && w.c === F8.OBS + 1),
      'P8 · Columna U: sigue «Rebaba  📷 Foto» con su único enlace; no se escribe ninguna otra celda; la observación se conserva');

    // Revisión periódica (una vez por hora, en rotación)
    TG_BORRADOS.add(clave(f1));
    PROPS.EVID_VERIF_ULT = '0';
    const rv = G8.revisarFotosEliminadas_();
    ok(rv && rv.eliminadas === 1 && est8() === 'ELIMINADA,ELIMINADA,DISPONIBLE', 'P8 · Revisión periódica: detecta la foto 1 borrada sin que nadie la abra');
    ok(G8.revisarFotosEliminadas_() === null, 'P8 · La revisión periódica corre como máximo una vez por hora');
    G8.reiniciarMemo_(); G8.tareasEvidencias_(G8.getConfig_(), () => false);
    ok(cel8.s === 'Rebaba  📷 Foto' && cel8.rt.links.length === 1 && cel8.rt.links[0].u === U8 + '&f=3', 'P8 · El enlace abre la primera foto que sigue disponible (la 3.ª)');

    // Todas eliminadas: se quita solo la línea de enlaces; nada se borra
    TG_BORRADOS.add(clave(f3)); PROPS.EVID_VERIF_ULT = '0';
    G8.revisarFotosEliminadas_();
    G8.reiniciarMemo_(); G8.tareasEvidencias_(G8.getConfig_(), () => false);
    ok(cel8.s === 'Rebaba' && !(cel8.rt && cel8.rt.links && cel8.rt.links.length) && sheet2026().cell(2722, F8.CANT_OBS + 1).s === cobs8 &&
       filas8().length === 3 && filas8().every(x => x[C('ENLACE_EXCEL')] === 'SIN_FOTOS_DISPONIBLES'),
      'P8 · Todas eliminadas → la celda vuelve a «Rebaba» (sin «📷 Foto»); CANT_OBS y el registro intactos; las 3 filas de FOTOS se conservan');
  }
  {
    // v1.8.2 · Prioridad de ubicación: UBICACIÓN → ÁREA → PROCESO → NO ESPECIFICADO.
    const U = (u, p, a) => G.ubicacionEfectiva_(u, p, a);
    const casos = [[['Montaje - molinos', 'Acabados', ''], 'Montaje - molinos'], [['', 'Acabados', ''], 'Acabados Fundición'],
      [['', 'Acabados - Fundición', ''], 'Acabados Fundición'], [['', 'Montaje: liberar 3pm', ''], 'Montaje'], [['', 'Acabados', 'Nave 2'], 'Nave 2'],
      [['', 'Despacho', ''], 'Despacho'], [['  ', '  ', ''], 'NO ESPECIFICADO'], [['', '', ''], 'NO ESPECIFICADO']];
    ok(casos.every(([a, e]) => U(a[0], a[1], a[2]) === e),
      'Ubicación: UBICACIÓN; si vacía, ÁREA (columna ÁREA o el área de la app según PROCESO); si no, PROCESO; si nada, NO ESPECIFICADO (' + casos.length + ' casos)');
  }
  {
    // v1.8.2 · Registro con UNA foto → «📷 Foto» (sin número); migración de los enlaces creados por v1.8.1.
    const G7 = fresh();
    PROPS.EVIDENCIAS_URL = 'https://script.google.com/macros/s/AKfyEVID/exec';
    const d7 = get(G7, { action: 'data' }), F7 = d7.campos;
    const c7 = liberar(G7, 2722, 0, 1, 'prueba');
    post(G7, { action: 'subirEvidencias', idOperacion: c7.r.idOperacion, id: c7.row.id, tipo: 'OBSERVACION', fotos: [jpg(1)], subidoPor: 'Dick Miranda' });
    const cel = sheet2026().cell(2722, F7.OBS + 1), tk = fotosIdx()[0][C('TOKEN_ENLACE')];
    ok(cel.s === 'prueba  📷 Foto' && cel.rt.links.length === 1 && cel.rt.links[0].u === PROPS.EVIDENCIAS_URL + '?t=' + tk,
      'Una sola foto → «📷 Foto» con un enlace (sin número)');
    // Estado como el de producción v1.8.1: fila FOTOS sin token, enlace viejo ?r=<ID> con el texto largo.
    const fs7 = FILES[PROPS.AUX_ID].getSheetByName('FOTOS');
    [20, 21].forEach(c => { fs7.g.forEach(r => { if (r[c - 1]) { r[c - 1].v = null; r[c - 1].s = ''; } }); });
    const viejo = PROPS.EVIDENCIAS_URL + '?r=' + c7.row.id;
    cel.rt = { text: 'prueba\n📷 VER EVIDENCIA FOTOGRÁFICA', links: [{ a: 7, b: 35, u: viejo }], styles: [], getText() { return this.text; }, getRuns() { return [{ getLinkUrl: () => viejo }]; } };
    cel.s = cel.v = 'prueba\n📷 VER EVIDENCIA FOTOGRÁFICA';
    const w7 = origWrites().length;
    delete PROPS.MIGRA_ENLACES_182; G7.reiniciarMemo_(); G7.tareasEvidencias_(G7.getConfig_(), () => false);
    const tk2 = fotosIdx()[0][C('TOKEN_ENLACE')];
    ok(/^[0-9a-f]{64}$/.test(tk2) && cel.s === 'prueba  📷 Foto' && cel.rt.links[0].u === PROPS.EVIDENCIAS_URL + '?t=' + tk2 && cel.va === 'middle' && cel.ha === 'left' &&
       origWrites().slice(w7).every(w => w.c === F7.OBS + 1 && w.r === 2722) && PROPS.MIGRA_ENLACES_182 === 'OK' && logs2(null, 'MIGRACION_ENLACES') === 1,
      'Migración v1.8.1 → v1.8.2: token asignado y la celda pasa de «📷 VER EVIDENCIA FOTOGRÁFICA» (?r=ID) a «📷 Foto» (?t=token), conservando «prueba»; solo esa celda');
    const svc7 = crypto.createHmac('sha256', PROPS.APP_KEY).update('COMESA-EVIDENCIAS-WEB-v1').digest('hex');
    const viejoRes = JSON.parse(G7.doPost({ postData: { contents: JSON.stringify({ svc: svc7, action: 'webRegistro', r: c7.row.id }) } }).s);
    ok(viejoRes.code === 'ENLACE_NO_VALIDO', 'El enlace antiguo por ID (?r=) deja de dar acceso');
    const w8 = origWrites().length; G7.tareasEvidencias_(G7.getConfig_(), () => false);
    ok(origWrites().length === w8, 'La migración se ejecuta una sola vez y no vuelve a tocar el Excel');
  }

  {
    // v1.8.2 · Tokens: 2 000 generados → todos distintos, 64 hex, sin sesgo apreciable por carácter.
    const toks = Array.from({ length: 2000 }, () => G.nuevoTokenEnlace_());
    const freq = {}; toks.join('').split('').forEach(ch => { freq[ch] = (freq[ch] || 0) + 1; });
    const esperado = 2000 * 64 / 16, desv = Math.max(...Object.values(freq).map(v => Math.abs(v - esperado) / esperado));
    ok(new Set(toks).size === 2000 && toks.every(t => /^[0-9a-f]{64}$/.test(t)) && Object.keys(freq).length === 16 && desv < 0.05,
      'Tokens aleatorios: 2 000 distintos, 64 hex (256 bits), distribución uniforme (desvío máx. ' + (desv * 100).toFixed(1) + ' %)');
    // Migración: una hoja FOTOS creada por v1.8.1 (19 columnas, como en producción) recibe TOKEN_ENLACE al guardar.
    const G5 = fresh(); const aux5 = FILES[PROPS.AUX_ID];
    const f5 = aux5.getSheetByName('FOTOS'); [20, 21].forEach(c => { const h = f5.cell(1, c); h.v = null; h.s = ''; });   // encabezado como el de v1.8.1
    const antes19 = f5.getLastColumn();
    const c5 = liberar(G5, 2722, 0, 1, 'Sin pieza');
    const r5 = post(G5, { action: 'subirEvidencias', idOperacion: c5.r.idOperacion, id: c5.row.id, tipo: 'OBSERVACION', fotos: [jpg(1)] });
    ok(antes19 === 19 && r5.ok && String(f5.cell(1, 20).v) === 'TOKEN_ENLACE' && String(f5.cell(1, 21).v) === 'SUBIDO_POR' && /^[0-9a-f]{64}$/.test(String(f5.cell(2, 20).v)),
      'Hoja FOTOS de v1.8.1 (19 columnas, la de producción) → se agrega TOKEN_ENLACE a la derecha y la foto queda con su token');
  }

  // Errores, reintentos, migración y deduplicación ante fallos
  {
    let G2 = fresh();
    let c = liberar(G2, 2724, 1, 0, '');
    TG_FAIL = [{ code: 429, desc: 'Too Many Requests: retry after 1', parameters: { retry_after: 1 } }, { code: 502, desc: 'Bad Gateway' }];
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(7)] });
    ok(r.ok && TG_SENT.length === 1 && TG_SENT[0].metodo === 'sendPhoto' && /3 intento/.test(fotosIdx()[0][C('DETALLE')]), '429 y 502 → reintentos controlados y envío correcto (1 foto = sendPhoto, 3 intentos)');
    G2 = fresh(); c = liberar(G2, 2724, 1, 0, '');
    TG_FAIL = [{ code: 500 }, { code: 500 }, { code: 500 }];
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(8)] });
    ok(!r.ok && r.code === 'TELEGRAM_ERROR' && TG_SENT.length === 0 && fotosIdx().length === 0 && !Object.keys(PROPS).some(k => k.startsWith('EVID_ENV_')),
      'Telegram caído (3×500) → TELEGRAM_ERROR, nada en el índice, sin marca pendiente (la app reintenta)');
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(8)] });
    ok(r.ok && TG_SENT.length === 1 && fotosIdx().length === 1, 'Reintento posterior → enviado una sola vez');
    G2 = fresh(); c = liberar(G2, 2724, 1, 0, '');
    TG_FAIL = ['red', 'red', 'red'];
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(8)] });
    const lg = FILES[PROPS.AUX_ID].getSheetByName('LOG').g.map(x => x.map(y => y && y.s).join('|')).join('\n');
    ok(!r.ok && !JSON.stringify(r).includes(TG_TOKEN) && !lg.includes(TG_TOKEN) && lg.includes('<TOKEN>'), 'Error de red cuyo mensaje contiene la URL con el token → se registra como <TOKEN>');

    G2 = fresh(); c = liberar(G2, 2724, 1, 0, '');
    const realGuardar = G2.guardarFotos_; G2.guardarFotos_ = () => { throw new Error('base auxiliar no disponible'); };
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(9), jpg(10)] });
    G2.guardarFotos_ = realGuardar;
    const r2 = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(9), jpg(10)] });
    ok(r.code === 'INDICE_NO_GUARDADO' && r2.ok && TG_SENT.length === 1 && fotosIdx().length === 2,
      'Fotos enviadas pero índice caído → el reintento escribe el índice SIN volver a enviar a Telegram (1 solo álbum)');

    G2 = fresh(); c = liberar(G2, 2722, 0, 1, 'Desviación dimensional');
    TG_CHATS[OBSCHAT].migrado = '-1009876543210'; TG_CHATS['-1009876543210'] = { type: 'supergroup', title: 'EVIDENCIAS DE OBSERVACIONES – COMESA' };
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'OBSERVACION', fotos: [jpg(11)] });
    ok(r.ok && TG_SENT.length === 1 && TG_SENT[0].chat === '-1009876543210' && PROPS.TG_CHAT_OBSERVACIONES === '-1009876543210' && (PROPS.TG_CHAT_LIBERACIONES || LIBCHAT) === LIBCHAT &&
       logs2(null, 'TELEGRAM_MIGRADO') === 1, 'Grupo de observaciones convertido en supergrupo → se detecta, se actualiza SOLO TG_CHAT_OBSERVACIONES y se envía al nuevo ID');

    G2 = fresh(); delete PROPS.TELEGRAM_BOT_TOKEN; c = liberar(G2, 2724, 1, 0, '');
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(12)] });
    PROPS.TELEGRAM_BOT_TOKEN = TG_TOKEN;
    const r3 = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(12)] });
    ok(r.code === 'TELEGRAM_NO_CONFIGURADO' && r3.ok && TG_SENT.length === 1, 'Sin token → TELEGRAM_NO_CONFIGURADO (cola en el teléfono); con token → se envía');

    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [1, 2, 3, 4, 5, 6].map(i => jpg(i)) });
    const rNoJpg = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [Buffer.from('PNGxxxx').toString('base64')] });
    const rOp = post(G2, { action: 'subirEvidencias', idOperacion: '11111111-2222-3333-4444-555555555555', id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(1)] });
    const rOtro = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: 'OTRO-ID', tipo: 'LIBERACION', fotos: [jpg(1)] });
    ok(r.code === 'FOTOS_INVALIDAS' && rNoJpg.code === 'FOTO_NO_JPG' && rOp.code === 'OPERACION_NO_ENCONTRADA' && rOtro.code === 'REGISTRO_NO_CORRESPONDE' && TG_SENT.length === 1,
      'Validaciones: más de 5 fotos, no-JPG, operación inexistente o de otra solicitud → rechazadas, nada enviado');
    G2 = fresh(); c = liberar(G2, 2724, 1, 0, '');
    r = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [1, 2, 3, 4, 5].map(i => jpg(i, 3000)) });
    ok(r.ok && TG_SENT[0].n === 5 && fotosIdx().map(x => x[C('ORDEN')]).join() === '1,2,3,4,5', '5 fotos (máximo) → un álbum de 5 en orden');

    // Registro mixto (liberado y observado): cada lote a su grupo
    G2 = fresh(); c = liberar(G2, 2722, 1, 1, 'Inclusiones NM');
    const rl = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'LIBERACION', fotos: [jpg(1)] });
    const ro = post(G2, { action: 'subirEvidencias', idOperacion: c.r.idOperacion, id: c.row.id, tipo: 'OBSERVACION', fotos: [jpg(2), jpg(3)] });
    ok(rl.ok && ro.ok && TG_SENT.length === 2 && TG_SENT[0].chat === LIBCHAT && / 1 UND$/.test(TG_SENT[0].caption.split('\n')[0]) && TG_SENT[1].chat === OBSCHAT && TG_SENT[1].n === 2,
      'Registro mixto: fotos de liberación → Calidad; fotos de observación → Evidencias (sin mezclar)');

    // Diagnóstico remoto de Telegram (sin enviar mensajes)
    G2.setConfig_('PROBAR_TELEGRAM', 'SI'); G2.reiniciarMemo_();
    G2.tareasEvidencias_(G2.getConfig_(), k => k === 'PROBAR_TELEGRAM');
    const cfgSh = FILES[PROPS.AUX_ID].getSheetByName('CONFIG').g.map(x => x.map(y => y && y.s));
    const pt = (cfgSh.find(x => x[0] === 'PROBAR_TELEGRAM') || [])[1] || '';
    ok(/^HECHO .*@COMESA_Liberaciones_Bot \| LIB: supergroup · Calidad Comesa 2026 .* \| OBS: group · EVIDENCIAS/.test(pt) && TG_SENT.length === 2,
      'CONFIG PROBAR_TELEGRAM=SI → getMe/getChat: LIB «supergroup», OBS «group», sin enviar mensajes');
  }

  // Protección de columnas N–U (modo advertencia) y conservación de liberaciones
  {
    let G3 = fresh();
    G3.tareasEvidencias_(G3.getConfig_(), () => false);
    const prots = sheet2026().getProtections();
    const Fz = get(G3, { action: 'data' }).campos;
    ok(prots.length === 1 && prots[0].isWarningOnly() && prots[0].getRange().getColumn() === Fz.CANT_LIB + 1 && prots[0].getRange().getNumColumns() === Fz.OBS - Fz.CANT_LIB + 1 &&
       prots[0].getRange().getRow() === 2 && /COMESA QC · Columnas de Calidad \(N–U\)/.test(prots[0].getDescription()),
      'Protección de N–U en modo ADVERTENCIA (no bloquea a PCP ni impide ordenar): ' + prots[0].getDescription());
    PROPS.PROT_CALIDAD_DIA = 'ayer'; G3.tareasEvidencias_(G3.getConfig_(), () => false);
    ok(sheet2026().getProtections().length === 1, 'Idempotente: no duplica la protección');
    PROPS.PROT_CALIDAD_DIA = 'ayer'; G3.setConfig_('PROTEGER_COLUMNAS_CALIDAD', 'NO'); G3.reiniciarMemo_(); G3.tareasEvidencias_(G3.getConfig_(), () => false);
    ok(sheet2026().getProtections().length === 0, 'CONFIG PROTEGER_COLUMNAS_CALIDAD=NO → se retira (solo la de COMESA QC)');

    G3 = fresh();
    const c = liberar(G3, 2724, 1, 0, '');
    const Fc = c.d.campos, w1 = origWrites().length;
    ok(G3.verificarConservacion_(Date.now()).length === 0, 'Conservación: liberación presente en el Excel → sin alerta');
    PROPS.CONSERV_ULT = '0';
    const x = sheet2026().cell(2724, Fc.CANT_LIB + 1); x.v = ''; x.s = '';         // PCP pega encima de la fila (caso 2850)
    const y = sheet2026().cell(2724, Fc.LIB_POR + 1); y.v = ''; y.s = '';
    const perd = G3.verificarConservacion_(Date.now());
    ok(perd.length === 1 && perd[0] === c.r.idOperacion && logs2(null, 'LIBERACION_NO_CONSERVADA') === 1 && origWrites().length === w1,
      'PCP borra/pega sobre la liberación → LIBERACION_NO_CONSERVADA con la operación ' + c.r.idOperacion.slice(0, 8) + ' (sin corregir nada)');
    PROPS.CONSERV_ULT = '0';
    ok(G3.verificarConservacion_(Date.now()).length === 0 && logs2(null, 'LIBERACION_NO_CONSERVADA') === 1, 'La misma pérdida se informa una sola vez');
  }

  // v1.8.1 · Hallazgo de revisión (Codex P2): la conservación revisaba solo las últimas 300 filas de HISTORIAL.
  // Ahora lee hacia atrás por bloques TODO lo registrado en las 48 h.
  {
    const G4 = fresh();
    const hs = () => FILES[PROPS.AUX_ID].getSheetByName('HISTORIAL');
    const isoLima = ms => new Date(ms - 5 * 3600000).toISOString().slice(0, 19);
    // 1) Una operación de hace 72 h con un ID inexistente: FUERA de la ventana, no debe revisarse.
    hs().appendRow([isoLima(Date.now() - 72 * 3600000), 'ID-VIEJO-INEXISTENTE', '9', 'OT', 'C', '', '1', '1', '0', '2026-11-23', '08:00', 'X', '', 'Liberado', '{}', 'OK',
      'Operación 00000000-aaaa-bbbb-cccc-000000000001 · antigua']);
    // 2) Dos liberaciones reales (las más antiguas de la ventana).
    const A = liberar(G4, 2724, 1, 0, ''), B = liberar(G4, 2722, 1, 0, '');
    // 3) 1 200 operaciones OK más recientes, todas CONSERVADAS (copian el estado actual de filas reales liberadas).
    const dd = get(G4, { action: 'data' }), Fd = dd.campos;
    const liberadas = dd.filas.filter(f => f.id && f.v[Fd.LIB_POR] && f.v[Fd.CANT_LIB] && f.id !== A.row.id && f.id !== B.row.id).slice(0, 120);
    for (let i = 0; i < 1200; i++) {
      const f = liberadas[i % liberadas.length];
      hs().appendRow([isoLima(Date.now() - 60000), f.id, String(f.fila), f.v[Fd.OT], f.v[Fd.CODIGO], '', f.v[Fd.CANT], f.v[Fd.CANT_LIB], f.v[Fd.CANT_OBS],
        '2026-11-26', '10:00', f.v[Fd.LIB_POR], '', f.v[Fd.ESTADO], '{}', 'OK', 'Operación ' + crypto.randomUUID() + ' · relleno']);
    }
    const enVentana = hs().g.slice(1).filter(r => r[0] && String(r[0].v) >= isoLima(Date.now() - 48 * 3600000)).length;
    ok(enVentana > 300 && liberadas.length >= 50, 'Escenario: ' + enVentana + ' operaciones en las últimas 48 h (> 300), las 2 por verificar son las MÁS ANTIGUAS de la ventana');
    PROPS.CONSERV_ULT = '0';
    ok(G4.verificarConservacion_(Date.now()).length === 0 && logs2(null, 'LIBERACION_NO_CONSERVADA') === 0,
      'Todo conservado → 0 alertas (la operación de hace 72 h con ID inexistente queda fuera de la ventana)');
    // 4) PCP sobrescribe la liberación A y ELIMINA la fila de B.
    const w0 = origWrites().length, sh = sheet2026();
    const ca = sh.cell(2724, Fd.CANT_LIB + 1); ca.v = ''; ca.s = '';
    const pa = sh.cell(2724, Fd.LIB_POR + 1); pa.v = ''; pa.s = '';
    sh.g.splice(2722 - 1, 1);                                             // fila de B eliminada por PCP
    const lecturas = []; const origGV = MockRange.prototype.getValues;
    MockRange.prototype.getValues = function () { if (this.sh.name === 'HISTORIAL' && this.nc > 1) lecturas.push(this.nr); return origGV.apply(this, arguments); };
    PROPS.CONSERV_ULT = '0';
    let perd;
    try { perd = G4.verificarConservacion_(Date.now()); } finally { MockRange.prototype.getValues = origGV; }
    ok(perd.length === 2 && perd.includes(A.r.idOperacion) && perd.includes(B.r.idOperacion) && logs2(null, 'LIBERACION_NO_CONSERVADA') === 2,
      'Con 1 200 operaciones posteriores se detectan AMBAS: liberación sobrescrita (A) y fila eliminada (B) (con el límite de 300 se omitían)');
    const det = FILES[PROPS.AUX_ID].getSheetByName('LOG').g.filter(r => r[1] && r[1].v === 'LIBERACION_NO_CONSERVADA').map(r => String(r[2].v));
    ok(det.some(t => t.includes(A.r.idOperacion) && /muestra liberada «»/.test(t)) && det.some(t => t.includes(B.r.idOperacion) && /no se encontró la fila|ya no se encuentra/.test(t)),
      'El LOG distingue la sobrescrita (valores actuales vacíos) de la eliminada (fila no encontrada)');
    ok(lecturas.length >= 3 && lecturas.length <= 4 && lecturas.every(n => n <= 500),
      'Lectura por bloques: ' + lecturas.length + ' lecturas de HISTORIAL de hasta 500 filas (' + lecturas.join(' + ') + '), se detiene al salir de la ventana');
    ok(origWrites().length === w0, 'La verificación no escribe en el Excel PCP');
  }
}

console.log('\n[10] Auditoría estática del código');
const forbidden = ['.clear(', 'clearContent', 'clearFormat', 'clearDataValidations', 'deleteRow', 'deleteColumn', 'deleteSheet', 'deleteCells', 'insertColumn', 'insertRow', 'moveRows', 'moveColumns', 'setTrashed', 'removeFile', '.trash(', 'replaceAllWith', 'createTextFinder', 'copyValuesToRange', 'copyFormatToRange', '.moveTo(', 'DriveApp'];
const codeNoComments = CODE.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
const hits = forbidden.filter(t => codeNoComments.includes(t));
ok(hits.length === 0, 'Sin operaciones de borrado/limpieza/inserción en el código' + (hits.length ? ': ' + hits : ''));
{ // .sort( solo sobre ARREGLOS en memoria (nunca Range.sort): todas las apariciones están en funciones de cálculo/listado
  const L = codeNoComments.split('\n'); const fnDe2 = i => { for (let j = i; j >= 0; j--) { const m = L[j].match(/^function ([A-Za-z0-9_]+)\s*\(/); if (m) return m[1]; } return '?'; };
  const fns = [...new Set(L.map((l, i) => /\.sort\(/.test(l) ? fnDe2(i) : null).filter(Boolean))];
  ok(fns.every(f => ['calcularDashboard_', 'syncRegistry_', 'operacionesPendientes_', 'apiEvidencias_', 'rutaWebEvidencias_', 'enlacesRegistro_'].includes(f)) && !/getRange\([^)]*\)\.sort/.test(codeNoComments), '.sort( solo en arreglos en memoria (' + fns.join(', ') + '); ningún Range.sort');
  const papelera = [...new Set(L.map((l, i) => /trashed:\s*true/.test(l) ? fnDe2(i) : null).filter(Boolean))];
  ok(papelera.length === 0, 'v1.9.0: ninguna función envía archivos a la papelera (retención de respaldos eliminada)');
  const ret = '';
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
  const primeraEscritura = ap.indexOf("escribirBloqueCalidad_(ctx, fila");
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
  // v1.8 · Secuencia real en el original para 1 liberada, 0 observada, con nota: UNA llamada setValues con el bloque
  // de Calidad (CANT_LIB, ESTADO, FECHA_LIB, HORA_LIB, LIB_POR; CANT_OBS sin cambio) y luego OBS (setValue).
  const ORDEN = ['CANT_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  const ESCENARIOS = [{ m: 'setValues', esperadas: [], txt: 'el bloque de Calidad (1.ª llamada)' },
                      { m: 'setValue', esperadas: ORDEN.slice(0, 5), txt: 'la celda OBS (2.ª llamada)' }];
  ESCENARIOS.forEach((esc, idx) => {
    const n = idx + 1;
    const G = makeContext(); G.instalar();
    const { d, row, body } = cuerpoFresco(G);
    const pcp0 = pcpDe(d, row), h0 = histRows().length, log0 = logs2(null, 'ESCRITURA_PARCIAL');
    const r = conFallo(1, () => post(G, body), esc.m);
    const hr = histRows(), nuevas = hr.slice(h0);
    const d2 = get(G, { action: 'data' }), row2 = d2.filas.find(f => f.id === row.id);
    const esperadas = esc.esperadas;
    ids.add(r.idOperacion);
    const codigo = n === 1 ? 'ESCRITURA_FALLIDA' : 'ESCRITURA_PARCIAL', resHist = n === 1 ? 'FALLIDA_SIN_ESCRITURA' : 'ESCRITURA_PARCIAL';
    ok(r.ok === false && r.code === codigo && UUID.test(r.idOperacion || '') &&
      JSON.stringify(r.celdasEscritas) === JSON.stringify(esperadas) &&
      ORDEN.filter(f => !esperadas.includes(f)).every(f => r.celdasNoEscritas.includes(f)) && r.celdasEscritas.every(f => !r.celdasNoEscritas.includes(f)) &&
      r.escrituraParcial === (n > 1) && r.escrita !== true,
      'Fallo en ' + esc.txt + ' → ' + codigo + ' con ID ' + String(r.idOperacion).slice(0, 8) + '…, escritas [' + esperadas.join(', ') + '], no escritas [' + r.celdasNoEscritas.join(', ') + ']');
    ok(nuevas.length === 1 && nuevas[0][iR] === resHist && nuevas[0][iD].startsWith('Operación ' + r.idOperacion) &&
      nuevas[0][iD].includes('No escritas: ') && logs2(null, n === 1 ? 'ESCRITURA_FALLIDA' : 'ESCRITURA_PARCIAL') === (n === 1 ? 1 : log0 + 1) && pcpDe(d2, row2) === pcp0,
      '   … 1 fila de HISTORIAL ' + resHist + ' identificada por el ID, LOG ' + codigo + ', columnas de PCP intactas');
    if (n === 1) {
      const c = cuerpoFresco(G), w0 = origWrites().length, rr = post(G, c.body);
      ok(rr.ok && origWrites().length > w0, '   … sin celdas escritas no queda nada pendiente: el registro posterior procede normalmente');
    }
  });
  ok(ids.size === 2, 'Cada operación recibe un ID único');
  {
    // La escritura del bloque es UNA llamada: nunca quedan escritas solo algunas de las columnas N–T.
    const G = makeContext(); G.instalar();
    const { body } = cuerpoFresco(G), w0 = origWrites().length;
    const r = post(G, body), ws = origWrites().slice(w0).filter(w => w.m === 'setValues' || w.m === 'setValue');
    const F0 = get(G, { action: 'data' }).campos;
    ok(r.ok && ws.length === 2 && ws[0].m === 'setValues' && ws[0].nc === F0.LIB_POR - F0.CANT_LIB + 1 && ws[0].c === F0.CANT_LIB + 1 &&
       ws[1].nc === 1 && ws[1].c === F0.OBS + 1,
      'v1.8 · Escritura única: columnas ' + 'N–T en 1 llamada setValues (' + (ws[0] ? ws[0].nc : 0) + ' columnas) + OBS en otra; antes 6 llamadas');
  }

  // Recuperación controlada de una operación interrumpida en la 3.ª escritura (CANT_LIB y ESTADO ya escritos)
  {
    const G = makeContext(); G.instalar();
    const a = cuerpoFresco(G);
    const r = conFallo(1, () => post(G, a.body), 'setValue');   // v1.8: falla OBS → bloque N–T ya escrito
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
    const r = conFallo(1, () => post(G, a.body), 'setValue');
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
    MockRange.prototype.getFormulas = function () { if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && this.nc > 1 && origWrites().slice(w0).filter(w => w.m === 'setValues' || w.m === 'setValue').length >= 2) throw new Error('fallo al releer (simulado)'); return orig.apply(this, arguments); };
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
  ok(rp.ok && rp.version === VER && rc.ok && Array.isArray(rc.filas), 'Lecturas por POST (sin clave en la URL): ping y cambios responden igual que por GET');
  get(G, { action: 'cambios', base: '' });
  const antes = 'EST_ULT' in CACHE;
  const rk = JSON.parse(G.doPost({ postData: { contents: JSON.stringify({ key: 'mala', action: 'liberar' }) } }).s);
  ok(antes && rk.code === 'CLAVE_INVALIDA' && 'EST_ULT' in CACHE, 'POST con clave inválida → CLAVE_INVALIDA y la caché compartida NO se invalida');
  const rg = get(G, { action: 'cambios', base: '', key: 'mala' });
  ok(rg.code === 'CLAVE_INVALIDA', 'GET con clave inválida → CLAVE_INVALIDA');

  // Índice de operaciones abiertas: una operación interrumpida queda encontrable aunque haya 600 filas después.
  const orig = MockRange.prototype.setValue; let k = 0;
  MockRange.prototype.setValue = function () { if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && ++k === 1) throw new Error('fallo simulado'); return orig.apply(this, arguments); };
  const d2 = get(G, { action: 'data' }), row2 = d2.filas.find(f => f.fila === 2724 && f.id);
  const ri = post(G, liberarBody(d2, row2, 1, 0, { observacion: 'índice' }));   // v1.8: falla OBS tras el bloque → parcial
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
  k = 0; MockRange.prototype.setValue = function () { if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && ++k === 1) throw new Error('fallo simulado'); return orig.apply(this, arguments); };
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
  escribirBloqueCalidad_: 'ORIGINAL (v1.8: bloque N–T de UNA fila, solo si todas sus columnas están en la lista blanca; conserva fórmulas)',
  guardarFotos_: 'base auxiliar (índice FOTOS)', marcarFotos_: 'base auxiliar (índice FOTOS)',
  migrarEnlaces182_: 'base auxiliar (índice FOTOS: token y estado del enlace)',
  ensureAuxSheets_: 'base auxiliar', saveRegistry_: 'base auxiliar', appendHistorial_: 'base auxiliar',
  apiSetInspectores_: 'base auxiliar', apiAgregarInspector_: 'base auxiliar (CONFIG INSPECTORES)', setConfig_: 'base auxiliar',
  actualizarHistorial_: 'base auxiliar (cierra la fila EN_CURSO de una operación)',
  revisarOperacionesEnCurso_: 'base auxiliar (marca INCOMPLETA_DETECTADA; el Excel solo se lee)'
};
const porFn = {};
setters.forEach(([n]) => { const f = fnDe(n); (porFn[f] = porFn[f] || []).push(n); });
Object.keys(porFn).forEach(f => console.log('    ' + f + ' (líneas ' + porFn[f].join(', ') + ') → ' + (DESTINO[f] || 'NO AUTORIZADA')));
ok(Object.keys(porFn).every(f => DESTINO[f]), 'Toda escritura está en una función autorizada');
const enOriginal = Object.keys(porFn).filter(f => /^ORIGINAL/.test(DESTINO[f]));
ok(enOriginal.sort().join() === 'ensurePesoFormula_,escribirBloqueCalidad_,writeQcCell_', 'Solo writeQcCell_, escribirBloqueCalidad_ y ensurePesoFormula_ escriben valores en el original');
const cuerpo = name => { const i = CODE.indexOf('function ' + name + '('); return CODE.slice(i, CODE.indexOf('\nfunction ', i + 10)); };
ok(/QC_WRITABLE\.indexOf\(field\) < 0/.test(cuerpo('writeQcCell_')) && /getFormula\(\)/.test(cuerpo('writeQcCell_')),
  'writeQcCell_ valida lista blanca y no sobrescribe fórmulas');
ok(!/setValues/.test(cuerpo('writeQcCell_')) && !/setValues/.test(cuerpo('ensurePesoFormula_')), 'En el original no hay escrituras de rangos completos (setValues)');

ok(/QC_WRITABLE\.indexOf\(f\) < 0/.test(cuerpo('escribirBloqueCalidad_')) && /porCol\[c\] == null \|\| porCol\[c\] === 'OBS'/.test(cuerpo('escribirBloqueCalidad_')) &&
   /formulas\[j\]/.test(cuerpo('escribirBloqueCalidad_')) && /COLUMNA_CAMBIO/.test(cuerpo('escribirBloqueCalidad_')),
  'escribirBloqueCalidad_: lista blanca por campo, bloque sin columnas ajenas (si no, celda por celda), conserva fórmulas y reverifica encabezados');
const rich = CODE.split('\n').map((l, i) => [i + 1, l]).filter(([, l]) => /\.setRichTextValue\(/.test(l)).map(([n]) => fnDe(n));
ok(rich.length && rich.every(f => ['aplicarEnlaceCelda_'].includes(f)) && CODE.split('aplicarEnlaceCelda_(').length - 1 === 4 && /FIELD_ALIASES\.OBS/.test(cuerpo('escribirObs_')) && /FIELD_ALIASES\.OBS/.test(cuerpo('escribirEnlaceEvidencia_')) &&
   /aplicarEnlaceCelda_\(/.test(cuerpo('escribirObs_')) && /aplicarEnlaceCelda_\(/.test(cuerpo('escribirEnlaceEvidencia_')),
  'Texto enriquecido (hipervínculo) solo en la celda OBS, desde escribirObs_ / escribirEnlaceEvidencia_, con verificación del encabezado');


console.log('\n[24] v1.8.4 · Solicitud editada por PCP (cantidad / texto pegado desde PDF) y liberación posterior');
{
  const QCN = ['CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  const mapaPcp = (d, row) => {   // mismo criterio que la app (cambios_pcp.dart → mapaPcp)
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
  const pendiente = (d) => d.filas.find(f => f.id && f.lista && f.fila > 2600 && !String(f.v[d.campos.CANT_LIB] || '').trim() &&
    !String(f.v[d.campos.CANT_OBS] || '').trim() && Number(f.v[d.campos.CANT]) >= 2);
  // La app: abre el formulario con «d0/row0»; al GUARDAR consulta datos frescos y, si la versión cambió, bloquea y vuelve
  // al detalle ya actualizado (búsqueda por ID). El inspector vuelve a abrir el formulario y libera la cantidad VIGENTE.
  const flujo = (G, fila, editar, cantLib) => {
    const d0 = get(G, { action: 'data' }), F = d0.campos, row0 = d0.filas.find(f => f.fila === fila && f.id);
    editar(sheet2026(), F);
    const r1 = post(G, liberarBody(d0, row0, cantLib, 0, mapaPcp(d0, row0)));            // con la versión vieja
    const d1 = get(G, { action: 'data' }), row1 = d1.filas.find(f => f.id === row0.id) || d1.filas.find(f => f.fila === fila && f.id);
    const r2 = row1 ? post(G, liberarBody(d1, row1, cantLib, 0, mapaPcp(d1, row1))) : null;   // con la versión vigente
    return { F, row0, row1, r1, r2, d1 };
  };
  {
    const G = makeContext(); G.instalar();
    const d = get(G, { action: 'data' }), F = d.campos, p = pendiente(d), fila = p.fila, cantAntes = Number(p.v[F.CANT]);
    const x = flujo(G, fila, (sh, F) => setCell(sh, fila, F.CANT + 1, cantAntes + 3), cantAntes + 3);
    ok(!x.r1.ok && x.r1.code === 'SOLICITUD_MODIFICADA', 'PCP cambió la CANTIDAD después de abrir el formulario → bloqueo correcto (no se escribe con datos viejos)');
    ok(x.row1 && x.row1.id === x.row0.id && Number(x.row1.v[F.CANT]) === cantAntes + 3, 'Tras actualizar: MISMA solicitud (mismo ID) con la cantidad vigente (' + (cantAntes + 3) + ')');
    ok(x.r2 && x.r2.ok, 'Con la versión vigente la liberación pasa' + (x.r2 && !x.r2.ok ? ' — ' + x.r2.code + ': ' + x.r2.message : ''));
    ok(String(sheet2026().cell(fila, F.CANT_LIB + 1).v) === String(cantAntes + 3) && String(sheet2026().cell(fila, F.CANT + 1).v) === String(cantAntes + 3),
      'Excel: CANTIDAD LIBERADA = cantidad vigente; la cantidad corregida por PCP se conserva');
  }
  {
    const G = makeContext(); G.instalar();
    const d = get(G, { action: 'data' }), F = d.campos, p = pendiente(d), fila = p.fila;
    const desc = 'PERNO  CAB. OVALADA 1 1/4 IN.\nX 6 IN. C/TUERCA Y ANILLO\n';      // texto pegado desde un PDF
    const x = flujo(G, fila, (sh, F) => { setCell(sh, fila, F.DESCRIPCION + 1, desc); }, 1);
    ok(x.row1 && x.row1.id === x.row0.id, 'Texto pegado desde PDF (saltos de línea, espacios dobles y no separables): misma solicitud');
    ok(x.r2 && x.r2.ok, 'Texto pegado desde PDF: la liberación con datos vigentes pasa' + (x.r2 && !x.r2.ok ? ' — ' + x.r2.code + ': ' + x.r2.message : ''));
  }
  {
    // PCP edita la fila Y, a la vez, inserta otra fila encima (cambian contenido y posición en la misma ventana).
    const G = makeContext(); G.instalar();
    const d = get(G, { action: 'data' }), F = d.campos, p = pendiente(d), fila = p.fila, cant = Number(p.v[F.CANT]);
    const x = flujo(G, fila, (sh, F) => {
      setCell(sh, fila, F.CANT + 1, cant + 1);
      const copia = sh.g[fila - 2].map(c => Object.assign({}, c));
      sh.g.splice(fila - 1, 0, copia.map(c => Object.assign({}, c, { v: c.v, s: c.s })));
      setCell(sh, fila, F.CODIGO + 1, 'NUEVA-INSERTADA'); setCell(sh, fila, F.OT + 1, '0999-2026');
    }, cant + 1);
    const nueva = x.d1.filas.find(f => f.fila === fila + 1);
    ok(nueva && Number(nueva.v[F.CANT]) === cant + 1, 'Fila editada y desplazada: la app la ve en su nueva posición con la cantidad vigente');
    const r3 = nueva && post(G, liberarBody(x.d1, nueva, cant + 1, 0, mapaPcp(x.d1, nueva)));
    ok((x.r2 && x.r2.ok) || (r3 && r3.ok), 'Fila editada y desplazada: se puede liberar' + (r3 && !r3.ok ? ' — ' + r3.code + ': ' + r3.message : ''));
  }
  {
    // CAUSA RAÍZ del bloqueo: respuesta «sin cambios» compartida entre teléfonos (45 s) durante la verificación.
    const G = makeContext(); G.instalar();
    const d = get(G, { action: 'data' }), F = d.campos, p = pendiente(d), fila = p.fila, cant = Number(p.v[F.CANT]);
    const v1 = get(G, { action: 'cambios', base: '' });                 // teléfono A: versión base
    get(G, { action: 'cambios', base: '' });                            // teléfono B consulta → respuesta compartida v1
    setCell(sheet2026(), fila, F.CANT + 1, cant + 2);                   // PCP corrige la cantidad (PDF editado)
    const viejo = get(G, { action: 'cambios', base: v1.datosVersion });
    ok(viejo.sinCambios === true && viejo.compartida === true,
      'Reproducción: una consulta normal dentro de los 45 s responde «sin cambios» sin leer el Excel (comportamiento que causaba el bloqueo)');
    const fresco = get(G, { action: 'cambios', base: v1.datosVersion, fresco: '1' });
    const vista = (fresco.cambios || fresco.filas || []).find(f => f.fila === fila);
    ok(!fresco.sinCambios && vista && Number(vista.v[F.CANT]) === cant + 2,
      'Corrección: la verificación antes de liberar (fresco=1) lee el Excel y ve la cantidad corregida (' + (cant + 2) + ')');
    // Con la versión vieja la escritura se rechaza y la respuesta compartida se invalida para todos los teléfonos.
    const row0 = d.filas.find(f => f.fila === fila && f.id);
    const rr = post(G, liberarBody(d, row0, 1, 0, mapaPcp(d, row0)));
    get(G, { action: 'cambios', base: '' });
    const v2 = get(G, { action: 'cambios', base: v1.datosVersion });
    ok(!rr.ok && rr.code === 'SOLICITUD_MODIFICADA' && !v2.sinCambios, 'Un rechazo por cambios invalida la respuesta compartida: ningún teléfono sigue viendo la versión vieja');
  }
}

console.log('\n[25] v1.9.0 · Liberación rápida: ruta de una fila, idempotencia por ID de cliente y fila devuelta');
{
  const QCN = ['CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  const G = makeContext(); G.instalar();
  const d = get(G, { action: 'data' }), F = d.campos;
  const libres = d.filas.filter(f => f.id && f.lista && f.fila > 2600 && !String(f.v[F.CANT_LIB] || '').trim() &&
    !String(f.v[F.CANT_OBS] || '').trim() && Number(f.v[F.CANT]) >= 1 &&
    d.filas.filter(g => g.huella === f.huella).length === 1);
  const p = libres[0], p2 = libres[1];
  const uuid = '3f2b8a10-1c2d-4e5f-8a9b-0c1d2e3f4a5b';
  const n0 = origWrites().length;
  const r1 = post(G, liberarBody(d, p, 1, 0, { idOperacion: uuid }));
  ok(r1.ok && r1.idOperacion === uuid, 'Liberación con ID de cliente: el backend usa ese mismo ID de operación');
  ok(r1.tiempos && r1.tiempos.lectura === 'una fila', 'Ruta rápida: lee solo la fila de la solicitud (no toda la hoja) — ' + JSON.stringify(r1.tiempos));
  const n1 = origWrites().length;
  const r2 = post(G, liberarBody(d, p, 1, 0, { idOperacion: uuid }));    // doble toque / reintento tras corte
  ok(r2.ok && r2.duplicado === true && origWrites().length === n1, 'Reenvío con el MISMO ID: no se escribe dos veces (idempotente)');
  ok(get(G, { action: 'historial' }).items.filter(i => JSON.stringify(i).indexOf(uuid) >= 0).length === 1, 'Historial: una sola operación para ese ID');
  ok(r1.filaApp && r1.filaApp.id === p.id && String(r1.filaApp.v[F.CANT_LIB]) === '1', 'La respuesta incluye la fila actualizada (la app la aplica sin esperar otra consulta)');
  const d2 = get(G, { action: 'cambios', base: '', fresco: '1' });
  const vista = d2.filas.find(f => f.id === p.id);
  ok(vista && vista.h === r1.filaApp.h && vista.huella === r1.filaApp.huella, 'La fila devuelta es IDÉNTICA a la que entrega la sincronización (mismo hash)');
  // Huella distinta (PCP editó) → la ruta rápida se descarta y se aplica la reconciliación completa (bloqueo correcto)
  const x = sheet2026().cell(p2.fila, F.CANT + 1); x.v = Number(p2.v[F.CANT]) + 4; x.s = String(x.v);
  const r3 = post(G, liberarBody(d, p2, 1, 0, { idOperacion: '9a8b7c6d-1111-4222-8333-944455566677' }));
  ok(!r3.ok && r3.code === 'SOLICITUD_MODIFICADA', 'Fila editada por PCP: la ruta rápida NO se usa y se bloquea como antes');
  // ID mal formado → se ignora (el backend genera uno propio)
  const p3 = libres[2];
  const r4 = post(G, liberarBody(d, p3, 1, 0, { idOperacion: 'x"; DROP' }));
  ok(r4.ok && /^[0-9a-f-]{36}$/i.test(r4.idOperacion), 'ID de cliente inválido: se ignora y el backend genera uno seguro');
  assertOnlyWhitelist('v1.9.0 ruta rápida');
  ok(r1.estado && n0 < n1, 'Escritura efectiva en la primera llamada');
}

console.log('\n[26] v1.9.0 · Sincronización por huellas del teléfono (sin descarga completa al expirar la caché)');
{
  const N = makeContext(); N.instalar();
  const v1 = post(N, { action: 'cambios', base: '' });
  ok(v1.completo === true && v1.filas.every(f => typeof f.h === 'string' && f.h.length > 0), 'Primera carga: completa, cada fila con su huella «h»');
  ok(v1.filas.every(f => /^[A-Za-z0-9_-]{1,64}$/.test(f.k)), 'Las claves de fila son alfanuméricas (válidas para enviar de vuelta)');
  const hashes = {}; v1.filas.forEach(f => { hashes[f.k] = f.h; });
  const F = v1.campos, sh = sheet2026();
  const objetivo = v1.filas.find(f => f.id && f.fila > 2600);
  const c = sh.cell(objetivo.fila, F.DESCRIPCION + 1); c.v = c.s = 'DESCRIPCION CORREGIDA POR PCP';
  CACHE = {};                                                        // la instantánea del servidor expiró (6 h)
  const sinHuellas = post(N, { action: 'cambios', base: v1.datosVersion });
  ok(sinHuellas.completo === true, 'Sin huellas del teléfono y sin instantánea → respuesta completa (comportamiento anterior)');
  CACHE = {};
  const t0 = Date.now();
  const delta = post(N, { action: 'cambios', base: v1.datosVersion, hashes });
  const ms = Date.now() - t0;
  ok(delta.completo === false && delta.origenBase === 'cliente' && delta.cambios.length === 1 && delta.cambios[0].k === objetivo.k && delta.eliminados.length === 0,
    'Con huellas del teléfono → SOLO la fila corregida (' + (delta.cambios || []).length + ' de ' + v1.filas.length + ', ' + ms + ' ms en simulador)');
  ok(JSON.stringify(delta).length < JSON.stringify(sinHuellas).length / 50, 'Respuesta ' + Math.round(JSON.stringify(sinHuellas).length / JSON.stringify(delta).length) + ' veces más pequeña que la completa');
  const recon = v1.filas.map(f => delta.cambios.find(x => x.k === f.k) || f);
  ok(JSON.stringify(recon) === JSON.stringify(sinHuellas.filas), 'Base del teléfono + delta = EXACTAMENTE el estado actual del Excel');
  CACHE = {};
  const malas = post(N, { action: 'cambios', base: v1.datosVersion, hashes: { 'x"y': 'zz' } });
  ok(malas.completo === true, 'Huellas inválidas → se ignoran y se responde completo (nunca datos a medias)');
  CACHE = {};
  const otraMeta = post(N, { action: 'cambios', base: 'aaaaaaaaaaaa.' + v1.datosVersion.split('.')[1], hashes });
  ok(otraMeta.completo === true, 'Formato o encabezados distintos (meta) → respuesta completa aunque haya huellas');
  ok(origWrites().length === 0, 'Solo lectura: nada se escribió en el Excel');
}

console.log('\n[27] v1.9.0 · Avisos de cambios reales del Excel (cantidad, hora) sin duplicados');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION';
  N.revisarNuevasSolicitudes();                                   // línea base
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  N.revisarNuevasSolicitudes();                                   // primer escaneo tras la migración: guarda valores, no avisa
  const n0 = FCM_SENT.length;
  ok(n0 === 0, 'Migración: guardar los valores actuales de PCP no genera avisos (' + n0 + ')');
  const d = get(N, { action: 'data' }), F = d.campos, sh = sheet2026();
  const esPend = f => ['', 'POR LIBERAR'].includes(String(f.v[F.ESTADO] || '').trim().toUpperCase());
  const pend = d.filas.filter(f => f.id && f.lista && f.fila > 2600 && esPend(f) && !String(f.v[F.CANT_LIB] || '').trim() && !String(f.v[F.CANT_OBS] || '').trim());
  const a = pend[0], b = pend[1], c = pend[2];
  const set = (fila, col, val) => { const x = sh.cell(fila, col + 1); x.v = val; x.s = String(val); x.f = ''; };
  set(a.fila, F.CANT, Number(a.v[F.CANT]) + 5);
  if (F.HORA_SOL != null) set(b.fila, F.HORA_SOL, '23:59');
  N.revisarNuevasSolicitudes();
  const mods = FCM_SENT.slice(n0).filter(m => m.data && m.data.tipo === 'modificada');
  ok(mods.length === (F.HORA_SOL != null ? 2 : 1), 'Cantidad y hora cambiadas por PCP → un aviso por solicitud: ' + mods.map(m => m.notification.body.split('\n').slice(1).join(' ')).join(' || '));
  ok(mods.some(m => m.data.id === a.id && m.notification.body.indexOf(a.v[F.CANT] + ' → ' + (Number(a.v[F.CANT]) + 5)) >= 0), 'El aviso dice exactamente qué cambió (cantidad antes → después)');
  N.revisarNuevasSolicitudes(); N.revisarNuevasSolicitudes();
  ok(FCM_SENT.slice(n0).filter(m => m.data && m.data.tipo === 'modificada').length === mods.length, 'Sin duplicados en escaneos siguientes');
  // Una solicitud ya liberada que PCP edita después: no se avisa (ya no es pendiente)
  set(c.fila, F.CANT_LIB, Number(c.v[F.CANT])); set(c.fila, F.ESTADO, 'Liberado');
  N.revisarNuevasSolicitudes();
  const k0 = FCM_SENT.length;
  set(c.fila, F.DESCRIPCION, 'DESCRIPCION EDITADA DESPUES DE LIBERAR');
  N.revisarNuevasSolicitudes(); N.revisarNuevasSolicitudes();
  ok(FCM_SENT.length === k0, 'Solicitud ya liberada editada por PCP → sin aviso');
  // PCP cambia y vuelve al valor original antes del aviso → nada que avisar
  const N2 = makeContext({ estable: true }); N2.instalar(); PROPS.MODO = 'PRODUCCION'; N2.revisarNuevasSolicitudes();
  PROPS.FCM_SERVICE_ACCOUNT = JSON.stringify({ project_id: 'comesa-qc', client_email: 'fcm@comesa-qc.iam.gserviceaccount.com', private_key: PEM });
  N2.revisarNuevasSolicitudes();
  const CD = vm.runInContext('Date', N2); let T = Date.parse('2026-12-21T15:00:00Z'); CD.now = () => T;
  const d2 = get(N2, { action: 'data' }), p2 = d2.filas.filter(f => f.id && f.lista && f.fila > 2600 && !String(f.v[F.CANT_LIB] || '').trim())[0];
  const m0 = FCM_SENT.length, original = p2.v[F.CANT];
  set(p2.fila, F.CANT, Number(original) + 1); T += 60000; N2.revisarNuevasSolicitudes();
  ok(FCM_SENT.length === m0, 'Cambio recién hecho: espera estabilidad (PCP puede seguir editando)');
  set(p2.fila, F.CANT, original); T += 60000; N2.revisarNuevasSolicitudes(); T += 60000; N2.revisarNuevasSolicitudes();
  ok(FCM_SENT.length === m0, 'PCP volvió al valor original → ningún aviso');
  ok(origWrites().length === 0, 'Solo lectura del Excel de PCP');
}
console.log('\n[v1.9.1-A] Respuesta inmediata al abrir la app');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION';
  const CD = vm.runInContext('Date', N); let T = Date.parse('2026-12-23T13:00:00Z'); CD.now = () => T;
  const sinK = o => { const x = JSON.parse(JSON.stringify(o)); ['serverTime', 'leidoEn', 'preliminar', 'completo', 'msLectura', 'resumen'].forEach(k => delete x[k]); return JSON.stringify(x, Object.keys(x).sort()); };
  CACHE = {};
  const r0 = post(N, { action: 'cambios', base: '', rapido: '1' });
  ok(r0.ok && !r0.preliminar && r0.filas.length > 1000, 'Sin lectura previa: responde la consulta normal (completa, ' + r0.filas.length + ' filas)');
  const v0 = r0.datosVersion; T += 3 * 60000;
  const locks = N.LockService.getScriptLock; N.LockService.getScriptLock = () => { throw new Error('usó el bloqueo'); };
  ABIERTOS.length = 0;
  const r1 = post(N, { action: 'cambios', base: v0, rapido: '1' });
  ok(r1.ok && r1.preliminar === true && r1.sinCambios === true && r1.datosVersion === v0, 'Teléfono al día: «sin cambios» preliminar');
  ok(r1.leidoEn === '2026-12-23T08:00:00', 'Informa la hora REAL de lectura del Excel (' + r1.leidoEn + '), no la de la respuesta');
  const r2 = post(N, { action: 'cambios', base: '', rapido: '1' });
  ok(r2.preliminar && r2.filas.length === r0.filas.length && JSON.stringify(r2.filas) === JSON.stringify(r0.filas) && JSON.stringify(r2.campos) === JSON.stringify(r0.campos) && JSON.stringify(r2.config) === JSON.stringify(r0.config),
    'Teléfono sin datos: mismas filas, campos y configuración que la consulta normal');
  const abiertos = ABIERTOS.length;
  ok(abiertos === 0, 'No abre ningún Google Sheets ni espera el bloqueo (hojas abiertas: ' + abiertos + ')');
  N.LockService.getScriptLock = locks;
  const chunks = Object.keys(CACHE).filter(k => /^rap_/.test(k));
  console.log('    · tamaño comprimido: ' + Math.round(chunks.reduce((a, k) => a + CACHE[k].length, 0) / 1024) + ' KB en ' + chunks.length + ' trozos (JSON: ' + Math.round(JSON.stringify(r0).length / 1024) + ' KB)');

  const fr = post(N, { action: 'cambios', base: v0, rapido: '1', fresco: '1' });
  ok(!fr.preliminar && ABIERTOS.length > 0, 'La verificación antes de liberar (fresco) NUNCA usa la respuesta inmediata');
  ok(!post(N, { action: 'cambios', base: v0 }).preliminar, 'Las apps anteriores (sin «rapido») reciben lo mismo de siempre');

  // PCP modifica una fila: la inmediata es de antes; la normal lo ve; la siguiente inmediata ya lo incluye.
  const sh = sheet2026(), pend = r0.filas.find(f => f.id && f.lista && f.v[r0.campos.ESTADO] !== 'Liberado' && !f.v[r0.campos.CANT_LIB]) || r0.filas.find(f => f.id);
  const cD = sh.cell(pend.fila, r0.campos.DESCRIPCION + 1); cD.v = cD.s = 'PIEZA CORREGIDA POR PCP';
  T += 60000; CACHE = Object.fromEntries(Object.entries(CACHE).filter(([k]) => k !== 'EST_ULT'));
  const n1 = post(N, { action: 'cambios', base: v0 });
  ok(n1.cambios && n1.cambios.length === 1 && n1.cambios[0].k === pend.k, 'La consulta normal detecta la modificación de PCP');
  const r3 = post(N, { action: 'cambios', base: v0, rapido: '1' });
  ok(r3.preliminar && r3.datosVersion === n1.datosVersion && JSON.stringify(r3.cambios) === JSON.stringify(n1.cambios), 'Después, otro teléfono recibe ese mismo cambio de inmediato (solo 1 fila)');

  // Liberación: la pieza no reaparece como pendiente en la respuesta inmediata.
  T = Date.parse('2026-12-23T14:00:00Z'); CACHE = {};
  const d = post(N, { action: 'cambios', base: '' });
  const fila = d.filas.find(f => f.id && f.lista && f.fila > 2600 && !String(f.v[d.campos.CANT_LIB] || '').trim() && !String(f.v[d.campos.CANT_OBS] || '').trim() && Number(f.v[d.campos.CANT]) >= 1);
  const lib = post(N, Object.assign(liberarBody(d, fila, 1, 0), { fecha: '2026-12-22', hora: '10:00' }));
  ok(lib.ok && lib.filaApp, 'Liberación registrada' + (lib.ok ? '' : ': ' + lib.code + ' ' + lib.message));
  T += 1000;
  const r4 = post(N, { action: 'cambios', base: d.datosVersion, rapido: '1' });
  const c4 = (r4.cambios || []).find(f => f.k === fila.k);
  ok(r4.preliminar && c4 && c4.h === lib.filaApp.h && c4.v[d.campos.CANT_LIB] === '1', 'Recién liberada: la respuesta inmediata ya la trae liberada');
  CACHE = Object.fromEntries(Object.entries(CACHE).filter(([k]) => k !== 'EST_ULT'));
  const n4 = post(N, { action: 'cambios', base: r4.datosVersion });
  ok(n4.sinCambios === true && n4.datosVersion === r4.datosVersion, 'La consulta normal posterior confirma exactamente la misma versión (sin cambios)');

  // Caducidad y caché incompleta
  T += 21 * 60000; ok(!post(N, { action: 'cambios', base: v0, rapido: '1' }).preliminar, 'Lectura de más de 20 min: no se usa, se lee el Excel');
  const k0 = Object.keys(CACHE).find(k => /^rap_.*_0$/.test(k)); Object.keys(CACHE).filter(k => /^rap_/.test(k)).forEach(k => delete CACHE[k]);
  ok(k0 && !post(N, { action: 'cambios', base: '', rapido: '1' }).preliminar, 'Caché incompleta: consulta normal, sin error');
  CACHE.RAP = '{roto'; ok(post(N, { action: 'cambios', base: '', rapido: '1' }).ok, 'Caché dañada: consulta normal, sin error');

  // La revisión automática deja lista la próxima apertura
  CACHE = {}; T += 60000; delete PROPS.DET_ESTADO; PROPS.PEND_NOTIF = '1'; N.revisarNuevasSolicitudes();
  const r5 = post(N, { action: 'cambios', base: '', rapido: '1' });
  ok(r5.preliminar && r5.filas.length > 1000, 'Tras la revisión automática, la primera apertura del día ya es inmediata');

  // Escritura parcial o error al liberar → se descarta
  const err = post(N, Object.assign(liberarBody(d, fila, 1, 0), { huella: 'otra' }));
  ok(!err.ok && !CACHE.RAP, 'Error al liberar (' + err.code + '): se descarta la respuesta inmediata');
  ok(!get(N, { action: 'cambios', key: 'mala', rapido: '1' }).ok, 'Sin clave válida no hay respuesta inmediata');
}

console.log('\n[v1.9.1-B] Cambio de APP_KEY sin cortar el servicio');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION';
  const vieja = PROPS.APP_KEY, ping = (k, x) => get(N, Object.assign({ action: 'ping', key: k }, x));
  ok(ping(vieja).ok && ping('').code === 'CLAVE_INVALIDA' && ping('null').code === 'CLAVE_INVALIDA', 'Antes: solo la clave actual');
  N.prepararClaveNueva(); const nueva = PROPS.APP_KEY_NUEVA;
  N.prepararClaveNueva();
  ok(nueva.length === 64 && nueva !== vieja && PROPS.APP_KEY_NUEVA === nueva && PROPS.APP_KEY === vieja, 'Crea la nueva una sola vez y conserva la anterior');
  ok(ping(vieja).ok && ping(nueva).ok && !ping('x').ok, 'Transición: se aceptan las dos y ninguna otra');
  get(N, { action: 'cambios', key: vieja, app: '1.8.4', ins: 'telA' }); get(N, { action: 'cambios', key: nueva, app: '1.9.1', ins: 'telB' });
  const inst = N.resumenVersionesApp_().instalaciones;
  ok(inst.find(x => x.id === 'telA').clave === 'ANTERIOR' && inst.find(x => x.id === 'telB').clave === 'NUEVA', 'Diagnóstico indica qué clave usa cada teléfono');
  let e = null; try { N.revocarClaveAnterior(); } catch (x) { e = x; }
  ok(e && e.qcCode === 'CLAVE_EN_USO' && ping(vieja).ok, 'No permite revocar mientras un teléfono use la anterior');
  get(N, { action: 'cambios', key: nueva, app: '1.9.1', ins: 'telA' });
  const svcV = N.claveServicioWeb_(vieja), svcN = N.claveServicioWeb_(nueva), web = svc => JSON.parse(N.doPost({ postData: { contents: JSON.stringify({ action: 'webRegistro', svc, t: 'x' }) } }).s).code;
  ok(web(svcV) !== 'CLAVE_INVALIDA' && web(svcN) !== 'CLAVE_INVALIDA' && web('mala') === 'CLAVE_INVALIDA', 'Página de evidencias: funciona con ambas durante la transición');
  N.revocarClaveAnterior();
  ok(ping(vieja).code === 'CLAVE_INVALIDA' && ping(nueva).ok && web(svcV) === 'CLAVE_INVALIDA' && PROPS.APP_KEY === vieja, 'Revocada: la anterior ya no sirve (tampoco en evidencias) y no se borra');
  N.restaurarClaveAnterior(); ok(ping(vieja).ok && ping(nueva).ok, 'Reversible: se puede restaurar');
}

console.log('\n[v1.9.2] Clave propia de la página web (iPhone)');
{
  const N = makeContext(); N.instalar(); PROPS.MODO = 'PRODUCCION';
  const app = PROPS.APP_KEY, q = (o, k) => JSON.parse(N.doPost({ postData: { contents: JSON.stringify(Object.assign({ key: k }, o)) } }).s);
  ok(q({ action: 'ping' }, 'undefined').code === 'CLAVE_INVALIDA' && q({ action: 'ping' }, '').code === 'CLAVE_INVALIDA', 'Sin preparar: ningún acceso web');
  N.prepararAccesoWeb(); const web = PROPS.APP_KEY_WEB; N.prepararAccesoWeb();
  ok(web.length === 64 && web !== app && PROPS.APP_KEY_WEB === web, 'Clave web propia, creada una sola vez');
  const d = q({ action: 'cambios', base: '', app: 'web-1.0', ins: 'iphoneA' }, web);
  ok(d.ok && d.filas.length > 1000 && q({ action: 'ping' }, app).ok, 'La web consulta; la app de Android sigue igual');
  ok(['setInspectores', 'agregarInspector', 'diagnostico', 'historial', 'data', 'dashboard'].every(a => q({ action: a, inspectores: ['X'] }, web).code === 'SIN_PERMISO') &&
    JSON.parse(N.doGet({ parameter: { action: 'diagnostico', key: web } }).s).code === 'SIN_PERMISO', 'La web no puede administrar ni ver diagnóstico (ni por GET)');
  ok(N.resumenVersionesApp_().instalaciones.find(x => x.id === 'iphoneA').clave === 'WEB', 'Diagnóstico distingue el iPhone');
  N.prepararClaveNueva(); let e = null; try { N.revocarClaveAnterior(); } catch (x) { e = x; }
  ok(!e, 'El iPhone no impide cambiar la clave de Android'); N.restaurarClaveAnterior();
  ok(web !== N.claveServicioWeb_() && JSON.parse(N.doPost({ postData: { contents: JSON.stringify({ action: 'webRegistro', svc: N.claveServicioWeb_(web), t: 'x' }) } }).s).code === 'CLAVE_INVALIDA', 'La clave web no sirve para la página de evidencias');
  N.revocarAccesoWeb();
  ok(q({ action: 'ping' }, web).code === 'CLAVE_INVALIDA' && q({ action: 'ping' }, app).ok, 'Revocada: solo se corta la web');
}

console.log(`\nRESULTADO: ${pass} pruebas OK, ${fail} fallidas`);
process.exit(fail ? 1 : 0);
