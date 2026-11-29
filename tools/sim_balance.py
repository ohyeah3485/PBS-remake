#!/usr/bin/env python3
"""Calibration harness for the ragdoll balance controller.

The sandbox cannot run Godot, so this re-implements the same maths as
game/src/core/balancer.gd as a two-body inverted pendulum:

  * lower body (pelvis + legs) is velocity controlled by the hip drive and the
    capture-point foot placement (the leg servos),
  * upper body (abdomen + torso + head + arms) is a pendulum on top and has to
    be held up by the pelvis torque.

It reports whether standing/walking is stable with a given gain set and how
high a jump goes, so the gains that ship in balancer.gd are the ones that were
actually checked. Run it after changing the numbers there.

    python3 tools/sim_balance.py
"""
import math

GRAVITY = 980.0
DT = 1.0 / 120.0

# Body masses (kg) from game/assets/char/rig.json
LOWER = 3.6 + 1.6 * 2 + 1.0 * 2 + 0.6 * 2          # pelvis + legs  = 10.0
UPPER = 4.6 + 3.4 + 3.2 + 1.1 * 2 + 0.8 * 2 + 0.4 * 2   # = 15.8
TOTAL = LOWER + UPPER
HIP_HEIGHT = 30.0      # pelvis above the ground
UPPER_LEVER = 22.0     # upper body centre of mass above the pelvis

# gains under test (must match balancer.gd)
# --- must match the constants at the top of balancer.gd ---
MUSCLE = 1.0
KP_FACTOR = 8.0        # multiples of the gravity-cancelling stiffness
KD_FACTOR = 0.8        # fraction of critical damping
TORQUE_LIMIT = 3.0     # multiples of the gravity torque
MOVE_ACCEL = 1500.0
MOVE_SPEED = 170.0
JUMP_SPEED = 420.0
LEAN_MAX = 0.35

OMEGA = math.sqrt(GRAVITY / HIP_HEIGHT)      # capture-point frequency, ~5.7
I_UPPER = UPPER * UPPER_LEVER ** 2
K_GRAV = UPPER * GRAVITY * UPPER_LEVER       # torque that just cancels gravity


def kp():
    return K_GRAV * KP_FACTOR * MUSCLE


def kd():
    return 2.0 * math.sqrt(kp() * I_UPPER) * KD_FACTOR * MUSCLE


def torque(theta, theta_dot, lean):
    t = -kp() * (theta - lean) - kd() * theta_dot
    limit = K_GRAV * TORQUE_LIMIT * MUSCLE
    return max(-limit, min(limit, t))


class Body:
    def __init__(self):
        self.x = 0.0
        self.vx = 0.0
        self.y = -HIP_HEIGHT
        self.vy = 0.0
        self.theta = 0.0
        self.omega = 0.0       # angular velocity of the upper body
        self.grounded = True

    def step(self, move, seconds, capture_gain=1.0):
        n = int(seconds / DT)
        worst = 0.0
        for i in range(n):
            # ---- hip drive: velocity control of the lower body -------------
            dv = move * MOVE_SPEED - self.vx
            acc = max(-1.0, min(1.0, dv * 8.0)) * MOVE_ACCEL * MUSCLE
            # ---- capture-point foot placement keeps the CoM over the feet --
            # foot_x = x + vx/omega; a foot that far ahead pulls the CoM onto
            # it: accel = omega^2 * (foot_x - x) * gain, i.e. -omega*vx.
            acc += -OMEGA * self.vx * capture_gain
            self.vx += acc * DT
            self.x += self.vx * DT

            # ---- upper body: pendulum on an accelerating pivot -------------
            # The balance servo aims for a *neutral* spine: the cosmetic run
            # lean is applied by apply_stiffness() in GDScript, not here.
            lean = 0.0
            tau = torque(self.theta, self.omega, lean)
            ang_acc = (GRAVITY / UPPER_LEVER) * math.sin(self.theta) \
                - (acc / UPPER_LEVER) * math.cos(self.theta) \
                + tau / I_UPPER
            self.omega += ang_acc * DT
            self.omega *= 0.995
            self.theta += self.omega * DT
            worst = max(worst, abs(math.degrees(self.theta)))

        return worst


def walk_test(move, seconds=3.0):
    b = Body()
    worst = b.step(move, seconds)
    return b, worst


def jump_test(speed=JUMP_SPEED):
    vy = -speed
    y = 0.0
    t = 0.0
    apex = 0.0
    while True:
        vy += GRAVITY * DT
        y += vy * DT
        apex = max(apex, -y)
        t += DT
        if y >= 0:
            break
    return apex, t


def shove_test(impulse_speed=260.0):
    """Stand still, get shoved, see if the controller brings it back."""
    b = Body()
    b.step(0.0, 1.0)
    b.vx += impulse_speed
    b.omega += 2.2
    worst = b.step(0.0, 2.5)
    return b, worst


def main():
    print(f"LOWER {LOWER:.1f} kg   UPPER {UPPER:.1f} kg   total {TOTAL:.1f} kg")
    print(f"capture-point omega {OMEGA:.2f} 1/s   gravity torque {K_GRAV/1000:.0f}k")
    print(f"P gain {kp()/1000:.0f}k   D gain {kd()/1000:.0f}k   limit +-{K_GRAV*TORQUE_LIMIT/1000:.0f}k\n")

    ok = True
    for label, move in (("stand", 0.0), ("walk R", 1.0), ("walk L", -1.0)):
        b, worst = walk_test(move)
        stable = worst < 25.0
        ok = ok and stable
        print(f"{label:7s}: peak lean {worst:5.1f} deg, final vx {b.vx:7.1f} px/s "
              f"-> {'STABLE' if stable else 'TOPPLES'}")

    b, worst = shove_test()
    print(f"shove  : peak lean {worst:5.1f} deg after a 260 px/s push, "
          f"final lean {math.degrees(b.theta):5.1f} deg")

    for sp in (300.0, 420.0, 520.0):
        apex, air = jump_test(sp)
        print(f"jump {sp:4.0f} px/s: apex {apex:5.1f} px, airtime {air:4.2f} s")

    print()
    print("helpedges: 16 px per tile -- a 420 px/s jump clears ~5 tiles of height;")
    print("the arena's highest platform is 10 tiles up, so it needs the catwalk.")
    print("RESULT:", "gains look sane" if ok else "gains need work")


if __name__ == "__main__":
    main()
