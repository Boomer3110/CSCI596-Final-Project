"""Compare current CPU and GPU snapshots over a short common trajectory."""
import csv
import math
import sys


def read(path):
    with open(path, newline="") as handle:
        return list(csv.DictReader(handle))


cpu, gpu = (read(path) for path in sys.argv[1:])
if not cpu or len(cpu) != len(gpu):
    sys.exit("Particle count mismatch")
maximum = 0.0
for expected, actual in zip(cpu, gpu):
    if expected["id"] != actual["id"]:
        sys.exit("Particle ID mismatch")
    for field in ("x", "y", "vx", "vy"):
        a, b = float(expected[field]), float(actual[field])
        error = abs(a - b)
        if not math.isfinite(a) or not math.isfinite(b) or error > 1e-3 * max(1.0, abs(a)):
            sys.exit(f"Particle {expected['id']} {field}: CPU {a}, GPU {b}")
        maximum = max(maximum, error)
print(f"{len(cpu)} particles: trajectory comparison passed (max absolute error {maximum:.4g}).")
