class_name Character
extends Node2D
## A fighter: a [Ragdoll] plus a [Balancer] plus a weapon, driven either by the
## player ([PlayerController]) or by a bot ([BotBrain]).
##
## This class owns everything that is true for both: health, facing, aiming,
## firing flags, weapon pickups, damage flashes and death. The controller child
## only writes [member move_input], [member is_firing] and [member aim_point].

signal died(character: Character)

const RAGDOLL_SCRIPT := preload("res://src/core/ragdoll.gd")
const BALANCER_SCRIPT := preload("res://src/core/balancer.gd")

@export var team := 0
@export var health_max := 100.0
@export var armour := 0.0
@export var start_weapon := "rifle_black"
@export var colour := Color(1, 1, 1, 1)
@export var head_sprite := ""      ## "", "head_2" or "head_3" for variety
@export var auto_pickup := true

# --- inputs written by the controller every physics frame ---
var move_input := 0.0
var is_firing := false
var wants_reload := false
var wants_jump := false
var aim_point := Vector2.ZERO
var aim_active := false

# --- parts, built in _ready ---
var ragdoll: Ragdoll
var balancer: Balancer
var weapon: Weapon

var nearby_pickup: WeaponPickup = null
var is_dead := false
var facing := 1.0
## True for the character the human is driving (set by the world).
var carrier_is_player := false

var _hurt_cooldown := 0.0
var _muzzle_light: PointLight2D


func _ready() -> void:
	add_to_group("characters")
	add_to_group("characters_team_%d" % team)
	z_index = 2

	ragdoll = RAGDOLL_SCRIPT.new()
	ragdoll.name = "Ragdoll"
	ragdoll.owner_node = self
	ragdoll.health_max = health_max
	ragdoll.health = health_max
	ragdoll.armour = armour
	ragdoll.build()
	if head_sprite != "":
		_swap_head(head_sprite)

	add_child(ragdoll)
	ragdoll.part_damaged.connect(_on_part_damaged)
	ragdoll.died.connect(_on_ragdoll_died)
	ragdoll.joint_broken.connect(_on_joint_broken)

	balancer = BALANCER_SCRIPT.new(ragdoll)
	balancer.aim_point = global_position + Vector2(100, 0)

	# Facing: mirror the art to the left by default? No -- both sides exist.
	ragdoll.set_facing(1.0)

	_muzzle_light = PointLight2D.new()
	_muzzle_light.texture = load("res://assets/fx/light.png")
	_muzzle_light.color = Color(1.0, 0.85, 0.5)
	_muzzle_light.energy = 0.0
	_muzzle_light.texture_scale = 0.5
	_muzzle_light.z_index = 8
	add_child(_muzzle_light)

	if start_weapon != "":
		equip(start_weapon)


## Cosmetics: swap the head art for one of the other two variants on the sheet.
func _swap_head(head: String) -> void:
	if ragdoll.rig.is_empty():
		return
	var heads: Array = Array(ragdoll.rig.get("head_parts", []))
	if not heads.has(head):
		return
	var body: RigidBody2D = ragdoll.part("head")
	if body != null and is_instance_valid(body):
		var spr := body.get_node_or_null("sprite")
		if spr is Sprite2D:
			(spr as Sprite2D).texture = Ragdoll.part_texture(head)


func _physics_process(delta: float) -> void:
	if balancer == null or ragdoll == null:
		return
	_hurt_cooldown = maxf(0.0, _hurt_cooldown - delta)
	if _muzzle_light.energy > 0.0:
		_muzzle_light.energy = maxf(0.0, _muzzle_light.energy - delta * 22.0)

	if is_dead:
		ragdoll.flash(Color(0.55, 0.55, 0.55), clampf(delta * 2.0, 0.0, 0.2))
		return
	# The ragdoll spends its first two physics frames building joints; pushing
	# it before then would tear the body apart on spawn.
	if not ragdoll.ready_for_muscles():
		return

	balancer.move_input = move_input
	balancer.crouch = false
	balancer.aim_point = aim_point if aim_active else global_position + Vector2(facing * 120.0, 0.0)
	balancer.aim_active = true
	balancer.jump_queued = wants_jump
	wants_jump = false
	balancer.hold_target = Vector2.INF if weapon == null else balancer.hold_target
	balancer.update(delta)
	if balancer.is_getting_up():
		is_firing = false
	# Checkpoint pass: pull each part back towards its parent so the body keeps
	# its shape instead of folding into a puddle. Velocity-only, so it is still
	# physics doing the work -- and it stops the moment the body dies.
	balancer.apply_stiffness()
	if absf(balancer.facing) > 0.1 and signf(balancer.facing) != facing:
		facing = signf(balancer.facing)
		ragdoll.set_facing(facing)
	_muzzle_light.position = balancer.hand_position() - global_position


