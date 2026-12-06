extends Node3D
## Run as a standalone headless scene; requires the project's native voxel extension.

const Terrain := preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const HeightGenerator := preload("res://Prefab/Streaming/Core/stream_height_generator.gd")
const SEED := 182914
const CENTER := Vector3(-0.25, -72.0, 0.25)

var _terrain: Terrain
var _viewer: VoxelViewer
var _failed := false


func _ready() -> void:
	print("[STREAM CORE] start")
	_run.call_deferred()


func _run() -> void:
	_terrain = Terrain.new()
	_terrain.configure(SEED, 1)
	_terrain.position.y = CENTER.y
	add_child(_terrain)
	_check(_terrain.stream is VoxelStreamMemory, "native memory stream")
	_check(_terrain.mesher is VoxelMesherTransvoxel, "native Transvoxel mesher")
	_check(_terrain.get_data_block_size() > 0 and _terrain.get_mesh_block_size() > 0, "native block sizes")
	_check(_terrain.bounds.has_point(Vector3(-4096, 0, 4096)) and _terrain.bounds.has_point(Vector3(4096, 0, -4096)), "native bounds cover both signed edges")
	_check(is_equal_approx(_terrain.height_at(0, 0), 0.0), "known spawn height")
	_check(not _terrain.area_ready(CENTER, 3.0), "unloaded region must not be ready")
	_check(not _terrain.ground_scan_ready(CENTER, 26.0), "unloaded floor is unknown")
	_check(not _terrain.edit_brush(CENTER, 3.0, true), "unloaded brush must not write")
	_verify_generator()

	_viewer = VoxelViewer.new()
	_viewer.view_distance = 40
	_viewer.view_distance_vertical_ratio = 0.75
	_viewer.requires_visuals = true
	_viewer.requires_collisions = true
	_viewer.position = CENTER
	add_child(_viewer)
	if not await _wait_for(func() -> bool: return _terrain.area_ready(CENTER, 3.0), "initial near mesh/data"):
		get_tree().quit(1)
		return

	# Ensure mesh processing readiness has resulted in real physics support.
	if not await _wait_for(func() -> bool: return _floor_hit(), "physics support"):
		get_tree().quit(1)
		return
	var rock := CENTER + Vector3(0, -22.0, 0)
	var soil := CENTER + Vector3(0, -1, 0)
	_check(_terrain.ground_scan_ready(rock, 26.0), "deep floor scan is clipped to the translated slab")
	_check(_terrain.density_at(rock) < 0.0, "intact rock is solid")
	_check(_terrain.density_at(CENTER + Vector3(0, -25.0, 0)) > 0.0, "finite underside is air")
	_verify_voxel_rules(soil, rock)
	_check(not _terrain.edit_brush(rock, 1.1, false), "rock requires pick")
	_check(_terrain.edit_brush(soil, 2.25, false), "ordinary brush subtracts soil across signed block boundary")
	_check(_terrain.edit_brush(rock, 3.0, true), "pick subtracts rock")
	var cut_samples: Array[Vector3] = [soil, soil + Vector3.LEFT, rock, rock + Vector3.LEFT]
	var cut_values: Array[float] = []
	for p in cut_samples:
		var d := _terrain.density_at(p)
		cut_values.append(d)
		_check(is_finite(d) and d > 0.0, "cut sample became air at %s" % p)
	var edited_blocks: Array[Vector3i] = []
	for p in cut_samples:
		var b := _terrain.voxel_to_data_block(Vector3i(_terrain.to_local(p).round()))
		if not edited_blocks.has(b):
			edited_blocks.append(b)
	_check(edited_blocks.size() == 4, "edit touches both signed columns at two heights")
	var distant_xz := Vector3(4094.0, 0.0, -4094.0)
	var distant := distant_xz + Vector3.UP * (CENTER.y + _terrain.height_at(distant_xz.x, distant_xz.z))
	_check(not _terrain.area_ready(distant, 3.0), "prototype edge is not initially resident")
	_viewer.position = distant
	if not await _wait_for(func() -> bool: return _blocks_evicted(edited_blocks), "actual native data eviction"):
		get_tree().quit(1)
		return
	_check(not _terrain.area_ready(CENTER, 3.0), "evicted area not ready")
	_check(not _terrain.edit_brush(soil, 2.25, false), "evicted area cannot be edited")
	if not await _wait_for(func() -> bool: return _terrain.area_ready(distant, 3.0), "distant signed edge loaded on demand"):
		get_tree().quit(1)
		return
	_viewer.position = CENTER
	if not await _wait_for(func() -> bool: return _terrain.area_ready(CENTER, 3.0) and _blocks_loaded(edited_blocks), "native reload"):
		get_tree().quit(1)
		return
	for i in cut_samples.size():
		_check(is_equal_approx(_terrain.density_at(cut_samples[i]), cut_values[i]), "memory stream preserved exact density at %s" % cut_samples[i])
	print("[STREAM CORE] result=", "FAIL" if _failed else "PASS", " data_block=", _terrain.get_data_block_size(), " mesh_block=", _terrain.get_mesh_block_size(), " edited_blocks=", edited_blocks)
	get_tree().quit(1 if _failed else 0)


