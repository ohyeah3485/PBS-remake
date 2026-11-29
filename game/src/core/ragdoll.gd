class_name Ragdoll
extends Node2D
## A body made of independent rigid parts tied together with pin joints.
##
## Nothing here is animated: each part is a real [RigidBody2D] every frame, so
## the figure can be knocked over, dismembered and thrown, and it always falls
## the way the physics says. The parts were measured from the art in
## game/assets/char and are described by game/assets/char/rig.json (generated
## by tools/cut_assets.py -- edit that script, then re-run it, to change the rig).
##
## Two collision worlds live inside one body:
##
##   LAYER_CHAR   -- the "solid" body, held together by [PinJoint2D]s.
##   LAYER_DEBRIS -- broken-off parts and gibs. They still collide with the
##                   world but never with each other, which keeps the solver
##                   happy when a body explodes into eighteen pieces.
##
## Joints are created in [method rebuild_joints]; [method break_joint] tears one
## and flips the detached limb into the debris world with a little spin.

signal part_damaged(part: RigidBody2D, amount: float, is_head: bool)
signal joint_broken(child_name: String, world_pos: Vector2)
signal died

const RIG_PATH := "res://assets/char/rig.json"
const PART_TEX := "res://assets/char/part_%s.png"

const LAYER_WORLD := 1
const LAYER_CHAR := 2
const LAYER_DEBRIS := 4
const LAYER_PICKUP := 8

const BODY_MASK := LAYER_WORLD | LAYER_CHAR
const DEBRIS_MASK := LAYER_WORLD | LAYER_PICKUP

# Create joints only after the shapes have entered the physics space.
const JOINT_DELAY_FRAMES := 2
# Turn joints back on if a solver pass separated them more than this (px).
const JOINT_REPAIR_TOLERANCE := 7.0

static var _rig_cache: Dictionary = {}
static var _tex_cache: Dictionary = {}

var rig: Dictionary = {}
var parts: Dictionary = {}
var joints: Dictionary = {}

var health_max := 100.0
var health := 100.0
var armour := 0.0
var is_dead := false
## Optional owner (a CharacterBody2D). Everything physics related ignores it.
var owner_node: Node = null

var head_name := "head"
var _built := false
var _joint_softness := 1.0
var _frames := 0
var _repair_accum := 0.0
var _dead_time := 0.0

# A corpse lies around this long before it fades out.
const CORPSE_LIFETIME := 9.0


# --------------------------------------------------------------------------
# construction
# --------------------------------------------------------------------------
func _ready() -> void:
	# build() may run before the node is in the tree; make sure the joint
	# housekeeping loop is running either way.
	if _built:
		set_physics_process(true)


static func load_rig() -> Dictionary:
	if not _rig_cache.is_empty():
		return _rig_cache
	var f := FileAccess.open(RIG_PATH, FileAccess.READ)
	if f == null:
		push_error("Ragdoll: cannot open " + RIG_PATH)
		return {}
	var data: Variant = JSON.parse_string(f.get_as_text())
	if data is Dictionary:
		_rig_cache = data
	return _rig_cache


static func part_texture(part_name: String) -> Texture2D:
	if _tex_cache.has(part_name):
		return _tex_cache[part_name]
	var tex: Texture2D = load(PART_TEX % part_name)
	_tex_cache[part_name] = tex
	return tex


## Build the body. Safe to call once; call before or right after add_child().
func build(custom_rig: Dictionary = {}) -> void:
	if _built:
		return
	rig = custom_rig.duplicate(true) if not custom_rig.is_empty() else load_rig().duplicate(true)
	if rig.is_empty():
		push_error("Ragdoll.build(): no rig data")
		return
	_built = true
	var heads: Array = Array(rig.get("head_parts", ["head"]))
	if not heads.is_empty():
		head_name = str(heads[0])
	_make_parts()
	_frames = 0
	set_physics_process(true)


