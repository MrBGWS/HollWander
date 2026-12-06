extends VoxelGeneratorScript
## Deterministic, unit-spaced scalar samples: negative = solid, positive = air.

const EDIT_BOUNDS := AABB(Vector3(0, -32, 0), Vector3(32, 48, 32))
const ROCK_TOP := -6.0
const ROCK_BOTTOM := -9.5
const SPAWN := Vector3(16, 4, 16)
const PIT_CENTER := Vector2(24, 24)
const SDF := VoxelBuffer.CHANNEL_SDF

# Set before assigning this generator to a live terrain; workers only read it.
var with_natural_pit := true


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
	var offset := p - Vector2(16.0, 16.0)
	# Fade relief in over the edge of the level central work area.
	var variation := smoothstep(2.5, 6.0, offset.length())
	var ground := 0.24 * sin(offset.x * 0.46 + offset.y * 0.22)
	ground += 0.22 * sin(offset.y * 0.48 - offset.x * 0.31)

	# Broad, winding ridge, rising from the central clearing toward the north.
	var t := clampf((16.0 - z) / 12.0, 0.0, 1.0)
	var ridge_x := 16.0 + 3.2 * sin(4.6 * t)
	var cross_ridge := (x - ridge_x) / 6.5
	ground += 4.2 * smoothstep(0.0, 1.0, t) * exp(-cross_ridge * cross_ridge)

	# Two overlapping convex knolls, shaped without changing the rock layer.
	ground += 2.2 * _knoll(p, Vector2(7.5, 20.0), 5.0)
	ground += 1.1 * _knoll(p, Vector2(9.8, 24.0), 4.2)
	if with_natural_pit:
		ground -= 4.8 * _knoll(p, PIT_CENTER, 5.6)
	return ground * variation


static func edge_sdf(x: float, z: float) -> float:
	# Keep an air sample on every edge before storage bounds clip the terrain.
	var q := (Vector2(x, z) - Vector2(16.0, 16.0)).abs() - Vector2(12.9, 12.9)
	return q.max(Vector2.ZERO).length() + minf(maxf(q.x, q.y), 0.0) - 1.8


static func _knoll(p: Vector2, center: Vector2, width: float) -> float:
	var weight := maxf(1.0 - p.distance_squared_to(center) / (width * width), 0.0)
	return weight * weight
