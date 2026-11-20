# Política de seguridad y copias de respaldo — COMESA QUALITY CONTROL

El Google Sheets **«Calidad - Solictud de Liberacion»** (propietario: operaciones@consorciometalurgico.com) es el **único archivo oficial**. COMESA QC lo trata como fuente protegida.

## 1. Lo que el aplicativo NUNCA hace en el Excel original

| Prohibición | Cómo se garantiza |
|---|---|
| Eliminar hojas, filas, columnas o registros | El código no contiene operaciones de borrado (`deleteRow`, `deleteColumn`, `deleteSheet`, `deleteCells`, papelera…). Una auditoría automática falla si aparecen |
| Limpiar, reemplazar en masa o sobrescribir rangos | Sin `clear*`, `replaceAllWith`, `sort`, `moveRows`, ni `setValues` sobre el original. Auditoría automática |
| Escribir fuera de Calidad | Solo `writeQcCell_` y `ensurePesoFormula_` escriben en el original, **celda por celda**, con lista blanca: CANTIDAD LIBERADA, CANTIDAD OBSERVADA, ESTADO, FECHA LIBERADO, HORA LIBERADA, LIBERADO POR, OBSERVACION y PESO LIBERADO (este último solo para replicar su fórmula). Se verifica el encabezado antes de cada escritura |
| Sobrescribir fórmulas | Toda celda con fórmula se omite y se informa en el resultado |
| Escribir sin identificar la solicitud | Si la solicitud no se identifica de forma inequívoca, o si sus datos cambiaron, no se escribe |

Tras cada escritura se compara la fila completa. Cualquier cambio fuera de la lista blanca queda en HISTORIAL como `ALERTA_INTEGRIDAD`.

## 2. Copias de seguridad del Excel original

- **Cómo se copia:** cada hoja se copia a un Google Sheets **nuevo**, en el Drive de la cuenta del backend, en **dos capas**:
  1. **`<hoja>`:** copia fiel con valores, fórmulas, formatos y validaciones, con la misma configuración regional y zona horaria.
  2. **`<hoja> (VALORES)`:** el valor **exacto que se muestra** en cada celda, guardado como texto. Preserva resultados que una copia no recalcula igual, como la celda E87, que usa una función `=AI(...)` y muestra «1».

  El original **solo se lee**.
- **Integridad:** la copia se reabre por ID y se compara con el original mediante dos huellas MD5 más las dimensiones: la de **fórmulas** (la fórmula si la celda tiene; si no, el valor mostrado) y la de **valores mostrados** (todas las celdas). Ambas deben coincidir.
- **Restauración:** se restaura la copia en **otro** Sheets nuevo y se verifica que reproduzca la misma huella. **Nunca** se restaura sobre el original.
- **Historial independiente:** cada respaldo incluye la hoja `HISTORIAL_APP` con las liberaciones registradas desde la app. Ese historial también vive en la base auxiliar, separada del Excel de PCP.
- **Registro:** cada respaldo queda en la hoja `RESPALDOS` de la base auxiliar (fecha, motivo, ID, URL, filas, huella, legible, restauración, duración) y en `LOG`.
- **Frecuencia:** **diaria y automática**, a partir de las 22:00 (hora de Lima), una vez por día; si falla, se reintenta cada 30 minutos. También puede pedirse a demanda con `RESPALDAR_AHORA = SI` en CONFIG.
- **Retención:** el sistema **no borra ningún respaldo**, así que se conservan todos (mínimo exigido: 30 días). Cada respaldo ocupa unos 150 KB.
- **Antes de activar producción:** `ACTIVAR_PRODUCCION` crea un respaldo `PRE_PRODUCCION` con prueba de restauración. **Si el respaldo falla, la activación se bloquea** y el MODO no cambia.

**Cómo restaurar** (lo hace el propietario o PCP, nunca la app):
1. Abrir el respaldo desde la URL registrada en `RESPALDOS`.
2. Clic derecho en la pestaña → *Copiar en* → la hoja de cálculo destino.
3. Revisar y renombrar.

## 3. Copias del código del backend

Antes de cada despliegue, el workflow **«Desplegar backend»** descarga el código vigente de Apps Script, lo verifica con SHA-256 y lo guarda como *artifact* durante 90 días. Si el respaldo falla, **no se despliega**. Además, todo el código está versionado en este repositorio.

## 4. Accesos y credenciales

- Las credenciales privadas (cuenta de servicio de Firebase y keystore) viven solo en las propiedades del script y en GitHub Secrets. Nunca están en el APK ni en el repositorio.
- La credencial `CLASPRC_JSON` permite administrar los proyectos de Apps Script de la cuenta. Puede revocarse en <https://myaccount.google.com/permissions> (entrada «clasp»).
- Recomendación: el original permite editar a **cualquiera que tenga el enlace**. Si PCP lo restringe, antes debe agregar como editor a la cuenta del backend (`dickmiranda17@gmail.com`).
