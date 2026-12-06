extends Node

const LAB := preload("res://Prefab/VoxelLab/voxel_lab.tscn")
const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const Lab = preload("res://Prefab/VoxelLab/voxel_lab.gd")
var lab: Lab
var _failures := 0
var _checks := 0

func _ready() -> void:
	print("[VoxelLab] START")
	_run.call_deferred()

func _run() -> void:
	lab = LAB.instantiate() as Lab
	add_child(lab)
	# fixed-fps advances simulated time faster than the native meshing workers.
	for frame in 400:
		if lab.player.controls_enabled:
			break
		await get_tree().process_frame
		OS.delay_msec(2)
	if not _check(lab.player.controls_enabled, "finite lab data and meshes ready"):
		_finish()
		return
	var terrain := lab.terrain
	_check(terrain.dig_seconds(Layout.Cell.WOOD, Terrain.Tool.AXE) < terrain.dig_seconds(Layout.Cell.WOOD, Terrain.Tool.HAND), "axe is faster than hand")
	var root := Layout.TREE_ROOT
	var tip := Layout.TREE_TOP
	_check(terrain.cell(root) == Layout.Cell.WOOD and terrain.cell(tip) == Layout.Cell.WOOD, "tree generated")
	_check(terrain.voxel_to_data_block(root) != terrain.voxel_to_data_block(tip), "tree spans data block boundary")
	for y in 4:
		_check(terrain.place_soil(Vector3i(17, y, 13)), "place secondary support y=%d" % y)
	_check(terrain.mine(root, Terrain.Tool.AXE) == [root] and terrain.cell(tip) == Layout.Cell.WOOD, "second cross-block support preserves branch")
	var collapse := terrain.mine(Vector3i(17, 0, 13), Terrain.Tool.HAND)
	_check(collapse.size() == 8 and terrain.cell(tip) == Layout.Cell.AIR, "last support removed: entire detached component collapses")
	_check(not terrain.place_soil(Vector3i(17, 3, 13)), "cannot place floating block")
	for index in Layout.SHAFTS.size():
		var shaft: Vector2i = Layout.SHAFTS[index]
		await _check_shaft(shaft + Vector2i.ONE, index)
	_finish()

func _check_shaft(corner: Vector2i, index: int) -> void:
	print("[VoxelLab] shaft ", index + 1)
	var terrain := lab.terrain
	var p := Vector3i(corner.x, Layout.BOTTOM_Y, corner.y)
	var cell_center := Vector3(p) + Vector3(0.5, 0, 0.5)
	var shaft_center := Vector3(p) + Vector3(1, 0, 1)
	var aim_hit := terrain.aim(cell_center + Vector3.UP * 2.0, Vector3.DOWN, 5.0)
	_check(aim_hit != null and aim_hit.position == p, "ray selects exact floor cell")
	_check(_ray_floor_height(cell_center) > -20.0, "floor collider exists before edit")
	_check(terrain.mine(p, Terrain.Tool.HAND).is_empty() and terrain.mine(p, Terrain.Tool.AXE).is_empty() and terrain.cell(p) == Layout.Cell.ROCK, "hand and axe cannot dig bottom rock")
	_check(terrain.mine(p, Terrain.Tool.PICK) == [p] and terrain.cell(p) == Layout.Cell.AIR, "pick opens one cell without collateral collapse")
	_check(await _wait_for_open_collider(cell_center), "native collision updates after deleting one cell")
	_reset_player(cell_center + Vector3.UP * 1.65)
	await _physics_steps(35)
	_check(not lab.fell_through and lab.player.is_on_floor() and lab.player.global_position.y > -20.1, "one-cell hole cannot fit the capsule")
	for offset in [Vector3i.RIGHT, Vector3i.BACK, Vector3i.RIGHT + Vector3i.BACK]:
		var neighbor: Vector3i = p + offset
		_check(terrain.mine(neighbor, Terrain.Tool.PICK) == [neighbor], "widen opening without collateral collapse")
	_check(terrain.cell(p + Vector3i.LEFT) == Layout.Cell.ROCK, "neighboring rock remains")
	_check(await _wait_for_open_collider(shaft_center + Vector3(0.3, 0, 0.3)), "widened opening has no old collider")
	_reset_player(shaft_center + Vector3.UP * 1.65)
	await _physics_steps(110)
	_check(lab.fell_through and lab.player.is_on_floor() and absf(lab.player.global_position.y - (-27.5)) < 0.2, "capsule crosses boundary and physically lands on lab platform")

func _reset_player(at: Vector3) -> void:
	lab.fell_through = false
	lab.player.global_position = at
	lab.player.velocity = Vector3.ZERO
	lab.player.reset_physics_interpolation()

func _physics_steps(count: int) -> void:
	for step in count:
		await get_tree().physics_frame

func _wait_for_open_collider(at: Vector3) -> bool:
	for attempt in 260:
		await get_tree().process_frame
		if _ray_floor_height(at) < -25.0:
			return true
		OS.delay_msec(2)
	return false

func _ray_floor_height(at: Vector3) -> float:
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 3.0, at + Vector3.DOWN * 10.0, 1)
	var hit := lab.get_world_3d().direct_space_state.intersect_ray(query)
	var hit_point: Vector3 = hit.get("position", Vector3.INF)
	return hit_point.y

func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("[VoxelLab] FAIL: " + label)
	return condition

func _finish() -> void:
	print("[VoxelLab] %s: %d checks, %d failed" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	get_tree().quit(0 if _failures == 0 else 1)
