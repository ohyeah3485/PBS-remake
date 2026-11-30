class_name Balancer
extends RefCounted
## Force-based "muscles" for a [Ragdoll].
##
## Every frame this reads the ragdoll's real state (uprightness, centre of mass,
## foot height, angular velocity) and pushes the parts around with forces and
## impulses. There is no scripted animation anywhere: walking is a gait
## controller, standing is a balance controller, and aiming is a solver for
## "put the hands where the gun is". Because it all goes through the physics
## engine, hits, knockback, explosions and torn joints feed straight back into
## the motion.
##
## Tuning lives in [GameSettings] ("muscle_strength", "move_speed",
## "run_tilt", ...) and is re-read every frame, so the in-game sliders (F1)
## change the feel live.

enum Intent { IDLE, WALK, CROUCH, AIR, DEAD }

# ---------------------------------------------------------------------------
# Balance tuning.
#
# The upper body (abdomen + torso + head + arms, about 15.8 kg on this rig) is
# an inverted pendulum standing ~22 px above the pelvis, so holding it up needs
# a torque that grows with the *gravity* torque, not a small spring value.
#
#   gravity torque   K_GRAV = UPPER_MASS * g * LEVER        (~340 000)
#   stiffness        KP     = K_GRAV * KP_FACTOR            (8x -> survives a shove)
#   damping          KD     = 2*sqrt(KP * INERTIA) * KD_FACTOR
#   torque clamp     3 * K_GRAV
#
# These were calibrated with tools/sim_balance.py running the same maths; the
# result there is a 6-7 degree peak lean when walking and no topple, and a
# 260 px/s shove recovered in under 2.5 s. Re-run that script after editing.
# ---------------------------------------------------------------------------
const UPPER_MASS := 15.8
const LEVER := 22.0
const INERTIA := UPPER_MASS * LEVER * LEVER
const K_GRAV := UPPER_MASS * 980.0 * LEVER
const KP_FACTOR := 8.0
const KD_FACTOR := 0.8
const TORQUE_LIMIT := 3.0
# The model torque is clamped as a desired angular acceleration, then mapped
# back through the current inertia of the connected ragdoll assembly rather than
# the pelvis part alone.
const MAX_ANG_ACCEL := 45.0
const CAPTURE_GAIN := 1.0
const STANCE_HALF_WIDTH := 8.0
const RECOVERY_STANCE_HALF_WIDTH := 11.0
const MAX_CAPTURE_STEP := 20.0
const RECOVERY_HAND_SPREAD := 14.0
## Recovery remains physics-driven: motor torques, planted feet, and bracing arms.
const RECOVERY_TRIGGER_DELAY := 0.35
const RECOVERY_MUSCLE_MULTIPLIER := 2.0
const RECOVERY_ASSIST_TILT := 0.82
const RECOVERY_RELEASE_TILT := 0.90
const RECOVERY_RELEASE_PART_TILT := 0.65
const JOINT_MOTOR_KP_PER_RIG_STIFFNESS := 100.0
const JOINT_MOTOR_DAMPING_RATIO := 0.9
const JOINT_MOTOR_MAX_ACCEL := 1200.0
## Check feet every tick; only scan the rest of a prone body when needed.
const GROUND_FOOT_PROBES := ["foot_n", "foot_f"]
const GROUND_BODY_PROBES := [
	"hand_n", "hand_f", "shin_n", "shin_f", "thigh_n", "thigh_f",
	"pelvis", "abdomen", "torso", "head", "uarm_n", "uarm_f",
	"farm_n", "farm_f",
]
## Frequency of the capture-point foot placement (sqrt(g / hip height)).
const OMEGA := 5.72

var ragdoll: Ragdoll

# --- inputs, written by the character controller each physics frame ---
var move_input := 0.0            # -1..1
var jump_queued := false
var crouch := false
var aim_point := Vector2.RIGHT   # world position the chest should face
var aim_active := false
var arms_enabled := true
var hold_target := Vector2.INF   # extra hand target (weapons)

