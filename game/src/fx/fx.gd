class_name Fx
extends RefCounted
## Pooled visual effects: sparks, blood, dust, gibs and shell casings.
##
## All effects are [CPUParticles2D] (works with every renderer, no shader
## files), configured from one place so they stay consistent. The world calls
## these helpers; nothing here touches gameplay state.

const LAYER_DEBRIS := 4
const LAYER_WORLD := 1

static var _spark_tex: Texture2D
static var _dot_tex: Texture2D


static func _ensure_textures() -> void:
	if _spark_tex == null:
		var img := Image.create(3, 3, false, Image.FORMAT_RGBA8)
		img.fill(Color(1, 1, 1, 1))
		img.set_pixel(0, 0, Color(1, 1, 1, 0))
		img.set_pixel(2, 2, Color(1, 1, 1, 0))
		img.set_pixel(2, 0, Color(1, 1, 1, 0))
		img.set_pixel(0, 2, Color(1, 1, 1, 0))
		_spark_tex = ImageTexture.create_from_image(img)
	if _dot_tex == null:
		var img2 := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img2.fill(Color(1, 1, 1, 1))
		_dot_tex = ImageTexture.create_from_image(img2)


static func _particles(parent: Node, pos: Vector2, amount: int, lifetime: float) -> CPUParticles2D:
	_ensure_textures()
	var p := CPUParticles2D.new()
	p.position = pos
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.explosiveness = 0.95
	p.emitting = true
	p.texture = _dot_tex
	p.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	p.z_index = 7
	p.local_coords = false
	parent.add_child(p)
	return p


static func _fade(p: Node, seconds: float) -> void:
	var t := p.create_tween()
	t.tween_interval(seconds)
	t.tween_callback(p.queue_free)


## Metal sparks: a bright cone pointing back along the impact normal.
## Sparks fly back along [param normal] (i.e. away from the surface hit).
static func spark(parent: Node, pos: Vector2, normal: Vector2, color := Color(1.0, 0.85, 0.4)) -> void:
	if parent == null:
		return
	var p := _particles(parent, pos, 10, 0.30)
	p.color = color
	p.direction = normal
	p.spread = 35.0
	p.initial_velocity_min = 90.0
	p.initial_velocity_max = 320.0
	p.gravity = Vector2(0, 700)
	p.scale_amount_min = 1.0
	p.scale_amount_max = 2.2
	p.damping_min = 60.0
	p.damping_max = 120.0
	p.color_ramp = _ramp(color, Color(color.r, color.g, color.b, 0.0))
	_fade(p, 0.5)


## Dust puff for walls / ground.
## Dust puffs back along [param normal].
static func dust(parent: Node, pos: Vector2, normal: Vector2) -> void:
	if parent == null:
		return
	var p := _particles(parent, pos, 6, 0.45)
	p.color = Color(0.72, 0.70, 0.66, 0.8)
	p.direction = normal
	p.spread = 70.0
	p.initial_velocity_min = 20.0
	p.initial_velocity_max = 80.0
	p.gravity = Vector2(0, -30)
	p.scale_amount_min = 1.0
	p.scale_amount_max = 3.0
	p.color_ramp = _ramp(Color(0.72, 0.70, 0.66, 0.85), Color(0.72, 0.70, 0.66, 0.0))
	_fade(p, 0.8)


## Blood spray, scaled by [param power] (headshots get more).
static func blood(parent: Node, pos: Vector2, dir: Vector2, power := 1.0) -> void:
	if parent == null or GameSettings.getv("blood") <= 0.0:
		return
	var p := _particles(parent, pos, int(10 * power), 0.5)
	p.color = Color(0.72, 0.06, 0.10, 0.95)
	p.direction = dir
	p.spread = 55.0
	p.initial_velocity_min = 40.0
	p.initial_velocity_max = 230.0 * power
	p.gravity = Vector2(0, 900)
	p.scale_amount_min = 1.0
	p.scale_amount_max = 2.4 * power
	p.color_ramp = _ramp(Color(0.75, 0.05, 0.08, 0.95), Color(0.35, 0.02, 0.04, 0.0))
	_fade(p, 0.9)

	# A short-lived stain on the world where the blood landed.
	var stain := Node2D.new()
	stain.position = pos + dir * 12.0
	stain.z_index = -1
	var sprite := Sprite2D.new()
	sprite.texture = _stain_texture()
	sprite.modulate = Color(1, 1, 1, 0.55)
	sprite.scale = Vector2(randf_range(0.6, 1.2), randf_range(0.6, 1.2))
	sprite.rotation = randf() * TAU
	stain.add_child(sprite)
	parent.add_child(stain)
	_fade(stain, 6.0)


static func _stain_texture() -> Texture2D:
	var img := Image.create(9, 9, false, Image.FORMAT_RGBA8)
	for y in 9:
		for x in 9:
			var d := Vector2(x - 4, y - 4).length()
			var a := clampf(1.0 - d / 4.5, 0.0, 1.0)
			a = pow(a, 1.6)
			img.set_pixel(x, y, Color(0.35, 0.02, 0.04, a))
	return ImageTexture.create_from_image(img)


static func _ramp(from: Color, to: Color) -> Gradient:
	var g := Gradient.new()
	g.set_color(0, from)
	g.set_color(1, to)
	return g


## A piece of a body that has broken off: a sprite body that can be thrown.
static func gib(parent: Node, pos: Vector2, vel: Vector2, size: Vector2,
		color: Color, lifetime := 14.0) -> RigidBody2D:
	_ensure_textures()
	if parent == null or GameSettings.getv("gibs") <= 0.0:
		return null
	var body := RigidBody2D.new()
	body.position = pos
	body.z_index = 4
	body.gravity_scale = 1.0
	body.can_sleep = true
	body.linear_velocity = vel
	body.angular_velocity = randf_range(-14, 14)
	body.linear_damp = 0.4
	body.collision_layer = LAYER_DEBRIS
	body.collision_mask = LAYER_WORLD
	var cs := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = size
	cs.shape = rect
	body.add_child(cs)
	var spr := Sprite2D.new()
	spr.texture = _dot_tex
	spr.scale = size
	spr.modulate = color
	body.add_child(spr)
	parent.add_child(body)
	_fade(body, lifetime)
	return body


## A spent casing that pops out of the gun and bounces away.
static func casing(parent: Node, pos: Vector2, dir: Vector2) -> void:
	gib(parent, pos, -dir.rotated(-1.2) * randf_range(40, 90) + Vector2(0, -40),
			Vector2(2, 1), Color(0.85, 0.70, 0.30), 4.0)


## A short-lived flash of light (explosions, muzzle glow).
static func flash_light(parent: Node, pos: Vector2, color: Color, energy := 1.6, radius := 1.0) -> void:
	var lamp := PointLight2D.new()
	lamp.texture = load("res://assets/fx/light.png")
	lamp.color = color
	lamp.energy = energy
	lamp.texture_scale = radius
	lamp.position = pos
	lamp.z_index = 8
	parent.add_child(lamp)
	var t := lamp.create_tween()
	t.tween_property(lamp, "energy", 0.0, 0.12)
	t.tween_callback(lamp.queue_free)
