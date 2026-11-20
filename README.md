# COMESA QUALITY CONTROL

Aplicativo Android para los inspectores de Control de Calidad de COMESA. Funciona como **visor inteligente** del Google Sheets *Calidad – Solicitud de Liberación* (administrado por PCP) y **registra liberaciones directamente en el Excel original**, solo en las columnas de Calidad.

```
 App Android (Flutter)  ──HTTPS──►  Backend Google Apps Script  ──►  Google Sheets original (PCP)
   sin credenciales                 · lista blanca de columnas         solo celdas de Calidad
   sin usuarios                     · base auxiliar (IDs, historial)
                                    · disparador cada 5 min ──► Firebase Cloud Messaging ──► celulares
```

| Carpeta | Contenido |
|---|---|
| `backend/Code.gs`, `backend/appsscript.json` | Backend: lectura dinámica, escritura segura, identificación de registros, notificaciones |
| `backend/test/` | Simulador y 73 pruebas automáticas sobre los datos reales del Excel |
| `app/` | Proyecto Flutter (Dart) |
| `.github/workflows/build-apk.yml` | Compilación automática del APK en GitHub (gratuita) |

---

## 1. Backend (Apps Script), unos 10 minutos

Use la cuenta **dickmiranda17@gmail.com**, que tiene edición sobre el Excel.

1. Entre en <https://script.google.com>, cree un **Nuevo proyecto** y llámelo `COMESA QC Backend`.
2. Abra ⚙ **Configuración del proyecto** y active *Mostrar el archivo de manifiesto "appsscript.json"*.
3. En el editor, pegue el contenido de `backend/Code.gs` en `Código.gs` y el de `backend/appsscript.json` en `appsscript.json`. Guarde.
4. Seleccione la función **`instalar`**, pulse **Ejecutar** y autorice los permisos. En el *Registro de ejecución* verá:
   - `MODO: PRUEBA`, la **APP_KEY** (cópiela) y la URL de la base auxiliar.
   - `Hoja: 2026 | Encabezado fila 1 | Escritura habilitada: true`.
5. Vaya a **Implementar → Nueva implementación → Aplicación web**:
   - *Ejecutar como*: **Yo**.
   - *Quién tiene acceso*: **Cualquier usuario**.
   - Pulse **Implementar** y copie la **URL que termina en `/exec`**.

> **Modo PRUEBA (predeterminado):** el backend escribe en la copia **«PRUEBA QC – Calidad – Solicitud de Liberacion (copia de prueba)»**, ya creada en su Drive. Haga ahí todas las pruebas con la app.
> **Paso a producción:** cuando esté conforme, ejecute la función **`activarProduccion`**. No hace falta volver a implementar. La línea base se reinicia sola y no se envían avisos masivos. Para regresar, use `volverAPrueba`.
> Si en el futuro modifica `Code.gs`, vaya a *Implementar → Gestionar implementaciones → Editar → Nueva versión*.

**Configuración editable** (base auxiliar → hoja `CONFIG`, o desde la app en *Ajustes*):

| Clave | Valor inicial | Uso |
|---|---|---|
| `INSPECTORES` | `Jesús Ccala;Dick Miranda;Victor Terry;Levi Dominguez;Paul Perez` | Lista desplegable «Liberado por» (agregue un 6.º con `;`) |
| `ESTADO_LIBERADO` / `ESTADO_OBSERVADO` | `Liberado` / `Observado` | Valores de la lista desplegable del Excel |
| `ESTADO_PARCIAL` | `Liberado` | Estado cuando liberada < solicitada y sin observadas (convención histórica). Puede cambiarse a `Por Liberar` |
| `PALABRAS_FUNDICION` / `PALABRAS_METALMECANICA` | `FUNDICION;MODELERIA;…` / `MONTAJE;MAESTRANZA;…` | Clasificación por la columna PROCESO |

## 2. Notificaciones push nativas (Firebase Cloud Messaging), unos 15 minutos

**Cómo funciona:** cada 5 minutos el backend compara el Excel con la base auxiliar. Si PCP agregó una solicitud completa (con OT, código y cantidad), envía **un** mensaje FCM al topic `nuevas_solicitudes`. Todos los celulares con COMESA QC se suscriben a ese topic al abrir la app por primera vez, sin cuentas ni registros. Android muestra la notificación en la bandeja **aunque la app esté cerrada**. Al pulsarla se abre COMESA QC en el **detalle** de esa solicitud.

