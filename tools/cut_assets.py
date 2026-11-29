#!/usr/bin/env python3
"""Cut the source sprite sheets in the repo into game-ready assets.

Reads the two asset packs committed at the repository root (they are the
LICENSED originals -- keep them as the source of truth and never redistribute
the cut derivatives outside this project):

    dummy.zip          -> assets/dummy.png         (segmented character parts)
    pixelguns_demo.zip -> assets/pixelguns_demo.png (weapon atlas)

Writes into game/assets/:

    char/part_<name>.png    one file per ragdoll part, trimmed to its pixels
    char/rig.json           part table + skeleton + joint pivots (pixels)
    weapons/<gun>_<n>.png   individual guns cropped from the atlas
    weapons/muzzle_flash.png
    weapons/guns.json       per-gun metadata (sprite offset, muzzle, grip...)

Run from the repository root:  python3 tools/cut_assets.py
Requires Pillow. Re-running is safe and deterministic.
"""

from __future__ import annotations

import collections
import io
import json
import os
import zipfile

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "game", "assets")


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------
def load_from_zip(zip_name: str, member: str) -> Image.Image:
    path = os.path.join(ROOT, zip_name)
    with zipfile.ZipFile(path) as zf:
        with zf.open(member) as fh:
            return Image.open(io.BytesIO(fh.read())).convert("RGBA")


def components(mask: np.ndarray) -> list[dict]:
    """4-connected component labelling, returns bounding boxes + pixel lists."""
    h, w = mask.shape
    lab = np.zeros((h, w), np.int32)
    out: list[dict] = []
    cur = 0
    for y in range(h):
        for x in range(w):
            if mask[y, x] and lab[y, x] == 0:
                cur += 1
                q = collections.deque([(y, x)])
                lab[y, x] = cur
                pixels = []
                while q:
                    cy, cx = q.popleft()
                    pixels.append((cx, cy))
                    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        ny, nx = cy + dy, cx + dx
                        if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and lab[ny, nx] == 0:
                            lab[ny, nx] = cur
                            q.append((ny, nx))
                xs = [p[0] for p in pixels]
                ys = [p[1] for p in pixels]
                out.append(
                    dict(
                        id=cur,
                        x0=min(xs), x1=max(xs), y0=min(ys), y1=max(ys),
                        n=len(pixels), pixels=pixels,
                    )
                )
    return out


def save(img: Image.Image, *parts: str) -> str:
    path = os.path.join(ASSETS, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)
    return path


def crop_to_pixels(img: Image.Image, box: tuple[int, int, int, int]) -> Image.Image:
    """Crop, then trim fully transparent borders (alpha-aware)."""
    sub = img.crop(box)
    a = np.array(sub)
    ys, xs = np.where(a[:, :, 3] > 0)
    if len(xs) == 0:
        return sub
    return sub.crop((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1))


# --------------------------------------------------------------------------
# character rig
# --------------------------------------------------------------------------
# Sprites are drawn facing RIGHT. 1 sprite pixel = 1 game unit, Y grows down.
#
# Each part declares named *anchors* in its own trimmed-image pixels (top-left
# origin). Joints reference two anchors and are snapped together at runtime, so
# the rest pose is just "where is each part's centre".
PART_SPEC = {
    # name       sheet x,y   w  h   mass  shape     kind
    "head":    (14, 2, 10, 10, 3.2, "sphere", "head"),
    "head_2":  (26, 2, 10, 10, 3.2, "sphere", "head"),
    "head_3":  (2, 2, 10, 10, 3.2, "sphere", "head"),
    "torso":   (2, 14, 10, 8, 4.6, "box", "core"),
    "abdomen": (2, 25, 10, 8, 3.4, "box", "core"),
    "pelvis":  (2, 35, 10, 10, 3.6, "box", "core"),
    "thigh_n": (2, 47, 5, 14, 1.6, "capsule", "limb"),
    "thigh_f": (9, 47, 5, 14, 1.6, "capsule", "limb"),
    "shin_n":  (2, 63, 3, 12, 1.0, "capsule", "limb"),
    "shin_f":  (9, 63, 3, 12, 1.0, "capsule", "limb"),
    "uarm_n":  (14, 14, 3, 12, 1.1, "capsule", "limb"),
    "uarm_f":  (19, 14, 3, 12, 1.1, "capsule", "limb"),
    "farm_n":  (14, 28, 2, 11, 0.8, "capsule", "limb"),
    "farm_f":  (19, 28, 2, 11, 0.8, "capsule", "limb"),
    "hand_n":  (14, 41, 3, 3, 0.4, "sphere", "pivot"),
    "hand_f":  (19, 41, 3, 3, 0.4, "sphere", "pivot"),
    "foot_n":  (2, 77, 5, 3, 0.6, "box", "limb"),
    "foot_f":  (9, 77, 5, 3, 0.6, "box", "limb"),
}

