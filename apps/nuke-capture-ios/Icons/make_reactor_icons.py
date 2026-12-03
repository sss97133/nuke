#!/usr/bin/env python3
"""Writes the four reactor app icons (Icon Composer .icon bundles, Liquid Glass).

    python3 apps/nuke-capture-ios/Icons/make_reactor_icons.py

One glass ball, a reaction inside it. The state is the user's activity, read from
get_user_reaction_state (the fold and its thresholds live in the database:
reaction_state_rule). The app swaps the Home Screen icon when the state changes
(ReactorIcon.swift).

    goated   chain reaction: white-hot core, six tracks, six split nuclei
    active   steady reaction: bright core, three tracks, three nuclei
    dormant  idling: small dim core, no tracks
    chopped  spent: no core, cold fragments settled at the bottom, a crack in the glass

States differ by shape and luminance, not only hue, so they still read in the
tinted and clear Home Screen modes, which drop colour.

Layers are flat art. Glass, specular, translucency and shadow are set in icon.json,
and iOS renders them; nothing here bakes a highlight into a layer.
"""
import json
import math
import os
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
C = 512  # canvas centre (1024 x 1024)
R = 392  # ball radius


def svg(body, defs=""):
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
        f"<defs>{defs}</defs>{body}</svg>"
    )


def radial(id_, stops):
    s = "".join(
        f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a}"/>' for o, c, a in stops
    )
    return f'<radialGradient id="{id_}" cx="0.5" cy="0.5" r="0.5">{s}</radialGradient>'


def vessel(tint):
    """The ball's body: a dark, slightly tinted interior. Glass is applied by iOS."""
    inner, outer = tint
    return svg(
        f'<circle cx="{C}" cy="{C}" r="{R}" fill="url(#v)"/>',
        radial("v", [(0, inner, 1), (0.82, outer, 1), (1, outer, 1)]),
    )


def lens(crack=False):
    """Front glass: a thin rim and an upper-left reflection crescent, so the reaction sits inside a sphere."""
    r = R - 30
    def arc(cx, cy, a0, a1, n=24):
        pts = []
        for i in range(n + 1):
            a = math.radians(a0 + (a1 - a0) * i / n)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
        return pts
    outer = arc(C, C, 188, 292)
    inner = arc(C + 34, C + 40, 292, 188)
    d = "M " + " L ".join(f"{x:.1f} {y:.1f}" for x, y in outer + inner) + " Z"
    body = (
        f'<circle cx="{C}" cy="{C}" r="{R - 5}" fill="none" stroke="#ffffff" stroke-opacity="0.5" stroke-width="10"/>'
        f'<path d="{d}" fill="#ffffff" fill-opacity="0.5"/>'
    )
    if crack:
        body += (
            '<polyline points="660,176 618,268 672,326 606,410 646,470" fill="none" stroke="#ffffff" '
            'stroke-opacity="0.9" stroke-width="10" stroke-linejoin="miter" stroke-linecap="round"/>'
            '<polyline points="672,326 742,350" fill="none" stroke="#ffffff" stroke-opacity="0.8" '
            'stroke-width="7" stroke-linecap="round"/>'
        )
    return svg(body)


def pt(x, y, ang, dist):
    a = math.radians(ang)
    return x + dist * math.cos(a), y + dist * math.sin(a)


def trail(x0, y0, x1, y1, w0, w1, color, opacity):
    """A tapered particle trail from (x0,y0) (width w0) to (x1,y1) (width w1)."""
    ang = math.atan2(y1 - y0, x1 - x0) + math.pi / 2
    ox, oy = math.cos(ang), math.sin(ang)
    p = [(x0 + ox * w0 / 2, y0 + oy * w0 / 2), (x1 + ox * w1 / 2, y1 + oy * w1 / 2),
         (x1 - ox * w1 / 2, y1 - oy * w1 / 2), (x0 - ox * w0 / 2, y0 - oy * w0 / 2)]
    d = "M " + " L ".join(f"{x:.1f} {y:.1f}" for x, y in p) + " Z"
    return f'<path d="{d}" fill="{color}" fill-opacity="{opacity}"/>'


def dot(x, y, r, color, opacity=1):
    return f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r}" fill="{color}" fill-opacity="{opacity}"/>'


def fission(branches, core_r, trail_color, nucleus_color, forks):
    """Core at the centre; each branch (angle, length, nucleus radius) throws a trail to a nucleus,
    and the first `forks` nuclei split again into two shorter daughter trails (the chain)."""
    body = ""
    for i, (ang, length, nr) in enumerate(branches):
        x1, y1 = pt(C, C, ang, length)
        body += trail(C, C, x1, y1, core_r * 0.55, 6, trail_color, 0.9)
        if i < forks:
            for da, dl in ((-34, 0.42), (29, 0.36)):
                x2, y2 = pt(x1, y1, ang + da, length * dl)
                body += trail(x1, y1, x2, y2, nr * 0.7, 3, trail_color, 0.75)
                body += dot(x2, y2, max(6, nr * 0.42), nucleus_color)
        body += dot(x1, y1, nr, nucleus_color)
    return body