# --- derived state, readable by game code / HUD ---
var upright := 1.0
var grounded := false
var airborne_time := 0.0
var gait_phase := 0.0
var facing := 1.0
var leaning := 0.0
var speed := 0.0

var _time := 0.0
var _jump_cooldown := 0.0
var _pelvis: RigidBody2D
var _torso: RigidBody2D
var _head: RigidBody2D
var _foot_n: RigidBody2D
var _joint_stiffness: Dictionary = {}
var _connected_bodies: Array[RigidBody2D] = []
var _down_time := 0.0
var _recovery_active := false
var _ground_y := INF


func _init(r: Ragdoll) -> void:
	ragdoll = r
	ragdoll.joint_broken.connect(_on_joint_broken)
	for joint_def in Array(r.rig.get("joints", [])):
		_joint_stiffness[str(joint_def.get("child", ""))] = float(joint_def.get("stiffness", 10.0))


func _cache() -> void:
	_pelvis = ragdoll.part("pelvis")
	_torso = ragdoll.part("torso")
	_head = ragdoll.part("head")
	_foot_n = ragdoll.part("foot_n")
	_refresh_connected_bodies()


# --------------------------------------------------------------------------
# main update -- call once per physics frame from the owning body
# --------------------------------------------------------------------------
func update(delta: float) -> void:
	if ragdoll == null or ragdoll.is_dead:
		return
	if _pelvis == null or not is_instance_valid(_pelvis):
		_cache()
		if _pelvis == null:
			return

	_time += delta
	_jump_cooldown = maxf(0.0, _jump_cooldown - delta)

	var spine := spine_angle()
	var spine_rate := spine_angular_velocity()
	upright = cos(spine)
	speed = _pelvis.linear_velocity.x
	_sample_ground()
	airborne_time = 0.0 if grounded else airborne_time + delta

	if absf(move_input) > 0.1:
		facing = signf(move_input)

	var pelvis_tilt := absf(wrapf(_pelvis.global_rotation - ragdoll.global_rotation, -PI, PI))
	var torso_tilt := pelvis_tilt
	if _torso != null and is_instance_valid(_torso):
		torso_tilt = absf(wrapf(_torso.global_rotation - ragdoll.global_rotation, -PI, PI))
	var badly_tilted := upright < RECOVERY_ASSIST_TILT or pelvis_tilt > 0.95 or torso_tilt > 0.95
	if not _recovery_active:
		if grounded and badly_tilted:
			_down_time += delta
			if _down_time >= RECOVERY_TRIGGER_DELAY:
				_recovery_active = true
		else:
			_down_time = 0.0
	elif upright > RECOVERY_RELEASE_TILT \
			and pelvis_tilt < RECOVERY_RELEASE_PART_TILT \
			and torso_tilt < RECOVERY_RELEASE_PART_TILT:
		_recovery_active = false
		_down_time = 0.0

	_balance(delta, spine, spine_rate)
	_legs(delta)
	_arms(delta)
	if jump_queued:
		if grounded and _jump_cooldown <= 0.0:
			_do_jump()
		elif airborne_time > 0.05 and airborne_time < 0.20:
			# A jump pressed in the last few frames before take-off still works.
			_do_jump()


func intent() -> Intent:
	if ragdoll != null and ragdoll.is_dead:
		return Intent.DEAD
	if airborne_time > 0.08:
		return Intent.AIR
	if crouch:
		return Intent.CROUCH
	if absf(move_input) > 0.15:
		return Intent.WALK
	return Intent.IDLE


func recovery_debug_text() -> String:
	var phase := "ACTIVE" if _recovery_active else "ARMING" if _down_time > 0.0 else "OFF"
	var floor_text := "%.1f" % _ground_y if is_finite(_ground_y) else "none"
	var joint_total := Array(ragdoll.rig.get("joints", [])).size() if ragdoll != null else 0
	var joint_live := ragdoll.joints.size() if ragdoll != null else 0
	var summary_format := (
		"Recovery %s | grounded=%s | dwell=%.2f/%.2f | "
		+ "upright=%.2f | spine=%.1f deg | rate=%.1f | "
		+ "floor_y=%s | joints=%d/%d"
	)
	return summary_format % [
		phase, str(grounded), _down_time, RECOVERY_TRIGGER_DELAY, upright,
		rad_to_deg(spine_angle()), spine_angular_velocity(), floor_text,
		joint_live, joint_total,
	]


