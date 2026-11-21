"""Cálculo INDEPENDIENTE de KPI del Dashboard gerencial (openpyxl sobre el .xlsx del Excel original).
No comparte código con el backend: sirve para validar calcularDashboard_ (Code.gs).
Uso: python3 tools/verificar_kpi.py original.xlsx salida.json "2026-11-20T15:00:00-05:00"
"""
import sys, json, re, unicodedata, datetime as dt
import openpyxl

def norm(s):
    s = '' if s is None else str(s)
    s = unicodedata.normalize('NFD', s)
    s = ''.join(c for c in s if unicodedata.category(c) != 'Mn').upper()
    return re.sub(r'[^A-Z0-9]+', ' ', s).strip()

def txt(v):
    if v is None: return ''
    if isinstance(v, float) and v.is_integer(): v = int(v)
    return str(v).strip()

def fecha(v, anio=2026):
    if isinstance(v, dt.datetime): return v.date() if v.year >= 2000 else None
    if isinstance(v, dt.date) and not isinstance(v, dt.datetime): return v
    m = re.match(r'^(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?$', txt(v))
    if not m: return None
    a = int(m.group(3)) if m.group(3) else anio
    try: return dt.date(a + 2000 if a < 100 else a, int(m.group(2)), int(m.group(1)))
    except ValueError: return None

def hora(v):
    if isinstance(v, dt.time): return v.hour, v.minute
    if isinstance(v, dt.datetime): return v.hour, v.minute
    m = re.match(r'^(\d{1,2})[:.](\d{2})', txt(v))
    return (int(m.group(1)), int(m.group(2))) if m and int(m.group(1)) < 24 and int(m.group(2)) < 60 else None

LIMA = dt.timezone(dt.timedelta(hours=-5))
xlsx, salida, ahora = sys.argv[1], sys.argv[2], dt.datetime.fromisoformat(sys.argv[3])
ws = openpyxl.load_workbook(xlsx, data_only=True)['2026']
H = [norm(c.value) for c in ws[1]]
col = lambda name: H.index(name)
iF, iH, iOT, iCod, iCant, iProc, iEst, iFL, iHL, iLP, iCli = (col('FECHA'), col('HORA SOLICITUD'), col('OT'), col('CODIGO'), col('CANT'),
    col('PROCESO'), col('ESTADO'), col('FECHA LIBERADO'), col('HORA LIBERADA'), col('LIBERADO POR'), col('CLIENTE'))
sol = []
for r in ws.iter_rows(min_row=2, values_only=True):
    if not (txt(r[iOT]) and txt(r[iCod]) and txt(r[iCant])): continue
    e = norm(r[iEst])
    est = 'LIBERADO' if e == 'LIBERADO' else 'OBSERVADO' if e == 'OBSERVADO' else 'PENDIENTE' if e in ('', 'POR LIBERAR') else 'OTRO'
    f, h = fecha(r[iF]), hora(r[iH])
    decl = dt.datetime(f.year, f.month, f.day, *(h or (0, 0)), tzinfo=LIMA) if f else None
    sol.append(dict(est=est, f=f, fl=fecha(r[iFL]), decl=decl, kI=norm(r[iLP]).replace(' ', ''), kP=norm(r[iProc]), kC=norm(r[iCli])))

def calc(fl):
    d0 = dt.date.fromisoformat(fl['desde']) if fl.get('desde') else None
    d1 = dt.date.fromisoformat(fl['hasta']) if fl.get('hasta') else None
    per = bool(d0 or d1)
    enr = lambda x: x is not None and (not d0 or x >= d0) and (not d1 or x <= d1)
    base = [s for s in sol if (not fl.get('proceso') or s['kP'] == fl['proceso']) and (not fl.get('inspector') or s['kI'] == fl['inspector'])]
    uni = [s for s in base if (enr(s['f']) if per else True)]
    at = [s for s in base if s['est'] in ('LIBERADO', 'OBSERVADO') and (enr(s['fl']) if per else s['fl'] is not None)]
    lib_at = [s for s in at if s['est'] == 'LIBERADO']
    cnt = lambda arr, k: {x: sum(1 for s in arr if s[k] == x) for x in set(s[k] for s in arr)}
    insp = sorted(cnt(lib_at, 'kI').items(), key=lambda t: (-t[1], t[0]))
    proc = sorted(cnt(uni, 'kP').items(), key=lambda t: -t[1])
    mes = {}
    for s in lib_at: mes[s['fl'].isoformat()[:7]] = mes.get(s['fl'].isoformat()[:7], 0) + 1
    tram = {'MENOS_24': 0, 'H24_48': 0, 'H48_72': 0, 'MAS_72': 0, 'SIN_DATO': 0}
    for s in base:
        if s['est'] != 'PENDIENTE': continue
        if s['decl'] is None: tram['SIN_DATO'] += 1; continue
        hh = (ahora - s['decl']).total_seconds() / 3600
        tram['MENOS_24' if hh < 24 else 'H24_48' if hh < 48 else 'H48_72' if hh < 72 else 'MAS_72'] += 1
    n = len(uni); L = sum(1 for s in uni if s['est'] == 'LIBERADO'); O = sum(1 for s in uni if s['est'] == 'OBSERVADO')
    return dict(total=n, liberadas=L, observadas=O, pendientes=sum(1 for s in uni if s['est'] == 'PENDIENTE'),
                atendidas=len(at), pctLiberacion=round(L / n * 100, 1) if n else 0, pctObservacion=round(O / n * 100, 1) if n else 0,
                inspectores=[list(x) for x in insp[:6]], procesos=[list(x) for x in proc], liberacionesMes=sorted(mes.items()), tramos=tram)

casos = {'todo': {}, 'noviembre': {'desde': '2026-11-01', 'hasta': '2026-11-20'}, 'montaje': {'proceso': 'MONTAJE'},
         'dmiranda_octubre': {'inspector': 'DMIRANDA', 'desde': '2026-10-01', 'hasta': '2026-10-31'}}
json.dump({k: dict(filtros=v, esperado=calc(v)) for k, v in casos.items()}, open(salida, 'w'), indent=1, ensure_ascii=False)
print(json.dumps({k: calc(v) for k, v in casos.items()}['todo'], ensure_ascii=False)[:600])
