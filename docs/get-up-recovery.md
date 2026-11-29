# Ragdoll get-up recovery

## What the player should see

1. If the intact character is lying at an angle on the ground, it waits about
   **0.8 seconds**.
2. The body pieces ease into the rig's standing pose over **0.55 seconds**.
   This is a scripted pose animation, not a separate `AnimationPlayer` asset.
3. Collisions and physics are restored. While grounded and significantly tilted,
   the balance and leg controllers get **2x muscle strength** to help the body
   settle. The feet target the rig's actual neutral height, and the old
   pelvis-only upward launch force has been removed because it could bounce the
   character back down.

The ground check probes beneath **all** body pieces, so a shoulder, head, or arm
on the floor counts; it does not require the feet to be underneath the pelvis.
The routine only starts when all 15 ragdoll joints are intact. It deliberately
does not teleport a severed limb back onto the character.

## How to test it

1. Use a fresh copy of the project from the repository's `main` branch and open
   `game/project.godot` in Godot 4.7.2.
2. Start the game and knock the player over on the flat test floor.
3. Leave it on the floor for about **1.4 seconds** (0.8 seconds waiting plus the
   0.55-second animation). It should return to standing without a key press.
4. Try `A`/`D` and `Space` after it stands. Bot movement remains enabled and bot
   shooting remains disabled by default.

If a joint was broken, the automatic get-up is skipped to avoid reconstructing
that missing connection; use the game's restart/respawn flow instead.

## Validation limits

`python3 tools/check_project.py`, the GDScript parser check, whitespace checks,
and a data check that all 15 standing-pose joint anchors line up can run without
Godot. They pass for this change. The sandbox does not have a working Godot
runtime, so it cannot confirm the animation and physics interaction in-game;
that last check must be made in Godot 4.7.2.
