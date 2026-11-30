# Next steps

The project now starts in a physics-free Animation Lab built from the existing
segmented character art. This is the current focus: the pivot hierarchy and
keyframed clips live in `src/actors/animated_rig.gd`, and the preview controls
are in `src/world/animation_lab.gd`. The original physics shooter remains in
`scenes/main.tscn`; its active-ragdoll recovery is still unverified and is
deferred while the animation set is developed.

## 1. Extend the animation set

The lab currently has looping idle and walk clips plus jump, fall and landing
poses. Tune the joint keyframes in `AnimatedRig._build_animations()`, then add
crouch, run, aim, hurt and weapon-fire clips. Once the poses feel right, consider
moving the clip data into reusable `.tres` resources so the Animation panel can
edit them without changing script code.

## Deferred physics-shooter work

The following sections are backlog for `scenes/main.tscn`, not the current
animation task.

### Play it and tune the shooter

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

The default flat arena spawns one player, four enemies and two dummies. Each
active ragdoll has 16 physical parts and 15 pin joints, and the project runs at
120 physics ticks per second. That is up to 112 rigid bodies and 105 pin joints
before debris; it may be demanding on slower hardware. There is no Godot
runtime benchmark in this repository, so do not treat an estimated character
count as a performance guarantee.

A code-level performance pass now:

- keeps shape-cast CCD on the head, hands and feet only; other parts use
  discrete collision checks (tunnelling behavior still needs in-game testing);
- uses two short foot probes during upright movement, scanning other body parts
  only when tilted/recovering, with a longer pelvis fallback only if recovery
  has no nearby support hit;
- refreshes bot target selection every 0.2 seconds while movement and aiming
  still update each physics frame;
- caches the pelvis-connected body set for balance-inertia calculations and
  rebuilds it when an intact character loses a joint;
- avoids physics-server direct-state lookups in the per-joint motor loop.

These changes have passed static checks only and have not been profiled in
Godot. To diagnose a slow run, use Godot's Profiler on the same scene and check
whether physics, script time or rendering dominates. The root `main.gd` node's
`enemy_count` and `dummy_count` exports now cap map spawns; set both to zero in
the Inspector to compare a single-player run before changing the 120 Hz physics
rate, since recovery behavior has not been retested at a different tick rate.
The editor's warning count alone does not identify the performance bottleneck.
`can_sleep` is still disabled for ragdoll parts because the muscle controller
actively drives them. Debris is capped at 180 bodies and 22 s of life.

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
