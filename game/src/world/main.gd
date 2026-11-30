extends Node2D
## Game root: builds the level, spawns everyone, and owns the feedback bus.
##
## This node is the single place the rest of the game talks to for
## "something happened": shake, hitstop, blood, gibs, pickups, kills. Keeping it
## here means effects can be tuned in one file (and disabled from F1) without
## touching gameplay code.

const CHARACTER_SCRIPT := preload("res://src/actors/character.gd")
const PLAYER_CONTROLLER := preload("res://src/actors/player_controller.gd")
const BOT_BRAIN := preload("res://src/actors/bot_brain.gd")
const LEVEL_SCRIPT := preload("res://src/world/level.gd")
const HUD_SCRIPT := preload("res://src/ui/hud.gd")
const CAMERA_SCRIPT := preload("res://src/ui/shake_camera.gd")
const TUNING_SCRIPT := preload("res://src/ui/tuning_panel.gd")
const CLEANUP_SCRIPT := preload("res://src/world/debris_cleanup.gd")
const VISUAL_SCRIPT := preload("res://src/actors/character_visual.gd")
const PICKUP := preload("res://src/weapons/weapon_pickup.gd")

@export var enemy_count := 4
@export var dummy_count := 2
@export var auto_respawn := true

var level: Level
var camera: ShakeCamera
var hud: Hud
var tuning: TuningPanel
var cleanup: DebrisCleanup
var player: Character
var player_controller: PlayerController

var kills := 0
var deaths := 0
var _enemies: Array[Character] = []
var _dummies: Array[Character] = []
var _effects_root: Node2D
var _bg: ParallaxBackground


func _ready() -> void:
	_build_world()
	_spawn_everyone()
	_build_ui()
	_build_cleanup()
	_connect_settings()


# --------------------------------------------------------------------------
# world
# --------------------------------------------------------------------------
func _build_world() -> void:
	_bg = _build_background()
	add_child(_bg)

	var world := Node2D.new()
	world.name = "World"
	add_child(world)

	level = LEVEL_SCRIPT.new()
	level.name = "Level"
	world.add_child(level)
	level.load_level()

	_effects_root = Node2D.new()
	_effects_root.name = "Effects"
	_effects_root.z_index = 7
	_effects_root.process_mode = Node.PROCESS_MODE_ALWAYS   # keep FX alive during hitstop
	add_child(_effects_root)

	# Ambient light tint so the pixel art reads against the background.
	var tint := CanvasModulate.new()
	tint.color = Color(0.92, 0.94, 1.0)
	add_child(tint)


func _build_background() -> ParallaxBackground:
	var pb := ParallaxBackground.new()
	pb.name = "Parallax"
	var sky := ColorRect.new()
	sky.color = Color(0.06, 0.07, 0.11)
	sky.set_anchors_preset(Control.PRESET_FULL_RECT)
	pb.add_child(sky)

	var layers := [
		["city", 0.18, Vector2(0, -120), 1.4, 0.55],
		["city", 0.34, Vector2(70, -40), 2.0, 0.42],
		["fog", 0.55, Vector2(0, 120), 3.0, 0.7],
	]
	for spec in layers:
		var layer := ParallaxLayer.new()
		layer.motion_scale = Vector2(float(spec[1]), float(spec[1]) * 0.35)
		layer.motion_mirroring = Vector2(512 * float(spec[3]), 0)
		var spr := Sprite2D.new()
		spr.texture = load("res://assets/bg/%s.png" % str(spec[0]))
		spr.centered = false
		spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		spr.position = spec[2]
		spr.scale = Vector2(float(spec[3]), float(spec[3]))
		spr.modulate = Color(1, 1, 1, 1.0)
		layer.add_child(spr)
		pb.add_child(layer)
	return pb


