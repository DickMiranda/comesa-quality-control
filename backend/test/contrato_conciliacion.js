/* ===== Contrato HISTORIAL ↔ conciliación de la app (v1.9.1) =====
 * Se añade al final del arnés de pruebas del backend (run_contrato.sh lo ensambla) y se ejecuta contra el Code.gs REAL
 * de la versión indicada (1.8.3 o 1.9.0). NO usa red ni producción: trabaja sobre la copia local de datos del arnés.
 *
 * QUÉ DEMUESTRA (ejecución real del backend):
 *   · el HISTORIAL que devuelve la acción `historial` trae, tal cual, los campos con los que la app (app/lib/conciliacion.dart)
 *     identifica una operación: solicitud, inspector, fecha, hora, cantidades, resultado, hora del servidor y «Operación <id>»;
 *   · 1.8.3 NO guarda el idOperacion del teléfono (usa un UUID propio); 1.9.0 SÍ lo guarda;
 *   · dos liberaciones distintas con los mismos totales producen dos filas distintas;
 *   · una escritura parcial queda visible (ESCRITURA_PARCIAL) y es recuperable sin duplicar.
 *
 * QUÉ NO DEMUESTRA: la ejecución del código Dart de la app. `conciliarRef` más abajo es una RÉPLICA DE APOYO en JavaScript de
 * las reglas de app/lib/conciliacion.dart (para comprobar que las reglas funcionan sobre filas REALES del backend). NO es una
 * prueba de Flutter: el código Dart real lo ejecutan los tests de app/test/v191_test.dart en CI (`flutter test`).
 */
'use strict';
const VERSION_BACKEND = vm.runInContext('QC.VERSION', makeContext());
const FILA = 2724, UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const QCN = ['CANT_LIB', 'CANT_OBS', 'PESO_LIB', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
const uuid = () => require('crypto').randomUUID();
const IDEMPOTENTE = !/^1\.[0-8]\./.test(VERSION_BACKEND);   // 1.9.0+ reconoce el idOperacion

/* ---------- Réplica de apoyo de app/lib/conciliacion.dart (NO es Dart) ---------- */
const idEnDetalle = d => { const m = /^Operaci[oó]n ([0-9a-fA-F-]{36})/.exec(String(d).trim()); return m ? m[1].toLowerCase() : ''; };
const instanteLima = s => { const m = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2}))?/.exec(String(s).trim()); return m ? Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +(m[6] || 0)) + 5 * 3600e3 : null; };
const num = s => { const n = parseFloat(String(s).trim().replace(',', '.')); return Number.isNaN(n) ? null : n; };
const RES_ESCRITA = new Set(['OK', 'MODIFICADA_DURANTE_ESCRITURA', 'RECUPERADA']);
const RES_INTERRUMPIDA = new Set(['EN_CURSO', 'ESCRITURA_PARCIAL', 'INCOMPLETA_DETECTADA']);
function conciliarRef(op, historial, reclamados, ahora, limite) {
  const holgura = 30e3, desde = op.primerEnvio - holgura, miId = op.idOperacion.toLowerCase();
  let hallada = null, masAntigua = null;
  for (const f of historial) {
    const t = instanteLima(f.REGISTRADO_EN); if (t != null && (masAntigua == null || t < masAntigua)) masAntigua = t;
    const idSrv = idEnDetalle(f.DETALLE);
    if (idSrv === miId) { hallada = f; break; }
    if (idSrv && reclamados.has(idSrv)) continue;
    if (String(f.ID).trim() !== op.idRegistro) continue;
    if (String(f.INSPECTOR).trim() !== op.inspector.trim()) continue;
    if (String(f.FECHA).trim() !== op.fecha || String(f.HORA).trim() !== op.hora) continue;
    const a = num(f.CANT_LIBERADA || '0'), b = num(f.CANT_OBSERVADA || '0');
    if (a == null || b == null || Math.abs(a - op.lib) > 1e-9 || Math.abs(b - op.obs) > 1e-9) continue;
    if (t == null || t < desde) continue;
    if (hallada == null || t < instanteLima(hallada.REGISTRADO_EN)) hallada = f;
  }
  if (hallada) {
    const res = String(hallada.RESULTADO).trim(), id = idEnDetalle(hallada.DETALLE);
    if (RES_ESCRITA.has(res)) return { v: 'escrita', id, res };
    if (RES_INTERRUMPIDA.has(res)) return { v: 'interrumpida', id, res };
    if (res === 'FALLIDA_SIN_ESCRITURA') return { v: 'noEscrita', id, res };
    return { v: 'indeterminada', id, res };
  }
  if (historial.length >= limite && (masAntigua == null || masAntigua > desde)) return { v: 'indeterminada', motivo: 'truncado' };
  if (ahora - op.ultimoEnvio < 7 * 60e3) return { v: 'indeterminada', motivo: 'espera' };
  return { v: 'noEscrita' };
}

