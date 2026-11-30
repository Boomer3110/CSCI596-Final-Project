"""Plot the current three-solver comparison using only the Python standard library."""
import csv
import html
import json
from math import ceil, floor, log10
from pathlib import Path

root = Path(__file__).resolve().parent
with (root.parent / "metal/comparison.csv").open() as source:
    rows = list(csv.DictReader(source))
series = [("CPU all-pairs", "cpu_all_pairs_ms", "#255487"),
          ("CPU grid", "cpu_grid_ms", "#ae4c13"),
          ("Metal grid", "metal_grid_ms", "#007669")]
values = [float(row[column]) for row in rows for _, column, _ in series]
low, high = floor(log10(min(values))), ceil(log10(max(values)))
if low == high:
    high += 1
minimum, maximum = min(int(row["particles"]) for row in rows), max(int(row["particles"]) for row in rows)
parts = ['<svg xmlns="http://www.w3.org/2000/svg" width="760" height="360" viewBox="0 0 760 360">',
         '<rect width="760" height="360" fill="white"/>',
         '<g font-family="Helvetica,Arial,sans-serif" fill="#26333b">']
def text(x, y, value, size=12, anchor="start", color=None):
    fill = f' fill="{color}"' if color else ""
    parts.append(f'<text x="{x:.2f}" y="{y:.2f}" font-size="{size}" text-anchor="{anchor}"{fill}>{html.escape(str(value))}</text>')
def px(n):
    return 76 + (n-minimum)*492/max(1, maximum-minimum)
def py(ms):
    return 288 - (log10(ms)-low)*220/(high-low)
text(76, 28, "Time per integration step (ms)", 15)
metadata = root.parent / "metal/benchmark-run.json"
if metadata.exists():
    run = json.loads(metadata.read_text())
    text(76, 48, f"{run['device']} · median of five trials · rendering off", 11)
for exponent in range(low, high+1):
    value = 10**exponent
    y = py(value)
    parts.append(f'<line x1="76" y1="{y:.2f}" x2="568" y2="{y:.2f}" stroke="#d8dce1"/>')
    text(66, y+4, f"{value:g}", anchor="end")
for row in rows:
    text(px(int(row["particles"])), 312, f"{int(row['particles']):,}", 11, "middle")
text(322, 340, "Particles", anchor="middle")
labels = []
for name, column, color in series:
    points = [(px(int(row["particles"])), py(float(row[column]))) for row in rows]
    coordinates = " ".join(f"{x:.2f},{y:.2f}" for x, y in points)
    parts.append(f'<polyline points="{coordinates}" fill="none" stroke="{color}" stroke-width="2"/>')
    for x, y in points:
        parts.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="3.4" fill="{color}"/>')
    labels.append([points[-1][1], name, color])
# Keep direct labels readable when CPU grid and Metal timings are close.
labels.sort()
last_y = -100
for y, name, color in labels:
    adjusted = max(y+4, last_y+17)
    text(580, adjusted, name, color=color)
    last_y = adjusted
parts.extend(["</g>", "</svg>"])
(root / "benchmark.svg").write_text("\n".join(parts) + "\n")
