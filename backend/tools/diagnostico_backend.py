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
    # v1.6: se identifica como herramienta de diagnóstico (no cuenta como teléfono ni como app antigua).
    q = urllib.parse.urlencode({"action": action, "key": KEY, "app": "diagnostico", **extra})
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

# ===== v1.4.0: verificación INDEPENDIENTE del Dashboard (Python sobre action=data, valores mostrados) =====
import re, unicodedata, datetime as dt
def norm(x):
    x = unicodedata.normalize("NFD", str(x or ""))
    x = "".join(ch for ch in x if unicodedata.category(ch) != "Mn").upper()
    return re.sub(r"[^A-Z0-9]+", " ", x).strip()
def fecha_txt(x, anio):
    m = re.match(r"^(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?$", (x or "").strip())
    if not m: return None
    a = int(m.group(3)) if m.group(3) else anio
    try: return dt.date(a + 2000 if a < 100 else a, int(m.group(2)), int(m.group(1)))
    except ValueError: return None
dash, errd = get("dashboard")
if errd or not (dash or {}).get("ok"):
    print("\n::error::dashboard → %s" % (errd or "%s: %s" % ((dash or {}).get("code"), (dash or {}).get("message"))))
else:
    anio = int(d["hoja"]["nombre"]) if str(d["hoja"]["nombre"]).isdigit() else dt.date.today().year
    cfg = d["config"]; pv = [norm(x) for x in cfg["estadosPendientes"]]
    lib, obs = norm(cfg["estadoLiberado"]), norm(cfg["estadoObservado"])
    listas = [r for r in filas if r.get("lista")]
    est = lambda r: "LIBERADO" if norm(val(r, "ESTADO")) == lib else "OBSERVADO" if norm(val(r, "ESTADO")) == obs else "PENDIENTE" if norm(val(r, "ESTADO")) in pv else "OTRO"
    exp = {e: sum(1 for r in listas if est(r) == e) for e in ("LIBERADO", "OBSERVADO", "PENDIENTE", "OTRO")}
    k = dash["kpi"]
    insp = {}
    for r in listas:
        if est(r) == "LIBERADO" and fecha_txt(val(r, "FECHA_LIB"), anio):
            kk = norm(val(r, "LIB_POR")).replace(" ", ""); insp[kk] = insp.get(kk, 0) + 1
    top = sorted(insp.items(), key=lambda t: -t[1])[:5]
    back = {x["k"]: x["v"] for x in dash["graficos"]["porInspector"]}
    ok_insp = all(back.get(kk) == v for kk, v in top)
    ok_kpi = (k["total"], k["liberadas"], k["observadas"], k["pendientes"], k["otros"]) == (len(listas), exp["LIBERADO"], exp["OBSERVADO"], exp["PENDIENTE"], exp["OTRO"])
    print("\n=== DASHBOARD GERENCIAL vs CÁLCULO INDEPENDIENTE (producción, todo el registro) ===")
    print("backend   : total %s · liberadas %s · observadas %s · pendientes %s · otros %s · %%lib %s" % (k["total"], k["liberadas"], k["observadas"], k["pendientes"], k["otros"], k["pctLiberacion"]))
    print("python    : total %s · liberadas %s · observadas %s · pendientes %s · otros %s" % (len(listas), exp["LIBERADO"], exp["OBSERVADO"], exp["PENDIENTE"], exp["OTRO"]))
    print("KPI coinciden:", ok_kpi, "| ranking top-5 inspectores coincide:", ok_insp, top[:3])
    print("tamaño respuesta: %d KB | corte %s | hora real verificable: %s / no verificable: %s" % (
        len(json.dumps(dash)) // 1024, dash.get("corte"), dash["auditoria"]["horaRealVerificadas"], dash["auditoria"]["horaRealNoVerificables"]))
    for nombre, filtro in (("noviembre", {"desde": "%d-11-01" % anio, "hasta": "%d-11-30" % anio}), ("montaje", {"proceso": "MONTAJE"})):
        dd, e2 = get("dashboard", **filtro)
        if e2 or not dd.get("ok"): print("  filtro", nombre, "ERROR", e2); continue
        def en(r):
            if "desde" in filtro:
                f = fecha_txt(val(r, "FECHA"), anio); return bool(f) and filtro["desde"] <= f.isoformat() <= filtro["hasta"]
            return norm(val(r, "PROCESO")) == filtro["proceso"]
        u = [r for r in listas if en(r)]
        e = (len(u), sum(1 for r in u if est(r) == "LIBERADO"), sum(1 for r in u if est(r) == "OBSERVADO"), sum(1 for r in u if est(r) == "PENDIENTE"))
        b = (dd["kpi"]["total"], dd["kpi"]["liberadas"], dd["kpi"]["observadas"], dd["kpi"]["pendientes"])
        print("  filtro %-9s backend %s · python %s → %s" % (nombre, b, e, "COINCIDE" if b == e else "DIFERENTE"))
    if not ok_kpi: print("::warning::KPI del dashboard difieren del cálculo independiente")
    # v1.5.0: pendientes por día (fecha DECLARADA) vs cálculo independiente
    pc = (dash.get("pendientes") or {}).get("conteos")
    if pc:
        hoy = dt.datetime.utcnow() - dt.timedelta(hours=5); hoy_d = hoy.date(); ayer_d = hoy_d - dt.timedelta(days=1)
        def hdec(r):
            f = fecha_txt(val(r, "FECHA"), anio)
            if not f: return None
            m = re.match(r"^(\d{1,2})[:.](\d{2})", val(r, "HORA_SOL"))
            hh, mm = (int(m.group(1)), int(m.group(2))) if m and int(m.group(1)) < 24 and int(m.group(2)) < 60 else (0, 0)
            return (hoy - dt.datetime(f.year, f.month, f.day, hh, mm)).total_seconds() / 3600
        pend = [r for r in listas if est(r) == "PENDIENTE"]
        fx = [fecha_txt(val(r, "FECHA"), anio) for r in pend]
        exp_c = {"hoy": sum(1 for f in fx if f == hoy_d), "ayer": sum(1 for f in fx if f == ayer_d),
                 "anteriores": sum(1 for f in fx if f and f < ayer_d), "sinFecha": sum(1 for f in fx if not f),
                 "mas48": sum(1 for r in pend if (hdec(r) or -1) >= 48), "mas72": sum(1 for r in pend if (hdec(r) or -1) >= 72)}
        back_c = {k: pc.get(k) for k in exp_c}
        print("pendientes por día · backend %s · python %s → %s" % (back_c, exp_c, "COINCIDE" if back_c == exp_c else "DIFERENTE"))

esc = dg.get("escaneo")
if esc:
    print("\n=== ESCANEO Y CUOTA (v1.5.0) ===")
    print("uso hoy %.1f min (%.1f %%) · proyección %.1f min · riesgo %s · nivel %s · cada %s min" % (
        esc["usoHoyMs"] / 60000, esc["pctUsado"], esc["proyeccionMs"] / 60000, esc["riesgo"], esc["nivel"], esc["intervaloMin"]))
    print("ejecutadas %s · omitidas %s · fallidas %s · ocupadas %s · promedio %s ms · máximo %s ms" % (
        esc["ejecutadas"], esc["omitidas"], esc["fallidas"], esc["ocupadas"], esc["promedioMs"], esc["maximoMs"]))
    print("rápidas %s · verificaciones %s · completas %s · nuevas %s · pendientes de aviso %s · FCM error %s · horario %s" % (
        esc["rapidas"], esc["verificaciones"], esc["completas"], esc["nuevasDetectadas"], esc["pendientesAviso"], esc["fcmError"], esc["horario"]))

rs, errr = get("respaldos")
print("\n=== CENTRO DE RESPALDOS ===")
if errr or not (rs or {}).get("ok"):
    print("::warning::respaldos → %s" % (errr or "%s: %s" % ((rs or {}).get("code"), (rs or {}).get("message"))))
else:
    c = rs.get("carpeta") or {}
    print("ubicación:", c.get("ubicacion"), "| organizada:", c.get("organizada"), "| propietario:", rs.get("propietario"))
    print("disponibles en carpeta:", rs.get("disponibles"), "| registrados:", rs.get("registrados"), "(%s íntegros)" % rs.get("registradosOk"))
    u = rs.get("ultimoOk") or {}
    print("último íntegro:", u.get("fecha"), u.get("motivo"), "| tamaño:", u.get("tamanoBytes"), "| prueba restauración:", (rs.get("ultimaPruebaRestauracion") or {}).get("resultado"))
    print("correo semanal:", (rs.get("correoSemanal") or {}).get("estado"), "| errores:", rs.get("errores"))
if os.environ.get("VERIFICAR_RESPALDO") == "SI":
    v, ev = get("verificarRespaldo")
    print("verificación del último respaldo:", ev or json.dumps((v or {}).get("verificacion"), ensure_ascii=False)[:400])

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
