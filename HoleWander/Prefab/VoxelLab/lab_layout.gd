extends VoxelGeneratorScript
## 可重复的手工测试图，不是正式生态生成器。格子坐标是立方体的最小角。

const BOTTOM_Y := -20
const MAP_SIZE := 32
const SHAFTS := [Vector2i(4, 5), Vector2i(23, 20)]
const SHAFT_WIDTH := 5
const TREE_ROOT := Vector3i(15, 0, 13)
const TREE_TOP := Vector3i(16, 3, 13)

enum Cell { AIR, SOIL, ROCK, WOOD }

# Set by the terrain before it begins generating on worker threads.
var with_test_shafts := true

func _get_used_channels_mask() -> int:
	return 1 << VoxelBuffer.CHANNEL_TYPE

func _generate_block(out_buffer: VoxelBuffer, origin_in_voxels: Vector3i, lod: int) -> void:
	var size := out_buffer.get_size()
	for z in size.z:
		for x in size.x:
			for y in size.y:
				var p := origin_in_voxels + Vector3i(x, y, z) * (1 << lod)
				var id := cell_at(p)
				if id != Cell.AIR:
					out_buffer.set_voxel(id, x, y, z, VoxelBuffer.CHANNEL_TYPE)

static func in_map(p: Vector3i) -> bool:
	return p.x >= 0 and p.x < MAP_SIZE and p.z >= 0 and p.z < MAP_SIZE

func cell_at(p: Vector3i) -> int:
	if not in_map(p):
		return Cell.AIR
	if p.y == BOTTOM_Y:
		return Cell.ROCK
	if p.y > BOTTOM_Y and p.y < 0:
		if with_test_shafts:
			for start: Vector2i in SHAFTS:
				if Rect2i(start, Vector2i.ONE * SHAFT_WIDTH).has_point(Vector2i(p.x, p.z)):
					return Cell.AIR
		return Cell.SOIL
	if (p.x == TREE_ROOT.x and p.z == TREE_ROOT.z and p.y >= 0 and p.y <= 3) or p == TREE_TOP:
		return Cell.WOOD
	if p.y == 0 and Rect2i(21, 10, 3, 2).has_point(Vector2i(p.x, p.z)):
		return Cell.ROCK
	return Cell.AIR
