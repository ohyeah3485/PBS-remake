# Next steps

The project has a playable spawn/fight/death/respawn loop, but its physics still
needs runtime playtesting and tuning. In particular, the active-ragdoll recovery
attempt has passed static checks only and is not yet confirmed in Godot. These
are the remaining pieces, roughly in order of payoff.

## 1. Play it and tune it first

The balance gains were checked in the simplified model (`tools/sim_balance.py`),
not against the full Godot ragdoll. Open the project, run it, and spend ten
minutes in the F1 panel. `muscle_strength` and `move_accel` affect the character;
`run_tilt` is not visibly wired yet because `Balancer.leaning` is never assigned.
If standing feels too stiff, reduce `muscle_strength` in small steps and watch
for wobble or renewed falls.

## 2. Climbing and ladders

`|` tiles are already parsed out of the map. To make them work, in
`Level._build_collision()` collect vertical runs of `|` into `Area2D`s, and in
`Balancer._legs()` switch to a "grab" gait when the character's chest overlaps
one: the servos should pull the feet towards alternating points on the ladder
instead of the ground. Because hands are already servoed, climbing is mostly a
matter of changing the hand targets to the rungs.

## 3. Arms that look right in both directions

The art faces right and is mirrored with `flip_h`. Mirroring also flips the
gun (the weapon handles this by never drawing upside down), but the *near* and
*far* arms do not swap roles, so aiming left makes the support arm look like
the trigger arm. Fix: in `Ragdoll.set_facing()`, swap the roles of `uarm_n` and
`uarm_f` (and their children) when facing left, and let `Balancer._arms()` use
whichever is currently "near".

## 4. Weapon parts and animation

The RDU versions of the guns (bolt/slide/magazine separated) are in the
`.aseprite` files inside `pixelguns_demo.zip`. Slicing those and adding a
`WeaponAnimator` that snaps the slide back on fire and swaps the magazine on
reload is a contained, high-visual-payoff job.

## 5. A real level format

`arena.txt` is deliberately dumb: one char per tile, done. The next step is a
JSON sidecar with named objects (triggers, doors, spawn waves, checkpoints) or
a small `.tres` custom resource. `Level._collect_spawns()` is the function to
extend.

## 6. Menus and persistence

There is no title screen, no pause, no settings save. `GameSettings` was written
so that persisting is a ten-line job (`JSON.stringify(values)` into
`user://settings.cfg` in `_exit_tree`, load in `_ready`). Pause can go through
`get_tree().paused`; every gameplay node already uses the default process mode,
and the HUD/tuning panel are `PROCESS_MODE_ALWAYS`.

## 7. Performance notes

At 120 physics ticks with 18 rigid bodies per character, ~6 characters is
comfortable. If you push past that:

- the biggest win is `can_sleep = true` on ragdoll parts when far from the
  camera (currently false so muscles always respond);
- `continuous_cd = CCD_MODE_CAST_SHAPE` on every part is overkill -- only the
  hands, feet and head need it;
- `DebrisCleanup` already caps loose debris at 180 bodies and 22 s of life.

## 8. Known limitations

- No audio listener node, so positional audio uses the viewport's default
  listener: fine for this camera, but panning is approximate.
- Hitstop sets `Engine.time_scale` globally; if you add UI tweens during a
  freeze, mark them `Tween.set_ignore_time_scale(true)`.
- `player_controller.gd` uses `get_viewport().get_mouse_position()` plus the
  camera transform. That is correct for a fixed-size viewport with the
  `canvas_items` stretch mode this project uses; if you change the stretch mode,
  aim will drift.
- Corpses fade out after 9 s and vanish after 11 s. If you want persistent
  carnage, raise `CORPSE_LIFETIME` in `ragdoll.gd` and the debris cap in
  `debris_cleanup.gd` together.
