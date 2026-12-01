#!/bin/bash
set -euo pipefail
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--demo" ) ]]; then
    echo "Usage: $0 [--demo]" >&2
    exit 1
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/fluid-check.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
xcrun clang++ -std=c++17 -O3 -Wall -Wextra -pedantic "$ROOT/cpu/main.cpp" -o "$TMP/sph"
"$TMP/sph" check
APP="$("$ROOT/scripts/build.sh")"
GPU="$APP/Contents/MacOS/FluidDemo"
"$TMP/sph" reference > "$TMP/cpu.csv"
"$GPU" reference > "$TMP/gpu.csv"
python3 "$ROOT/metal/compare.py" "$TMP/cpu.csv"
python3 "$ROOT/metal/compare.py" "$TMP/gpu.csv"
for SCALE in 1 4; do
    for STEPS in 20 100; do
        "$TMP/sph" snapshot "$STEPS" "$SCALE" > "$TMP/cpu.csv"
        "$GPU" snapshot "$STEPS" "$SCALE" > "$TMP/gpu.csv"
        echo "Checking $STEPS steps at refinement $SCALE"
        python3 "$ROOT/scripts/compare-trajectory.py" "$TMP/cpu.csv" "$TMP/gpu.csv"
    done
done
for VISCOSITY in 0.0001 0.05 0.1; do
    "$TMP/sph" snapshot 100 2 "$VISCOSITY" > "$TMP/cpu.csv"
    "$GPU" snapshot 100 2 "$VISCOSITY" > "$TMP/gpu.csv"
    python3 "$ROOT/scripts/compare-trajectory.py" "$TMP/cpu.csv" "$TMP/gpu.csv"
done
"$GPU" check
if [[ "${1:-}" == "--demo" ]]; then
    "$GPU" smoke-test "$ROOT/.build/demo-preview.png"
fi
echo "All simulation checks passed."
