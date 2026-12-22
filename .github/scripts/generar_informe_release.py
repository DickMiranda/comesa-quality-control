#!/usr/bin/env python3
"""COMESA QC · genera el informe de verificación de firma, las notas y el historial de una Release de APK.

Lo invoca .github/workflows/build-apk.yml solo con publicar_release=borrador. Solo procesa TEXTO ya producido por los pasos de
verificación del workflow: no lee secretos, no lee el keystore y no imprime contraseñas.

Entradas (archivos generados por el workflow con `tee`):
  --apksigner-log   salida de tool/verify_signing.py (incluye 'apksigner verify --print-certs')
  --verify-log      salida de tool/verify_apk.py
  --test-log        salida de `flutter test`
  --releases-json   respuesta de `gh api repos/OWNER/REPO/releases` (lista de releases existentes; puede ser [])
Salidas:
  INFORME-FIRMA-<tag>.md      informe de integridad y firma (adjunto a la Release)
  NOTAS-<tag>.md              cuerpo de la Release (resumen + historial)
  HISTORIAL-VERSIONES.md      tabla acumulada de todas las versiones publicadas (adjunto a la Release)
Código de salida distinto de 0 si algo no cumple: el workflow NO debe publicar.
"""
import argparse, hashlib, json, os, re, sys

p = argparse.ArgumentParser()
p.add_argument("--apk", required=True)
p.add_argument("--tag", required=True)
p.add_argument("--version", required=True)           # 1.9.0
p.add_argument("--build", type=int, required=True)   # versionCode
p.add_argument("--commit", required=True)
p.add_argument("--run-url", required=True)
p.add_argument("--flutter", required=True)
p.add_argument("--cert-esperado", required=True)     # huella de producción (variable CERT_SHA256)
p.add_argument("--apksigner-log", required=True)
p.add_argument("--verify-log", required=True)
p.add_argument("--test-log", required=True)
p.add_argument("--releases-json", required=True)
p.add_argument("--fecha", required=True)             # AAAA-MM-DD HH:MM UTC
p.add_argument("--salida", required=True)
a = p.parse_args()


def fallar(m):
    print("::error::" + m)
    sys.exit(1)


def leer(ruta):
    with open(ruta, encoding="utf-8", errors="replace") as f:
        return f.read()


# ---- integridad
h = hashlib.sha256()
with open(a.apk, "rb") as f:
    for bloque in iter(lambda: f.read(1 << 20), b""):
        h.update(bloque)
sha_apk = h.hexdigest()
tam = os.path.getsize(a.apk)
nombre_apk = os.path.basename(a.apk)

# ---- firma (todo se extrae del log real de apksigner, no se reescribe)
firma = leer(a.apksigner_log)
esquemas = dict(re.findall(r"Verified using (v[\d.]+) scheme[^:]*:\s*(true|false)", firma))
shas = {x.lower() for x in re.findall(r"certificate SHA-256 digest:\s*([0-9a-fA-F]{64})", firma)}
dns = re.findall(r"certificate DN:\s*(.+)", firma)
esperado = re.sub(r"[^0-9a-f]", "", a.cert_esperado.lower())
if len(esperado) != 64:
    fallar("CERT_SHA256 no está definido o no es una huella SHA-256 válida: la Release exige huella fija.")
if shas != {esperado}:
    fallar("El certificado del APK no coincide con la huella de producción esperada. No se publica.")
if not any(esquemas.get(v) == "true" for v in ("v2", "v3", "v3.1", "v4")):
    fallar("El APK no tiene firma v2 o superior.")
if any("Android Debug" in d for d in dns):
    fallar("El APK está firmado con clave de depuración. No se publica.")

# ---- pruebas y verificación de contenido
m = re.findall(r"\+(\d+)(?:\s+~\d+)?(?:\s+-\d+)?:\s+All tests passed", leer(a.test_log))
pruebas = int(m[-1]) if m else None
if pruebas is None:
    fallar("No se encontró «All tests passed» en el registro de pruebas.")
verif = leer(a.verify_log).strip().splitlines()
verif_ok = [l for l in verif if l.strip().startswith(("OK", "[OK", "✓", "✔"))] or verif[-12:]

# ---- historial previo
try:
    previas = json.loads(leer(a.releases_json) or "[]")
except ValueError:
    fallar("El listado de Releases no es JSON válido.")
