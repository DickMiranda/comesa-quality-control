/**
 * COMESA QC PRUEBAS · medirLecturas()
 *
 * Mide, DENTRO de Apps Script real, cuánto cuesta cada forma de leer el Excel para la verificación periódica.
 * NO es producción y NO se despliega en el proyecto de producción (el workflow de producción solo copia Code.gs).
 *
 * SEGURIDAD
 *  - El manifiesto usa SOLO el permiso spreadsheets.readonly: este proyecto no puede escribir en ningún Excel.
 *  - Solo abre la copia de prueba por su ID. Se niega a ejecutarse si el ID es el del Excel original o si el
 *    nombre del archivo no empieza por «PRUEBA».
 *  - No crea disparadores (no consume la cuota diaria de activadores de la cuenta).
 *  - No escribe nada: ni celdas, ni hojas, ni propiedades de otro proyecto. Solo guarda sus propios resultados
 *    en las propiedades de ESTE proyecto de pruebas (clave MED).
 *
 * USO (en el editor de Apps Script del proyecto de pruebas):
 *  1. Ejecutar medirLecturas()  → autorizar el permiso de solo lectura la primera vez. Dura ≈ 4–5 min (límite 6).
 *  2. Ejecutar de nuevo (varias veces, en distintos momentos) para acumular rondas.
 *  3. Ejecutar resumenLecturas() → copiar la línea «RESULTADO_JSON» y las tablas del registro de ejecución.
 *  reiniciarLecturas() borra los resultados acumulados.
 */

var COPIA_ID = '1k7WU2mX62Zs2OonfcZNHzhtA4T1DMMWqqCd7v0MRLoc';          // PRUEBA QC (copia)
var PRODUCCION_ID = '1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0';      // Excel original: PROHIBIDO
var HOJA = '2026';
var CLAVE = [0, 2, 3, 4, 5, 6, 9];                                        // A,C,D,E,F,G,J = KEY_FIELDS
var CLAVE_NOMBRES = ['FECHA', 'SOLICITADO POR', 'OT', 'ITEM', 'CODIGO', 'DESCRIPCION', 'CANT'];
var AMPLIADO = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 21];            // A–M y V: todos los campos que vigila el aviso «MODIFICADA»
var PRESUPUESTO_S = 330;                                                   // margen sobre el límite de 6 min

/* ---------------- utilidades (copia fiel de las de producción) ---------------- */
function md5_(s) {
  var bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.MD5, s, Utilities.Charset.UTF_8);
  return bytes.map(function (b) { var h = (b & 0xff).toString(16); return h.length === 1 ? '0' + h : h; }).join('');
}
function hashBloque_(filas2d, c0, c1) { return md5_(filas2d.map(function (r) { return r.slice(c0, c1 + 1).join('\u0001'); }).join('\u0002')); }
function letra_(i) { return String.fromCharCode(65 + i); }
function norm_(s) { return String(s == null ? '' : s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^A-Za-z0-9 ]/g, ' ').replace(/\s+/g, ' ').trim().toUpperCase(); }
function ahora_() { return Date.now(); }

function abrir_() {
  if (COPIA_ID === PRODUCCION_ID) throw new Error('BLOQUEADO: el ID configurado es el del Excel ORIGINAL.');
  var t = ahora_();
  var ss = SpreadsheetApp.openById(COPIA_ID);
  var nombre = ss.getName();
  if (ss.getId() === PRODUCCION_ID || ss.getId() !== COPIA_ID) throw new Error('BLOQUEADO: el archivo abierto no es la copia de prueba configurada.');
  if (nombre.indexOf('PRUEBA') !== 0) throw new Error('BLOQUEADO: el archivo no es la copia de prueba («' + nombre + '»).');
  var sh = ss.getSheetByName(HOJA);
  if (!sh) throw new Error('No existe la hoja ' + HOJA);
  return { ss: ss, sh: sh, nombre: nombre, ms: ahora_() - t };
}

