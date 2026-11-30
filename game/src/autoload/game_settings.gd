extends Node
## Runtime-tunable settings, plus the hand-editable key bindings.
##
## Values are read by the gameplay code every frame, so anything exposed here
## can also be wired to the in-game sliders (F1) or changed from the console.
## Nothing is persisted yet -- defaults are in [code]DEFAULTS[/code].

signal changed

## The live values. Name -> value; names are also the keys used by the UI.
var values: Dictionary = {
	# --- body ---
	"gravity": 980.0,
	"muscle_strength": 1.0,
	"joint_softness": 1.0,
	"self_collision": 0.0,
	# --- movement ---
	"move_speed": 170.0,
	"move_accel": 1500.0,
	"move_force": 1.0,
	"jump_speed": 420.0,
	"air_control": 0.45,
	"run_tilt": 1.0,
	# --- guns ---
	"damage_scale": 1.0,
	"recoil_scale": 1.0,
	"spread_scale": 1.0,
	"friendly_fire": 0.0,
	# --- feedback ---
	"screen_shake": 1.0,
	"hitstop": 1.0,
	"gibs": 1.0,
	"blood": 1.0,
	"slowmo_on_kill": 0.0,
	# --- audio ---
	"master_volume": 0.8,
	"sfx_volume": 0.9,
}

## Presentation defaults, not part of the tunable set.
const DEFAULTS := {
	"gravity": 980.0,
	"muscle_strength": 1.0,
	"joint_softness": 1.0,
	"self_collision": 0.0,
	"move_speed": 170.0,
	"move_accel": 1500.0,
	"move_force": 1.0,
	"jump_speed": 420.0,
	"air_control": 0.45,
	"run_tilt": 1.0,
	"damage_scale": 1.0,
	"recoil_scale": 1.0,
	"spread_scale": 1.0,
	"friendly_fire": 0.0,
	"screen_shake": 1.0,
	"hitstop": 1.0,
	"gibs": 1.0,
	"blood": 1.0,
	"slowmo_on_kill": 0.0,
	"master_volume": 0.8,
	"sfx_volume": 0.9,
}

const SENSITIVITY := 1.0

var debug_draw := false

const ACTION_KEYS := {
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"jump": [KEY_W, KEY_SPACE, KEY_UP],
	"crouch": [KEY_S, KEY_CTRL, KEY_DOWN],
	"fire": [KEY_Z, MOUSE_BUTTON_LEFT],
	"reload": [KEY_R],
	"interact": [KEY_F, KEY_E],
	"next_weapon": [KEY_Q],
	"prev_weapon": [KEY_TAB],
	"toggle_arms": [KEY_X],
	"toggle_debug": [KEY_F1],
	"toggle_gui": [KEY_F2],
	"restart": [KEY_F5],
	"slowmo": [KEY_SHIFT],
}


func _ready() -> void:
	_ensure_input_map()
	apply_audio()


func getv(key: String) -> float:
	return float(values.get(key, 0.0))


func setv(key: String, value: float) -> void:
	if not values.has(key):
		push_warning("GameSettings: unknown key '%s'" % key)
		return
	values[key] = value
	if key == "gravity":
		# Region gravity overrides the project default at runtime without a restart.
		var loop := Engine.get_main_loop()
		if loop is SceneTree:
			var ws := (loop as SceneTree).root.world_2d.space
			PhysicsServer2D.area_set_param(ws, PhysicsServer2D.AREA_PARAM_GRAVITY, value)
	if key.ends_with("volume"):
		apply_audio()
	changed.emit()


func reset() -> void:
	for k: Variant in DEFAULTS:
		values[k] = DEFAULTS[k]
	changed.emit()


func apply_audio() -> void:
	var master_db := linear_to_db(maxf(0.0001, getv("master_volume")))
	var sfx_db := linear_to_db(maxf(0.0001, getv("sfx_volume")))
	_ensure_bus("Master", master_db)
	_ensure_bus("Gunfire", sfx_db)
	_ensure_bus("Impact", sfx_db)
	_ensure_bus("Ambience", sfx_db * 0.6)


func _ensure_bus(bus_name: String, volume_db: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx == -1:
		if bus_name == "Master":
			idx = 0
		else:
			AudioServer.add_bus()
			idx = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, "Master")
	AudioServer.set_bus_volume_db(idx, volume_db)


# --------------------------------------------------------------------------
# Input: built in code so there is no fragile input map in project.godot.
# --------------------------------------------------------------------------
func _ensure_input_map() -> void:
	for action: Variant in ACTION_KEYS.keys():
		if not InputMap.has_action(str(action)):
			InputMap.add_action(str(action), 0.2)
	for action: Variant in ACTION_KEYS.keys():
		var keys: Array = ACTION_KEYS[action]
		for code: Variant in keys:
			var ev: InputEvent
			if code is int and code >= MOUSE_BUTTON_LEFT and code <= MOUSE_BUTTON_XBUTTON2:
				ev = InputEventMouseButton.new()
				(ev as InputEventMouseButton).button_index = int(code) as MouseButton
			else:
				ev = InputEventKey.new()
				(ev as InputEventKey).physical_keycode = int(code) as Key
			if not _has_event(str(action), ev):
				InputMap.action_add_event(str(action), ev)


func _has_event(action: String, ev: InputEvent) -> bool:
	for existing in InputMap.action_get_events(action):
		if existing.is_match(ev):
			return true
	return false
