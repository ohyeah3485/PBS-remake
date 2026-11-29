class_name WeaponPickup
extends RigidBody2D
## A gun lying on the ground, waiting to be picked up by a character.
##
## It is a real physics body, so it lands, rolls, falls off ledges and can be
## kicked around by explosions. A character inside its [Area2D] can grab it
## with the interact key.

const LAYER_PICKUP := 8
const LAYER_WORLD := 1
const PICKUP_RADIUS := 26.0

var gun_name := "rifle_black"
var ammo := 0
var spare_mags := 5
var team := 0

var _label: Label
var _reach: Area2D
var _seen: Dictionary = {}      # body instance id -> true


static func create(name_of_gun: String, pos: Vector2, ammo_left: int, mags: int,
		vel := Vector2.ZERO) -> WeaponPickup:
	var p := WeaponPickup.new()
	p.gun_name = name_of_gun
	p.ammo = ammo_left
	p.spare_mags = mags
	p.position = pos
	p.linear_velocity = vel + Vector2(randf_range(-20, 20), -60)
	p.angular_velocity = randf_range(-2, 2)
	return p


func _ready() -> void:
	name = "pickup_" + gun_name
	add_to_group("pickups")
	z_index = 3
	gravity_scale = 1.0
	can_sleep = true
	linear_damp = 0.6
	angular_damp = 2.0
	collision_layer = LAYER_PICKUP
	collision_mask = LAYER_WORLD

	var gd: Weapon.GunData = Weapon.gun_data(gun_name)
	if gd == null:
		queue_free()
		return

	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = gd.size
	cs.shape = shape
	add_child(cs)

	var spr := Sprite2D.new()
	spr.texture = gd.texture
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	spr.centered = true
	add_child(spr)

	var area := Area2D.new()
	area.name = "reach"
	area.collision_layer = 0
	area.collision_mask = 2
	area.monitoring = true
	var acs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = PICKUP_RADIUS
	acs.shape = circle
	area.add_child(acs)
	add_child(area)

	# Floating "F" hint while the player is near.
	_label = Label.new()
	_label.text = "[F]"
	_label.add_theme_font_size_override("font_size", 10)
	_label.add_theme_color_override("font_color", Color(1, 0.9, 0.5))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_label.add_theme_constant_override("outline_size", 3)
	_label.position = Vector2(-8, -26)
	_label.visible = false
	add_child(_label)

	area.body_entered.connect(_on_body_entered)
	area.body_exited.connect(_on_body_exited)
	_reach = area


func _on_body_entered(body: Node) -> void:
	_seen[body.get_instance_id()] = true


## Which character is standing on this pickup right now?
func _occupant_inside() -> void:
	for id in _seen.keys():
		var body := instance_from_id(id) as Node2D
		if body == null or not is_instance_valid(body):
			_seen.erase(id)
			if _label != null:
				_label.visible = false
			continue
		if body.has_method("can_pick_up") and bool(body.call("can_pick_up")):
			if _label != null:
				_label.visible = true
			body.call("set_nearby_pickup", self)
			return
	if _label != null:
		_label.visible = false


func _on_body_exited(body: Node) -> void:
	_seen.erase(body.get_instance_id())
	if body.has_method("clear_nearby_pickup"):
		body.call("clear_nearby_pickup", self)


## Called by the character when it grabs this gun.
func take() -> void:
	queue_free()


func _process(_delta: float) -> void:
	# Keep the label readable: never rotate it with the body.
	if _label != null and _label.visible:
		_label.rotation = -rotation
	# A character that walks within reach (or a bot looking for a gun) is told
	# about this pickup every quarter second.
	_occupant_inside()


## Small grace period so a gun dropped by a dying body is not grabbed by the
## same physics step that spawned it.
func drop_time() -> void:
	if _reach != null:
		_reach.monitoring = false
		await get_tree().create_timer(0.6).timeout
		if is_instance_valid(_reach):
			_reach.monitoring = true
