/* COMESA QC · página web (iPhone y cualquier navegador). Mismo servidor y mismas reglas que la app de Android.
 * No contiene direcciones, claves ni datos: el código de acceso lo ingresa cada inspector y queda en su teléfono.
 * Las liberaciones se guardan ANTES de enviarse, con un identificador propio: si se corta la red o se cierra la página,
 * se reintentan al volver y el servidor nunca las registra dos veces. */
(() => {
'use strict';
const VERSION = 'web-2.1', BACKEND_MIN = [1, 9, 0], MAX_FOTOS = 5, LADO = 1600, OBJETIVO = 700 * 1024;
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
// Íconos Material (Google, licencia Apache 2.0): los mismos de la app de Android.
const ICONOS = {"star_border":"m22 9.24-7.19-.62L12 2 9.19 8.63 2 9.24l5.46 4.73L5.82 21 12 17.27 18.18 21l-1.63-7.03L22 9.24zM12 15.4l-3.76 2.27 1-4.28-3.32-2.88 4.38-.38L12 6.1l1.71 4.04 4.38.38-3.32 2.88 1 4.28L12 15.4z","star":"M12 17.27 18.18 21l-1.64-7.03L22 9.24l-7.19-.61L12 2 9.19 8.63 2 9.24l5.46 4.73L5.82 21z","done_all":"m18 7-1.41-1.41-6.34 6.34 1.41 1.41L18 7zm4.24-1.41L11.66 16.17 7.48 12l-1.41 1.41L11.66 19l12-12-1.42-1.41zM.41 13.41 6 19l1.41-1.41L1.83 12 .41 13.41z","verified_user":"M12 1 3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm-2 16-4-4 1.41-1.41L10 14.17l6.59-6.59L18 9l-8 8z","sync":"M12 4V1L8 5l4 4V6c3.31 0 6 2.69 6 6 0 1.01-.25 1.97-.7 2.8l1.46 1.46A7.93 7.93 0 0 0 20 12c0-4.42-3.58-8-8-8zm0 14c-3.31 0-6-2.69-6-6 0-1.01.25-1.97.7-2.8L5.24 7.74A7.93 7.93 0 0 0 4 12c0 4.42 3.58 8 8 8v3l4-4-4-4v3z","dashboard":"M3 13h8V3H3v10zm0 8h8v-6H3v6zm10 0h8V11h-8v10zm0-18v6h8V3h-8z","pending_actions":"M17 12c-2.76 0-5 2.24-5 5s2.24 5 5 5 5-2.24 5-5-2.24-5-5-5zm1.65 7.35L16.5 17.2V14h1v2.79l1.85 1.85-.7.71zM18 3h-3.18C14.4 1.84 13.3 1 12 1s-2.4.84-2.82 2H6c-1.1 0-2 .9-2 2v15c0 1.1.9 2 2 2h6.11a6.743 6.743 0 0 1-1.42-2H6V5h2v3h8V5h2v5.08c.71.1 1.38.31 2 .6V5c0-1.1-.9-2-2-2zm-6 2c-.55 0-1-.45-1-1s.45-1 1-1 1 .45 1 1-.45 1-1 1z","inventory_2":"M20 2H4c-1 0-2 .9-2 2v3.01c0 .72.43 1.34 1 1.69V20c0 1.1 1.1 2 2 2h14c.9 0 2-.9 2-2V8.7c.57-.35 1-.97 1-1.69V4c0-1.1-1-2-2-2zm-5 12H9v-2h6v2zm5-7H4V4h16v3z","fact_check":"M20 3H4c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h16c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zM10 17H5v-2h5v2zm0-4H5v-2h5v2zm0-4H5V7h5v2zm4.82 6L12 12.16l1.41-1.41 1.41 1.42L17.99 9l1.42 1.42L14.82 15z","insights":"M21 8c-1.45 0-2.26 1.44-1.93 2.51l-3.55 3.56c-.3-.09-.74-.09-1.04 0l-2.55-2.55C12.27 10.45 11.46 9 10 9c-1.45 0-2.27 1.44-1.93 2.52l-4.56 4.55C2.44 15.74 1 16.55 1 18c0 1.1.9 2 2 2 1.45 0 2.26-1.44 1.93-2.51l4.55-4.56c.3.09.74.09 1.04 0l2.55 2.55C12.73 16.55 13.54 18 15 18c1.45 0 2.27-1.44 1.93-2.52l3.56-3.55c1.07.33 2.51-.48 2.51-1.93 0-1.1-.9-2-2-2z m15 9 .94-2.07L18 6l-2.06-.93L15 3l-.92 2.07L12 6l2.08.93zM3.5 11 4 9l2-.5L4 8l-.5-2L3 8l-2 .5L3 9z","settings":"M19.14 12.94c.04-.3.06-.61.06-.94 0-.32-.02-.64-.07-.94l2.03-1.58a.49.49 0 0 0 .12-.61l-1.92-3.32a.488.488 0 0 0-.59-.22l-2.39.96c-.5-.38-1.03-.7-1.62-.94l-.36-2.54a.484.484 0 0 0-.48-.41h-3.84c-.24 0-.43.17-.47.41l-.36 2.54c-.59.24-1.13.57-1.62.94l-2.39-.96c-.22-.08-.47 0-.59.22L2.74 8.87c-.12.21-.08.47.12.61l2.03 1.58c-.05.3-.09.63-.09.94s.02.64.07.94l-2.03 1.58a.49.49 0 0 0-.12.61l1.92 3.32c.12.22.37.29.59.22l2.39-.96c.5.38 1.03.7 1.62.94l.36 2.54c.05.24.24.41.48.41h3.84c.24 0 .44-.17.47-.41l.36-2.54c.59-.24 1.13-.56 1.62-.94l2.39.96c.22.08.47 0 .59-.22l1.92-3.32c.12-.22.07-.47-.12-.61l-2.01-1.58zM12 15.6c-1.98 0-3.6-1.62-3.6-3.6s1.62-3.6 3.6-3.6 3.6 1.62 3.6 3.6-1.62 3.6-3.6 3.6z","chevron_right":"M10 6 8.59 7.41 13.17 12l-4.58 4.59L10 18l6-6z","arrow_back":"M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z","search":"M15.5 14h-.79l-.28-.27A6.471 6.471 0 0 0 16 9.5 6.5 6.5 0 1 0 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z","timer":"M9 1h6v2H9zm10.03 6.39 1.42-1.42c-.43-.51-.9-.99-1.41-1.41l-1.42 1.42A8.962 8.962 0 0 0 12 4a9 9 0 0 0-9 9c0 4.97 4.02 9 9 9a8.994 8.994 0 0 0 7.03-14.61zM13 14h-2V8h2v6z","local_fire_department":"m12 12.9-2.13 2.09c-.56.56-.87 1.29-.87 2.07C9 18.68 10.35 20 12 20s3-1.32 3-2.94c0-.78-.31-1.52-.87-2.07L12 12.9z m16 6-.44.55C14.38 8.02 12 7.19 12 5.3V2S4 6 4 13c0 2.92 1.56 5.47 3.89 6.86-.56-.79-.89-1.76-.89-2.8 0-1.32.52-2.56 1.47-3.5L12 10.1l3.53 3.47c.95.93 1.47 2.17 1.47 3.5 0 1.02-.31 1.96-.85 2.75 1.89-1.15 3.29-3.06 3.71-5.3.66-3.55-1.07-6.9-3.86-8.52z","precision_manufacturing":"m19.93 8.21-3.6 1.68L14 7.7V6.3l2.33-2.19 3.6 1.68c.38.18.82.01 1-.36.18-.38.01-.82-.36-1L16.65 2.6a.993.993 0 0 0-1.13.2l-1.74 1.6A.975.975 0 0 0 13 4c-.55 0-1 .45-1 1v1H8.82C8.34 4.65 6.98 3.73 5.4 4.07c-1.16.25-2.15 1.25-2.36 2.43-.22 1.32.46 2.47 1.48 3.08L7.08 18H4v3h13v-3h-3.62L8.41 8.77c.17-.24.31-.49.41-.77H12v1c0 .55.45 1 1 1 .32 0 .6-.16.78-.4l1.74 1.6c.3.3.75.38 1.13.2l3.92-1.83c.38-.18.54-.62.36-1a.753.753 0 0 0-1-.36zM6 8c-.55 0-1-.45-1-1s.45-1 1-1 1 .45 1 1-.45 1-1 1z","help_outline":"M11 18h2v-2h-2v2zm1-16C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm0 18c-4.41 0-8-3.59-8-8s3.59-8 8-8 8 3.59 8 8-3.59 8-8 8zm0-14c-2.21 0-4 1.79-4 4h2c0-1.1.9-2 2-2s2 .9 2 2c0 2-3 1.75-3 5h2c0-2.25 3-2.5 3-5 0-2.21-1.79-4-4-4z","block":"M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zM4 12c0-4.42 3.58-8 8-8 1.85 0 3.55.63 4.9 1.69L5.69 16.9A7.902 7.902 0 0 1 4 12zm8 8c-1.85 0-3.55-.63-4.9-1.69L18.31 7.1A7.902 7.902 0 0 1 20 12c0 4.42-3.58 8-8 8z","today":"M19 3h-1V1h-2v2H8V1H6v2H5c-1.11 0-1.99.9-1.99 2L3 19a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zm0 16H5V8h14v11zM7 10h5v5H7z","notifications_active":"M7.58 4.08 6.15 2.65C3.75 4.48 2.17 7.3 2.03 10.5h2a8.445 8.445 0 0 1 3.55-6.42zm12.39 6.42h2c-.15-3.2-1.73-6.02-4.12-7.85l-1.42 1.43a8.495 8.495 0 0 1 3.54 6.42zM18 11c0-3.07-1.64-5.64-4.5-6.32V4c0-.83-.67-1.5-1.5-1.5s-1.5.67-1.5 1.5v.68C7.63 5.36 6 7.92 6 11v5l-2 2v1h16v-1l-2-2v-5zm-6 11c.14 0 .27-.01.4-.04.65-.14 1.18-.58 1.44-1.18.1-.24.15-.5.15-.78h-4c.01 1.1.9 2 2.01 2z","notifications_none":"M12 22c1.1 0 2-.9 2-2h-4c0 1.1.9 2 2 2zm6-6v-5c0-3.07-1.63-5.64-4.5-6.32V4c0-.83-.67-1.5-1.5-1.5s-1.5.67-1.5 1.5v.68C7.64 5.36 6 7.92 6 11v5l-2 2v1h16v-1l-2-2zm-2 1H8v-6c0-2.48 1.51-4.5 4-4.5s4 2.02 4 4.5v6z","report_problem":"M1 21h22L12 2 1 21zm12-3h-2v-2h2v2zm0-4h-2v-4h2v4z","verified":"m23 12-2.44-2.79.34-3.69-3.61-.82-1.89-3.2L12 2.96 8.6 1.5 6.71 4.69 3.1 5.5l.34 3.7L1 12l2.44 2.79-.34 3.7 3.61.82L8.6 22.5l3.4-1.47 3.4 1.46 1.89-3.19 3.61-.82-.34-3.69L23 12zm-12.91 4.72-3.8-3.81 1.48-1.48 2.32 2.33 5.85-5.87 1.48 1.48-7.33 7.35z","assignment":"M19 3h-4.18C14.4 1.84 13.3 1 12 1c-1.3 0-2.4.84-2.82 2H5c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zm-7 0c.55 0 1 .45 1 1s-.45 1-1 1-1-.45-1-1 .45-1 1-1zm2 14H7v-2h7v2zm3-4H7v-2h10v2zm0-4H7V7h10v2z","check_circle":"M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-2 15-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z","expand_less":"m12 8-6 6 1.41 1.41L12 10.83l4.59 4.58L18 14z","expand_more":"M16.59 8.59 12 13.17 7.41 8.59 6 10l6 6 6-6z","event":"M17 12h-5v5h5v-5zM16 1v2H8V1H6v2H5c-1.11 0-1.99.9-1.99 2L3 19a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2h-1V1h-2zm3 18H5V8h14v11z","history":"M13 3a9 9 0 0 0-9 9H1l3.89 3.89.07.14L9 12H6c0-3.87 3.13-7 7-7s7 3.13 7 7-3.13 7-7 7c-1.93 0-3.68-.79-4.94-2.06l-1.42 1.42A8.954 8.954 0 0 0 13 21a9 9 0 0 0 0-18zm-1 5v5l4.28 2.54.72-1.21-3.5-2.08V8H12z","photo_library":"M22 16V4c0-1.1-.9-2-2-2H8c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h12c1.1 0 2-.9 2-2zm-11-4 2.03 2.71L16 11l4 5H8l3-4zM2 6v14c0 1.1.9 2 2 2h14v-2H4V6H2z","badge":"M20 7h-5V4c0-1.1-.9-2-2-2h-2c-1.1 0-2 .9-2 2v3H4c-1.1 0-2 .9-2 2v11c0 1.1.9 2 2 2h16c1.1 0 2-.9 2-2V9c0-1.1-.9-2-2-2zM9 12c.83 0 1.5.67 1.5 1.5S9.83 15 9 15s-1.5-.67-1.5-1.5S8.17 12 9 12zm3 6H6v-.75c0-1 2-1.5 3-1.5s3 .5 3 1.5V18zm1-9h-2V4h2v5zm5 7.5h-4V15h4v1.5zm0-3h-4V12h4v1.5z","palette":"M12 2C6.49 2 2 6.49 2 12s4.49 10 10 10a2.5 2.5 0 0 0 2.5-2.5c0-.61-.23-1.2-.64-1.67a.528.528 0 0 1-.13-.33c0-.28.22-.5.5-.5H16c3.31 0 6-2.69 6-6 0-4.96-4.49-9-10-9zm5.5 11c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm-3-4c-.83 0-1.5-.67-1.5-1.5S13.67 6 14.5 6s1.5.67 1.5 1.5S15.33 9 14.5 9zM5 11.5c0-.83.67-1.5 1.5-1.5s1.5.67 1.5 1.5S7.33 13 6.5 13 5 12.33 5 11.5zm6-4c0 .83-.67 1.5-1.5 1.5S8 8.33 8 7.5 8.67 6 9.5 6s1.5.67 1.5 1.5z","ios_share":"m16 5-1.42 1.42-1.59-1.59V16h-1.98V4.83L9.42 6.42 8 5l4-4 4 4zm4 5v11c0 1.1-.9 2-2 2H6a2 2 0 0 1-2-2V10c0-1.11.89-2 2-2h3v2H6v11h12V10h-3V8h3a2 2 0 0 1 2 2z","logout":"m17 7-1.41 1.41L18.17 11H8v2h10.17l-2.58 2.58L17 17l5-5zM4 5h8V3H4c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h8v-2H4V5z","save":"M17 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V7l-4-4zm-5 16c-1.66 0-3-1.34-3-3s1.34-3 3-3 3 1.34 3 3-1.34 3-3 3zm3-10H5V5h10v4z","comment":"M21.99 4c0-1.1-.89-2-1.99-2H4c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h14l4 4-.01-18zM18 14H6v-2h12v2zm0-3H6V9h12v2zm0-3H6V6h12v2z","schedule":"M11.99 2C6.47 2 2 6.48 2 12s4.47 10 9.99 10C17.52 22 22 17.52 22 12S17.52 2 11.99 2zM12 20c-4.42 0-8-3.58-8-8s3.58-8 8-8 8 3.58 8 8-3.58 8-8 8z M12.5 7H11v6l5.25 3.15.75-1.23-4.5-2.67z","cloud_sync":"M21.5 14.98c-.02 0-.03 0-.05.01A3.49 3.49 0 0 0 18 12c-1.4 0-2.6.83-3.16 2.02A2.988 2.988 0 0 0 12 17c0 1.66 1.34 3 3 3l6.5-.02a2.5 2.5 0 0 0 0-5zM10 4.26v2.09C7.67 7.18 6 9.39 6 12c0 1.77.78 3.34 2 4.44V14h2v6H4v-2h2.73A7.942 7.942 0 0 1 4 12c0-3.73 2.55-6.85 6-7.74zM20 6h-2.73a7.98 7.98 0 0 1 2.66 5h-2.02c-.23-1.36-.93-2.55-1.91-3.44V10h-2V4h6v2z","cloud_off":"M19.35 10.04A7.49 7.49 0 0 0 12 4c-1.48 0-2.85.43-4.01 1.17l1.46 1.46a5.497 5.497 0 0 1 8.05 4.87v.5H19c1.66 0 3 1.34 3 3 0 1.13-.64 2.11-1.56 2.62l1.45 1.45C23.16 18.16 24 16.68 24 15c0-2.64-2.05-4.78-4.65-4.96zM3 5.27l2.75 2.74C2.56 8.15 0 10.77 0 14c0 3.31 2.69 6 6 6h11.73l2 2L21 20.73 4.27 4 3 5.27zM7.73 10l8 8H6c-2.21 0-4-1.79-4-4s1.79-4 4-4h1.73z","photo_camera":"M9 2 7.17 4H4c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h16c1.1 0 2-.9 2-2V6c0-1.1-.9-2-2-2h-3.17L15 2H9zm3 15c-2.76 0-5-2.24-5-5s2.24-5 5-5 5 2.24 5 5-2.24 5-5 5zM8.8 12.0a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0-6.4 0","close":"M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z","send":"M2.01 21 23 12 2.01 3 2 10l15 2-15 2z","percent":"M7.5 11C9.43 11 11 9.43 11 7.5S9.43 4 7.5 4 4 5.57 4 7.5 5.57 11 7.5 11zm0-5C8.33 6 9 6.67 9 7.5S8.33 9 7.5 9 6 8.33 6 7.5 6.67 6 7.5 6zM4.002 18.583 18.59 3.996l1.414 1.414L5.417 19.997zM16.5 13c-1.93 0-3.5 1.57-3.5 3.5s1.57 3.5 3.5 3.5 3.5-1.57 3.5-3.5-1.57-3.5-3.5-3.5zm0 5c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5z","edit_note":"M3 10h11v2H3v-2zm0-2h11V6H3v2zm0 8h7v-2H3v2zm15.01-3.13.71-.71a.996.996 0 0 1 1.41 0l.71.71c.39.39.39 1.02 0 1.41l-.71.71-2.12-2.12zm-.71.71-5.3 5.3V21h2.12l5.3-5.3-2.12-2.12z","info":"M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm1 15h-2v-6h2v6zm0-8h-2V7h2v2z","outbox":"M19 3H4.99c-1.11 0-1.98.9-1.98 2L3 19c0 1.1.88 2 1.99 2H19c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2zm0 12h-4c0 1.66-1.35 3-3 3s-3-1.34-3-3H4.99V5H19v10zM8 11h2v3h4v-3h2l-4-4-4 4z","install_mobile":"M17 18H7V6h7V1H7c-1.1 0-2 .9-2 2v18c0 1.1.9 2 2 2h10c1.1 0 2-.9 2-2v-5h-2v2z m18 14 5-5-1.41-1.41L19 10.17V3h-2v7.17l-2.59-2.58L13 9z"};
const icono = (n, t = 24, c) => { const N = 'http://www.w3.org/2000/svg', s = document.createElementNS(N, 'svg'), p = document.createElementNS(N, 'path');
  for (const [k, x] of Object.entries({ viewBox: '0 0 24 24', width: t, height: t, fill: 'currentColor', 'aria-hidden': 'true', class: 'ic ' + (c || '') })) s.setAttribute(k, x); p.setAttribute('d', ICONOS[n]); s.append(p); return s; };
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
const ICS = { F: 'local_fire_department', M: 'precision_manufacturing', S: 'help_outline', T: 'block' };
const NOM = { F: 'Fundición', M: 'Metalmecánica', S: 'Sin clasificar', T: 'Terceros y Almacén' };
const sector = p => { const n = norm(String(p || '').split(':')[0]); return CAT[n] || (n.startsWith('TERCEROS ') ? 'T' : 'S'); };

/* ---------- estado ---------- */
const E = { acc: null, insp: '', raw: null, cola: [], vista: 'inicio', area: '', q: '', qp: '', filtro: 'todas', periodo: 'mes', cerrados: new Set(), tema: '', seg: [], sync: 'inicial', ok: null, prelim: null, err: '', ins: '', aviso: '' };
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
const barraEstado = () => { const [c, t] = textoEstado(); return h('div', { class: 'estado ' + c, id: 'estado', role: 'status' }, icono(c === 'ok' ? 'check_circle' : c === 'mal' ? 'cloud_off' : 'cloud_sync', 17), h('span', {}, t)); };
const pintarEstado = () => { const e = document.getElementById('estado'); if (e) e.replaceWith(barraEstado()); const g = document.getElementById('recargar'); if (g) g.className = E.sync === 'act' ? 'gira' : ''; };

const DIAS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'], MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'setiembre', 'octubre', 'noviembre', 'diciembre'];
const enLima = t => new Date(t - 5 * 3600e3), miles = n => String(n).replace(/(?<=\d)(?=(\d{3})+$)/g, '\u00a0');
const seccion = t => h('h2', { class: 'sec' }, t);
const verDetalle = f => abrir(() => detalle(f.k));
const chipEstado = f => { const es = estadoDe(f), o = opDe(f); return h('span', { class: 'chip ' + (o ? 'pend' : es) }, icono(o ? 'cloud_sync' : { pend: 'pending_actions', lib: 'verified', obs: 'report_problem', otro: 'help_outline' }[es], 15), o ? (o.estado !== 'envio' ? 'A medias' : 'Enviando…') : v(f, 'ESTADO') || 'Pendiente'); };
const pendientes = () => E.raw.filas.filter(f => estadoDe(f) === 'pend' && !(opDe(f) && opDe(f).estado === 'envio')).map(f => [f, desde(f)]).sort((a, b) => (a[1] || Infinity) - (b[1] || Infinity));
const tono = t => t && Date.now() - t >= 86400000 ? 'r' : '';
const avisoEnvios = () => { const l = abiertas(); if (!l.length) return null; const mal = l.some(o => o.estado === 'parcial' || o.estado === 'rechazada' || o.fotoError);
  return h('button', { class: 'envios' + (mal ? ' mal' : ''), id: 'envios', onclick: verEnvios }, icono(mal ? 'report_problem' : 'cloud_sync', 20), h('span', {}, mal ? 'Un envío necesita su revisión' : l.length === 1 ? '1 envío en curso' : `${l.length} envíos en curso`), icono('chevron_right', 20)); };
const verEnvios = () => abrir(() => ({ t: 'Envíos', c: vistaEnvios() }));
const irLib = (filtro, area) => { E.filtro = filtro; E.area = area || ''; E.q = ''; E.vista = 'lib'; pintar(true); scrollTo(0, 0); };
/** Fila de solicitud con el estilo de Liberaciones. */
function carta(f) {
  const es = estadoDe(f);
  return h('button', { class: 'carta ' + (es === 'pend' ? tono(desde(f)) : es === 'lib' ? 'v' : es === 'obs' ? 'o' : 'n'), onclick: () => verDetalle(f) },
    h('div', { class: 't' }, icono(ICS[sector(v(f, 'PROCESO'))], 19, 'azul'), h('span', { class: 'g' }, `OT ${v(f, 'OT') || '—'} · `, h('span', { class: 'nb' }, `COD ${v(f, 'CODIGO') || '—'}`)), chipEstado(f)),
    h('div', { class: 'd' }, v(f, 'DESCRIPCION')),
    h('div', { class: 'datos' }, h('span', {}, icono('inventory_2', 15), 'Cant. ' + (v(f, 'CANT') || '—')), v(f, 'PROCESO') && h('span', {}, icono('settings', 15), v(f, 'PROCESO')), v(f, 'FECHA') && h('span', {}, icono('event', 15), v(f, 'FECHA')), v(f, 'LIB_POR') && h('span', {}, icono('badge', 15), v(f, 'LIB_POR'))));
}
/** Fila compacta con el recuadro de cantidad (Pendientes). */
const filaPend = ([f, t]) => h('button', { class: 'fila ' + tono(t), onclick: () => verDetalle(f) }, h('div', { class: 'g' }, h('div', { class: 'ot' }, h('small', {}, v(f, 'OT') || '—'), ' ', v(f, 'CODIGO') || '—'), h('div', { class: 'd' }, v(f, 'DESCRIPCION')), h('div', { class: 's' }, [v(f, 'UBICACION'), v(f, 'PROCESO'), v(f, 'SOLICITADO_POR'), `${v(f, 'FECHA')} ${v(f, 'HORA_SOL')}`.trim()].filter(Boolean).join(' · '))),
  opDe(f) ? chipEstado(f) : h('div', { class: 'cant' }, h('b', {}, v(f, 'CANT') || '—'), 'CANT'));
function vistaInicio() {
  const p = pendientes(), n = {}, d = enLima(Date.now()); p.forEach(([f]) => { const s = sector(v(f, 'PROCESO')); n[s] = (n[s] || 0) + 1; });
  const urg = p.filter(x => tono(x[1])).length, todas = E.raw.filas, cuenta = e => todas.filter(f => estadoDe(f) === e).length;
  const cifra = (ic, c, val, tx, ir) => h(ir ? 'button' : 'div', { class: 'cifra', onclick: ir || null }, icono(ic, 21, c), h('b', {}, miles(val)), h('span', {}, tx));
  const acceso = (ic, tx, val, ir) => h('button', { class: 'acceso', onclick: ir }, h('span', { class: 'cuadro' }, icono(ic, 21)), h('span', { class: 'g' }, tx), h('b', {}, miles(val)), icono('chevron_right', 22));
  const dia = DIAS[d.getUTCDay()], sec = {}; todas.forEach(f => { const s = sector(v(f, 'PROCESO')); sec[s] = (sec[s] || 0) + 1; });
  return [h('h2', { class: 'fecha' }, `${dia[0].toUpperCase()}${dia.slice(1)} ${d.getUTCDate()} de ${MESES[d.getUTCMonth()]}`), barraEstado(), avisoEnvios(),
    h('button', { class: 'heroe', onclick: () => { E.vista = 'pend'; E.area = ''; pintar(true); scrollTo(0, 0); } }, h('div', { class: 'h1' }, h('b', { class: p.length ? '' : 'cero' }, p.length), h('div', { class: 'g' }, h('strong', {}, p.length === 1 ? 'pendiente de liberación' : 'pendientes de liberación'), E.sync !== 'ok' && h('small', {}, 'por confirmar con el Excel')), icono('chevron_right', 28)),
      h('div', { class: 'pild' }, urg > 0 && h('span', { class: 'urg' }, icono('timer', 15), `${urg} con 24 h o más`), ['F', 'M', 'S', 'T'].filter(s => n[s]).map(s => h('span', {}, icono(ICS[s], 15), `${NOM[s]} ${n[s]}`)), !p.length && h('span', {}, icono('check_circle', 15), 'Sin piezas en espera'))),
    h('div', { class: 'tres' }, cifra('today', 'verde', (E.raw.resumen || {}).liberacionesHoy || 0, 'Liberadas hoy'), cifra('notifications_active', 'celeste', todas.filter(f => f.nuevo).length, 'Nuevas 24 h', () => irLib('nuevas')), cifra('report_problem', 'rojo', cuenta('obs'), 'Observadas', () => irLib('obs'))),
    p.length > 0 && [seccion('Las que más esperan'), p.slice(0, 3).map(([f, t]) => h('button', { class: 'carta ' + tono(t), onclick: () => verDetalle(f) }, h('div', { class: 't' }, h('div', { class: 'g' }, h('div', {}, `OT ${v(f, 'OT') || '—'} · `, h('span', { class: 'nb' }, `COD ${v(f, 'CODIGO') || '—'}`)), h('div', { class: 'd una' }, v(f, 'DESCRIPCION'))), h('span', { class: tono(t) ? 'txR' : 'txA' }, t ? duracion(Date.now() - t) : 'sin fecha'))))],
    seccion('Consultar'), E.seg.length > 0 && acceso('star', 'OT en seguimiento', todas.filter(f => E.seg.includes(v(f, 'OT'))).length, () => irLib('seg')), acceso('assignment', 'Todas las solicitudes', todas.length, () => irLib('todas')), acceso('verified', 'Liberadas', cuenta('lib'), () => irLib('lib')), ['F', 'M', 'S', 'T'].filter(s => sec[s]).map(s => acceso(ICS[s], s === 'M' ? 'Metalmecánica / Maestranza' : NOM[s], sec[s], () => irLib('todas', s)))];
}
const chipsArea = (n, total) => h('div', { class: 'chips' }, h('button', { class: E.area ? '' : 'on', onclick: () => { E.area = ''; pintar(true); } }, total == null ? 'Todas las áreas' : `Todas · ${total}`), ['F', 'M', 'S', 'T'].filter(s => n[s]).map(s => h('button', { class: E.area === s ? 'on' : '', onclick: () => { E.area = s; pintar(true); } }, icono(ICS[s], 16), total == null ? NOM[s] : `${NOM[s]} · ${n[s]}`)));
const buscador = (id, clave, tx, re) => h('div', { class: 'busca' }, icono('search', 22), h('input', { type: 'search', id, placeholder: tx, value: E[clave], 'aria-label': 'Buscar', oninput: e => { E[clave] = e.target.value; re(); } }));
const coincide = (f, q) => { const l = norm(q).split(' ').filter(Boolean); if (!l.length) return true; const t = norm(['OT', 'CODIGO', 'DESCRIPCION', 'CLIENTE', 'UBICACION', 'SOLICITADO_POR', 'LIB_POR'].map(c => v(f, c)).join(' ')); return l.every(x => t.includes(x)); };
function gruposPend() {
  const l = pendientes().filter(([f]) => (!E.area || sector(v(f, 'PROCESO')) === E.area) && coincide(f, E.qp)), hoy = Math.floor((Date.now() - 5 * 3600e3) / 86400000), g = new Map();
  l.forEach(x => { const k = x[1] ? Math.floor((x[1] - 5 * 3600e3) / 86400000) : null; if (!g.has(k)) g.set(k, []); g.get(k).push(x); });
  const edad = k => k == null ? null : hoy - k, cn = f => l.filter(f).length, H = 3600e3, ms = x => x[1] ? Date.now() - x[1] : 0, dd = x => x[1] ? hoy - Math.floor((x[1] - 5 * H) / 86400000) : null;
  const uno = (val, tx, c) => h('div', {}, h('b', { class: c }, val), tx); let antes = null;
  return [h('div', { class: 'resumen' }, h('strong', {}, `${l.length} ${l.length === 1 ? 'PENDIENTE' : 'PENDIENTES'}`), h('div', {}, uno(cn(x => dd(x) != null && dd(x) <= 0), 'Hoy', 'verde'), uno(cn(x => dd(x) === 1), 'Ayer', 'ambar'), uno(cn(x => dd(x) > 1), 'Anteriores', 'naranja'), uno(cn(x => ms(x) > 48 * H), '> 48 h', 'naranja'), uno(cn(x => ms(x) > 72 * H), '> 72 h', 'rojo'))),
    !l.length && h('div', { class: 'vacio' }, icono('check_circle', 46), h('div', {}, E.qp || E.area ? 'Ninguna pendiente coincide con el filtro.' : E.ok ? 'No hay solicitudes pendientes.' : 'Sin pendientes en los datos guardados. Falta confirmar con el servidor.')),
    [...g].sort((a, b) => (a[0] == null) - (b[0] == null) || a[0] - b[0]).map(([k, x]) => { const e = edad(k), t = e == null ? 'Sin fecha en el Excel' : e <= 0 ? 'Hoy' : e === 1 ? 'Ayer' : 'Días anteriores', d = k == null ? null : new Date(k * 86400000), cerrado = E.cerrados.has(k), enc = t !== antes; antes = t;
      return [enc && seccion(t), h('div', { class: 'grupo' }, h('button', { class: 'cab', 'aria-expanded': String(!cerrado), onclick: () => { cerrado ? E.cerrados.delete(k) : E.cerrados.add(k); pintar(true); } }, h('span', { class: 'bola' + (x.some(y => tono(y[1])) ? ' r' : '') }, x.length), h('span', { class: 'g' }, h('strong', {}, d ? `${DIAS[d.getUTCDay()].toUpperCase()} ${dos(d.getUTCDate())}/${dos(d.getUTCMonth() + 1)}/${d.getUTCFullYear()}` : 'SIN FECHA'), h('small', {}, `${x.length} pendiente${x.length > 1 ? 's' : ''}${x[0][1] ? ' · la más antigua: ' + duracion(Date.now() - x[0][1]) : ''}`)), icono(cerrado ? 'expand_more' : 'expand_less', 24)), !cerrado && x.map(filaPend))]; })];
}
function vistaPend() {
  const n = {}, l = pendientes(); l.forEach(([f]) => { const s = sector(v(f, 'PROCESO')); n[s] = (n[s] || 0) + 1; }); if (E.area && !n[E.area]) E.area = '';
  const caja = h('div', {}, gruposPend()), re = () => caja.replaceChildren(...gruposPend().flat(9).filter(Boolean));
  return [buscador('q', 'qp', 'Buscar OT, código, descripción, ubicación…', re), chipsArea(n, l.length), barraEstado(), avisoEnvios(), caja];
}
function listaLib() {
  const l = E.raw.filas.filter(f => (E.filtro === 'todas' || (E.filtro === 'nuevas' ? f.nuevo : E.filtro === 'seg' ? E.seg.includes(v(f, 'OT')) : estadoDe(f) === E.filtro)) && (!E.area || sector(v(f, 'PROCESO')) === E.area) && coincide(f, E.q)).reverse();
  return [h('div', { class: 'cuenta' }, h('strong', {}, `${miles(l.length)} resultados`), h('span', {}, l.length > 60 ? 'Las 60 más recientes' : 'Más recientes primero')), l.slice(0, 60).map(carta), !l.length && h('div', { class: 'vacio' }, 'Ninguna solicitud coincide.')];
}
function vistaLib() {
  const caja = h('div', {}, listaLib()), re = () => caja.replaceChildren(...listaLib().flat(9).filter(Boolean));
  return [buscador('q', 'q', 'Buscar OT, código, descripción, cliente…', re),
    h('div', { class: 'chips' }, [['todas', 'Todas', 'assignment', ''], ['pend', 'Pendiente', 'pending_actions', 'ambar'], ['lib', 'Liberado', 'verified', 'verde'], ['obs', 'Observado', 'report_problem', 'rojo'], ['nuevas', 'Nuevas 24 h', 'notifications_active', 'celeste'], ...(E.seg.length ? [['seg', 'En seguimiento', 'star', 'ambar']] : [])].map(([k, t, i, c]) => h('button', { class: E.filtro === k ? 'on' : '', onclick: () => { E.filtro = k; pintar(true); } }, icono(i, 16, c), t))),
    chipsArea({ F: 1, M: 1, S: 1, T: 1 }), caja];
}
/* Dashboard: mismas definiciones que el servidor (solicitudes con ID, período por fecha de solicitud), calculadas en el teléfono. */
function indicadores(periodo) {
  const l = lima(), dia = s => { const m = /^(\d{1,2})[/.\-](\d{1,2})(?:[/.\-](\d{2,4}))?$/.exec(s); if (!m) return ''; let a = Number(m[3] || E.raw.hoja.nombre); if (a < 100) a += 2000; return `${a}-${dos(m[2])}-${dos(m[1])}`; };
  const des = periodo === 'mes' ? l.f.slice(0, 8) + '01' : periodo === 'sem' ? lima(Date.now() - 6 * 86400000).f : '';
  const filas = E.raw.filas.filter(f => f.id && (!des || (x => x >= des && x <= l.f)(dia(v(f, 'FECHA'))))), n = { lib: 0, obs: 0, pend: 0, otro: 0 }, ins = {}, sec = {}, mes = {};
  filas.forEach(f => { const e = estadoDe(f), s = sector(v(f, 'PROCESO')), m = dia(v(f, 'FECHA')).slice(0, 7); n[e]++; sec[s] = (sec[s] || 0) + 1; if (m) mes[m] = (mes[m] || 0) + 1; const i = v(f, 'LIB_POR'); if (i && (e === 'lib' || e === 'obs')) ins[i] = (ins[i] || 0) + 1; });
  return { total: filas.length, ...n, ins, sec, mes, des, has: l.f };
}
function vistaDash() {
  const k = indicadores(E.periodo), pc = x => k.total ? (Math.round(x / k.total * 1000) / 10 + ' %').replace('.', ',') : '—', f = s => s.split('-').reverse().join('/');
  const barras = (o, nom) => { const l = Object.entries(o).sort(nom === 'mes' ? (a, b) => a[0] < b[0] ? -1 : 1 : (a, b) => b[1] - a[1]).slice(nom === 'mes' ? -12 : 0).slice(0, 12), M = Math.max(1, ...l.map(x => x[1])); return l.length ? l.map(([a, n]) => h('div', { class: 'barraH' }, h('span', {}, nom === 'mes' ? `${MESES[+a.slice(5) - 1].slice(0, 3)} ${a.slice(0, 4)}` : nom ? nom[a] : a), h('i', {}, h('u', { style: `width:${n / M * 100}%` })), h('b', {}, miles(n)))) : h('div', { class: 's' }, 'Sin datos en el período.'); };
  const kpi = (ic, c, val, tx) => h('div', { class: 'kpi ' + c }, h('span', { class: 'cuadro' }, icono(ic, 20)), h('b', {}, val), h('span', {}, tx));
  return [h('div', { class: 'chips' }, [['sem', 'Últimos 7 días'], ['mes', 'Este mes'], ['todo', 'Todo el registro']].map(([a, t]) => h('button', { class: E.periodo === a ? 'on' : '', onclick: () => { E.periodo = a; pintar(true); } }, t))), barraEstado(),
    h('div', { class: 'heroe quieto' }, h('strong', {}, 'CONTROL DE CALIDAD · RESUMEN'), h('small', {}, k.des ? `Del ${f(k.des)} al ${f(k.has)} · por fecha de solicitud` : 'Todas las solicitudes del Excel'), h('div', { class: 'trio' }, [[miles(k.total), 'Solicitudes'], [pc(k.lib), 'Liberación'], [miles(k.pend), 'En espera']].map(([a, b]) => h('div', {}, h('b', {}, a), b)))),
    h('div', { class: 'dosk' }, kpi('verified', 'verde', miles(k.lib), 'Liberadas'), kpi('report_problem', 'rojo', miles(k.obs), 'Observadas'), kpi('percent', 'verde', pc(k.lib), '% de liberación'), kpi('percent', 'rojo', pc(k.obs), '% de observación')),
    seccion('Por inspector'), h('div', { class: 'panel' }, barras(k.ins)), seccion('Por área'), h('div', { class: 'panel' }, barras(k.sec, NOM)), E.periodo === 'todo' && [seccion('Solicitudes por mes'), h('div', { class: 'panel' }, barras(k.mes, 'mes'))]];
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
  const l = E.raw ? E.raw.config.inspectores : [], ab = abiertas().length;
  const linea = (ic, t, s, x) => h(x && x.onclick ? 'button' : 'div', { class: 'linea', ...(x || {}) }, icono(ic, 25, 'azul'), h('span', { class: 'g' }, h('strong', {}, t), h('small', {}, s)), x && x.onclick && icono('chevron_right', 22));
  const grupo = (t, ...x) => h('div', { class: 'grupo aj' }, h('h2', { class: 'sec' }, t), x);
  return [grupo('Trabajo', linea('outbox', 'Envíos de este teléfono', ab ? `${ab} sin terminar` : 'Liberaciones y fotos registradas desde aquí', { id: 'ir-envios', onclick: verEnvios })),
    grupo('Preferencias', h('div', { class: 'linea' }, icono('badge', 25, 'azul'), h('span', { class: 'g' }, h('strong', {}, 'Inspector activo'), h('select', { 'aria-label': 'Inspector activo', onchange: e => { E.insp = e.target.value; guardar('insp', E.insp); } }, h('option', { value: '' }, 'Elegir…'), l.map(n => h('option', { value: n, selected: n === E.insp }, n))))),
      h('div', { class: 'linea' }, icono('palette', 25, 'azul'), h('span', { class: 'g' }, h('strong', {}, 'Tema'), h('select', { 'aria-label': 'Tema', id: 'tema', onchange: e => { E.tema = e.target.value; guardar('tema', E.tema); tema(); } }, [['', 'Automático (el del teléfono)'], ['claro', 'Claro'], ['oscuro', 'Oscuro']].map(([a, b]) => h('option', { value: a, selected: a === E.tema }, b)))))),
    grupo('Notificaciones', linea('notifications_none', 'Avisos de solicitudes nuevas', 'Todavía no disponibles en la web')),
    grupo('Acceso', !DEMO && linea('ios_share', 'Compartir enlace de acceso', 'Entra directo, sin código. Envíelo solo a esa persona: quien lo tenga puede registrar liberaciones.', { id: 'compartir', onclick: async () => { const u = location.origin + location.pathname + '#c=' + codigoDe(E.acc);
        try { if (navigator.share) await navigator.share({ title: 'COMESA QC', url: u }); else { await navigator.clipboard.writeText(u); brindis('Enlace copiado. Péguelo en el chat de su compañero.'); } } catch (e) { if (e.name !== 'AbortError') prompt('Copie el enlace:', u); } } }),
      linea('install_mobile', 'Agregar a la pantalla de inicio', 'En Safari: Compartir → «Agregar a inicio». Se abre como una app.'),
      linea('logout', 'Cerrar sesión en este teléfono', 'Quita el acceso y los datos guardados aquí', { onclick: async () => { if (abiertas().length) return brindis('Hay liberaciones o fotografías sin terminar de enviar. Ciérrelas antes de salir.'); if (!confirm('¿Quitar el acceso y los datos guardados en este teléfono?')) return; for (const k of ['acc', 'datos', 'cola']) await borrarK(k); location.replace(location.pathname); } })),
    h('div', { class: 'pie' }, `COMESA QUALITY CONTROL · web ${VERSION.slice(4)} · servidor ${(E.raw && (E.raw.backend || E.raw.version)) || '—'}`)];
}
function detalle(k) {
  const f = E.raw.filas.find(x => x.k === k); if (!f) return { t: 'Solicitud', c: [h('div', { class: 'vacio' }, 'Esta solicitud ya no está en el Excel.')] };
  const o = opDe(f), nombres = E.raw.columnas || [], cal = ['CANT_LIB', 'CANT_OBS', 'ESTADO', 'FECHA_LIB', 'HORA_LIB', 'LIB_POR', 'OBS', 'PESO_LIB'];
  const puede = E.raw.escrituraHabilitada && f.id && f.lista && !o, caja = h('div', { class: 'fotos' });
  const falta = !E.raw.escrituraHabilitada ? 'La escritura está bloqueada: el Excel cambió de columnas.' : !f.id || !f.lista ? 'Faltan datos de PCP en esta solicitud; todavía no se puede liberar.' : o ? (o.estado !== 'envio' ? 'La liberación quedó a medias. Ábrala en «Envíos» para completarla.' : 'Hay una liberación enviándose.') : '';
  const fx = c => { const x = String(f.v[c.indice] == null ? '' : f.v[c.indice]).trim(), q = cal.includes(c.campo); return h('div', { class: q ? 'cal' : '' }, h('dt', {}, q && icono('verified_user', 15, 'verde'), c.nombre), h('dd', {}, x || '—')); };
  const x = /^(\d{4})-(\d\d)-(\d\d)[ T](\d\d:\d\d(?::\d\d)?)/.exec(f.d || ''), t = desde(f);
  const ot = v(f, 'OT'), sg = E.seg.includes(ot);
  return { t: `OT ${ot}`, acc: ot && h('button', { id: 'seguir', 'aria-pressed': String(sg), 'aria-label': sg ? 'Dejar de seguir esta OT' : 'Seguir esta OT', onclick: () => { E.seg = sg ? E.seg.filter(x => x !== ot) : [...E.seg, ot]; if (!E.seg.length && E.filtro === 'seg') E.filtro = 'todas'; guardar('seg', E.seg).catch(() => {}); brindis(sg ? `Dejó de seguir la OT ${ot}` : `OT ${ot} en seguimiento`); pintar(true); } }, icono(sg ? 'star' : 'star_border')), c: [h('div', { class: 'heroe quieto' }, h('div', { class: 'h1' }, h('div', { class: 'g' }, h('strong', { class: 'gr' }, `COD ${v(f, 'CODIGO') || '—'}`), h('div', {}, v(f, 'DESCRIPCION'))), h('div', { class: 'cant cl' }, h('b', {}, v(f, 'CANT') || '—'), 'CANT')), h('div', { class: 'pild' }, h('span', {}, icono({ pend: 'pending_actions', lib: 'verified', obs: 'report_problem', otro: 'help_outline' }[estadoDe(f)], 15), v(f, 'ESTADO') || 'Pendiente'), estadoDe(f) === 'pend' && t && h('span', { class: tono(t) ? 'urg' : '' }, icono('timer', 15), duracion(Date.now() - t)))),
    falta && h('div', { class: 'aviso' }, falta),
    seccion(`Todos los campos del Excel · fila ${f.fila}`), h('dl', { class: 'campos' }, nombres.map(fx)),
    h('div', { class: 'horas' }, h('div', {}, 'HORA EXCEL', h('b', {}, `${v(f, 'FECHA')} ${v(f, 'HORA_SOL')}`.trim() || '—')), h('div', {}, 'HORA DETECTADA', h('b', {}, x ? `${x[3]}/${x[2]}/${x[1]} ${x[4]}` : '—'))),
    seccion('Fotografías'), h('button', { class: 'boton sec', onclick: e => verFotos(f, caja, e.currentTarget) }, 'Ver fotografías'), caja,
    puede && h('div', { class: 'fijo' }, h('button', { class: 'boton', id: 'registrar', onclick: () => abrir(formulario(f)) }, icono('fact_check', 22), estadoDe(f) === 'pend' ? 'REGISTRAR LIBERACIÓN' : 'MODIFICAR REGISTRO'))] };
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
  const err = h('div', { class: 'aviso mal', hidden: true, role: 'alert' }), bG = h('button', { class: 'boton', id: 'guardar' }, icono('save', 22), parcial ? 'COMPLETAR REGISTRO' : 'GUARDAR LIBERACIÓN');
  const grupo = (l, titulo, id) => { const caja = h('div', { class: 'fotos' }), tx = h('span', {});
    const re = () => { caja.replaceChildren(...l.map((b, i) => h('div', {}, h('img', { src: 'data:image/jpeg;base64,' + b, alt: `Foto ${i + 1}` }), h('button', { type: 'button', 'aria-label': 'Quitar foto', onclick: () => { l.splice(i, 1); re(); } }, icono('close', 18))))); tx.textContent = l.length ? `Agregar más (${fl.length + fo.length} de ${MAX_FOTOS})` : 'Tomar o elegir fotos'; };
    const inp = h('input', { type: 'file', accept: 'image/*', multiple: true, id, 'aria-label': titulo, onchange: async () => { const a = [...inp.files], hueco = MAX_FOTOS - fl.length - fo.length; inp.value = ''; bG.disabled = true; tx.textContent = 'Preparando…'; for (const x of a.slice(0, Math.max(0, MAX_FOTOS - fl.length - fo.length))) try { l.push(await comprimir(x)); } catch (e) { brindis(e.message); } if (a.length > hueco) brindis(`Máximo ${MAX_FOTOS} fotos por registro.`); bG.disabled = false; re(); } });
    re(); return [h('label', { htmlFor: id }, titulo), h('div', { class: 'mas' }, icono('photo_camera', 21), tx, inp), caja]; };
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
  const campo = (n, t, ic, c, el, id) => h('div', { class: 'campo' }, h('label', { htmlFor: id }, `${n}. ${t}`), icono(ic, 22, c), el), resta = h('div', { class: 'resta' }), todo = h('button', { type: 'button', class: 'todo', id: 'todo', onclick: () => { cLib.value = fmt(sol - (num(cObs.value) || 0)); reResta(); } });
  const reResta = () => { const a = num(cLib.value) || 0, b = num(cObs.value) || 0; resta.textContent = sol == null ? '' : a + b > sol ? `Supera lo solicitado por ${fmt(a + b - sol)}` : `Pendiente por inspeccionar: ${fmt(sol - a - b)}`; resta.classList.toggle('txR', sol != null && a + b > sol);
    todo.hidden = sol == null || a + b >= sol; todo.replaceChildren(icono('done_all', 20), `${b > 0 ? 'Resto' : 'Todo'} conforme: ${fmt((sol || 0) - b)}`);
    g1.hidden = !(a > 0 || fl.length); g2.hidden = !(b > 0 || fo.length); pista.hidden = !(g1.hidden && g2.hidden); };
  const g1 = h('div', {}, grupo(fl, 'Fotos de LIBERACIÓN', 'f1')), g2 = h('div', {}, grupo(fo, 'Fotos de OBSERVACIÓN', 'f2')), pista = h('div', { class: 's' }, 'Indique la cantidad para agregar fotografías.');
  cLib.oninput = cObs.oninput = reResta; reResta();
  const cuerpo = [h('div', { class: 'tit' }, h('div', { class: 'g' }, h('strong', {}, `${inicio.ot}  ${inicio.cod}`), h('div', {}, inicio.desc)), h('div', { class: 'cant az' }, h('b', {}, inicio.cant || '—'), 'CANT')),
    parcial && h('div', { class: 'aviso mal' }, `Esta operación quedó a medias: ${previa.msg} Ahora en el Excel: liberada «${inicio.previo.lib || 'vacío'}», observada «${inicio.previo.obs || 'vacío'}».`),
    h('div', { class: 'dos' }, campo(1, 'Liberada', 'verified', 'verde', cLib, 'lib'), campo(2, 'Observada', 'report_problem', 'rojo', cObs, 'obs')), resta, todo, h('div', { class: 's' }, 'Escriba el total de la solicitud, no lo que se agrega.'),
    h('div', { class: 'dos' }, campo(3, 'Fecha', 'event', '', cF, 'fecha'), campo(4, 'Hora', 'schedule', '', cH, 'hora')), campo(5, 'Liberado por', 'badge', '', cI, 'insp'), campo(6, 'Observaciones', 'comment', '', cN, 'nota'),
    h('div', { class: 'panel' }, h('strong', {}, `7. Fotografías (opcional · máx. ${MAX_FOTOS} por registro)`), pista, g1, g2), err, bG];
  return () => ({ t: parcial ? 'Completar registro' : `Liberar · OT ${inicio.ot}`, c: cuerpo, fijo: true });
}
let fijo = null;
function pintar(forzar) {
  if (!E.acc && !DEMO) return;
  const p = pantallas[pantallas.length - 1];
  if (p && fijo === p && !forzar) return;      // no se redibuja un formulario mientras se escribe
  if (!forzar && document.activeElement && document.activeElement.id === 'q') { pintarEstado(); return; }
  const t = { inicio: 'COMESA QUALITY CONTROL', pend: 'Pendientes', lib: 'Liberaciones', dash: 'Dashboard', ajustes: 'Ajustes' }[E.vista], n = E.raw ? pendientes().length : 0;
  let x = null; if (p) { x = p.f(); if (typeof x === 'function') x = x(); }
  fijo = x && x.fijo ? p : null;
  const cont = x ? x.c : !E.raw && E.vista !== 'ajustes' ? [barraEstado(), h('div', { class: 'vacio' }, E.sync === 'mal' ? 'No hay datos guardados todavía.' : 'Descargando las solicitudes…')] : { inicio: vistaInicio, pend: vistaPend, lib: vistaLib, dash: vistaDash, ajustes: vistaAjustes }[E.vista]();
  const nav = (k, ic, tx) => h('button', { class: E.vista === k ? 'on' : '', id: 'nav-' + k, 'aria-current': E.vista === k ? 'page' : null, onclick: () => { E.vista = k; if (k === 'pend' || k === 'lib') E.area = ''; pintar(true); scrollTo(0, 0); } }, h('span', {}, icono(ic, 24)), tx, k === 'pend' && n > 0 && h('i', {}, n));
  raiz.replaceChildren(...[DEMO && h('div', { class: 'demo' }, 'DEMOSTRACIÓN · datos inventados, no escribe en el Excel'),
    h('header', { class: 'barra' }, p ? h('button', { 'aria-label': 'Volver', id: 'volver', onclick: volver }, icono('arrow_back')) : icono({ inicio: 'verified_user', pend: 'pending_actions', lib: 'assignment', dash: 'insights', ajustes: 'settings' }[E.vista], 26, E.vista === 'inicio' ? 'verde' : ''), h('h1', {}, x ? x.t : t), x && x.acc, !p && h('button', { 'aria-label': 'Actualizar', class: E.sync === 'act' ? 'gira' : '', id: 'recargar', onclick: () => { sincronizar(); procesar(true); } }, icono('sync'))),
    h('main', {}, !persistente && h('div', { class: 'aviso mal' }, 'Este navegador no permite guardar datos (¿navegación privada?). No cierre la página hasta que la liberación aparezca como registrada.'), cont),
    !p && h('nav', { class: 'nav' }, nav('inicio', 'dashboard', 'Inicio'), nav('pend', 'pending_actions', 'Pendientes'), nav('lib', 'assignment', 'Liberaciones'), nav('dash', 'insights', 'Dashboard'), nav('ajustes', 'settings', 'Ajustes'))].filter(Boolean));
}

const oscuroSO = matchMedia('(prefers-color-scheme: dark)');
const tema = () => { const o = E.tema ? E.tema === 'oscuro' : oscuroSO.matches; document.documentElement.dataset.tema = o ? 'oscuro' : 'claro'; const m = document.querySelector('meta[name=theme-color]'); if (m) m.content = o ? '#0E1726' : '#0B2545'; };
oscuroSO.addEventListener('change', tema); tema(); leer('tema').then(t => { E.tema = t || ''; tema(); }).catch(() => {});

// Deslizar hacia abajo para actualizar (el ícono de inicio del iPhone no lo trae). Nunca dentro de un formulario o detalle.
let tY = null, tira = null;
addEventListener('touchstart', e => { tY = scrollY <= 0 && !pantallas.length && document.querySelector('.nav') && e.touches.length === 1 ? e.touches[0].clientY : null; }, { passive: true });
addEventListener('touchmove', e => { if (tY == null) return; const d = e.touches[0].clientY - tY; if (d < 12 || scrollY > 0) { if (tira) { tira.remove(); tira = null; } return; }
  if (!tira) { tira = h('div', { class: 'tirar' }, icono('sync', 24)); document.body.append(tira); } const k = Math.min(1, d / 110); tira.style.transform = `translate(-50%,${k * 62}px) rotate(${k * 300}deg)`; tira.style.opacity = k; tira.dataset.listo = k === 1 ? '1' : ''; }, { passive: true });
const soltar = () => { if (tira) { if (tira.dataset.listo) { sincronizar(); procesar(true); } tira.remove(); tira = null; } tY = null; };
addEventListener('touchend', soltar); addEventListener('touchcancel', () => { if (tira) tira.dataset.listo = ''; soltar(); });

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
  E.raw = await leer('datos').catch(() => null) || null; E.cola = (await leer('cola').catch(() => null)) || []; E.insp = (await leer('insp').catch(() => null)) || ''; E.seg = (await leer('seg').catch(() => null)) || [];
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
