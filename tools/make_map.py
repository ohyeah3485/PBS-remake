#!/usr/bin/env python3
"""Compose the default arena and write it as hand-editable ASCII.

The output (game/maps/arena.txt) is plain text on purpose: it is the level
format the game reads at runtime, and you can edit it in any editor. This
script just builds the initial layout consistently.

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

    # ---- ground -----------------------------------------------------------
    # A long floor with a shallow trench in the middle third.
    rect(g, 0, 28, W - 1, H - 1, "#")
    rect(g, 78, 28, 104, 31, ".")          # trench floor removed...
    hline(g, 78, 104, 32, "#")             # ...but not all the way down
    hline(g, 78, 78, 28, "#")
    hline(g, 104, 104, 28, "#")

    # ---- side walls (the camera clamps to the map, these frame it) --------
    rect(g, 0, 0, 0, 27, "=")
    rect(g, W - 1, 0, W - 1, 27, "=")
    hline(g, 1, 6, 0, "=")
    hline(g, W - 7, W - 2, 0, "=")

    # ---- left building ----------------------------------------------------
    # Two storeys with a doorway, stairs of crates to reach the roof.
    rect(g, 12, 16, 46, 17, "=")           # roof / upper platform
    rect(g, 12, 18, 14, 27, "=")           # left wall of the building
    rect(g, 44, 18, 46, 27, "=")           # right wall
    rect(g, 15, 22, 43, 23, "=")           # mid floor
    put(g, 29, 22, ".")                    # hole in the mid floor
    put(g, 30, 22, ".")
    put(g, 45, 26, ".")                    # door on the right wall
    put(g, 45, 27, ".")
    hline(g, 12, 46, 7, "=")               # roof of the tower
    rect(g, 22, 8, 23, 15, "=")            # support column

    # roof access ladders + crates
    rect(g, 33, 23, 33, 27, "|")
    put(g, 34, 27, "C")
    put(g, 35, 27, "C")
    put(g, 34, 26, "C")
    rect(g, 39, 18, 39, 21, "|")

    # ---- floating platforms: vertical play above the trench ---------------
    hline(g, 58, 72, 14, "=")
    rect(g, 64, 15, 65, 15, "C")
    hline(g, 92, 106, 10, "=")
    hline(g, 118, 132, 17, "=")

    # ---- middle: suspended catwalk over the trench ------------------------
    hline(g, 70, 112, 20, "=")
    rect(g, 70, 21, 71, 27, "|")           # ladder up from the ground
    rect(g, 111, 21, 112, 27, "|")
    put(g, 88, 19, "C")
    put(g, 89, 19, "C")
    put(g, 90, 19, "C")
    put(g, 88, 18, "C")

    # ---- right building ---------------------------------------------------
    rect(g, 128, 14, 172, 15, "=")         # upper floor
    rect(g, 128, 16, 130, 27, "=")
    rect(g, 170, 16, 172, 27, "=")
    hline(g, 128, 172, 6, "=")             # roof
    rect(g, 146, 7, 147, 13, "=")
    rect(g, 150, 15, 150, 19, "|")
    put(g, 160, 13, "C")
    put(g, 161, 13, "C")

    # balcony over the trench on the right
    hline(g, 113, 127, 24, "=")

    # ---- ground cover: crate stacks to shoot over / hide behind -----------
    for (cx, cy, w, h) in [(24, 25, 3, 3), (52, 26, 2, 2), (66, 26, 3, 2),
                           (110, 26, 2, 2), (122, 26, 3, 2), (152, 26, 2, 2),
                           (176, 26, 2, 2)]:
        rect(g, cx, cy, cx + w - 1, cy + h - 1, "C")

    # ---- hazard strips ----------------------------------------------------
    hline(g, 60, 68, 27, "H")
    hline(g, 118, 126, 27, "H")
    hline(g, 88, 94, 20, "H")

    # Clear air above every spawn so nobody starts inside a platform.
    for (sx, sy) in [(6, 27), (60, 27), (100, 27), (136, 27), (158, 27),
                     (32, 21), (140, 13), (20, 27), (52, 27), (84, 19),
                     (124, 23), (164, 27)]:
        for dy in range(0, 4):
            if g[sy - dy][sx] != "#":
                g[sy - dy][sx] = "."

    # ---- spawns -----------------------------------------------------------
    put(g, 6, 27, "P")
    put(g, 60, 27, "E")
    put(g, 100, 27, "E")
    put(g, 136, 27, "E")
    put(g, 158, 27, "E")
    put(g, 32, 21, "D")
    put(g, 140, 13, "D")

    # guns lying around
    put(g, 20, 27, "G")
    put(g, 52, 27, "G")
    put(g, 84, 19, "G")
    put(g, 124, 23, "G")
    put(g, 164, 27, "G")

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
        "; PBS Remake -- arena.\n"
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
