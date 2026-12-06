extends Node3D
## godot --headless --fixed-fps 1000 --path <project> --quit-after 3000 res://Tests/Streaming/stream_viewers_test.tscn

const Manager := preload("res://Prefab/Streaming/stream_viewers.gd")
const Terrain := preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const LOCAL := Vector3(-60, 0, -42)
const REMOTE := Vector3(212, 0, 177)

class FarProbe extends Node3D:
	var updates := 0
	var center := Vector3.ZERO

	func update_center(point: Vector3) -> void:
		updates += 1
		center = point

var _failed := false


func _ready() -> void:
	print("[STREAM VIEWERS] start")
	_run.call_deferred()


func _run() -> void:
	var terrains: Array[VoxelTerrain] = []
	var fars: Array[FarProbe] = []
	for index in 2:
		var terrain := Terrain.new()
		terrain.configure(862351, index + 1)
		terrain.position.y = -72 * index
		add_child(terrain)
		terrains.append(terrain)
		var far := FarProbe.new()
		terrain.add_child(far)
		fars.append(far)
	var manager := Manager.new()
	add_child(manager)
	var upper := terrains[0] as Terrain
	var lower := terrains[1] as Terrain
	var local_lower := LOCAL - Vector3.UP * 72
	var remote_lower := REMOTE - Vector3.UP * 72

	_check(manager.configure(terrains, fars, 64), "guest configure")
	_check(not manager.update_remote(2, REMOTE, 0, true), "guest cannot create remote residency")
	_check(manager.update_local(1, LOCAL, 0), "local upper viewer")
	await _wait_for(func() -> bool: return upper.area_ready(LOCAL, 3.0), "upper area becomes native mesh/data resident")
	await _check_column_stays_empty(lower, LOCAL, "upper viewer does not load lower slab edge rows")
	_check(fars[0].visible and fars[0].center == LOCAL and not fars[1].visible and fars[1].updates == 0, "only active local far view is driven")

	_check(manager.configure(terrains, fars, 64, true), "host configure")
	_check(manager.update_local(1, LOCAL, 0, true), "local lower prewarm")
	_check(manager.update_remote(2, remote_lower, 1), "host remote lower viewer")
	await _wait_for(func() -> bool: return lower.area_ready(local_lower, 12.0) and lower.area_ready(remote_lower, 3.0), "native lower prewarm and remote mesh/data")
	await _check_column_stays_empty(upper, REMOTE, "remote does not load inactive upper layer")
	_check(fars[0].center == LOCAL and fars[1].updates == 0, "remote does not drive far visuals")
	for node: Node in manager.get_children():
		var viewer := node as VoxelViewer
		if viewer.get_network_peer_id() == 2:
			_check(viewer.requires_collisions and not viewer.requires_visuals, "remote viewer is collision-only")

	_check(manager.update_local(1, local_lower, 1), "local descent replaces upper residency")
	manager.remove_peer(2)
	await _wait_for(func() -> bool: return _column_empty(upper, LOCAL) and _column_empty(lower, REMOTE), "native eviction on transition and remote departure")
	_check(lower.area_ready(local_lower, 12.0), "promotion keeps lower landing native-ready")
	_check(not fars[0].visible and fars[1].visible and fars[1].center == LOCAL, "far target switches with local layer")
	manager.clear()
	await _wait_for(func() -> bool: return _column_empty(lower, LOCAL), "clear evicts remaining native data")
	_check(manager.get_child_count() == 0 and not fars[0].visible and not fars[1].visible, "clear removes native viewers and deactivates far visuals")
	print("[STREAM VIEWERS] result=", "FAIL" if _failed else "PASS")
	get_tree().quit(1 if _failed else 0)


func _column_empty(terrain: VoxelTerrain, point: Vector3) -> bool:
	var block := terrain.voxel_to_data_block(terrain.to_local(point))
	var first := terrain.voxel_to_data_block(terrain.bounds.position)
	var last := terrain.voxel_to_data_block(terrain.bounds.end - Vector3.ONE)
	for y in range(first.y, last.y + 1):
		if terrain.has_data_block(Vector3i(block.x, y, block.z)):
			return false
	return true


func _check_column_stays_empty(terrain: VoxelTerrain, point: Vector3, label: String) -> void:
	for frame in 30:
		await get_tree().process_frame
		if not _column_empty(terrain, point):
			_check(false, label)
			return
		OS.delay_msec(2)


func _wait_for(condition: Callable, label: String) -> void:
	for frame in 600:
		await get_tree().process_frame
		if condition.call():
			print("[STREAM VIEWERS] ", label)
			return
		# Native worker threads still need wall time at fixed simulation FPS.
		OS.delay_msec(2)
	_check(false, label)


func _check(condition: bool, label: String) -> void:
	if not condition:
		_failed = true
		push_error("[STREAM VIEWERS] " + label)