# Anchors per part, in part-local pixel coordinates. They may sit on a seam
# (i.e. just outside the image) -- a joint pins two anchors to the same point.
ANCHORS = {
    "head":    dict(neck=(5, 10)),
    "head_2":  dict(neck=(5, 10)),
    "head_3":  dict(neck=(5, 10)),
    "torso":   dict(neck=(6, 0), waist=(5, 8), shoulder_n=(4, 1), shoulder_f=(2, 1)),
    "abdomen": dict(top=(5, 0), bottom=(5, 8)),
    "pelvis":  dict(top=(5, 0), hip_n=(6, 9), hip_f=(4, 9)),
    "thigh_n": dict(hip=(2, 0), knee=(2, 14)),
    "thigh_f": dict(hip=(2, 0), knee=(2, 14)),
    "shin_n":  dict(knee=(1, 0), ankle=(1, 12)),
    "shin_f":  dict(knee=(1, 0), ankle=(1, 12)),
    "uarm_n":  dict(shoulder=(1, 0), elbow=(1, 12)),
    "uarm_f":  dict(shoulder=(1, 0), elbow=(1, 12)),
    "farm_n":  dict(elbow=(1, 0), wrist=(1, 11)),
    "farm_f":  dict(elbow=(1, 0), wrist=(1, 11)),
    "hand_n":  dict(wrist=(1, 1)),
    "hand_f":  dict(wrist=(1, 1)),
    "foot_n":  dict(ankle=(2, 0)),
    "foot_f":  dict(ankle=(2, 0)),
}

# The rest pose is *derived* from the anchors so every joint is closed: the
# root part is placed, then each child is moved so its anchor lands exactly on
# its parent's anchor. Godot's PinJoint2D pins both bodies at one world point,
# so coincident anchors are required or the body would snap on spawn.
ROOT_PART = "pelvis"
ROOT_CENTRE = (0.0, -34.0)

# Far-side limbs are dimmed at runtime so the near ones read clearly.
FAR_PARTS = [n for n in PART_SPEC if n.endswith("_f")]

DRAW_ORDER = [
    "uarm_f", "farm_f", "hand_f",
    "thigh_f", "shin_f", "foot_f",
    "torso", "abdomen", "pelvis", "head",
    "thigh_n", "shin_n", "foot_n",
    "uarm_n", "farm_n", "hand_n",
]