func _verify_voxel_rules(soil: Vector3, rock: Vector3) -> void:
	var air := ConfigManage.voxel(&"air") as Terrain.VoxelDef
	var soil_def := ConfigManage.voxel(&"soil") as Terrain.VoxelDef
	var rock_def := ConfigManage.voxel(&"rock") as Terrain.VoxelDef
	var bedrock := ConfigManage.voxel(&"bedrock") as Terrain.VoxelDef
	if air == null or soil_def == null or rock_def == null or bedrock == null:
		_check(false, "all four voxel definitions resolve through ConfigManage")
		return
	_check(_terrain.surface_voxel(soil) == soil_def and _terrain.surface_voxel(rock) == rock_def, "surface classifications resolve to registered resource instances")
	var material := _terrain.get_material_override() as ShaderMaterial
	if material != null:
		_check(material.get_shader_parameter(&"soil_tint") == soil_def.tint and material.get_shader_parameter(&"foundation_tint") == rock_def.tint, "near terrain tint parameters use the registered definitions")
	else:
		_check(false, "near terrain has its configured ShaderMaterial")
	var bedrock_tint := bedrock.tint
	bedrock.tint = Color.MAGENTA
	_terrain.terminal = true
	_check(_terrain.surface_voxel(rock) == bedrock, "terminal foundation classifies as bedrock")
	if material != null:
		_check(material.get_shader_parameter(&"foundation_tint") == Color.MAGENTA, "changing bedrock tint changes the material parameter")
	_check(not _terrain.edit_brush(rock, 1.1, true) and _terrain.density_at(rock) < 0.0, "bedrock resists picks")
	_terrain.terminal = false
	bedrock.tint = bedrock_tint
	var rock_pick := rock_def.pick_diggable
	rock_def.pick_diggable = false
	_check(not _terrain.edit_brush(rock, 1.1, true), "disabling rock pick permission prevents the cut")
	rock_def.pick_diggable = rock_pick
	var soil_hand := soil_def.hand_diggable
	soil_def.hand_diggable = false
	_check(not _terrain.edit_brush(soil, 1.1, false), "disabling soil hand permission prevents the cut")
	soil_def.hand_diggable = soil_hand
	var fill := CENTER + Vector3(8, 5, 0)
	var accepts_fill := air.accepts_fill
	var placeable := soil_def.placeable
	air.accepts_fill = false
	_check(not _terrain.edit_brush(fill, 1.3, false, true), "air can reject fill")
	air.accepts_fill = accepts_fill
	soil_def.placeable = false
	_check(not _terrain.edit_brush(fill, 1.3, false, true), "soil can be disabled as fill")
	soil_def.placeable = placeable
	_check(_terrain.density_at(fill) > 0.0 and _terrain.edit_brush(fill, 1.3, false, true) and _terrain.density_at(fill) < 0.0, "restoring defaults lets soil replace air")


func _verify_generator() -> void:
	var a := VoxelBuffer.new()
	var b := VoxelBuffer.new()
	a.create(17, 5, 9)
	b.create(17, 5, 9)
	var field := HeightGenerator.new(SEED, 1)
	var another := HeightGenerator.new(SEED + 1, 1)
	field._generate_block(a, Vector3i(-16, -2, -4), 0)
	field._generate_block(b, Vector3i(0, -2, -4), 0)
	for z in 9:
		for y in 5:
			_check(a.get_voxel(16, y, z, Terrain.SDF) == b.get_voxel(0, y, z, Terrain.SDF), "negative/positive border agrees")
	for x in range(-64, 65):
		_check(is_equal_approx(field.height_at(x, 41), _terrain.height_at(x, 41)), "seed repeatability")
	_check(not is_equal_approx(field.height_at(102, -154), another.height_at(102, -154)), "seed affects relief")
	_check(HeightGenerator.edge_sdf(-4096, 0) == 0.0 and HeightGenerator.edge_sdf(4097, 0) > 0.0, "finite symmetric XZ limit")


func _floor_hit() -> bool:
	var query := PhysicsRayQueryParameters3D.create(CENTER + Vector3.UP * 6.0, CENTER + Vector3.DOWN * 6.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and absf(hit.position.y - CENTER.y) < 0.5


func _blocks_evicted(blocks: Array[Vector3i]) -> bool:
	for b in blocks:
		if _terrain.has_data_block(b):
			return false
	return true


func _blocks_loaded(blocks: Array[Vector3i]) -> bool:
	for b in blocks:
		if not _terrain.has_data_block(b):
			return false
	return true


func _wait_for(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		if condition.call():
			print("[STREAM CORE] ", label)
			return true
		# Fixed simulation FPS otherwise outpaces native voxel worker wall clock.
		OS.delay_msec(2)
	_check(false, "%s timed out; stats=%s" % [label, _terrain.get_statistics()])
	return false


func _check(condition: bool, label: String) -> void:
	if not condition:
		_failed = true
		push_error("[STREAM CORE] " + label)
