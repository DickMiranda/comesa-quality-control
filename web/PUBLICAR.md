# Página web para iPhone

Archivos que se publican (repositorio aparte y público, sin datos ni claves): `index.html`, `app.css`, `app.js`, `sw.js`, `manifest.webmanifest`, `icono-180.png`, `icono-512.png`. **No** se publican `demo.js`, `armar_demo.py`, `prueba_origen.js` ni este archivo.

1. Desplegar el backend 1.9.2 (clave propia de la web) y ejecutar `prepararAccesoWeb` una vez en Apps Script.
2. Publicar los archivos en GitHub Pages.
3. En el iPhone: abrir la página, pegar `dirección clave` (o el código), y luego Compartir → «Agregar a inicio».

Teléfono perdido o enlace filtrado: ejecutar `revocarAccesoWeb` y luego `prepararAccesoWeb`. Android no se ve afectado.
