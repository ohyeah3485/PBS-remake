# Active-ragdoll recovery

Recovery stays physics-driven. It does **not** freeze the body, teleport limbs,
or play a get-up animation. Each attached body part remains a dynamic
`RigidBody2D` and continues to collide and respond to hits. The controller sends
forces and torques to the parts; the existing `PinJoint2D` constraints keep
attached limbs connected.

## What the controller does

1. **Detects a fall.** Two short rays below the feet are checked every physics
   update. If neither foot is close to the world, the controller probes other
   parts only when the body is tilted or already recovering; a hand, torso,
   head, pelvis or leg can provide support. It uses the closest nearby hit as
   the floor target. During recovery, if no part is close to the ground, one
   longer pelvis ray can still provide a hand-bracing target without marking
   the character grounded. A character is considered badly tilted when
   `upright < 0.82` (about 35 degrees from vertical), or when the pelvis or
   torso is rotated more than `0.95` radians (about 54 degrees) relative to the
   character root.
2. **Enables recovery mode.** If the character is grounded and badly tilted for
   about **0.35 seconds**, recovery mode begins. The grounded, tilted muscle
   boost can already apply during that short lead-in.
3. **Actuates the joints.** `Balancer.apply_joint_motors()` uses each joint's
   `stiffness` from `game/assets/char/rig.json` to calculate a damped PD torque
   from relative angle error and relative angular speed. Equal-and-opposite
   torques are applied to the two connected bodies. These are custom torques
   acting across the pin joints, not built-in PinJoint2D motors. The balance
   torque damps the measured pelvis-to-head spine-axis rate, matching the same
   angle used for the posture error.
4. **Braces against the floor.** When grounded and a floor hit is available,
   foot centers target about **1.5 pixels above** it; during an airborne moment,
   feet tuck about 15 pixels below the pelvis. The feet now use an **8 px
   half-stance** normally and an **11 px half-stance** during recovery (the old
   2 px targets let them overlap). Their grounded targets shift toward the
   capture point by `clamp(vx / omega, -20, 20)` pixels. In recovery, thigh
   targets are clamped above the floor and hands reach 14 pixels to either side
   of the torso, about 1.5 pixels above the sampled floor (or fall back to a
   point below the torso if no floor hit is found). This gives the physical
   support a usable width and a chance to catch a moving body.
5. **Boosts the muscles.** `muscle_strength` is multiplied by **2** while
   grounded and tilted; after recovery mode starts, that boost stays on until
   `upright > 0.90` and both the pelvis and torso are within `0.65` radians
   (about 37 degrees) of the character root. Limb joint motors also strengthen
   modestly during this state. The code uses `muscle_strength = 1.0` by default;
   it can be changed in the F1 tuning panel.

The controller does not reset body positions. Broken joints are not recreated,
so recovery may fail if the ragdoll is badly damaged. Once recovery mode starts,
it remains active until its upright/settled thresholds are reached, even if the
character briefly leaves the floor.

## Why the earlier controller could look worm-like

Static review found that the old standing feet were targeted only **2 pixels**
to either side of the pelvis, so their collision shapes could overlap and
provided almost no support width. The code also applied a horizontal braking
force but did not actually move the feet toward the capture point. Finally, its
posture angle measured the pelvis-to-head axis while its damping term used only
pelvis spin. The update widens the support, adds bounded capture-point foot
placement, and damps the measured spine rate instead. These are code-level
contributors, not a confirmed runtime diagnosis; Godot testing is still needed.

## How to test it

1. Open `game/project.godot` with **Godot 4.7.2**, then open
   `game/scenes/main.tscn` and press **F6**. **F5** now starts the separate
   Animation Lab; the recovery test is part of the retained physics shooter.
2. Press **F1** and leave `muscle_strength` at **1.0** or higher. The bottom
   of that panel now shows live recovery diagnostics: `grounded`, recovery
   phase (`OFF` / `ARMING` / `ACTIVE`), dwell timer, upright score, spine angle
   and rate, sampled floor height, and connected joint count.
3. Knock the player over on the flat test floor and release the movement keys.
   Watch for the torso to rotate, the feet to spread under the hips, and the arms
   to brace. Recovery mode should enter `ACTIVE` after about **0.35 seconds** of
   being grounded and badly tilted; the time to stand, if it succeeds, is
   physics-dependent. If it stays `OFF` while prone, the `grounded` and
   `floor_y` fields show whether floor detection is the blocker.
4. After standing, try **A/D**, **Space**, and firing. Bots should still move but
   remain quiet by default.

This is a test procedure, not a claim that the recovery is confirmed to work.
If the character remains down, falls again, or becomes unstable, note what it
was doing and share that result; the current torque and target gains may need
runtime tuning.

## Validation limits

The project checker, a GDScript parser, `git diff --check`, and
`tools/sim_balance.py` can run without Godot. They validate project structure,
script syntax, whitespace, and a simplified balance model; they do **not** run
the full multi-body ragdoll. The sandbox has no working Godot runtime, so the
physics behavior still needs a real test in Godot 4.7.2.
