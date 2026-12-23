"""Ajusta la carpeta android/ generada por `flutter create` (se ejecuta en GitHub Actions).

- Nombre visible "COMESA QC", permisos de Internet y notificaciones.
- minSdk 23, Kotlin 1.9.24 (requerido por Firebase).
- Plugin google-services solo si existe android/app/google-services.json.
- Firma de release con keystore propio si se entrega por secretos (para poder actualizar el APK).
- Íconos COMESA QC.
"""
import os
import re
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
A = os.path.join(ROOT, "android")


def edit(path, fn):
    with open(path, encoding="utf-8") as f:
        s = f.read()
    n = fn(s)
    with open(path, "w", encoding="utf-8") as f:
        f.write(n)
    print("patched", os.path.relpath(path, ROOT))


def first(*paths):
    for p in paths:
        if os.path.exists(p):
            return p
    sys.exit("No se encontró: " + " | ".join(paths))


# 1) AndroidManifest
man = os.path.join(A, "app", "src", "main", "AndroidManifest.xml")


PERMISOS = ("android.permission.INTERNET", "android.permission.POST_NOTIFICATIONS")
META_FCM = (
    ("com.google.firebase.messaging.default_notification_channel_id", 'android:value="nuevas_solicitudes"'),
    ("com.google.firebase.messaging.default_notification_icon", 'android:resource="@drawable/ic_stat_comesa"'),
    ("com.google.firebase.messaging.default_notification_color", 'android:resource="@color/comesa_verde"'),
)


def tiene_permiso(s, perm):
    return re.search(r'<uses-permission[^>]*android:name="%s"' % re.escape(perm), s) is not None


def tiene_meta(s, nombre):
    return re.search(r'<meta-data[^>]*android:name="%s"' % re.escape(nombre), s) is not None


def p_manifest(s):
    s = re.sub(r'android:label="[^"]*"', 'android:label="COMESA QC"', s, count=1)
    # Cada permiso se comprueba e inserta POR SEPARADO (nunca se asume que ambos estén o falten juntos).
    for perm in PERMISOS:
        if not tiene_permiso(s, perm):
            m = re.search(r'^([ \t]*)<application\b', s, re.M)
            if not m:
                sys.exit("AndroidManifest sin <application>")
            s = s[:m.start()] + '%s<uses-permission android:name="%s"/>\n' % (m.group(1), perm) + s[m.start():]
            print("  + permiso", perm)
    # Cada meta-data de FCM también por separado, dentro de <application>.
    for nombre, attr in META_FCM:
        if not tiene_meta(s, nombre):
            m = re.search(r'^([ \t]*)</application>', s, re.M)
            if not m:
                sys.exit("AndroidManifest sin </application>")
            ind = m.group(1) + "    "
            s = s[:m.start()] + '%s<meta-data android:name="%s"\n%s    %s/>\n' % (ind, nombre, ind, attr) + s[m.start():]
            print("  + meta-data", nombre)
    return s


QUERY_VIEW = ('    <!-- url_launcher (v1.3.0): permite abrir el Excel oficial de PCP en el navegador / Google Sheets -->\n'
              '    <queries>\n'
              '        <intent>\n'
              '            <action android:name="android.intent.action.VIEW"/>\n'
              '            <data android:scheme="https"/>\n'
              '        </intent>\n'
              '    </queries>\n')


def tiene_query_view(s):
    for q in re.findall(r'<queries>[\s\S]*?</queries>', s):
        if 'android.intent.action.VIEW' in q and 'android:scheme="https"' in q:
            return True
    return False


def p_queries(s):
    if not tiene_query_view(s):
        m = re.search(r'^</manifest>', s, re.M)
        if not m:
            sys.exit("AndroidManifest sin </manifest>")
        s = s[:m.start()] + QUERY_VIEW + s[m.start():]
        print("  + <queries> VIEW https (url_launcher)")
    return s


def verificar_manifest(s):
    faltan = [p for p in PERMISOS if not tiene_permiso(s, p)] + [n for n, _ in META_FCM if not tiene_meta(s, n)]
    for n, attr in META_FCM:
        bloque = re.search(r'<meta-data[^>]*android:name="%s"[^>]*>' % re.escape(n), s)
        if bloque and attr not in bloque.group(0):
            faltan.append(n + " (valor incorrecto)")
    if not tiene_query_view(s):
        faltan.append("<queries> VIEW https")
    if faltan:
        sys.exit("ERROR AndroidManifest incompleto: " + ", ".join(faltan))
    print("  verificado: INTERNET, POST_NOTIFICATIONS, canal, ícono y color FCM, <queries> https")


edit(man, p_manifest)
edit(man, p_queries)
verificar_manifest(open(man, encoding='utf-8').read())

# 2) settings.gradle(.kts): plugin google-services + Kotlin 1.9.24
settings = first(os.path.join(A, "settings.gradle"), os.path.join(A, "settings.gradle.kts"))
kts = settings.endswith(".kts")