def reaction(state):
    """The reaction itself, drawn on the ball's interior."""
    if state == "goated":
        defs = radial("b", [(0, "#ffffff", 1), (0.16, "#dcf4ff", 1), (0.5, "#3a8dff", 0.85), (1, "#1840ff", 0.15)])
        body = f'<circle cx="{C}" cy="{C}" r="{R - 14}" fill="url(#b)"/>'
        body += fission([(-78, 230, 26), (-8, 250, 24), (58, 205, 22), (128, 240, 26), (196, 220, 22), (246, 190, 20)],
                        120, "#f2fbff", "#ffffff", forks=6)
        for x, y, r in ((372, 330, 7), (690, 410, 6), (640, 690, 8), (348, 650, 6), (560, 300, 5), (300, 500, 5), (730, 560, 5)):
            body += dot(x, y, r, "#ffffff", 0.9)
        body += dot(C, C, 112, "#ffffff")
        return svg(body, defs)
    if state == "active":
        defs = radial("b", [(0, "#ffffff", 1), (0.14, "#bfe8ff", 1), (0.42, "#2f86ff", 0.7), (0.85, "#1a3dff", 0)])
        body = f'<circle cx="{C}" cy="{C}" r="{R - 14}" fill="url(#b)"/>'
        body += fission([(-64, 250, 26), (34, 225, 24), (166, 245, 26)], 96, "#d6f1ff", "#eef9ff", forks=1)
        for x, y, r in ((660, 650, 6), (360, 390, 5)):
            body += dot(x, y, r, "#cfeeff", 0.85)
        body += dot(C, C, 84, "#ffffff")
        return svg(body, defs)
    if state == "dormant":
        defs = radial("b", [(0, "#9fb7d6", 0.9), (0.14, "#4a6c99", 0.55), (0.4, "#22344f", 0), (1, "#22344f", 0)])
        body = f'<circle cx="{C}" cy="{C}" r="{R - 20}" fill="url(#b)"/>'
        body += f'<circle cx="{C}" cy="{C}" r="44" fill="#8ea7c8"/>'
        body += '<circle cx="626" cy="430" r="9" fill="#6f87a8"/><circle cx="420" cy="618" r="7" fill="#5d7392"/>'
        return svg(body, defs)
    if state == "chopped":
        # no core; spent fragments resting at the bottom of the ball, one last ember among them
        body = (
            '<polygon points="300,770 350,690 430,706 404,790" fill="#5d6168"/>'
            '<polygon points="420,830 456,738 548,746 540,846" fill="#6a6e75"/>'
            '<polygon points="560,840 580,744 668,730 690,816" fill="#4b4f55"/>'
            '<polygon points="680,780 720,700 784,724 760,790" fill="#6a5a50"/>'
            '<polygon points="470,722 500,680 548,700 520,736" fill="#3f4247"/>'
            '<circle cx="566" cy="716" r="14" fill="#a0623c"/>'
        )
        return svg(body)
    raise ValueError(state)


# Interior tint per state (centre, edge). Chopped and dormant are cold and grey.
TINT = {
    "goated": ("#123b8f", "#040c24"),
    "active": ("#0e2f73", "#040b20"),
    "dormant": ("#111a28", "#06090f"),
    "chopped": ("#121315", "#070708"),
}
# Background fill around the ball (light appearance; dark appearance goes to black).
FILL = {
    "goated": ("0.05,0.09,0.20", "0.01,0.02,0.06"),
    "active": ("0.04,0.07,0.16", "0.01,0.02,0.05"),
    "dormant": ("0.07,0.08,0.10", "0.02,0.02,0.03"),
    "chopped": ("0.09,0.09,0.09", "0.03,0.03,0.03"),
}


def icon_json(state):
    top, bottom = FILL[state]
    return {
        "fill": {"linear-gradient": [f"srgb:{top},1.00000", f"srgb:{bottom},1.00000"], "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}},
        "fill-specializations": [
            {"appearance": "dark", "value": {"solid": "srgb:0.00000,0.00000,0.00000,1.00000"}},
        ],
        "groups": [
            {   # front: the glass of the ball
                "name": "Lens",
                "layers": [{"image-name": "lens.svg", "name": "lens", "glass": True}],
                "specular": True,
                "translucency": {"enabled": True, "value": 0.35},
                "shadow": {"kind": "none", "opacity": 0},
                "lighting": "individual",
            },
            {   # the reaction inside
                "name": "Reaction",
                "layers": [{"image-name": "reaction.svg", "name": "reaction", "glass": False}],
                "specular": False,
                "shadow": {"kind": "none", "opacity": 0},
            },
            {   # back: the ball's body
                "name": "Vessel",
                "layers": [{"image-name": "vessel.svg", "name": "vessel", "glass": True}],
                "specular": True,
                "translucency": {"enabled": False, "value": 0},
                "shadow": {"kind": "neutral", "opacity": 0.6},
            },
        ],
        "supported-platforms": {"squares": ["iOS"]},
    }


def main():
    for state in ("goated", "active", "dormant", "chopped"):
        d = os.path.join(HERE, f"Reactor{state.capitalize()}.icon")
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(os.path.join(d, "Assets"))
        files = {
            "vessel.svg": vessel(TINT[state]),
            "reaction.svg": reaction(state),
            "lens.svg": lens(crack=(state == "chopped")),
        }
        for name, body in files.items():
            with open(os.path.join(d, "Assets", name), "w") as f:
                f.write(body)
        with open(os.path.join(d, "icon.json"), "w") as f:
            json.dump(icon_json(state), f, indent=2)
            f.write("\n")
        print(d)


if __name__ == "__main__":
    main()
