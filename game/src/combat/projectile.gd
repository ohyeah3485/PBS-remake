class_name Projectile
extends Node2D
## A real bullet: a fast, small body that travels, hits whatever its ray hit
## and can be seen in the air. Uses analytic ray casts between frames instead
## of relying on the physics tick, so even a 2500 px/s round cannot tunnel.
##
## Hit rules (see [constant LAYERS]):
##   - world geometry   -> sparks + a chip of wall
##   - character parts  -> damage, knockback, blood, hitstop
##   - loose debris     -> shove only, no damage
##
## Bullets get a small spread, drop from gravity only slightly (as in the
## Plazma Burst-style games this is a remake of), and expire by range.
extends Node2D

const SPEED := 1600.0
const GRAVITY_SCALE := 0.0
const MAX_RANGE := 2200.0
const LAYERS := 1 | 2 | 4

## Set by the weapon that fired it.
var direction := Vector2.RIGHT
var speed := SPEED
var damage := 10.0
var impulse := 30.0
var shooter: Node = null
var team := 0
var color := Color(1.0, 0.85, 0.45)
var headshot_multiplier := 1.9
var can_gib := true
var tracer_len := 10.0

var _travelled := 0.0
var _space: PhysicsDirectSpaceState2D
var _exclude: Array[RID] = []


func _ready() -> void:
	z_index = 5
	top_level = true
	_space = get_world_2d().direct_space_state
	if shooter is CollisionObject2D:
		_exclude = [(shooter as CollisionObject2D).get_rid()]
	_orient()


func _orient() -> void:
	rotation = direction.angle()


## Draw the round itself (a short tracer streak) without needing a texture.
func _draw() -> void:
	var tip := Vector2.ZERO
	var tail := Vector2(-tracer_len, 0.0)
	draw_line(tail, tip, Color(color.r, color.g, color.b, 0.35), 3.0)
	draw_line(tail, tip, color, 1.0)


func _physics_process(delta: float) -> void:
	if _space == null:
		_space = get_world_2d().direct_space_state
	if direction.y != 0.0:
		direction.y += 980.0 * GRAVITY_SCALE * delta / maxf(speed, 1.0)
		direction = direction.normalized()
		_orient()

	var step := direction * speed * delta
	var from := global_position
	var to := from + step
	var query := PhysicsRayQueryParameters2D.create(from, to, LAYERS)
	query.exclude = _exclude
	var hit := _space.intersect_ray(query)
	global_position = to
	_travelled += step.length()

	if hit.is_empty():
		if _travelled > MAX_RANGE:
			queue_free()
		return

	global_position = hit.get("position", to)
	var collider: Object = hit.get("collider")
	_impact(collider, hit)
	queue_free()


func _impact(collider: Object, _hit: Dictionary) -> void:
	var world := get_parent()
	if collider is RigidBody2D:
		var body := collider as RigidBody2D
		var owner_ragdoll: Ragdoll = null
		if body.has_meta(&"ragdoll"):
			var r: Variant = body.get_meta(&"ragdoll")
			if r is WeakRef:
				var ref: Variant = (r as WeakRef).get_ref()
				if ref is Ragdoll and is_instance_valid(ref):
					owner_ragdoll = ref as Ragdoll
		if owner_ragdoll != null:
			_hit_ragdoll(owner_ragdoll, body, world)
			return
		# Loose debris: just shove it.
		body.apply_impulse(direction * impulse * 0.6)
		var back := -direction
		if world != null and world.has_method("spark"):
			world.call("spark", global_position, back, Color(0.9, 0.9, 0.85))
		Sfx.play("hit_wall", global_position, -4.0)
		return

	# Static geometry or a loose node.
	if world != null and world.has_method("impact_dust"):
		world.call("impact_dust", global_position, direction)
	Sfx.play("hit_wall", global_position, -6.0)


func _hit_ragdoll(rag: Ragdoll, body: RigidBody2D, world: Node) -> void:
	var is_head := rag.is_head_part(body)
	var amount := damage * (headshot_multiplier if is_head else 1.0) * GameSettings.getv("damage_scale")
	rag.damage(amount, body, global_position, impulse)
	Sfx.play("hit_flesh", global_position, 0.0)
	if world != null and world.has_method("blood"):
		world.call("blood", global_position, direction, 1.4 if is_head else 1.0)
	if is_head and world != null and world.has_method("hitmarker"):
		world.call("hitmarker", true)
		Sfx.play("headshot", global_position, -2.0)
	elif world != null and world.has_method("hitmarker"):
		world.call("hitmarker", false)
