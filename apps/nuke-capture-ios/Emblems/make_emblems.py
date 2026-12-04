#!/usr/bin/env python3
"""Draws the era-set emblems (card_foil_sets.key) as SVG on a 100 x 100 box.

Each file has two groups:
  <g id="glass">   the silhouette. The app fills it with Liquid Glass (glassEffect in the emblem's own shape).
  <g id="detail">  engraved lines and dots printed on the glass. fill="none" paths are stroked at stroke-width.
Paths use only M L C Z (no arcs), so any vector tool can open and re-export them and the app's parser reads them.
Edit the SVGs by hand or in a vector tool; this script only makes the first drafts.
"""
import math, os
OUT = os.path.join(os.path.dirname(__file__), "..", "Sources", "NukeCapture", "Emblems")
K = 0.5522847498

def f(v): return f"{v:.2f}".rstrip("0").rstrip(".")
def circle(cx, cy, r):
    k = K * r
    return (f"M{f(cx+r)} {f(cy)} C{f(cx+r)} {f(cy+k)} {f(cx+k)} {f(cy+r)} {f(cx)} {f(cy+r)} "
            f"C{f(cx-k)} {f(cy+r)} {f(cx-r)} {f(cy+k)} {f(cx-r)} {f(cy)} "
            f"C{f(cx-r)} {f(cy-k)} {f(cx-k)} {f(cy-r)} {f(cx)} {f(cy-r)} "
            f"C{f(cx+k)} {f(cy-r)} {f(cx+r)} {f(cy-k)} {f(cx+r)} {f(cy)} Z")
def poly(pts, close=True):
    return "M" + " L".join(f"{f(x)} {f(y)}" for x, y in pts) + (" Z" if close else "")
def polar(cx, cy, r, a): return (cx + r * math.cos(a), cy + r * math.sin(a))

def svg(name, glass, detail):
    g = "\n    ".join(f'<path d="{d}"/>' for d in glass)
    dl = []
    for d, w in detail:
        dl.append(f'<path d="{d}" fill="none" stroke="#000" stroke-width="{w}"/>' if w else f'<path d="{d}"/>')
    body = "\n    ".join(dl)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">\n'
            f'  <!-- {name}: era-set emblem. glass = silhouette (Liquid Glass), detail = engraving. -->\n'
            f'  <g id="glass">\n    {g}\n  </g>\n  <g id="detail">\n    {body}\n  </g>\n</svg>\n')

E = {}
# Brass: an engine-turned rosette, a scalloped medallion with a guilloche of offset circles.
lobes = [polar(50, 50, 46 + 3.2 * math.cos(24 * a), a) for a in (i * 2 * math.pi / 240 for i in range(240))]
E["brass"] = ([poly(lobes)],
              [(circle(50 + 9 * math.cos(i * math.pi / 6), 50 + 9 * math.sin(i * math.pi / 6), 24), 1.1) for i in range(12)]
              + [(circle(50, 50, 40), 1.6), (circle(50, 50, 6), 0)])
# Deco: a stepped fan, rays from one point.
fan = [(6, 84)] + [polar(50, 84, 44, math.pi + i * math.pi / 60) for i in range(61)] + [(94, 84)]
E["deco"] = ([poly([(4, 90), (4, 84)] + fan[1:] + [(96, 84), (96, 90)])],
             [(poly([(50, 84), polar(50, 84, 40, math.pi + (i + 1) * math.pi / 10)], False), 1.6) for i in range(9)]
             + [(poly([(4, 87), (96, 87)], False), 1.2), (circle(50, 84, 7), 0)])
# Atomic: a four-point star crossed by two orbits.
star = []
for i in range(8):
    star.append(polar(50, 50, 47 if i % 2 == 0 else 13, -math.pi / 2 + i * math.pi / 4))
def ellipse(cx, cy, rx, ry, rot, n=72):
    return poly([(cx + rx * math.cos(t) * math.cos(rot) - ry * math.sin(t) * math.sin(rot),
                  cy + rx * math.cos(t) * math.sin(rot) + ry * math.sin(t) * math.cos(rot))
                 for t in (i * 2 * math.pi / n for i in range(n))])
E["atomic"] = ([poly(star)], [(ellipse(50, 50, 34, 11, math.radians(30)), 1.5),
                             (ellipse(50, 50, 34, 11, math.radians(-30)), 1.5), (circle(50, 50, 5.5), 0)])
# Wave: a rounded shield with three swells.
shield = [(14, 12), (86, 12), (86, 52)] + [polar(50, 52, 36, i * math.pi / 24) for i in range(25)] + [(14, 52)]
def wave(y, amp): return poly([(18 + i, y + amp * math.sin(i / 64 * 3 * math.pi)) for i in range(0, 65, 2)], False)
E["wave"] = ([poly(shield)], [(wave(30, 5), 2.2), (wave(46, 5), 2.2), (wave(62, 4), 2.2)])
# Stripe: a slanted plate with twin racing stripes and a pin line.
E["stripe"] = ([poly([(22, 8), (92, 8), (78, 92), (8, 92)])],
               [(poly([(40, 8), (52, 8), (38, 92), (26, 92)]), 0), (poly([(58, 8), (66, 8), (52, 92), (44, 92)]), 0),
                (poly([(73, 8), (59, 92)], False), 1.0)])
# Prism: a triangle cut into facets from its centre.
tri = [polar(50, 58, 46, -math.pi / 2 + i * 2 * math.pi / 3) for i in range(3)]
mid = [((tri[i][0] + tri[(i + 1) % 3][0]) / 2, (tri[i][1] + tri[(i + 1) % 3][1]) / 2) for i in range(3)]
E["prism"] = ([poly(tri)], [(poly([(50, 58), p], False), 1.3) for p in tri + mid] + [(poly(mid), 1.3)])
# X-Fractor: a diamond under a cross-hatch.
dia = [(50, 3), (97, 50), (50, 97), (3, 50)]
hatch = []
for i in range(-3, 4):
    o = i * 12
    hatch.append((poly([(26.5 + o / 2 + 0, 26.5 - o / 2), (73.5 + o / 2, 73.5 - o / 2)], False), 1.2))
    hatch.append((poly([(26.5 - o / 2, 73.5 - o / 2), (73.5 - o / 2, 26.5 - o / 2)], False), 1.2))
E["xfractor"] = ([poly(dia)], hatch)
# Speckle: an octagon sown with dots.
octo = [polar(50, 50, 47, math.pi / 8 + i * math.pi / 4) for i in range(8)]
import random
rnd = random.Random(12)
dots = []
while len(dots) < 26:
    x, y = rnd.uniform(16, 84), rnd.uniform(16, 84)
    if math.hypot(x - 50, y - 50) < 34 and all(math.hypot(x - a, y - b) > 9 for a, b, _ in dots):
        dots.append((x, y, rnd.uniform(1.6, 3.6)))
E["speckle"] = ([poly(octo)], [(circle(x, y, r), 0) for x, y, r in dots])

os.makedirs(OUT, exist_ok=True)
for k, (g, d) in E.items():
    open(os.path.join(OUT, f"emblem-{k}.svg"), "w").write(svg(k, g, d))
print("wrote", len(E))
