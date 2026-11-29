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
# Torque is turned into an angular acceleration for the model, clamped, and
# then mapped back onto the pelvis's real inertia -- that way a wildly wrong
# part mass can never launch the body into orbit.
const MAX_ANG_ACCEL := 45.0
const CAPTURE_GAIN := 1.0
## If the complete ragdoll stays grounded and badly tilted this long, play a
## short scripted get-up instead of asking the physics solver to do everything.
const GET_UP_DELAY := 0.8
const GET_UP_DURATION := 0.55
const GET_UP_TILT := 0.65
const RECOVERY_MUSCLE_MULTIPLIER := 2.0
const RECOVERY_ASSIST_TILT := 0.82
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
var _down_time := 0.0
var _get_up_active := false
var _get_up_elapsed := 0.0
var _get_up_start: Dictionary = {}
var _get_up_target: Dictionary = {}
var _get_up_physics: Dictionary = {}


func _init(r: Ragdoll) -> void:
	ragdoll = r


func _cache() -> void:
	_pelvis = ragdoll.part("pelvis")
	_torso = ragdoll.part("torso")
	_head = ragdoll.part("head")
	_foot_n = ragdoll.part("foot_n")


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
	upright = cos(spine)
	speed = _pelvis.linear_velocity.x
	grounded = _is_grounded()
	airborne_time = 0.0 if grounded else airborne_time + delta

	if absf(move_input) > 0.1:
		facing = signf(move_input)

	if _get_up_active:
		_advance_get_up(delta)
		return

	var pelvis_tilt := absf(wrapf(_pelvis.global_rotation - ragdoll.global_rotation, -PI, PI))
	var torso_tilt := pelvis_tilt
	if _torso != null and is_instance_valid(_torso):
		torso_tilt = absf(wrapf(_torso.global_rotation - ragdoll.global_rotation, -PI, PI))
	var badly_tilted := upright < GET_UP_TILT or pelvis_tilt > 0.95 or torso_tilt > 0.95
	if grounded and badly_tilted:
		_down_time += delta
		if _down_time >= GET_UP_DELAY:
			if _begin_get_up():
				_advance_get_up(delta)
				return
			# Retry later if the ground is not suitable or a joint was broken.
			_down_time = 0.0
	else:
		_down_time = 0.0

	_balance(delta, spine)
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


## Cartoon stiffness: after the physics step, rotate each part back towards its
## parent so a standing body does not slump. Never applied when dead.
func apply_stiffness() -> void:
	if ragdoll == null or ragdoll.is_dead or _get_up_active:
		return
	var strength := _effective_muscle_strength()
	if strength <= 0.0:
		return
	for child_name in ragdoll.joints.keys():
		var child: RigidBody2D = ragdoll.part(str(child_name))
		if child == null or not is_instance_valid(child):
			continue
		var parent: RigidBody2D = ragdoll.parent_part(str(child_name))
		if parent == null:
			continue
		var parent_angle := parent.rotation
		var child_angle := child.rotation
		if not is_finite(parent_angle) or not is_finite(child_angle):
			continue
		var diff := wrapf(parent_angle - child_angle, -PI, PI)
		# A little of the run lean is added on top of "straighten up", so the
		# character visibly leans into a sprint without that lean being fed back
		# into the balance servo (which would topple it).
		diff += _lean_bias(str(child_name))
		child.angular_velocity += diff * 9.0 * strength
		child.angular_velocity *= 0.88
		# A little damping on the parent too, so the body settles.
		parent.angular_velocity *= 0.99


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
func spine_angle() -> float:
	if _pelvis == null or not is_instance_valid(_pelvis):
		return 0.0
	var top: Vector2 = _head.global_position if _head != null and is_instance_valid(_head) else _torso.global_position
	var up := top - _pelvis.global_position
	return -atan2(-up.x, -up.y)