## Actuate each intact pin joint with equal-and-opposite PD torques. The bodies
## remain physical while the controller regulates their relative angles.
func apply_joint_motors() -> void:
	if ragdoll == null or ragdoll.is_dead:
		return
	var strength := _effective_muscle_strength()
	if strength <= 0.0:
		return
	for child_name_value in ragdoll.joints.keys():
		var child_name := str(child_name_value)
		var child: RigidBody2D = ragdoll.part(child_name)
		var parent: RigidBody2D = ragdoll.parent_part(child_name)
		if child == null or parent == null \
				or not is_instance_valid(child) or not is_instance_valid(parent):
			continue
		var parent_angle := parent.global_rotation
		var child_angle := child.global_rotation
		if not is_finite(parent_angle) or not is_finite(child_angle):
			continue
		var angle_error := wrapf(parent_angle + _lean_bias(child_name) - child_angle, -PI, PI)
		var relative_speed := child.angular_velocity - parent.angular_velocity
		var joint_stiffness := float(_joint_stiffness.get(child_name, 10.0))
		var motor_scale := _joint_motor_scale(child_name)
		var kp := JOINT_MOTOR_KP_PER_RIG_STIFFNESS * joint_stiffness * motor_scale * strength
		var kd := 2.0 * sqrt(maxf(kp, 0.001)) * JOINT_MOTOR_DAMPING_RATIO
		var max_relative_accel := JOINT_MOTOR_MAX_ACCEL * strength * motor_scale
		var relative_accel := clampf(kp * angle_error - kd * relative_speed,
				-max_relative_accel, max_relative_accel)
		# Ragdoll.build() assigns each part's custom inertia, avoiding direct
		# PhysicsServer queries inside this per-frame control loop.
		var inverse_inertia := 1.0 / maxf(child.inertia, 1.0) \
				+ 1.0 / maxf(parent.inertia, 1.0)
		if inverse_inertia <= 0.0:
			continue
		var motor_torque := relative_accel / inverse_inertia
		child.apply_torque(motor_torque)
		parent.apply_torque(-motor_torque)


func _refresh_connected_bodies() -> void:
	_connected_bodies.clear()
	if ragdoll == null or not is_instance_valid(ragdoll):
		return
	var connected: Dictionary = {}
	var pending: Array = ["pelvis"]
	var joint_defs: Array = Array(ragdoll.rig.get("joints", []))
	while not pending.is_empty():
		var part_name := str(pending.pop_back())
		if connected.has(part_name):
			continue
		var body: RigidBody2D = ragdoll.part(part_name)
		if body == null or not is_instance_valid(body):
			continue
		connected[part_name] = true
		_connected_bodies.append(body)
		for joint_def in joint_defs:
			var child_name := str(joint_def.get("child", ""))
			var parent_name := str(joint_def.get("parent", ""))
			var joint: PinJoint2D = ragdoll.joints.get(child_name)
			if joint == null or not is_instance_valid(joint):
				continue
			if parent_name == part_name:
				pending.append(child_name)
			elif child_name == part_name:
				pending.append(parent_name)


func _on_joint_broken(_child_name: String, _world_pos: Vector2) -> void:
	_refresh_connected_bodies()


func _connected_group_inertia() -> float:
	var total_mass := 0.0
	var center := Vector2.ZERO
	for body in _connected_bodies:
		if not is_instance_valid(body):
			continue
		total_mass += body.mass
		center += body.global_position * body.mass
	if total_mass <= 0.0:
		return 0.0
	center /= total_mass

	var moment := 0.0
	for body in _connected_bodies:
		if not is_instance_valid(body):
			continue
		moment += maxf(body.inertia, 0.0)
		moment += body.mass * body.global_position.distance_squared_to(center)
	return moment


