class_name ShakeCamera
extends Camera2D
## Follows the player with a dead zone, plus trauma-based shake and hitstop.
##
## Shake uses the classic "trauma" model: effects add trauma, and the actual
## offset is trauma^2 times noise, so small hits are subtle and big ones are
## violent, and it always decays smoothly.

@export var follow_speed := 8.0
@export var look_ahead := 60.0

var target: Character
var trauma := 0.0
var trauma_decay := 1.6
var zoom_target := Vector2.ONE
var base_zoom := Vector2.ONE

var _noise_seed := 0.0
var _hitstop := 0.0
var _slowmo := 1.0
var _slowmo_target := 1.0


func _ready() -> void:
	position_smoothing_enabled = false
	_noise_seed = randf() * 1000.0


func follow(c: Character) -> void:
	target = c
	if c != null:
		global_position = c.body_center() + Vector2(look_ahead, -40)


## Add trauma (0..1). Calls are additive but clamped.
func add_trauma(amount: float) -> void:
	trauma = clampf(trauma + amount * GameSettings.getv("screen_shake"), 0.0, 1.0)


## Freeze the world for a few milliseconds. Great for hit feedback.
func add_hitstop(seconds: float) -> void:
	_hitstop = maxf(_hitstop, seconds)


func set_slowmo(factor: float) -> void:
	_slowmo_target = clampf(factor, 0.05, 1.0)


func _physics_process(delta: float) -> void:
	# delta is already scaled by Engine.time_scale, so undo that when counting
	# down a hitstop -- otherwise a 90 ms freeze would last seconds.
	var real_delta := delta / maxf(0.0001, Engine.time_scale)
	if _hitstop > 0.0:
		_hitstop -= real_delta
		Engine.time_scale = 0.03
	else:
		Engine.time_scale = lerpf(Engine.time_scale, _slowmo, clampf(real_delta * 8.0, 0.0, 1.0))

	if target != null and is_instance_valid(target) and target.ragdoll != null \
			and is_instance_valid(target.ragdoll):
		var focus := target.body_center() + Vector2(look_ahead * target.facing, -36.0)
		# Lead the camera slightly in the aim direction.
		var aim_dir := (target.aim_point - target.body_center()).normalized()
		focus += aim_dir * 46.0
		global_position = global_position.lerp(focus, clampf(delta * follow_speed, 0.0, 1.0))

	trauma = maxf(0.0, trauma - trauma_decay * delta)
	var shake := trauma * trauma
	if shake > 0.001:
		var t := Time.get_ticks_msec() / 1000.0
		offset = Vector2(
			sin(t * 37.0 + _noise_seed) * 9.0,
			cos(t * 41.0 + _noise_seed * 1.7) * 8.0
		) * shake
	else:
		offset = Vector2.ZERO

	zoom = zoom.lerp(zoom_target * base_zoom, clampf(delta * 6.0, 0.0, 1.0))


func world_to_screen(world: Vector2) -> Vector2:
	return (world - global_position) * zoom + get_viewport_rect().size * 0.5 + offset


func screen_to_world(screen: Vector2) -> Vector2:
	return (screen - get_viewport_rect().size * 0.5 - offset) / zoom + global_position
