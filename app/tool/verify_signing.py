"""Verifica la firma del APK release con apksigner (GitHub Actions).

- Localiza apksigner en la versión estable más reciente de build-tools que lo tenga.
- Muestra la salida COMPLETA de apksigner si falla (no se oculta tras un grep).
- Exige: firma válida, esquema v2 o superior, certificado de producción (no "Android Debug")
  y que coincida con el keystore de GitHub Secrets (KEYSTORE_CERT_SHA256).
- Publica el resumen en la página de la ejecución.
Uso: python3 tool/verify_signing.py ruta/app-release.apk
"""
import glob
import os
import re
import subprocess
import sys

apk = sys.argv[1]


def fallar(msg):
    for linea in msg.splitlines():
        print("::error::" + linea)
    sys.exit(1)


def version_key(path):
    v = path.split(os.sep)[-2]
    nums = [int(x) for x in re.findall(r"\d+", v)]
    estable = 0 if re.search(r"rc|alpha|beta|preview", v, re.I) else 1
    return (estable, nums)


def buscar_apksigner():
    raices = [os.environ.get(k) for k in ("ANDROID_HOME", "ANDROID_SDK_ROOT")] + ["/usr/local/lib/android/sdk"]
    cands = []
    for r in filter(None, raices):
        cands += [p for p in glob.glob(os.path.join(r, "build-tools", "*", "apksigner")) if os.access(p, os.X_OK)]
    if not cands:
        fallar("No se encontró apksigner en build-tools (ANDROID_HOME=%s)." % os.environ.get("ANDROID_HOME"))
    return sorted(set(cands), key=version_key)[-1]


if not os.path.isfile(apk):
    fallar("No existe el APK: " + apk)

A = buscar_apksigner()
ver = subprocess.run([A, "--version"], capture_output=True, text=True)
print("apksigner:", A, "versión", (ver.stdout or ver.stderr).strip())

r = subprocess.run([A, "verify", "--verbose", "--print-certs", apk], capture_output=True, text=True)
salida = r.stdout + ("\n" + r.stderr if r.stderr.strip() else "")
print("----- apksigner verify -----\n" + salida.strip() + "\n----------------------------")
if r.returncode != 0:
    fallar("apksigner: la firma del APK NO es válida (código %d). Ver salida arriba." % r.returncode)

esquemas = dict(re.findall(r"Verified using (v[\d.]+) scheme[^:]*:\s*(true|false)", salida))
check_v2 = any(esquemas.get(v) == "true" for v in ("v2", "v3", "v3.1", "v4"))
# Rótulo del firmante variable según la versión de apksigner: "Signer #1", "Signer (minSdkVersion=…)", etc.
dns = re.findall(r"certificate DN:\s*(.+)", salida)
shas = {h.lower() for h in re.findall(r"certificate SHA-256 digest:\s*([0-9a-fA-F]{64})", salida)}

if not shas:
    fallar("apksigner no informó ningún certificado SHA-256.")
if not check_v2:
    fallar("El APK no está firmado con el esquema v2 o superior (esquemas: %s)." % esquemas)
if any("CN=Android Debug" in d for d in dns):
    fallar("El APK está firmado con la clave de DEPURACIÓN. Revise los secretos KEYSTORE_*.")

esperada = (os.environ.get("KEYSTORE_CERT_SHA256") or "").lower()
if not esperada:
    fallar("Falta KEYSTORE_CERT_SHA256 (lo exporta tool/prepare_keystore.py).")
if shas != {esperada}:
    fallar("El certificado del APK no coincide con el keystore de producción.\n  Keystore: %s\n  APK:      %s"
           % (esperada, ", ".join(sorted(shas))))

resumen = ("### Firma del APK\n\n| Campo | Valor |\n|---|---|\n"
           "| Certificado | %s |\n| SHA-256 | `%s` |\n| Esquemas | %s |\n"
           % (dns[0] if dns else "?", esperada, ", ".join("%s=%s" % kv for kv in sorted(esquemas.items()))))
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
        f.write(resumen)
print("Firma de producción verificada: %s" % esperada)
