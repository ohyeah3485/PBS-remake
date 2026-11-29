class_name Hud
extends CanvasLayer
## In-game HUD. Drawn with Control nodes built in code (no theme files).
##
## Shows: health + segmented bar, equipped gun, ammo, reload state, kills,
## a crosshair, a hit marker, and a small control legend. Also owns the
## "[F] pick up" prompt and the death/respawn banner.

var player: Character

var _health_bar: ProgressBar
var _health_fill: StyleBoxFlat
var _gun_label: Label
var _ammo_label: Label
var _reload_bar: ProgressBar
var _kills_label: Label
var _status_label: Label
var _crosshair: Control
var _hitmarker: Control
var _hit_timer := 0.0
var _hit_was_head := false
var _prompt: Label
var _banner: Label
var _banner_timer := 0.0
var _legend: Label
var _warn: Label
var _warn_timer := 0.0


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# ---- health (bottom left) -------------------------------------------
	var health_box := VBoxContainer.new()
	health_box.position = Vector2(16, 466)
	health_box.custom_minimum_size = Vector2(250, 0)
	root.add_child(health_box)

	var h_row := HBoxContainer.new()
	health_box.add_child(h_row)
	var h_title := _label("VITALS", 11, Color(0.55, 0.9, 0.75))
	h_row.add_child(h_title)
	_status_label = _label("", 11, Color(1, 0.6, 0.4))
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h_row.add_child(_status_label)

	_health_bar = ProgressBar.new()
	_health_bar.custom_minimum_size = Vector2(250, 12)
	_health_bar.show_percentage = false
	_health_bar.min_value = 0
	_health_bar.max_value = 100
	_health_bar.value = 100
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.08, 0.09, 0.12, 0.9)
	bg.border_color = Color(0.3, 0.35, 0.4, 0.8)
	bg.set_border_width_all(1)
	_health_bar.add_theme_stylebox_override("background", bg)
	_health_fill = StyleBoxFlat.new()
	_health_fill.bg_color = Color(0.35, 0.95, 0.55)
	_health_bar.add_theme_stylebox_override("fill", _health_fill)
	health_box.add_child(_health_bar)

	# ---- weapon (bottom right) ------------------------------------------
	var gun_box := VBoxContainer.new()
	gun_box.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	gun_box.position = Vector2(700, 452)
	gun_box.custom_minimum_size = Vector2(244, 0)
	gun_box.alignment = BoxContainer.ALIGNMENT_END
	root.add_child(gun_box)
	_gun_label = _label("NO WEAPON", 13, Color(0.85, 0.9, 1.0))
	_gun_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	gun_box.add_child(_gun_label)
	_ammo_label = _label("--", 26, Color(1, 0.88, 0.45))
	_ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	gun_box.add_child(_ammo_label)
	_reload_bar = ProgressBar.new()
	_reload_bar.custom_minimum_size = Vector2(244, 6)
	_reload_bar.show_percentage = false
	_reload_bar.min_value = 0
	_reload_bar.max_value = 1
	_reload_bar.value = 0
	var rbg := StyleBoxFlat.new()
	rbg.bg_color = Color(0.1, 0.1, 0.12, 0.8)
	_reload_bar.add_theme_stylebox_override("background", rbg)
	var rfill := StyleBoxFlat.new()
	rfill.bg_color = Color(1, 0.7, 0.3)
	_reload_bar.add_theme_stylebox_override("fill", rfill)
	gun_box.add_child(_reload_bar)

	# ---- top bar ---------------------------------------------------------
	var top := HBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.position = Vector2(16, 10)
	top.custom_minimum_size = Vector2(928, 0)
	root.add_child(top)
	_kills_label = _label("KILLS 0", 13, Color(0.9, 0.95, 1.0))
	_kills_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_kills_label)
	var fps_hint := _label("F1 tune   F2 hud   R reload   Q/E cycle   F grab", 10, Color(0.55, 0.6, 0.7))
	fps_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(fps_hint)

	# ---- legend (top left, under the kills) ------------------------------
	_legend = _label("A/D move   Space jump   Mouse aim   LMB fire", 10, Color(0.5, 0.55, 0.65))
	_legend.position = Vector2(16, 30)
	root.add_child(_legend)

	# ---- warnings --------------------------------------------------------
	_warn = _label("", 12, Color(1, 0.45, 0.35))
	_warn.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_warn.position = Vector2(430, 430)
	root.add_child(_warn)

	# ---- pickup prompt ---------------------------------------------------
	_prompt = _label("[F] pick up", 12, Color(1, 0.9, 0.5))
	_prompt.set_anchors_preset(Control.PRESET_CENTER)
	_prompt.position = Vector2(452, 330)
	_prompt.visible = false
	root.add_child(_prompt)

	# ---- banner ----------------------------------------------------------
	_banner = _label("", 22, Color(1, 1, 1))
	_banner.set_anchors_preset(Control.PRESET_CENTER)
	_banner.position = Vector2(300, 220)
	_banner.custom_minimum_size = Vector2(360, 0)
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.visible = false
	root.add_child(_banner)

	# ---- crosshair -------------------------------------------------------
	_crosshair = Control.new()
	_crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.draw.connect(_draw_crosshair)
	root.add_child(_crosshair)

	_hitmarker = Control.new()
	_hitmarker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hitmarker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hitmarker.draw.connect(_draw_hitmarker)
	root.add_child(_hitmarker)


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 3)
	return l


