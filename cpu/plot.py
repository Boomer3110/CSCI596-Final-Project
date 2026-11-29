"""Plot all three solvers from the same Apple M4 comparison run."""
import csv
from math import log10
from pathlib import Path

from reportlab.graphics import renderSVG
from reportlab.graphics.shapes import Circle, Drawing, Line, PolyLine, Rect, String

from reportlab.lib.colors import HexColor

root = Path(__file__).resolve().parent
with (root.parent / "metal/comparison.csv").open() as source:
    rows = list(csv.DictReader(source))

colors = ["#255487", "#ae4c13", "#007669"]
series = [
    ("CPU all-pairs", "cpu_all_pairs_ms"),
    ("CPU grid", "cpu_grid_ms"),
    ("Metal grid", "metal_grid_ms"),
]

chart = Drawing(680, 400)
chart.add(Rect(0, 0, 680, 400, fillColor=HexColor("#ffffff"), strokeColor=None))


def label(x, y, value, size=12, anchor="start", bold=False):
    chart.add(String(x, y, value, fontName="Helvetica-Bold" if bold else "Helvetica",
                     fontSize=size, textAnchor=anchor))


def height(ms):
    return 64 + (log10(ms) + 2) * 53


def position(n):
    return 76 + (n - 96) * 492 / (3456 - 96)


label(22, 366, "Fluid simulation time per step", 23, bold=True)
label(22, 341, "Apple M4   |   Milliseconds per step, log scale   |   Lower is faster")
for tick in (0.01, 0.1, 1, 10, 100):
    y = height(tick)
    chart.add(Line(76, y, 568, y, strokeColor=HexColor("#d8dce1")))
    label(66, y - 4, str(tick), anchor="end")
for row in rows:
    n = int(row["particles"])
    label(position(n), 45, f"{n:,}", 11, "middle")
label(322, 19, "Particles", anchor="middle")

for index, (name, column) in enumerate(series):
    color = HexColor(colors[index])
    x = 76 + index * 171
    chart.add(Line(x, 310, x+23, 310, strokeColor=color, strokeWidth=3))
    label(x+30, 306, name)
    points = [(position(int(row["particles"])), height(float(row[column]))) for row in rows]
    chart.add(PolyLine(points, strokeColor=color, strokeWidth=2, fillColor=None))
    for px, py in points:
        chart.add(Circle(px, py, 3.4, fillColor=color, strokeColor=None))
    label(points[-1][0]+10, points[-1][1]-4, f"{float(rows[-1][column]):.2f} ms")
renderSVG.drawToFile(chart, str(root / "benchmark.svg"))
