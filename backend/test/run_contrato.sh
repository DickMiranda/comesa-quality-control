#!/bin/bash
# Ejecuta el contrato HISTORIAL ↔ conciliación contra el Code.gs REAL de una versión del backend.
# Uso:  backend/test/run_contrato.sh <datos.json> [ruta/a/Code.gs]
#   · sin segundo argumento: el Code.gs de esta rama (1.9.0);
#   · con él: otra versión (p. ej. la 1.8.3:  git show origin/main:backend/Code.gs > /tmp/Code183.gs).
# No usa red, secretos ni producción: trabaja sobre la copia local de datos del arnés (mismo <datos.json> que run_tests.js).
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"
DATOS="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
CODE="${2:-$AQUI/../Code.gs}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/backend/test"
cp "$CODE" "$T/backend/Code.gs"
N=$(grep -n '^/\* ================= PRUEBAS' "$AQUI/run_tests.js" | head -1 | cut -d: -f1)
head -n $((N-1)) "$AQUI/run_tests.js" > "$T/backend/test/contrato.js"
cat "$AQUI/contrato_conciliacion.js" >> "$T/backend/test/contrato.js"
cd "$T/backend/test" && node contrato.js "$DATOS"
