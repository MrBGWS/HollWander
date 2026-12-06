extends VoxelTerrain
## Near terrain only. Mount at unit scale; translate the lower world to y = -72.
## Own a native VoxelViewer elsewhere (recommended 64 m, vertical ratio 0.5).

## Encoded SDF samples, grouped by native block, after a successful brush.
signal blocks_edited(changes: Dictionary)

const HeightGenerator := preload("res://Prefab/Streaming/Core/stream_height_generator.gd")
const VoxelDef := preload("res://Config/Voxels/voxel_definition.gd")
const TERRAIN_SHADER := preload("res://Prefab/Streaming/Core/stream_terrain.gdshader")
const WORLD_RADIUS := HeightGenerator.WORLD_RADIUS
const ROCK_TOP := HeightGenerator.ROCK_TOP
const ROCK_BOTTOM := HeightGenerator.ROCK_BOTTOM
const STORAGE_BOUNDS := AABB(Vector3(-4128, -32, -4128), Vector3(8256, 64, 8256))
const NEAR_VIEW_DISTANCE := 64
const NEAR_VIEW_LIMIT := 96
const MAX_BRUSH_RADIUS := 8.0
const BRUSH_HALO := 2.0
const SURFACE_FOUNDATION_Y := ROCK_TOP + 0.08 # Preserve the aiming seam tolerance.
const SDF := VoxelBuffer.CHANNEL_SDF
const SDF_MASK := 1 << SDF

var _tool: VoxelTool
var _height_generator: HeightGenerator
var _air: VoxelDef
var _soil: VoxelDef
var _rock: VoxelDef
var _bedrock: VoxelDef
var _terrain_material: ShaderMaterial
var terminal := false:
	set(value):
		terminal = value
		if _terrain_material != null:
			_terrain_material.set_shader_parameter(&"foundation_tint", _foundation_voxel().tint)


## Call once before add_child(). depth is a seed salt, not a vertical transform.
func configure(seed_value: int, depth: int) -> void:
	if is_inside_tree() or _height_generator != null:
		push_error("StreamTerrain.configure() must be called once, before entering the tree.")
		return
	# Four shared definitions per terrain, never duplicated into the voxel buffer.
	_air = ConfigManage.voxel(&"air") as VoxelDef
	_soil = ConfigManage.voxel(&"soil") as VoxelDef
	_rock = ConfigManage.voxel(&"rock") as VoxelDef
	_bedrock = ConfigManage.voxel(&"bedrock") as VoxelDef
	if _air == null or _soil == null or _rock == null or _bedrock == null:
		push_error("StreamTerrain requires registered voxel definitions for air, soil, rock, and bedrock.")
		return
	_height_generator = HeightGenerator.new(seed_value, depth)
	generator = _height_generator
	var memory := VoxelStreamMemory.new()
	memory.set_save_generator_output(false)
	stream = memory
	mesher = VoxelMesherTransvoxel.new()
	bounds = STORAGE_BOUNDS
	# Terrain uses the native nearest-viewer scheduler; no world-size chunk allocations.
	max_view_distance = NEAR_VIEW_LIMIT
	generate_collisions = true
	collision_layer = 1
	collision_mask = 0
	_terrain_material = ShaderMaterial.new()
	_terrain_material.shader = TERRAIN_SHADER
	_terrain_material.set_shader_parameter(&"soil_tint", soil_tint())
	_terrain_material.set_shader_parameter(&"foundation_tint", _foundation_voxel().tint)
	set_material_override(_terrain_material)


func _ready() -> void:
	if _height_generator == null:
		push_error("Configure StreamTerrain before adding it to the tree.")
		return
	_tool = get_voxel_tool()
	_tool.channel = SDF
	_terrain_material.set_shader_parameter(&"foundation_top_world_y", global_position.y + SURFACE_FOUNDATION_Y)


func _foundation_voxel() -> VoxelDef:
	return _bedrock if terminal else _rock


func soil_tint() -> Color:
	return _soil.tint


## Classify a physics hit on this terrain, not an arbitrary point in the SDF.
func surface_voxel(world_hit: Vector3) -> VoxelDef:
	return _foundation_voxel() if to_local(world_hit).y <= SURFACE_FOUNDATION_Y else _soil


## Unedited sampled surface height. x/z and result Y are terrain-local.
func height_at(x: float, z: float) -> float:
	return _height_generator.height_at(x, z) if _height_generator != null else NAN


## Is the local region's native mesh and voxel data present? Does not imply a solid
## floor exists (e.g. a mined shaft); callers can use a physics ray to confirm support.
func area_ready(world_pos: Vector3, radius: float) -> bool:
	if _tool == null or not is_inside_tree() or not world_pos.is_finite():
		return false
	if not is_finite(radius) or radius < 0.0 or radius > NEAR_VIEW_LIMIT:
		return false
	var p := to_local(world_pos)
	if absf(p.x) > WORLD_RADIUS or absf(p.z) > WORLD_RADIUS:
		return false
	return _local_region_ready(_sample_box(p, radius))


