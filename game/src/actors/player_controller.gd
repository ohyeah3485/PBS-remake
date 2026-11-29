class_name PlayerController
extends Node
## Reads the keyboard and mouse and writes the [Character]'s intent.
##
## Deliberately thin: it converts input into move_input / is_firing /
## aim_point. Everything physical happens in [Balancer], so the same ragdoll
## responds identically when a bot drives it.

var character: Character
var camera: Camera2D


func _ready() -> void:
	process_priority = 10


func setup(c: Character, cam: Camera2D) -> void:
	character = c
	camera = cam


func _unhandled_input(event: InputEvent) -> void:
	if character == null:
		return
	if event.is_action_pressed("interact"):
		if character.nearby_pickup != null:
			character.grab_pickup()
		elif character.weapon != null:
			character.weapon.drop(character.body_center())
			character.weapon = null
	elif event.is_action_pressed("next_weapon"):
		cycle_weapon(1)
	elif event.is_action_pressed("prev_weapon"):
		cycle_weapon(-1)
	elif event.is_action_pressed("toggle_arms"):
		if character.balancer != null:
			character.balancer.arms_enabled = not character.balancer.arms_enabled


func _input(event: InputEvent) -> void:
	# The mouse wheel cycles guns too.
	if character == null or not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		cycle_weapon(-1)
	elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		cycle_weapon(1)


func cycle_weapon(dir: int) -> void:
	## Cycle the guns that are lying around (nearest first) -- a quick way to
	## try every weapon in the demo without hunting for pickups.
	if character == null:
		return
	var all: Array = Weapon.load_all().keys()
	if all.is_empty():
		return
	var current := ""
	if character.weapon != null and character.weapon.data != null:
		current = character.weapon.data.name
	var idx := all.find(current)
	idx = posmod(idx + dir, all.size())
	character.equip(str(all[idx]))


func _process(_delta: float) -> void:
	if character == null:
		return
	# Move input
	character.move_input = Input.get_axis("move_left", "move_right")

	# Aim point: in the world, via the camera transform (handles zoom + shake).
	var mouse := character.get_viewport().get_mouse_position()
	var world_mouse := mouse
	if camera != null:
		world_mouse = camera.screen_to_world(mouse)
	character.aim_point = world_mouse
	character.aim_active = true

	# Fire is edge-triggered here; automatic weapons re-fire while held.
	character.is_firing = Input.is_action_pressed("fire")

	if Input.is_action_just_pressed("jump"):
		character.wants_jump = true
	if Input.is_action_just_pressed("reload"):
		character.trigger_reload()

	# Walking in the opposite direction from the aim mirrors the art.
	var facing := 1.0
	if absf(character.move_input) > 0.1:
		facing = signf(character.move_input)
	elif camera != null:
		facing = signf(world_mouse.x - character.body_center().x)
	if facing != 0.0 and character.ragdoll != null:
		character.ragdoll.set_facing(facing)