### 2.1 Crear el proyecto Firebase
1. Entre en <https://console.firebase.google.com> con su cuenta de Google y elija **Crear un proyecto**.
2. Llámelo `comesa-qc`. Google Analytics no es necesario: desactívelo y pulse **Crear proyecto**.

### 2.2 Registrar la app Android y descargar `google-services.json`
1. En la portada del proyecto, pulse el ícono de **Android**.
2. Nombre del paquete: **`pe.comesa.comesa_qc`** (exacto; el APK se compila con ese nombre). Apodo: `COMESA QC`. Deje el SHA-1 vacío.
3. Pulse **Registrar app → Descargar google-services.json** y guarde el archivo.
4. Omita los pasos «Agregar SDK» y «Ejecutar app»: el workflow ya los resuelve. Pulse **Ir a la consola**.

### 2.3 Credencial segura del backend (cuenta de servicio)
1. En Firebase, abra ⚙ **Configuración del proyecto → Cuentas de servicio → Generar nueva clave privada → Generar clave**. Se descargará un JSON con `"type": "service_account"`.
2. Verifique en ⚙ **Configuración del proyecto → Cloud Messaging** que **API de Firebase Cloud Messaging (V1)** figure como *Habilitada*. Si no, use el menú ⋮ → *Administrar API en Google Cloud Console → Habilitar*.
3. En Apps Script, abra ⚙ **Configuración del proyecto → Propiedades del script → Agregar propiedad del script**:
   - Propiedad: `FCM_SERVICE_ACCOUNT`.
   - Valor: abra el JSON del paso 1 con el Bloc de notas y pegue **todo** su contenido, de `{` a `}`.
   - Pulse **Guardar propiedades del script**.
4. En el editor, seleccione **`verificarFCM`** y pulse **Ejecutar**. Debe mostrar `OK: credenciales válidas. Proyecto Firebase: comesa-qc … Disparador cada 5 min: activo`.

> **Seguridad:** la clave privada vive solo en las propiedades del script (servidor de Google). El APK no la contiene. `google-services.json` no es secreto (solo identifica el proyecto), pero se maneja como secreto de GitHub para no publicarlo.
> **No suba nunca** el JSON de la cuenta de servicio a GitHub ni lo envíe por chat. Si se filtra, bórrelo en *Cuentas de servicio → Administrar permisos → Claves* y genere otro.

### 2.4 Comprobación de punta a punta (después de instalar el APK, sección 4)
1. Abra COMESA QC en cada celular y **acepte el permiso de notificaciones**. En *Ajustes* debe decir «Permiso de notificaciones: Permitidas».
2. **Cierre la app** (deslícela fuera de recientes).
3. En Apps Script ejecute **`enviarNotificacionDePrueba`**. Envía un push **real** al topic con la solicitud más reciente del Excel. A los pocos segundos debe aparecer «COMESA QC (prueba de configuración)» en todos los celulares.
4. Pulse la notificación: se abre la app en el detalle de esa solicitud.
5. Pulse un aviso con la app **abierta**, otro con la app **en segundo plano** y otro con la app **cerrada**. Los tres deben abrir el detalle.
6. Prueba real: en la **copia de prueba** agregue una fila con OT, Código y CANT. En un máximo de 5 minutos llegará «COMESA QC: Nueva solicitud de liberación. OT … Código …».

**Al pulsar una notificación:** si es un aviso **individual**, se abre el **detalle** de esa solicitud. Si es un aviso **agrupado** (6 o más solicitudes nuevas en un mismo ciclo), se abre la **lista de esas solicitudes nuevas**. Ambos casos funcionan con la app abierta, en segundo plano o cerrada: los tres caminos de Android pasan por el mismo enrutador (`lib/notif_routing.dart`), cubierto por `flutter test`.

**Recuperación de envíos interrumpidos:** antes de enviar, cada solicitud se marca `ENVIANDO` y se guarda la fecha y hora de inicio (`ENVIO_INICIO`) y el estado previo (`ENVIO_PREVIO`). Si Apps Script se corta a mitad del envío, la siguiente ejecución recupera ese `ENVIANDO` una vez pasados **10 minutos**, un plazo mayor que el límite de 6 minutos de una ejecución. La solicitud vuelve a pendiente como un intento más (`REINTENTO_1` → `REINTENTO_2` → `ERROR`), así que no hay bucles. Si el primer aviso sí llegó, el reenvío lleva la misma etiqueta y Android lo reemplaza en lugar de duplicarlo. Todo ocurre bajo el bloqueo del script y solo en la base auxiliar: el Excel de PCP no se toca.

