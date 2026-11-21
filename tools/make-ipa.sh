#!/usr/bin/env bash
# Deja Inventari.ipa listo para Signulous:
#   1. descarga la compilación de GitHub Actions del commit actual (sin catálogo)
#   2. le mete dentro el catálogo por defecto (catalogo.xls), que nunca sube a GitHub
#   3. lo copia a la carpeta del proyecto
# Uso (Git Bash):  bash tools/make-ipa.sh [ruta/al/catalogo.xls]
# Rutas locales (no van a GitHub) en tools/local.conf:  CATALOG="…/catalogo.xls"  OUT_DIR="…/carpeta"
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="llucgalce04/inventari-ios"
GH="/c/Program Files/GitHub CLI/gh.exe"
CATALOG="" OUT_DIR="$ROOT/dist/out"
[ -f "$ROOT/tools/local.conf" ] && . "$ROOT/tools/local.conf"
CATALOG="${1:-$CATALOG}"
[ -f "$CATALOG" ] || { echo "No encuentro el catálogo: '$CATALOG' (pásalo como argumento o ponlo en tools/local.conf)"; exit 1; }
DIST="$ROOT/dist"

GH_TOKEN=$(printf "protocol=https\nhost=github.com\n\n" | GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never git credential fill 2>/dev/null | sed -n 's/^password=//p')
export GH_TOKEN

HEAD_SHA=$(git -C "$ROOT" rev-parse HEAD)
RUN=$("$GH" run list -R "$REPO" --workflow build.yml --commit "$HEAD_SHA" --status success --limit 1 --json databaseId --jq '.[0].databaseId')
[ -n "$RUN" ] || { echo "La compilación de ${HEAD_SHA:0:7} aún no ha terminado bien"; exit 1; }
echo "Compilación $RUN (${HEAD_SHA:0:7})"

rm -rf "$DIST" && mkdir -p "$DIST" "$OUT_DIR"
"$GH" run download "$RUN" -R "$REPO" -n Inventari-ipa -D "$DIST"
python "$ROOT/tools/inject_catalog.py" "$DIST/Inventari.ipa" "$CATALOG" "$OUT_DIR/Inventari.ipa"