/* ---------------- experimentos: cada uno devuelve {leer, hash, celdas, firma, cols?} ---------------- */
function expA_actual_(sh, n) {                       // lo que hace hoy detectarCambios_ (verificación): A–J, getDisplayValues, md5 del bloque
  var t0 = ahora_();
  var v = sh.getRange(2, 1, n, 10).getDisplayValues();
  var t1 = ahora_();
  var h = hashBloque_(v, 0, 9);
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * 10, firma: h, datos: v };
}
function expB_columnas_(sh, n) {                      // 7 columnas necesarias, una llamada por columna
  var t0 = ahora_(), cols = CLAVE.map(function (c) { return sh.getRange(2, c + 1, n, 1).getDisplayValues(); });
  var t1 = ahora_();
  var h = md5_(cols.map(function (col) { return md5_(col.map(function (r) { return r[0]; }).join('\u0001')); }).join('|'));
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * CLAVE.length, firma: h };
}
function expC_getValues_(sh, n) {                    // A–J con getValues (sin formato) y normalización a texto
  var t0 = ahora_();
  var v = sh.getRange(2, 1, n, 10).getValues();
  var t1 = ahora_();
  var t = v.map(function (r) { return r.map(function (x) { return x instanceof Date ? String(x.getTime()) : String(x); }); });
  var h = hashBloque_(t, 0, 9);
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * 10, firma: h, datos: t };
}
function expC2_getValuesColumnas_(sh, n) {           // 7 columnas necesarias con getValues, una llamada por columna
  var t0 = ahora_(), cols = CLAVE.map(function (c) { return sh.getRange(2, c + 1, n, 1).getValues(); });
  var t1 = ahora_();
  var h = md5_(cols.map(function (col) { return md5_(col.map(function (r) { return r[0] instanceof Date ? String(r[0].getTime()) : String(r[0]); }).join('\u0001')); }).join('|'));
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * CLAVE.length, firma: h };
}
function rangosCol_(cols, n) { return cols.map(function (c) { return "'" + HOJA + "'!" + letra_(c) + '2:' + letra_(c) + (n + 1); }); }
function batchGet_(cols, n, render) {
  return Sheets.Spreadsheets.Values.batchGet(COPIA_ID, { ranges: rangosCol_(cols, n), majorDimension: 'COLUMNS', valueRenderOption: render });
}
function hashColumnasApi_(resp, n) {
  var partes = resp.valueRanges.map(function (vr) { var col = (vr.values && vr.values[0]) || []; return md5_(col.join('\u0001')); });
  return md5_(partes.join('|'));
}
function expD_lote_(sh, n) {                         // 1 sola llamada, 7 columnas, valores formateados (= lo que muestra la hoja)
  var t0 = ahora_();
  var r = batchGet_(CLAVE, n, 'FORMATTED_VALUE');
  var t1 = ahora_();
  var h = hashColumnasApi_(r, n);
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * CLAVE.length, firma: h, resp: r };
}
function expD2_loteSinFormato_(sh, n) {              // 1 sola llamada, 7 columnas, UNFORMATTED_VALUE
  var t0 = ahora_();
  var r = batchGet_(CLAVE, n, 'UNFORMATTED_VALUE');
  var t1 = ahora_();
  var h = hashColumnasApi_(r, n);
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * CLAVE.length, firma: h };
}
function expE_loteAmpliado_(sh, n) {                 // 1 sola llamada, 14 columnas (cobertura de todos los campos PCP vigilados)
  var t0 = ahora_();
  var r = batchGet_(AMPLIADO, n, 'FORMATTED_VALUE');
  var t1 = ahora_();
  var h = hashColumnasApi_(r, n);
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * AMPLIADO.length, firma: h };
}
function expF_continuoAmpliado_(sh, n) {             // A–V contiguo con SpreadsheetApp (22 columnas) para cubrir los mismos campos
  var t0 = ahora_();
  var v = sh.getRange(2, 1, n, 22).getDisplayValues();
  var t1 = ahora_();
  var h = md5_(AMPLIADO.map(function (c) { return md5_(v.map(function (r) { return r[c]; }).join('\u0001')); }).join('|'));
  return { leer: t1 - t0, hash: ahora_() - t1, celdas: n * 22, firma: h };
}
function expH_rapida_(sh, n) {                       // la revisión rápida actual: tamaño + encabezado + cola de 60 filas A–J
  var t0 = ahora_();
  var lr = sh.getLastRow(), lc = sh.getLastColumn();
  var cab = md5_(sh.getRange(1, 1, 1, lc).getDisplayValues()[0].join('\u0001'));
  var desde = Math.max(2, lr - 60 + 1);
  var cola = sh.getRange(desde, 1, lr - desde + 1, 10).getDisplayValues();
  var h = hashBloque_(cola, 0, 9);
  return { leer: ahora_() - t0, hash: 0, celdas: 60 * 10 + lc, firma: cab + h };
}
function expI_apertura_() {                          // openById + getSheetByName: costo fijo de cada ejecución del disparador
  var t0 = ahora_();
  var ss = SpreadsheetApp.openById(COPIA_ID);
  var sh = ss.getSheetByName(HOJA);
  sh.getLastRow(); sh.getLastColumn();
  return { leer: ahora_() - t0, hash: 0, celdas: 0, firma: '' };
}
function expEsc_(sh, n, filas) {                     // escala: A–J con getDisplayValues y n filas variable
  var t0 = ahora_();
  sh.getRange(2, 1, Math.min(filas, n), 10).getDisplayValues();
  return { leer: ahora_() - t0, hash: 0, celdas: Math.min(filas, n) * 10, firma: '' };
}