func _joint_motor_scale(child_name: String) -> float:
	# Let the gait/arm target servos bend the limbs; keep the core much firmer.
	# Recovery raises limb alignment modestly while the separate target servos
	# place the feet and bracing hands.
	match child_name:
		"thigh_n", "thigh_f":
			return 0.45 if _recovery_active else 0.35
		"shin_n", "shin_f", "uarm_n", "uarm_f":
			return 0.30 if _recovery_active else 0.22
		"foot_n", "foot_f", "farm_n", "farm_f", "hand_n", "hand_f":
			return 0.22 if _recovery_active else 0.16
		_:
			return 1.0


## Extra angle (radians) a part should lean by, relative to its parent.
func _lean_bias(part_name: String) -> float:
	var amount := leaning * GameSettings.getv("run_tilt")
	match part_name:
		"abdomen":
			return amount * 0.25
		"torso":
			return amount * 0.45
		"head":
			return amount * 0.30
		_:
			return 0.0


# --------------------------------------------------------------------------
# state helpers
# --------------------------------------------------------------------------
## Body lean in radians: 0 = perfectly upright, positive = leaning right.
func _spine_top() -> RigidBody2D:
	if _head != null and is_instance_valid(_head):
		return _head
	if _torso != null and is_instance_valid(_torso):
		return _torso
	return null


func spine_angle() -> float:
	if _pelvis == null or not is_instance_valid(_pelvis):
		return 0.0
	var top := _spine_top()
	if top == null:
		return 0.0
	var up := top.global_position - _pelvis.global_position
	return -atan2(-up.x, -up.y)


## Angular velocity of the same pelvis-to-head axis used by spine_angle().
func spine_angular_velocity() -> float:
	if _pelvis == null or not is_instance_valid(_pelvis):
		return 0.0
	var top := _spine_top()
	if top == null:
		return _pelvis.angular_velocity
	var axis := top.global_position - _pelvis.global_position
	var length_sq := axis.length_squared()
	if length_sq < 4.0:
		return _pelvis.angular_velocity
	var relative_velocity := top.linear_velocity - _pelvis.linear_velocity
	var rate := (axis.x * relative_velocity.y - axis.y * relative_velocity.x) / length_sq
	return clampf(rate, -20.0, 20.0)