## Called by the world after the physics step so the visual body never droops
## into a puddle while alive (and never does while dead, where it should droop).
func post_physics(delta: float) -> void:
	if balancer != null and not is_dead:
		balancer.apply_stiffness()


# --------------------------------------------------------------------------
# weapons
# --------------------------------------------------------------------------
func equip(gun_name: String) -> Weapon:
	if weapon != null and is_instance_valid(weapon):
		weapon.drop()
	weapon = null
	var w: Weapon = Weapon.make(gun_name)
	if w == null:
		return null
	add_child(w)
	w.pick_up(self)
	weapon = w
	return w


func notify_fired(recoil: float) -> void:
	if _muzzle_light != null:
		_muzzle_light.energy = clampf(recoil * 0.08, 0.6, 2.4)
	if recoil > 55.0:
		_fx_shake(recoil * 0.10)


func _fx_shake(amount: float) -> void:
	if team == 0:
		var world := get_tree().current_scene
		if world != null and world.has_method("shake"):
			world.call("shake", amount)


func trigger_reload() -> void:
	wants_reload = true


func can_pick_up() -> bool:
	return not is_dead and weapon == null


func set_nearby_pickup(pickup: WeaponPickup) -> void:
	nearby_pickup = pickup
	# Bots (team != 0) grab guns on their own; the player has to press F.
	if auto_pickup and team != 0 and pickup != null and weapon == null:
		grab_pickup()


func clear_nearby_pickup(pickup: WeaponPickup) -> void:
	if nearby_pickup == pickup:
		nearby_pickup = null


func grab_pickup() -> void:
	if nearby_pickup == null or not is_instance_valid(nearby_pickup) or weapon != null:
		return
	var p := nearby_pickup
	nearby_pickup = null
	var w: Weapon = Weapon.make(p.gun_name)
	if w == null:
		return
	w.ammo = p.ammo if p.ammo > 0 else 1
	w.spare_mags = p.spare_mags
	add_child(w)
	w.pick_up(self)
	weapon = w
	Sfx.play("pickup", global_position, -2.0)
	p.take()


# --------------------------------------------------------------------------
# damage
# --------------------------------------------------------------------------
func _on_part_damaged(part: RigidBody2D, amount: float, is_head: bool) -> void:
	if is_dead:
		return
	if _hurt_cooldown <= 0.0:
		_hurt_cooldown = 0.08
		ragdoll.flash(Color(2.2, 0.7, 0.7), 0.55)
		var t := create_tween()
		t.tween_method(func(a: float) -> void: ragdoll.flash(Color(1, 1, 1), a), 0.55, 1.0, 0.18)
		if team == 0:
			_fx_shake(2.2)
	var world := get_tree().current_scene
	if world != null and world.has_method("add_hitstop"):
		world.call("add_hitstop", GameSettings.getv("hitstop") * (0.09 if is_head else 0.035))


func _on_joint_broken(child_name: String, world_pos: Vector2) -> void:
	if is_dead:
		return
	Sfx.play("gib", world_pos, -2.0)
	var world := get_tree().current_scene
	if world != null and world.has_method("blood"):
		world.call("blood", world_pos, Vector2(0, -1), 2.0)
	if child_name == "head" and GameSettings.getv("gibs") > 0.0:
		# A headshot that takes the head clean off is worth the fanfare.
		var world2 := get_tree().current_scene
		if world2 != null and world2.has_method("gib_burst"):
			world2.call("gib_burst", world_pos, 8)
		ragdoll.damage(400.0, ragdoll.head(), world_pos, 0.0)


func _on_ragdoll_died() -> void:
	if is_dead:
		return
	is_dead = true
	is_firing = false
	if weapon != null and is_instance_valid(weapon):
		weapon.drop(Vector2(randf_range(-40, 40), -50))
	weapon = null
	Sfx.play("death", ragdoll.center(), 0.0)
	var world := get_tree().current_scene
	if world != null and world.has_method("on_character_died"):
		world.call("on_character_died", self)
	died.emit(self)


## Direct damage entry (explosions, falls).
func take_damage(amount: float, from: Vector2, impulse := 0.0) -> void:
	if is_dead or ragdoll == null:
		return
	var torso: RigidBody2D = ragdoll.part("torso")
	ragdoll.damage(amount, torso, from, impulse)


func head_position() -> Vector2:
	if ragdoll == null or not is_instance_valid(ragdoll):
		return global_position
	var h := ragdoll.head()
	return h.global_position if h != null and is_instance_valid(h) else ragdoll.center()


func body_center() -> Vector2:
	if ragdoll == null or not is_instance_valid(ragdoll):
		return global_position
	return ragdoll.center()