## Covers an actual support scan, not a cube centered above the search.
## The scan is clipped to this slab so a deep mineshaft cannot request the
## unstreamable space between layers. Unavailable data remains unknown.
func ground_scan_ready(world_pos: Vector3, depth: float) -> bool:
	if _tool == null or not is_inside_tree() or not world_pos.is_finite() or not is_finite(depth) or depth <= 0.0:
		return false
	var p := to_local(world_pos)
	if absf(p.x) > WORLD_RADIUS or absf(p.z) > WORLD_RADIUS or p.y < ROCK_BOTTOM - 1.0:
		return false
	var top := ceilf(p.y + 0.7)
	var bottom := floorf(maxf(ROCK_BOTTOM - 1.0, p.y - depth))
	var first := Vector3(floorf(p.x - 0.5), bottom, floorf(p.z - 0.5))
	var end := Vector3(ceilf(p.x + 0.5) + 1.0, top + 1.0, ceilf(p.z + 0.5) + 1.0)
	return _local_region_ready(AABB(first, end - first))


func _local_region_ready(area: AABB) -> bool:
	return STORAGE_BOUNDS.encloses(area) and _tool.is_area_editable(area) and is_area_meshed(area)


## Subtract an SDF sphere, or place a soil sphere, in loaded terrain.
## Return true only for a committed, quantized density change.
func edit_brush(world_center: Vector3, radius: float, pick: bool, place := false) -> bool:
	if _tool == null or not is_inside_tree() or not world_center.is_finite():
		return false
	if not is_finite(radius) or radius <= 0.0 or radius > MAX_BRUSH_RADIUS:
		return false
	var center := to_local(world_center)
	# Classify once per brush: only the SDF floats are stored in the patch.
	var edit_soil := (_soil.placeable and _air.accepts_fill) if place else _soil.can_dig(pick)
	var edit_foundation := not place and _foundation_voxel().can_dig(pick)
	if not edit_soil and not edit_foundation:
		return false
	# A brush entirely outside its editable layer must not report a halo-only cut.
	if (not edit_foundation and center.y + radius <= ROCK_TOP) or (not edit_soil and center.y - radius >= ROCK_TOP):
		return false
	if absf(center.x) > WORLD_RADIUS or absf(center.z) > WORLD_RADIUS:
		return false
	var area := _sample_box(center, radius + BRUSH_HALO)
	if not STORAGE_BOUNDS.encloses(area) or not _tool.is_area_editable(area):
		return false
	var first := Vector3i(area.position)
	var size := Vector3i(area.size)
	var patch := VoxelBuffer.new()
	patch.create(size.x, size.y, size.z)
	_tool.copy(first, patch, SDF_MASK, false)
	var changes := {}
	var block_size := get_data_block_size()
	for z in size.z:
		for x in size.x:
			for y in size.y:
				var p := Vector3(first + Vector3i(x, y, z))
				if HeightGenerator.edge_sdf(p.x, p.z) >= 0.0 or p.y < ROCK_BOTTOM:
					continue
				if not (edit_foundation if p.y <= ROCK_TOP else edit_soil):
					continue
				var influence := radius - center.distance_to(p)
				if influence < -BRUSH_HALO:
					continue
				if not edit_foundation:
					influence = minf(influence, p.y - ROCK_TOP)
				elif not edit_soil:
					influence = minf(influence, ROCK_TOP - p.y)
				var old := patch.get_voxel_f(x, y, z, SDF)
				var value := minf(old, -influence) if place else maxf(old, influence)
				var raw_before := patch.get_voxel(x, y, z, SDF)
				patch.set_voxel_f(value, x, y, z, SDF)
				var raw_after := patch.get_voxel(x, y, z, SDF)
				if raw_after == raw_before:
					continue
				var sample := first + Vector3i(x, y, z)
				var block := voxel_to_data_block(sample)
				var offset := sample - block * block_size
				var address := offset.x + block_size * (offset.y + block_size * offset.z)
				if not changes.has(block):
					changes[block] = {}
				changes[block][address] = raw_after
	if changes.is_empty():
		return false
	_tool.paste(first, patch, SDF_MASK)
	blocks_edited.emit(changes)
	return true


## Applies final host samples, never a second brush simulation. False = retry
## when the native data is resident (or reject a malformed patch).
func apply_block_samples(block: Vector3i, samples: Dictionary) -> bool:
	if _tool == null or samples.is_empty() or not has_data_block(block):
		return false
	var n := get_data_block_size()
	var first := block * n
	var area := AABB(Vector3(first), Vector3.ONE * n)
	if not STORAGE_BOUNDS.encloses(area) or not _tool.is_area_editable(area):
		return false
	for key in samples:
		if not key is int or key < 0 or key >= n * n * n or not samples[key] is int or samples[key] < 0 or samples[key] > 65535:
			return false
	var buffer := VoxelBuffer.new()
	buffer.create(n, n, n)
	_tool.copy(first, buffer, SDF_MASK, false)
	for address: int in samples:
		@warning_ignore("integer_division")
		var offset := Vector3i(address % n, (address / n) % n, address / (n * n))
		buffer.set_voxel(samples[address], offset.x, offset.y, offset.z, SDF)
	_tool.paste(first, buffer, SDF_MASK)
	return true


## +INF for unavailable samples. Coordinates are global; samples are unit-spaced.
func density_at(world_pos: Vector3) -> float:
	if _tool == null or not is_inside_tree() or not world_pos.is_finite():
		return INF
	var p := to_local(world_pos).round()
	var area := AABB(p, Vector3.ONE)
	if not STORAGE_BOUNDS.encloses(area) or not _tool.is_area_editable(area):
		return INF
	return _tool.get_voxel_f(Vector3i(p))


static func _sample_box(center: Vector3, radius: float) -> AABB:
	var extent := Vector3.ONE * radius
	var first := (center - extent).floor()
	var last := (center + extent).ceil()
	return AABB(first, last - first + Vector3.ONE)