func _make_parts() -> void:
	var parts_def: Dictionary = Dictionary(rig.get("parts", {}))
	var order: Array = Array(rig.get("draw_order", parts_def.keys()))
	for part_name in order:
		if not parts_def.has(part_name):
			continue
		var meta: Dictionary = parts_def[part_name]
		var size := Vector2(float(meta["size"][0]), float(meta["size"][1]))
		var body := RigidBody2D.new()
		body.name = "part_" + str(part_name)
		body.add_to_group("ragdoll_parts")
		body.gravity_scale = 1.0
		body.can_sleep = false
		body.contact_monitor = false
		body.continuous_cd = RigidBody2D.CCD_MODE_CAST_SHAPE
		body.mass = float(meta.get("mass", 1.0))
		body.inertia = float(meta.get("mass", 1.0)) * size.length_squared() * 0.16
		body.collision_layer = LAYER_CHAR
		body.collision_mask = LAYER_WORLD
		if GameSettings.getv("self_collision") > 0.5:
			body.collision_mask = BODY_MASK
		body.set_meta("part_name", str(part_name))
		body.set_meta("ragdoll", weakref(self))

		var cs := CollisionShape2D.new()
		cs.name = "shape"
		var shape_kind := str(meta.get("shape", "box"))
		cs.shape = _shape_for(shape_kind, size)
		if shape_kind == "capsule" and size.x > size.y:
			cs.rotation = PI * 0.5
		cs.debug_color = Color(0.25, 0.95, 0.55, 0.10)
		body.add_child(cs)

		var spr := Sprite2D.new()
		spr.name = "sprite"
		spr.texture = part_texture(str(part_name))
		spr.centered = true
		spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		spr.modulate = FAR_TINT if bool(meta.get("far", false)) else Color.WHITE
		body.add_child(spr)

		body.position = Vector2(float(meta["rest"][0]), float(meta["rest"][1]))
		# Hold every part perfectly still until the joints are in place, so a
		# force applied on frame 0 cannot pull the body apart before it is tied
		# together. Unfrozen at the end of rebuild_joints().
		body.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		body.freeze = true
		add_child(body)
		parts[part_name] = body


const FAR_TINT := Color(0.62, 0.66, 0.82, 1.0)


func _shape_for(shape_kind: String, size: Vector2) -> Shape2D:
	match shape_kind:
		"sphere":
			var c := CircleShape2D.new()
			c.radius = maxf(size.x, size.y) * 0.5
			return c
		"capsule":
			var cap := CapsuleShape2D.new()
			cap.radius = maxf(0.5, minf(size.x, size.y) * 0.5)
			cap.height = maxf(size.x, size.y)
			return cap
		_:
			var r := RectangleShape2D.new()
			r.size = size
			return r


func _joint_softness_for(joint_def: Dictionary) -> float:
	return clampf(float(joint_def.get("softness", 5.0)) * 0.02 * _joint_softness, 0.0, 1.0)


func set_joint_softness(value: float) -> void:
	_joint_softness = clampf(value, 0.0, 3.0)
	for joint_def in Array(rig.get("joints", [])):
		var child_name := str(joint_def.get("child", ""))
		var joint: PinJoint2D = joints.get(child_name)
		if joint != null and is_instance_valid(joint):
			joint.softness = _joint_softness_for(joint_def)


## (Re)create every pin joint. Called once, a couple of frames after the shapes
## are in the world, and again when the joint-softness tuning value changes.
func rebuild_joints() -> void:
	for j in joints.values():
		if is_instance_valid(j):
			j.queue_free()
	joints.clear()
	var defs: Array = Array(rig.get("joints", []))
	for jd in defs:
		var child_name := str(jd.get("child", ""))
		var parent_name := str(jd.get("parent", ""))
		if not parts.has(child_name) or not parts.has(parent_name):
			continue
		var child: RigidBody2D = parts[child_name]
		var parent: RigidBody2D = parts[parent_name]
		var j := PinJoint2D.new()
		j.name = "joint_" + child_name
		j.disable_collision = true
		# Higher values are looser, so map the rig's 2–8 scale to a fraction.
		j.softness = _joint_softness_for(jd)
		var anchor := _anchor_world(child, jd, "child_anchor")
		j.set_meta("anchor", anchor)
		# Zero the relative velocity across the pin, otherwise the very first
		# physics step can pop a limb off before it has settled.
		var va := parent.linear_velocity
		var vb := child.linear_velocity
		var rva := va + Vector2(-(anchor - parent.global_position).y,
				(anchor - parent.global_position).x) * parent.angular_velocity
		var rvb := vb + Vector2(-(anchor - child.global_position).y,
				(anchor - child.global_position).x) * child.angular_velocity
		var rel := rvb - rva
		parent.linear_velocity = va + rel * 0.5
		child.linear_velocity = vb - rel * 0.5
		j.global_position = anchor
		# Parts and joints are siblings under this Ragdoll, so set their relative
		# paths directly before the joint enters the tree.
		j.node_a = NodePath("../part_" + parent_name)
		j.node_b = NodePath("../part_" + child_name)
		add_child(j)
		joints[child_name] = j
	for p in parts.values():
		if is_instance_valid(p):
			(p as RigidBody2D).freeze = false


