# How the ragdoll works

This is the tour you want before changing any of the character code. Files, in
order of importance:

```
src/core/ragdoll.gd     the body: parts, joints, damage, death
src/core/balancer.gd    the muscles: balance, gait, arms, recoil
src/actors/character.gd health + weapons + facing; used by player AND bots
assets/char/rig.json    the skeleton, generated from the art
```

## 1. The body

`Ragdoll` builds 18 `RigidBody2D`s from `assets/char/rig.json`:

```
                     head (sphere)
                    /
  uarm_n/farm_n/hand_n   -- torso (box) --- abdomen (box) -- pelvis (box)
  uarm_f/farm_f/hand_f  /                    \
                       thigh -> shin -> foot   thigh -> shin -> foot
```

Each part is one sprite cut from `dummy.zip`'s segmented sheet. The rig file
lists, per part: its size, its mass, its shape, its **anchors** (named points in
local pixel coordinates) and its **rest position**.

Anchors are the trick that keeps the art from drifting apart: every joint names
a parent anchor and a child anchor, and `tools/cut_assets.py` *solves* the rest
pose so the anchors coincide exactly (it reports an anchor error of `0.0000`).
At runtime `rebuild_joints()` puts a `PinJoint2D` at that same coincident point
on both bodies, so the body is watertight on the first frame.

Two collision worlds:

| Layer | Used by | Collides with |
| --- | --- | --- |
| `LAYER_CHAR` (2) | attached parts | world + characters |
| `LAYER_DEBRIS` (4) | broken-off limbs, gibs, corpses | world only |

That is what lets a body explode into eighteen pieces without the solver
crying: loose debris never fights other loose debris.

## 2. The muscles

`Balancer` is not an animation system. Every physics frame it reads the body's
actual state -- spine angle, angular velocity, foot height, hip velocity -- and
pushes parts around with forces and torque.

**Balance.** The upper body is an inverted pendulum of about 15.8 kg on a 22 px
lever above the pelvis. Holding that up needs a torque proportional to the
*gravity torque*, `m * g * L` (~340 000 in Godot units), not a small spring
value. `balancer.gd` defines:

```
K_GRAV   = m * g * L
KP       = K_GRAV * 8          # 8x gravity torque survives a shove
KD       = 2*sqrt(KP * I) * .8 # 80% of critical damping
torque   = -KP*(spine - lean) - KD*angular_velocity     (clamped to 3*K_GRAV)
```

The torque is turned into a clamped angular acceleration and mapped back
through the pelvis's real inertia, so a wrong part mass can never launch the
body.

**Capture-point stepping.** The legs are not a walk cycle. Each frame the foot
target is put where the body would need to step to stop falling:

```
foot_x = hip_x + velocity_x / omega         (omega = sqrt(g / hip height))
```

This is what keeps a physics biped up while it is running, and it is why the
character cannot moonwalk: the gait cadence follows the hips' real speed.

**Cosmetic lean.** The visible sprint lean is applied *after* the physics step
by `apply_stiffness()`, which pulls each part back towards its parent's angle
plus a small lean bias. It deliberately does not feed back into the balance
servo -- a lean in the servo would look like a fall and it would fight itself.

**Arms.** The hands are servoed to a point in front of the chest along the aim
direction, the elbows trail between shoulder and hand, and the shoulders follow.
`apply_recoil()` shoves the hand, torso and pelvis backwards, so firing visibly
moves you.

### Changing the feel

Everything is live in the F1 panel:

| Slider | Effect |
| --- | --- |
| `muscle_strength` | master gain for every servo (0 = a ragdoll that cannot stand) |
| `move_accel` / `move_speed` | how hard the hips drive, and top speed |
| `jump_speed` | take-off velocity (420 px/s clears ~5 tiles) |
| `run_tilt` | how far the body leans into a sprint (cosmetic) |
| `joint_softness` | pin softness: wobblier limbs at the top of the range |
| `gravity` | applies to the whole 2D world at runtime |

After changing gains, run `python3 tools/sim_balance.py`: it runs the same
maths and tells you whether the body still stands, how far it leans when
walking, and how high a jump goes.

## 3. Damage and death

`Ragdoll.damage()` reduces health and shoves the part that was hit.
`is_head_part()` doubles as the headshot test (×1.9 and extra blood).

Death calls `die()`, which:

1. tears every joint and flips all parts to `LAYER_DEBRIS`,
2. knocks the parts away from the killing blow,
3. emits `died`, which `Character` turns into a dropped gun, a sound and a
   corpse that fades after 9 seconds.

A headshot that breaks the neck calls `break_joint("head")`, which spins the
head off with a spray and then finishes the body -- that is the "pop" you want.

## 4. Weapons

`Weapon` is not parented to the hand. The hand is a physics body that lags,
swings and can be shot off, so instead the gun *snaps to the hand every frame*
while its *angle comes from the mouse*. The gap between the two is the whole
look. If the hand ends up more than ~140 px from the body's centre, the gun is
dropped as a pickup.

Bullets are `Projectile`s: a ray cast between last frame and this frame (so a
2100 px/s sniper round cannot tunnel), damage + impulse on ragdoll parts, sparks
and dust on walls, and a tracer line so you can see them.

## 5. Why it never quite falls apart

Three safety nets:

- joints are created two physics frames *after* the parts enter the space, with
  relative velocity zeroed across the pin;
- a repair pass re-pins any joint that the solver stretched past 7 px, and
  drops the pin entirely past 84 px instead of teleporting a limb;
- body parts are locked into their world while alive by the stiffness pass, and
  are only allowed to go limp when dead.