# parent, parent anchor, child, child anchor, angle limits (deg, relative to
# the rest pose), softness, stiffness
JOINTS = [
    ("pelvis",  "top",       "abdomen", "bottom",   (-20, 20),  8.0, 10.0),
    ("abdomen", "top",       "torso",   "waist",    (-30, 30),  7.0, 10.0),
    ("torso",   "neck",      "head",    "neck",     (-40, 40),  5.0, 8.0),
    ("pelvis",  "hip_n",     "thigh_n", "hip",      (-120, 40), 4.0, 14.0),
    ("pelvis",  "hip_f",     "thigh_f", "hip",      (-120, 40), 4.0, 14.0),
    ("thigh_n", "knee",      "shin_n",  "knee",     (-5, 140),  3.0, 16.0),
    ("thigh_f", "knee",      "shin_f",  "knee",     (-5, 140),  3.0, 16.0),
    ("shin_n",  "ankle",     "foot_n",  "ankle",    (-45, 45),  2.0, 10.0),
    ("shin_f",  "ankle",     "foot_f",  "ankle",    (-45, 45),  2.0, 10.0),
    ("torso",   "shoulder_n", "uarm_n", "shoulder", (-175, 60), 4.0, 18.0),
    ("torso",   "shoulder_f", "uarm_f", "shoulder", (-175, 60), 4.0, 18.0),
    ("uarm_n",  "elbow",     "farm_n",  "elbow",    (-150, 5),  3.0, 16.0),
    ("uarm_f",  "elbow",     "farm_f",  "elbow",    (-150, 5),  3.0, 16.0),
    ("farm_n",  "wrist",     "hand_n",  "wrist",    (-70, 70),  2.0, 8.0),
    ("farm_f",  "wrist",     "hand_f",  "wrist",    (-70, 70),  2.0, 8.0),
]


def anchor_offset(size, anchor):
    """Offset of an anchor pixel's centre from the sprite's centre."""
    w, h = size
    return (anchor[0] - w / 2.0 + 0.5, anchor[1] - h / 2.0 + 0.5)


def compute_rest(parts_meta: dict) -> dict:
    """Walk the joint tree, closing every anchor pair, then drop to the ground."""
    rest = {}
    rest[ROOT_PART] = [float(ROOT_CENTRE[0]), float(ROOT_CENTRE[1])]
    changed = True
    while changed:
        changed = False
        for (p, pa, c, ca, _lim, _soft, _stiff) in JOINTS:
            if p in rest and c not in rest:
                px, py = rest[p]
                pox, poy = anchor_offset(parts_meta[p]["size"], parts_meta[p]["anchors"][pa])
                cox, coy = anchor_offset(parts_meta[c]["size"], parts_meta[c]["anchors"][ca])
                rest[c] = [px + pox - cox, py + poy - coy]
                changed = True
    # Extra cosmetic head variants copy the head's placement.
    for extra in ("head_2", "head_3"):
        if extra in parts_meta and "head" in rest:
            pox, poy = anchor_offset(parts_meta[extra]["size"], parts_meta[extra]["anchors"]["neck"])
            hx, hy = rest["head"]
            hox, hoy = anchor_offset(parts_meta["head"]["size"], parts_meta["head"]["anchors"]["neck"])
            rest[extra] = [hx + hox - pox, hy + hoy - poy]
    missing = [n for n in parts_meta if n not in rest]
    if missing:
        raise SystemExit(f"parts not connected to the rig: {missing}")

    # Put the lowest foot pixel on y = 0 and centre the feet on x = 0.
    bottom = max(rest[n][1] + parts_meta[n]["size"][1] / 2.0 - 0.5
                 for n in ("foot_n", "foot_f"))
    foot_x = [rest[n][0] for n in ("foot_n", "foot_f")]
    dx = -sum(foot_x) / len(foot_x)
    for n in rest:
        rest[n][0] += dx
        rest[n][1] -= bottom
    return rest


