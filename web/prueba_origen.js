// Navegador real + página en otro origen → backend. Solo lectura. No imprime datos, dirección ni clave.
const http = require('http'), { chromium } = require('playwright-core');
(async () => {
  const s = http.createServer((q, r) => { r.setHeader('content-type', 'text/html'); r.end('<p>x</p>'); }).listen(8123);
  const b = await chromium.launch({ channel: 'chrome' }), p = await b.newPage();
  await p.goto('http://localhost:8123/');
  const r = await p.evaluate(async ([u, k]) => {
    const post = async o => { const t = performance.now(); const x = await fetch(u, { method: 'POST', body: JSON.stringify({ key: k, app: 'diagnostico', ...o }) }); const j = await x.json();
      return { ok: j.ok, code: j.code, version: j.version || j.backend, n: (j.filas || []).length, preliminar: !!j.preliminar, ms: Math.round(performance.now() - t) }; };
    try { return [await post({ action: 'ping' }), await post({ action: 'cambios', base: '', rapido: '1' }), await post({ action: 'ping', key: 'mala' })]; }
    catch (e) { return String(e).replace(u, '(url)'); }
  }, [process.env.BACKEND_URL.trim(), process.env.APP_KEY.trim()]);
  console.log('RESULTADO', JSON.stringify(r)); await b.close(); s.close();
  if (!Array.isArray(r) || !r[0].ok || !r[1].ok) process.exit(1);
})();
