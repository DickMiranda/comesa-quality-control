# COMESA QUALITY CONTROL v1.4.0: informe técnico de cambios y pruebas

| Dato | Valor |
|---|---|
| Fecha | 20/11/2026 |
| Commit | `065bdb7` (rama `main`) |
| Backend | 1.4.0, Web App versión 10, misma URL |
| Modo | PRODUCCIÓN |
| APK | Ejecución #18 de «Compilar APK», artefacto `COMESA-QC-apk`: https://github.com/DickMiranda/comesa-quality-control/actions/runs/44845879344 |

## 1. Resumen ejecutivo

La versión 1.4.0 ya está en producción y el APK firmado está compilado. Incorpora los siguientes módulos:

- Resumen de solicitudes pendientes al abrir la app.
- Dashboard gerencial: KPI, 8 gráficos, filtros, análisis de pendientes, ranking de inspectores y reporte PDF y Excel.
- Centro de seguridad y respaldos.
- Ajustes reorganizados por categorías.
- Diagnóstico del sistema.
- Trazabilidad de 4 marcas de tiempo.

Se aplicaron sus decisiones:

- Sin activadores de auditoría: la hora real figura como «NO VERIFICABLE».
- Carpeta de respaldos más copia semanal por correo.
- Lista de inspectores editable como hasta ahora.
- Reportes generados en el teléfono.

Los KPI del Dashboard se verificaron contra un cálculo independiente sobre los datos reales de producción y coinciden en los 3 conjuntos de filtros probados.

**Quedan 2 pasos que requieren su acción** (ver sección 6):

1. Habilitar la API de Google Drive en el proyecto del backend.
2. Indicar el correo para la copia semanal y autorizar el envío de correo.

## 2. Respaldo previo y reglas de producción

| Control | Resultado |
|---|---|
| Respaldo del Excel original antes de modificar | 20/11 18:59:42 · OK · restauración de prueba OK · **verificado de nuevo a las 19:41 (huellas MD5 de fórmulas y valores coinciden)** |
| Código y configuración | `backend/respaldos/Code_v1.3.0_produccion.gs` y artefacto SHA-256 del flujo de despliegue |
| MODO | PRODUCCIÓN (no se modificó) |
| Spreadsheet ID original | Sin cambios |
| Escrituras en el Excel de PCP | Ninguna nueva: el Dashboard y los respaldos solo leen (prueba automática) |
| 8 columnas de Calidad, historial, FCM, sincronización v1.3.0 | Se mantienen |
| Disparadores | Uno solo, cada 1 minuto |
| Credenciales en el APK | Ninguna |

## 3. Auditoría de respaldos (ubicación real)

| Ítem | Hallazgo verificado |
|---|---|
| Ubicación | **Raíz de «Mi unidad» de dickmiranda17@gmail.com**, sin carpeta dedicada. Contiene 6 respaldos, 6 copias de prueba de restauración, la base auxiliar y el proyecto Apps Script. |
| Propietario del Excel original | operaciones@consorciometalurgico.com: los respaldos están en otra cuenta, pero todo depende de una sola cuenta personal. |
| Retención anterior | No existía. |
| Historial de revisiones de Drive | Muestra 1 sola revisión, sin detalle por fila. No sirve como prueba de la hora real. |

**Cambios en v1.4.0:**

- Carpeta dedicada «COMESA QC – Respaldos» con subcarpeta «Pruebas de restauración». Los archivos se **mueven**; nunca se borran.
- Retención de 30 días: solo los respaldos de COMESA QC más antiguos van a la papelera, recuperables 30 días más. El último respaldo íntegro nunca se elimina.
- Hash MD5 por respaldo.
- Alerta FCM (tema `alertas_sistema`) cuando un respaldo falla, como máximo una por día.
- Registro de cada operación en el LOG.
- Copia independiente semanal por correo.
- No existe ningún botón ni acción de restauración en la app ni en la API.

## 4. Cambios por módulo