# --------------------------------------------------------------------------
# actors
# --------------------------------------------------------------------------
func _spawn_everyone() -> void:
	# Player
	var spawn := level.player_spawn
	player = _make_character(spawn, 0, "rifle_black", true)
	if player != null:
		player_controller = PLAYER_CONTROLLER.new()
		player_controller.name = "Controller"
		player.add_child(player_controller)
		camera = CAMERA_SCRIPT.new()
		camera.name = "Camera"
		player.add_child(camera)
		camera.base_zoom = Vector2(2.0, 2.0)
		camera.zoom = camera.base_zoom
		camera.make_current()
		camera.follow(player)
		player_controller.setup(player, camera)

	# Enemies: staggered around the enemy spawn markers.
	var weapons := ["smg", "rifle_gray", "pistol", "lmg", "pdw", "rifle_orange"]
	var enemy_spawns := mini(maxi(enemy_count, 0), level.enemy_spawns.size())
	for i in enemy_spawns:
		var pos: Vector2 = level.enemy_spawns[i]
		var wname: String = weapons[i % weapons.size()]
		var e := _make_character(pos + Vector2(randf_range(-20, 20), 0), 1, wname, false)
		if e == null:
			continue
		var brain := BOT_BRAIN.new()
		brain.name = "Brain"
		e.add_child(brain)
		brain.setup(e)
		brain.reaction_time = randf_range(0.25, 0.55)
		brain.aim_error_deg = randf_range(4.0, 9.0)
		e.head_sprite = "head_2" if i % 2 == 0 else "head_3"
		if e.ragdoll != null and e.ragdoll.part("head") != null:
			var spr := e.ragdoll.part("head").get_node_or_null("sprite")
			if spr is Sprite2D:
				(spr as Sprite2D).texture = Ragdoll.part_texture(e.head_sprite)
		_enemies.append(e)

	# Dummies: unarmed ragdolls that just stand there (and fall over).
	var dummy_spawns := mini(maxi(dummy_count, 0), level.dummy_spawns.size())
	for i in dummy_spawns:
		var d := _make_character(level.dummy_spawns[i] + Vector2(randf_range(-30, 30), 0), 2, "", false)
		if d == null:
			continue
		d.health_max = 60.0
		if d.ragdoll != null:
			d.ragdoll.health_max = 60.0
			d.ragdoll.health = 60.0
		_dummies.append(d)

	# Guns on the floor.
	for i in level.gun_spawns.size():
		spawn_weapon_pickup(_random_gun(), level.gun_spawns[i] + Vector2(0, -6), -1, 4)


func _random_gun() -> String:
	var names: Array = Weapon.load_all().keys()
	return str(names[randi() % names.size()]) if not names.is_empty() else "rifle_black"


func _make_character(pos: Vector2, team: int, gun: String, is_player: bool) -> Character:
	var c: Character = CHARACTER_SCRIPT.new()
	c.team = team
	c.start_weapon = gun
	c.position = pos
	c.carrier_is_player = is_player
	if is_player:
		c.name = "Player"
	elif team == 1:
		c.name = "Enemy%d" % _enemies.size()
	else:
		c.name = "Dummy%d" % _dummies.size()
	add_child(c)
	var vis: CharacterVisual = VISUAL_SCRIPT.new()
	vis.setup(c)
	c.add_child(vis)
	return c


# --------------------------------------------------------------------------
# ui
# --------------------------------------------------------------------------
func _build_ui() -> void:
	hud = HUD_SCRIPT.new()
	hud.name = "HUD"
	add_child(hud)
	hud.bind_player(player)
	hud.set_kills(0)
	hud.show_banner("PHYSICS RAGDOLL ARENA", 2.4)

	tuning = TUNING_SCRIPT.new()
	tuning.name = "Tuning"
	add_child(tuning)
	tuning.bind_debug_character(player)
	tuning.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	tuning.position = Vector2(620, 8)


func _build_cleanup() -> void:
	cleanup = CLEANUP_SCRIPT.new()
	cleanup.name = "Cleanup"
	cleanup.kill_y = level.map_rect().end.y + 500.0
	add_child(cleanup)


func _connect_settings() -> void:
	GameSettings.changed.connect(_on_settings_changed)


func _on_settings_changed() -> void:
	if player != null and player.ragdoll != null:
		player.ragdoll.set_joint_softness(GameSettings.getv("joint_softness"))


# --------------------------------------------------------------------------
# feedback bus (called by weapons, projectiles, characters)
# --------------------------------------------------------------------------
func shake(amount: float) -> void:
	if camera != null:
		camera.add_trauma(amount / 10.0)


func add_hitstop(seconds: float) -> void:
	if camera != null:
		camera.add_hitstop(seconds)


func hitmarker(is_head: bool) -> void:
	if hud != null:
		hud.show_hitmarker(is_head)


func blood(pos: Vector2, dir: Vector2, power := 1.0) -> void:
	Fx.blood(_effects_root, pos, dir, power)


func spark(pos: Vector2, dir: Vector2, color := Color(1, 0.85, 0.4)) -> void:
	Fx.spark(_effects_root, pos, dir, color)


func impact_dust(pos: Vector2, normal: Vector2) -> void:
	Fx.dust(_effects_root, pos, normal)


