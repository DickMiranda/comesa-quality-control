// Servidor de mentira para la demostración: datos inventados, en memoria. No se publica con la página real.
(() => {
  const C = ['FECHA', 'HORA_SOL', 'OT', 'CODIGO', 'DESCRIPCION', 'CANT', 'PROCESO', 'CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS'];
  const N = ['FECHA', 'HORA SOLICITUD', 'OT', 'CÓDIGO', 'DESCRIPCIÓN', 'CANT.', 'PROCESO', 'CANT. LIBERADA', 'CANT. OBSERVADA', 'ESTADO', 'FECHA LIB.', 'HORA LIB.', 'LIBERADO POR', 'OBS'];
  const campos = Object.fromEntries(C.map((c, i) => [c, i])), p2 = n => String(n).padStart(2, '0');
  const t = h => { const d = new Date(Date.now() - 5 * 3600e3 - h * 3600e3); return [`${p2(d.getUTCDate())}/${p2(d.getUTCMonth() + 1)}/${d.getUTCFullYear()}`, `${p2(d.getUTCHours())}:${p2(d.getUTCMinutes())}`]; };
  const fila = (i, h, ot, cod, desc, cant, proc, l = '', o = '', e = 'Pendiente', por = '') => ({ k: 'd' + i, id: 'd' + i, fila: i + 1, huella: 'x', lista: true, nuevo: h < 24, d: '', h: 'a' + i, v: [...t(h), ot, cod, desc, String(cant), proc, l, o, e, ...(por ? t(h - 2) : ['', '']), por, ''] });
  const filas = [fila(1, 90, '0001-2026', 'EJ-100', 'EJE DE EJEMPLO', 2, 'Montaje', '2', '', 'Liberado', 'Inspector Uno'), fila(2, 70, '0001-2026', 'EJ-101', 'TAPA DE EJEMPLO', 1, 'Tornería', '', '1', 'Observado', 'Inspector Dos'),
    fila(3, 31, '0002-2026', 'EJ-200', 'PLACA DE EJEMPLO', 4, 'Acabados Fundición'), fila(4, 9, '0003-2026', 'EJ-310', 'PERNO DE EJEMPLO', 12, 'Montaje'), fila(5, 5, '0003-2026', 'EJ-311', 'BUJE DE EJEMPLO', 6, 'Maestranza'), fila(6, 1.2, '0004-2026', 'EJ-400', 'QUIJADA DE EJEMPLO', 1, 'Acabados Fundición')];
  const espera = ms => new Promise(r => setTimeout(r, ms)), fotos = []; let ver = 1;
  const res = () => ({ liberacionesHoy: 0, total: filas.length });
  window.QC_DEMO = true;
  window.QC_DEMO_SERVIDOR = async o => {
    await espera(o.action === 'liberar' ? 1400 : 500);
    if (o.action === 'ping') return { ok: true, version: '1.9.2' };
    if (o.action === 'cambios') return JSON.parse(JSON.stringify({ ok: true, datosVersion: 'm.' + ver, backend: 'demostración', serverTime: '', hoja: { nombre: '2026' }, campos, columnas: C.map((c, i) => ({ indice: i, nombre: N[i], campo: c })), escrituraHabilitada: true, config: { inspectores: ['Inspector Uno', 'Inspector Dos'], estadoLiberado: 'Liberado', estadoObservado: 'Observado', estadosPendientes: ['', 'Pendiente', 'Parcial'] }, resumen: res(), filas }));
    if (o.action === 'liberar') { const f = filas.find(x => x.id === o.id), [a, m, d] = o.fecha.split('-'), cant = Number(f.v[5]);
      const e = o.cantObservada > 0 ? 'Observado' : o.cantLiberada >= cant ? 'Liberado' : 'Parcial';
      f.v.splice(7, 7, String(o.cantLiberada || ''), String(o.cantObservada || ''), e, `${d}/${m}/${a}`, o.hora, o.inspector, o.observacion); f.h = 'b' + ver++;
      return { ok: true, escrita: true, idOperacion: o.idOperacion, estado: e, message: 'Registrada (demostración).', filaApp: JSON.parse(JSON.stringify(f)) }; }
    if (o.action === 'subirEvidencias') { o.fotos.forEach(b => fotos.push({ id: 'f' + fotos.length, reg: o.id, tipo: o.tipo, b })); return { ok: true }; }
    if (o.action === 'evidencias') return { ok: true, items: fotos.map(x => ({ idRegistro: x.reg, tipo: x.tipo, fotos: [{ id: x.id, estado: 'DISPONIBLE' }] })) };
    if (o.action === 'fotoEvidencia') return { ok: true, b64: fotos.find(x => x.id === o.idFoto).b };
    return { ok: false, code: 'DEMO', message: 'No disponible en la demostración.' };
  };
})();
