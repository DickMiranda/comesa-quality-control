/**
 * COMESA QC · Prueba técnica de envío a Telegram (v1.8, rama v1.8-telegram)
 * ---------------------------------------------------------------------------
 * USAR SOLO EN UN PROYECTO DE APPS SCRIPT INDEPENDIENTE (no en el backend de
 * producción). No lee ni escribe el Excel PCP ni la base auxiliar.
 *
 * Propiedades del script requeridas (Configuración del proyecto → Propiedades):
 *   TELEGRAM_BOT_TOKEN      → token de @COMESA_Liberaciones_Bot (secreto)
 *   TG_CHAT_LIBERACIONES    → -1003286835867   (Calidad Comesa 2026)
 *   TG_CHAT_OBSERVACIONES   → -5411486368      (EVIDENCIAS DE OBSERVACIONES – COMESA)
 *
 * Ejecutar: pruebaTelegramCompleta()  → revisar "Registro de ejecución".
 * El token NUNCA se escribe en el registro ni en el resultado.
 */

var TG_MAX_INTENTOS = 3;          // intentos por llamada (429 / 5xx / red)
var TG_ESPERA_BASE_MS = 1500;     // retroceso exponencial: 1.5 s, 3 s, 6 s
var TG_PREFIJO_PRUEBA = '[PRUEBA TÉCNICA – NO VÁLIDA] ';

/* ============================ Configuración ============================ */

function tgConfig_() {
  var p = PropertiesService.getScriptProperties();
  var cfg = {
    token: p.getProperty('TELEGRAM_BOT_TOKEN'),
    chatLiberaciones: p.getProperty('TG_CHAT_LIBERACIONES'),
    chatObservaciones: p.getProperty('TG_CHAT_OBSERVACIONES')
  };
  var faltan = [];
  if (!cfg.token) faltan.push('TELEGRAM_BOT_TOKEN');
  if (!cfg.chatLiberaciones) faltan.push('TG_CHAT_LIBERACIONES');
  if (!cfg.chatObservaciones) faltan.push('TG_CHAT_OBSERVACIONES');
  if (faltan.length) throw new Error('Faltan propiedades del script: ' + faltan.join(', '));
  if (cfg.chatLiberaciones === cfg.chatObservaciones) {
    throw new Error('TG_CHAT_LIBERACIONES y TG_CHAT_OBSERVACIONES no pueden ser el mismo chat.');
  }
  return cfg;
}

/** Oculta el token en cualquier texto antes de registrarlo. */
function tgSanear_(texto, token) {
  var s = String(texto == null ? '' : texto);
  return token ? s.split(token).join('<TOKEN>') : s;
}

/* ===================== Llamada con reintentos controlados ===================== */

/**
 * Llama a un método de la Bot API.
 * - 429: respeta parameters.retry_after.
 * - 5xx / error de red: retroceso exponencial.
 * - 4xx (salvo 429): no reintenta (error de datos o permisos).
 * - 400 con migrate_to_chat_id: informa el nuevo chat_id (grupo convertido en supergrupo).
 */
function tgLlamar_(cfg, metodo, payload) {
  var url = 'https://api.telegram.org/bot' + cfg.token + '/' + metodo;
  var ultimo = null;
  for (var intento = 1; intento <= TG_MAX_INTENTOS; intento++) {
    var resp, codigo, cuerpo;
    try {
      resp = UrlFetchApp.fetch(url, { method: 'post', payload: payload, muteHttpExceptions: true });
      codigo = resp.getResponseCode();
      cuerpo = JSON.parse(resp.getContentText() || '{}');
    } catch (e) {
      ultimo = { ok: false, error_code: 0, description: 'Error de red: ' + tgSanear_(e.message, cfg.token) };
      if (intento < TG_MAX_INTENTOS) { Utilities.sleep(TG_ESPERA_BASE_MS * Math.pow(2, intento - 1)); continue; }
      break;
    }
    if (cuerpo.ok) { cuerpo.intentos = intento; return cuerpo; }

    ultimo = {
      ok: false,
      error_code: cuerpo.error_code || codigo,
      description: tgSanear_(cuerpo.description, cfg.token),
      parameters: cuerpo.parameters || null,
      intentos: intento
    };
    if (cuerpo.parameters && cuerpo.parameters.migrate_to_chat_id) {
      ultimo.description += ' · El grupo fue convertido en supergrupo; nuevo chat_id: ' +
        cuerpo.parameters.migrate_to_chat_id;
      break;
    }
    var reintentable = (codigo === 429) || (codigo >= 500);
    if (!reintentable || intento === TG_MAX_INTENTOS) break;
    var esperaMs = (cuerpo.parameters && cuerpo.parameters.retry_after)
      ? cuerpo.parameters.retry_after * 1000 + 250
      : TG_ESPERA_BASE_MS * Math.pow(2, intento - 1);
    Utilities.sleep(Math.min(esperaMs, 30000));
  }
  return ultimo;
}