func _anchor_world(body: RigidBody2D, joint_def: Dictionary, key: String) -> Vector2:
	var part_name := str(body.get_meta("part_name", ""))
	var meta: Dictionary = rig["parts"][part_name]
	var anchors: Dictionary = meta.get("anchors", {})
	var anchor_key := str(joint_def.get(key, ""))
	if not anchors.has(anchor_key):
		return body.global_position
	var a: Array = anchors[anchor_key]
	var size: Array = meta["size"]
	var local := Vector2(float(a[0]) - float(size[0]) * 0.5 + 0.5,
			float(a[1]) - float(size[1]) * 0.5 + 0.5)
	return body.global_transform * local


func _physics_process(delta: float) -> void:
	if not _built:
		return
	if is_dead:
		_dead_time += delta
		# Corpses are physics bodies too: fade them out and remove them before
		# the world fills up with limbs.
		if _dead_time > CORPSE_LIFETIME:
			var alpha := 1.0 - clampf((_dead_time - CORPSE_LIFETIME) / 2.0, 0.0, 1.0)
			for p in parts.values():
				if is_instance_valid(p):
					var body := p as RigidBody2D
					var spr := body.get_node_or_null("sprite")
					if spr is Sprite2D:
						(spr as Sprite2D).modulate.a = alpha
			if _dead_time > CORPSE_LIFETIME + 2.0:
				queue_free()
		return
	_frames += 1
	if _frames == JOINT_DELAY_FRAMES:
		rebuild_joints()
		return
	# Safety net: if the solver ever stretches a joint wildly, re-pin it so the
	# body cannot fall apart on its own (it should only break when we say so).
	_repair_accum += delta
	if _repair_accum < 0.5:
		return
	_repair_accum = 0.0
	if is_dead or joints.is_empty():
		return
	for child_name in joints.keys():
		var j: PinJoint2D = joints[child_name]
		if not is_instance_valid(j):
			joints.erase(child_name)
			continue
		var child: RigidBody2D = parts.get(child_name)
		if child == null:
			continue
		var anchor := Vector2(j.get_meta(&"anchor", child.global_position))
		if child.global_position.distance_to(anchor) > JOINT_REPAIR_TOLERANCE * 12.0:
			# Far gone: silently drop this pin rather than teleporting the body.
			j.queue_free()
			joints.erase(child_name)
			continue
		# Keep the pin where it was built so the body cannot drift apart.
		if child.global_position.distance_to(anchor) > JOINT_REPAIR_TOLERANCE:
			j.global_position = anchor


# --------------------------------------------------------------------------
# queries
# --------------------------------------------------------------------------
func part(part_name: String) -> RigidBody2D:
	return parts.get(part_name)


func head() -> RigidBody2D:
	for h in rig.get("head_parts", ["head"]):
		if parts.has(h):
			return parts[h]
	return null


func is_alive() -> bool:
	return not is_dead


func center() -> Vector2:
	var total := 0.0
	var acc := Vector2.ZERO
	for p in parts.values():
		if is_instance_valid(p):
			acc += (p as RigidBody2D).global_position * (p as RigidBody2D).mass
			total += (p as RigidBody2D).mass
	return acc / total if total > 0.0 else global_position


func velocity() -> Vector2:
	var p := part("pelvis")
	if p == null:
		p = part("torso")
	return p.linear_velocity if p != null else Vector2.ZERO


## True once the body is tied together and can be pushed around by muscles.
func ready_for_muscles() -> bool:
	return _built and _frames >= JOINT_DELAY_FRAMES and not joints.is_empty()


## Total mass of every attached part.
func total_mass() -> float:
	var m := 0.0
	for p in parts.values():
		if is_instance_valid(p):
			m += (p as RigidBody2D).mass
	return maxf(0.01, m)


## Push the whole body with one force, distributed by mass, so every part gets
## the same acceleration (this is what makes "move the character" feel solid
## instead of dragging one limb through the joints).
func apply_body_force(force: Vector2) -> void:
	var m := total_mass()
	for p in parts.values():
		if is_instance_valid(p):
			var body := p as RigidBody2D
			body.apply_central_force(force * (body.mass / m))
			body.sleeping = false


## Same, but as an instant change in velocity (px/s) -- used for jumps.
func apply_body_impulse_velocity(delta_v: Vector2, only: Array = []) -> void:
	var targets: Array = only if not only.is_empty() else parts.keys()
	for name in targets:
		var body: RigidBody2D = parts.get(name)
		if body != null and is_instance_valid(body):
			body.apply_central_impulse(delta_v * body.mass)
			body.sleeping = false


func wake() -> void:
	for p in parts.values():
		if is_instance_valid(p):
			(p as RigidBody2D).sleeping = false