/* ---------- Utilidades ---------- */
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
const conFalloEn = (n, metodo, fn) => {
  const orig = MockRange.prototype[metodo]; let k = 0;
  MockRange.prototype[metodo] = function () {
    if (this.sh.ss === 'ORIG' && this.sh.name === '2026' && ++k === n) throw new Error('Service Spreadsheets failed while accessing document (simulado)');
    return orig.apply(this, arguments);
  };
  try { return fn(); } finally { MockRange.prototype[metodo] = orig; }
};
function entorno() {
  const G = makeContext(); G.instalar();
  const d = get(G, { action: 'data' }), row = d.filas.find(f => f.fila === FILA && f.id);
  const F = d.campos, sh = sheet2026();
  const cuerpo = (lib, obs, extra) => {
    const dd = get(G, { action: 'data' }), rr = dd.filas.find(f => f.id === row.id);
    return Object.assign(liberarBody(dd, rr, lib, obs, Object.assign({ observacion: 'Conforme' }, mapaPcp(dd, rr))), extra || {});
  };
  const historial = () => get(G, { action: 'historial', limit: '300' }).items;
  const celda = campo => { const v = sh.cell(FILA, F[campo] + 1).v; return v == null ? '' : String(v); };
  return { G, row, cuerpo, historial, celda };
}
const opDe = (E, cuerpo, idOperacion) => ({ idOperacion, idRegistro: E.row.id, inspector: String(cuerpo.inspector), fecha: String(cuerpo.fecha), hora: String(cuerpo.hora),
  lib: Number(cuerpo.cantLiberada), obs: Number(cuerpo.cantObservada), primerEnvio: Date.now(), ultimoEnvio: Date.now() });
const propias = (E, h) => h.filter(f => f.ID === E.row.id);

console.log('\n===== CONTRATO DE CONCILIACIÓN · backend ' + VERSION_BACKEND + (IDEMPOTENTE ? ' (reconoce idOperacion)' : ' (NO reconoce idOperacion)') + ' =====');

/* C1 · Una liberación correcta deja en HISTORIAL todos los campos que la app usa */
{
  const E = entorno(), c = E.cuerpo(1, 0, { observacion: 'Conforme' }), idCli = uuid(), t0 = Date.now();
  const r = post(E.G, Object.assign({}, c, { idOperacion: idCli }));
  const f = propias(E, E.historial())[0] || {};
  ok(r.ok === true, 'C1 · la liberación se registra (' + (r.message || r.code) + ')');
  ok(f.ID === E.row.id && f.INSPECTOR === c.inspector && f.FECHA === c.fecha && f.HORA === c.hora, 'C1 · HISTORIAL conserva solicitud, inspector, fecha y hora EXACTOS como texto («' + f.FECHA + '» «' + f.HORA + '»)');
  ok(num(f.CANT_LIBERADA) === 1 && num(f.CANT_OBSERVADA) === 0 && f.RESULTADO === 'OK', 'C1 · cantidades y RESULTADO=OK');
  const tf = instanteLima(f.REGISTRADO_EN);
  ok(tf != null && Math.abs(tf - Date.now()) < 90e3 && tf >= t0 - 2e3, 'C1 · REGISTRADO_EN es hora de Lima (UTC-5) y coincide con el reloj real (' + f.REGISTRADO_EN + ')');
  const idSrv = idEnDetalle(f.DETALLE);
  ok(UUID_RE.test(idSrv), 'C1 · DETALLE empieza con «Operación <uuid>»');
  if (IDEMPOTENTE) ok(idSrv === idCli.toLowerCase(), 'C1 · 1.9.0 guarda el idOperacion DEL TELÉFONO en el HISTORIAL');
  else ok(idSrv !== idCli.toLowerCase() && idSrv === String(r.idOperacion).toLowerCase(), 'C1 · 1.8.3 NO guarda el idOperacion del teléfono: usa el suyo propio (y lo devuelve en la respuesta)');
}