filas, build_max = [], 0
for r in previas:
    tag = r.get("tag_name", "")
    apk = next((x["name"] for x in r.get("assets", []) if x["name"].endswith(".apk")), "")
    mb = re.search(r"build(\d+)", apk)
    b = int(mb.group(1)) if mb else 0
    build_max = max(build_max, b)
    if tag == a.tag:
        fallar("Ya existe una Release con la etiqueta %s: no se sobrescribe." % a.tag)
    filas.append((tag, b, (r.get("published_at") or r.get("created_at") or "")[:10], "borrador" if r.get("draft") else "publicada", apk))
if a.build <= build_max:
    fallar("versionCode %d no supera el de la última Release (%d): Android rechazaría la actualización." % (a.build, build_max))

filas.append((a.tag, a.build, a.fecha[:10], "esta", nombre_apk))
filas.sort(key=lambda x: x[1], reverse=True)

hist = ["# Historial de versiones instalables de COMESA QC", "",
        "Generado automáticamente al publicar %s. El versionCode debe crecer siempre para que Android permita actualizar sin desinstalar." % a.tag, "",
        "| Etiqueta | versionCode | Fecha | Estado | APK |", "|---|---|---|---|---|"]
hist += ["| %s | %d | %s | %s | `%s` |" % f for f in filas]
open(os.path.join(a.salida, "HISTORIAL-VERSIONES.md"), "w", encoding="utf-8").write("\n".join(hist) + "\n")

informe = ["# Informe de verificación · %s" % a.tag, "",
           "## Identificación", "",
           "| Campo | Valor |", "|---|---|",
           "| APK | `%s` |" % nombre_apk, "| Versión | %s |" % a.version, "| versionCode | %d |" % a.build,
           "| Commit | `%s` |" % a.commit, "| Compilación | %s |" % a.run_url, "| Fecha (UTC) | %s |" % a.fecha,
           "| Flutter | %s |" % a.flutter, "",
           "## Integridad", "",
           "| Campo | Valor |", "|---|---|", "| SHA-256 del APK | `%s` |" % sha_apk, "| Tamaño | %d bytes |" % tam, "",
           "Verificación en Windows: `Get-FileHash -Algorithm SHA256 %s`. En Linux: `sha256sum %s`." % (nombre_apk, nombre_apk), "",
           "## Firma (certificado original de producción)", "",
           "| Campo | Valor |", "|---|---|",
           "| Certificado | %s |" % (dns[0] if dns else "?"),
           "| SHA-256 del certificado | `%s` |" % esperado,
           "| Coincide con la huella de producción fijada | **Sí** (la publicación se aborta si no coincide) |",
           "| Esquemas verificados | %s |" % ", ".join("%s=%s" % kv for kv in sorted(esquemas.items())), "",
           "Comprobación manual del certificado: `keytool -printcert -jarfile %s` (debe mostrar la misma huella SHA256)." % nombre_apk, "",
           "<details><summary>Salida completa de apksigner</summary>", "", "```", firma.strip(), "```", "", "</details>", "",
           "## Contenido del APK", "", "```"] + [l.rstrip() for l in verif_ok[-30:]] + ["```", "",
           "## Pruebas automáticas", "", "`flutter test`: %d pruebas superadas." % pruebas, "",
           "## Actualización sin perder datos", "",
           "Android conserva los datos de la app al actualizar si coinciden: (1) el paquete `pe.comesa.comesa_qc`, (2) el certificado de arriba y (3) un versionCode mayor que el instalado.",
           "Esta versión usa versionCode %d (la anterior publicada: %d). **No desinstale la app.** Si Android informa conflicto de firma, detenerse y no desinstalar." % (a.build, build_max), ""]
open(os.path.join(a.salida, "INFORME-FIRMA-%s.md" % a.tag), "w", encoding="utf-8").write("\n".join(informe))

notas = ["COMESA QC %s · APK firmado con el certificado original de producción." % a.version, "",
         "| | |", "|---|---|", "| versionCode | %d |" % a.build, "| Commit | `%s` |" % a.commit,
         "| SHA-256 del APK | `%s` |" % sha_apk, "| Certificado SHA-256 | `%s` |" % esperado, "| Compilación | %s |" % a.run_url, "",
         "Adjuntos: el APK, su archivo `.sha256`, el informe de verificación de firma y el historial de versiones.", "",
         "**Instalar sobre la versión anterior, sin desinstalar.** Probar primero en un teléfono de prueba."]
open(os.path.join(a.salida, "NOTAS-%s.md" % a.tag), "w", encoding="utf-8").write("\n".join(notas) + "\n")
print("Informe generado: %s · SHA-256 %s · %d pruebas · build %d (anterior %d)" % (a.tag, sha_apk, pruebas, a.build, build_max))
