# COMESA QUALITY CONTROL v1.3.0: informe técnico de cambios y pruebas

**Fecha:** 20/11/2026 · **Commit:** `d977b89` (rama `main`) · **Backend:** 1.3.0, Web App versión 8, misma URL · **MODO:** PRODUCCIÓN

## 1. Resumen ejecutivo

La versión 1.3.0 ya está en producción, y el APK firmado con la clave oficial de producción está compilado y verificado. Se hicieron estos cambios:

- Se agregó en Ajustes el enlace al Excel oficial de PCP.
- Las notificaciones ahora muestran la hora del Excel (columnas A y B) y la hora de detección del sistema.
- La sincronización es incremental y se ejecuta cada 60 s, solo cuando la app está visible.
- El backend revisa el Excel cada 1 minuto, con un presupuesto de cuota diario.
- Se agregó una protección contra avisos duplicados cuando PCP escribe o corrige filas.

No se cambió el modo de producción, ni el ID del Spreadsheet, ni los datos de PCP. Tampoco se modificaron las credenciales ni el paquete. El historial se mantuvo.

## 2. Respaldos previos a la modificación

| Elemento | Respaldo | Resultado |
|---|---|---|
| Excel original (hoja 2026) | `1JI4-fVUYcE1S0xVE6vs1nZp7AtFJaaDp2_9gmgjIbgs` (20/11 16:40:34) | OK · íntegro · restauración de prueba OK |
| Código backend v1.2.2 | `backend/respaldos/Code_v1.2.2_produccion.gs` y artefacto del flujo de despliegue (SHA-256 verificado) | OK |
| Configuración (CONFIG) | `backend/respaldos/CONFIG_20261120_1636.json` | OK |
| Respaldos automáticos (22:00) | Sin cambios | Activos |

## 3. Cambios realizados

### 3.1 Backend (Apps Script)

| Cambio | Detalle |
|---|---|
| Hora de detección | Nueva columna `DETECTADO_LIMA` en REGISTROS (America/Lima). Se fija la primera vez que se detecta la fila y no se sobrescribe. |
| Notificación enriquecida | Título «NUEVA SOLICITUD DE LIBERACIÓN». El cuerpo incluye OT · Ítem · Código, la descripción, el solicitante y la línea «Excel: dd/mm hh:mm · Detectado: dd/mm hh:mm (+N min)». Se mantienen el canal `nuevas_solicitudes`, el ícono y la etiqueta anti-duplicados. |
| Escaneo cada 1 min | Se garantiza un único disparador; los duplicados se eliminan de forma automática. Cuando el Excel no cambió, el escaneo rápido solo hace una lectura liviana de las columnas clave. |
| Presupuesto de cuota | El presupuesto es de 70 min/día, dentro del límite de 90 min. Si se supera, el escaneo pasa a cada 5 min hasta el día siguiente. |
| Espera de estabilidad | Una fila nueva se notifica solo cuando su contenido se mantuvo sin cambios en dos escaneos seguidos (aprox. 1–2 min). Así se evitan avisos por filas escritas a medias. |
| Correcciones de PCP | Si PCP cambia el contenido de una fila que ya estaba registrada, se trata como corrección: no se envía un aviso nuevo, se conserva la hora de detección y queda una entrada `CORRECCION_PCP` en el LOG. |
| Consulta incremental | Nueva acción `cambios&base=`. Devuelve «sin cambios» (≈230 B), un delta con solo las filas modificadas, o los datos completos (≈1,3 MB). La acción `data` se mantiene por compatibilidad. |

### 3.2 Aplicación Android

| Área | Cambio |
|---|---|
| Ajustes → DOCUMENTACIÓN OFICIAL | Ítem «Excel oficial de PCP» con ícono de hoja de cálculo. Abre exactamente `https://docs.google.com/spreadsheets/d/1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0/edit` como acción externa (navegador o Google Sheets). No usa enlaces de respaldo. |
| Ajustes reorganizado | Las secciones se agrupan en tarjetas: Estado de la conexión, Documentación oficial, Notificaciones, Inspectores (los 5 actuales) y Apariencia. La configuración técnica pasa a una sección plegable. Se conservan todas las opciones anteriores. |
| Sincronización | Se ejecuta cada 60 s solo con la app visible. En segundo plano no hay temporizadores ni consultas, y las novedades llegan por FCM. Al volver a primer plano sincroniza de inmediato. Nunca se hacen dos consultas a la vez. |
| Sin conexión | Reintenta con una espera progresiva: 5 → 10 → 20 → 40 → 80 → 160 → 300 s. Se conservan los últimos datos válidos y se muestra un aviso ámbar discreto. El rojo queda reservado para problemas reales: clave inválida, backend no instalado u hoja no encontrada. |
| Indicadores | La cabecera muestra el estado («En línea · hh:mm:ss», «Sin conexión · datos de … · reintento en N s»). El botón de sincronizar gira de forma discreta y no admite pulsaciones duplicadas. |
| Detalle de la solicitud | Nueva tarjeta «Trazabilidad de tiempos» con la hora del Excel (A y B), la hora de detección y la diferencia entre ambas (ámbar si supera 30 min). |
| Historial | Si falla la consulta, muestra un aviso discreto y mantiene visible la última lista cargada. |
| Manifiesto | Se agregó `<queries>` para el intent VIEW https (requisito de Android 11+). El parche es idempotente. |

## 4. Pruebas obligatorias