/* ---------------- equivalencia: ¿detectan lo mismo? (se calcula una sola vez, al inicio de la primera ejecución) ---------------- */
function equivalencia_(sh, n) {
  var a = expA_actual_(sh, n).datos;
  var c = expC_getValues_(sh, n).datos;
  var d = expD_lote_(sh, n).resp;
  var out = { filas: n, apiFormateado_vs_pantalla: {}, getValues_vs_pantalla: {} };
  CLAVE.forEach(function (col, k) {
    var apiCol = (d.valueRanges[k].values && d.valueRanges[k].values[0]) || [];
    var difApi = 0, difVal = 0, ejemplos = [];
    for (var i = 0; i < n; i++) {
      var pant = a[i][col], api = apiCol[i] == null ? '' : String(apiCol[i]), val = c[i][col];
      if (pant !== api) { difApi++; if (ejemplos.length < 3) ejemplos.push([i + 2, pant, api]); }
      if (pant !== val) difVal++;
    }
    out.apiFormateado_vs_pantalla[CLAVE_NOMBRES[k]] = difApi + (ejemplos.length ? ' ej:' + JSON.stringify(ejemplos) : '');
    out.getValues_vs_pantalla[CLAVE_NOMBRES[k]] = difVal;
  });
  return out;
}

/* ---------------- ejecución ---------------- */
function medirLecturas(rondas) {
  rondas = rondas || 5;
  var T0 = ahora_();
  var ap = abrir_(), sh = ap.sh;
  var lr = sh.getLastRow(), lc = sh.getLastColumn(), n = lr - 1;
  var cab = sh.getRange(1, 1, 1, lc).getDisplayValues()[0].map(norm_);
  CLAVE.forEach(function (c, k) {                    // las columnas deben ser las que usa producción
    if (cab[c].indexOf(CLAVE_NOMBRES[k]) !== 0) throw new Error('Encabezado inesperado en ' + letra_(c) + ': «' + cab[c] + '» (se esperaba ' + CLAVE_NOMBRES[k] + ')');
  });
  Logger.log('Archivo: ' + ap.nombre + ' | hoja ' + HOJA + ' | filas de datos: ' + n + ' | columnas: ' + lc + ' | apertura inicial: ' + ap.ms + ' ms');
  var props = PropertiesService.getScriptProperties();
  var med = JSON.parse(props.getProperty('MED') || '{"n":0,"filas":0,"exp":{}}');
  med.filas = n; med.columnas = lc;
  var pruebas = [
    ['I_apertura', function () { return expI_apertura_(); }],
    ['H_rapida_actual', function () { return expH_rapida_(sh, n); }],
    ['A_actual_A-J_display', function () { return expA_actual_(sh, n); }],
    ['B_7col_display_7llamadas', function () { return expB_columnas_(sh, n); }],
    ['C_A-J_getValues', function () { return expC_getValues_(sh, n); }],
    ['C2_7col_getValues_7llamadas', function () { return expC2_getValuesColumnas_(sh, n); }],
    ['D_lote_7col_formateado_1llamada', function () { return expD_lote_(sh, n); }],
    ['D2_lote_7col_sinformato_1llamada', function () { return expD2_loteSinFormato_(sh, n); }],
    ['E_lote_14col_formateado_1llamada', function () { return expE_loteAmpliado_(sh, n); }],
    ['F_continuo_A-V_display', function () { return expF_continuoAmpliado_(sh, n); }],
    ['S_escala_100filas', function () { return expEsc_(sh, n, 100); }],
    ['S_escala_500filas', function () { return expEsc_(sh, n, 500); }],
    ['S_escala_1500filas', function () { return expEsc_(sh, n, 1500); }]
  ];
  if (!med.equiv) { try { med.equiv = equivalencia_(sh, n); } catch (e) { med.equiv = { error: String(e) }; } }   // una sola vez, al inicio
  var hechas = 0;
  for (var r = 0; r < rondas; r++) {
    if ((ahora_() - T0) / 1000 > PRESUPUESTO_S * 0.55 && r > 0) break;      // no empezar una ronda que no cabe
    var orden = pruebas.slice();
    for (var i = orden.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var tmp = orden[i]; orden[i] = orden[j]; orden[j] = tmp; }
    var firmas = {}, completa = true;
    for (var k = 0; k < orden.length; k++) {
      if ((ahora_() - T0) / 1000 > PRESUPUESTO_S) { completa = false; break; }
      var nombre = orden[k][0], res = orden[k][1]();
      var e = med.exp[nombre] = med.exp[nombre] || { leer: [], hash: [], celdas: res.celdas };
      e.leer.push(res.leer); e.hash.push(res.hash); e.celdas = res.celdas;
      if (res.firma) firmas[nombre] = res.firma;
    }
    if (completa) hechas++;
    if (!completa) break;
  }
  med.n += hechas;
  med.ultima = Utilities.formatDate(new Date(), 'America/Lima', 'yyyy-MM-dd HH:mm:ss');
  props.setProperty('MED', JSON.stringify(med));
  Logger.log('Rondas completas en esta ejecución: ' + hechas + ' | acumuladas: ' + med.n + ' | duración: ' + Math.round((ahora_() - T0) / 1000) + ' s');
  resumenLecturas();
}

