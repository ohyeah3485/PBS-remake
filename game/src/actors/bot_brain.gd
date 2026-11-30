class_name BotBrain
extends Node
## A simple duelist: perceives, strafes, aims with a bit of error, and fires
## in bursts. It drives the same [Character] as the player, so it has to deal
## with recoil, knockback and being knocked off its feet like everyone else.
##
## Difficulty is three knobs in [member profile]: how fast it reacts, how badly
## it aims, and how long it waits between bursts.

const TARGET_REFRESH_INTERVAL := 0.2

@export var sight_range := 720.0
@export var reaction_time := 0.35
@export var aim_error_deg := 5.0
@export var burst_min := 0.25
@export var burst_max := 0.9
@export var rest_min := 0.35
@export var rest_max := 1.2
@export var aggression := 0.55
## Off by default while the player ragdoll and test arena are being tuned.
@export var shooting_enabled := false

var character: Character
var target: Character

var _reaction := 0.0
var _target_refresh := 0.0
var _burst := 0.0
var _rest := 0.5
var _firing := false
var _strafe := 1.0
var _strafe_timer := 0.0
var _aim_offset := Vector2.ZERO


func setup(c: Character) -> void:
	character = c
	_strafe = 1.0 if randf() < 0.5 else -1.0


func _physics_process(delta: float) -> void:
	if character == null or not is_instance_valid(character) or character.is_dead:
		return
	_target_refresh -= delta
	if _target_refresh <= 0.0 or target == null \
			or not is_instance_valid(target) or target.is_dead:
		target = _pick_target()
		_target_refresh = TARGET_REFRESH_INTERVAL
	if target == null:
		_idle(delta)
		return

	var me := character.body_center()
	var them := target.head_position()
	var to_target := them - me
	var dist := to_target.length()
	var eye := to_target.normalized()

	# Lead a moving target a little, and add a slowly wandering error so the bot
	# is beatable but not blind.
	var lead := Vector2.ZERO
	if target.ragdoll != null and is_instance_valid(target.ragdoll):
		lead = target.ragdoll.velocity() * 0.12
	_aim_offset = _aim_offset.lerp(Vector2(randf_range(-1, 1), randf_range(-1, 1)) * aim_error_deg,
			clampf(delta * 2.0, 0.0, 1.0))
	var aim_err := Vector2(randf_range(-1, 1), randf_range(-1, 1)) * randf() * aim_error_deg
	character.aim_point = them + lead + _aim_offset + aim_err
	character.aim_active = true

	# Reaction delay before the first shot after acquiring a target.
	_reaction += delta

	# Movement: close the distance if far, keep a mid range, strafe otherwise.
	_strafe_timer -= delta
	if _strafe_timer <= 0.0:
		_strafe_timer = randf_range(0.5, 1.4)
		_strafe = -_strafe
	var want := 0.0
	var straight := absf(eye.x) > 0.45
	if dist > 320.0:
		want = signf(to_target.x) * (1.0 if straight else 0.4)
	elif dist < 120.0:
		want = -signf(to_target.x)
	else:
		want = _strafe * (0.75 if straight else 0.25)
	# Hop towards its own movement direction sometimes, to unstick the ragdoll.
	if randf() < 0.004 and character.balancer != null and character.balancer.grounded:
		character.wants_jump = true
	character.move_input = want
	if not shooting_enabled:
		character.is_firing = false
		return

	# Simple line of sight: if the target disappeared behind a wall, look busy.
	# Unarmed bots go looking for a gun.
	if character.weapon == null:
		character.is_firing = false
		var pickup := _nearest_pickup(me)
		if pickup != null:
			character.move_input = signf(pickup.global_position.x - me.x)
		return

	var can_see := _has_line_of_sight(me, them)
	if not can_see:
		character.is_firing = false
		return

	# Burst fire.
	if _firing:
		_burst -= delta
		character.is_firing = _burst > 0.0
		if _burst <= 0.0:
			_firing = false
			_rest = randf_range(rest_min, rest_max)
	else:
		_rest -= delta
		if _rest <= 0.0 and _reaction > reaction_time:
			_firing = true
			_burst = randf_range(burst_min, burst_max)
	if character.weapon != null and character.weapon.ammo == 0:
		character.trigger_reload()


func _nearest_pickup(from: Vector2) -> Node2D:
	var best: Node2D = null
	var best_d := 420.0
	for node in get_tree().get_nodes_in_group("pickups"):
		var p := node as Node2D
		if p == null or not is_instance_valid(p):
			continue
		var d := from.distance_to(p.global_position)
		if d < best_d:
			best_d = d
			best = p
	return best


func _idle(_delta: float) -> void:
	character.move_input = 0.0
	character.is_firing = false
	_reaction = 0.0


func _pick_target() -> Character:
	var best: Character = null
	var best_d := sight_range
	var me := character.body_center()
	for node in get_tree().get_nodes_in_group("characters"):
		var c := node as Character
		if c == null or c == character or c.is_dead or c.team == character.team:
			continue
		var d := me.distance_to(c.body_center())
		if d < best_d:
			best_d = d
			best = c
	return best


func _has_line_of_sight(from: Vector2, to: Vector2) -> bool:
	var space := character.get_world_2d().direct_space_state
	var q := PhysicsRayQueryParameters2D.create(from, to, 1)
	return space.intersect_ray(q).is_empty()