func gib_burst(pos: Vector2, count: int) -> void:
	for i in count:
		Fx.gib(_effects_root, pos, Vector2(randf_range(-220, 220), randf_range(-320, -60)),
				Vector2(randf_range(1, 3), randf_range(1, 3)),
				Color(0.55, 0.06, 0.09), 12.0)


func spawn_weapon_pickup(
		gun_name: String, pos: Vector2, ammo: int, mags: int, vel := Vector2.ZERO
) -> void:
	if not Weapon.load_all().has(gun_name):
		return
	var p: WeaponPickup = PICKUP.create(gun_name, pos, ammo, mags, vel)
	add_child(p)
	p.drop_time()


func on_character_died(c: Character) -> void:
	# Detach the corpse so the dead body can stay in the world (and be shot,
	# shoved, gibbed) while its Character node goes away.
	_detach_corpse(c)
	if c.team == 1:
		kills += 1
		if hud != null:
			hud.set_kills(kills)
	if c == player:
		deaths += 1
		if camera != null and is_instance_valid(camera):
			camera.set_slowmo(1.0)
		if hud != null:
			hud.show_banner("YOU DIED  -  respawning", 2.0)
			hud.set_slowmo_note(false)
		if auto_respawn:
			get_tree().create_timer(2.2).timeout.connect(_respawn_player)
	elif c.team == 2:
		# A dummy was destroyed: put a fresh one back after a moment.
		get_tree().create_timer(4.0).timeout.connect(func() -> void: respawn_dummy(c))


## Turn a dead character into a free-standing ragdoll corpse + real gibs.
func _detach_corpse(c: Character) -> void:
	var r := c.ragdoll
	if r == null or not is_instance_valid(r):
		return
	if GameSettings.getv("gibs") > 0.0:
		for part_name in ["hand_n", "hand_f", "foot_n", "foot_f"]:
			if r.parts.has(part_name):
				r.break_joint(str(part_name), true)
	# The corpse is already torn apart by ragdoll.die(); it only needs to survive
	# its owner. Ragdoll stops processing on its own once its parent is freed, so
	# re-home it under the effects layer first.
	if r.get_parent() == c:
		r.reparent(_effects_root)
		r.top_level = false
		r.position = Vector2.ZERO


func respawn_dummy(old: Character) -> void:
	var idx := _dummies.find(old)
	var pos := level.player_spawn
	if idx >= 0 and idx < level.dummy_spawns.size():
		pos = level.dummy_spawns[idx]
	if is_instance_valid(old):
		old.queue_free()
	var d := _make_character(pos + Vector2(randf_range(-30, 30), 0), 2, "", false)
	if idx >= 0:
		_dummies[idx] = d


func _respawn_player() -> void:
	var spawn := level.player_spawn
	if player != null and is_instance_valid(player):
		var old := player
		player = null
		old.queue_free()
	var fresh := _make_character(spawn, 0, "rifle_black", true)
	player = fresh
	if tuning != null and is_instance_valid(tuning):
		tuning.bind_debug_character(player)
	player_controller = PLAYER_CONTROLLER.new()
	player_controller.name = "Controller"
	player.add_child(player_controller)
	camera = CAMERA_SCRIPT.new()
	camera.name = "Camera"
	player.add_child(camera)
	camera.base_zoom = Vector2(2.0, 2.0)
	camera.zoom = camera.base_zoom
	camera.make_current()
	player_controller.setup(player, camera)
	camera.follow(player)
	hud.bind_player(player)
	hud.show_banner("RESPAWNED", 1.0)


func respawn_character(c: Character) -> void:
	if c == null or not is_instance_valid(c) or not c.is_dead:
		return
	if c == player:
		_respawn_player()
		return
	var spawn := _nearest_spawn(c.body_center())
	var old_team := c.team
	var old_gun := c.start_weapon
	c.queue_free()
	var e := _make_character(spawn, old_team, old_gun, false)
	if old_team == 1:
		var brain := BOT_BRAIN.new()
		e.add_child(brain)
		brain.setup(e)
		_enemies.append(e)


func _nearest_spawn(pos: Vector2) -> Vector2:
	var best := level.player_spawn
	var best_d := INF
	for s in level.enemy_spawns:
		var d := pos.distance_to(s)
		if d < best_d:
			best_d = d
			best = s
	return best


# --------------------------------------------------------------------------
# global input
# --------------------------------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("restart"):
		get_tree().reload_current_scene()
	elif event.is_action_pressed("slowmo"):
		if camera != null:
			camera.set_slowmo(0.25 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	# Hold shift for slow motion; release to come back.
	if camera != null:
		camera.set_slowmo(0.25 if Input.is_action_pressed("slowmo") else 1.0)
