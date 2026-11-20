"""Diagnóstico del Web App de COMESA QC (se ejecuta en GitHub Actions con los secretos BACKEND_URL y APP_KEY).

Consulta el backend DESPLEGADO (el mismo que usa la app Android) y muestra:
  modo (PRUEBA/PRODUCCION), hoja, filas, columnas de Calidad, últimas solicitudes y pendientes.
No imprime la URL ni la clave. Usa acciones de lectura (ping, diagnostico, data, historial).
"""
import json
import os
import sys
import urllib.parse
import urllib.request

URL = (os.environ.get("BACKEND_URL") or "").strip()
KEY = (os.environ.get("APP_KEY") or "").strip()
faltan = [n for n, v in (("BACKEND_URL", URL), ("APP_KEY", KEY)) if not v]
if faltan:
    sys.exit("::error::Faltan secretos: " + ", ".join(faltan))
print("URL del backend termina en /exec:", URL.endswith("/exec"), "| host:", urllib.parse.urlparse(URL).netloc)


def get(action, **extra):
    q = urllib.parse.urlencode({"action": action, "key": KEY, **extra})
    req = urllib.request.Request(URL + ("&" if "?" in URL else "?") + q, headers={"User-Agent": "COMESA-QC-diagnostico"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            body = r.read().decode("utf-8")
            status = r.status
    except Exception as e:
        return None, "ERROR DE RED/HTTP: %s" % e
    if not body.lstrip().startswith("{"):
        return None, "RESPUESTA NO JSON (HTTP %s): %s" % (status, body[:300].replace(KEY, "***"))
    return json.loads(body), None


resumen = {}
for action in ("ping", "diagnostico"):
    j, err = get(action)
    if err:
        print("::error::%s → %s" % (action, err))
        sys.exit(1)
    if not j.get("ok"):
        print("::error::%s → %s: %s" % (action, j.get("code"), j.get("message")))
        sys.exit(1)
    resumen[action] = j

p, dg = resumen["ping"], resumen["diagnostico"]
print("\n=== PING ===")
print("versión backend:", p.get("version"), "| MODO:", p.get("modo"), "| hora servidor:", p.get("serverTime"))
print("\n=== DIAGNÓSTICO ===")
if dg.get("archivo"):
    aid = dg.get("archivoId", "")
    destino = "ORIGINAL" if aid == "1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0" else ("COPIA DE PRUEBA" if aid == "1k7WU2mX62Zs2OonfcZNHzhtA4T1DMMWqqCd7v0MRLoc" else "OTRO")
    print("archivo leído:", dg["archivo"], "| ID:", aid, "→", destino)
else:
    print("archivo leído: (el Web App desplegado es anterior a v1.1.0 y no lo informa)")
print("MODO:", dg.get("modo"), "| hoja:", dg.get("hoja"), "| fila encabezado:", dg.get("filaEncabezado"),
      "| filas con solicitudes:", dg.get("totalFilas"))
print("escritura habilitada:", dg.get("escrituraHabilitada"), "| columnas de Calidad faltantes:", dg.get("faltantesEscritura"))
print("advertencias:", dg.get("advertencias"))
if dg.get("cuota"):
    c = dg["cuota"]
    print("disparador: %s (cada %s min) | uso de cuota hoy: %.1f min de %.0f min de presupuesto" % (
        c.get("disparadores"), c.get("disparadorMinutos"), c.get("usoHoyMs", 0) / 60000, c.get("presupuestoMs", 0) / 60000))

d, err = get("data")
if err or not d.get("ok"):
    print("::error::data → %s" % (err or "%s: %s" % (d.get("code"), d.get("message"))))
    sys.exit(1)
F = d["campos"]
filas = d["filas"]
val = lambda r, c: (r["v"][F[c]] if c in F and F[c] < len(r["v"]) else "").strip()
pend_vals = [x.strip().upper() for x in d["config"]["estadosPendientes"]]
pend = [r for r in filas if r.get("id") and val(r, "ESTADO").upper() in pend_vals]
print("\n=== DATOS QUE RECIBE LA APP ===")
print("última fila leída:", d["hoja"]["ultimaFila"], "| solicitudes:", len(filas), "| con ID interno:", sum(1 for r in filas if r.get("id")),
      "| pendientes:", len(pend), "| nuevas (24 h):", sum(1 for r in filas if r.get("nuevo")),
      "| liberaciones del día (app):", d["resumen"]["liberacionesHoy"])
print("Últimas 6 solicitudes (fila | fecha | OT | código | estado):")
for r in filas[-6:]:
    print("  %s | %s | %s | %s | %s" % (r["fila"], val(r, "FECHA"), val(r, "OT"), val(r, "CODIGO"), val(r, "ESTADO")))

import time
t1 = time.time(); c1, err1 = get("cambios", base=""); t2 = time.time()
if c1 and c1.get("ok"):
    t3 = time.time(); c2, _ = get("cambios", base=c1.get("datosVersion", "")); t4 = time.time()
    print("\n=== CONSULTA INCREMENTAL (cambios) ===")
    print("completa: %d KB en %.1f s | sin cambios: %d B en %.1f s | sinCambios=%s" % (
        len(json.dumps(c1)) // 1024, t2 - t1, len(json.dumps(c2 or {})), t4 - t3, (c2 or {}).get("sinCambios")))
    c2 = c2 or {}
    print("  ok=%s code=%s base_coincide=%s cambios=%d eliminados=%d mensaje=%s" % (
        c2.get("ok"), c2.get("code"), c2.get("base") == c1.get("datosVersion"),
        len(c2.get("cambios") or []), len(c2.get("eliminados") or []), str(c2.get("message", ""))[:160]))
    for f in (c2.get("cambios") or [])[:3]:
        print("   cambio fila", f.get("fila"), "k", f.get("k"), "d", f.get("d"), "b", f.get("b"))
else:
    print("\ncambios: no disponible en este backend (%s)" % (err1 or (c1 or {}).get("code")))

h, err = get("historial", limit="5")
print("\nHistorial (últimas liberaciones desde la app):", "error " + err if err else len(h.get("items", [])))

modo = dg.get("modo")
lines = ["### Diagnóstico del backend desplegado", "", "| Dato | Valor |", "|---|---|",
         "| MODO | **%s** |" % modo, "| Hoja | %s |" % dg.get("hoja"), "| Filas leídas | %s (última fila %s) |" % (len(filas), d["hoja"]["ultimaFila"]),
         "| Pendientes | %s |" % len(pend), "| Escritura habilitada | %s |" % dg.get("escrituraHabilitada")]
if os.environ.get("GITHUB_STEP_SUMMARY"):
    open(os.environ["GITHUB_STEP_SUMMARY"], "a").write("\n".join(lines) + "\n")
if modo != "PRODUCCION":
    print("::warning::El backend desplegado está en MODO %s: lee la copia de prueba, no el Sheet original." % modo)
