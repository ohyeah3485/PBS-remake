class_name DebrisCleanup
extends Node
## Keeps the physics world bounded.
##
## Ragdolls, gibs, casings and dropped guns accumulate quickly in a game where
## everything is a body. This node periodically:
##   * deletes loose debris / gibs older than [member max_age],
##   * caps the number of loose debris bodies,
##   * removes anything that fell out of the map,
##   * respawns characters that fell off the world.

const MAX_DEBRIS := 180
const MAX_AGE := 22.0

var level_rect := Rect2()
var kill_y := 4000.0

var _timer := 0.0
var _ages: Dictionary = {}   # instance_id -> seconds alive


func _physics_process(delta: float) -> void:
	_timer += delta
	if _timer < 0.5:
		return
	_timer = 0.0
	_sweep(delta)


func _sweep(_delta: float) -> void:
	var tree := get_tree()
	var debris: Array[Node] = []
	for n in tree.get_nodes_in_group("debris"):
		if is_instance_valid(n):
			debris.append(n)

	# Forget ages of bodies that no longer exist.
	for id in _ages.keys():
		var found := false
		for n in debris:
			if n.get_instance_id() == id:
				found = true
				break
		if not found:
			_ages.erase(id)

	var to_free: Array[Node] = []
	for n in debris:
		var id := n.get_instance_id()
		var age := float(_ages.get(id, 0.0)) + 0.5
		_ages[id] = age
		var body := n as RigidBody2D
		if body != null and body.global_position.y > kill_y:
			to_free.append(n)
			continue
		if age > MAX_AGE:
			to_free.append(n)
			continue
		# A sleeping body that is far from the action can go early.
		if age > 8.0 and body != null and body.sleeping and randf() < 0.02:
			to_free.append(n)

	# Hard cap: kill the oldest extras.
	if debris.size() - to_free.size() > MAX_DEBRIS:
		var excess := debris.size() - to_free.size() - MAX_DEBRIS
		var sorted_list := debris.duplicate()
		sorted_list.sort_custom(func(a: Node, b: Node) -> bool:
			return float(_ages.get(a.get_instance_id(), 0.0)) > float(_ages.get(b.get_instance_id(), 0.0)))
		for i in excess:
			if i < sorted_list.size() and not to_free.has(sorted_list[i]):
				to_free.append(sorted_list[i])

	for n in to_free:
		if is_instance_valid(n):
			_ages.erase(n.get_instance_id())
			n.queue_free()

	# Characters that fell out of the world, and detached corpses that fell.
	for node in tree.get_nodes_in_group("characters"):
		var c := node as Character
		if c == null or c.is_dead:
			continue
		if c.ragdoll != null and is_instance_valid(c.ragdoll) and c.ragdoll.center().y > kill_y:
			var world := tree.current_scene
			if world != null and world.has_method("respawn_character"):
				world.call("respawn_character", c)


func register(body: Node) -> void:
	_ages[body.get_instance_id()] = 0.0
