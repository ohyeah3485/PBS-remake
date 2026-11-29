class_name Level
extends Node2D
## Builds the playable level from a plain-text map (game/maps/arena.txt).
##
## One character = one 16x16 tile:
##
##   #  solid ground/rock          =  metal platform
##   C  crate (destructible-ish)   H  hazard stripe (solid)
##   .  empty                      P  player spawn
##   E  enemy spawn                G  gun pickup (random)
##   D  dummy target (ragdoll, no weapon, respawns)
##   |  ladder (climbable-ish: just visual + weak friction)
##
## Tiles become one merged [StaticBody2D] per row-run, so a 200x60 map costs a
## handful of collision shapes instead of thousands. The visuals come from a
## single [TileMapLayer] built at runtime from game/assets/map/tiles.png, so
## there is no .tscn to keep in sync with the art.

const MAP_PATH := "res://maps/arena.txt"
const TILES_PNG := "res://assets/map/tiles.png"
const TILES_JSON := "res://assets/map/tiles.json"
const TILE := 16

## Ladders are decorative for now (no climbing yet), so they are not solid.
const SOLID := "#=CH"
const TILE_FOR := {
	"#": "ground",
	"=": "metal",
	"C": "crate",
	"H": "hazard",
	"|": "ladder",
	"G": "ground",
	"P": "ground",
	"E": "ground",
	"D": "ground",
	".": "",
}

var rows: Array[String] = []
var width := 0
var height := 0
var player_spawn := Vector2.ZERO
var enemy_spawns: Array[Vector2] = []
var dummy_spawns: Array[Vector2] = []
var gun_spawns: Array[Vector2] = []

var tileset: TileSet
var layer: TileMapLayer
var solids: StaticBody2D

var _tile_columns: Array = []
var _tile_source_id := 0


func load_level(path := MAP_PATH) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Level: cannot open " + path)
		return
	rows.clear()
	for line in f.get_as_text().split("\n"):
		var l := line.replace("\r", "")
		if l.strip_edges() == "" or l.begins_with(";"):
			continue
		rows.append(l)
	height = rows.size()
	width = 0
	for r in rows:
		width = maxi(width, r.length())
	_build_tileset()
	_paint_tiles()
	_build_collision()
	_collect_spawns()


func map_rect() -> Rect2:
	return Rect2(0, 0, width * TILE, height * TILE)


# --------------------------------------------------------------------------
# tileset built in code from the generated sheet
# --------------------------------------------------------------------------
func _build_tileset() -> void:
	var names: Array = []
	var columns: Array = []
	var f := FileAccess.open(TILES_JSON, FileAccess.READ)
	if f != null:
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		if parsed is Dictionary:
			columns = (parsed as Dictionary).get("columns", [])
	for n in columns:
		names.append(str(n))

	var tex: Texture2D = load(TILES_PNG)
	tileset = TileSet.new()
	tileset.tile_size = Vector2i(TILE, TILE)
	# Collision comes from the merged runs in _build_collision(), not from the
	# tilemap itself -- one StaticBody2D with ~50 shapes beats 2000 tile shapes.
	var source := TileSetAtlasSource.new()
	source.texture = tex
	source.texture_region_size = Vector2i(TILE, TILE)
	var count := maxi(1, names.size())
	for i in count:
		source.create_tile(Vector2i(i, 0))
	tileset.add_source(source, 0)
	_tile_columns = names
	_tile_source_id = 0


func _paint_tiles() -> void:
	layer = TileMapLayer.new()
	layer.name = "Tiles"
	layer.tile_set = tileset
	layer.z_index = 0
	add_child(layer)
	for y in height:
		var row := rows[y]
		for x in row.length():
			var ch := row[x]
			var tile_name: String = TILE_FOR.get(ch, "")
			if tile_name == "":
				continue
			var idx := _tile_columns.find(tile_name)
			if idx < 0:
				continue
			# Only the top-most tile of a solid column gets the "grass" cap.
			var col := idx
			if ch == "#" and not _is_solid_char(_char_at(x, y - 1)):
				var top_idx := _tile_columns.find("ground_top")
				if top_idx >= 0:
					col = top_idx
			layer.set_cell(Vector2i(x, y), _tile_source_id, Vector2i(col, 0))


func _char_at(x: int, y: int) -> String:
	if y < 0 or y >= rows.size():
		return "."
	var row := rows[y]
	if x < 0 or x >= row.length():
		return "."
	return row[x]


func _is_solid_char(ch: String) -> bool:
	return SOLID.contains(ch)


# --------------------------------------------------------------------------
# collision: merge horizontal runs per row
# --------------------------------------------------------------------------
func _build_collision() -> void:
	solids = StaticBody2D.new()
	solids.name = "Solids"
	solids.collision_layer = 1
	solids.collision_mask = 0
	add_child(solids)
	for y in height:
		var row := rows[y]
		var run_start := -1
		for x in row.length() + 1:
			var solid := x < row.length() and _is_solid_char(row[x])
			if solid and run_start < 0:
				run_start = x
			elif not solid and run_start >= 0:
				_add_run(run_start, x, y)
				run_start = -1
	# World bounds: a floor far below and walls at the edges, so nothing that
	# gets thrown off the map falls forever.
	_add_bounds()


func _add_run(x0: int, x1: int, y: int) -> void:
	var w := float(x1 - x0) * TILE
	var cs := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(w, float(TILE))
	cs.shape = rect
	cs.position = Vector2(float(x0) * TILE + w * 0.5, float(y) * TILE + TILE * 0.5)
	solids.add_child(cs)


func _add_bounds() -> void:
	var bottom := float(height * TILE) + 220.0
	for spec in [
		[Vector2(-40, bottom - 20), Vector2(80, 40)],                       # floor
		[Vector2(float(width * TILE) + 40, bottom - 20), Vector2(80, 40)],  # right wall
		[Vector2(-40.0, -200.0), Vector2(80, 40)],                          # left wall
	]:
		var cs := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = spec[1]
		cs.shape = rect
		cs.position = spec[0]
		solids.add_child(cs)
	# Kill floor handled by the world (falls below -> respawn), so no ceiling.


# --------------------------------------------------------------------------
# spawns
# --------------------------------------------------------------------------
func _collect_spawns() -> void:
	player_spawn = Vector2(width * TILE * 0.15, 0)
	for y in height:
		var row := rows[y]
		for x in row.length():
			var ch := row[x]
			if "PEDG".find(ch) < 0:
				continue
			var pos := Vector2((x + 0.5) * TILE, (y + 1.0) * TILE)
			match ch:
				"P":
					player_spawn = pos
				"E":
					enemy_spawns.append(pos)
				"D":
					dummy_spawns.append(pos)
				"G":
					gun_spawns.append(pos)