func _is_grounded() -> bool:
	if ragdoll == null or not is_instance_valid(ragdoll):
		return false
	var space := ragdoll.get_world_2d().direct_space_state
	# Any limb can be the part touching the floor when the character is prone.
	for body_value in ragdoll.parts.values():
		var body := body_value as RigidBody2D
		if body == null or not is_instance_valid(body):
			continue
		var from := body.global_position + Vector2(0.0, -4.0)
		var to := body.global_position + Vector2(0.0, 16.0)
		var query := PhysicsRayQueryParameters2D.create(from, to, 1)
		if not space.intersect_ray(query).is_empty():
			return true
	return false


func is_getting_up() -> bool:
	return _get_up_active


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
	# Give the balance and leg servos extra authority when the intact body is
	# grounded and leaning, instead of adding a vertical shove that can bounce
	# the hips away from the floor.
	if grounded and tilted:
		muscle *= RECOVERY_MUSCLE_MULTIPLIER
	return muscle


func _begin_get_up() -> bool:
	if ragdoll == null or ragdoll.is_dead or ragdoll.parts.is_empty():
		return false
	var required_joints: Array = Array(ragdoll.rig.get("joints", []))
	if required_joints.is_empty() or ragdoll.joints.size() != required_joints.size():
		return false
	var pelvis: RigidBody2D = ragdoll.part("pelvis")
	if pelvis == null or not is_instance_valid(pelvis):
		return false

	# The rig's rest pose is a simple standing pose. Find the floor beneath the
	# pelvis, then animate each frozen rigidbody back to those rest offsets.
	var parts_def: Dictionary = Dictionary(ragdoll.rig.get("parts", {}))
	var pelvis_meta: Dictionary = Dictionary(parts_def.get("pelvis", {}))
	var pelvis_rest: Array = Array(pelvis_meta.get("rest", [0.0, 0.0]))
	if pelvis_rest.size() < 2:
		return false
	var root_offset := Vector2(float(pelvis_rest[0]), float(pelvis_rest[1])) \
			.rotated(ragdoll.global_rotation)
	var root_x := pelvis.global_position.x - root_offset.x
	var ray_from := Vector2(root_x, pelvis.global_position.y - 128.0)
	var ray_to := Vector2(root_x, pelvis.global_position.y + 128.0)
	var query := PhysicsRayQueryParameters2D.create(ray_from, ray_to, 1)
	var hit := ragdoll.get_world_2d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	var ground_point: Vector2 = hit.get("position", Vector2.ZERO)
	var pose_origin := Vector2(root_x, ground_point.y - 0.5)
	var pose_rotation := ragdoll.global_rotation

	var start_pose: Dictionary = {}
	var target_pose: Dictionary = {}
	var saved_physics: Dictionary = {}
	for part_name_value in ragdoll.parts.keys():
		var part_name := str(part_name_value)
		var body: RigidBody2D = ragdoll.part(part_name)
		var part_meta: Dictionary = Dictionary(parts_def.get(part_name, {}))
		var rest: Array = Array(part_meta.get("rest", []))
		if body == null or not is_instance_valid(body) or rest.size() < 2:
			return false
		start_pose[part_name] = {
			"position": body.global_position,
			"rotation": body.global_rotation,
		}
		var rest_offset := Vector2(float(rest[0]), float(rest[1])).rotated(pose_rotation)
		target_pose[part_name] = {
			"position": pose_origin + rest_offset,
			"rotation": pose_rotation,
		}
		saved_physics[part_name] = {
			"layer": body.collision_layer,
			"mask": body.collision_mask,
			"freeze": body.freeze,
		}

	# Temporarily take the intact rig out of physics so the pose animation and
	# collision solver cannot fight each other. Collision settings are restored
	# when the get-up finishes.
	for part_name_value in start_pose.keys():
		var part_name := str(part_name_value)
		var body: RigidBody2D = ragdoll.part(part_name)
		body.sleeping = false
		body.linear_velocity = Vector2.ZERO
		body.angular_velocity = 0.0
		body.collision_layer = 0
		body.collision_mask = 0
		body.freeze = true

	_get_up_start = start_pose
	_get_up_target = target_pose
	_get_up_physics = saved_physics
	_get_up_elapsed = 0.0
	_get_up_active = true
	_down_time = 0.0
	return true