**Registro de envíos:** base auxiliar → hoja `LOG` (`FCM_OK` / `FCM_ERROR`). En `REGISTROS`, la columna `NOTIFICADO` indica el estado de cada solicitud: `ENVIANDO` en curso (con `ENVIO_INICIO`), `SI` enviado, `REINTENTO_1/2` se reintenta en el siguiente ciclo, `ERROR` tras 3 fallos, `BASE` ya existía al instalar.

**Si no llegan las notificaciones**

| Síntoma | Causa y solución |
|---|---|
| `verificarFCM` da error `invalid_grant` | El JSON no se pegó completo o la clave fue revocada. Genere otra |
| LOG `FCM_ERROR HTTP 403/404` | La API FCM V1 está deshabilitada o la cuenta de servicio es de **otro** proyecto Firebase. Ambos JSON deben ser del mismo proyecto |
| Llegan con la app abierta, pero no cerrada (Xiaomi, Huawei, Oppo, Vivo) | En Ajustes de Android → Apps → COMESA QC: active **Inicio automático** y elija **Sin restricciones** de batería. No use «Forzar detención» |
| Ajustes muestra «Bloqueadas» | Android → Apps → COMESA QC → Notificaciones → Permitir |

## 3. Generar el APK (GitHub Actions), unos 10 minutos

1. Cree un repositorio **privado** en GitHub y suba todo el contenido de esta carpeta. El archivo `.github/workflows/build-apk.yml` debe quedar en esa ruta exacta. Si el navegador omite la carpeta oculta `.github`, créela con *Add file → Create new file* y pegue el contenido.
2. **Cree el keystore de producción, una sola vez.** Es la «firma» permanente de la app: todas las versiones futuras deben firmarse con él para que los celulares acepten la actualización. Se necesita Java; `keytool` viene incluido con Java o con Android Studio.

   En **Windows (PowerShell)**:
   ```powershell
   keytool -genkeypair -v -keystore comesa-release.jks -storetype PKCS12 -alias comesa `
     -keyalg RSA -keysize 2048 -validity 10000 `
     -dname "CN=COMESA Quality Control, O=CONSORCIO METALURGICO S.A., L=Lima, C=PE"
   # Pedirá una contraseña: anótela (será KEYSTORE_PASSWORD).
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD\comesa-release.jks")) | Set-Clipboard
   # El Base64 queda copiado: péguelo en el secreto KEYSTORE_BASE64.
   ```
   En **Linux/macOS**: el mismo `keytool …`, luego `base64 -w0 comesa-release.jks` (en macOS: `base64 -i comesa-release.jks`).

   > ⚠ **Guarde `comesa-release.jks` y su contraseña en dos lugares seguros** (por ejemplo, una USB y un Drive personal privado). **Nunca** lo suba al repositorio (`.gitignore` ya bloquea `*.jks`). Si se pierde, ninguna versión nueva podrá instalarse como actualización: habría que desinstalar la app en los cinco celulares.

3. Vaya a **Settings → Secrets and variables → Actions → Secrets → New repository secret** y cree:

   | Secreto | Valor |
   |---|---|
   | `BACKEND_URL` | URL `/exec` del paso 1.5 |
   | `APP_KEY` | APP_KEY del paso 1.4 |
   | `GOOGLE_SERVICES_JSON` | contenido completo de `google-services.json` (abrirlo con el Bloc de notas y copiar todo) |
   | `KEYSTORE_BASE64` | Base64 del keystore (paso 2) |
   | `KEYSTORE_PASSWORD` | contraseña del keystore |
   | `KEY_ALIAS` | `comesa` |
   | `KEY_PASSWORD` *(opcional)* | solo si la clave tiene una contraseña distinta a la del keystore. Con `-storetype PKCS12` son la misma: no lo cree |

   Si falta alguno, el primer paso del workflow, **«Validar secretos y keystore de producción»**, se detiene y lista **exactamente** cuáles faltan. También avisa si la contraseña o el alias son incorrectos, o si el keystore es de depuración.

4. **Ejecute el workflow:** *Actions → Compilar APK → Run workflow → Run workflow*. También se ejecuta solo con cada `push` a `main`. Tarda unos 8–10 minutos.

