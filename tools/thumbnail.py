"""Draws factory-stats/thumbnail.png (144 x 144): a small window, as the mod
shows it, listing three machines, each with its working / starved / blocked bar
in the window's own colours (gui.lua COLOR). The bars sit in a window, not on
the machines: the mod draws nothing in the world.

    python tools/thumbnail.py [Factorio data folder]

The data folder defaults to the Steam install's.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "factory-stats" / "thumbnail.png"
DATA = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(
    r"C:\Program Files (x86)\Steam\steamapps\common\Factorio\data")

SIZE = 144
WORKING = (89, 191, 89)    # 0.35, 0.75, 0.35
STARVED = (242, 89, 64)    # 0.95, 0.35, 0.25
BLOCKED = (140, 158, 191)  # 0.55, 0.62, 0.75
FRAME = (20, 20, 20)
WINDOW = (49, 48, 49)      # the game's window grey
TITLE = (66, 65, 66)
INSET = (36, 35, 36)

# Three machines: (icon, working, starved, blocked).
ROWS = [
    ("base/graphics/icons/assembling-machine-3.png", 0.30, 0.60, 0.10),   # starved: the one to look at
    ("space-age/graphics/icons/foundry.png", 0.70, 0.10, 0.20),
    ("base/graphics/icons/chemical-plant.png", 0.45, 0.05, 0.50),
]


def icon(path, size):
    # Icon files hold mipmaps side by side; the first 64 x 64 is the full-size one.
    im = Image.open(DATA / path).convert("RGBA")
    return im.crop((0, 0, 64, 64)).resize((size, size), Image.LANCZOS)


def main():
    img = Image.new("RGB", (SIZE, SIZE), (24, 24, 24))
    d = ImageDraw.Draw(img)

    # The window: frame, title bar with a drag handle, an inset panel for the table.
    d.rectangle([4, 4, SIZE - 5, SIZE - 5], fill=WINDOW, outline=FRAME, width=2)
    d.rectangle([6, 6, SIZE - 7, 25], fill=TITLE)
    for x in range(52, SIZE - 12, 4):            # the title bar's ridged drag handle
        d.line([(x, 11), (x, 20)], fill=(90, 89, 90))
    title = icon("base/graphics/icons/assembling-machine-2.png", 18)
    img.paste(title, (12, 7), title)
    d.rectangle([10, 30, SIZE - 11, SIZE - 11], fill=INSET, outline=FRAME)

    # One row per machine: its icon, then its bar.
    y = 36
    for path, *shares in ROWS:
        ic = icon(path, 30)
        img.paste(ic, (14, y), ic)
        x0, x1, h = 50, SIZE - 16, 12
        by = y + 9
        d.rectangle([x0 - 1, by - 1, x1, by + h], fill=FRAME)
        x = x0
        for i, (share, colour) in enumerate(zip(shares, (WORKING, STARVED, BLOCKED))):
            w = round((x1 - x0) * share) if i < 2 else x1 - x
            if w > 0:
                d.rectangle([x, by, x + w - 1, by + h - 1], fill=colour)
            x += w
        y += 32
        if y < SIZE - 20:
            d.line([(14, y - 2), (SIZE - 16, y - 2)], fill=(52, 51, 52))

    img.save(OUT)
    print(f"wrote {OUT} ({SIZE} x {SIZE})")


if __name__ == "__main__":
    main()
