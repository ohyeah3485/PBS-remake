extends Node2D
## A physics-free preview for the segmented character rig and its keyframed clips.

const ANIMATED_RIG := preload("res://src/actors/animated_rig.gd")
const SHOOTER_SCENE := "res://scenes/main.tscn"

const FLOOR_Y := 420.0
const WALK_SPEED := 112.0
const GRAVITY := 900.0
const JUMP_SPEED := -330.0
const LEFT_LIMIT := 128.0
const RIGHT_LIMIT := 832.0

var actor: AnimatedRig
var _vertical_speed := 0.0
var _grounded := true
var _land_timer := 0.0
var _returning := false
var _clip_label: Label


func _ready() -> void:
	actor = ANIMATED_RIG.new()
	actor.name = "AnimatedCharacter"
	actor.position = Vector2(480.0, FLOOR_Y)
	actor.scale = Vector2(4.0, 4.0)
	add_child(actor)
	_build_hud()
	queue_redraw()


func _process(delta: float) -> void:
	if Input.is_key_pressed(KEY_ESCAPE):
		if not _returning:
			_returning = true
			get_tree().change_scene_to_file(SHOOTER_SCENE)
		return

	var axis := Input.get_axis("move_left", "move_right")
	if absf(axis) > 0.05:
		actor.position.x = clampf(
				actor.position.x + axis * WALK_SPEED * delta,
				LEFT_LIMIT, RIGHT_LIMIT)
		actor.set_facing(axis)

	if _grounded and Input.is_action_just_pressed("jump"):
		_vertical_speed = JUMP_SPEED
		_grounded = false
		_land_timer = 0.0

	if not _grounded:
		_vertical_speed += GRAVITY * delta
		actor.position.y += _vertical_speed * delta
		if actor.position.y >= FLOOR_Y:
			actor.position.y = FLOOR_Y
			_vertical_speed = 0.0
			_grounded = true
			_land_timer = 0.22

	if _land_timer > 0.0 and _grounded:
		actor.play_animation("land")
		_land_timer = maxf(0.0, _land_timer - delta)
	elif _grounded:
		actor.play_animation("walk" if absf(axis) > 0.05 else "idle")
	else:
		actor.play_animation("jump" if _vertical_speed < 0.0 else "fall")

	_clip_label.text = "CLIP  " + actor.current_animation.to_upper()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, Vector2(960.0, 540.0)), Color(0.035, 0.045, 0.07))
	draw_rect(Rect2(Vector2(0.0, FLOOR_Y), Vector2(960.0, 120.0)), Color(0.055, 0.075, 0.10))
	for x in range(0, 961, 32):
		draw_line(Vector2(x, FLOOR_Y), Vector2(x, 540), Color(0.10, 0.14, 0.17), 1.0)
	draw_line(Vector2(0.0, FLOOR_Y), Vector2(960.0, FLOOR_Y), Color(0.30, 0.9, 0.68), 2.0)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "AnimationLabHUD"
	layer.layer = 10
	add_child(layer)

	var title := Label.new()
	title.position = Vector2(26.0, 20.0)
	title.text = "ANIMATION LAB"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", Color(0.4, 1.0, 0.75))
	layer.add_child(title)

	var hint := Label.new()
	hint.position = Vector2(28.0, 54.0)
	hint.text = "A / D or arrows: walk    Space / W: jump    Esc: return to shooter"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color(0.78, 0.84, 0.92))
	layer.add_child(hint)

	_clip_label = Label.new()
	_clip_label.position = Vector2(28.0, 82.0)
	_clip_label.text = "CLIP  IDLE"
	_clip_label.add_theme_font_size_override("font_size", 12)
	_clip_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.38))
	layer.add_child(_clip_label)

	var footer := Label.new()
	footer.position = Vector2(28.0, 510.0)
	footer.text = "Keyframed sprite rig  |  no physics bodies in this scene"
	footer.add_theme_font_size_override("font_size", 11)
	footer.add_theme_color_override("font_color", Color(0.5, 0.58, 0.67))
	layer.add_child(footer)
