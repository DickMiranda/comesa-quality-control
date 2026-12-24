/* COMESA QC · página web (iPhone y cualquier navegador). Mismo servidor y mismas reglas que la app de Android.
 * No contiene direcciones, claves ni datos: el código de acceso lo ingresa cada inspector y queda en su teléfono.
 * Las liberaciones se guardan ANTES de enviarse, con un identificador propio: si se corta la red o se cierra la página,
 * se reintentan al volver y el servidor nunca las registra dos veces. */
(() => {
'use strict';
const VERSION = 'web-1.2', BACKEND_MIN = [1, 9, 0], MAX_FOTOS = 5, LADO = 1600, OBJETIVO = 700 * 1024;
const DEMO = location.hash === '#demo' || window.QC_DEMO === true;

/* ---------- utilidades ---------- */
const h = (tag, props, ...hijos) => {          // todo texto entra como nodo de texto: nada del Excel se interpreta como HTML
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props || {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) e.addEventListener(k.slice(2), v); else if (k === 'class') e.className = v;
    else if (k in e && k !== 'list') e[k] = v; else e.setAttribute(k, v);
  }
  for (const x of hijos.flat(9)) if (x != null && x !== false) e.append(x.nodeType ? x : String(x));
  return e;
};
const ICONOS = { pend: 'M12 3a9 9 0 1 0 0 18a9 9 0 0 0 0-18M12 7v5l3.5 2', buscar: 'M10.5 4a6.5 6.5 0 1 0 0 13a6.5 6.5 0 0 0 0-13M15.5 15.5L21 21', envios: 'M12 16V4M7 9l5-5l5 5M4 16v4h16v-4',
  ajustes: 'M4 7h9M19 7h1M4 17h1M11 17h9M16 4.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 0 0 0-5M8 14.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 0 0 0-5', volver: 'M15 4l-8 8l8 8', recargar: 'M20 11a8 8 0 1 0-2.3 6.7M20 4v7h-7' };
const icono = (n, t = 24) => { const N = 'http://www.w3.org/2000/svg', s = document.createElementNS(N, 'svg'), p = document.createElementNS(N, 'path');
  for (const [k, x] of Object.entries({ viewBox: '0 0 24 24', width: t, height: t, fill: 'none', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true' })) s.setAttribute(k, x); p.setAttribute('d', ICONOS[n]); s.append(p); return s; };
const norm = s => String(s == null ? '' : s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]+/g, ' ').trim();
const dos = n => String(n).padStart(2, '0');
const lima = (t = Date.now()) => { const d = new Date(t - 5 * 3600e3); return { f: `${d.getUTCFullYear()}-${dos(d.getUTCMonth() + 1)}-${dos(d.getUTCDate())}`, h: `${dos(d.getUTCHours())}:${dos(d.getUTCMinutes())}` }; };
const uuid = () => crypto.randomUUID ? crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g, c => (c ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> c / 4).toString(16));
const num = s => {                             // mismo criterio que la app: 1.5 · 1,5 · 1,234 · 1.234,5
  let t = String(s == null ? '' : s).replace(/[\s\u00a0]/g, ''); if (!t) return null;
  const c = t.lastIndexOf(','), p = t.lastIndexOf('.');
  if (c >= 0 && p >= 0) t = c > p ? t.replace(/\./g, '').replace(',', '.') : t.replace(/,/g, '');
  else if (c >= 0) t = /^-?\d{1,3}(,\d{3})+$/.test(t) ? t.replace(/,/g, '') : t.replace(/,/g, '.');
  return /^-?\d+(\.\d+)?$/.test(t) ? Number(t) : null;
};
const fmt = n => String(Math.round(n * 1000) / 1000);
const duracion = ms => { const m = Math.max(0, Math.floor(ms / 60000)), d = Math.floor(m / 1440), hh = Math.floor(m % 1440 / 60); return d ? `${d} d ${hh} h` : hh ? `${hh} h ${m % 60} min` : `${m} min`; };

/* ---------- almacenamiento (IndexedDB; si el navegador lo niega, memoria y se avisa) ---------- */
const mem = new Map(); let persistente = true;
const abrirBD = new Promise(ok => { try { if (DEMO) throw 0; const r = indexedDB.open('comesa-qc', 1); r.onupgradeneeded = () => r.result.createObjectStore('kv'); r.onsuccess = () => ok(r.result); r.onerror = () => { persistente = false; ok(null); }; } catch (e) { persistente = DEMO; ok(null); } });
const bd = async (modo, f) => { const b = await abrirBD; if (!b) return undefined; return new Promise((ok, no) => { const t = b.transaction('kv', modo), r = f(t.objectStore('kv')); t.oncomplete = () => ok(r && r.result); t.onerror = t.onabort = () => no(t.error); }); };
const leer = async k => (await abrirBD) ? bd('readonly', s => s.get(k)) : mem.get(k);
const guardar = async (k, v) => (await abrirBD) ? bd('readwrite', s => s.put(v, k)) : void mem.set(k, v);
const borrarK = async k => (await abrirBD) ? bd('readwrite', s => s.delete(k)) : void mem.delete(k);

/* ---------- áreas (catálogo de la app) ---------- */
const CAT = { ACABADOS: 'F', ACABADO: 'F', 'ACABADOS FUNDICION': 'F', 'ACABADO FUNDICION': 'F', MODELERIA: 'F', MONTAJE: 'M', MAESTRANZA: 'M', MESTRANZA: 'M', TORNERIA: 'M', MECANIZADO: 'M', TERCEROS: 'T', ALMACEN: 'T' };
const NOM = { F: 'Fundición', M: 'Metalmecánica', S: 'Sin clasificar', T: 'Terceros y Almacén' };
const sector = p => { const n = norm(String(p || '').split(':')[0]); return CAT[n] || (n.startsWith('TERCEROS ') ? 'T' : 'S'); };

/* ---------- estado ---------- */
const E = { acc: null, insp: '', raw: null, cola: [], vista: 'pend', sel: null, area: '', q: '', filtro: 'todas', sync: 'inicial', ok: null, prelim: null, err: '', ins: '', aviso: '' };
const v = (f, c) => { const i = E.raw.campos[c]; return i == null ? '' : String(f.v[i] == null ? '' : f.v[i]).trim(); };
const estadoDe = f => { const c = E.raw.config, e = norm(v(f, 'ESTADO')); return c.estadosPendientes.map(norm).includes(e) ? 'pend' : e === norm(c.estadoObservado) ? 'obs' : e === norm(c.estadoLiberado) ? 'lib' : 'otro'; };
const desde = f => {
  const m = /^(\d{1,2})[/.\-](\d{1,2})(?:[/.\-](\d{2,4}))?$/.exec(v(f, 'FECHA'));
  if (m) { let a = Number(m[3] || E.raw.hoja.nombre) || new Date().getFullYear(); if (a < 100) a += 2000; const hh = /^(\d{1,2})[:.](\d{2})/.exec(v(f, 'HORA_SOL')); const t = Date.UTC(a, m[2] - 1, m[1], (hh && hh[1] < 24 ? +hh[1] : 0) + 5, hh && hh[2] < 60 ? +hh[2] : 0), d = new Date(t - 5 * 3600e3); if (d.getUTCMonth() === m[2] - 1 && d.getUTCDate() === +m[1]) return t; }
  const x = /^(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d)/.exec(f.d || ''); return x ? Date.UTC(x[1], x[2] - 1, x[3], +x[4] + 5, x[5]) : null;
};

/* ---------- servidor ---------- */
class ErrorRed extends Error {}
async function pedir(o, ms = 60000) {
  if (DEMO) return demo(o);
  const c = new AbortController(), t = setTimeout(() => c.abort(), ms);
  try {
    const r = await fetch(E.acc.u, { method: 'POST', body: JSON.stringify({ ...o, key: E.acc.k, app: VERSION, ins: E.ins }), signal: c.signal, redirect: 'follow', credentials: 'omit', referrerPolicy: 'no-referrer' });
    if (!r.ok) throw new ErrorRed('HTTP ' + r.status);
    try { return JSON.parse(await r.text()); } catch (e) { throw new ErrorRed('respuesta no válida'); }
  } catch (e) { throw e instanceof ErrorRed ? e : new ErrorRed(e.name === 'AbortError' ? 'el servidor tardó demasiado' : 'sin conexión'); } finally { clearTimeout(t); }
}
function aplicar(r) {
  if (r.sinCambios) { E.raw = { ...E.raw, resumen: r.resumen || E.raw.resumen, backend: r.backend || E.raw.backend, serverTime: r.serverTime }; return; }
  if (r.filas) { E.raw = r; return; }
  const m = new Map(E.raw.filas.map(f => [f.k, f])); (r.eliminados || []).forEach(k => m.delete(k)); (r.cambios || []).forEach(f => m.set(f.k, f));
  E.raw = { ...E.raw, datosVersion: r.datosVersion, hoja: r.hoja || E.raw.hoja, resumen: r.resumen, backend: r.backend, serverTime: r.serverTime, filas: [...m.values()].sort((a, b) => a.fila - b.fila) };
}
let enCurso = null;
const sincronizar = () => enCurso || (enCurso = (async () => {
  if (!E.acc && !DEMO) return;
  E.sync = 'act'; pintarEstado();
  try {
    const base = () => (E.raw && E.raw.datosVersion) || '';
    const huellas = () => { const o = {}; if (E.raw && !E.ok) E.raw.filas.forEach(f => o[f.k] = f.h); return Object.keys(o).length ? o : undefined; };
    let r = null;
    if (!E.ok || Date.now() - E.ok > 120000) {
      r = await pedir({ action: 'cambios', base: base(), rapido: '1', hashes: huellas() });
      if (r.ok && r.preliminar) { if (!(E.raw && r.datosVersion !== base() && String(r.leidoEn) < String(E.raw.serverTime || ''))) { aplicar(r); E.prelim = r.leidoEn; pintar(); } r = null; }
    }
    if (!r) r = await pedir({ action: 'cambios', base: base(), hashes: huellas() });
    if (!r.ok) { const e = new Error(r.message || r.code); e.code = r.code; throw e; }
    aplicar(r); E.ok = Date.now(); E.prelim = null; E.sync = 'ok'; E.err = '';
    const g = { ...E.raw }; delete g.preliminar; delete g.leidoEn; guardar('datos', g).catch(() => {});
  } catch (e) {
    E.sync = 'mal'; E.prelim = null; E.err = e.code === 'CLAVE_INVALIDA' ? 'El código de acceso ya no es válido. Pida uno nuevo.' : e.code === 'OCUPADO' ? 'Servidor ocupado; se reintenta solo.' : e.message;
  }
  pintar();
})().finally(() => { enCurso = null; }));

/* ---------- cola de liberaciones y fotografías ---------- */
// estados: envio (se reintenta) · hecha · rechazada (el servidor no escribió) · parcial (quedó a medias)
const REINTENTAR = ['OCUPADO', 'BLOQUEO_OCUPADO', 'SERVIDOR_OCUPADO', 'ERROR_INTERNO', 'JSON_INVALIDO', 'CLAVE_INVALIDA'];
const FOTO_FINAL = ['TIPO_INVALIDO', 'FOTOS_INVALIDAS', 'FOTO_INVALIDA', 'FOTO_MUY_GRANDE', 'FOTO_NO_JPG', 'REGISTRO_NO_CORRESPONDE', 'TIPO_NO_CORRESPONDE'];
const guardarCola = () => guardar('cola', E.cola);
const opDe = f => E.cola.find(o => o.idReg === f.id && (o.estado === 'envio' || (o.recupera && o.estado !== 'hecha')));
const fotosPend = o => (o.fl.length ? 1 : 0) + (o.fo.length ? 1 : 0);
const abiertas = () => E.cola.filter(o => o.estado !== 'hecha' || fotosPend(o));
const verOk = s => { const a = String(s || '').split('.').map(Number); for (let i = 0; i < 3; i++) if ((a[i] || 0) !== BACKEND_MIN[i]) return (a[i] || 0) > BACKEND_MIN[i]; return true; };
async function enviar(o) {
  // Reintentar sin riesgo de duplicar exige un servidor que reconozca el identificador (1.9.0+): se comprueba SIEMPRE antes.
  const p = await pedir({ action: 'ping' }, 30000);
  if (!p.ok || !verOk(p.version)) { o.msg = p.ok ? 'El servidor está en una versión anterior: no se envía desde la web. La liberación sigue guardada.' : p.message; return; }
  o.intentos = (o.intentos || 0) + 1; await guardarCola();
  let r;
  try { r = await pedir(o.cuerpo, 90000); } catch (e) { o.msg = 'Sin respuesta (' + e.message + '). Sigue guardada; se reintenta sin duplicar.'; return; }
  const c = r.code || '';
  if (r.ok || r.escrita === true) {
    o.estado = 'hecha'; o.cuando = Date.now(); o.idSrv = r.idOperacion || o.id; o.msg = r.message || 'Registrada.'; o.alerta = !r.ok; o.estadoQC = r.estado || '';
    if (r.filaApp && E.raw) aplicar({ cambios: [r.filaApp], datosVersion: E.raw.datosVersion, resumen: E.raw.resumen, backend: E.raw.backend, serverTime: E.raw.serverTime });
    brindis(o.alerta ? 'Registrada, pero PCP cambió datos a la vez. Revise.' : `Registrada en el Excel · COD ${o.cod}`);
  } else if (c === 'ESCRITURA_PARCIAL' || c === 'OPERACION_INTERRUMPIDA_PENDIENTE') { o.estado = 'parcial'; o.msg = r.message; o.recupera = r.idOperacion || ((r.operacionesPendientes || [])[0] || {}).idOperacion || o.id; E.ok = null; sincronizar(); }
  else if (REINTENTAR.includes(c)) o.msg = (r.message || c) + ' Se reintenta.';
  else { o.estado = 'rechazada'; o.msg = r.message || c; E.ok = null; sincronizar(); brindis('No se registró: ' + o.msg); }
}
async function subir(o, clave, tipo) {
  if (!o[clave].length) return;
  let r;
  try { r = await pedir({ action: 'subirEvidencias', idOperacion: o.idSrv, id: o.idReg, tipo, fotos: o[clave], subidoPor: o.cuerpo.inspector, enlaceExcel: true }, 170000); }
  catch (e) { o.msgF = 'Fotos pendientes: ' + e.message + '. Se reintenta.'; return; }
  if (r.ok) { o.nf = (o.nf || 0) + o[clave].length; o[clave] = []; o.msgF = ''; brindis('Fotografías enviadas'); }
  else { o.msgF = 'Fotos pendientes: ' + (r.message || r.code); if (FOTO_FINAL.includes(r.code)) o.fotoError = true; }
}
let procesando = false, espera = 0, otra = false;
async function procesar(ya) {
  if (procesando) { otra = otra || ya; return; }
  if ((!E.acc && !DEMO) || (!ya && Date.now() < espera)) return;
  const l = E.cola.filter(o => o.estado === 'envio' || (o.estado === 'hecha' && fotosPend(o) && !o.fotoError));
  if (!l.length) return;
  procesando = true;
  const trabajo = async () => {
    const huboFallo = [];
    for (const o of l) {
      try {
        if (o.estado === 'envio') { o.enviando = true; pintar(); await enviar(o); o.enviando = false; await guardarCola(); pintar(); }
        if (o.estado === 'hecha' && !o.fotoError) { o.subiendo = fotosPend(o) > 0; pintar(); await subir(o, 'fl', 'LIBERACION'); await subir(o, 'fo', 'OBSERVACION'); }
      } catch (e) { o.msg = o.estado === 'envio' ? 'Sin conexión. Sigue guardada; se envía al volver la señal.' : o.msg; }
      o.enviando = o.subiendo = false; await guardarCola().catch(() => {}); pintar();
      huboFallo.push(o.estado === 'envio' || (o.estado === 'hecha' && fotosPend(o) && !o.fotoError));
    }
    return huboFallo.some(Boolean);
  };
  let fallo = true;
  try {   // con dos pestañas abiertas, solo una envía a la vez
    fallo = navigator.locks ? await navigator.locks.request('qc-cola', trabajo) : await trabajo();
  } finally { procesando = false; espera = Date.now() + (fallo ? 15000 : 0); }
  const limite = Date.now() - 2 * 86400000; E.cola = E.cola.filter(o => o.estado !== 'hecha' || fotosPend(o) || o.cuando > limite); guardarCola().catch(() => {});
  if (otra) { otra = false; procesar(true); }
}

/* ---------- fotografías ---------- */
async function comprimir(archivo) {
  const url = URL.createObjectURL(archivo);
  try {
    const im = await new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = () => no(new Error('No se pudo leer la foto.')); i.src = url; });
    const k = Math.min(1, LADO / Math.max(im.naturalWidth, im.naturalHeight)), c = document.createElement('canvas');
    c.width = Math.round(im.naturalWidth * k); c.height = Math.round(im.naturalHeight * k);
    const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(im, 0, 0, c.width, c.height);
    let d = ''; for (const q of [.88, .8, .72, .6]) { d = c.toDataURL('image/jpeg', q); if (d.length * .75 <= OBJETIVO) break; }
    c.width = c.height = 0;                    // libera memoria en iPhone
    return d.split(',')[1];
  } finally { URL.revokeObjectURL(url); }
}

/* ---------- interfaz ---------- */
const raiz = document.getElementById('app');
let brT; const brindis = t => { document.querySelectorAll('.brindis').forEach(x => x.remove()); const b = h('div', { class: 'brindis', role: 'status' }, t); document.body.append(b); clearTimeout(brT); brT = setTimeout(() => b.remove(), 4500); };
const pantallas = [];                          // pila: detalle y formulario se abren encima de la lista
const abrir = f => { pantallas.push({ f, y: scrollY }); if (!DEMO) history.pushState({ n: pantallas.length }, '', location.href); pintar(true); scrollTo(0, 0); };
const cerrarUna = () => { const p = pantallas.pop(); pintar(true); if (p) scrollTo(0, p.y); };
const volver = () => { if (DEMO) cerrarUna(); else history.back(); };
addEventListener('popstate', () => { if (pantallas.length) cerrarUna(); });

function textoEstado() {
  if (E.sync === 'mal') return ['mal', (E.err || 'Sin conexión') + (E.raw ? ' Se muestran los últimos datos guardados.' : '')];
  if (E.prelim) return ['act', `Datos del servidor de las ${E.prelim.slice(11, 16)} · confirmando con el Excel`];
  if (E.ok && E.sync === 'ok') return ['ok', 'Actualizado a las ' + lima(E.ok).h];
  return ['act', E.raw ? 'Datos guardados · actualizando…' : 'Descargando las solicitudes…'];
}
const barraEstado = () => { const [c, t] = textoEstado(); return h('div', { class: 'estado', id: 'estado', role: 'status' }, h('span', { class: 'punto ' + c }), h('span', {}, t)); };
const pintarEstado = () => { const e = document.getElementById('estado'); if (e) e.replaceWith(barraEstado()); };

function carta(f) {
  const es = estadoDe(f), o = opDe(f), t = desde(f), ms = t ? Date.now() - t : null, tarde = ms >= 86400000;
  const der = o ? h('span', { class: 'txA' }, o.estado !== 'envio' ? 'A medias' : 'Enviando…') : es === 'pend' ? h('span', { class: tarde ? 'txR' : 'txA' }, ms == null ? 'sin fecha' : duracion(ms)) : h('span', { class: es === 'lib' ? 'txV' : es === 'obs' ? 'txR' : '' }, v(f, 'ESTADO'));
  return h('button', { class: 'carta ' + (es === 'pend' ? (tarde ? 'r' : '') : es === 'lib' ? 'v' : es === 'obs' ? 'o' : 'n'), onclick: () => abrir(() => detalle(f.k)) },
    h('div', { class: 't' }, h('span', {}, `OT ${v(f, 'OT') || '—'} · COD ${v(f, 'CODIGO') || '—'}`), der),
    h('div', { class: 'd' }, v(f, 'DESCRIPCION')),
    h('div', { class: 's' }, [v(f, 'PROCESO'), 'Cant. ' + (v(f, 'CANT') || '—'), `Solicitado ${v(f, 'FECHA')} ${v(f, 'HORA_SOL')}`].filter(Boolean).join(' · ')));
}
function vistaPend() {
  const todas = E.raw.filas.filter(f => estadoDe(f) === 'pend' && !(opDe(f) && opDe(f).estado === 'envio')).map(f => [f, desde(f)]).sort((a, b) => (a[1] || Infinity) - (b[1] || Infinity));
  const n = {}; todas.forEach(([f]) => { const s = sector(v(f, 'PROCESO')); n[s] = (n[s] || 0) + 1; });
  if (E.area && !n[E.area]) E.area = '';
  const l = todas.filter(([f]) => !E.area || sector(v(f, 'PROCESO')) === E.area), urg = todas.filter(x => x[1] && Date.now() - x[1] >= 86400000).length;
  return [h('div', { class: 'heroe' }, h('b', {}, todas.length), h('div', {}, h('strong', {}, todas.length === 1 ? 'pendiente de liberación' : 'pendientes de liberación'), urg ? h('div', {}, h('span', { class: 'urg' }, `${urg} con 24 h o más`)) : h('small', {}, todas.length ? 'Ninguna pasa de 24 h' : 'Todo al día'))),
    Object.keys(n).length > 1 && h('div', { class: 'chips' }, h('button', { class: E.area ? '' : 'on', onclick: () => { E.area = ''; pintar(); } }, `Todas ${todas.length}`), ['F', 'M', 'S', 'T'].filter(s => n[s]).map(s => h('button', { class: E.area === s ? 'on' : '', onclick: () => { E.area = s; pintar(); } }, `${NOM[s]} ${n[s]}`))),
    l.map(([f]) => carta(f)), !l.length && h('div', { class: 'vacio' }, E.ok ? 'No hay solicitudes pendientes.' : 'Sin pendientes en los datos guardados. Falta confirmar con el servidor.')];
}
function listaBusqueda() {
  const q = norm(E.q).split(' ').filter(Boolean);
  const l = E.raw.filas.filter(f => (E.filtro === 'todas' || estadoDe(f) === E.filtro) && (!q.length || (t => q.every(x => t.includes(x)))(norm([v(f, 'OT'), v(f, 'CODIGO'), v(f, 'DESCRIPCION'), v(f, 'CLIENTE'), v(f, 'LIB_POR')].join(' '))))).reverse();
  return [h('div', { class: 's', style: 'margin:2px 2px 8px;color:var(--sub);font-size:14px' }, `${l.length} solicitudes${l.length > 60 ? ' · se muestran las 60 más recientes' : ''}`), l.slice(0, 60).map(carta)];
}
function vistaBuscar() {
  const caja = h('div', {}, listaBusqueda()); const re = () => caja.replaceChildren(...listaBusqueda().flat().filter(Boolean));
  return [h('input', { type: 'search', id: 'q', placeholder: 'OT, código, descripción o inspector', value: E.q, 'aria-label': 'Buscar', oninput: e => { E.q = e.target.value; re(); } }),
    h('div', { class: 'chips', style: 'padding-top:10px' }, [['todas', 'Todas'], ['pend', 'Pendientes'], ['lib', 'Liberadas'], ['obs', 'Observadas']].map(([k, t]) => h('button', { class: E.filtro === k ? 'on' : '', onclick: () => { E.filtro = k; pintar(); } }, t))), caja];
}
function vistaEnvios() {
  if (!E.cola.length) return [h('div', { class: 'vacio' }, 'Aquí verá las liberaciones que registre desde este teléfono.')];
  return [...E.cola].reverse().map(o => h('div', { class: 'panel' }, h('h2', {}, `OT ${o.ot} · COD ${o.cod}`),
    h('div', { class: 's' }, `Liberada ${fmt(o.cuerpo.cantLiberada)} · Observada ${fmt(o.cuerpo.cantObservada)} · ${o.cuerpo.fecha.split('-').reverse().join('/')} ${o.cuerpo.hora}`),
    h('div', { class: 'aviso ' + (o.estado === 'hecha' && !o.alerta ? 'bien' : o.estado === 'envio' ? '' : 'mal') }, h('strong', {}, o.estado === 'hecha' ? (o.alerta ? 'Registrada con alerta' : 'Registrada en el Excel') : o.estado === 'envio' ? (o.enviando ? 'Enviando…' : 'Pendiente de confirmación') : o.estado === 'parcial' ? 'Quedó a medias en el Excel' : 'No registrada'), o.msg && o.estado !== 'hecha' || o.alerta ? h('div', {}, o.msg) : null),
    (fotosPend(o) > 0 || o.nf > 0) && h('div', { class: 's' }, o.subiendo ? 'Enviando fotografías…' : fotosPend(o) ? (o.estado === 'hecha' ? (o.msgF || 'Fotografías pendientes de envío') : `${o.fl.length + o.fo.length} foto(s) guardadas; se envían al registrarse`) : `${o.nf} foto(s) enviadas`),
    (o.estado === 'envio' || (o.estado === 'hecha' && fotosPend(o) > 0)) && h('button', { class: 'boton sec', disabled: !!(o.enviando || o.subiendo), onclick: () => { o.fotoError = false; procesar(true); } }, 'Reintentar ahora'),
    (o.estado === 'parcial' || o.estado === 'rechazada') && h('button', { class: 'boton', onclick: async e => { const b = e.target; b.disabled = true; b.textContent = 'Leyendo el Excel…'; await sincronizar(); if (E.sync !== 'ok') { brindis('Sin conexión: no se pudo leer cómo quedó el Excel.'); return pintar(true); } const f = E.raw.filas.find(x => x.id === o.idReg); f ? abrir(formulario(f, o)) : brindis('La solicitud ya no está en el Excel.'); } }, o.recupera ? 'Revisar y completar' : 'Corregir y volver a enviar'),
    o.estado === 'rechazada' && !o.recupera && h('button', { class: 'boton sec', onclick: async () => { if (!confirm(`¿Descartar esta liberación${o.fl.length + o.fo.length ? ' y sus fotografías' : ''}? No se registró en el Excel.`)) return; E.cola = E.cola.filter(x => x !== o); await guardarCola(); pintar(); } }, 'Descartar')));
}
function vistaAjustes() {
  const l = E.raw ? E.raw.config.inspectores : [];
  return [h('div', { class: 'panel' }, h('h2', {}, 'Inspector de este teléfono'), h('select', { 'aria-label': 'Inspector', onchange: e => { E.insp = e.target.value; guardar('insp', E.insp); } }, h('option', { value: '' }, 'Elegir…'), l.map(n => h('option', { value: n, selected: n === E.insp }, n)))),
    h('div', { class: 'panel' }, h('h2', {}, 'Agregar a la pantalla de inicio'), h('div', {}, 'En Safari: botón Compartir → «Agregar a inicio». Así se abre como una app.')),
    !DEMO && h('div', { class: 'panel' }, h('h2', {}, 'Dar acceso a un compañero'), h('div', {}, 'Crea un enlace que entra directo, sin escribir ningún código. Envíelo solo a esa persona: quien lo tenga puede registrar liberaciones.'),
      h('button', { class: 'boton', id: 'compartir', onclick: async () => { const u = location.origin + location.pathname + '#c=' + codigoDe(E.acc);
        try { if (navigator.share) await navigator.share({ title: 'COMESA QC', url: u }); else { await navigator.clipboard.writeText(u); brindis('Enlace copiado. Péguelo en el chat de su compañero.'); } }
        catch (e) { if (e.name !== 'AbortError') prompt('Copie el enlace:', u); } } }, 'Compartir enlace de acceso')),
    h('div', { class: 'panel' }, h('h2', {}, 'Acceso'), h('div', { class: 's' }, `Versión ${VERSION.slice(4)} · servidor ${(E.raw && (E.raw.backend || E.raw.version)) || '—'}`),
      h('button', { class: 'boton sec', onclick: async () => { if (abiertas().length) return brindis('Hay liberaciones o fotografías sin terminar de enviar. Ciérrelas antes de salir.'); if (!confirm('¿Quitar el acceso y los datos guardados en este teléfono?')) return; for (const k of ['acc', 'datos', 'cola']) await borrarK(k); location.replace(location.pathname); } }, 'Cerrar sesión en este teléfono'))];
}
function detalle(k) {
  const f = E.raw.filas.find(x => x.k === k); if (!f) return { t: 'Solicitud', c: [h('div', { class: 'vacio' }, 'Esta solicitud ya no está en el Excel.')] };
  const o = opDe(f), nombres = E.raw.columnas || [], cal = ['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS', 'PESO_LIB'];
  const filas = l => h('dl', {}, l.map(c => { const x = String(f.v[c.indice] == null ? '' : f.v[c.indice]).trim(); return x && [h('dt', {}, c.nombre), h('dd', {}, x)]; }));
  const puede = E.raw.escrituraHabilitada && f.id && f.lista && !o, caja = h('div', { class: 'fotos' });
  const falta = !E.raw.escrituraHabilitada ? 'La escritura está bloqueada: el Excel cambió de columnas.' : !f.id || !f.lista ? 'Faltan datos de PCP en esta solicitud; todavía no se puede liberar.' : o ? (o.estado !== 'envio' ? 'La liberación quedó a medias. Ábrala en «Envíos» para completarla.' : 'Hay una liberación enviándose.') : '';
  return { t: `OT ${v(f, 'OT')}`, c: [h('div', { class: 'panel' }, h('h2', {}, `COD ${v(f, 'CODIGO')}`), filas(nombres.filter(c => !cal.includes(c.campo)))),
    h('div', { class: 'panel' }, h('h2', {}, 'Calidad'), filas(nombres.filter(c => cal.includes(c.campo))), h('button', { class: 'boton sec', onclick: e => verFotos(f, caja, e.target) }, 'Ver fotografías'), caja),
    falta && h('div', { class: 'aviso' }, falta),
    puede && h('button', { class: 'boton', onclick: () => abrir(formulario(f)) }, estadoDe(f) === 'pend' ? 'Registrar liberación' : 'Modificar registro')] };
}
async function verFotos(f, caja, b) {
  b.disabled = true; b.textContent = 'Buscando…';
  try {
    const r = await pedir({ action: 'evidencias', q: v(f, 'CODIGO'), tam: 50 }); if (!r.ok) throw new Error(r.message);
    const l = r.items.filter(i => i.idRegistro === f.id).flatMap(i => i.fotos.filter(x => x.estado === 'DISPONIBLE').map(x => [x.id, i.tipo]));
    b.textContent = l.length ? `${l.length} fotografía(s)` : 'Sin fotografías';
    for (const [id, tipo] of l) { const m = await pedir({ action: 'fotoEvidencia', idFoto: id, tam: 'mini' }); if (!m.ok) continue;
      caja.append(h('div', {}, h('img', { src: 'data:image/jpeg;base64,' + m.b64, alt: tipo, onclick: async () => { const g = h('div', { class: 'visor', onclick: () => g.remove() }, h('img', { src: 'data:image/jpeg;base64,' + m.b64, alt: tipo })); document.body.append(g); const x = await pedir({ action: 'fotoEvidencia', idFoto: id }).catch(() => ({})); if (x.ok) g.firstChild.src = 'data:image/jpeg;base64,' + x.b64; } }))); }
  } catch (e) { b.disabled = false; b.textContent = 'No se pudieron cargar. Reintentar'; }
}
function formulario(f0, previa) {
  // El formulario conserva lo que el inspector VIO (huella y datos de PCP): si PCP cambia algo, el servidor lo rechaza.
  const base = previa ? previa.cuerpo : null, ahora = lima(), sol = num(v(f0, 'CANT')), parcial = !!(previa && previa.recupera);
  const inicio = { huella: f0.huella, fila: f0.fila, id: f0.id, ot: v(f0, 'OT'), cod: v(f0, 'CODIGO'), desc: v(f0, 'DESCRIPCION'), cant: v(f0, 'CANT'), previo: { lib: v(f0, 'CANT_LIB'), obs: v(f0, 'CANT_OBS') }, pcp: {}, orden: [] };
  const cal = ['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS', 'PESO_LIB'];
  for (const c of E.raw.columnas) { if (cal.includes(c.campo)) continue; const n = String(c.nombre).replace(/\s+/g, ' ').trim(); let k = n, i = 2; while (Object.prototype.hasOwnProperty.call(inicio.pcp, k)) k = `${n} #${i++}`; inicio.pcp[k] = String(f0.v[c.indice] == null ? '' : f0.v[c.indice]).trim(); inicio.orden.push(k); }
  const fl = previa ? [...previa.fl] : [], fo = previa ? [...previa.fo] : [];
  const cLib = h('input', { inputMode: 'decimal', id: 'lib', autocomplete: 'off', value: base ? fmt(base.cantLiberada) : inicio.previo.lib }), cObs = h('input', { inputMode: 'decimal', id: 'obs', autocomplete: 'off', value: base ? fmt(base.cantObservada) : inicio.previo.obs });
  const cF = h('input', { type: 'date', id: 'fecha', value: base ? base.fecha : ahora.f, max: ahora.f }), cH = h('input', { type: 'time', id: 'hora', value: base ? base.hora : ahora.h });
  const cN = h('textarea', { id: 'nota', maxLength: 500, value: base ? base.observacion : v(f0, 'OBS') });
  const cI = h('select', { id: 'insp' }, h('option', { value: '' }, 'Elegir…'), E.raw.config.inspectores.map(n => h('option', { value: n, selected: n === (base ? base.inspector : E.insp) }, n)));
  const err = h('div', { class: 'aviso mal', hidden: true, role: 'alert' }), bG = h('button', { class: 'boton', id: 'guardar' }, parcial ? 'Completar registro' : 'Guardar liberación');
  const grupo = (l, titulo, id) => { const caja = h('div', { class: 'fotos' }), tx = h('span', {});
    const re = () => { caja.replaceChildren(...l.map((b, i) => h('div', {}, h('img', { src: 'data:image/jpeg;base64,' + b, alt: `Foto ${i + 1}` }), h('button', { type: 'button', 'aria-label': 'Quitar foto', onclick: () => { l.splice(i, 1); re(); } }, '×')))); tx.textContent = l.length ? `Agregar más (${l.length} de ${MAX_FOTOS})` : 'Tomar o elegir fotos'; };
    const inp = h('input', { type: 'file', accept: 'image/*', multiple: true, id, 'aria-label': titulo, onchange: async () => { const a = [...inp.files]; inp.value = ''; bG.disabled = true; tx.textContent = 'Preparando…'; for (const x of a.slice(0, MAX_FOTOS - l.length)) try { l.push(await comprimir(x)); } catch (e) { brindis(e.message); } if (a.length && l.length >= MAX_FOTOS) brindis(`Máximo ${MAX_FOTOS} fotos por grupo.`); bG.disabled = false; re(); } });
    re(); return [h('label', { htmlFor: id }, titulo), h('div', { class: 'mas' }, tx, inp), caja]; };
  const fallo = t => { err.textContent = t; err.hidden = false; err.scrollIntoView({ block: 'center' }); bG.disabled = false; };
  bG.onclick = async () => {
    if (bG.disabled) return; bG.disabled = true; err.hidden = true;
    const val = c => c.value.trim() === '' ? 0 : num(c.value), a = val(cLib), b = val(cObs), hoy = lima();
    if (a == null || b == null || a < 0 || b < 0) return fallo('Las cantidades deben ser números.');
    if (a + b <= 0) return fallo('Ingrese una cantidad liberada u observada.');
    if (sol == null) return fallo('La cantidad solicitada no es numérica. Revise con PCP.');
    if (a + b > sol + 1e-9) return fallo(`Liberada + observada (${fmt(a + b)}) supera lo solicitado (${fmt(sol)}).`);
    if (!cF.value || !cH.value) return fallo('Indique fecha y hora.');
    if (cF.value + cH.value.slice(0, 5) > hoy.f + hoy.h) return fallo('La fecha y hora no pueden ser futuras.');
    if (!cI.value) return fallo('Elija el inspector.');
    if (fl.length && a <= 0) return fallo('Hay fotos de liberación, pero la cantidad liberada es 0.');
    if (fo.length && b <= 0) return fallo('Hay fotos de observación, pero la cantidad observada es 0.');
    if (E.cola.some(o => o !== previa && o.idReg === inicio.id && o.estado === 'envio')) return fallo('Ya hay una liberación de esta solicitud enviándose.');
    if (parcial && !confirm(`Se completará la operación interrumpida: liberada ${fmt(a)}, observada ${fmt(b)}. ¿Continuar?`)) { bG.disabled = false; return; }
    const id = uuid(), o = { id, idReg: inicio.id, ot: inicio.ot, cod: inicio.cod, estado: 'envio', creado: Date.now(), fl: [...fl], fo: [...fo], msg: '', recupera: parcial ? previa.recupera : null,
      cuerpo: { action: 'liberar', id: inicio.id, huella: inicio.huella, fila: inicio.fila, cantLiberada: a, cantObservada: b, fecha: cF.value, hora: cH.value.slice(0, 5), inspector: cI.value, observacion: cN.value.trim(), previo: inicio.previo, pcp: inicio.pcp, pcpOrden: inicio.orden, idOperacion: id, ...(parcial ? { recuperaOperacion: previa.recupera } : {}) } };
    const antes = E.cola; E.cola = E.cola.filter(x => x !== previa).concat(o);
    try { await guardarCola(); } catch (e) { E.cola = antes; return fallo('No se pudo guardar en el teléfono (memoria llena). No se envió nada.'); }
    E.insp = cI.value; guardar('insp', E.insp).catch(() => {});
    brindis('Guardada · confirmando con el servidor…');
    const n = pantallas.length; if (DEMO) { pantallas.length = 0; } else { pantallas.length = 0; if (n) history.go(-n); }
    pintar(true); scrollTo(0, 0); procesar(true);
  };
  const cuerpo = [h('div', { class: 'panel' }, h('h2', {}, `COD ${inicio.cod}`), h('div', {}, inicio.desc), h('div', { style: 'margin-top:6px' }, 'Cantidad solicitada: ', h('strong', {}, inicio.cant))),
    parcial && h('div', { class: 'aviso mal' }, `Esta operación quedó a medias: ${previa.msg} Ahora en el Excel: liberada «${inicio.previo.lib || 'vacío'}», observada «${inicio.previo.obs || 'vacío'}».`),
    h('div', { class: 'panel' }, h('div', { class: 'dos' }, h('div', {}, h('label', { htmlFor: 'lib' }, 'Cant. liberada'), cLib), h('div', {}, h('label', { htmlFor: 'obs' }, 'Cant. observada'), cObs)),
      h('div', { style: 'font-size:13px;color:var(--sub);margin-top:6px' }, 'Escriba el total de la solicitud, no lo que se agrega.'),
      h('div', { class: 'dos' }, h('div', {}, h('label', { htmlFor: 'fecha' }, 'Fecha'), cF), h('div', {}, h('label', { htmlFor: 'hora' }, 'Hora'), cH)),
      h('label', { htmlFor: 'insp' }, 'Inspector'), cI, h('label', { htmlFor: 'nota' }, 'Observación'), cN),
    h('div', { class: 'panel' }, grupo(fl, 'Fotos de la liberación', 'f1'), grupo(fo, 'Fotos de la observación', 'f2')), err, bG];
  return () => ({ t: parcial ? 'Completar registro' : `Liberar · OT ${inicio.ot}`, c: cuerpo, fijo: true });
}
let fijo = null;
function pintar(forzar) {
  if (!E.acc && !DEMO) return;
  const p = pantallas[pantallas.length - 1];
  if (p && fijo === p && !forzar) return;      // no se redibuja un formulario mientras se escribe
  if (!forzar && document.activeElement && document.activeElement.id === 'q') { pintarEstado(); return; }
  const t = { pend: 'COMESA QC', buscar: 'Solicitudes', envios: 'Envíos', ajustes: 'Ajustes' }[E.vista], n = abiertas().length;
  let x = null; if (p) { x = p.f(); if (typeof x === 'function') x = x(); }
  fijo = x && x.fijo ? p : null;
  const cont = x ? x.c : !E.raw && E.vista !== 'envios' ? [h('div', { class: 'vacio' }, E.sync === 'mal' ? 'No hay datos guardados todavía.' : 'Descargando las solicitudes…')] : { pend: vistaPend, buscar: vistaBuscar, envios: vistaEnvios, ajustes: vistaAjustes }[E.vista]();
  const nav = (k, tx) => h('button', { class: E.vista === k ? 'on' : '', 'aria-current': E.vista === k ? 'page' : null, onclick: () => { E.vista = k; pintar(true); scrollTo(0, 0); } }, h('span', {}, icono(k)), tx, k === 'envios' && n ? h('i', {}, n) : null);
  raiz.replaceChildren(...[DEMO && h('div', { class: 'demo' }, 'DEMOSTRACIÓN · datos inventados, no escribe en el Excel'),
    h('header', { class: 'barra' }, p && h('button', { 'aria-label': 'Volver', onclick: volver }, icono('volver')), h('h1', {}, x ? x.t : t), !p && h('button', { 'aria-label': 'Actualizar', onclick: () => { sincronizar(); procesar(true); } }, icono('recargar'))),
    h('main', {}, !p && barraEstado(), !persistente && h('div', { class: 'aviso mal' }, 'Este navegador no permite guardar datos (¿navegación privada?). No cierre la página hasta que la liberación aparezca como registrada.'), cont),
    !p && h('nav', { class: 'nav' }, nav('pend', 'Pendientes'), nav('buscar', 'Solicitudes'), nav('envios', 'Envíos'), nav('ajustes', 'Ajustes'))].filter(Boolean));
}

/* ---------- acceso ---------- */
const URL_OK = /^https:\/\/script\.google\.com\/(?:a\/macros\/[^/\s]+\/|a\/[^/\s]+\/macros\/|macros\/)s\/[\w-]+\/exec$/;
function leerCodigo(t) {                       // código (base64 de {u,k}), enlace con #c=…, o dirección y clave en cualquier orden, juntas o separadas
  t = String(t || '').replace(/[\u200b-\u200f\u2060\ufeff]/g, '').trim(); const m = /#c=([\w-]+)/.exec(t); if (m) t = m[1];
  let u, k; const p = /https:\/\/script\.google\.com\/\S*?\/exec/.exec(t);
  if (p) { u = p[0]; k = (/[0-9a-f]{64}/i.exec(t.replace(u, ' ')) || [])[0]; }
  else try { const j = JSON.parse(atob(t.replace(/-/g, '+').replace(/_/g, '/'))); u = j.u; k = j.k; } catch (e) { return null; }
  return URL_OK.test(u || '') && /^\S{16,}$/.test(k || '') ? { u, k } : null;
}
function queFalta(t) {                         // explica el problema sin repetir lo que se pegó
  t = String(t || '').trim(); const clave = /[0-9a-f]{64}/i.test(t.replace(/https?:\/\/\S*?(exec|dev|edit)/g, ' '));
  if (!t) return 'El cuadro está vacío.';
  if (/\/s\/[\w-]+\/dev/.test(t)) return 'La dirección termina en /dev y debe terminar en /exec. Cópiela de «Administrar implementaciones».';
  if (/\/projects\/|\/edit|\/library\//.test(t)) return 'Esa es la dirección del editor o de la biblioteca. Se necesita la de «Aplicación web», que termina en /exec.';
  if (!/https:\/\/script\.google\.com\//.test(t)) return clave ? 'La clave está bien, pero falta la dirección que empieza con https://script.google.com y termina en /exec.' : 'Falta la dirección que empieza con https://script.google.com y termina en /exec.';
  if (!/\/exec/.test(t)) return 'La dirección está cortada: debe terminar en /exec.';
  return `La dirección está bien, pero la clave está incompleta o falta: son 64 caracteres (letras de la a a la f y números).`;
}
const codigoDe = a => btoa(JSON.stringify(a)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
function acceso(msg) {
  const c = h('textarea', { id: 'cod', autocapitalize: 'off', autocomplete: 'off', spellcheck: false, placeholder: 'Pegue aquí el código' }), a = h('div', { class: 'aviso mal', hidden: !msg, role: 'alert' }, msg || '');
  const b = h('button', { class: 'boton', id: 'entrar', onclick: async () => { const x = leerCodigo(c.value); if (!x) { a.hidden = false; a.textContent = queFalta(c.value); return; } b.disabled = true; b.textContent = 'Comprobando…'; const e = await probar(x); if (e) { a.hidden = false; a.textContent = e; b.disabled = false; b.textContent = 'Entrar'; } } }, 'Entrar');
  raiz.replaceChildren(h('header', { class: 'barra' }, h('h1', {}, 'COMESA QC')), h('main', {}, h('div', { class: 'panel' }, h('h2', {}, 'Código de acceso'), h('div', {}, 'Si le enviaron un enlace de acceso, ábralo y entrará directo. Si tiene el código, péguelo aquí una sola vez.'), h('label', { htmlFor: 'cod' }, 'Código'), c, a, b)));
}
async function probar(x) {
  E.acc = x;
  try { const r = await pedir({ action: 'ping' }, 30000); if (!r.ok) { E.acc = null; return r.code === 'CLAVE_INVALIDA' ? 'El servidor no reconoce este código.' : r.message; } if (!verOk(r.version)) { E.acc = null; return 'El servidor necesita una actualización para usar la web.'; } }
  catch (e) { E.acc = null; return 'No se pudo comprobar: ' + e.message + '.'; }
  await guardar('acc', x).catch(() => {});
  // El iPhone NO comparte lo guardado entre Safari y el ícono de inicio: el código viaja en la dirección del ícono (tras «#», no se envía a ningún servidor).
  history.replaceState(null, '', location.pathname + '#c=' + codigoDe(x));
  arrancar(); return null;
}
async function arrancar() {
  E.raw = await leer('datos').catch(() => null) || null; E.cola = (await leer('cola').catch(() => null)) || []; E.insp = (await leer('insp').catch(() => null)) || '';
  E.cola.forEach(o => { o.enviando = o.subiendo = false; });
  E.ins = (await leer('ins').catch(() => null)) || ''; if (!E.ins) { E.ins = 'web-' + uuid().slice(0, 12); guardar('ins', E.ins).catch(() => {}); }
  if (navigator.storage && navigator.storage.persist) navigator.storage.persist().catch(() => {});
  pintar(true); sincronizar(); procesar(true);
  const tic = () => { if (document.hidden) return; procesar(); if (E.sync === 'mal' ? true : !E.ok || Date.now() - E.ok > 60000) sincronizar(); };
  setInterval(tic, 15000);
  addEventListener('online', () => { sincronizar(); procesar(true); });
  document.addEventListener('visibilitychange', () => { if (!document.hidden) { sincronizar(); procesar(true); } });
}
/*DEMO*/ const demo = o => window.QC_DEMO_SERVIDOR(o);

(async () => {
  if (DEMO) { if (window.QC_DEMO_SERVIDOR) return arrancar(); }
  if ('serviceWorker' in navigator && location.protocol === 'https:') navigator.serviceWorker.register('sw.js').catch(() => {});
  const deUrl = leerCodigo(location.hash), g = await leer('acc').catch(() => null);
  if (deUrl && (!g || g.k !== deUrl.k || g.u !== deUrl.u)) { raiz.replaceChildren(h('header', { class: 'barra' }, h('h1', {}, 'COMESA QC')), h('main', {}, h('div', { class: 'vacio' }, 'Comprobando el acceso…'))); const e = await probar(deUrl); if (e) { if (g) { E.acc = g; arrancar(); brindis(e); } else acceso(e); } return; }
  if (g) { E.acc = g; return arrancar(); }
  acceso();
})();
})();
