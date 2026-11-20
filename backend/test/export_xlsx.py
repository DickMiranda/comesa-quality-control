"""Exporta el xlsx real a JSON (valores, display, fórmulas, formatos, validaciones) para el simulador."""
import sys, json, datetime, openpyxl
src, dst = sys.argv[1], sys.argv[2]
wf = openpyxl.load_workbook(src)                 # fórmulas
wv = openpyxl.load_workbook(src, data_only=True) # valores calculados
out = {"sheets": []}
def ser(v):
    if isinstance(v, datetime.datetime): return {"d": [v.year, v.month, v.day]}
    if isinstance(v, datetime.time): return {"t": v.hour * 60 + v.minute}
    return v
def disp(v):
    if v is None: return ""
    if isinstance(v, datetime.datetime): return v.strftime("%d/%m/%Y")
    if isinstance(v, datetime.time): return v.strftime("%H:%M")
    if isinstance(v, float) and v.is_integer(): return str(int(v))
    return str(v)
for ws in wf:
    vs = wv[ws.title]
    R, C = ws.max_row, ws.max_column
    cells = []
    for r in range(1, R + 1):
        row = []
        for c in range(1, C + 1):
            f = ws.cell(r, c).value
            v = vs.cell(r, c).value
            row.append({"v": ser(v), "s": disp(v),
                        "f": f if isinstance(f, str) and f.startswith("=") else "",
                        "nf": ws.cell(r, c).number_format})
        cells.append(row)
    dvs = [{"sqref": str(d.sqref), "list": [x.strip() for x in d.formula1.strip('"').split(",")]}
           for d in ws.data_validations.dataValidation if d.type == "list"]
    out["sheets"].append({"name": ws.title, "cells": cells, "dv": dvs})
json.dump(out, open(dst, "w"), ensure_ascii=False)
print("ok", [(s["name"], len(s["cells"])) for s in out["sheets"]])