/* C2 · Respuesta perdida DESPUÉS de escribir → la conciliación sobre el HISTORIAL REAL la encuentra, sin reenviar */
{
  const E = entorno(), c = E.cuerpo(1, 0), idCli = uuid(), op = opDe(E, c, idCli);
  post(E.G, Object.assign({}, c, { idOperacion: idCli }));   // se escribe; la «respuesta» se descarta
  const v = conciliarRef(op, E.historial(), new Set(), Date.now() + 31e3, 300);
  ok(v.v === 'escrita' && UUID_RE.test(v.id), 'C2 · respuesta perdida tras escribir → veredicto «escrita» (' + v.v + ')');
  ok(propias(E, E.historial()).length === 1, 'C2 · sin reenviar queda UNA sola fila en HISTORIAL');
}

/* C3 · Petición que nunca llegó → «indeterminada» y, pasado el tiempo máximo, «no escrita» (solo entonces se reenvía) */
{
  const E = entorno(), c = E.cuerpo(1, 0), op = opDe(E, c, uuid());
  const h = E.historial();
  ok(conciliarRef(op, h, new Set(), op.ultimoEnvio + 31e3, 300).v === 'indeterminada', 'C3 · sin fila a los 31 s → indeterminada (no se reenvía todavía)');
  ok(conciliarRef(op, h, new Set(), op.ultimoEnvio + 8 * 60e3, 300).v === 'noEscrita', 'C3 · sin fila a los 8 min → no escrita (reenvío seguro)');
  const r = post(E.G, Object.assign({}, c, { idOperacion: op.idOperacion }));
  ok(r.ok === true && propias(E, E.historial()).length === 1, 'C3 · el reenvío posterior escribe UNA vez');
}

/* C4 · E4b: dos liberaciones distintas con los MISMOS totales (previo == nuevo) → dos filas; no se confunden si se reclaman */
{
  const E = entorno();
  const c1 = E.cuerpo(1, 0), id1 = uuid();
  const r1 = post(E.G, Object.assign({}, c1, { idOperacion: id1 }));
  const s1 = idEnDetalle(propias(E, E.historial())[0].DETALLE);
  const c2 = E.cuerpo(1, 0), id2 = uuid();          // mismos totales; previo ya vale 1/0
  ok(String(c2.previo.lib) === E.celda('CANT_LIB') && String(c2.previo.obs) === E.celda('CANT_OBS') && num(c2.previo.lib) === 1, 'C4 · la 2.ª liberación nace con previo == lo ya escrito (previo ' + JSON.stringify(c2.previo) + ') y los mismos totales: el caso que el control de concurrencia NO detiene');
  const op2 = opDe(E, c2, id2);
  const r2 = post(E.G, Object.assign({}, c2, { idOperacion: id2 }));   // se escribe; respuesta perdida
  const h = E.historial(), filas = propias(E, h);
  ok(r1.ok && r2.ok && filas.length === 2, 'C4 · dos operaciones distintas = dos filas en HISTORIAL (' + filas.length + ')');
  const sinReclamar = conciliarRef(op2, h, new Set(), Date.now() + 31e3, 300);
  const reclamando = conciliarRef(op2, h, new Set([s1]), Date.now() + 31e3, 300);
  const s2 = idEnDetalle(filas[0].DETALLE) === s1 ? idEnDetalle(filas[1].DETALLE) : idEnDetalle(filas[0].DETALLE);
  ok(reclamando.v === 'escrita' && reclamando.id === s2 && s2 !== s1, 'C4 · reclamando la fila de la 1.ª operación, la 2.ª se asocia a SU PROPIA fila');
  ok(IDEMPOTENTE ? sinReclamar.id === s2 : true,
    IDEMPOTENTE ? 'C4 · 1.9.0: aun sin reclamar, el idOperacion identifica la fila exacta' : 'C4 · 1.8.3: sin «reclamados» la coincidencia por datos podría tomar la fila de la 1.ª (por eso la app reclama cada fila)');
  // Reenvío «a ciegas» (lo que hacía la app 1.9.0 contra 1.8.3): con previo == nuevo pasa el control de concurrencia
  const antes = propias(E, E.historial()).length;
  const r3 = post(E.G, Object.assign({}, c2, { idOperacion: id2 }));
  const despues = propias(E, E.historial()).length;
  if (IDEMPOTENTE) ok(r3.ok === true && r3.duplicado === true && despues === antes, 'C4 · 1.9.0: el reenvío con el mismo idOperacion responde «duplicado» y NO añade fila');
  else ok(r3.ok === true && despues === antes + 1, 'C4 · 1.8.3: un reenvío a ciegas SÍ añade una fila duplicada (' + antes + ' → ' + despues + '): la app no debe reenviar sin conciliar');
}

