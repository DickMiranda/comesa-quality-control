"""Valida TODOS los secretos del workflow y prepara el keystore de producción (GitHub Actions).

- Indica exactamente qué secreto falta (todos a la vez, antes de compilar).
- Decodifica KEYSTORE_BASE64 en $RUNNER_TEMP (fuera del repositorio; se borra al final del job).
- Comprueba con keytool: contraseña del almacén, alias, contraseña de la clave y que no sea una clave de depuración.
- Exporta KEYSTORE_PATH y KEYSTORE_CERT_SHA256 para los pasos siguientes.
Nunca imprime contraseñas ni el contenido del keystore.
"""
import base64
import binascii
import os
import re
import subprocess
import sys
import tempfile

REQUERIDOS = {
    "BACKEND_URL": "URL /exec de la implementación de Apps Script",
    "APP_KEY": "APP_KEY mostrada por instalar() en Apps Script",
    "GOOGLE_SERVICES_JSON": "contenido completo de google-services.json (Firebase)",
    "KEYSTORE_BASE64": "keystore de producción codificado en Base64 (ver README, sección 3)",
    "KEYSTORE_PASSWORD": "contraseña del keystore",
    "KEY_ALIAS": "alias de la clave dentro del keystore (por ejemplo: comesa)",
}


def env(k):
    return (os.environ.get(k) or "").strip()


def fallar(msg):
    for linea in msg.splitlines():
        print("::error::" + linea)
    sys.exit(1)


faltan = [k for k in REQUERIDOS if not env(k)]
if faltan:
    fallar("Faltan secretos en GitHub (Settings → Secrets and variables → Actions → New repository secret):\n" +
           "\n".join("  · %s — %s" % (k, REQUERIDOS[k]) for k in faltan))

# 1) Decodificar keystore (tolera saltos de línea/espacios del portapapeles de Windows)
crudo = re.sub(r"\s+", "", env("KEYSTORE_BASE64"))
try:
    datos = base64.b64decode(crudo, validate=True)
except (binascii.Error, ValueError):
    fallar("KEYSTORE_BASE64 no es Base64 válido. Vuelva a generarlo con el comando del README (sin encabezados BEGIN/END).")
if len(datos) < 500:
    fallar("KEYSTORE_BASE64 decodifica a %d bytes: no parece un keystore completo." % len(datos))

tmpdir = os.environ.get("RUNNER_TEMP") or tempfile.gettempdir()
ks = os.path.join(tmpdir, "comesa-release.jks")
with open(ks, "wb") as f:
    f.write(datos)
os.chmod(ks, 0o600)

alias = env("KEY_ALIAS")
store_pw = env("KEYSTORE_PASSWORD")
key_pw = env("KEY_PASSWORD") or store_pw


def keytool(*args):
    return subprocess.run(["keytool", *args], capture_output=True, text=True)


# 2) Contraseña del almacén y alias
r = keytool("-list", "-v", "-keystore", ks, "-alias", alias, "-storepass", store_pw)
salida = (r.stdout + r.stderr)
if r.returncode != 0:
    low = salida.lower()
    if "password was incorrect" in low or "keystore was tampered" in low or "password verification failed" in low:
        fallar("KEYSTORE_PASSWORD es incorrecta para este keystore.")
    if "does not exist" in low:
        todos = keytool("-list", "-keystore", ks, "-storepass", store_pw).stdout
        aliases = re.findall(r"^([^,\n]+),.*(?:PrivateKeyEntry|privatekeyentry)", todos, re.M)
        fallar("KEY_ALIAS='%s' no existe en el keystore. Alias disponibles: %s" % (alias, ", ".join(aliases) or "(ninguno)"))
    fallar("keytool no pudo leer el keystore: " + salida.strip().splitlines()[-1])
if "PrivateKeyEntry" not in salida:
    fallar("El alias '%s' no contiene una clave privada (PrivateKeyEntry)." % alias)

dn = (re.search(r"^Owner:\s*(.+)$", salida, re.M) or [None, ""])[1]
sha = re.search(r"SHA256:\s*([0-9A-Fa-f:]{95})", salida)
hasta = (re.search(r"until:\s*(.+)$", salida, re.M) or [None, "?"])[1]
if not sha:
    fallar("No se pudo leer la huella SHA-256 del certificado.")
huella = sha.group(1).replace(":", "").lower()
if "CN=Android Debug" in dn:
    fallar("El keystore entregado es una clave de DEPURACIÓN (CN=Android Debug). Genere un keystore de producción.")

# 3) Contraseña de la clave: -certreq necesita la clave privada (no modifica el keystore)
r = keytool("-certreq", "-keystore", ks, "-alias", alias, "-storepass", store_pw, "-keypass", key_pw,
            "-file", os.devnull)
if r.returncode != 0:
    fallar("KEY_PASSWORD (o KEYSTORE_PASSWORD si no definió KEY_PASSWORD) no abre la clave '%s'." % alias)

# 4) Huella fija opcional (variable del repositorio CERT_SHA256): protege contra cambiar la clave por error
fija = re.sub(r"[^0-9a-f]", "", env("CERT_SHA256").lower())
if fija and fija != huella:
    fallar("El keystore NO es el de producción registrado.\n  Esperado (CERT_SHA256): %s\n  Recibido:               %s\n"
           "Si cambia la clave, los celulares no podrán actualizar la app." % (fija, huella))

gh_env = os.environ.get("GITHUB_ENV")
if gh_env:
    with open(gh_env, "a") as f:
        f.write("KEYSTORE_PATH=%s\nKEYSTORE_CERT_SHA256=%s\n" % (ks, huella))

print("Secretos completos. Keystore de producción válido.")
print("  Certificado: %s" % dn)
print("  SHA-256:     %s" % huella)
print("  Vigente hasta: %s" % hasta)
if not fija:
    print("::notice::Recomendado: cree la variable del repositorio CERT_SHA256 = %s para fijar la clave de producción." % huella)
