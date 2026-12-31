/**
 * COMESA QC · Página web de EVIDENCIAS (v1.8.2) — proyecto Apps Script independiente del backend.
 * ------------------------------------------------------------------------------------------------
 * Acceso por ENLACE DE CAPACIDAD: la URL lleva un token aleatorio de 256 bits propio de un registro
 * (…/exec?t=<64 hex>). No se pide iniciar sesión ni se elige cuenta: el enlace es la autorización.
 *   · Sin el token exacto no se ve nada; cambiar la URL no lleva a otro registro (no hay acceso por ID).
 *   · Esta página no puede listar ni buscar evidencias: solo pide al backend las de SU token.
 *   · El token de Telegram nunca llega aquí: el backend descarga la foto y entrega la imagen.
 * Funciones públicas (las únicas que un navegador puede invocar con google.script.run): doGet, obtenerRegistro,
 * obtenerFoto y autorizar. Todas son de solo lectura y exigen el token, salvo autorizar (solo un «ping»).
 * CONFIG_EVID (URL del backend + clave de servicio derivada) se genera al desplegar: Configuracion.gs.
 */

var TOKEN_RE = /^[0-9a-f]{64}$/;

function doGet(e) {
  var t = String((e && e.parameter && e.parameter.t) || '');
  var tpl = HtmlService.createTemplateFromFile('Pagina');
  tpl.t = TOKEN_RE.test(t) ? t : '';
  var f = parseInt(String((e && e.parameter && e.parameter.f) || ''), 10);   // «📷 Foto 2» abre la 2.ª fotografía
  tpl.f = f >= 1 && f <= 200 ? f : 0;
  return tpl.evaluate()
    .setTitle('COMESA – EVIDENCIA FOTOGRÁFICA')   // v1.9.3: el tipo (liberación u observación) lo pone la página
    .addMetaTag('viewport', 'width=device-width, initial-scale=1');   // v1.8.3: HtmlService solo admite ciertas metaetiquetas
                                                                      // («referrer» lanza excepción); va dentro de Pagina.html
}

function llamarBackend_(cuerpo) {
  cuerpo.svc = CONFIG_EVID.svc;
  var resp;
  try {
    resp = UrlFetchApp.fetch(CONFIG_EVID.backendUrl, {
      method: 'post', contentType: 'application/json', payload: JSON.stringify(cuerpo), muteHttpExceptions: true, followRedirects: true
    });
  } catch (e) {
    return { ok: false, code: 'BACKEND_NO_DISPONIBLE', message: 'No se pudo conectar con el servidor de COMESA QC. Intente nuevamente.' };
  }
  try { return JSON.parse(resp.getContentText()); }
  catch (e2) { return { ok: false, code: 'BACKEND_NO_DISPONIBLE', message: 'El servidor respondió de forma inesperada (' + resp.getResponseCode() + ').' }; }
}

/** Datos del registro y lista de fotografías del enlace (sin imágenes). */
function obtenerRegistro(t) {
  t = String(t || '');
  if (!TOKEN_RE.test(t)) return { ok: false, code: 'ENLACE_NO_VALIDO', message: 'El enlace no es válido.' };
  return llamarBackend_({ action: 'webRegistro', t: t });
}

/** Una fotografía del registro del enlace (miniatura o grande), recuperada de Telegram por el backend. */
function obtenerFoto(t, idFoto, tam) {
  t = String(t || '');
  if (!TOKEN_RE.test(t)) return { ok: false, code: 'ENLACE_NO_VALIDO', message: 'El enlace no es válido.' };
  return llamarBackend_({ action: 'webFoto', t: t, idFoto: String(idFoto || '').slice(0, 64), tam: tam === 'mini' ? 'mini' : 'grande' });
}

/**
 * Ejecutar UNA vez desde el editor (cuenta propietaria) para conceder el permiso de conexión externa que usa la
 * página. Solo consulta el «ping» del backend; no devuelve nada.
 */
function autorizar() {
  UrlFetchApp.fetch(CONFIG_EVID.backendUrl + '?action=ping', { muteHttpExceptions: true });
}