func bind_player(p: Character) -> void:
	player = p


func set_kills(n: int) -> void:
	if _kills_label != null:
		_kills_label.text = "KILLS %d" % n


## Small note in the corner while time is slowed (the hint stays cheap).
func set_slowmo_note(active: bool) -> void:
	if _legend != null:
		_legend.text = "A/D move   Space jump   Mouse aim   LMB fire   Shift slow-mo" if active \
				else "A/D move   Space jump   Mouse aim   LMB fire"


func show_hitmarker(is_head: bool) -> void:
	_hit_timer = 0.18
	_hit_was_head = is_head


func set_prompt(text: String, visible_now: bool) -> void:
	if _prompt == null:
		return
	_prompt.text = text
	_prompt.visible = visible_now


func show_banner(text: String, seconds := 1.6) -> void:
	if _banner == null:
		return
	_banner.text = text
	_banner.visible = true
	_banner_timer = seconds


func warn(text: String, seconds := 1.2) -> void:
	if _warn == null:
		return
	_warn.text = text
	_warn_timer = seconds


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("toggle_gui"):
		for child in get_children():
			if child is Control:
				(child as Control).visible = not (child as Control).visible
	_hit_timer = maxf(0.0, _hit_timer - delta)
	_warn_timer = maxf(0.0, _warn_timer - delta)
	_banner_timer = maxf(0.0, _banner_timer - delta)
	if _banner != null:
		_banner.visible = _banner_timer > 0.0
	if _warn != null:
		_warn.visible = _warn_timer > 0.0
	_refresh()
	_hitmarker.queue_redraw()
	_crosshair.queue_redraw()


func _refresh() -> void:
	if player == null or not is_instance_valid(player):
		return
	var health := 0.0
	var armour := 0.0
	if player.ragdoll != null:
		health = player.ragdoll.health
		armour = player.ragdoll.armour
	var ratio := clampf(health / maxf(1.0, player.health_max), 0.0, 1.0)
	_health_bar.value = lerpf(_health_bar.value, ratio * 100.0, 0.25)
	_health_fill.bg_color = Color(0.95, 0.3, 0.3) if ratio < 0.3 else Color(0.35, 0.95, 0.55)
	if _status_label != null:
		if player.is_dead:
			_status_label.text = "DOWN"
		elif armour > 0.0:
			_status_label.text = "ARMOUR %.0f" % armour
		elif ratio < 0.3:
			_status_label.text = "CRITICAL"
		else:
			_status_label.text = ""

	var w := player.weapon
	if w != null and is_instance_valid(w) and w.data != null:
		_gun_label.text = w.display_name()
		if w.reloading:
			_ammo_label.text = "RELOADING"
			_reload_bar.value = 1.0 - (w._reload_timer / maxf(0.01, w.data.reload_time))
		else:
			_ammo_label.text = "%d / %d" % [w.ammo, w.data.mag]
			_reload_bar.value = 0.0
		if w.ammo == 0 and not w.reloading:
			_ammo_label.modulate = Color(1, 0.4, 0.4)
		else:
			_ammo_label.modulate = Color(1, 1, 1)
	else:
		_gun_label.text = "UNARMED"
		_ammo_label.text = "F to grab a gun   Q to cycle"
		_reload_bar.value = 0.0

	var prompt_visible := player.nearby_pickup != null and player.weapon == null and not player.is_dead
	set_prompt("[F] pick up", prompt_visible)


# --------------------------------------------------------------------------
# custom drawing
# --------------------------------------------------------------------------
func _mouse_pos() -> Vector2:
	return _crosshair.get_local_mouse_position()


func _draw_crosshair() -> void:
	if player == null or not is_instance_valid(player):
		return
	var p := _mouse_pos()
	var col := Color(1, 1, 1, 0.85)
	var gap := 4.0
	var arm := 5.0
	var spread := 0.0
	if player.weapon != null and player.weapon.data != null:
		spread = clampf(player.weapon.data.spread * GameSettings.getv("spread_scale") * 0.5, 0.0, 8.0)
		gap += spread
		if player.weapon.reloading:
			col = Color(1, 0.6, 0.3, 0.9)
	_crosshair.draw_line(p + Vector2(-gap - arm, 0), p + Vector2(-gap, 0), col, 1.5)
	_crosshair.draw_line(p + Vector2(gap, 0), p + Vector2(gap + arm, 0), col, 1.5)
	_crosshair.draw_line(p + Vector2(0, -gap - arm), p + Vector2(0, -gap), col, 1.5)
	_crosshair.draw_line(p + Vector2(0, gap), p + Vector2(0, gap + arm), col, 1.5)
	_crosshair.draw_circle(p, 1.0, col)


func _draw_hitmarker() -> void:
	if _hit_timer <= 0.0:
		return
	var p := _mouse_pos()
	var col := Color(1, 0.35, 0.25, _hit_timer / 0.18) if not _hit_was_head else Color(1, 0.9, 0.3, _hit_timer / 0.18)
	var r := 7.0
	for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		_hitmarker.draw_line(p + d * 3.0, p + d * r, col, 2.0)
