# PBS Remake -- side-scrolling physics shooter

A Godot 4.7 project. Everything is a ragdoll: the player, the enemies, the
dummies. There are no character animations -- the figures walk, aim, fall over
and come apart because the physics engine is doing it.

## Run it

1. Open Godot 4.7+.
2. **Import** -> pick `game/project.godot` (this folder), not the repo root.
3. Press <kbd>F5</kbd>.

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
| <kbd>F5</kbd> | restart |

## Where things live

| Path | What |
| --- | --- |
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
