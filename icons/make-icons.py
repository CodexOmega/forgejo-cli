#!/usr/bin/env python3
"""Regenerate the Windows icon assets from logo.svg.

Requires Pillow (`python -m pip install pillow`) and Microsoft Edge, which is
used as a headless SVG rasterizer.

Usage:
    python icons/make-icons.py
"""

import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
EDGE_CANDIDATES = [
    Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
    Path(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
]
ICO_SIZES = [(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48),
             (64, 64), (96, 96), (128, 128), (256, 256)]


def render() -> Image.Image:
    edge = next((p for p in EDGE_CANDIDATES if p.exists()), None)
    if edge is None:
        sys.exit("Microsoft Edge not found; cannot rasterize logo.svg")

    shot = HERE / "_render.png"
    shot.unlink(missing_ok=True)
    subprocess.run(
        [
            str(edge),
            "--headless=new",
            "--disable-gpu",
            "--hide-scrollbars",
            "--default-background-color=00000000",
            f"--screenshot={shot}",
            "--window-size=1024,1024",
            (HERE / "render.html").as_uri(),
        ],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if not shot.exists():
        sys.exit("Edge did not produce a screenshot")
    image = Image.open(shot).convert("RGBA")
    shot.unlink()
    return image


def main() -> None:
    src = render()

    # Trim the transparent border, then center the artwork on a square canvas
    # so the glyph keeps some padding at small sizes.
    content = src.crop(src.getbbox())
    side = max(content.size)
    canvas_side = round(side / 0.88)
    canvas = Image.new("RGBA", (canvas_side, canvas_side), (0, 0, 0, 0))
    canvas.paste(content, ((canvas_side - content.width) // 2,
                           (canvas_side - content.height) // 2))
    master = canvas.resize((1024, 1024), Image.LANCZOS)
    master.save(HERE / "forgejo-cli.png")

    master.save(HERE / "forgejo-cli.ico", sizes=ICO_SIZES)

    # Transparent artwork for the Inno Setup wizard (PNG with alpha is fine).
    for name, (width, height), box in (
        ("wizard-large.png", (164, 314), 300),
        ("wizard-small.png", (55, 55), 48),
    ):
        image = Image.new("RGBA", (width, height), (0, 0, 0, 0))
        art = master.resize((box, box), Image.LANCZOS)
        image.paste(art, ((width - box) // 2, (height - box) // 2), art)
        image.save(HERE / name)

    print("wrote forgejo-cli.ico, forgejo-cli.png, wizard-large.png, wizard-small.png")


if __name__ == "__main__":
    main()
