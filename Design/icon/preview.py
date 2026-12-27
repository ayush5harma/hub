#!/usr/bin/env python3
"""Render every icon concept the way iOS would, for judging; needs Xcode 27 (ictool) and Pillow.

    python3 Design/icon/preview.py <output-directory> [--readme docs/images]

Per concept: <concept>-light|dark|tinted|clear.png at 1024 px and <concept>.png, a sheet with the
light, dark and tinted renders above Home Screen rows at real size (60 pt @3x) and at 40 and
29 pt. Previews stay outside the repository; --readme also refreshes the README's light and dark
renders of the shipped AppIcon.icon.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).parent))
import hub_icon  # noqa: E402

ICTOOL = Path("/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool")
RENDITIONS = {"light": "Default", "dark": "Dark", "tinted": "TintedDark", "tinted-light": "TintedLight",
              "clear": "ClearDark"}
FONT = "/System/Library/Fonts/SFNS.ttf"
SCALE = 3
# iPhone Home Screen at @3x: 60 pt icons on a 4-column grid, 12 pt labels 5 pt below the icon.
ICON_PT, COLUMN_PT, LABEL_PT = 60, 87, 12
WALLPAPERS = {"light": ((214, 224, 236), (178, 196, 220)), "dark": ((22, 26, 36), (6, 7, 10)),
              "tinted": ((38, 34, 52), (12, 10, 18))}


def render(icon: Path, rendition: str, out: Path, pixels: int = 1024) -> Image.Image:
    subprocess.run([str(ICTOOL), str(icon), "--export-image", "--output-file", str(out), "--platform", "iOS",
                    "--rendition", rendition, "--width", str(pixels), "--height", str(pixels), "--scale", "1"],
                   check=True, capture_output=True)
    return Image.open(out).convert("RGBA")


def wallpaper(size: tuple[int, int], mode: str) -> Image.Image:
    top, bottom = WALLPAPERS[mode]
    column = Image.new("RGBA", (1, size[1]))
    for y in range(size[1]):
        t = y / max(1, size[1] - 1)
        column.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)) + (255,))
    return column.resize(size)


def neighbour(pixels: int, mode: str) -> Image.Image:
    """A blank stand-in tile: shows spacing and scale without copying anyone's icon."""
    tile = Image.new("RGBA", (pixels, pixels), (0, 0, 0, 0))
    fill = {"light": (255, 255, 255, 150), "dark": (60, 60, 66, 255), "tinted": (70, 62, 96, 255)}[mode]
    ImageDraw.Draw(tile).rounded_rectangle((0, 0, pixels - 1, pixels - 1), radius=pixels * 0.225, fill=fill)
    return tile


def home_row(icon: Image.Image, mode: str) -> Image.Image:
    size = ICON_PT * SCALE
    width, height = COLUMN_PT * 4 * SCALE, (ICON_PT + 32) * SCALE
    row = wallpaper((width, height), mode)
    font = ImageFont.truetype(FONT, LABEL_PT * SCALE)
    text = (20, 20, 24) if mode == "light" else (245, 245, 247)
    draw = ImageDraw.Draw(row)
    for column in range(4):
        x = column * COLUMN_PT * SCALE + (COLUMN_PT - ICON_PT) * SCALE // 2
        tile = icon.resize((size, size), Image.LANCZOS) if column == 1 else neighbour(size, mode)
        row.alpha_composite(tile, (x, 8 * SCALE))
        if column == 1:
            draw.text((x + size // 2, (8 + ICON_PT + 5) * SCALE), "Hub", font=font, fill=text, anchor="ma")
    for points in (40, 29):
        pixels = points * SCALE
        small = icon.resize((pixels, pixels), Image.LANCZOS)
        row = expand_right(row, pixels + 24 * SCALE)
        row.alpha_composite(small, (row.width - pixels - 12 * SCALE, (height - pixels) // 2))
    return row


def expand_right(image: Image.Image, extra: int) -> Image.Image:
    wider = Image.new("RGBA", (image.width + extra, image.height), image.getpixel((image.width - 1, 0)))
    wider.alpha_composite(image)
    return wider


def sheet(renders: dict[str, Image.Image], title: str) -> Image.Image:
    gap = 48
    big = [renders[m] for m in ("light", "dark", "tinted")]
    rows = [home_row(renders[m], m) for m in ("light", "dark", "tinted")]
    width = max(3 * 1024 + 4 * gap, max(r.width for r in rows) + 2 * gap)
    height = 120 + 1024 + gap + sum(r.height + gap for r in rows) + gap
    canvas = Image.new("RGBA", (width, height), (128, 128, 132, 255))
    draw = ImageDraw.Draw(canvas)
    draw.text((gap, 36), f"{title}: light, dark, tinted (ictool, iOS 27); Home Screen rows at 60, 40 and 29 pt @3x",
              font=ImageFont.truetype(FONT, 44), fill=(255, 255, 255))
    for i, image in enumerate(big):
        canvas.alpha_composite(image, (gap + i * (1024 + gap), 120))
    y = 120 + 1024 + gap
    for row in rows:
        canvas.alpha_composite(row, (gap, y))
        y += row.height + gap
    return canvas


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("out", type=Path)
    parser.add_argument("--readme", type=Path, help="directory for hub-icon-light.png and hub-icon-dark.png")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        for name, build in hub_icon.CONCEPTS.items():
            concept = build()
            icon = Path(scratch) / f"{name}.icon"
            hub_icon.write_icon(concept, icon)
            renders = {mode: render(icon, rendition, args.out / f"{name}-{mode}.png")
                       for mode, rendition in RENDITIONS.items()}
            sheet(renders, concept.title).convert("RGB").save(args.out / f"{name}.png")
            print(args.out / f"{name}.png")
    if args.readme:
        for mode, rendition in (("light", "Default"), ("dark", "Dark")):
            target = args.readme / f"hub-icon-{mode}.png"
            # ictool writes 16-bit PNGs; 8-bit halves what the repository carries for a 128 pt preview.
            render(hub_icon.SHIPPED_ICON, rendition, target, pixels=512).save(target, optimize=True)


if __name__ == "__main__":
    main()
