"""Verifica el APK release ya compilado (se ejecuta en GitHub Actions después de `flutter build apk`).

Comprueba, sobre el binario final (no sobre el código fuente):
  1. Manifest: INTERNET, POST_NOTIFICATIONS, servicio FCM y meta-data de canal/ícono/color.
  2. El recurso drawable/ic_stat_comesa existe en el APK (no lo eliminó el shrink de release).
  3. El código compilado contiene el canal de alta prioridad "nuevas_solicitudes".
  4. El APK no es depurable.
  5. NO hay claves privadas ni cuentas de servicio dentro del APK.
Uso: python3 tool/verify_apk.py ruta/app-release.apk   (requiere aapt2 del Android SDK)
"""
import glob
import os
import re
import subprocess
import sys
import zipfile

apk = sys.argv[1]
errores, oks = [], []


def check(cond, msg):
    (oks if cond else errores).append(msg)


def aapt2():
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or "/usr/local/lib/android/sdk"
    cands = sorted(glob.glob(os.path.join(sdk, "build-tools", "*", "aapt2")),
                   key=lambda p: [int(x) if x.isdigit() else 0 for x in re.split(r"[.\-]", p.split(os.sep)[-2])])
    if not cands:
        sys.exit("ERROR: no se encontró aapt2 en el Android SDK")
    return cands[-1]


A = aapt2()
xml = subprocess.run([A, "dump", "xmltree", "--file", "AndroidManifest.xml", apk], capture_output=True, text=True, check=True).stdout
res = subprocess.run([A, "dump", "resources", apk], capture_output=True, text=True, check=True).stdout

# 0. applicationId fijo: debe ser siempre el mismo para que los celulares acepten actualizaciones
check(re.search(r'A: package="pe\.comesa\.comesa_qc"', xml) is not None, "applicationId = pe.comesa.comesa_qc")

# 1. Permisos (cada uno por separado) y servicio FCM
for perm in ("android.permission.INTERNET", "android.permission.POST_NOTIFICATIONS"):
    patron = r'E: uses-permission[^\n]*\n\s*A: [^\n]*:name\(0x01010003\)="%s"' % re.escape(perm)
    check(re.search(patron, xml) is not None, "permiso " + perm)
check("com.google.firebase.messaging.FirebaseMessagingService" in xml, "servicio FirebaseMessagingService en el manifest")
check("com.google.firebase.messaging.default_notification_channel_id" in xml, "meta-data canal por defecto")


def meta(nombre):
    """Devuelve el bloque de atributos del <meta-data> con ese nombre."""
    i = xml.find('"%s"' % nombre)
    return xml[i:i + 400] if i >= 0 else ""


canal = meta("com.google.firebase.messaging.default_notification_channel_id")
check('"nuevas_solicitudes"' in canal, "canal por defecto = nuevas_solicitudes")

# 2. Ícono de notificación: el meta-data apunta a un id que en la tabla de recursos es drawable/ic_stat_comesa
icono = meta("com.google.firebase.messaging.default_notification_icon")
m = re.search(r"@0x([0-9a-fA-F]{8})", icono)
ids_icono = set(re.findall(r"resource 0x([0-9a-fA-F]{8}) drawable/ic_stat_comesa", res))
check(bool(ids_icono), "recurso drawable/ic_stat_comesa presente en el APK release")
check(m is not None and m.group(1).lower() in {x.lower() for x in ids_icono}, "meta-data ícono → drawable/ic_stat_comesa")
color = meta("com.google.firebase.messaging.default_notification_color")
check(re.search(r"@0x[0-9a-fA-F]{8}", color) is not None and "color/comesa_verde" in res, "meta-data color → color/comesa_verde")

# 4. No depurable
check(re.search(r'debuggable\(0x0101000f\)=(true|\(type 0x12\)0xffffffff)', xml) is None, "APK release no depurable")

# 3 y 5. Contenido binario
PROHIBIDO = [b"-----BEGIN PRIVATE KEY-----", b"-----BEGIN RSA PRIVATE KEY-----", b"-----BEGIN EC PRIVATE KEY-----",
             b'"private_key"', b'"private_key_id"', b'"type": "service_account"', b'"type":"service_account"',
             b"iam.gserviceaccount.com"]
hallazgos, canal_en_codigo = [], False
with zipfile.ZipFile(apk) as z:
    for info in z.infolist():
        n = info.filename
        if n.lower().endswith((".jks", ".keystore", ".p12", ".pem")):
            hallazgos.append(n + " (archivo de claves)")
        data = z.read(n)
        for p in PROHIBIDO:
            if p in data:
                hallazgos.append("%s contiene %r" % (n, p.decode()))
        if n.endswith("libapp.so") and b"nuevas_solicitudes" in data:
            canal_en_codigo = True
check(canal_en_codigo, "código Dart compilado (libapp.so) contiene el canal nuevas_solicitudes")
check(not hallazgos, "sin claves privadas ni cuentas de servicio en el APK")

print("\n=== Verificación del APK release: %s (%.1f MB) ===" % (os.path.basename(apk), os.path.getsize(apk) / 1e6))
for o in oks:
    print("  ✔", o)
for e in errores:
    print("  ✘", e)
for h in hallazgos:
    print("    ·", h)
if errores:
    print("\n--- Manifest (aapt2) ---\n" + xml[:6000])
    sys.exit("::error::La verificación del APK falló")
print("APK verificado.")
