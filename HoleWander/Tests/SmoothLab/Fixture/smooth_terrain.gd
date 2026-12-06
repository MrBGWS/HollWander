extends VoxelTerrain
## Finite SDF experiment. One buffered SDF paste invalidates the affected mesh/colliders.
## Mount at identity (or translate it); one terrain unit equals one world unit.

const Layout := preload("res://Tests/SmoothLab/Fixture/smooth_layout.gd")
const TerrainShader := preload("res://Tests/SmoothLab/Fixture/smooth_terrain.gdshader")
const EDIT_BOUNDS := Layout.EDIT_BOUNDS
const ROCK_TOP := Layout.ROCK_TOP
const ROCK_BOTTOM := Layout.ROCK_BOTTOM
# The solid rock sample is preserved. Its rendered/collision face lies between
# it and the adjacent air sample, up to one sample above the nominal seam.
const ROCK_EXPOSURE_LIFT := 1.0
const SPAWN := Layout.SPAWN
const PIT_CENTER := Layout.PIT_CENTER
const SDF := VoxelBuffer.CHANNEL_SDF
const SDF_MASK := 1 << SDF
const BRUSH_HALO := 2.0
const PALETTE_MAP_SIZE := 33
const PALETTE_HEIGHT_SCALE := 8.0

@export var with_natural_pit := true
@export_group("Terrain palette")
@export var grass_color := Color("728857")
@export var soil_color := Color("896048")
@export var rock_color := Color("64646e")

var _tool: VoxelTool


func _enter_tree() -> void:
	bounds = EDIT_BOUNDS
	max_view_distance = 64
	generate_collisions = true
	collision_layer = 1
	collision_mask = 0
	var layout := Layout.new()
	layout.with_natural_pit = with_natural_pit
	generator = layout
	mesher = VoxelMesherTransvoxel.new()
	set_material_override(_make_material(layout))
	_tool = get_voxel_tool()
	_tool.channel = SDF


func _exit_tree() -> void:
	_tool = null


## Editable data readiness only; callers should confirm collision before dropping the player.
func data_is_ready() -> bool:
	return _tool != null and _tool.is_area_editable(EDIT_BOUNDS)


## The native hit's .position and .previous_position are terrain-local integer samples.
func aim(origin: Vector3, direction: Vector3, reach: float) -> VoxelRaycastResult:
	if not data_is_ready() or direction.is_zero_approx() or reach <= 0.0:
		return null
	return _tool.raycast(origin, direction.normalized(), reach)


## SDF in voxel units; +INF means no loaded sample at this position.
func density(world_pos: Vector3i) -> float:
	if _tool == null:
		return INF
	var pos := Vector3i(to_local(Vector3(world_pos)).round())
	if not EDIT_BOUNDS.has_point(Vector3(pos)):
		return INF
	if not _tool.is_area_editable(AABB(Vector3(pos), Vector3.ONE)):
		return INF
	return _tool.get_voxel_f(pos)


## Rock is an immovable spatial layer, not a persisted per-voxel material ID.
## This classifies the position even if a pick has already removed material there.
func is_rock(world_pos: Vector3) -> bool:
	var pos := to_local(world_pos)
	return pos.y <= ROCK_TOP and pos.y >= ROCK_BOTTOM and Layout.edge_sdf(pos.x, pos.z) <= 0.0


# Use the same exposed surface seam as the shader, not an estimate from aim normal.
func is_rock_surface(world_hit: Vector3) -> bool:
	return to_local(world_hit).y <= ROCK_TOP + ROCK_EXPOSURE_LIFT

func carve(center_world: Vector3, radius: float, rock_allowed: bool = false) -> bool:
	return _brush(center_world, radius, true, rock_allowed)


func fill(center_world: Vector3, radius: float) -> bool:
	return _brush(center_world, radius, false, false)


func _brush(center_world: Vector3, radius: float, subtract: bool, rock_allowed: bool) -> bool:
	if _tool == null or not is_finite(radius) or radius <= 0.0 or not center_world.is_finite():
		return false
	var center := to_local(center_world)
	# A collar of positive/negative sphere distances lets the mesher interpolate
	# the surface between grid points instead of snapping to the last edited sample.
	var extent := Vector3.ONE * (radius + BRUSH_HALO)
	if not extent.is_finite():
		return false
	var first := Vector3i((center - extent).floor().max(EDIT_BOUNDS.position))
	var end := Vector3i(((center + extent).ceil() + Vector3.ONE).min(EDIT_BOUNDS.end))
	var span := end - first
	if span.x <= 0 or span.y <= 0 or span.z <= 0:
		return false
	var area := AABB(Vector3(first), Vector3(span))
	if not _tool.is_area_editable(area):
		return false

	var buffer := VoxelBuffer.new()
	buffer.create(span.x, span.y, span.z)
	_tool.copy(first, buffer, SDF_MASK, false)
	var changed := false
	for z in span.z:
		for x in span.x:
			var px := float(first.x + x)
			var pz := float(first.z + z)
			var edge := Layout.edge_sdf(px, pz)
			for y in span.y:
				var py := float(first.y + y)
				if subtract and not rock_allowed and py <= ROCK_TOP:
					continue
				var sphere := center.distance_to(Vector3(px, py, pz)) - radius
				if sphere > BRUSH_HALO:
					continue
				var before := buffer.get_voxel_f(x, y, z, SDF)
				var after: float
				if subtract:
					var removal := -sphere
					# Clip removal against the rock plane, independent of the brush center.
					if not rock_allowed:
						removal = minf(removal, py - ROCK_TOP)
					after = maxf(before, removal)
				else:
					# Do not grow the base beyond the original finite perimeter/underside.
					after = minf(before, maxf(sphere, maxf(edge, ROCK_BOTTOM - py)))
				if is_equal_approx(before, after):
					continue
				var raw_before := buffer.get_voxel(x, y, z, SDF)
				buffer.set_voxel_f(after, x, y, z, SDF)
				if buffer.get_voxel(x, y, z, SDF) != raw_before:
					changed = true
	if changed:
		_tool.paste(first, buffer, SDF_MASK)
	return changed


func _make_material(layout: VoxelGeneratorScript) -> ShaderMaterial:
	# Reference heights are cosmetic only: cut faces show soil even on shallow slopes.
	var height_map := Image.create_empty(PALETTE_MAP_SIZE, PALETTE_MAP_SIZE, false, Image.FORMAT_R8)
	for z in PALETTE_MAP_SIZE:
		for x in PALETTE_MAP_SIZE:
			var h: float = layout.height_at(float(x), float(z))
			var encoded := clampf(h / PALETTE_HEIGHT_SCALE + 0.5, 0.0, 1.0)
			height_map.set_pixel(x, z, Color(encoded, 0.0, 0.0))
	var palette := ShaderMaterial.new()
	palette.shader = TerrainShader
	palette.set_shader_parameter("grass_color", grass_color)
	palette.set_shader_parameter("soil_color", soil_color)
	palette.set_shader_parameter("rock_color", rock_color)
	palette.set_shader_parameter("rock_surface_top", ROCK_TOP + ROCK_EXPOSURE_LIFT)
	palette.set_shader_parameter("terrain_origin", global_position)
	palette.set_shader_parameter("reference_height", ImageTexture.create_from_image(height_map))
	return palette
