#!/usr/bin/env python3
"""Hub's app icon, authored as code.

    python3 Design/icon/hub_icon.py                      # rebuild the shipped icon
    python3 Design/icon/hub_icon.py --concept ajar --icon-out /tmp/Ajar.icon

The mark is a doorway lit from inside, on a night-blue ground: home as the place the light is on.
Writes an Icon Composer document (icon.json + Assets/*.svg). The launch screen no longer shows the
mark (a plain colour since 29 Nov 2026), so nothing here writes launch assets.
Standard library only; every shape is in a 1024 x 1024 canvas, y pointing down.
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHIPPED_ICON = ROOT / "Hub/Resources/AppIcon.icon"
SHIPPED_CONCEPT = "open"
CANVAS = 1024

# The arch fills about 60% of the canvas height and 42% of its width, centred 9 px above the
# middle so it sits optically centred; the frame is 70 px, the thickest-reading weight at 29 pt.
LEFT, RIGHT, TOP, SILL = 297, 727, 196, 810
FRAME = 70
# Night ground (top, bottom): deep blue easing to a lighter blue-violet; dark deepens it.
GROUND = ("#17306F", "#363C9E")
GROUND_DARK = ("#09142F", "#181B4E")


@dataclass(frozen=True)
class Layer:
    name: str
    body: str  # SVG elements; "{c0}", "{c1}" ... take the appearance's colours
    colours: tuple[tuple[str, str], ...]  # (light, dark) per placeholder
    tinted: str  # tinted icons are drawn from luminance, so layers separate by grey value
    recolour: bool = True  # False keeps the SVG's own (multi-stop) paint in default and dark
    glass: bool = True
    hidden_when_tinted: bool = False


@dataclass(frozen=True)
class Concept:
    title: str
    layers: tuple[Layer, ...]  # front to back, the order Icon Composer lists groups


def arch(left: float, right: float, top: float, bottom: float, steps: int = 36) -> list[tuple[float, float]]:
    """Round-headed outline: a semicircle the full width on a rectangle, clockwise from bottom left."""
    r = (right - left) / 2
    cx, cy = left + r, top + r
    head = [(cx - r * math.cos(math.pi * i / steps), cy - r * math.sin(math.pi * i / steps)) for i in range(steps + 1)]
    return [(left, bottom)] + head + [(right, bottom)]


def arch_y(left: float, right: float, top: float, x: float) -> float:
    r = (right - left) / 2
    cx, cy = left + r, top + r
    return cy - math.sqrt(max(0.0, r * r - (x - cx) ** 2))


def path(points: list[tuple[float, float]], radius: float = 0) -> str:
    """Corners are quadratic curves through each vertex: close enough to an arc at icon sizes."""
    if not radius:
        return "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in points) + " Z"

    def toward(a, b):
        length = math.dist(a, b)
        t = min(radius, length / 2) / length
        return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)

    parts = []
    for i, vertex in enumerate(points):
        before, after = toward(vertex, points[i - 1]), toward(vertex, points[(i + 1) % len(points)])
        parts.append(("M" if i == 0 else "L") + f"{before[0]:.1f},{before[1]:.1f}")
        parts.append(f"Q{vertex[0]:.1f},{vertex[1]:.1f} {after[0]:.1f},{after[1]:.1f}")
    return " ".join(parts) + " Z"


def vertical(ident: str, top: float, bottom: float, stops: int) -> str:
    inner = "".join(f'<stop offset="{i / (stops - 1):.2f}" stop-color="{{c{i}}}"/>' for i in range(stops))
    return (f'<defs><linearGradient id="{ident}" gradientUnits="userSpaceOnUse" x1="0" y1="{top}" x2="0" '
            f'y2="{bottom}">{inner}</linearGradient></defs>')


INNER = (LEFT + FRAME, RIGHT - FRAME, TOP + FRAME)


def frame_layer(extra: str = "") -> Layer:
    """The arch frame as one U-shaped piece, open at the sill so the light meets the ground line."""
    outer = arch(LEFT, RIGHT, TOP, SILL)
    inner = arch(*INNER, SILL)
    shape = outer + list(reversed(inner))
    body = vertical("frame", TOP, SILL, 2) + f'<path d="{path(shape, 22)}{extra}" fill="url(#frame)"/>'
    return Layer("frame", body, (("#C3CBFF", "#97A1F2"), ("#7F8AEF", "#5560C8")), tinted="#6E6E6E")


def light_layer() -> Layer:
    """Warm white at the head through amber to orange at the sill; slightly larger than the opening
    so the frame's glass edge, not a seam, is what meets it."""
    left, right, top = INNER[0] - 8, INNER[1] + 8, INNER[2] - 8
    body = vertical("light", top, SILL, 3) + f'<path d="{path(arch(left, right, top, SILL), 8)}" fill="url(#light)"/>'
    warm = (("#FFF5DE", "#FFF1D6"), ("#FFC765", "#FFC060"), ("#FF8A3D", "#FF8433"))
    return Layer("light", body, warm, tinted="#FFFFFF", recolour=False)


