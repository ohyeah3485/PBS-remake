class_name AnimatedRig
extends Node2D
## A lightweight, animation-only hierarchy made from the character's cut sprites.
## Each child part is positioned at its authored joint anchor, so AnimationPlayer
## rotates the limb around the same pivots used by the original physics rig.

const RIG_PATH := "res://assets/char/rig.json"
const PART_TEX := "res://assets/char/part_%s.png"
const ROOT_PART := "pelvis"
const FAR_TINT := Color(0.62, 0.66, 0.82, 1.0)

@export var head_variant := "head"

var current_animation := ""
var _rig_root: Node2D
var _parts: Dictionary = {}
var _joint_pivots: Dictionary = {}
var _animation_player: AnimationPlayer


func _ready() -> void:
	if not _build_rig():
		return
	_build_animations()
	play_animation("idle", 0.0)


func _build_rig() -> bool:
	var rig_data := _load_rig_data()
	if rig_data.is_empty():
		return false
	var part_defs: Dictionary = Dictionary(rig_data.get("parts", {}))
	var draw_order: Array = Array(rig_data.get("draw_order", []))
	var draw_index: Dictionary = {}
	for i in draw_order.size():
		draw_index[str(draw_order[i])] = i
	if not part_defs.has(ROOT_PART):
		push_error("AnimatedRig: rig has no pelvis root")
		return false

	_rig_root = Node2D.new()
	_rig_root.name = "Rig"
	add_child(_rig_root)

	var root_meta: Dictionary = Dictionary(part_defs[ROOT_PART])
	var root_part := _make_part_visual(ROOT_PART, root_meta, draw_index)
	root_part.position = _rest_position(root_meta)
	_rig_root.add_child(root_part)
	_parts[ROOT_PART] = root_part

	# rig.json stores joints in parent-before-child order. The pending pass also
	# tolerates a different order if the rig is edited later.
	var pending: Array = Array(rig_data.get("joints", []))
	while not pending.is_empty():
		var unresolved: Array = []
		var made_progress := false
		for joint_value in pending:
			var joint_def: Dictionary = Dictionary(joint_value)
			var parent_name := str(joint_def.get("parent", ""))
			var child_name := str(joint_def.get("child", ""))
			if not _parts.has(parent_name):
				unresolved.append(joint_def)
				continue
			if _parts.has(child_name) or not part_defs.has(child_name):
				continue

			var parent_meta: Dictionary = Dictionary(part_defs[parent_name])
			var child_meta: Dictionary = Dictionary(part_defs[child_name])
			var pivot := Node2D.new()
			pivot.name = "joint_" + child_name
			pivot.position = _anchor_offset(
					parent_meta, str(joint_def.get("parent_anchor", "")))
			var child_part := _make_part_visual(child_name, child_meta, draw_index)
			child_part.position = -_anchor_offset(
					child_meta, str(joint_def.get("child_anchor", "")))
			_parts[parent_name].add_child(pivot)
			pivot.add_child(child_part)
			_parts[child_name] = child_part
			_joint_pivots[child_name] = pivot
			made_progress = true

		if not made_progress:
			push_error("AnimatedRig: could not connect all joints in rig.json")
			return false
		pending = unresolved

	for part_name_value in draw_order:
		var part_name := str(part_name_value)
		if not _parts.has(part_name):
			push_error("AnimatedRig: part '%s' is not connected" % part_name)
			return false
	return true


func _load_rig_data() -> Dictionary:
	var file := FileAccess.open(RIG_PATH, FileAccess.READ)
	if file == null:
		push_error("AnimatedRig: cannot open " + RIG_PATH)
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		return parsed
	push_error("AnimatedRig: invalid rig data in " + RIG_PATH)
	return {}


func _rest_position(meta: Dictionary) -> Vector2:
	var rest: Array = Array(meta.get("rest", [0.0, 0.0]))
	return Vector2(float(rest[0]), float(rest[1]))