func _advance_get_up(delta: float) -> void:
	if not _get_up_active:
		return
	_get_up_elapsed = minf(_get_up_elapsed + delta, GET_UP_DURATION)
	var progress := clampf(_get_up_elapsed / GET_UP_DURATION, 0.0, 1.0)
	var eased := progress * progress * (3.0 - 2.0 * progress)
	for part_name_value in _get_up_start.keys():
		var part_name := str(part_name_value)
		var body: RigidBody2D = ragdoll.part(part_name)
		if body == null or not is_instance_valid(body):
			continue
		var start: Dictionary = _get_up_start[part_name]
		var target: Dictionary = _get_up_target[part_name]
		var from_position: Vector2 = start.get("position", body.global_position)
		var to_position: Vector2 = target.get("position", body.global_position)
		var from_rotation: float = start.get("rotation", body.global_rotation)
		var to_rotation: float = target.get("rotation", body.global_rotation)
		body.global_position = from_position.lerp(to_position, eased)
		body.global_rotation = lerp_angle(from_rotation, to_rotation, eased)
		body.linear_velocity = Vector2.ZERO
		body.angular_velocity = 0.0
	if progress >= 1.0:
		_finish_get_up()


func _finish_get_up() -> void:
	for part_name_value in _get_up_target.keys():
		var part_name := str(part_name_value)
		var body: RigidBody2D = ragdoll.part(part_name)
		if body == null or not is_instance_valid(body):
			continue
		var target: Dictionary = _get_up_target[part_name]
		var saved: Dictionary = _get_up_physics[part_name]
		body.global_position = target.get("position", body.global_position)
		body.global_rotation = float(target.get("rotation", body.global_rotation))
		body.linear_velocity = Vector2.ZERO
		body.angular_velocity = 0.0
		body.collision_layer = int(saved.get("layer", 0))
		body.collision_mask = int(saved.get("mask", 0))
		body.freeze = bool(saved.get("freeze", false))
		body.sleeping = false
	_get_up_start.clear()
	_get_up_target.clear()
	_get_up_physics.clear()
	_get_up_elapsed = 0.0
	_get_up_active = false
	_down_time = 0.0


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
func _balance(delta: float, spine: float) -> void:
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

	# 2. Capture-point foot placement. A foot planted at x + vx/omega is exactly
	#    where the body has to step to stop falling; asking for that foot pulls
	#    the centre of mass back over the support and is what keeps the whole
	#    thing from toppling while it runs.
	if grounded:
		var capture := -OMEGA * _pelvis.linear_velocity.x * CAPTURE_GAIN * muscle
		_pelvis.apply_central_force(Vector2(capture * _pelvis.mass * 0.5, 0.0))

	# 3. Keep the torso up: PD torque about the pelvis, sized against the
	#    gravity torque (see the constants at the top of the file).
	var err := spine - leaning
	var torque_model := -(K_GRAV * KP_FACTOR * muscle) * err \
			- (2.0 * sqrt(K_GRAV * KP_FACTOR * INERTIA) * KD_FACTOR * muscle) * _pelvis.angular_velocity
	var limit := K_GRAV * TORQUE_LIMIT * muscle
	torque_model = clampf(torque_model, -limit, limit)
	var ang_accel := clampf(torque_model / INERTIA, -MAX_ANG_ACCEL * muscle, MAX_ANG_ACCEL * muscle)
	_pelvis.apply_torque(ang_accel * maxf(_pelvis.inertia, 1.0))

	# 4. Air steering: a small spin so turning in the air is responsive.
	if not grounded:
		_pelvis.apply_torque(-move_input * 2600.0 * muscle)

	# Recovery is handled by the stronger tilted-body servos and the scripted
	# get-up pose below. Avoid the old pelvis-only launch force: it could bounce
	# the hips away from the floor and make the body fall again.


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
	var moving := absf(move_input) > 0.15 and grounded
	# Cadence follows how fast the hips are really travelling: no moonwalking.
	var travel := clampf(absf(_pelvis.linear_velocity.x) / 60.0, 0.15, 1.6)
	gait_phase += delta * (4.0 + 7.0 * travel) * (1.0 if moving else 0.25)

	# In the rig's neutral pose, foot centres sit 31.5 px below the pelvis.
	var ground_y := pelvic.y + 31.5
	var stance := 4.0 if crouch else 2.0
	var stride := (15.0 if not crouch else 8.0) * (0.4 + travel * 0.6)
	var swing_n := sin(gait_phase) * (1.0 if moving else 0.0)
	var swing_f := sin(gait_phase + PI) * (1.0 if moving else 0.0)
	var lift := 9.0 if not crouch else 4.0

	var foot_target_n := Vector2(pelvic.x - stance + swing_n * stride,
			ground_y - maxf(0.0, swing_n) * lift)
	var foot_target_f := Vector2(pelvic.x + stance + swing_f * stride,
			ground_y - maxf(0.0, swing_f) * lift)
	if not grounded:
		foot_target_n = pelvic + Vector2(-stance, 15.0)
		foot_target_f = pelvic + Vector2(stance, 15.0)

	_reach(foot_n, foot_target_n, delta, muscle, 1500.0, 0.40)
	_reach(foot_f, foot_target_f, delta, muscle, 1500.0, 0.40)

	# Knees sit between the foot and the hip so the legs fold the right way.
	# Knees: the shin's centre should sit between its own foot and the hip.
	_reach(shin_n, foot_n.global_position.lerp(thigh_n.global_position, 0.42), delta, muscle, 1300.0, 0.26)
	_reach(shin_f, foot_f.global_position.lerp(thigh_f.global_position, 0.42), delta, muscle, 1300.0, 0.26)

	_reach(thigh_n, pelvic + Vector2(-stance * 0.5, 11.0), delta, muscle, 1100.0, 0.22)
	_reach(thigh_f, pelvic + Vector2(stance * 0.5, 11.0), delta, muscle, 1100.0, 0.22)

	# Stop legs flailing: bite the angular velocity a little while standing.
	if not moving:
		thigh_n.angular_velocity *= 0.90
		thigh_f.angular_velocity *= 0.90
		shin_n.angular_velocity *= 0.90
		shin_f.angular_velocity *= 0.90


