extends VoxelGeneratorScript
## Immutable after configure(). Native generation workers only read this resource.

const Config := preload("res://Prefab/Prototype/Ecology/forest_config.gd")
const EDIT_BOUNDS := AABB(Vector3(0, -32, 0), Vector3(32, 48, 32))
const ROCK_TOP := -20.0
const ROCK_BOTTOM := -23.5
# The uppermost face of a preserved rock sample can interpolate into the air sample above.
const ROCK_FACE_TOP := ROCK_TOP + 1.0
const SDF := VoxelBuffer.CHANNEL_SDF
const ORE_COUNT := 8
const BEDROCK_COUNT := 4

var upper := true
var _phase := 0.0
var _relief := 1.0
var trees: Array[Dictionary] = []
var ore := PackedVector4Array()
var bedrock := PackedVector4Array()


func configure(world_seed: int, depth_layer: int, config: Config = null) -> void:
	if config == null:
		config = Config.new()
	upper = depth_layer <= 1
	_relief = clampf(config.relief_scale, 0.0, 2.0)
	var tree_count := config.upper_tree_count if upper else config.lower_tree_count
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed ^ (depth_layer * 707571)
	_phase = rng.randf_range(0.0, TAU)
	# Jittered anchors reserve a walkable central lane, enemy spawns, and the boss approach.
	var anchors := [Vector2(6, 6), Vector2(11, 8), Vector2(22, 8), Vector2(25, 4),
		Vector2(6, 13), Vector2(26, 13), Vector2(6, 20), Vector2(25, 19),
		Vector2(7, 26), Vector2(16, 27), Vector2(26, 26), Vector2(22, 15)]
	var order := range(anchors.size()) if upper else [2, 4, 7, 9, 10]
	for index: int in order:
		var site: Vector2 = anchors[index] + Vector2(rng.randf_range(-0.75, 0.75), rng.randf_range(-0.75, 0.75))
		var spec := {
			"foot": Vector3(site.x, height_at(site.x, site.y) - 0.12, site.y),
			"height": rng.randf_range(3.5, 6.0) if upper else rng.randf_range(2.3, 4.0),
			"radius": rng.randf_range(0.37, 0.62),
			"yaw": rng.randf_range(0.0, TAU),
			"color": rng.randf(),
		}
		if trees.size() < tree_count:
			trees.append(spec)
	# Shallow nodules break the surface, while others reward digging east/west of the work lane.
	var ore_anchors := [Vector3(9, 0, 14), Vector3(23, 0, 22), Vector3(19, 0, 10),
		Vector3(9, -3, 18), Vector3(23, -5, 11), Vector3(21, -8, 19),
		Vector3(11, -11, 12), Vector3(19, -15, 23)]
	for i in ORE_COUNT:
		var site: Vector3 = ore_anchors[i] + Vector3(rng.randf_range(-0.8, 0.8), 0.0, rng.randf_range(-0.8, 0.8))
		if i < 3:
			site.y = height_at(site.x, site.z) - 0.27
		ore.push_back(Vector4(site.x, site.y, site.z, rng.randf_range(0.95, 1.35)))
	# Isolated hard inclusions, guaranteed to cover a bottom-band solid sample each.
	for site: Vector3 in [Vector3(8, -22, 10), Vector3(15, -23, 23), Vector3(20, -22, 12), Vector3(24, -23, 25)]:
		bedrock.push_back(Vector4(site.x + rng.randf_range(-0.32, 0.32), site.y + rng.randf_range(-0.18, 0.18),
			site.z + rng.randf_range(-0.32, 0.32), rng.randf_range(0.78, 1.02)))


func _get_used_channels_mask() -> int:
	return 1 << SDF


func _generate_block(out_buffer: VoxelBuffer, origin_in_voxels: Vector3i, lod: int) -> void:
	var size := out_buffer.get_size()
	var stride := 1 << lod
	for z in size.z:
		var pz := float(origin_in_voxels.z + z * stride)
		for x in size.x:
			var px := float(origin_in_voxels.x + x * stride)
			var height := height_at(px, pz)
			var edge := edge_sdf(px, pz)
			for y in size.y:
				var py := float(origin_in_voxels.y + y * stride)
				out_buffer.set_voxel_f(maxf(py - height, maxf(edge, ROCK_BOTTOM - py)), x, y, z, SDF)


func height_at(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var wave := sin(x * 0.31 + z * 0.17 + _phase) * cos(z * 0.23 - x * 0.12 - _phase)
	var ground := 0.53 * wave + 0.24 * sin(x * 0.49 - z * 0.4 + _phase)
	if upper:
		ground += 1.7 * _knoll(p, Vector2(7, 20), 7.5) + 1.3 * _knoll(p, Vector2(25, 10), 7.5)
		ground -= 0.8 * _knoll(p, Vector2(20, 27), 6.0)
	else:
		ground += 1.15 * _knoll(p, Vector2(7, 11), 7.0) - 1.5 * _knoll(p, Vector2(24, 20), 7.0)
	var clearing := smoothstep(2.7, 6.1, p.distance_to(Vector2(16, 16)))
	for site: Vector2 in [Vector2(12, 23), Vector2(20, 24), Vector2(16, 5), Vector2(27, 8)]:
		clearing = minf(clearing, smoothstep(1.3, 3.3, p.distance_to(site)))
	return ground * clearing * _relief


static func edge_sdf(x: float, z: float) -> float:
	# Square overlap with the enclosure: walls are centered at -0.5 and 32.5.
	# Native storage has a padding block beyond the public edit bounds for the seam samples.
	return maxf(absf(x - 16.0), absf(z - 16.0)) - 16.0


func ore_at(p: Vector3, margin := 0.0) -> bool:
	for bead in ore:
		var d := (p - Vector3(bead.x, bead.y, bead.z)) * Vector3(1.0, 1.15, 1.0)
		if d.length_squared() <= (bead.w + margin) * (bead.w + margin):
			return true
	return false


func bedrock_at(p: Vector3) -> bool:
	for inclusion in bedrock:
		if p.distance_squared_to(Vector3(inclusion.x, inclusion.y, inclusion.z)) <= inclusion.w * inclusion.w:
			return true
	return false


static func _knoll(p: Vector2, center: Vector2, width: float) -> float:
	var weight := maxf(1.0 - p.distance_squared_to(center) / (width * width), 0.0)
	return weight * weight