def glow_layer() -> Layer:
    body = ('<defs><radialGradient id="glow" cx="512" cy="822" r="300" gradientUnits="userSpaceOnUse" '
            'gradientTransform="translate(0 822) scale(1 0.17) translate(0 -822)">'
            '<stop offset="0" stop-color="{c0}" stop-opacity="0.55"/>'
            '<stop offset="1" stop-color="{c0}" stop-opacity="0"/></radialGradient></defs>'
            '<rect x="180" y="760" width="664" height="124" fill="url(#glow)"/>')
    return Layer("glow", body, (("#FFB15E", "#FFA552"),), tinted="#FFFFFF", recolour=False, glass=False,
                 hidden_when_tinted=True)


def open_arch() -> Concept:
    """A: the open archway, full of light."""
    return Concept("Open", (frame_layer(), light_layer(), glow_layer()))


def ajar() -> Concept:
    """B: the door almost closed; light comes from the gap at its edge."""
    gap = 92
    edge = INNER[1] - gap
    left, top = INNER[0] - 8, INNER[2] - 8
    leaf = [p for p in arch(left, INNER[1], top, SILL) if p[0] <= edge] + [(edge, arch_y(left, INNER[1], top, edge)),
                                                                          (edge, SILL)]
    body = vertical("leaf", TOP, SILL, 2) + f'<path d="{path(leaf, 10)}" fill="url(#leaf)"/>'
    door = Layer("door", body, (("#3A45A8", "#28307E"), ("#252D7C", "#181E58")), tinted="#4A4A4A")
    return Concept("Ajar", (frame_layer(), door, light_layer(), glow_layer()))


def fanlight() -> Concept:
    """C: a lit doorway under a fanlight, the transom bar part of the frame."""
    spring = INNER[2] + (INNER[1] - INNER[0]) / 2
    bar = [(INNER[0] - 4, spring - 22), (INNER[1] + 4, spring - 22), (INNER[1] + 4, spring + 22), (INNER[0] - 4, spring + 22)]
    return Concept("Fanlight", (frame_layer(" " + path(bar, 10)), light_layer(), glow_layer()))


CONCEPTS = {"open": open_arch, "ajar": ajar, "fanlight": fanlight}


def svg(layer: Layer, appearance: int) -> str:
    body = layer.body
    for i, pair in enumerate(layer.colours):
        body = body.replace(f"{{c{i}}}", pair[appearance])
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
            f'viewBox="0 0 {CANVAS} {CANVAS}">{body}</svg>\n')


def srgb(hex_colour: str, alpha: float = 1.0) -> str:
    r, g, b = (int(hex_colour[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},{alpha:.5f}"


def paint(colours: list[str]) -> dict:
    """Icon Composer gradients take exactly two colours ("Linear gradients require exactly 2 colors")."""
    if len(colours) == 1:
        return {"solid": srgb(colours[0])}
    return {"linear-gradient": [srgb(c) for c in colours],
            "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}}


def icon_document(concept: Concept) -> dict:
    """Colours that change with appearance live here, not in the SVGs: ictool and actool ignore
    image-name-specializations for dark (probed 16 Nov 2026, Xcode 27.3) but honour fill-specializations."""
    groups = []
    for layer in concept.layers:
        tinted = {"appearance": "tinted", "value": {"solid": srgb(layer.tinted)}}
        if layer.recolour:
            # The default sits inside the list: next to a separate "fill" key, ictool ignored the
            # dark and tinted specializations (layers and background alike).
            specs = [{"value": paint([light for light, _ in layer.colours])},
                     {"appearance": "dark", "value": paint([dark for _, dark in layer.colours])}, tinted]
        else:
            specs = [tinted]
        entry = {"image-name": f"{layer.name}.svg", "name": layer.name, "glass": layer.glass,
                 "fill-specializations": specs}
        if layer.hidden_when_tinted:
            entry["hidden-specializations"] = [{"appearance": "tinted", "value": True}]
        group = {"layers": [entry], "translucency": {"enabled": layer.glass, "value": 0.2}}
        group["shadow"] = {"kind": "neutral", "opacity": 0.5} if layer.glass else {"kind": "none", "opacity": 0}
        groups.append(group)
    return {
        "fill-specializations": [{"value": {"linear-gradient": [srgb(c) for c in GROUND]}},
                                 {"appearance": "dark", "value": {"linear-gradient": [srgb(c) for c in GROUND_DARK]}}],
        "groups": groups,
        "supported-platforms": {"squares": "shared"},
    }


def write_icon(concept: Concept, out: Path) -> None:
    if out.exists():
        shutil.rmtree(out)
    (out / "Assets").mkdir(parents=True)
    for layer in concept.layers:
        (out / "Assets" / f"{layer.name}.svg").write_text(svg(layer, appearance=0))
    (out / "icon.json").write_text(json.dumps(icon_document(concept), indent=2) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--concept", choices=sorted(CONCEPTS), default=SHIPPED_CONCEPT)
    parser.add_argument("--icon-out", type=Path, default=SHIPPED_ICON)
    args = parser.parse_args()
    concept = CONCEPTS[args.concept]()
    write_icon(concept, args.icon_out)


if __name__ == "__main__":
    main()