| # | Prueba | Método | Resultado |
|---|---|---|---|
| 1 | Enlace al Excel | Prueba unitaria: URL exacta. Manifiesto verificado con `<queries>` https. | ✔ |
| 2 | Ambas horas en la notificación | Simulador: cuerpo «Excel: 20/11 16:00 · Detectado: 20/11 16:35 (+35 min)» y datos FCM separados. En producción se enviaron avisos reales vía FCM (LOG `FCM_OK`). | ✔ |
| 3 | Detección de solicitudes nuevas | Producción: filas 2765–2770 detectadas y notificadas. Simulador: fila nueva → 1 aviso. | ✔ |
| 4 | Sin duplicados | Simulador [13]: se reprodujo la secuencia real de PCP y resultó en 2 avisos para 2 solicitudes. En producción, tras el ajuste, se registró 1 corrección sin aviso y filas pegadas y retiradas sin aviso. | ✔ (ver nota 5.1) |
| 5 | Actualización automática 60 s | Prueba con reloj simulado: consultas a los 60, 120 … s, todas incrementales. | ✔ |
| 6 | Pérdida de Internet | Simulada: estado «sin conexión» sin error rojo, con reintentos 5 → 10 … ≤ 300 s y recuperación automática. | ✔ |
| 7 | Últimos datos visibles | Se verificó que, ante un fallo, los datos son el mismo objeto previo y se conserva la última sincronización OK. | ✔ |
| 8 | Sin consultas simultáneas | Botón ×5 + temporizador + reanudar: máximo 1 consulta en vuelo. | ✔ |
| 9 | Liberaciones e historial | Pruebas del backend sobre la lista blanca de 8 columnas. En producción el historial tiene 5 liberaciones del día hechas desde la app. | ✔ |
| 10 | Backend en PRODUCCIÓN | Diagnóstico 17:22: v1.3.0, MODO PRODUCCION, archivo ORIGINAL, 0 columnas de Calidad faltantes, 1 disparador cada 1 min. | ✔ |

**Resumen de pruebas automatizadas:**

- Backend: 154/154 OK, sobre el simulador con los datos reales.
- App: análisis estático sin observaciones y 25/25 pruebas Flutter.
- Parche Android: todas las pruebas OK.
- Firma: APK verificado con v1 y v2.

## 5. Incidencias y observaciones

### 5.1 Avisos repetidos durante el primer despliegue (corregido)

**Qué pasó.** Entre las 17:05 y las 17:11, con la primera publicación de la v1.3.0, PCP estuvo escribiendo y corrigiendo varias filas de la OT 0541-2026: cambió la OT, copió filas y modificó códigos. El escaneo cada minuto detectó cada estado intermedio como una solicitud nueva y se enviaron 8 avisos por 3 filas reales.

- No fue un envío masivo y no se modificó ningún dato.
- Este comportamiento ya existía en la v1.2.2, aunque era menos frecuente con el escaneo cada 5 min.

**Corrección.** A las 17:14 se publicó la espera de estabilidad y la regla de corrección (Web App versión 8). En producción ya se observan los resultados:

- La corrección de la fila 2768 no generó un aviso nuevo.
- Las filas pegadas y retiradas en el mismo minuto no generaron avisos.

### 5.2 Excepción conocida

Si PCP sobrescribe una fila existente con una solicitud distinta dentro del mismo minuto, el sistema lo considera una corrección y no envía un aviso nuevo. La fila sí aparece actualizada en la app. Si la fila queda vacía al menos un escaneo antes de reutilizarse, se avisa con normalidad.

### 5.3 Consumo de cuota

- **Uso medido:** 3,6 min hoy, con actividad intensa de PCP.
- **Con poca actividad:** el escaneo rápido dura unos 1,5 s.
- **Con mucha actividad:** cuando PCP está escribiendo, cada escaneo tarda entre 5 y 10 s.
- **Protección:** si se superan los 70 min diarios, el escaneo pasa a cada 5 min. El presupuesto se puede revisar en la opción «Diagnóstico backend».

### 5.4 Latencia de la consulta incremental

La respuesta «sin cambios» pesa unos 230 B, frente a 1,3 MB de la consulta completa: es un 99,98 % menos de datos móviles. Sin embargo, el servidor tarda entre 9 y 15 s, porque igual lee el Excel. Como la app no bloquea la pantalla, la espera no se nota.

## 6. Entrega

- **APK:** artefacto `COMESA-QC-apk` de la ejecución #15 «Compilar APK» (`main`, `d977b89`): https://github.com/DickMiranda/comesa-quality-control/actions/runs/44827430311
- **Paquete:** `pe.comesa.comesa_qc`.
- **Versión:** 1.3.0, número de compilación 15.
- **Certificado de firma (SHA-256):** `068903ced2ef55f7100b34d786a21a4f2d62116af87beab8988a52d8ac9ba129`, el mismo de producción. El APK se instala como actualización, sin desinstalar la app.
- **Credenciales:** el APK no incluye credenciales. La URL y la clave se configuran en el dispositivo, como hasta ahora.

## 7. Recomendaciones

1. Instalar el APK en un teléfono y comprobar en el aparato:
   - el enlace al Excel;
   - que aparece el chip «En línea»;
   - que al apagar los datos móviles se muestra el aviso ámbar y siguen visibles los datos;
   - que llega una notificación real con ambas horas.
2. Durante la primera semana, revisar las entradas `CORRECCION_PCP` en el LOG, por si aparece alguna corrección que en realidad era una solicitud nueva.
3. Si el uso de cuota se acerca a 70 min/día en días de mucha actividad, evaluar un escaneo cada 2 min en horario nocturno.