def build_character() -> None:
    sheet = load_from_zip("dummy.zip", "assets/dummy.png")
    parts_meta = {}
    for name, spec in PART_SPEC.items():
        x, y, w, h, mass, shape, kind = spec
        sub = crop_to_pixels(sheet, (x, y, x + w, y + h))
        save(sub, "char", f"part_{name}.png")
        parts_meta[name] = dict(
            size=[sub.width, sub.height],
            mass=mass,
            shape=shape,
            kind=kind,
            anchors={k: list(v) for k, v in ANCHORS[name].items()},
            far=name in FAR_PARTS,
        )

    rest = compute_rest(parts_meta)
    for name, meta in parts_meta.items():
        meta["rest"] = [round(rest[name][0], 3), round(rest[name][1], 3)]

    # Verify every joint closes exactly.
    worst = 0.0
    for (p, pa, c, ca, _l, _s, _st) in JOINTS:
        pox, poy = anchor_offset(parts_meta[p]["size"], parts_meta[p]["anchors"][pa])
        cox, coy = anchor_offset(parts_meta[c]["size"], parts_meta[c]["anchors"][ca])
        a = (rest[p][0] + pox, rest[p][1] + poy)
        b = (rest[c][0] + cox, rest[c][1] + coy)
        worst = max(worst, abs(a[0] - b[0]), abs(a[1] - b[1]))

    rig = dict(
        note=(
            "Generated by tools/cut_assets.py -- do not hand edit, edit that script. "
            "Units are sprite pixels; characters face +X (right); body origin is the "
            "ground point between the feet; y grows down."
        ),
        facing="right",
        height=round(max(abs(rest[n][1]) + parts_meta[n]["size"][1] / 2 for n in rest), 2),
        head_parts=["head", "head_2", "head_3"],
        draw_order=DRAW_ORDER,
        parts=parts_meta,
        joints=[
            dict(parent=p, parent_anchor=pa, child=c, child_anchor=ca,
                 lower=lo, upper=hi, softness=soft, stiffness=stiff)
            for (p, pa, c, ca, (lo, hi), soft, stiff) in JOINTS
        ],
        joint_error=round(worst, 4),
    )
    with open(os.path.join(ASSETS, "char", "rig.json"), "w") as fh:
        json.dump(rig, fh, indent=1)
    print(f"character: {len(parts_meta)} parts, {len(JOINTS)} joints, "
          f"height {rig['height']}px, anchor error {worst:.4f}")


# --------------------------------------------------------------------------
# weapons
# --------------------------------------------------------------------------
# Hand-curated picks from the atlas. Each entry: name, row top-left (x, y),
# crop size (w, h) and gameplay stats. Muzzle/grip are measured from the
# cropped image in build_weapons().
GUNS = [
    # name,        x,   y,   w,  h,  kind,    class/gameplay
    ("rifle_black", 2,   5, 35, 10, "auto",   dict(damage=13, rate=0.10, spread=1.6, speed=1500, mag=30, reload=1.9, recoil=28, auto=True)),
    ("rifle_orange", 84, 5, 35, 10, "auto",   dict(damage=11, rate=0.085, spread=2.4, speed=1450, mag=35, reload=2.1, recoil=24, auto=True)),
    ("rifle_folded", 39, 5, 35, 8,  "auto",   dict(damage=15, rate=0.115, spread=1.2, speed=1600, mag=25, reload=1.8, recoil=32, auto=True)),
    ("lmg",         2,  20, 36, 11, "auto",   dict(damage=16, rate=0.075, spread=3.2, speed=1500, mag=60, reload=3.0, recoil=30, auto=True)),
    ("rifle_gray",  40, 20, 35, 9,  "auto",   dict(damage=12, rate=0.11, spread=2.0, speed=1550, mag=30, reload=2.0, recoil=26, auto=True)),
    ("smg",         83, 20, 35, 11, "auto",   dict(damage=9, rate=0.055, spread=4.0, speed=1350, mag=40, reload=1.7, recoil=18, auto=True)),
    ("pdw",        120, 19, 35, 12, "auto",   dict(damage=10, rate=0.07, spread=3.0, speed=1400, mag=45, reload=2.2, recoil=20, auto=True)),
    ("pistol",       2, 36, 14, 12, "pistol", dict(damage=22, rate=0.20, spread=0.8, speed=1400, mag=15, reload=1.4, recoil=22, auto=False)),
    ("pistol2",     41, 36, 14, 12, "pistol", dict(damage=26, rate=0.26, spread=0.6, speed=1450, mag=12, reload=1.5, recoil=26, auto=False)),
    ("uzi",          2, 53, 27, 11, "auto",   dict(damage=8, rate=0.05, spread=5.0, speed=1300, mag=32, reload=1.6, recoil=14, auto=True)),
    ("shorty",      66, 53, 27, 11, "auto",   dict(damage=10, rate=0.06, spread=4.4, speed=1300, mag=30, reload=1.9, recoil=16, auto=True)),
    ("dmr",          2, 91, 46, 10, "rifle",  dict(damage=45, rate=0.55, spread=0.4, speed=1900, mag=10, reload=2.6, recoil=75, auto=False)),
    ("rifle_green", 50, 91, 46, 10, "rifle",  dict(damage=38, rate=0.45, spread=0.8, speed=1850, mag=12, reload=2.4, recoil=65, auto=False)),
    ("sniper",     104, 91, 46, 10, "rifle",  dict(damage=60, rate=0.75, spread=0.2, speed=2100, mag=8,  reload=3.0, recoil=95, auto=False)),
    ("battle_rifle", 2, 106, 35, 8, "rifle",  dict(damage=34, rate=0.32, spread=0.6, speed=1800, mag=12, reload=2.4, recoil=58, auto=False)),
]