# --------------------------------------------------------------------------
# arms -- aim, brace
# --------------------------------------------------------------------------
func _arms(delta: float) -> void:
	if not arms_enabled or _torso == null or not is_instance_valid(_torso):
		return
	var muscle := GameSettings.getv("muscle_strength")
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
	if hold_target != Vector2.INF:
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
		_reach(farm_n, hand_n.global_position.lerp(sh_n, 0.42) + Vector2(0, 3.0), delta, muscle, 900.0, 0.30)
	if farm_f != null and hand_f != null:
		_reach(farm_f, hand_f.global_position.lerp(sh_f, 0.42) + Vector2(0, 3.0), delta, muscle, 900.0, 0.30)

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
	var speed := GameSettings.getv("jump_speed") * clampf(GameSettings.getv("muscle_strength"), 0.3, 2.0)
	ragdoll.apply_body_impulse_velocity(Vector2(move_input * 40.0, -speed))
	# Legs snap straight so the take-off reads as a push, not a twitch.
	for leg in ["thigh_n", "thigh_f", "shin_n", "shin_f"]:
		var b: RigidBody2D = ragdoll.part(leg)
		if b != null and is_instance_valid(b):
			b.angular_velocity *= 0.2
	_pelvis.angular_velocity *= 0.25
	airborne_time = 0.1
	_jump_cooldown = 0.22