| Módulo | Implementación |
|---|---|
| **M1 · Pendientes al iniciar** | Ventana con total, OT, ítem, código, descripción, cliente, proceso, fecha y hora del Excel, detección y antigüedad (de verde a rojo). Tiene desplazamiento, una X y el botón «Ver solicitudes pendientes».<br>Usa los datos ya sincronizados (cero consultas extra). Sin conexión muestra «últimos datos válidos de hh:mm». **Una falla nunca se muestra como 0 pendientes.**<br>Vuelve a aparecer en cada inicio, y al regresar tras 30 min o más en segundo plano. Si no hay pendientes confirmadas por el servidor, aparece un aviso discreto. |
| **M2 · Dashboard gerencial** | Nueva acción `dashboard` de solo lectura: el servidor agrega los datos y el celular recibe unos 25 KB. Usa caché de 60 s y solo consulta al abrir la pantalla o cambiar un filtro.<br>KPI con definición visible al tocarlos. 8 gráficos con títulos, valores y leyendas. Filtros: hoy, semana, mes, mes anterior, año, rango, proceso, inspector, cliente, estado, solicitante y OT.<br>Pendientes por tramos (<24, 24–48, 48–72, >72 h, contados desde lo **declarado**). Ranking por «LIBERADO POR»: las variantes con las mismas letras se agrupan, y una liberación sin dato figura como «SIN REGISTRO».<br>Panel de calidad de datos. Reporte **PDF** y **Excel** con fecha de generación, fecha de corte, período, KPI, gráficos, resumen ejecutivo, pendientes críticos, observaciones y fuente. |
| **M3 · Seguridad y respaldos** | Muestra ubicación, enlace, propietario, último respaldo, estado, tamaño, cantidad, retención, última prueba de restauración y última verificación, además de la conexión al Excel original.<br>Botones: «Ver respaldos», «Abrir carpeta de respaldos» y «Verificar último respaldo». |
| **M4 · Interfaz** | Menú: Inicio · Pendientes · Liberaciones · Dashboard · Más (Historial, Notificaciones, Ajustes, Seguridad, Diagnóstico, OT en seguimiento, Excel oficial). En tablets, un riel lateral con las 7 secciones. |
| **Trazabilidad** | 4 marcas en cada solicitud:<br>· A: hora declarada.<br>· B: «HORA REAL DE REGISTRO NO VERIFICABLE», con su motivo.<br>· C: detección (no cambia).<br>· D: modificación detectada por el backend.<br>Muestra la diferencia declarada → detección rotulada como tal, y en el Dashboard: diferencias de más de 30 min, más de 1 h y más de 2 h, sin hora real y promedio. |
| **Ajustes** | Organizado en preferencias personales (inspector activo, inicio, apariencia, dashboard, notificaciones), aplicación (sincronización, Excel oficial, respaldos, diagnóstico), administración (lista de inspectores) y configuración crítica de solo lectura. |
| **Diagnóstico** | Muestra versiones, producción, Sheets, Firebase, notificaciones, sincronización, cuota, respaldo, errores recientes y dispositivo. El informe compartible **excluye APP_KEY, la URL del backend, tokens y claves**. |

**Mejoras adicionales implementadas:**

- Inspector activo preseleccionado en «Liberado por».
- Agrupación de nombres, con una hoja ALIAS opcional para nombres oficiales.
- Panel de calidad de datos.
- Tiempo de atención (promedio y mediana).
- Recordatorio FCM de pendientes de 48 h o más, a las 08:00 y 14:00, en un solo aviso.
- OT en seguimiento.
- Ayuda contextual en los KPI.
- Diseño para tablet.
- Texto grande y densidad compacta.
- Novedades de la versión.

**No implementadas:** alertas por diferencia horaria (sin hora real no hay evidencia válida), filtros guardados, tutorial inicial, atajos del ícono y actividad local.

## 5. Pruebas (Módulo 6)

