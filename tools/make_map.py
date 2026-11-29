#!/usr/bin/env python3
"""Compose the flat test arena and write it as hand-editable ASCII.

The output (game/maps/arena.txt) is plain text on purpose: it is the level
format the game reads at runtime, and you can edit it in any editor. This
script builds a simple, unobstructed floor with spawn markers.

    python3 tools/make_map.py            # write the map
    python3 tools/make_map.py --preview  # also render tools/out/arena.png

Legend (see game/src/world/level.gd):
    #  ground        =  metal platform     C  crate      H  hazard
    |  ladder        .  air               P  player     E  enemy
    D  dummy target  G  gun pickup
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAP_DIR = os.path.join(ROOT, "game", "maps")
OUT = os.path.join(MAP_DIR, "arena.txt")
PREVIEW = os.path.join(ROOT, "tools", "out", "arena.png")

W, H = 184, 34
FLOOR_Y = 28


def blank():
    return [["." for _ in range(W)] for _ in range(H)]


def rect(g, x0, y0, x1, y1, ch="#"):
    for y in range(max(0, y0), min(H, y1 + 1)):
        for x in range(max(0, x0), min(W, x1 + 1)):
            g[y][x] = ch


def hline(g, x0, x1, y, ch="#"):
    rect(g, x0, y, x1, y, ch)


def put(g, x, y, ch):
    if 0 <= x < W and 0 <= y < H:
        g[y][x] = ch


def build():
    g = blank()

    # One long, level floor with no platforms, walls, crates, or hazards.
    rect(g, 0, FLOOR_Y, W - 1, H - 1, "#")

    # Put every actor on the same floor row, spread across the arena.
    put(g, 12, FLOOR_Y - 1, "P")
    for x in (27, 54, 81, 108):
        put(g, x, FLOOR_Y - 1, "E")
    for x in (40, 95):
        put(g, x, FLOOR_Y - 1, "D")

    # A few floor-level weapon pickups for testing.
    for x in (18, 46, 73, 101, 130, 158, 174):
        put(g, x, FLOOR_Y - 1, "G")

    return g


def render_preview(g):
    from PIL import Image, ImageDraw
    PX = 4
    img = Image.new("RGB", (W * PX, H * PX), (18, 20, 28))
    d = ImageDraw.Draw(img)
    colours = {
        "#": (60, 66, 70), "=": (86, 96, 101), "C": (122, 92, 60),
        "H": (242, 185, 43), "|": (140, 150, 160),
    }
    for y in range(H):
        for x in range(W):
            ch = g[y][x]
            if ch in colours:
                d.rectangle([x * PX, y * PX, x * PX + PX - 1, y * PX + PX - 1], fill=colours[ch])
            elif ch == "P":
                d.ellipse([x * PX, y * PX, x * PX + PX, y * PX + PX], fill=(80, 220, 120))
            elif ch == "E":
                d.ellipse([x * PX, y * PX, x * PX + PX, y * PX + PX], fill=(230, 70, 60))
            elif ch == "D":
                d.ellipse([x * PX, y * PX, x * PX + PX, y * PX + PX], fill=(240, 200, 90))
            elif ch == "G":
                d.rectangle([x * PX, y * PX + 2, x * PX + PX, y * PX + PX - 2], fill=(110, 150, 240))
    # grid lines every 8 tiles
    for x in range(0, W, 8):
        d.line([(x * PX, 0), (x * PX, H * PX)], fill=(40, 44, 56))
    for y in range(0, H, 8):
        d.line([(0, y * PX), (W * PX, y * PX)], fill=(40, 44, 56))
    os.makedirs(os.path.dirname(PREVIEW), exist_ok=True)
    img.save(PREVIEW)
    print("preview:", PREVIEW)


def main():
    os.makedirs(MAP_DIR, exist_ok=True)
    g = build()
    rows = ["".join(r).rstrip(".") or "." for r in g]
    text = (
        "; PBS Remake -- flat test arena.\n"
        "; Edit freely. 16x16 px tiles.  Legend:\n"
        ";  #  ground      =  metal platform   C  crate     H  hazard\n"
        ";  |  ladder      .  air              P  player    E  enemy\n"
        ";  D  dummy       G  gun pickup\n"
        + "\n".join(rows) + "\n"
    )
    with open(OUT, "w") as fh:
        fh.write(text)
    print("wrote", OUT, f"({W}x{H})")
    if "--preview" in sys.argv:
        render_preview(g)


if __name__ == "__main__":
    main()
