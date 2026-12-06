extends Node3D
## Standalone physics/replication check. Also run with renderer enabled to compile the palette.

const Terrain := preload("res://Prefab/Prototype/Ecology/forest_terrain.gd")
const Mushroom := preload("res://Prefab/Prototype/Ecology/mushroom_tree.gd")
var _checks := 0
var _failures := 0


func _ready() -> void:
	print("[Ecology] START")
	_run.call_deferred()


func _run() -> void:
	var host := _stage(0.0, 1)
	var lower := _stage(-72.0, 2)
	_preview()
	if not _check(await _wait(func(): return host.data_is_ready() and lower.data_is_ready() and host.is_area_meshed(Terrain.EDIT_BOUNDS) and lower.is_area_meshed(Terrain.EDIT_BOUNDS) and not _ray(Vector3(16, 0, 16)).is_empty() and not _ray(Vector3(31.87, 0, 16)).is_empty()), "both layers load and have physical terrain"):
		print("[Ecology] host ready=", host.data_is_ready(), " lower ready=", lower.data_is_ready(), " physics=", _ray(Vector3(16, 0, 16)), " voxel stats=", host.get_statistics(), " bounds=", host.bounds)
		_finish()
		return
	_check_collapse_buffer_edges(host)
	var origin := Vector3(16, 0, 16)
	for at: Vector3 in [Vector3(15, 0, 16), Vector3(17, 0, 16), Vector3(12, 0, 23), Vector3(20, 0, 24), Vector3(16, 0, 5), Vector3(27, 0, 8)]:
		var hit: Vector3 = _ray(at).get("position", Vector3.INF)
		_check(absf(hit.y - host.surface_height(at.x, at.z)) < 0.19, "flat work/spawn point %s physically matches generated height" % at)
	for at: Vector3 in [Vector3(0.13, 0, 16), Vector3(31.87, 0, 16), Vector3(16, 0, 0.13), Vector3(16, 0, 31.87), Vector3(0.13, 0, 0.13)]:
		_check(not _ray(at).is_empty(), "wall seam physically covered at %s" % at)
	_check(absf(lower.surface_height(16, 16) + 72.0) < 0.01 and not _ray(origin - Vector3.UP * 72.0).is_empty(), "lower y translation agrees with physical ground")
	_check(host._trees.size() == 12 and lower._trees.size() == 5, "separate upper and lower ecologies")
	var alternate := Terrain.Layout.new()
	alternate.configure(host.world_seed + 1, 1)
	_check(alternate.trees[0].foot != host._layout.trees[0].foot and alternate.ore != host._layout.ore, "seeding changes the layout")
	var settings := Terrain.Config.new()
	settings.relief_scale = 0.0
	settings.upper_tree_count = 0
	var configured := Terrain.Layout.new()
	configured.configure(host.world_seed, 1, settings)
	_check(configured.trees.is_empty() and configured.height_at(7, 20) == 0.0, "biome resource controls density and relief")
	var ore := host._layout.ore[0]
	var ore_hit := _ray(Vector3(ore.x, 0, ore.z))
	_check(not ore_hit.is_empty() and host.describe_surface(ore_hit.get("position", Vector3.INF), Vector3.UP) == &"ore", "native ray exposes a visible ore nodule")
	var ore_delta := host.edit_brush(Vector3(ore.x, ore.y - 0.1, ore.z), 1.65, 2, false)
	_check(_has_drop(ore_delta, "mycelium_ore"), "pick produces a mycelium ore drop")
	var refill := host.edit_brush(Vector3(ore.x, ore.y - 0.1, ore.z), 1.65, 0, true)
	_check(not refill.is_empty(), "fill commits into a physical void")
	var spent := host.edit_brush(Vector3(ore.x, ore.y - 0.1, ore.z), 1.65, 2, false)
	_check(not _has_drop(spent, "mycelium_ore"), "refilled ore cannot be farmed")
	var replay: Array[Dictionary] = [ore_delta, refill, spent]
	var stem: Mushroom = host._trees[0]
	var aim := stem.position + Vector3.UP * 1.35
	var ray := PhysicsRayQueryParameters3D.create(aim - Vector3.RIGHT * 2.0, aim + Vector3.RIGHT * 2.0, 1)
	var wood := get_world_3d().direct_space_state.intersect_ray(ray)
	_check(wood.get("collider") == stem and host.describe_surface(wood.get("position", Vector3.INF), Vector3.LEFT) == &"wood", "native aim classifies tree trunk")
	if not wood.is_empty():
		var target: Vector3 = wood.position - wood.normal * 0.38
		var delta := host.edit_brush(target, 1.65, 1, false)
		_check(not delta.is_empty() and stem.hp == 2 and not _has_drop(delta, "wood"), "axe weakens a physical tree without premature loot")
		replay.push_back(delta)
	var support := (host._layout.trees[0].foot as Vector3) + Vector3.DOWN * 1.05
	var uproot := host.edit_brush(support, 1.65, 0, false)
	_check(_has_drop(uproot, "wood") and stem.hp == 0 and stem.collision_layer == 0, "digging support detaches the tree and removes collision immediately")
	replay.push_back(uproot)
	_check(host.edit_brush(origin + Vector3.UP * 8.0, 1.65, 0, false).is_empty(), "empty air is a no-op")
	print("[Ecology] Excavate to foundation")
	for y in range(0, -21, -1):
		var delta := host.edit_brush(origin + Vector3.UP * (float(y) - 0.38), 1.65, 0, false)
		if not delta.is_empty():
			replay.push_back(delta)
	var floor_found := await _wait(func():
		var p: Vector3 = _ray(origin).get("position", Vector3.INF)
		return p.is_finite() and p.y < -19.0
	)
	var hand_floor: Vector3 = _ray(origin).get("position", Vector3.INF)
	print("[Ecology] Hand floor: ", hand_floor)
	_check(floor_found and host.describe_surface(hand_floor, Vector3.UP) == &"rock", "hand excavation physically meets the shader/HUD rock seam around depth 20")
	_check(host.edit_brush(origin + Vector3.DOWN * 21.0, 1.3, 0, false).is_empty(), "hand cannot dig intact foundation rock")
	for y in [-20.0, -21.5, -23.0]:
		var delta := host.edit_brush(origin + Vector3.UP * y, 1.65, 2, false)
		if not delta.is_empty():
			replay.push_back(delta)
	_check(await _wait(func(): return _ray(origin).is_empty()), "pick opens a real through-hole in the upper collider")
	var host_tool := host.get_voxel_tool()
	host_tool.channel = VoxelBuffer.CHANNEL_SDF
	var pebble := Vector3i(8, -22, 10)
	var ordinary := pebble + Vector3i(2, 0, 0)
	var pebble_before := host_tool.get_voxel(pebble)
	var cut_around_pebble := host.edit_brush(Vector3(pebble), 2.35, 2, false)
	replay.push_back(cut_around_pebble)
	_check(not cut_around_pebble.is_empty() and host_tool.get_voxel_f(ordinary) > 0.0 and host_tool.get_voxel_f(pebble) < 0.0 and host_tool.get_voxel(pebble) == pebble_before, "sparse bedrock stays solid while adjacent rock is pick-diggable")
	var pillar := Vector3(16, 0, 20)
	var cap := host.edit_brush(pillar + Vector3.UP * 4.0, 1.5, 0, true)
	var stalk := host.edit_brush(pillar + Vector3.UP * 2.0, 1.55, 0, true)
	replay.append_array([cap, stalk])
	var cap_sample := Vector3i(pillar + Vector3.UP * 4.0)
	_check(host_tool.get_voxel_f(cap_sample) < 0.0, "test stalk carries a small upper terrain cap")
	var detach := host.edit_brush(pillar + Vector3.UP, 2.12, 2, false)
	replay.push_back(detach)
	_check(not detach.is_empty() and host_tool.get_voxel_f(cap_sample) > 0.0 and host_tool.get_voxel_f(Vector3i(pillar + Vector3.DOWN * 5.0)) < 0.0, "isolated SDF cap collapses without damaging grounded foundation")
	var peer := _stage(0.0, 1)
	# Replay before terrain blocks exist, via JSON to exercise the plain-data boundary.
	for delta in replay:
		peer.apply_edit(JSON.parse_string(JSON.stringify(delta)))
	_check(await _wait(func(): return peer.data_is_ready() and peer._pending.is_empty()), "ordered edits queued during initial loading replay successfully")
	var peer_tool := peer.get_voxel_tool()
	peer_tool.channel = VoxelBuffer.CHANNEL_SDF
	var equal := true
	for z in range(32):
		for x in range(32):
			for y in range(-25, 2):
				var sample := Vector3i(x, y, z)
				if host_tool.get_voxel(sample) != peer_tool.get_voxel(sample):
					equal = false
	_check(equal and host._depleted_ore == peer._depleted_ore, "replica SDF samples and mined ore agree bit-for-bit")
	_check(not is_instance_valid(peer._trees[0]) or peer._trees[0].hp == 0, "tree detach replays without loot invocation")
	_finish()