/* ======================= Prevención de duplicados ======================= */

/**
 * Envía una sola vez por clave (ID de operación + destino).
 * La marca se guarda en Script Properties antes de devolver el resultado;
 * una segunda llamada con la misma clave devuelve el envío previo sin reenviar.
 * LockService evita dos envíos simultáneos de la misma operación.
 */
function tgEnviarUnaVez_(cfg, clave, funcionEnvio) {
  var p = PropertiesService.getScriptProperties();
  var k = 'TG_ENVIADO_' + clave;
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    var previo = p.getProperty(k);
    if (previo) return { duplicadoEvitado: true, previo: JSON.parse(previo) };
    var r = funcionEnvio();
    if (r && r.ok) {
      var marca = { fecha: new Date().toISOString(), message_ids: tgMessageIds_(r) };
      p.setProperty(k, JSON.stringify(marca));
    }
    return r;
  } finally {
    lock.releaseLock();
  }
}

function tgMessageIds_(r) {
  if (!r || !r.result) return [];
  var arr = Array.isArray(r.result) ? r.result : [r.result];
  return arr.map(function (m) { return m.message_id; });
}

/* ============================ Utilidades ============================ */

/** Imagen JPEG/PNG de prueba generada en el propio Apps Script (sin servicios externos). */
function tgImagenPrueba_(titulo, n) {
  var datos = Charts.newDataTable()
    .addColumn(Charts.ColumnType.STRING, 'Item')
    .addColumn(Charts.ColumnType.NUMBER, 'Valor')
    .addRow(['Foto ' + n, n])
    .build();
  var grafico = Charts.newColumnChart()
    .setDataTable(datos)
    .setTitle(titulo + ' · foto ' + n + ' · ' +
      Utilities.formatDate(new Date(), 'America/Lima', 'dd/MM/yyyy HH:mm:ss'))
    .setDimensions(800, 600)
    .build();
  return grafico.getAs('image/png').setName('prueba_' + n + '.png');
}

/** Enlace a un mensaje: solo existe para supergrupos/canales (-100…). */
function tgEnlaceMensaje_(chatId, messageId) {
  var s = String(chatId);
  if (s.indexOf('-100') !== 0) return null;
  return 'https://t.me/c/' + s.substring(4) + '/' + messageId;
}

function tgMayorFoto_(mensaje) {
  var fotos = (mensaje && mensaje.photo) || [];
  return fotos.length ? fotos[fotos.length - 1] : null;
}

/* ====================== Prueba por grupo ====================== */