func _sample_ground() -> void:
	grounded = false
	_ground_y = INF
	if ragdoll == null or not is_instance_valid(ragdoll):
		return
	var space := ragdoll.get_world_2d().direct_space_state
	# Most upright frames need only two short foot probes instead of casting
	# below every part. When both feet are supported, use the closer surface.
	var nearest_distance := INF
	for part_name in GROUND_FOOT_PROBES:
		var body: RigidBody2D = ragdoll.part(part_name)
		if body == null or not is_instance_valid(body):
			continue
		var from := body.global_position + Vector2(0.0, -4.0)
		var to := body.global_position + Vector2(0.0, 16.0)
		var query := PhysicsRayQueryParameters2D.create(from, to, 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var point: Vector2 = hit.get("position", Vector2.ZERO)
		var distance := point.y - body.global_position.y
		if distance >= -4.0 and distance <= 16.0 and distance < nearest_distance:
			nearest_distance = distance
			_ground_y = point.y
	if is_finite(nearest_distance):
		grounded = true
		return

	# A fallen body can be supported by its hands, torso or head rather than
	# its feet. Scan those only while tilted/recovering; choose the closest hit
	# so a nearby ledge wins over a lower, distant floor on the multi-level map.
	var needs_body_probe := _recovery_active or upright < RECOVERY_ASSIST_TILT
	if _pelvis != null and is_instance_valid(_pelvis):
		needs_body_probe = needs_body_probe or absf(wrapf(
				_pelvis.global_rotation - ragdoll.global_rotation, -PI, PI)) > 0.95
	if _torso != null and is_instance_valid(_torso):
		needs_body_probe = needs_body_probe or absf(wrapf(
				_torso.global_rotation - ragdoll.global_rotation, -PI, PI)) > 0.95
	if needs_body_probe:
		nearest_distance = INF
		for part_name in GROUND_BODY_PROBES:
			var body: RigidBody2D = ragdoll.part(part_name)
			if body == null or not is_instance_valid(body):
				continue
			var from := body.global_position + Vector2(0.0, -4.0)
			var to := body.global_position + Vector2(0.0, 16.0)
			var query := PhysicsRayQueryParameters2D.create(from, to, 1)
			var hit := space.intersect_ray(query)
			if hit.is_empty():
				continue
			var point: Vector2 = hit.get("position", Vector2.ZERO)
			var distance := point.y - body.global_position.y
			if distance >= -4.0 and distance <= 16.0 and distance < nearest_distance:
				nearest_distance = distance
				_ground_y = point.y
		if is_finite(nearest_distance):
			grounded = true
			return

	# If recovery briefly lifts the character, keep one floor target available
	# for the hands rather than casting a long ray from every body part.
	if _recovery_active:
		var pelvis: RigidBody2D = ragdoll.part("pelvis")
		if pelvis == null or not is_instance_valid(pelvis):
			return
		var air_from := pelvis.global_position + Vector2(0.0, -4.0)
		var air_to := pelvis.global_position + Vector2(0.0, 128.0)
		var air_query := PhysicsRayQueryParameters2D.create(air_from, air_to, 1)
		var air_hit := space.intersect_ray(air_query)
		if not air_hit.is_empty():
			var floor_point: Vector2 = air_hit.get("position", Vector2.ZERO)
			_ground_y = floor_point.y


func _effective_muscle_strength() -> float:
	var muscle := GameSettings.getv("muscle_strength")
	var tilted := upright < RECOVERY_ASSIST_TILT
	if ragdoll != null:
		if _pelvis != null and is_instance_valid(_pelvis):
			tilted = tilted or absf(wrapf(
					_pelvis.global_rotation - ragdoll.global_rotation, -PI, PI)) > 0.95
		if _torso != null and is_instance_valid(_torso):
			tilted = tilted or absf(wrapf(
					_torso.global_rotation - ragdoll.global_rotation, -PI, PI)) > 0.95
	# Boost muscle while prone, and keep it boosted until the recovery controller
	# has actually brought the torso and pelvis upright.
	if _recovery_active or (grounded and tilted):
		muscle *= RECOVERY_MUSCLE_MULTIPLIER
	return muscle


func hand_position() -> Vector2:
	var h: RigidBody2D = ragdoll.part("hand_n")
	if h != null and is_instance_valid(h):
		return h.global_position
	return _pelvis.global_position if _pelvis != null else ragdoll.global_position


## Direction the gun should point.
func aim_direction() -> Vector2:
	var dir := aim_point - hand_position()
	if not is_finite(dir.x) or not is_finite(dir.y) or dir.length_squared() < 1.0:
		dir = Vector2(facing, 0.0)
	return dir.normalized()


# --------------------------------------------------------------------------
# balance
# --------------------------------------------------------------------------
func _balance(_delta: float, spine: float, spine_rate: float) -> void:
	var muscle := _effective_muscle_strength()
	if muscle <= 0.0 or not is_instance_valid(_pelvis):
		return
	var want_speed := move_input * GameSettings.getv("move_speed") * (0.5 if crouch else 1.0)
	var control := 1.0 if grounded else GameSettings.getv("air_control")

	# 1. Hip drive: steer the whole body's horizontal velocity. The acceleration
	#    is a real value (px/s^2), so the weight of the body does not change how
	#    fast it can run.
	var dv := want_speed - _pelvis.linear_velocity.x
	var drive := clampf(dv * 4.0, -1.0, 1.0) * GameSettings.getv("move_accel") \
			* muscle * GameSettings.getv("move_force") * control
	_pelvis.apply_central_force(Vector2(drive * _pelvis.mass, 0.0))
	for extra in ["torso", "abdomen"]:
		var b: RigidBody2D = ragdoll.part(extra)
		if b != null and is_instance_valid(b):
			b.apply_central_force(Vector2(drive * b.mass * 0.5, 0.0))

	# 2. Horizontal capture correction. _legs() places the feet toward
	#    x + vx/omega; this complementary force brakes excess centre-of-mass
	#    speed so the moving support can catch the body instead of chasing it.
	if grounded:
		var capture := -OMEGA * _pelvis.linear_velocity.x * CAPTURE_GAIN * muscle
		_pelvis.apply_central_force(Vector2(capture * _pelvis.mass * 0.5, 0.0))

	# 3. Keep the torso up: PD torque about the pelvis, sized against the
	#    gravity torque (see the constants at the top of the file).
	var err := spine - leaning
	# Dampen the measured spine-axis rate, not pelvis spin: the posture error
	# above is derived from pelvis-to-head position, so its derivative is the
	# matching feedback signal for recovery and balance.
	var torque_model := -(K_GRAV * KP_FACTOR * muscle) * err \
			- (2.0 * sqrt(K_GRAV * KP_FACTOR * INERTIA) * KD_FACTOR * muscle) * spine_rate
	var limit := K_GRAV * TORQUE_LIMIT * muscle
	torque_model = clampf(torque_model, -limit, limit)
	var ang_accel := clampf(torque_model / INERTIA, -MAX_ANG_ACCEL * muscle, MAX_ANG_ACCEL * muscle)
	var body_inertia := _connected_group_inertia()
	if body_inertia <= 0.0:
		body_inertia = INERTIA
	var balance_torque := clampf(ang_accel * body_inertia, -limit, limit)
	_pelvis.apply_torque(balance_torque)

	# 4. Air steering: a small spin so turning in the air is responsive.
	if not grounded:
		_pelvis.apply_torque(-move_input * 2600.0 * muscle)

	# Tilted-body recovery uses the same active motors, grounded foot targets,
	# and arm bracing; no part is frozen or teleported into a pose.


# --------------------------------------------------------------------------
# legs -- a gait made of forces
# --------------------------------------------------------------------------
func _legs(delta: float) -> void:
	var thigh_n: RigidBody2D = ragdoll.part("thigh_n")
	var thigh_f: RigidBody2D = ragdoll.part("thigh_f")
	var shin_n: RigidBody2D = ragdoll.part("shin_n")
	var shin_f: RigidBody2D = ragdoll.part("shin_f")
	var foot_n: RigidBody2D = ragdoll.part("foot_n")
	var foot_f: RigidBody2D = ragdoll.part("foot_f")
	if thigh_n == null or thigh_f == null or foot_n == null or foot_f == null:
		return
	var muscle := _effective_muscle_strength()
	var pelvic := _pelvis.global_position
	var moving := absf(move_input) > 0.15 and grounded and not _recovery_active
	# Cadence follows how fast the hips are really travelling: no moonwalking.
	var travel := clampf(absf(_pelvis.linear_velocity.x) / 60.0, 0.15, 1.6)
	gait_phase += delta * (4.0 + 7.0 * travel) * (1.0 if moving else 0.25)

	# Prefer the sampled world surface so feet do not push through the floor;
	# fall back to the rig's neutral foot offset if the ray found nothing.
	var ground_y := _ground_y - 1.5 if is_finite(_ground_y) else pelvic.y + 31.5
	# The old 2 px half-stance made the feet overlap, leaving almost no
	# support width. Spread them under the hips and widen further while getting up.
	var stance := RECOVERY_STANCE_HALF_WIDTH if _recovery_active \
			else (6.0 if crouch else STANCE_HALF_WIDTH)
	var capture_step := clampf(_pelvis.linear_velocity.x / OMEGA * CAPTURE_GAIN,
			-MAX_CAPTURE_STEP, MAX_CAPTURE_STEP) if grounded else 0.0
	var stride := (15.0 if not crouch else 8.0) * (0.4 + travel * 0.6)
	var swing_n := sin(gait_phase) * (1.0 if moving else 0.0)
	var swing_f := sin(gait_phase + PI) * (1.0 if moving else 0.0)
	var lift := 9.0 if not crouch else 4.0

	# Step toward the capture point (x + vx / omega) so a moving or recently
	# shoved body can get its support beneath the predicted centre of mass.
	var foot_target_n := Vector2(pelvic.x - stance + capture_step + swing_n * stride,
			ground_y - maxf(0.0, swing_n) * lift)
	var foot_target_f := Vector2(pelvic.x + stance + capture_step + swing_f * stride,
			ground_y - maxf(0.0, swing_f) * lift)
	if not grounded:
		foot_target_n = pelvic + Vector2(-stance, 15.0)
		foot_target_f = pelvic + Vector2(stance, 15.0)

	_reach(foot_n, foot_target_n, delta, muscle, 1500.0, 0.40)
	_reach(foot_f, foot_target_f, delta, muscle, 1500.0, 0.40)

	# Knees sit between the foot and the hip so the legs fold the right way.
	# Knees: the shin's centre should sit between its own foot and the hip.
	var knee_n := foot_n.global_position.lerp(thigh_n.global_position, 0.42)
	var knee_f := foot_f.global_position.lerp(thigh_f.global_position, 0.42)
	_reach(shin_n, knee_n, delta, muscle, 1300.0, 0.26)
	_reach(shin_f, knee_f, delta, muscle, 1300.0, 0.26)

	var thigh_y := pelvic.y + 11.0
	if _recovery_active and is_finite(_ground_y):
		# A prone pelvis may be close to the floor; keep the knees/thighs from
		# targeting a point underneath the ground while extending the legs.
		thigh_y = minf(thigh_y, _ground_y - 10.0)
	_reach(thigh_n, Vector2(pelvic.x - stance * 0.5, thigh_y), delta, muscle, 1100.0, 0.22)
	_reach(thigh_f, Vector2(pelvic.x + stance * 0.5, thigh_y), delta, muscle, 1100.0, 0.22)

	# Mild, time-scaled damping calms idle legs without cancelling the active
	# limb motors. During recovery, let the brace and stance targets do the work.
	if not moving and not _recovery_active:
		var damping := exp(-2.5 * delta)
		thigh_n.angular_velocity *= damping
		thigh_f.angular_velocity *= damping
		shin_n.angular_velocity *= damping
		shin_f.angular_velocity *= damping


# --------------------------------------------------------------------------
# arms -- aim, brace
# --------------------------------------------------------------------------
func _arms(delta: float) -> void:
	if not arms_enabled or _torso == null or not is_instance_valid(_torso):
		return
	var muscle := _effective_muscle_strength()
	var torso_pos := _torso.global_position
	var dir := aim_direction()
	if not aim_active:
		dir = Vector2(facing, 0.0)

	var uarm_n: RigidBody2D = ragdoll.part("uarm_n")
	var uarm_f: RigidBody2D = ragdoll.part("uarm_f")
	var farm_n: RigidBody2D = ragdoll.part("farm_n")
	var farm_f: RigidBody2D = ragdoll.part("farm_f")
	var hand_n: RigidBody2D = ragdoll.part("hand_n")
	var hand_f: RigidBody2D = ragdoll.part("hand_f")
	if uarm_n == null or hand_n == null:
		return

	var perp := Vector2(-dir.y, dir.x)
	var base := torso_pos + dir * 20.0
	var hand_target_n := base
	var hand_target_f := base - dir * 6.0 - perp * 2.0
	if _recovery_active:
		# Brace both hands against the measured floor to help push the chest up.
		var brace_y := _ground_y - 1.5 if is_finite(_ground_y) else torso_pos.y + 18.0
		hand_target_n = Vector2(torso_pos.x - RECOVERY_HAND_SPREAD, brace_y)
		hand_target_f = Vector2(torso_pos.x + RECOVERY_HAND_SPREAD, brace_y)
	elif hold_target != Vector2.INF:
		hand_target_n = hold_target
		hand_target_f = hold_target - dir * 7.0
	_reach(hand_n, hand_target_n, delta, muscle, 1200.0, 0.42)
	if hand_f != null:
		_reach(hand_f, hand_target_f, delta, muscle, 1000.0, 0.38)

	var sh_n := torso_pos + Vector2(-2.0, -3.0)
	var sh_f := torso_pos + Vector2(3.0, -4.0)
	_reach(uarm_n, sh_n, delta, muscle, 900.0, 0.24)
	if uarm_f != null:
		_reach(uarm_f, sh_f, delta, muscle, 900.0, 0.24)
	if farm_n != null:
		var elbow_n := hand_n.global_position.lerp(sh_n, 0.42) + Vector2(0, 3.0)
		_reach(farm_n, elbow_n, delta, muscle, 900.0, 0.30)
	if farm_f != null and hand_f != null:
		var elbow_f := hand_f.global_position.lerp(sh_f, 0.42) + Vector2(0, 3.0)
		_reach(farm_f, elbow_f, delta, muscle, 900.0, 0.30)

	# Brace: if the torso is spinning hard (recoil, a hit), damp it.
	if absf(_torso.angular_velocity) > 2.5:
		_torso.apply_torque(-_torso.angular_velocity * 18.0 * muscle)


# --------------------------------------------------------------------------
# one generic servo: accelerate a body towards a world point
# --------------------------------------------------------------------------
func _reach(body: RigidBody2D, target: Vector2, delta: float, muscle: float,
		max_accel: float, stiffness: float) -> void:
	if body == null or not is_instance_valid(body) or muscle <= 0.0:
		return
	var desired := (target - body.global_position) * (1.0 / maxf(delta, 0.0001)) * stiffness
	desired = desired.limit_length(1600.0)
	var err := desired - body.linear_velocity
	var force := err * (1.0 / maxf(delta, 0.0001)) * 0.12 * body.mass
	body.apply_central_force(force.limit_length(max_accel * muscle * body.mass))
	body.sleeping = false


# --------------------------------------------------------------------------
# shooting
# --------------------------------------------------------------------------
## Called by a weapon: shove the body back and kick the arms up, so firing
## visibly moves the character.
func apply_recoil(dir: Vector2, impulse: float) -> void:
	if ragdoll == null or ragdoll.is_dead:
		return
	var kick := dir * impulse * GameSettings.getv("recoil_scale")
	var hand: RigidBody2D = ragdoll.part("hand_n")
	var torso: RigidBody2D = ragdoll.part("torso")
	if hand != null and is_instance_valid(hand):
		hand.apply_impulse(-kick, Vector2(-2, 0))
	if torso != null and is_instance_valid(torso):
		torso.apply_impulse(-kick * 0.7, Vector2(0, -3))
	if _pelvis != null and is_instance_valid(_pelvis):
		_pelvis.apply_impulse(-kick * 0.3)
		_pelvis.angular_velocity += kick.length() * 0.012 * signf(dir.x)


## A hit reaction that is not damage: a shove with a stumble.
func push(impulse: Vector2, at: Vector2) -> void:
	if ragdoll == null or ragdoll.is_dead:
		return
	for part_name in ["torso", "uarm_n", "uarm_f", "head"]:
		var b: RigidBody2D = ragdoll.part(part_name)
		if b != null and is_instance_valid(b):
			b.apply_impulse(impulse * randf_range(0.4, 0.6), at - b.global_position)
	if _pelvis != null and is_instance_valid(_pelvis):
		_pelvis.apply_impulse(impulse * 0.5)


# --------------------------------------------------------------------------
# jumping
# --------------------------------------------------------------------------
func _do_jump() -> void:
	if ragdoll == null or ragdoll.is_dead or _pelvis == null:
		return
	# A jump is a *velocity change* for the whole body: JUMP_SPEED feels the same
	# no matter what the parts weigh.
	var jump_strength := clampf(GameSettings.getv("muscle_strength"), 0.3, 2.0)
	var jump_speed := GameSettings.getv("jump_speed") * jump_strength
	ragdoll.apply_body_impulse_velocity(Vector2(move_input * 40.0, -jump_speed))
	# Legs snap straight so the take-off reads as a push, not a twitch.
	for leg in ["thigh_n", "thigh_f", "shin_n", "shin_f"]:
		var b: RigidBody2D = ragdoll.part(leg)
		if b != null and is_instance_valid(b):
			b.angular_velocity *= 0.2
	_pelvis.angular_velocity *= 0.25
	airborne_time = 0.1
	_jump_cooldown = 0.22
