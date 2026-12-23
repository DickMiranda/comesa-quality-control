"""Tiempo REAL de abrir la app, medido contra el backend desplegado (solo lectura; no imprime datos, URL ni clave).

Imita a un teléfono que ya tiene los datos y vuelve a abrir la app cuando nadie consultó en el último minuto
(la respuesta compartida de 45 s ya venció): es el caso en que los inspectores esperan.
"""
import json, os, statistics, sys, time, urllib.request

URL, KEY = os.environ["BACKEND_URL"].strip(), os.environ["APP_KEY"].strip()
N = int(sys.argv[1]) if len(sys.argv) > 1 else 5


def post(body):
    req = urllib.request.Request(URL, data=json.dumps({**body, "key": KEY, "app": "diagnostico"}).encode(),
                                 headers={"Content-Type": "text/plain; charset=utf-8"})
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=180) as r:
            c = r.read()
        j = json.loads(c)
    except Exception as e:
        return {"ok": False, "code": type(e).__name__}, time.perf_counter() - t0, 0
    return j, time.perf_counter() - t0, len(c)


def linea(nombre, t):
    if t:
        print("%-52s n=%d  mediana %5.2f s  mín %5.2f  máx %5.2f" % (nombre, len(t), statistics.median(t), min(t), max(t)))


v = post({"action": "ping"})[0].get("version")
print("versión del backend:", v)
j, dt, _ = post({"action": "cambios", "base": ""})
if not j.get("ok"):
    sys.exit("::error::cambios → %s" % j.get("code"))
base = j["datosVersion"]
print("primera carga completa: %.2f s" % dt)
muestra, confirma, completa, errores, prelim = [], [], [], 0, 0
for i in range(N):
    time.sleep(55)
    j, dt, n = post({"action": "cambios", "base": base, "rapido": "1"})
    if not j.get("ok"):
        errores += 1; print("  error:", j.get("code")); continue
    muestra.append(dt)
    if j.get("preliminar"):
        prelim += 1
        base = j.get("datosVersion") or base
        j, dt, n = post({"action": "cambios", "base": base})
        if j.get("ok"):
            confirma.append(dt)
        else:
            errores += 1; print("  error en la confirmación: %s a los %.1f s" % (j.get("code"), dt))
    base = j.get("datosVersion") or base
    print("  apertura %d: datos en pantalla %.2f s%s · lectura en servidor %s ms" % (
        i + 1, muestra[-1], " · confirmado con el Excel %.2f s después" % confirma[-1] if confirma else "", j.get("msLectura", "-")))
for _ in range(3):
    j, dt, n = post({"action": "cambios", "base": "", "rapido": "1"})
    if j.get("ok"):
        completa.append(dt)
linea("ABRIR LA APP: datos del servidor en pantalla", muestra)
linea("confirmación posterior con el Excel", confirma)
linea("teléfono sin datos: lista completa", completa)
print("respuestas inmediatas: %d de %d · errores: %d" % (prelim, len(muestra), errores))
