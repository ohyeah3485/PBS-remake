extends Node
## Small audio front-end: loads every WAV in res://assets/sfx once and
## plays them through pooled players, with random pitch so repeated shots do
## not sound machine-gunned. Also exposes the impact-dust/spark helpers' sounds.

const SFX_DIR := "res://assets/sfx"
const BUSES := {
	"shot_pistol": "Gunfire",
	"shot_rifle": "Gunfire",
	"shot_smg": "Gunfire",
	"shot_sniper": "Gunfire",
	"shot_heavy": "Gunfire",
	"dry_fire": "Gunfire",
	"reload": "Gunfire",
	"hit_flesh": "Impact",
	"hit_wall": "Impact",
	"hit_metal": "Impact",
	"headshot": "Impact",
	"gib": "Impact",
	"death": "Impact",
	"jump": "Ambience",
	"land": "Ambience",
	"step": "Ambience",
	"click": "Ambience",
	"spawn": "Ambience",
	"pickup": "Ambience",
	"whiz": "Ambience",
}

var _streams: Dictionary = {}
var _pool_2d: Array[AudioStreamPlayer2D] = []
var _pool_ui: Array[AudioStreamPlayer] = []
var _next_2d := 0
var _next_ui := 0
const POOL_SIZE := 24


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_all()
	for i in POOL_SIZE:
		var p := AudioStreamPlayer2D.new()
		p.max_distance = 1400.0
		p.attenuation = 1.4
		p.bus = "Impact"
		p.panning_strength = 0.7
		add_child(p)
		_pool_2d.append(p)
	for i in 6:
		var p2 := AudioStreamPlayer.new()
		add_child(p2)
		_pool_ui.append(p2)


func _load_all() -> void:
	var dir := DirAccess.open(SFX_DIR)
	if dir == null:
		push_warning("Sfx: missing %s (run tools/make_sfx.py)" % SFX_DIR)
		return
	for file in dir.get_files():
		if not file.ends_with(".wav"):
			continue
		var stream := load(SFX_DIR + "/" + file)
		if stream is AudioStreamWAV:
			(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
		_streams[file.get_basename()] = stream


## Play a sound at a world position. [param pitch_jitter] is a fraction, e.g.
## 0.09 gives +/-9% pitch variation.
func play(sound: String, position: Vector2, volume_db := 0.0, pitch_jitter := 0.08) -> void:
	if not _streams.has(sound):
		return
	var p := _pool_2d[_next_2d]
	_next_2d = (_next_2d + 1) % _pool_2d.size()
	p.stream = _streams[sound]
	p.global_position = position
	p.volume_db = volume_db
	p.pitch_scale = 1.0 + randf_range(-pitch_jitter, pitch_jitter)
	p.bus = str(BUSES.get(sound, "Impact"))
	p.play()


## Non-positional variant for UI and the local player's own body.
func play_ui(sound: String, volume_db := 0.0, pitch_jitter := 0.04) -> void:
	if not _streams.has(sound):
		return
	var p := _pool_ui[_next_ui]
	_next_ui = (_next_ui + 1) % _pool_ui.size()
	p.stream = _streams[sound]
	p.bus = str(BUSES.get(sound, "Ambience"))
	p.volume_db = volume_db
	p.pitch_scale = 1.0 + randf_range(-pitch_jitter, pitch_jitter)
	p.play()