5. **Fije la huella de la firma (recomendado, una vez):** en la primera ejecución correcta, el paso «Validar secretos…» muestra un aviso `CERT_SHA256 = …`. Créela en *Settings → Secrets and variables → Actions → **Variables** → New repository variable* con nombre `CERT_SHA256` y ese valor. Desde entonces, si alguien cambia el keystore por error, el workflow se detiene en lugar de producir un APK que no actualiza.

6. **Descargue el APK:** abra la ejecución (✔ verde) → sección **Artifacts** → **COMESA-QC-apk**. Es un zip con `COMESA-QC-v1.0.0-buildN.apk` y su `.sha256`. El resumen de la ejecución muestra el certificado y la huella SHA-256 de la firma.

> **Si ya instaló un APK anterior firmado con la clave de depuración:** desinstálelo **una sola vez** antes de instalar el primero firmado con la clave de producción, porque Android no permite cambiar de firma. Desde entonces, cada nueva versión se instala encima conservando los ajustes. El `versionCode` es el número de ejecución y siempre crece.

El workflow se detiene con la causa exacta si falla cualquiera de estos pasos:
1. Secretos completos y keystore de producción válido (`tool/prepare_keystore.py`).
2. `google-services.json` corresponde a `pe.comesa.comesa_qc`.
3. Prueba de `patch_android.py` con todas las combinaciones de permisos y la firma de producción (`tool/test_patch_android.py`).
4. `flutter analyze` y `flutter test`.
5. Compilación del **APK release**.
6. **Verificación del APK compilado** (`tool/verify_apk.py`): applicationId `pe.comesa.comesa_qc`, permisos INTERNET y POST_NOTIFICATIONS, servicio FCM, canal `nuevas_solicitudes`, ícono `ic_stat_comesa` presente en el release, APK no depurable y **ninguna clave privada ni cuenta de servicio dentro del APK**.
7. **Firma de producción** con apksigner (`tool/verify_signing.py`): firma válida con esquema v2 o superior, **sin clave de depuración** y certificado idéntico al keystore de GitHub Secrets.

Solo si todo pasa se publica el artifact `COMESA-QC-apk`.

## 4. Instalación en los celulares

1. Envíe `COMESA-QC.apk` a cada inspector (WhatsApp, Drive o cable).
2. Al abrirlo, Android pedirá **permitir instalar apps de esta fuente**. Acepte e instale.
3. Abra **COMESA QC** y pulse **Permitir** cuando Android 13 o superior pida enviar notificaciones. Con eso queda suscrito al topic.
4. Si el APK se compiló con los secretos `BACKEND_URL` y `APP_KEY`, ya está conectado. Si no, vaya a *Ajustes* (⚙), pegue URL y clave y pulse **GUARDAR Y PROBAR**.

## Reglas de protección del Excel (implementadas y probadas)

- **Lista blanca:** solo se escriben CANTIDAD LIBERADA, CANTIDAD OBSERVADA, ESTADO, FECHA LIBERADO, HORA LIBERADA, LIBERADO POR y OBSERVACION, celda por celda.
- **PESO LIBERADO:** nunca se escribe un valor. Si la fila ya tiene la fórmula `=IFERROR(IF(N*K=0,"",N*K),"")`, se recalcula sola. Si es una fila nueva sin fórmula, se replica la fórmula de la fila superior.
- **Celdas con fórmula:** nunca se sobrescriben (por ejemplo, FECHA LIBERADO en filas antiguas con `=IF(A="","",A)`).
- **Sin operaciones destructivas:** el código no contiene borrado, limpieza ni inserción de filas, columnas u hojas, ni reescritura de filas completas.
- **Encabezados dinámicos:** se leen en cada operación. Si una columna de Calidad cambia de nombre, la escritura se **bloquea** y la app lo informa. Las columnas nuevas de PCP se muestran solas.
- **Identificación sin columnas ID:** se usa una huella (FECHA, SOLICITADO POR, OT, ÍTEM, CÓDIGO, DESCRIPCIÓN, CANT) más un ID interno en la base auxiliar. Resiste ordenamientos e inserciones. Si hay filas idénticas que cambiaron de posición, **no escribe** y pide revisión.
- **Concurrencia:** si otro inspector registró antes sobre la misma solicitud, se rechaza el guardado y se pide actualizar.
- **Verificación posterior:** tras cada escritura se compara la fila completa. Cualquier cambio fuera de la lista blanca queda en el historial como `ALERTA_INTEGRIDAD`.

Para repetir las pruebas: `node backend/test/run_tests.js datos.json`, generando `datos.json` con `python3 backend/test/export_xlsx.py Excel.xlsx datos.json`.