func _anchor_offset(meta: Dictionary, anchor_name: String) -> Vector2:
	var size: Array = Array(meta.get("size", [0, 0]))
	var anchors: Dictionary = Dictionary(meta.get("anchors", {}))
	if not anchors.has(anchor_name):
		push_error("AnimatedRig: missing anchor '%s'" % anchor_name)
		return Vector2.ZERO
	var anchor: Array = Array(anchors[anchor_name])
	return Vector2(
		float(anchor[0]) - float(size[0]) * 0.5 + 0.5,
		float(anchor[1]) - float(size[1]) * 0.5 + 0.5
	)


func _make_part_visual(part_name: String, meta: Dictionary,
		draw_index: Dictionary) -> Node2D:
	var part := Node2D.new()
	part.name = "part_" + part_name
	var sprite := Sprite2D.new()
	sprite.name = "sprite"
	var texture_name := head_variant if part_name == "head" else part_name
	var texture: Texture2D = load(PART_TEX % texture_name)
	sprite.texture = texture
	sprite.centered = true
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.modulate = FAR_TINT if bool(meta.get("far", false)) else Color.WHITE
	sprite.z_index = int(draw_index.get(part_name, 0))
	sprite.z_as_relative = false
	part.add_child(sprite)
	return part


func _build_animations() -> void:
	_animation_player = AnimationPlayer.new()
	_animation_player.name = "AnimationPlayer"
	_animation_player.root_node = NodePath("..")
	add_child(_animation_player)

	var library: AnimationLibrary = _animation_player.get_animation_library("")
	library.add_animation("idle", _make_clip(2.0, true, {
		"abdomen": [[0.0, 0.0], [0.5, 0.025], [1.0, 0.0], [1.5, -0.025], [2.0, 0.0]],
		"torso": [[0.0, 0.0], [1.0, -0.025], [2.0, 0.0]],
		"head": [[0.0, 0.0], [1.0, 0.025], [2.0, 0.0]],
		"uarm_n": [[0.0, 0.0], [1.0, 0.02], [2.0, 0.0]],
		"uarm_f": [[0.0, 0.0], [1.0, 0.02], [2.0, 0.0]],
	}))
	library.add_animation("walk", _make_clip(0.7, true, {
		"abdomen": [[0.0, 0.0], [0.175, -0.035], [0.35, 0.0], [0.525, 0.035], [0.7, 0.0]],
		"torso": [[0.0, 0.04], [0.35, 0.02], [0.7, 0.04]],
		"thigh_n": [[0.0, -0.48], [0.175, 0.0], [0.35, 0.48], [0.525, 0.0], [0.7, -0.48]],
		"thigh_f": [[0.0, 0.48], [0.175, 0.0], [0.35, -0.48], [0.525, 0.0], [0.7, 0.48]],
		"shin_n": [[0.0, 0.05], [0.175, 0.62], [0.35, 0.05], [0.525, 0.05], [0.7, 0.05]],
		"shin_f": [[0.0, 0.62], [0.175, 0.05], [0.35, 0.05], [0.525, 0.62], [0.7, 0.62]],
		"foot_n": [[0.0, 0.04], [0.175, -0.22], [0.35, 0.04], [0.525, 0.12], [0.7, 0.04]],
		"foot_f": [[0.0, -0.22], [0.175, 0.04], [0.35, 0.12], [0.525, 0.04], [0.7, -0.22]],
		"uarm_n": [[0.0, 0.28], [0.35, -0.28], [0.7, 0.28]],
		"uarm_f": [[0.0, -0.28], [0.35, 0.28], [0.7, -0.28]],
		"farm_n": [[0.0, 0.15], [0.35, 0.3], [0.7, 0.15]],
		"farm_f": [[0.0, 0.3], [0.35, 0.15], [0.7, 0.3]],
	}))
	library.add_animation("jump", _make_clip(0.34, false, {
		"abdomen": [[0.0, 0.0], [0.16, -0.08], [0.34, -0.08]],
		"torso": [[0.0, 0.0], [0.16, -0.12], [0.34, -0.12]],
		"head": [[0.0, 0.0], [0.16, 0.06], [0.34, 0.06]],
		"thigh_n": [[0.0, 0.0], [0.16, -0.38], [0.34, -0.32]],
		"thigh_f": [[0.0, 0.0], [0.16, -0.38], [0.34, -0.32]],
		"shin_n": [[0.0, 0.05], [0.16, 0.78], [0.34, 0.72]],
		"shin_f": [[0.0, 0.05], [0.16, 0.78], [0.34, 0.72]],
		"foot_n": [[0.0, 0.0], [0.16, -0.16], [0.34, -0.16]],
		"foot_f": [[0.0, 0.0], [0.16, -0.16], [0.34, -0.16]],
		"uarm_n": [[0.0, 0.0], [0.16, -0.72], [0.34, -0.72]],
		"uarm_f": [[0.0, 0.0], [0.16, -0.82], [0.34, -0.82]],
		"farm_n": [[0.0, 0.0], [0.16, 0.25], [0.34, 0.25]],
		"farm_f": [[0.0, 0.0], [0.16, 0.25], [0.34, 0.25]],
	}))
	library.add_animation("fall", _make_clip(0.8, true, {
		"abdomen": [[0.0, -0.04], [0.4, -0.06], [0.8, -0.04]],
		"torso": [[0.0, -0.08], [0.4, -0.1], [0.8, -0.08]],
		"thigh_n": [[0.0, -0.25], [0.4, -0.18], [0.8, -0.25]],
		"thigh_f": [[0.0, -0.25], [0.4, -0.18], [0.8, -0.25]],
		"shin_n": [[0.0, 0.45], [0.4, 0.5], [0.8, 0.45]],
		"shin_f": [[0.0, 0.45], [0.4, 0.5], [0.8, 0.45]],
		"uarm_n": [[0.0, -0.45], [0.4, -0.35], [0.8, -0.45]],
		"uarm_f": [[0.0, -0.55], [0.4, -0.45], [0.8, -0.55]],
	}))
	library.add_animation("land", _make_clip(0.22, false, {
		"abdomen": [[0.0, -0.06], [0.1, 0.055], [0.22, 0.0]],
		"torso": [[0.0, -0.03], [0.1, 0.04], [0.22, 0.0]],
		"thigh_n": [[0.0, -0.2], [0.1, 0.08], [0.22, 0.0]],
		"thigh_f": [[0.0, -0.2], [0.1, 0.08], [0.22, 0.0]],
		"shin_n": [[0.0, 0.58], [0.1, 0.14], [0.22, 0.0]],
		"shin_f": [[0.0, 0.58], [0.1, 0.14], [0.22, 0.0]],
	}))


