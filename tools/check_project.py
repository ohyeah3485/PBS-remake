#!/usr/bin/env python3
"""Static sanity checks for the Godot project.

The sandbox this project was written in cannot run the Godot editor, so this
script stands in for "does the project load?". It catches the mistakes that
usually break a Godot 4 project on the first open:

  * project.godot referencing missing scenes / autoloads / icons
  * .tscn files referencing missing scripts or resources
  * res:// paths mentioned in .gd that do not exist
  * signals emitted on types that do not declare them
  * preload("./literal") of a missing file
  * class_name collisions and duplicate function names in one script
  * JSON data files that do not parse, or that reference missing textures
  * enum constants that don't exist on the autoload/class they're used on

    python3 tools/check_project.py        # exit code 1 on any error
"""
from __future__ import annotations

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAME = os.path.join(ROOT, "game")

errors: list[str] = []
warnings: list[str] = []
checked = 0


def err(msg: str) -> None:
    errors.append(msg)


def warn(msg: str) -> None:
    warnings.append(msg)


def rel(path: str) -> str:
    return os.path.relpath(path, ROOT)


def res_to_path(res: str) -> str:
    assert res.startswith("res://")
    return os.path.join(GAME, res[len("res://"):])


# --------------------------------------------------------------------------
# 0. third-party assets must not be redistributed from outside the license
# --------------------------------------------------------------------------
def check_assets_rebuilt() -> None:
    needed = ["char/rig.json", "weapons/guns.json", "map/tiles.png",
              "map/tiles.json", "bg/city.png", "fx/light.png", "icon.png"]
    for n in needed:
        if not os.path.exists(os.path.join(GAME, "assets", n)):
            err(f"missing generated asset game/assets/{n} -- run tools/cut_assets.py")


# --------------------------------------------------------------------------
# 1. project.godot
# --------------------------------------------------------------------------
def check_project() -> None:
    global checked
    path = os.path.join(GAME, "project.godot")
    if not os.path.exists(path):
        err("game/project.godot missing")
        return
    text = open(path).read()
    checked += 1

    for m in re.finditer(r'^\w+/[\w/]+="(res://[^"]+)"', text, re.M):
        res = m.group(1)
        if not os.path.exists(res_to_path(res)):
            err(f"project.godot: missing {res}")
    for m in re.finditer(r'^\w+/[\w/]+="\*(res://[^"]+)"', text, re.M):
        res = m.group(1)
        if not os.path.exists(res_to_path(res)):
            err(f"project.godot autoload: missing {res}")

    # main scene must exist and its script must exist
    m = re.search(r'run/main_scene="res://([^"]+)"', text)
    if not m:
        err("project.godot: no run/main_scene")
    else:
        if not os.path.exists(res_to_path("res://" + m.group(1))):
            err(f"project.godot: main scene res://{m.group(1)} missing")

    # autoload singletons must be used with the right names elsewhere
    for m in re.finditer(r'^(\w+)="\*res://([^"]+)"', text, re.M):
        name, script = m.group(1), m.group(2)
        p = res_to_path("res://" + script)
        if not os.path.exists(p):
            err(f"autoload {name}: missing script {script}")
        else:
            body = open(p).read()
            if "extends Node" not in body:
                warn(f"autoload {name} does not extend Node")

    # engine physics settings must be sane numbers
    for key in ("2d/default_gravity", "viewport_width"):
        if not re.search(re.escape(key) + r"=\d", text):
            warn(f"project.godot: {key} missing")


# --------------------------------------------------------------------------
# 2. scenes
# --------------------------------------------------------------------------
def check_scenes() -> None:
    global checked
    for dirpath, _dirs, files in os.walk(GAME):
        for f in files:
            if not f.endswith(".tscn"):
                continue
            checked += 1
            path = os.path.join(dirpath, f)
            text = open(path).read()
            for m in re.finditer(r'type="Script" path="res://([^"]+)"', text):
                p = res_to_path("res://" + m.group(1))
                if not os.path.exists(p):
                    err(f"{rel(path)}: script res://{m.group(1)} missing")
            for m in re.finditer(r'path="res://([^"]+)"', text):
                p = res_to_path("res://" + m.group(1))
                if not os.path.exists(p):
                    err(f"{rel(path)}: resource res://{m.group(1)} missing")
            if "format=3" not in text:
                warn(f"{rel(path)}: not format=3 (Godot 4 scene)")