function tgProbarGrupo_(cfg, nombre, chatId, textoMensaje, leyendaFoto, idOp) {
  var res = { grupo: nombre, chat_id: chatId, pasos: [] };
  function paso(nombrePaso, r, extra) {
    var fila = { paso: nombrePaso, ok: !!(r && (r.ok || r.duplicadoEvitado)) };
    if (r && r.intentos) fila.intentos = r.intentos;
    if (r && !r.ok && !r.duplicadoEvitado) fila.error = r.error_code + ' ' + r.description;
    if (extra) for (var c in extra) fila[c] = extra[c];
    res.pasos.push(fila);
    return r;
  }

  // 1) getChat: tipo de chat y permisos
  var chat = tgLlamar_(cfg, 'getChat', { chat_id: chatId });
  paso('getChat', chat, chat.ok ? { tipo: chat.result.type, titulo: chat.result.title } : null);
  if (!chat.ok) return res;
  res.tipo = chat.result.type;

  // 2) sendMessage
  var m = tgLlamar_(cfg, 'sendMessage', { chat_id: chatId, text: TG_PREFIJO_PRUEBA + textoMensaje });
  paso('sendMessage', m, m.ok ? { message_id: m.result.message_id,
    enlace: tgEnlaceMensaje_(chatId, m.result.message_id) || 'no disponible (grupo básico)' } : null);

  // 3) sendPhoto (1 foto)
  var f = tgLlamar_(cfg, 'sendPhoto', {
    chat_id: chatId,
    photo: tgImagenPrueba_(nombre, 1),
    caption: TG_PREFIJO_PRUEBA + leyendaFoto
  });
  var foto = f.ok ? tgMayorFoto_(f.result) : null;
  paso('sendPhoto', f, f.ok ? { message_id: f.result.message_id,
    file_id: foto ? foto.file_id.substring(0, 16) + '…' : null,
    tamano_bytes: foto ? foto.file_size : null } : null);

  // 4) sendMediaGroup (3 fotos, leyenda en la primera)
  var media = [], adjuntos = {};
  for (var i = 1; i <= 3; i++) {
    adjuntos['f' + i] = tgImagenPrueba_(nombre, i + 1);
    var item = { type: 'photo', media: 'attach://f' + i };
    if (i === 1) item.caption = TG_PREFIJO_PRUEBA + leyendaFoto + ' (álbum de 3)';
    media.push(item);
  }
  var cargaAlbum = { chat_id: chatId, media: JSON.stringify(media) };
  for (var a in adjuntos) cargaAlbum[a] = adjuntos[a];
  var album = tgEnviarUnaVez_(cfg, idOp + '_' + String(chatId).replace('-', 'm'), function () {
    return tgLlamar_(cfg, 'sendMediaGroup', cargaAlbum);
  });
  paso('sendMediaGroup', album, album.ok ? { message_ids: tgMessageIds_(album).join(', ') } : null);

  // 5) Prevención de duplicados: mismo ID de operación → no debe reenviar
  var repetido = tgEnviarUnaVez_(cfg, idOp + '_' + String(chatId).replace('-', 'm'), function () {
    return tgLlamar_(cfg, 'sendMediaGroup', cargaAlbum);
  });
  res.pasos.push({ paso: 'duplicado (mismo ID de operación)', ok: !!repetido.duplicadoEvitado,
    detalle: repetido.duplicadoEvitado ? 'reenvío bloqueado correctamente' : 'ERROR: se reenvió' });

  // 6) Recuperación de la foto con getFile (sin registrar la URL, que contiene el token)
  if (foto) {
    var gf = tgLlamar_(cfg, 'getFile', { file_id: foto.file_id });
    var recuperada = null;
    if (gf.ok) {
      try {
        var blob = UrlFetchApp.fetch('https://api.telegram.org/file/bot' + cfg.token + '/' +
          gf.result.file_path, { muteHttpExceptions: true }).getBlob();
        recuperada = { bytes: blob.getBytes().length, tipo: blob.getContentType() };
      } catch (e) {
        recuperada = { error: tgSanear_(e.message, cfg.token) };
      }
    }
    paso('getFile + descarga', gf, recuperada);
  }
  return res;
}

/* ============================ Punto de entrada ============================ */

function pruebaTelegramCompleta() {
  var cfg = tgConfig_();
  var idOp = 'PRUEBA-' + Utilities.getUuid().substring(0, 8);
  var salida = { fecha: new Date().toISOString(), id_operacion: idOp };

  var me = tgLlamar_(cfg, 'getMe', {});
  salida.bot = me.ok ? '@' + me.result.username : 'ERROR ' + me.error_code + ' ' + me.description;
  if (!me.ok) { Logger.log(JSON.stringify(salida, null, 2)); return salida; }

  // Flujo LIBERACIÓN → solo Calidad Comesa 2026
  salida.liberaciones = tgProbarGrupo_(cfg, 'Calidad Comesa 2026', cfg.chatLiberaciones,
    'COD 102-45 OT: 0199-2026 4 UND',
    'COD 102-45 OT: 0199-2026 4 UND', idOp + '_LIB');

  // Flujo OBSERVACIÓN → solo EVIDENCIAS DE OBSERVACIONES – COMESA
  var textoObs = 'OBSERVACIÓN DE CALIDAD\nCOD: 102-45\nOT: 0199-2026\nUBICACIÓN: PRUEBA';
  salida.observaciones = tgProbarGrupo_(cfg, 'EVIDENCIAS DE OBSERVACIONES – COMESA',
    cfg.chatObservaciones, textoObs, textoObs, idOp + '_OBS');

  Logger.log(tgSanear_(JSON.stringify(salida, null, 2), cfg.token));
  return salida;
}

/** Borra las marcas de duplicado creadas por las pruebas (no toca nada más). */
function limpiarMarcasPrueba() {
  var p = PropertiesService.getScriptProperties();
  var n = 0;
  Object.keys(p.getProperties()).forEach(function (k) {
    if (k.indexOf('TG_ENVIADO_PRUEBA-') === 0) { p.deleteProperty(k); n++; }
  });
  Logger.log('Marcas de prueba eliminadas: ' + n);
}
