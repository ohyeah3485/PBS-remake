class_name CharacterVisual
extends Node2D
## Draws the HUD extras that live in the world: the aim laser and the
## "who am I" arrow above the player. Kept separate from Character so the
## physics side stays clean.

var character: Character
var show_laser := true
var laser_color := Color(1.0, 0.25, 0.2, 0.35)
var _arrow_t := 0.0


func setup(c: Character) -> void:
	character = c
	z_index = 9


func _physics_process(delta: float) -> void:
	_arrow_t += delta
	queue_redraw()


func _draw() -> void:
	if character == null or not is_instance_valid(character) or character.is_dead:
		return
	if character.carrier_is_player and show_laser and character.balancer != null:
		_draw_laser()
	if character.carrier_is_player:
		_draw_marker()


func _draw_laser() -> void:
	var from: Vector2 = character.balancer.hand_position()
	var aim := character.aim_point
	var dir := (aim - from)
	if dir.length() < 4.0:
		return
	dir = dir.normalized()
	var space := get_world_2d().direct_space_state
	var q := PhysicsRayQueryParameters2D.create(from, from + dir * 900.0, 1)
	var hit := space.intersect_ray(q)
	var to := aim
	if not hit.is_empty():
		to = hit.get("position", aim)
	# thin fading line
	draw_line(from - global_position, to - global_position, laser_color, 1.0)


func _draw_marker() -> void:
	var head := character.head_position()
	var local := head - global_position + Vector2(0, -16)
	var bob := sin(_arrow_t * 4.0) * 1.5
	var p := local + Vector2(0, bob)
	var col := Color(0.4, 1.0, 0.7, 0.9)
	draw_polyline(PackedVector2Array([
		p + Vector2(-4, 0), p + Vector2(0, 5), p + Vector2(4, 0)
	]), col, 1.5)