func _check_collapse_buffer_edges(host: Terrain) -> void:
	# AABB includes its end face; voxel storage does not. Search from the middle
	# of a solid buffer so the traversal reaches the upper faces on all axes.
	for span: Vector3i in [Vector3i(7, 7, 7), Vector3i(9, 7, 8)]:
		var buffer := VoxelBuffer.new()
		buffer.create(span.x, span.y, span.z)
		for axis in 3:
			buffer.fill_f(1.0, VoxelBuffer.CHANNEL_SDF)
			var edge := Vector3i(3, 3, 3)
			edge[axis] = span[axis] - 1
			var cut := edge
			cut[axis] -= 1
			buffer.set_voxel_f(-1.0, edge.x, edge.y, edge.z, VoxelBuffer.CHANNEL_SDF)
			var removed: Array[Vector3i] = [cut]
			host._cull_cut_islands(buffer, Vector3i(8, 0, 8), span, removed, 2)
			_check(buffer.get_voxel_f(edge.x, edge.y, edge.z, VoxelBuffer.CHANNEL_SDF) < 0.0, "buffer %s preserves solid on upper face %d" % [span, axis])


func _stage(y: float, layer: int) -> Terrain:
	var terrain := Terrain.new()
	terrain.position.y = y
	terrain.world_seed = 31415
	terrain.depth_layer = layer
	add_child(terrain)
	var viewer := VoxelViewer.new()
	viewer.view_distance = 56
	viewer.position = Vector3(16, y - 8.0, 16)
	add_child(viewer)
	return terrain


func _ray(at: Vector3) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 11.0, at + Vector3.DOWN * 28.0, 1))


func _preview() -> void:
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(16, 14, 37)
	camera.look_at(Vector3(16, 1, 15))
	camera.current = true
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	add_child(light)


func _has_drop(delta: Dictionary, kind: String) -> bool:
	for drop: Dictionary in delta.get("drops", []):
		if drop.kind == kind and drop.count > 0:
			return true
	return false


func _wait(predicate: Callable, frames := 540) -> bool:
	for frame in frames:
		if predicate.call():
			return true
		await get_tree().process_frame
		if frame % 3 == 0:
			OS.delay_msec(2)
	return false


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("[Ecology] FAIL: " + label)
	return condition


func _finish() -> void:
	print("[Ecology] %s · %d checks, %d failed" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	get_tree().quit(0 if _failures == 0 else 1)