func _make_clip(length: float, looping: bool, tracks: Dictionary) -> Animation:
	var clip := Animation.new()
	clip.length = length
	clip.loop_mode = Animation.LOOP_LINEAR if looping else Animation.LOOP_NONE
	for child_name_value in _joint_pivots.keys():
		var child_name := str(child_name_value)
		var pivot: Node2D = _joint_pivots[child_name]
		var track := clip.add_track(Animation.TYPE_VALUE)
		var path := str(get_path_to(pivot)) + ":rotation"
		clip.track_set_path(track, NodePath(path))
		clip.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
		var keys: Array = Array(tracks.get(child_name, [
			[0.0, 0.0], [length, 0.0],
		]))
		for key_value in keys:
			var key: Array = Array(key_value)
			clip.track_insert_key(track, float(key[0]), float(key[1]))
	return clip


func play_animation(animation_name: String, blend_time := 0.12) -> void:
	if _animation_player == null or current_animation == animation_name:
		return
	if not _animation_player.has_animation(animation_name):
		return
	current_animation = animation_name
	_animation_player.play(animation_name, blend_time)


func set_facing(direction: float) -> void:
	if absf(direction) < 0.01:
		return
	var horizontal_scale := absf(scale.x)
	scale.x = horizontal_scale * signf(direction)
