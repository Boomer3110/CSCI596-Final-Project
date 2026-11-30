#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BENCH_TMP="$(mktemp -d "${TMPDIR:-/tmp}/fluid-benchmark.XXXXXX")"
trap 'rm -rf "$BENCH_TMP"' EXIT
xcrun clang++ -std=c++17 -O3 "$ROOT/cpu/main.cpp" -o "$BENCH_TMP/sph"
APP="$("$ROOT/scripts/build.sh")"
GPU="$APP/Contents/MacOS/FluidDemo"
"$BENCH_TMP/sph" benchmark > "$BENCH_TMP/cpu.csv"
"$GPU" benchmark > "$BENCH_TMP/gpu.csv"
"$GPU" device > "$BENCH_TMP/device.txt"
python3 - "$ROOT" "$BENCH_TMP" <<'PY'
import csv
import hashlib
import json
import platform
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path
root, temporary = map(Path, sys.argv[1:])
def rows(path):
    with path.open(newline="") as handle:
        return list(csv.DictReader(handle))
cpu, gpu = rows(temporary / "cpu.csv"), rows(temporary / "gpu.csv")
if [row["particles"] for row in cpu] != [row["particles"] for row in gpu]:
    sys.exit("Benchmark particle counts do not match")
with (temporary / "comparison.csv").open("w", newline="") as handle:
    writer = csv.writer(handle, lineterminator="\n")
    writer.writerow(["particles", "cpu_all_pairs_ms", "cpu_grid_ms", "metal_grid_ms", "cpu_grid_over_metal"])
    for a, b in zip(cpu, gpu):
        writer.writerow([a["particles"], a["all_pairs_ms"], a["grid_ms"], b["metal_grid_ms"],
                         f"{float(a['grid_ms']) / float(b['metal_grid_ms']):.6g}"])
metadata = {
    "captured_at_utc": datetime.now(timezone.utc).isoformat(),
    "device": (temporary / "device.txt").read_text().strip(),
    "system": platform.system(), "release": platform.release(), "architecture": platform.machine(),
    "model": "2D WCSPH, Wendland C2, mirrored free-slip walls",
    "trials": 5, "warmup_steps": 3, "timed_steps": 10,
    "statistic": "median trial mean time per integration step",
    "rendering": False, "gpu_wait_after_each_step": True,
    "sources_sha256": {name: hashlib.sha256((root / name).read_bytes()).hexdigest()
                       for name in ("cpu/sph.hpp", "cpu/main.cpp", "metal/solver.metal", "metal/Solver.swift", "metal/main.swift")},
}
for source, target in [("cpu.csv", "cpu/benchmark.csv"), ("gpu.csv", "metal/benchmark.csv"),
                       ("comparison.csv", "metal/comparison.csv")]:
    shutil.copyfile(temporary / source, root / target)
(root / "metal/benchmark-run.json").write_text(json.dumps(metadata, indent=2) + "\n")
print(f"Updated CPU/GPU benchmark data on {metadata['device']}.")
PY
python3 "$ROOT/cpu/plot.py"