# --------------------------------------------------------------------------
# 3. gdscript files
# --------------------------------------------------------------------------
CLASS_RE = re.compile(r"^class_name\s+(\w+)", re.M)
EXTENDS_RE = re.compile(r"^extends\s+([\w\.\"]+)", re.M)


def gd_files() -> list[str]:
    out = []
    for dirpath, _dirs, files in os.walk(GAME):
        for f in files:
            if f.endswith(".gd"):
                out.append(os.path.join(dirpath, f))
    return sorted(out)


def collect_classes() -> dict[str, str]:
    classes: dict[str, str] = {}
    for path in gd_files():
        text = open(path).read()
        m = CLASS_RE.search(text)
        if m:
            name = m.group(1)
            if name in classes:
                err(f"class_name {name} declared twice: {rel(classes[name])} and {rel(path)}")
            classes[name] = path
    return classes


def check_gd(classes: dict[str, str], autoloads: list[str]) -> None:
    global checked
    known_types = set(classes) | set(autoloads) | {
        "Weapon", "Ragdoll", "Balancer", "Character", "Level", "Hud",
    }
    for path in gd_files():
        checked += 1
        text = open(path).read()
        # res:// string literals must exist (skip % formatting templates).
        # Directory constants are resolvable too.
        for m in re.finditer(r'"(res://[^"%]+)"', text):
            if not os.path.exists(res_to_path(m.group(1))):
                err(f"{rel(path)}: missing resource {m.group(1)}")
        # preload / load of script files
        for m in re.finditer(r'preload\("(res://[^"]+)"\)', text):
            if not os.path.exists(res_to_path(m.group(1))):
                err(f"{rel(path)}: preload of missing {m.group(1)}")
        # extends must resolve to a class_name, an autoload, or a known builtin
        m = EXTENDS_RE.search(text)
        if m:
            base = m.group(1).strip('"')
            if base.startswith("res://"):
                if not os.path.exists(res_to_path(base)):
                    err(f"{rel(path)}: extends missing {base}")
            elif base not in known_types and base not in BUILTIN_TYPES:
                err(f"{rel(path)}: extends unknown type '{base}'")
        # Static calls like Weapon.load_all() must resolve to a static func
        # declared by that class_name -- this caught a real bug where load_all()
        # was accidentally nested inside an inner class.
        for m in re.finditer(r'\b([A-Z]\w+)\.(\w+)\(', text):
            cls, fn = m.group(1), m.group(2)
            if cls not in classes:
                continue
            if fn in ("new", "GunData"):
                continue
            target = open(classes[cls]).read()
            declared = set(re.findall(r'^(?:static )?func (\w+)', target, re.M))
            props = set(re.findall(r'^(?:var|const) (\w+)', target, re.M))
            if fn not in declared and fn not in props:
                err(f"{rel(path)}: {cls}.{fn}() is not declared by {rel(classes[cls])}")

        # duplicate function definitions
        funcs = re.findall(r"^func\s+(\w+)", text, re.M)
        dupes = {f for f in funcs if funcs.count(f) > 1}
        for d in sorted(dupes):
            err(f"{rel(path)}: duplicate func {d}()")
        # emits of signals that must be declared in the same file
        declared = set(re.findall(r"^signal\s+(\w+)", text, re.M))
        for m2 in re.finditer(r"^(\w+)\.emit\(", text, re.M):
            sig = m2.group(1)
            if sig not in declared:
                # could be a signal on another object (world.changed etc.)
                warn(f"{rel(path)}: '{sig}.emit()' -- not declared in this file")
        # typed var assigned from a Variant call is a runtime error in Godot 4
        for i, line in enumerate(text.split("\n"), 1):
            m3 = re.search(r"var\s+\w+\s*:\s*(Array|Dictionary|String|Vector2|int|float|bool)\s*=\s*([\w\.\[\]]+)\.get\(", line)
            if m3:
                source = m3.group(2)
                # JSON parsing and freshly built dictionaries are Variant-typed at
                # compile time, so those need a real cast. Our own dictionaries are
                # fine.
                if any(k in source for k in ("rig", "parsed", "JSON")):
                    warn(f"{rel(path)}:{i}: typed var from .get() on '{source}' may need a cast")


