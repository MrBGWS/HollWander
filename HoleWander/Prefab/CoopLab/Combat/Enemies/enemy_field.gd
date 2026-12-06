extends Node3D
## Integration boundary: the coordinator supplies host-side layer-one players, steps
## physics, and relays full 20 Hz snapshots. This node owns all its descendants.

signal hit_player(id: int, damage: float)
signal enemy_defeated(kind: StringName, world_position: Vector3)

const Actor = preload("res://Prefab/CoopLab/Combat/Enemies/enemy_actor.gd")
const View = preload("res://Prefab/CoopLab/Combat/Enemies/enemy_view.gd")
const Stats = preload("res://Prefab/CoopLab/Combat/Enemies/enemy_stats.gd")
const STARTER_IDS := [&"quake_mushroom", &"boar"]

var _next_id := 3
var _running := false
var _actors: Dictionary[int, Actor] = {}
var _views: Dictionary[int, View] = {}
var _remote_packet: Array = []

func start(origin: Vector3, resolve_floor := Callable()) -> void:
	if _running or not multiplayer.is_server():
		return
	clear()
	_running = true
	_next_id = 3
	for index: int in STARTER_IDS.size():
		var config_id: StringName = STARTER_IDS[index]
		var stats := _enemy_stats(config_id)
		if stats == null:
			push_error("Missing enemy stats for '%s'" % config_id)
			continue
		var spot := origin + stats.spawn_offset
		if resolve_floor.is_valid():
			spot = resolve_floor.call(spot)
		if spot.is_finite():
			_spawn(index + 1, stats, spot)

func starter_spawn_offsets() -> Array[Vector3]:
	var offsets: Array[Vector3] = []
	for config_id: StringName in STARTER_IDS:
		var stats := _enemy_stats(config_id)
		if stats != null:
			offsets.append(stats.spawn_offset)
	return offsets

func hatch_at(kind: StringName, world_position: Vector3) -> void:
	if not _running or not multiplayer.is_server() or _actors.size() >= 12:
		return
	var stats := _enemy_stats(kind)
	if stats == null:
		return
	_spawn(_next_id, stats, world_position)
	_next_id += 1

func clear() -> void:
	_running = false
	_remote_packet.clear()
	for actor: Actor in _actors.values():
		_remove(actor)
	for view: View in _views.values():
		_remove(view)
	_actors.clear()
	_views.clear()

func tick(delta: float, targets: Dictionary) -> void:
	if not _running or not multiplayer.is_server() or delta <= 0.0:
		return
	var hits: Array[Dictionary] = []
	for id: int in _actors:
		var actor: Actor = _actors[id]
		actor.advance(delta, targets, hits)
		var view: View = _views[id]
		view.visible = actor.is_active()
		view.present_pose(actor.pose())
	for hit: Dictionary in hits:
		if not _running:
			break
		hit_player.emit(hit.id, hit.damage)

func hit_near(feet: Vector3, forward: Vector3, reach: float, damage: float) -> bool:
	if not _running or not multiplayer.is_server() or reach <= 0.0 or damage <= 0.0:
		return false
	if not feet.is_finite() or not forward.is_finite() or not is_finite(reach) or not is_finite(damage):
		return false
	var direction := Vector3(forward.x, 0.0, forward.z).normalized()
	if direction.is_zero_approx():
		return false
	var closest: Actor = null
	var best := reach * reach
	for actor: Actor in _actors.values():
		if not actor.is_active():
			continue
		var diff := actor.global_position - feet
		var distance := diff.length_squared()
		var flat := Vector3(diff.x, 0.0, diff.z)
		if distance > best or absf(diff.y) > 1.6:
			continue
		if flat.length_squared() > 0.0001 and flat.normalized().dot(direction) < 0.5:
			continue
		if not actor.unobstructed(feet, actor.global_position):
			continue
		if closest == null or distance < best:
			closest = actor
			best = distance
	if closest == null:
		return false
	closest.hp = maxf(closest.hp - damage, 0.0)
	if closest.hp <= 0.0:
		var id := closest.enemy_id
		var pose := closest.pose()
		enemy_defeated.emit(StringName(pose.kind), closest.global_position)
		_remove(closest)
		_remove(_views[id])
		_actors.erase(id)
		_views.erase(id)
	else:
		_views[closest.enemy_id].present_pose(closest.pose())
	return true

func snapshot() -> Array:
	if not _running:
		return _remote_packet.duplicate(true)
	var packet: Array = []
	for actor: Actor in _actors.values():
		if actor.is_active():
			packet.append(actor.pose())
	return packet

func apply_snapshot(packet: Array) -> void:
	if _running:
		return # Do not run presentation data back into the host simulation.
	var seen: Dictionary[int, bool] = {}
	_remote_packet = packet.duplicate(true)
	for row: Dictionary in packet:
		var id: int = row.id
		var stats := _enemy_stats(StringName(row.kind))
		if stats == null:
			continue
		seen[id] = true
		if not _views.has(id):
			_views[id] = _make_view(id, stats, true)
		_views[id].present_pose(row)
	for id: int in _views.keys():
		if not seen.has(id):
			_remove(_views[id])
			_views.erase(id)

func _enemy_stats(config_id: StringName) -> Stats:
	# Resolve at runtime so early SceneTree --script preloads can parse this script.
	var catalog := get_node_or_null("/root/ConfigManage")
	return catalog.enemy(config_id) as Stats if catalog != null else null

func _spawn(id: int, stats: Stats, world_position: Vector3) -> void:
	var actor := Actor.new()
	actor.name = "EnemyBody%d" % id
	actor.setup(id, stats, world_position)
	add_child(actor)
	actor.place_at_home()
	_actors[id] = actor
	_views[id] = _make_view(id, stats, false)
	_views[id].present_pose(actor.pose())

func _make_view(id: int, stats: Stats, remote: bool) -> View:
	var view := View.new()
	view.name = "EnemyView%d" % id
	view.setup(stats, remote)
	add_child(view)
	return view

func _remove(node: Node) -> void:
	remove_child(node)
	node.queue_free()
