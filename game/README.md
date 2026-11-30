# PBS Remake -- Animation Lab + shooter prototype

A Godot 4.7 project. The default startup is a physics-free 2D Animation Lab
that assembles the character's segmented sprites into a joint-pivot rig and
plays keyframed clips. The original side-scrolling physics shooter remains in
`scenes/main.tscn` for later.

## Run it

1. Open Godot 4.7+.
2. **Import** -> pick `game/project.godot` (this folder), not the repo root.
3. Press <kbd>F5</kbd> to run the Animation Lab.

In the lab, use <kbd>A</kbd>/<kbd>D</kbd> or the arrows to walk, <kbd>Space</kbd>
or <kbd>W</kbd> to jump, and <kbd>Esc</kbd> to return to the shooter. To run the
shooter directly, open `scenes/main.tscn` and press <kbd>F6</kbd>.

## Shooter controls (`scenes/main.tscn`)

| Key | Action |
| --- | --- |
| <kbd>A</kbd>/<kbd>D</kbd> | move (the body leans, the legs are force-driven) |
| <kbd>Space</kbd> | jump |
| mouse | aim (the gun aims; the arms chase it) |
| <kbd>LMB</kbd>/<kbd>Z</kbd> | fire |
| <kbd>R</kbd> | reload |
| <kbd>F</kbd> | grab / drop a gun |
| <kbd>Q</kbd> / wheel | cycle guns (demo shortcut) |
| <kbd>Shift</kbd> | slow motion |
| <kbd>F1</kbd> | physics tuning panel |
| <kbd>F2</kbd> | hide the HUD |

## Where things live

| Path | What |
| --- | --- |
| `src/actors/animated_rig.gd` | hierarchical sprite rig and AnimationPlayer clips |
| `src/world/animation_lab.gd` | no-physics preview controls and stage |
| `src/core/ragdoll.gd` | 16 physical parts + 15 pin joints, damage, dismemberment |
| `src/core/balancer.gd` | the "muscles": balance, gait, aim, recoil and active recovery |
| `src/actors/character.gd` | health, weapons, facing, death (shared by player and bot) |
| `src/actors/player_controller.gd` | keyboard/mouse -> intent |
| `src/actors/bot_brain.gd` | a bot that has to deal with the same physics |
| `src/weapons/weapon.gd` | gun behaviour, reads `assets/weapons/guns.json` |
| `src/combat/projectile.gd` | raycast bullets with spread, drop and knockback |
| `src/world/level.gd` | builds tiles + collision from `maps/arena.txt` |
| `src/world/main.gd` | spawns, feedback bus (shake, hitstop, blood, gibs) |
| `src/ui/hud.gd` | HUD, crosshair, hit markers |
| `src/ui/tuning_panel.gd` | F1 sliders, writes straight into `GameSettings` |

## Assets

`assets/` is generated from the two licensed packs committed at the repo root
(`dummy.zip`, `pixelguns_demo.zip`) by the scripts in `../tools/`. Do not edit
the generated files by hand -- edit the source sheet or the script and re-run:

```sh
python3 tools/cut_assets.py     # character parts + rig.json, guns, tiles, bg, fx
python3 tools/make_sfx.py       # every .wav in assets/sfx
python3 tools/make_map.py       # maps/arena.txt (+ --preview for a PNG)
```

See `../docs/` for the systems tour and tuning notes.