function resumenLecturas() {
  var med = JSON.parse(PropertiesService.getScriptProperties().getProperty('MED') || 'null');
  if (!med) { Logger.log('Sin resultados. Ejecuta medirLecturas().'); return; }
  var pct = function (a, p) { var s = a.slice().sort(function (x, y) { return x - y; }); return s[Math.min(s.length - 1, Math.floor(p * s.length))]; };
  var lineas = ['', 'Filas de datos: ' + med.filas + ' | columnas: ' + med.columnas + ' | rondas acumuladas: ' + med.n + ' | última: ' + med.ultima,
    'EXPERIMENTO                                 n   celdas   leer(ms) mín/med/máx        hash(ms) med   total med (ms)'];
  var json = {};
  Object.keys(med.exp).sort().forEach(function (k) {
    var e = med.exp[k], L = e.leer, H = e.hash;
    var mL = pct(L, 0.5), mH = H.length ? pct(H, 0.5) : 0;
    json[k] = { n: L.length, celdas: e.celdas, leer_min: Math.min.apply(null, L), leer_med: mL, leer_max: Math.max.apply(null, L), leer_p90: pct(L, 0.9), hash_med: mH, total_med: mL + mH };
    lineas.push((k + '                                            ').slice(0, 42) + ('  ' + L.length).slice(-3) + ('       ' + e.celdas).slice(-9) + '   ' +
      Math.min.apply(null, L) + '/' + mL + '/' + Math.max.apply(null, L) + '          ' + mH + '          ' + (mL + mH));
  });
  if (med.equiv) { lineas.push('', 'EQUIVALENCIA (diferencias celda a celda frente a lo que muestra la hoja):', JSON.stringify(med.equiv)); }
  lineas.push('', 'RESULTADO_JSON ' + JSON.stringify({ filas: med.filas, columnas: med.columnas, rondas: med.n, exp: json, equiv: med.equiv || null }));
  Logger.log(lineas.join('\n'));
}

function reiniciarLecturas() { PropertiesService.getScriptProperties().deleteProperty('MED'); Logger.log('Resultados acumulados borrados.'); }