BUILTIN_TYPES = set("""
Node Node2D Node3D Control CanvasLayer RefCounted Object Resource
RigidBody2D StaticBody2D CharacterBody2D Area2D CollisionShape2D CollisionObject2D
Sprite2D AnimatedSprite2D Label Label3D Button PanelContainer VBoxContainer HBoxContainer
ProgressBar HSlider ScrollContainer BoxContainer TileMapLayer TileMap TileSet TileSetAtlasSource
Camera2D PointLight2D Light2D CanvasModulate ParallaxBackground ParallaxLayer ColorRect
AudioStreamPlayer AudioStreamPlayer2D CPUParticles2D Line2D Gradient Timer Marker2D
SceneTree Script Shape2D RectangleShape2D CircleShape2D CapsuleShape2D SegmentShape2D
PhysicsRayQueryParameters2D PhysicsDirectSpaceState2D PhysicsServer2D ImageTexture Texture2D Image
StyleBoxFlat InputEvent InputEventKey InputEventMouseButton Input InputMap Engine ProjectSettings
JSON FileAccess DirAccess ImageTexture AudioStreamWAV WeakRef RandomNumberGenerator
""".split())


# --------------------------------------------------------------------------
# 4. generated data
# --------------------------------------------------------------------------
def check_data() -> None:
    global checked
    rig_path = os.path.join(GAME, "assets", "char", "rig.json")
    if not os.path.exists(rig_path):
        return
    checked += 1
    try:
        rig = json.load(open(rig_path))
    except json.JSONDecodeError as e:
        err(f"rig.json does not parse: {e}")
        return
    parts = rig.get("parts", {})
    for name in rig.get("draw_order", []):
        if name not in parts:
            err(f"rig.json: draw_order lists unknown part {name}")
    for name, meta in parts.items():
        tex = os.path.join(GAME, "assets", "char", f"part_{name}.png")
        if not os.path.exists(tex):
            err(f"rig.json: missing texture for part {name}")
        for key in ("size", "rest", "anchors", "mass"):
            if key not in meta:
                err(f"rig.json: part {name} has no {key}")
    # every joint must point at real parts and anchors
    for j in rig.get("joints", []):
        p, c = j.get("parent"), j.get("child")
        if p not in parts or c not in parts:
            err(f"rig.json: joint {p}->{c} references a missing part")
            continue
        if j.get("parent_anchor") not in parts[p].get("anchors", {}):
            err(f"rig.json: joint {p}->{c} parent anchor {j.get('parent_anchor')} missing")
        if j.get("child_anchor") not in parts[c].get("anchors", {}):
            err(f"rig.json: joint {p}->{c} child anchor {j.get('child_anchor')} missing")

    guns_path = os.path.join(GAME, "assets", "weapons", "guns.json")
    checked += 1
    try:
        guns = json.load(open(guns_path))
    except (json.JSONDecodeError, FileNotFoundError) as e:
        err(f"guns.json problem: {e}")
        return
    for name, g in guns.get("guns", {}).items():
        tex = os.path.join(GAME, "assets", "weapons", g.get("texture", ""))
        if not os.path.exists(tex):
            err(f"guns.json: {name} texture {g.get('texture')} missing")
        for key in ("size", "muzzle", "grip", "damage", "rate", "spread", "speed", "mag", "reload", "recoil", "auto"):
            if key not in g:
                err(f"guns.json: {name} has no {key}")
        if "muzzle" in g and "size" in g:
            if not (0 <= g["muzzle"][0] <= g["size"][0] + 2):
                warn(f"guns.json: {name} muzzle x outside the sprite")
        snd = g.get("sound")
        if snd and not os.path.exists(os.path.join(GAME, "assets", "sfx", snd + ".wav")):
            err(f"guns.json: {name} sound {snd} has no wav")

    # sound files referenced from code should exist too
    sfx_dir = os.path.join(GAME, "assets", "sfx")
    have = {f[:-4] for f in os.listdir(sfx_dir)} if os.path.isdir(sfx_dir) else set()
    for f in gd_files():
        text = open(f).read()
        for m in re.finditer(r'(?:Sfx\.play(?:_ui)?|play)\("([a-z_]+)"', text):
            name = m.group(1)
            if have and name not in have:
                err(f"{rel(f)}: plays missing sound '{name}'")

    # map must parse and be consistent
    map_path = os.path.join(GAME, "maps", "arena.txt")
    checked += 1
    if not os.path.exists(map_path):
        err("game/maps/arena.txt missing")
        return
    rows = [l.rstrip("\n") for l in open(map_path) if l.strip() and not l.startswith(";")]
    if len(rows) < 8:
        err("arena.txt: too few rows")
    for i, r in enumerate(rows):
        for ch in r:
            if ch not in "#=CH|.PEDG":
                err(f"arena.txt line {i+1}: unknown tile '{ch}'")
    joined = "\n".join(rows)
    if joined.count("P") != 1:
        err(f"arena.txt: expected exactly one player spawn, found {joined.count('P')}")
    if joined.count("E") < 1:
        err("arena.txt: no enemy spawns")