## Name of the joint's parent part (rig data lookup).
func parent_part(child_name: String) -> RigidBody2D:
	for jd in rig.get("joints", []):
		if str(jd.get("child", "")) == child_name:
			return parts.get(str(jd.get("parent", "")))
	return null


func is_head_part(body: RigidBody2D) -> bool:
	return str(body.get_meta("part_name", "")) == head_name


## Mirror the art (the source sprites face right).
func set_facing(dir: float) -> void:
	var flip := dir < 0.0
	for p in parts.values():
		if not is_instance_valid(p):
			continue
		var spr := (p as RigidBody2D).get_node_or_null("sprite")
		if spr is Sprite2D:
			(spr as Sprite2D).flip_h = flip


## Nudge the whole body (used for knockback, explosions and respawns).
func apply_impulse_everywhere(impulse: Vector2) -> void:
	for p in parts.values():
		if is_instance_valid(p):
			(p as RigidBody2D).apply_impulse(impulse)


# --------------------------------------------------------------------------
# damage
# --------------------------------------------------------------------------
func damage(amount: float, part_body: RigidBody2D, from: Vector2, impulse := 0.0) -> void:
	if is_dead or amount <= 0.0:
		return
	if armour > 0.0:
		var absorbed := minf(armour, amount * 0.5)
		armour -= absorbed
		amount -= absorbed
	health = maxf(0.0, health - amount)
	var is_head := part_body != null and is_head_part(part_body)
	part_damaged.emit(part_body, amount, is_head)
	if part_body != null and is_instance_valid(part_body) and impulse > 0.0:
		var dir := (part_body.global_position - from).normalized()
		part_body.apply_impulse(dir * impulse)
		part_body.sleeping = false
	if health <= 0.0:
		die(from)


## Death: every joint lets go and the whole body becomes loose debris.
func die(from: Vector2 = Vector2.ZERO) -> void:
	if is_dead:
		return
	is_dead = true
	for child_name in joints.keys():
		var child: RigidBody2D = parts.get(child_name)
		if child == null:
			continue
		_detach(child)
	for p in parts.values():
		if is_instance_valid(p):
			var rb := p as RigidBody2D
			rb.collision_layer = LAYER_DEBRIS
			rb.collision_mask = DEBRIS_MASK
			rb.add_to_group("debris")
			var push := (rb.global_position - from).normalized() if from != Vector2.ZERO else Vector2.UP
			rb.apply_impulse(push * randf_range(15.0, 45.0) + Vector2(0, -randf_range(0, 25)))
	died.emit()


func _detach(child: RigidBody2D) -> void:
	child.collision_layer = LAYER_DEBRIS
	child.collision_mask = DEBRIS_MASK
	child.add_to_group("debris")
	child.apply_impulse(Vector2(randf_range(-30, 30), randf_range(-50, -5)),
			Vector2(randf_range(-3, 3), randf_range(-3, 3)))


## Tear one joint. The child and everything hanging off it become loose debris.
func break_joint(child_name: String, quiet := false) -> void:
	if not joints.has(child_name):
		return
	var j: PinJoint2D = joints[child_name]
	var world: Vector2 = j.global_position
	if is_instance_valid(j):
		j.queue_free()
	joints.erase(child_name)
	var child: RigidBody2D = parts.get(child_name)
	if child == null or not is_instance_valid(child):
		return
	_detach(child)
	for d in _descendants(child_name):
		if is_instance_valid(d):
			_detach(d as RigidBody2D)
	if not quiet:
		joint_broken.emit(child_name, world)


func _descendants(parent_name: String) -> Array:
	var out: Array = []
	for jd in rig.get("joints", []):
		if str(jd.get("parent", "")) != parent_name:
			continue
		var c := str(jd.get("child", ""))
		if joints.has(c) and parts.has(c):
			out.append(parts[c])
			out.append_array(_descendants(c))
	return out


# --------------------------------------------------------------------------
# visuals
# --------------------------------------------------------------------------
## Temporarily tint every sprite (damage flashes, team colours, death fade).
func flash(color: Color, amount: float) -> void:
	for p in parts.values():
		if not is_instance_valid(p):
			continue
		var spr := (p as RigidBody2D).get_node_or_null("sprite")
		if spr is Sprite2D:
			(spr as Sprite2D).modulate = (spr as Sprite2D).modulate.lerp(color, amount)


func restore_tint() -> void:
	for p in parts.values():
		if not is_instance_valid(p):
			continue
		var body := p as RigidBody2D
		var spr := body.get_node_or_null("sprite")
		if spr is Sprite2D:
			var meta: Dictionary = rig["parts"].get(str(body.get_meta("part_name")), {})
			(spr as Sprite2D).modulate = FAR_TINT if bool(meta.get("far", false)) else Color.WHITE
