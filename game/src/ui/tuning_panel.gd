class_name TuningPanel
extends PanelContainer
## F1 panel: every gameplay constant as a live slider.
##
## This is the point of the project -- physics games live or die on feel, so
## every muscle, gun and camera value is exposed here while the game runs.
## Values write straight into [GameSettings] and are re-read by the physics
## code every frame.

signal closed

const GROUPS := [
	["Body", [
		["gravity", 0.0, 2000.0, 10.0],
		["muscle_strength", 0.0, 3.0, 0.05],
		["joint_softness", 0.0, 3.0, 0.05],
	]],
	["Movement", [
		["move_speed", 0.0, 400.0, 5.0],
		["move_accel", 0.0, 4000.0, 25.0],
		["move_force", 0.0, 3.0, 0.05],
		["jump_speed", 0.0, 900.0, 10.0],
		["air_control", 0.0, 1.5, 0.05],
		["run_tilt", 0.0, 2.0, 0.05],
	]],
	["Guns", [
		["damage_scale", 0.0, 4.0, 0.05],
		["recoil_scale", 0.0, 4.0, 0.05],
		["spread_scale", 0.0, 4.0, 0.05],
	]],
	["Feedback", [
		["screen_shake", 0.0, 2.0, 0.05],
		["hitstop", 0.0, 3.0, 0.05],
		["gibs", 0.0, 1.0, 0.1],
		["blood", 0.0, 1.0, 0.1],
	]],
	["Audio", [
		["master_volume", 0.0, 1.0, 0.02],
		["sfx_volume", 0.0, 1.0, 0.02],
	]],
]

var debug_character: Character
var _rows: Dictionary = {}   # key -> {slider, value label}
var _recovery_readout: Label


func _ready() -> void:
	name = "TuningPanel"
	visible = false
	set_process_unhandled_input(true)
	z_index = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	custom_minimum_size = Vector2(320, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()


func _build() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.09, 0.92)
	style.border_color = Color(0.25, 0.9, 0.6, 0.8)
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(10)
	add_theme_stylebox_override("panel", style)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 3)
	add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.text = "TUNING  (F1)"
	title.add_theme_color_override("font_color", Color(0.4, 1.0, 0.75))
	header.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var reset := Button.new()
	reset.text = "RESET"
	reset.pressed.connect(_on_reset)
	header.add_child(reset)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 400)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 2)
	scroll.add_child(list)

	for group in GROUPS:
		var glabel := Label.new()
		glabel.text = str(group[0]).to_upper()
		glabel.add_theme_color_override("font_color", Color(0.6, 0.75, 0.95))
		glabel.add_theme_font_size_override("font_size", 11)
		list.add_child(glabel)
		for spec in group[1]:
			list.add_child(_make_row(str(spec[0]), float(spec[1]), float(spec[2]), float(spec[3])))

	var hint := Label.new()
	hint.text = "Sliders change the game live. F1 closes."
	hint.add_theme_color_override("font_color", Color(0.6, 0.65, 0.7))
	hint.add_theme_font_size_override("font_size", 10)
	root.add_child(hint)

	_recovery_readout = Label.new()
	_recovery_readout.text = "Recovery diagnostics: waiting for player."
	_recovery_readout.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_recovery_readout.custom_minimum_size = Vector2(300, 32)
	_recovery_readout.add_theme_color_override("font_color", Color(0.75, 0.9, 1.0))
	_recovery_readout.add_theme_font_size_override("font_size", 10)
	root.add_child(_recovery_readout)


func _make_row(key: String, lo: float, hi: float, step: float) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	var top := HBoxContainer.new()
	var name_label := Label.new()
	name_label.text = key.replace("_", " ")
	name_label.add_theme_font_size_override("font_size", 11)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(name_label)
	var value_label := Label.new()
	value_label.text = "%.2f" % GameSettings.getv(key)
	value_label.add_theme_color_override("font_color", Color(1, 0.86, 0.4))
	value_label.add_theme_font_size_override("font_size", 11)
	top.add_child(value_label)
	box.add_child(top)
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = GameSettings.getv(key)
	slider.custom_minimum_size = Vector2(0, 12)
	slider.value_changed.connect(func(v: float) -> void:
		GameSettings.setv(key, v)
		value_label.text = "%.2f" % v)
	box.add_child(slider)
	_rows[key] = {"slider": slider, "label": value_label}
	return box


func _on_reset() -> void:
	GameSettings.reset()
	refresh()


func refresh() -> void:
	for key in _rows:
		var row: Dictionary = _rows[key]
		var v := GameSettings.getv(str(key))
		(row["slider"] as HSlider).set_value_no_signal(v)
		(row["label"] as Label).text = "%.2f" % v


func bind_debug_character(character: Character) -> void:
	debug_character = character
	_refresh_recovery_readout()


func _process(_delta: float) -> void:
	if visible:
		_refresh_recovery_readout()


func _refresh_recovery_readout() -> void:
	if _recovery_readout == null:
		return
	if debug_character == null or not is_instance_valid(debug_character):
		_recovery_readout.text = "Recovery diagnostics: no live player."
		return
	if debug_character.balancer == null:
		_recovery_readout.text = "Recovery diagnostics: Balancer not initialized."
		return
	_recovery_readout.text = debug_character.balancer.recovery_debug_text()


func toggle() -> void:
	visible = not visible
	if visible:
		refresh()
		_refresh_recovery_readout()
	else:
		closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		toggle()
		get_viewport().set_input_as_handled()
