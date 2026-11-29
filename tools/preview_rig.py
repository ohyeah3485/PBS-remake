#!/usr/bin/env python3
"""Render the character rig from game/assets/char/rig.json to a PNG preview.

This mirrors what RagdollCharacter does at runtime (parts placed by their
centres, drawn in DRAW_ORDER, far limbs dimmed) so you can sanity-check rig
edits without opening Godot.

    python3 tools/preview_rig.py                 # rest pose + annotated
    python3 tools/preview_rig.py pose  [scale]   # open a photo copy first
Output: tools/out/rig_preview.png
"""
import json
import math
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHAR = os.path.join(ROOT, "game", "assets", "char")
OUT = os.path.join(ROOT, "tools", "out")
S = 8
W, H = 120, 100
OX, OY = W // 2, 88          # body origin (ground point) on canvas


def rot_about(p, origin, angle):
    dx, dy = p[0] - origin[0], p[1] - origin[1]
    c, s = math.cos(angle), math.sin(angle)
    return (origin[0] + dx * c - dy * s, origin[1] + dx * s + dy * c)


def render(angles=None, annotate=True, name="rig_preview.png", ground_y=88, size=(180, 120)):
    """angles: {part: degrees}. Parts are rotated about their own centre,
    exactly like the Node2D sprites in Godot."""
    rig = json.load(open(os.path.join(CHAR, "rig.json")))
    angles = angles or {}
    W, H = size
    canvas = Image.new("RGBA", (W, H), (22, 24, 30, 255))
    d = ImageDraw.Draw(canvas)
    d.line([(0, ground_y), (W, ground_y)], fill=(90, 96, 110, 255))
    for y in range(0, 65, 16):
        d.line([(2, ground_y - y), (5, ground_y - y)], fill=(70, 74, 86, 255))
    OX = W // 2

    placed = {}
    for part in rig["draw_order"]:
        meta = rig["parts"][part]
        img = Image.open(os.path.join(CHAR, f"part_{part}.png")).convert("RGBA")
        w, h = img.size
        ang = math.radians(angles.get(part, 0.0))
        if ang:
            side = int(math.ceil(math.hypot(w, h))) + 2
            pad = Image.new("RGBA", (side, side), (0, 0, 0, 0))
            pad.paste(img, ((side - w) // 2, (side - h) // 2))
            img = pad.rotate(-math.degrees(ang), resample=Image.NEAREST,
                             center=(side / 2, side / 2))
            w, h = img.size
        cx, cy = meta["rest"]
        sx, sy = OX + cx - w / 2, ground_y + cy - h / 2
        if meta.get("far"):
            px = img.load()
            for yy in range(img.height):
                for xx in range(img.width):
                    r, g, b, a = px[xx, yy]
                    if a:
                        px[xx, yy] = (int(r * .60), int(g * .64), int(b * .80), a)
        tmp = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        tmp.paste(img, (round(sx), round(sy)))
        canvas.alpha_composite(tmp)

        # anchor positions, rotated about the same centre
        c, s = math.cos(ang), math.sin(ang)
        anc = {}
        for k, (ax, ay) in meta["anchors"].items():
            rx, ry = ax - (meta["size"][0] / 2 - .5), ay - (meta["size"][1] / 2 - .5)
            anc[k] = (OX + cx + (rx * c - ry * s), ground_y + cy + (rx * s + ry * c))
        placed[part] = dict(anchors=anc)

    if annotate:
        for j in rig["joints"]:
            pa = placed[j["parent"]]["anchors"].get(j["parent_anchor"])
            ca = placed[j["child"]]["anchors"].get(j["child_anchor"])
            if pa and ca:
                d.line([pa, ca], fill=(0, 220, 120, 90))
                d.ellipse([pa[0] - 1, pa[1] - 1, pa[0] + 1, pa[1] + 1], fill=(0, 255, 130, 255))
                d.ellipse([ca[0] - 1, ca[1] - 1, ca[0] + 1, ca[1] + 1], fill=(255, 120, 0, 255))
        d.ellipse([OX - 1, ground_y - 1, OX + 1, ground_y + 1], fill=(255, 0, 255, 255))

    out_path = os.path.join(OUT, name)
    os.makedirs(OUT, exist_ok=True)
    canvas.resize((W * S, H * S), Image.NEAREST).save(out_path)
    print(out_path)


if __name__ == "__main__":
    pose = "--pose" in sys.argv
    walk = {"thigh_n": 24, "shin_n": -20, "thigh_f": -26, "shin_f": 34,
            "uarm_n": -16, "farm_n": -34, "uarm_f": 18, "torso": 3}
    render(walk if pose else None, True, "rig_pose.png" if pose else "rig_preview.png")