def p_settings(s):
    s = re.sub(r'(id[ (]"org\.jetbrains\.kotlin\.android"\)? version )"1\.[0-8]\.\d+"', r'\g<1>"1.9.24"', s)
    if "com.google.gms.google-services" not in s:
        line = ('    id("com.google.gms.google-services") version "4.4.2" apply false\n' if kts
                else '    id "com.google.gms.google-services" version "4.4.2" apply false\n')
        s = re.sub(r'(plugins\s*\{\s*\n(?:.*\n)*?)(\})', lambda m: m.group(1) + line + m.group(2), s, count=1)
    return s


edit(settings, p_settings)

# 3) app/build.gradle(.kts)
app = first(os.path.join(A, "app", "build.gradle"), os.path.join(A, "app", "build.gradle.kts"))
akts = app.endswith(".kts")


def p_app(s):
    s = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 23", s)
    s = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 23", s)
    # Firma de PRODUCCIÓN obligatoria para release: el keystore llega por GitHub Secrets a
    # $RUNNER_TEMP (KEYSTORE_PATH), nunca al repositorio. Sin keystore, Gradle detiene la
    # compilación release ("missing required property storeFile"): no hay respaldo con clave debug.
    if akts:
        signing = '''
    signingConfigs {
        create("release") {
            val ksPath = System.getenv("KEYSTORE_PATH")
            if (!ksPath.isNullOrEmpty() && file(ksPath).exists()) {
                storeFile = file(ksPath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }
'''
        s = re.sub(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
                   'signingConfig = signingConfigs.getByName("release")', s)
        gms = '    id("com.google.gms.google-services")\n'
    else:
        signing = '''
    signingConfigs {
        release {
            def ksPath = System.getenv("KEYSTORE_PATH")
            if (ksPath && file(ksPath).exists()) {
                storeFile = file(ksPath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }
'''
        s = re.sub(r"signingConfig\s*=?\s*signingConfigs\.debug", "signingConfig = signingConfigs.release", s)
        gms = '    id "com.google.gms.google-services"\n'
    # Desugaring (requerido por flutter_local_notifications)
    if "coreLibraryDesugaringEnabled" not in s:
        flag = "        coreLibraryDesugaringEnabled = true\n" if akts else "        coreLibraryDesugaringEnabled true\n"
        if re.search(r"compileOptions\s*\{", s):
            s = re.sub(r"(compileOptions\s*\{\s*\n)", lambda m: m.group(1) + flag, s, count=1)
        else:
            s = re.sub(r"(\nandroid\s*\{\s*\n)", lambda m: m.group(1) + "    compileOptions {\n" + flag + "    }\n", s, count=1)
        dep = ('\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")\n}\n' if akts
               else '\ndependencies {\n    coreLibraryDesugaring "com.android.tools:desugar_jdk_libs:2.0.4"\n}\n')
        s = s.rstrip() + "\n" + dep
    if "signingConfigs {" not in s:
        s = s.replace("    buildTypes {", signing + "\n    buildTypes {", 1)
    # Firebase solo si el workflow colocó android/app/google-services.json
    if os.path.exists(os.path.join(A, "app", "google-services.json")) and "com.google.gms.google-services" not in s:
        s = re.sub(r'(\n\s*id[ (]"com\.android\.application"\)?[^\n]*\n)', lambda m: m.group(1) + gms, s, count=1)
        print("  Firebase habilitado (google-services.json encontrado)")
    return s


edit(app, p_app)

# 4) Íconos
icons = os.path.join(ROOT, "tool", "icons")
res = os.path.join(A, "app", "src", "main", "res")
for d in os.listdir(icons):
    dst = os.path.join(res, d)
    os.makedirs(dst, exist_ok=True)
    for n in ("ic_launcher.png", "ic_launcher_round.png"):
        if os.path.exists(os.path.join(icons, d, n)):
            shutil.copy(os.path.join(icons, d, n), os.path.join(dst, n))
# v1.9.0 · Ícono adaptativo (Android 8+) y monocromo (íconos temáticos de Android 13+), generados por tool/generar_icono.py.
adaptativo = os.path.join(ROOT, "tool", "icons_adaptativo")
if os.path.isdir(adaptativo):
    for d in os.listdir(adaptativo):
        dst = os.path.join(res, d)
        os.makedirs(dst, exist_ok=True)
        for n in os.listdir(os.path.join(adaptativo, d)):
            shutil.copy(os.path.join(adaptativo, d, n), os.path.join(dst, n))
notif = os.path.join(ROOT, "tool", "notif_icons")
for d in os.listdir(notif):
    dst = os.path.join(res, d)
    os.makedirs(dst, exist_ok=True)
    shutil.copy(os.path.join(notif, d, "ic_stat_comesa.png"), os.path.join(dst, "ic_stat_comesa.png"))
os.makedirs(os.path.join(res, "values"), exist_ok=True)
with open(os.path.join(res, "values", "comesa_colors.xml"), "w", encoding="utf-8") as f:
    f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="comesa_verde">#2E9E5B</color>\n</resources>\n')
os.makedirs(os.path.join(res, "raw"), exist_ok=True)
with open(os.path.join(res, "raw", "keep.xml"), "w", encoding="utf-8") as f:
    f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources xmlns:tools="http://schemas.android.com/tools"\n'
            '    tools:keep="@drawable/ic_stat_comesa,@color/comesa_verde,@mipmap/ic_launcher" />\n')
print("icons + notificaciones ok")
