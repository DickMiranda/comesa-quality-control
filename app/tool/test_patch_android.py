"""Prueba patch_android.py con todas las combinaciones de permisos (se ejecuta en CI y localmente).
Uso: python3 tool/test_patch_android.py"""
import os, shutil, tempfile
TOOL = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
shutil.copytree(TOOL, os.path.join(tmp, "tool"))
os.makedirs(os.path.join(tmp, "android", "app", "src", "main"))
open(os.path.join(tmp, "android", "settings.gradle"), "w").write(
    'plugins {\n    id "dev.flutter.flutter-plugin-loader" version "1.0.0"\n    id "org.jetbrains.kotlin.android" version "1.8.22" apply false\n}\n')
open(os.path.join(tmp, "android", "app", "build.gradle"), "w").write(
    'plugins {\n    id "com.android.application"\n}\n\nandroid {\n    buildTypes {\n        release {\n            signingConfig = signingConfigs.debug\n        }\n    }\n}\n')
os.chdir(tmp)
import subprocess, re, sys
M = "android/app/src/main/AndroidManifest.xml"
P_I = '    <uses-permission android:name="android.permission.INTERNET"/>\n'
P_P = '    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n'
CANAL_OK = '        <meta-data android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="nuevas_solicitudes"/>\n'
CANAL_MAL = '        <meta-data android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="otro"/>\n'
def mk(perms, meta):
    open(M, "w").write('<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n' + perms +
      '    <application\n        android:label="comesa_qc">\n' + meta + '    </application>\n</manifest>\n')
ok = True
for nombre, perms, meta, espera_ok in [
    ("ninguno", "", "", True), ("solo INTERNET", P_I, "", True), ("solo POST_NOTIFICATIONS", P_P, "", True),
    ("ambos + canal correcto", P_I + P_P, CANAL_OK, True), ("POST antes que INTERNET", P_P + P_I, "", True),
    ("canal con valor incorrecto", P_I + P_P, CANAL_MAL, False)]:
    mk(perms, meta)
    r1 = subprocess.run([sys.executable, "tool/patch_android.py"], capture_output=True, text=True)
    r2 = subprocess.run([sys.executable, "tool/patch_android.py"], capture_output=True, text=True)
    s = open(M).read()
    cuentas = [len(re.findall(x, s)) for x in ("permission.INTERNET", "POST_NOTIFICATIONS", "default_notification_channel_id", "default_notification_icon", "default_notification_color", "android:scheme=\"https\"")]
    exito = r1.returncode == 0 and r2.returncode == 0 and cuentas == [1]*6
    bien = exito == espera_ok
    ok &= bien
    print(("✔" if bien else "✘"), nombre, "| exit", r1.returncode, r2.returncode, "| conteos", cuentas,
          "" if r1.returncode == 0 else "| " + (r1.stderr or r1.stdout).strip().splitlines()[-1])
# <queries> existente de Flutter (PROCESS_TEXT) no impide agregar VIEW https; no se duplica
open(M, "w").write('<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n    <application android:label="x">\n    </application>\n'
  '    <queries>\n        <intent>\n            <action android:name="android.intent.action.PROCESS_TEXT"/>\n            <data android:mimeType="text/plain"/>\n        </intent>\n    </queries>\n</manifest>\n')
r = [subprocess.run([sys.executable, "tool/patch_android.py"], capture_output=True, text=True).returncode for _ in range(2)]
s = open(M).read()
cond = r == [0, 0] and s.count('android:scheme="https"') == 1 and "PROCESS_TEXT" in s
print(("✔" if cond else "✘"), "queries: VIEW https agregado una sola vez y se conserva PROCESS_TEXT")
ok &= cond
# Firma: release usa SOLO la configuración de producción y el keystore viene de KEYSTORE_PATH
g = open("android/app/build.gradle").read()
rel = re.search(r"buildTypes\s*\{[\s\S]*?release\s*\{([\s\S]*?)\}", g).group(1)
for cond, msg in [
    ("signingConfig = signingConfigs.release" in rel, "release firma con signingConfigs.release"),
    ("signingConfigs.debug" not in g, "no queda ninguna referencia a la clave debug"),
    ('System.getenv("KEYSTORE_PATH")' in g and "comesa-release.jks" not in g, "keystore desde KEYSTORE_PATH (fuera del repositorio)"),
    (g.count("signingConfigs {") == 1, "bloque signingConfigs único tras 2 ejecuciones"),
]:
    print(("✔" if cond else "✘"), "firma:", msg)
    ok &= cond
print("TODOS OK" if ok else "HAY FALLOS")
sys.exit(0 if ok else 1)