def build_weapons() -> None:
    atlas = load_from_zip("pixelguns_demo.zip", "assets/pixelguns_demo.png")
    a = np.array(atlas)
    meta = {}

    for idx, (name, x, y, w, h, kind, stats) in enumerate(GUNS):
        sub = atlas.crop((x, y, x + w, y + h))
        arr = np.array(sub)
        solid = arr[:, :, 3] > 0

        # Grip: the lowest solid pixel -> the hand sits there.
        ys, xs = np.where(solid)
        lowest = ys.max()
        grip_xs = xs[ys >= lowest]
        grip = (int(grip_xs.mean()), int(lowest))
        # Muzzle: the right-most solid pixel on the top-most (barrel) row band.
        # Search the upper half only, so a stock doesn't win.
        upper = solid[: max(2, solid.shape[0] // 2), :]
        if upper.any():
            uy, ux = np.where(upper)
            muzzle = (int(ux.max()), int(round(uy[ux == ux.max()].mean())))
        else:
            muzzle = (w - 1, 0)
        # shoulder/support point: a second hand rest, near the grip but forward
        support = (min(w - 1, grip[0] + max(4, w // 3)), max(0, grip[1] - 2))

        save(sub, "weapons", f"{name}.png")
        meta[name] = dict(
            texture=f"{name}.png",
            kind=kind,
            size=[w, h],
            muzzle=list(muzzle),
            grip=list(grip),
            support=list(support),
            hold=dict(angle=-8.0),
            **stats,
        )

    # ---- muzzle flash -----------------------------------------------------
    flash = Image.new("RGBA", (17, 13), (0, 0, 0, 0))
    d = ImageDraw.Draw(flash)
    core = (255, 246, 210, 255)
    mid = (255, 198, 92, 235)
    edge = (255, 138, 40, 140)
    # star burst pointing +X
    d.polygon([(0, 6), (7, 4), (15, 6), (7, 8)], fill=mid)
    d.polygon([(2, 6), (6, 5), (11, 6), (6, 7)], fill=core)
    d.polygon([(4, 0), (7, 4), (4, 6), (2, 4)], fill=edge)
    d.polygon([(4, 12), (7, 8), (4, 6), (2, 8)], fill=edge)
    d.polygon([(7, 4), (9, 1), (10, 4), (9, 5)], fill=edge)
    d.polygon([(7, 8), (9, 11), (10, 8), (9, 7)], fill=edge)
    save(flash, "weapons", "muzzle_flash.png")

    with open(os.path.join(ASSETS, "weapons", "guns.json"), "w") as fh:
        json.dump(dict(guns=meta), fh, indent=1)
    print(f"weapons: {len(meta)}")


# --------------------------------------------------------------------------
# map tiles (procedural, pixel art, palette lifted from the gun pack)
# --------------------------------------------------------------------------
# Palette from pixelguns_demo.png / extras.png
C_DARK = (22, 26, 29, 255)
C_BODY = (42, 48, 51, 255)
C_LIGHT = (59, 66, 70, 255)
C_EDGE = (86, 96, 101, 255)
C_GREEN = (59, 84, 46, 255)
C_GREEN_L = (69, 96, 53, 255)
C_GOLD = (242, 185, 43, 255)
C_RED = (200, 55, 46, 255)
C_BLUE = (46, 73, 200, 255)


def build_tiles() -> None:
    T = 16
    tiles: dict[str, Image.Image] = {}

    def tile(fill, edge_top, edge_side, speckle=()):
        img = Image.new("RGBA", (T, T), fill)
        d = ImageDraw.Draw(img)
        d.line([(0, 0), (T - 1, 0)], fill=edge_top)
        d.line([(0, 1), (T - 1, 1)], fill=edge_top)
        d.line([(0, T - 1), (T - 1, T - 1)], fill=edge_side)
        d.line([(T - 1, 0), (T - 1, T - 1)], fill=edge_side)
        for (sx, sy) in speckle:
            d.point((sx, sy), fill=edge_side)
        return img

    speck = [(3, 5), (11, 7), (6, 11), (13, 12), (8, 4)]
    tiles["ground"] = tile(C_BODY, C_EDGE, C_DARK, speck)
    tiles["ground_top"] = tile(C_BODY, C_GREEN_L, C_DARK, speck)
    tiles["metal"] = tile(C_LIGHT, C_EDGE, C_DARK, [(4, 6), (9, 10)])
    tiles["concrete"] = tile((70, 70, 66, 255), (96, 96, 90, 255), (44, 44, 42, 255), speck)
    tiles["crate"] = Image.new("RGBA", (T, T), (92, 68, 44, 255))
    d = ImageDraw.Draw(tiles["crate"])
    d.rectangle([0, 0, T - 1, T - 1], outline=(56, 40, 26, 255))
    d.line([(2, 2), (T - 3, T - 3)], fill=(122, 92, 60, 255))
    d.line([(T - 3, 2), (2, T - 3)], fill=(122, 92, 60, 255))
    d.rectangle([0, 0, T - 1, 1], fill=(122, 92, 60, 255))
    tiles["hazard"] = Image.new("RGBA", (T, T), C_GOLD)
    d = ImageDraw.Draw(tiles["hazard"])
    for i in range(-T, T, 6):
        d.line([(i, T), (i + T, 0)], fill=C_DARK, width=3)
    tiles["glass"] = Image.new("RGBA", (T, T), (120, 190, 210, 90))
    d = ImageDraw.Draw(tiles["glass"])
    d.rectangle([0, 0, T - 1, T - 1], outline=(180, 230, 245, 160))
    d.line([(3, T - 2), (T - 3, 2)], fill=(220, 245, 255, 120))
    tiles["ladder"] = Image.new("RGBA", (T, T), (0, 0, 0, 0))
    d = ImageDraw.Draw(tiles["ladder"])
    d.rectangle([2, 0, 4, T - 1], fill=C_LIGHT)
    d.rectangle([T - 5, 0, T - 3, T - 1], fill=C_LIGHT)
    for yy in (3, 8, 12):
        d.line([(2, yy), (T - 3, yy)], fill=C_EDGE)

    sheet_w = T * len(tiles)
    sheet = Image.new("RGBA", (sheet_w, T), (0, 0, 0, 0))
    names = []
    for i, (name, img) in enumerate(tiles.items()):
        sheet.paste(img, (i * T, 0))
        names.append(name)
    save(sheet, "map", "tiles.png")
    with open(os.path.join(ASSETS, "map", "tiles.json"), "w") as fh:
        json.dump(dict(tile_size=T, columns=names), fh, indent=1)
    print(f"tiles: {len(names)}")


# --------------------------------------------------------------------------
# background (parallax city silhouettes) + vignette
# --------------------------------------------------------------------------
def build_background() -> None:
    W, H = 512, 288
    rng = np.random.default_rng(7)
    sky = np.zeros((H, W, 4), np.uint8)
    top = np.array([18, 22, 34], float)
    bottom = np.array([52, 44, 60], float)
    for y in range(H):
        t = y / (H - 1)
        col = top * (1 - t) + bottom * t
        sky[y, :, :3] = col.astype(np.uint8)
        sky[y, :, 3] = 255
    sky_img = Image.fromarray(sky, "RGBA")
    d = ImageDraw.Draw(sky_img)

    # stars / lights
    for _ in range(90):
        x = int(rng.integers(0, W))
        y = int(rng.integers(0, H // 2))
        c = int(rng.integers(90, 190))
        d.point((x, y), fill=(c, c, min(255, c + 30), 255))

    def skyline(base_y: int, height: int, colour, spacing: int, minw: int, maxw: int):
        x = -10
        while x < W + 10:
            bw = int(rng.integers(minw, maxw))
            bh = int(rng.integers(height // 3, height))
            top_y = base_y - bh
            d.rectangle([x, top_y, x + bw, base_y], fill=colour)
            # windows
            if colour[3] > 200:
                for wy in range(top_y + 4, base_y - 4, 7):
                    for wx in range(x + 3, x + bw - 2, 6):
                        if rng.random() < 0.28:
                            wc = C_GOLD if rng.random() < 0.7 else (150, 190, 230, 255)
                            d.point((wx, wy), fill=wc)
                            d.point((wx + 1, wy), fill=wc)
            x += bw + int(rng.integers(2, spacing))

    skyline(H - 40, 130, (34, 34, 52, 255), 14, 22, 60)
    skyline(H - 18, 90, (26, 27, 40, 255), 10, 18, 44)
    skyline(H, 46, (16, 17, 24, 255), 8, 14, 30)
    save(sky_img, "bg", "city.png")

    # tileable fog/ground gradient strip
    fog = Image.new("RGBA", (64, 96), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fog)
    for y in range(96):
        a = int(70 * (y / 95) ** 1.6)
        fd.line([(0, y), (63, y)], fill=(120, 140, 180, a))
    save(fog, "bg", "fog.png")
    print("background: ok")


def build_fx() -> None:
    # bullet tracer (1x3) and a soft light blob for PointLight2D
    tracer = Image.new("RGBA", (8, 3), (0, 0, 0, 0))
    d = ImageDraw.Draw(tracer)
    d.line([(0, 1), (6, 1)], fill=(255, 240, 190, 200))
    d.point((7, 1), fill=(255, 255, 255, 255))
    save(tracer, "fx", "tracer.png")

    light = Image.new("RGBA", (128, 128), (0, 0, 0, 0))
    px = light.load()
    for y in range(128):
        for x in range(128):
            dx = (x - 63.5) / 63.5
            dy = (y - 63.5) / 63.5
            r = (dx * dx + dy * dy) ** 0.5
            a = max(0.0, 1.0 - r)
            a = int(255 * (a ** 2.2))
            px[x, y] = (255, 255, 255, a)
    save(light, "fx", "light.png")
    print("fx: ok")


def main() -> None:
    os.makedirs(ASSETS, exist_ok=True)
    build_character()
    build_weapons()
    build_tiles()
    build_background()
    build_fx()


if __name__ == "__main__":
    main()
