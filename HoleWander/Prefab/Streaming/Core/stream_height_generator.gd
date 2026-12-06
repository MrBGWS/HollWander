extends VoxelGeneratorScript
## Immutable after construction. Native workers and the far renderer share this sampler.

const WORLD_RADIUS := 4096.0
const ROCK_TOP := -20.0
const ROCK_BOTTOM := -23.5
const HEIGHT_LIMIT := 5.0
const SDF := VoxelBuffer.CHANNEL_SDF
const SDF_MASK := 1 << SDF

var _relief := FastNoiseLite.new()
var _origin_relief: float


func _init(seed_value: int = 0, depth: int = 0) -> void:
	# Positive and negative coordinates use the same continuous field, with no per-block seed.
	_relief.seed = int((seed_value ^ (depth * 104729)) & 0x7fffffff)
	_relief.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_relief.frequency = 0.012
	_relief.fractal_type = FastNoiseLite.FRACTAL_FBM
	_relief.fractal_octaves = 3
	_origin_relief = _relief.get_noise_2d(0.0, 0.0)


func height_at(x: float, z: float) -> float:
	return clampf(4.5 * (_relief.get_noise_2d(x, z) - _origin_relief), -HEIGHT_LIMIT, HEIGHT_LIMIT)


static func edge_sdf(x: float, z: float) -> float:
	return maxf(absf(x), absf(z)) - WORLD_RADIUS


func _get_used_channels_mask() -> int:
	return SDF_MASK


func _generate_block(out_buffer: VoxelBuffer, origin_in_voxels: Vector3i, lod: int) -> void:
	var size := out_buffer.get_size()
	var step := 1 << lod
	var first_y := float(origin_in_voxels.y)
	var last_y := first_y + (size.y - 1) * step
	var first_x := float(origin_in_voxels.x)
	var last_x := first_x + (size.x - 1) * step
	var first_z := float(origin_in_voxels.z)
	var last_z := first_z + (size.z - 1) * step
	# Reject air blocks without sampling any noise. Keep the surface neighborhood
	# sampled (including its positive distances for Transvoxel interpolation).
	var empty_distance := maxf(maxf(first_y - HEIGHT_LIMIT, ROCK_BOTTOM - last_y),
		maxf(maxf(first_x, -last_x), maxf(first_z, -last_z)) - WORLD_RADIUS)
	if empty_distance >= 16.0:
		out_buffer.fill_f(16.0, SDF)
		return
	for z in size.z:
		var pz := first_z + z * step
		for x in size.x:
			var px := first_x + x * step
			var h := height_at(px, pz)
			var edge := edge_sdf(px, pz)
			for y in size.y:
				var py := first_y + y * step
				out_buffer.set_voxel_f(maxf(py - h, maxf(ROCK_BOTTOM - py, edge)), x, y, z, SDF)
	out_buffer.compress_uniform_channels()
