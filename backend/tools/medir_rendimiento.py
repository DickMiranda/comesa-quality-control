"""Medición REAL de tiempos del backend de COMESA QC desplegado (solo lectura).

Se ejecuta en GitHub Actions con los secretos BACKEND_URL y APP_KEY. Nunca escribe en el Excel:
usa únicamente ping, data (carga completa) y cambios (incremental, con y sin la respuesta compartida).
No imprime la URL ni la clave. Uso: python3 backend/tools/medir_rendimiento.py [repeticiones]
"""
import json, os, statistics, sys, time, urllib.parse, urllib.request

URL = (os.environ.get("BACKEND_URL") or "").strip()
KEY = (os.environ.get("APP_KEY") or "").strip()
if not URL or not KEY:
    sys.exit("::error::Faltan secretos BACKEND_URL / APP_KEY")
N = int(sys.argv[1]) if len(sys.argv) > 1 else 5


def get(action, **extra):
    q = urllib.parse.urlencode({"action": action, "key": KEY, "app": "diagnostico", **extra})
    req = urllib.request.Request(URL + ("&" if "?" in URL else "?") + q, headers={"User-Agent": "COMESA-QC-medicion"})
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=180) as r:
        body = r.read()
    dt = time.perf_counter() - t0
    j = json.loads(body.decode("utf-8")) if body.lstrip().startswith(b"{") else {"ok": False, "raw": body[:200].decode("utf-8", "replace").replace(KEY, "***")}
    return j, dt, len(body)


def post(body):
    """POST como la app v1.7+ (Apps Script responde 302 → se sigue con GET)."""
    data = json.dumps({**body, "key": KEY, "app": "diagnostico"}).encode("utf-8")
    req = urllib.request.Request(URL, data=data, headers={"Content-Type": "text/plain; charset=utf-8", "User-Agent": "COMESA-QC-medicion"})
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=180) as r:   # urllib sigue la redirección 302 con GET
        cuerpo = r.read()
    dt = time.perf_counter() - t0
    j = json.loads(cuerpo.decode("utf-8")) if cuerpo.lstrip().startswith(b"{") else {"ok": False}
    return j, dt, len(cuerpo)


def resumen(nombre, tiempos, tam=None):
    t = sorted(tiempos)
    print("%-46s n=%d  mediana %.2f s  mín %.2f  máx %.2f%s" % (
        nombre, len(t), statistics.median(t), t[0], t[-1], "" if tam is None else "  tamaño %.0f KB" % (tam / 1024)))
    return {"mediana": round(statistics.median(t), 3), "min": round(t[0], 3), "max": round(t[-1], 3), "n": len(t)}


res = {}
p, dt, _ = get("ping")
print("versión backend:", p.get("version"), "| modo:", p.get("modo"))
res["ping"] = resumen("ping (ida y vuelta, sin leer el Excel)", [dt] + [get("ping")[1] for _ in range(N - 1)])

tiempos, tam, base = [], 0, None
for _ in range(N):
    j, dt, n = get("data")
    tiempos.append(dt); tam = n
    if not j.get("ok"):
        sys.exit("::error::data → %s %s" % (j.get("code"), j.get("message")))
filas = len(j.get("filas") or [])
res["data"] = resumen("data (carga completa del Excel)", tiempos, tam)
print("   filas enviadas:", filas)

c0, dt, n0 = get("cambios", base="")
base = c0.get("datosVersion")
res["cambios_completo"] = resumen("cambios sin base (primera carga de la app)", [dt] + [get("cambios", base="")[1] for _ in range(N - 1)], n0)

t_comp, t_fresco, comp_hits = [], [], 0
for _ in range(N):
    j, dt, _ = get("cambios", base=base)
    t_comp.append(dt); comp_hits += 1 if j.get("compartida") else 0
    j2, dt2, n2 = get("cambios", base=base, fresco="1")
    t_fresco.append(dt2)
res["cambios_incremental"] = resumen("cambios con base (actualización normal)", t_comp)
print("   respondidas desde la respuesta compartida: %d de %d" % (comp_hits, N))
res["cambios_fresco"] = resumen("cambios con base + fresco (lee el Excel)", t_fresco)

# v1.9.0 · Instantánea del servidor ausente (lo que ocurre cada mañana, TTL 6 h): la app envía las huellas que ya tiene.
# Se simula con una versión base del MISMO formato (meta) pero inexistente. Con un backend anterior (sin huellas «h»)
# esta medición se omite.
filas0 = c0.get("filas") or []
if filas0 and all("h" in f for f in filas0):
    huellas = {str(f.get("k") or f.get("id") or "f%s" % f.get("fila")): f["h"] for f in filas0}
    base_ficticia = str(base).split(".")[0] + ".0000000000000000"
    t_h, tam_h, origen = [], 0, ""
    for _ in range(N):
        j, dt, n = post({"action": "cambios", "base": base_ficticia, "hashes": huellas})
        t_h.append(dt); tam_h = n; origen = j.get("origenBase") or ("completa" if j.get("filas") else "?")
    res["cambios_con_huellas"] = resumen("cambios sin instantánea + huellas del teléfono", t_h, tam_h)
    print("   base del delta:", origen, "| filas enviadas:", len((j.get("cambios") or j.get("filas") or [])))
    t_full = []
    for _ in range(N):
        j, dt, n = post({"action": "cambios", "base": base_ficticia})
        t_full.append(dt)
    res["cambios_sin_huellas"] = resumen("cambios sin instantánea y sin huellas (antes)", t_full, n)
    ms = [x.get("msLectura") for x in [j] if x.get("msLectura") is not None]
    if ms:
        print("   tiempo de lectura del Excel en el servidor: %s ms" % ms[0])
else:
    print("backend sin huellas por fila (versión anterior a 1.9.0): se omite la medición de huellas")

print("\nJSON:" + json.dumps(res))
with open(os.environ.get("GITHUB_STEP_SUMMARY", "/dev/null"), "a") as f:
    f.write("### Medición real del backend (solo lectura)\n\n| Operación | Mediana | Mín | Máx |\n|---|---|---|---|\n")
    for k, v in res.items():
        f.write("| %s | %.2f s | %.2f s | %.2f s |\n" % (k, v["mediana"], v["min"], v["max"]))
