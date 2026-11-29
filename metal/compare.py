"""Check Metal reference output against the C++ first step."""
import csv
import math
import sys
from pathlib import Path

def read(path):
    with open(path) as handle:
        return list(csv.DictReader(handle))

cpu = read(Path(__file__).resolve().parents[1] / "cpu/first-step.csv")
gpu = read(sys.argv[1])
if len(cpu) != len(gpu) or not cpu:
    sys.exit("Particle count mismatch")
fields = ("x0", "y0", "density0", "x1", "y1", "vx1", "vy1")
errors = dict.fromkeys(fields, 0.0)
for a, b in zip(cpu, gpu):
    if a["id"] != b["id"]:
        sys.exit("Particle ID mismatch")
    for col in fields:
        expected, actual = float(a[col]), float(b[col])
        error = abs(expected - actual)
        if not math.isfinite(actual) or error > 1e-4 * max(1, abs(expected)):
            sys.exit(f"Particle {a['id']} {col}: CPU {expected}, Metal {actual}")
        errors[col] = max(errors[col], error)
print(f"{len(cpu)} particles passed. Maximum absolute errors:")
for name, error in errors.items():
    print(f"{name}: {error:.4g}")