| # | Prueba | Resultado |
|---|---|---|
| 1 | Ventana de pendientes | ✔ Pruebas unitarias: total, orden por antigüedad, estados de conexión |
| 2 | La X cierra sin cambiar datos | ✔ Los datos quedan idénticos tras usar la ventana (prueba); la ventana no escribe |
| 3 | Reaparece en el siguiente inicio | ✔ Se muestra en cada inicio si está activada (por diseño) |
| 4 | Sin pendientes | ✔ Aviso discreto solo si el servidor lo confirma; sin conexión, «sin confirmar» |
| 5 | KPI vs Excel original | ✔ **Producción, 19:40:** total 2758 · liberadas 2459 · observadas 288 · pendientes 11. Coinciden con el cálculo independiente en Python. |
| 6 | Gráficos vs cálculo independiente | ✔ 4 conjuntos de filtros con openpyxl sobre el .xlsx: KPI, ranking, procesos, meses y antigüedad idénticos |
| 7 | Filtros por fecha, proceso e inspector | ✔ Coinciden en producción para «noviembre» (358/307/40/11) y «montaje» (1157/984/169/4) |
| 8 | Exportación PDF y Excel | ✔ Se generaron en pruebas automáticas (PDF válido; el Excel se releyó con sus valores). ⚠ Compartirlos desde el teléfono no se probó en un aparato |
| 9 | Ubicación real de los respaldos | ✔ Auditada en Drive: raíz de «Mi unidad» |
| 10 | Lectura de la carpeta | ⚠ **Bloqueada:** la API de Google Drive está deshabilitada en el proyecto del backend. Se informa con claridad y nada falla (ver 6.1) |
| 11 | Conexión a PRODUCCIÓN | ✔ v1.4.0 · MODO PRODUCCION · archivo ORIGINAL · 0 columnas faltantes |
| 12 | Notificaciones | ✔ Canales y temas iguales en la app y el backend (prueba). ⚠ Los avisos de los temas nuevos no se probaron en un teléfono real |
| 13 | Sincronización y batería | ✔ Sin consultas periódicas nuevas: el Dashboard solo consulta al abrirse, la ventana reutiliza datos y se mantienen las 10 pruebas de SyncEngine de v1.3.0 |
| 14 | Regresión de liberaciones | ✔ Backend 213/213 (incluye lista blanca, fórmulas y auditoría estática); app 34/34 |

**Firma del APK:** v1 y v2, con certificado SHA-256 `068903ce…ba129`, el mismo de producción. Paquete `pe.comesa.comesa_qc`, versión 1.4.0. Se instala como actualización, sin desinstalar.

## 6. Acciones pendientes del responsable

### 6.1 Habilitar la API de Google Drive (necesaria para la carpeta y la retención)

1. Con la cuenta dickmiranda17@gmail.com, abrir:
   https://console.developers.google.com/apis/api/drive.googleapis.com/overview?project=74132423469
2. Pulsar **HABILITAR**.
3. Escribir `SI` en la base auxiliar, hoja CONFIG, celda B15 (`ORGANIZAR_RESPALDOS`).

En un minuto los respaldos se mueven a la carpeta dedicada. Mientras tanto, los respaldos diarios siguen creándose en «Mi unidad».

### 6.2 Copia independiente semanal

1. Escribir el correo destino en CONFIG → `RESPALDO_CORREO`. Debe ser una cuenta distinta, por ejemplo una cuenta corporativa de Calidad.
2. Autorizar el envío de correo. Esto requiere agregar un permiso al proyecto y reautorizarlo en el editor de Apps Script. **Durante unos minutos los escaneos se detienen** hasta que usted autorice, por eso lo haremos juntos cuando lo indique.

Hasta entonces, el Centro de respaldos muestra la advertencia de que los respaldos están en una sola cuenta.

### 6.3 Hora real de registro

Por su decisión, no se instalaron activadores: todas las solicitudes muestran «HORA REAL DE REGISTRO NO VERIFICABLE». El diseño con activador onEdit queda documentado para cuando lo autorice.