/* C5 · Escritura parcial: visible en HISTORIAL, la conciliación la reconoce como INTERRUMPIDA y la recuperación escribe la NOTA */
{
  const E = entorno(), nota = 'Rebaba en brida', c = E.cuerpo(1, 0, { observacion: nota }), idCli = uuid(), op = opDe(E, c, idCli);
  const r = conFalloEn(1, 'setValue', () => post(E.G, Object.assign({}, c, { idOperacion: idCli })));   // falla la nota; la respuesta «se pierde»
  const h = E.historial(), f = propias(E, h)[0];
  ok(r.ok === false && /ESCRITURA_PARCIAL/.test(String(r.code)), 'C5 · el backend informa ESCRITURA_PARCIAL (' + r.code + ')');
  ok(f && f.RESULTADO === 'ESCRITURA_PARCIAL', 'C5 · HISTORIAL queda ESCRITURA_PARCIAL');
  ok(E.celda('CANT_LIB') === '1' && E.celda('OBS') !== nota, 'C5 · las cantidades se escribieron y la NOTA (OBS) no');
  const v = conciliarRef(op, h, new Set(), Date.now() + 31e3, 300);
  ok(v.v === 'interrumpida' && UUID_RE.test(v.id), 'C5 · la conciliación la reconoce como INTERRUMPIDA (no «rechazada»)');
  // Reenvío a ciegas (lo que hacía la app): se rechaza con una respuesta que NO es «interrumpida de esta operación»
  const ciega = post(E.G, Object.assign({}, c, { idOperacion: uuid() }));
  ok(ciega.ok === false && ['CONFLICTO', 'OPERACION_INTERRUMPIDA_PENDIENTE'].includes(ciega.code) || IDEMPOTENTE,
    'C5 · un reenvío a ciegas es rechazado por el backend (' + ciega.code + ')');
  // Recuperación EXPLÍCITA (flujo v1.6): datos frescos + recuperaOperacion = ID interno del servidor
  const rec = post(E.G, Object.assign({}, E.cuerpo(1, 0, { observacion: nota }), { recuperaOperacion: v.id, idOperacion: uuid() }));
  ok(rec.ok === true, 'C5 · la recuperación explícita completa la operación (' + (rec.message || rec.code) + ')');
  ok(E.celda('OBS') === nota || /Rebaba/.test(E.celda('OBS')), 'C5 · la NOTA (OBS) se recupera en el Excel');
  const rs = propias(E, E.historial()).map(x => x.RESULTADO).sort().join('+');
  ok(/RECUPERADA/.test(rs) && /OK/.test(rs), 'C5 · HISTORIAL: la original pasa a RECUPERADA y la de recuperación a OK (' + rs + ')');
}

console.log('\nCONTRATO ' + VERSION_BACKEND + ': ' + pass + ' correctas, ' + fail + ' fallidas');
process.exit(fail ? 1 : 0);
