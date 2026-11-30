# PBS Remake

A 2D character-action prototype built in **Godot 4.7** from the two asset
packs already in this repository. The current startup scene is a physics-free
Animation Lab: it assembles the existing cut sprites into a joint-pivot rig and
plays keyframed idle, walk, jump, fall, and land clips. The original
physics-based shooter remains available in `game/scenes/main.tscn` while
animation work is the focus.

```
game/                 the Godot project (open game/project.godot)
  assets/             generated from the zipped packs -- see tools/
  maps/arena.txt      the level, in plain ASCII you can edit by hand
  src/                scripts
tools/                asset pipeline + checkers (Python, no Godot needed)
docs/                 how the ragdoll, balance and weapon systems work
dummy.zip             source pack: segmented character art
pixelguns_demo.zip    source pack: gun sprite atlas
```

## Getting started

1. Install **Godot 4.7** (standard build; the project uses the Compatibility
   renderer so it runs anywhere).
2. Import `game/project.godot`.
3. Press <kbd>F5</kbd> to run the Animation Lab.

In the lab, <kbd>A</kbd>/<kbd>D</kbd> (or arrows) play the walk cycle,
<kbd>Space</kbd> or <kbd>W</kbd> triggers a jump, and <kbd>Esc</kbd> opens the
original shooter. To run the shooter directly from the editor, open
`game/scenes/main.tscn` and press <kbd>F6</kbd>.

## What's implemented

- **Animation Lab.** The current startup is a physics-free preview built from
  the cut-sprite rig; an `AnimationPlayer` drives idle, walk, jump, fall and
  landing poses around the authored joint pivots.
- **Active ragdolls.** The retained shooter scene has 16 physical parts and 15
  pin joints; muscles keep the body standing, drive the gait and aim solvers,
  and respond to recoil, dismemberment and head loss.
- **Capture-point balance.** Foot placement is derived from body velocity
  (`x + vx/omega`) and is intended to help a physics biped stay upright while
  running. Gains pass a simplified numerical model; see `tools/sim_balance.py`.
- **Active-ragdoll recovery.** All body parts stay dynamic. Custom per-joint PD
  torques, planted feet and bracing arms attempt to right a tilted character
  without a snap or freeze. See `docs/get-up-recovery.md` for details and test
  steps; in-game recovery still needs verification in Godot.
- **15 guns** with individual damage/rate/spread/recoil/mag/reload, bullets that
  travel, drop, spark off walls and knock limbs around.
- **Temporary flat test arena** (184x34 tiles) with player/enemy/dummy spawns
  and weapon pickups. The previous multi-level arena is preserved in
  `game/maps/arena_full.txt` for later; the flat map is the current test setup.
- **Bots** use the same ragdoll physics. They can strafe and hunt for guns;
  shooting is disabled by default during this test phase and can be re-enabled
  per bot with `shooting_enabled`.
- **Feedback:** trauma-based screen shake, hitstop, blood, spinning gibs,
  shell casings, muzzle light, 20 procedurally synthesized sounds.
- **Live tuning:** every constant in the game is a slider in the F1 panel.

## Tooling (no Godot required)

```sh
python3 tools/cut_assets.py      # rebuild every image asset from the zipped packs
python3 tools/make_sfx.py        # rebuild all 20 sounds (pure numpy)
python3 tools/make_map.py        # rebuild the arena (+ --preview renders a PNG)
python3 tools/preview_rig.py     # render the ragdoll rig to tools/out/*.png
python3 tools/sim_balance.py     # verify the balance gains still hold up
python3 tools/check_project.py   # lint the project: paths, classes, data, API
```

`check_project.py` is the closest thing to "does it open in Godot" that can run
headless: it resolves every `res://` path, `.tscn` reference, autoload, JSON
data file, `GameSettings` key, input action and gun stat.

## Licences

The art in `dummy.zip` and `pixelguns_demo.zip` is by RandGameDev / André Nunes
and ships with a licence that allows use in commercial and non-commercial
projects but **not** redistribution or resale as an asset pack. The derivatives
in `game/assets/char` and `game/assets/weapons` are cut from those files for use
inside this game only -- see `ASSETS-LICENSE.md` before publishing.

Everything else in this repository (scripts, generated tiles, background,
sounds) is original.

## Status / next steps

See `docs/next-steps.md`: climbing, a level format with triggers, weapon
animations (bolt/slide parts from the RDU sprites), and a real menu.