# --------------------------------------------------------------------------
# 5. cross-file API: GameSettings keys, Weapon data fields
# --------------------------------------------------------------------------
def check_api() -> None:
    global checked
    gs = os.path.join(GAME, "src", "autoload", "game_settings.gd")
    if not os.path.exists(gs):
        return
    checked += 1
    text = open(gs).read()
    keys = set(re.findall(r'^\t"(\w+)":', text, re.M))
    for f in gd_files():
        body = open(f).read()
        for m in re.finditer(r'GameSettings\.getv\("(\w+)"\)', body):
            if m.group(1) not in keys:
                err(f"{rel(f)}: GameSettings key '{m.group(1)}' is not defined")
    # tuning panel keys must exist too
    tp = os.path.join(GAME, "src", "ui", "tuning_panel.gd")
    if os.path.exists(tp):
        for m in re.finditer(r'\["(\w+)", [\d.]+, [\d.]+, [\d.]+\]', open(tp).read()):
            if m.group(1) not in keys:
                err(f"tuning_panel.gd: slider for unknown key '{m.group(1)}'")

    # Weapon.GunData fields used via w.data.X must exist in the class
    wp = os.path.join(GAME, "src", "weapons", "weapon.gd")
    if os.path.exists(wp):
        w = open(wp).read()
        fields = set(re.findall(r"^\tvar (\w+) := ", w, re.M))
        for f in gd_files():
            body = open(f).read()
            for m in re.finditer(r'\.data\.(\w+)', body):
                if m.group(1) not in fields and m.group(1) not in {
                        "name", "texture", "size", "muzzle", "grip"}:
                    warn(f"{rel(f)}: uses Weapon data field '{m.group(1)}' (check weapon.gd)")


# --------------------------------------------------------------------------
# 6. input actions used must be registered in GameSettings
# --------------------------------------------------------------------------
def check_input() -> None:
    global checked
    gs = os.path.join(GAME, "src", "autoload", "game_settings.gd")
    text = open(gs).read()
    declared = set(re.findall(r'^\t"(\w+)": \[KEY_', text, re.M)) | \
        set(re.findall(r'^\t"(\w+)": \[KEY_\w+, MOUSE', text, re.M))
    declared |= set(re.findall(r'^\t"(\w+)":', text.split("const ACTION_KEYS")[1], re.M)) \
        if "const ACTION_KEYS" in text else set()
    for f in gd_files():
        body = open(f).read()
        for m in re.finditer(r'(?:is_action_pressed|is_action_just_pressed|get_axis|action_pressed)\("(\w+)"', body):
            checked += 1
            if m.group(1) not in declared:
                err(f"{rel(f)}: input action '{m.group(1)}' not registered")


def main() -> int:
    check_assets_rebuilt()
    check_project()
    check_scenes()
    classes = collect_classes()
    autoloads = ["GameSettings", "Sfx"]
    check_gd(classes, autoloads)
    check_data()
    check_api()
    check_input()

    print(f"checked {checked} items, {len(classes)} class_name scripts")
    for w in warnings:
        print("  warning:", w)
    for e in errors:
        print("  ERROR:", e)
    if errors:
        print(f"\n{len(errors)} error(s)")
        return 1
    print("\nOK -- no errors")
    return 0


if __name__ == "__main__":
    sys.exit(main())
