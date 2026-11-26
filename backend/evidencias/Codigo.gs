/**
 * COMESA QC · Página web de EVIDENCIAS (v1.8) — proyecto Apps Script independiente del backend.
 * ------------------------------------------------------------------------------------------------
 * Acceso: Web App «Cualquier usuario con cuenta de Google» que se ejecuta COMO EL USUARIO QUE ACCEDE.
 *   · Google exige iniciar sesión (la página nunca es pública) y entrega el correo verificado del usuario.
 *   · El backend autoriza el correo: dominios institucionales (CONFIG EVIDENCIAS_DOMINIOS, por defecto
 *     comesa.com.pe) y correos adicionales (CONFIG EVIDENCIAS_PERMITIDOS). Si no está autorizado, no ve nada.
 * Fotografías: se piden al backend, que las descarga de Telegram con el token del bot. Este proyecto NO tiene
 * el token: solo la URL del backend y una clave de servicio derivada (HMAC) que no permite escribir nada.
 * CONFIG_EVID se genera al desplegar (archivo Configuracion.gs, fuera del repositorio).
 */

function doGet(e) {
  var t = HtmlService.createTemplateFromFile('Pagina');
  t.r = String((e && e.parameter && e.parameter.r) || '').replace(/[^A-Za-z0-9_\-.:]/g, '').slice(0, 80);
  return t.evaluate()
    .setTitle('COMESA – EVIDENCIA DE OBSERVACIÓN')
    .addMetaTag('viewport', 'width=device-width, initial-scale=1');
}

function llamarBackend_(cuerpo) {
  var email = '';
  try { email = Session.getActiveUser().getEmail(); } catch (e) { email = ''; }
  cuerpo.svc = CONFIG_EVID.svc;
  cuerpo.email = email;
  var resp;
  try {
    resp = UrlFetchApp.fetch(CONFIG_EVID.backendUrl, {
      method: 'post', contentType: 'application/json', payload: JSON.stringify(cuerpo), muteHttpExceptions: true, followRedirects: true
    });
  } catch (e) {
    return { ok: false, code: 'BACKEND_NO_DISPONIBLE', message: 'No se pudo conectar con el servidor de COMESA QC. Intente nuevamente.' };
  }
  try {
    var j = JSON.parse(resp.getContentText());
    j.usuario = email;
    return j;
  } catch (e2) {
    return { ok: false, code: 'BACKEND_NO_DISPONIBLE', message: 'El servidor respondió de forma inesperada (' + resp.getResponseCode() + ').', usuario: email };
  }
}

/** Datos del registro y lista de fotografías (sin imágenes). */
function obtenerRegistro(r) {
  return llamarBackend_({ action: 'webRegistro', r: String(r || '') });
}

/** Una fotografía (miniatura o tamaño completo) en base64, recuperada de Telegram por el backend. */
function obtenerFoto(r, idFoto, tam) {
  return llamarBackend_({ action: 'webFoto', r: String(r || ''), idFoto: String(idFoto || ''), tam: tam === 'mini' ? 'mini' : 'grande' });
}
