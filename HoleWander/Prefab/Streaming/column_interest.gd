extends RefCounted
## Logical addressing independent of Godot transforms or the native block size.
const COLUMN_SIZE := 32

static func column_at(point: Vector2) -> Vector2i:
	return Vector2i(floori(point.x / COLUMN_SIZE), floori(point.y / COLUMN_SIZE))

static func keys_for(center: Vector2, radius: float) -> Array[Vector2i]:
	var keys: Array[Vector2i] = []
	var lo := column_at(center - Vector2.ONE * radius)
	var hi := column_at(center + Vector2.ONE * radius)
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var corner := Vector2(x, z) * COLUMN_SIZE
			var nearest := center.clamp(corner, corner + Vector2.ONE * COLUMN_SIZE)
			if center.distance_squared_to(nearest) <= radius * radius:
				keys.append(Vector2i(x, z))
	return keys

static func union_for(centers: Dictionary[int, Vector3], layers: Dictionary[int, int], radius: float) -> Dictionary[Vector3i, bool]:
	var needed: Dictionary[Vector3i, bool] = {}
	for peer: int in centers:
		if not layers.has(peer):
			continue
		var center: Vector3 = centers[peer]
		for key: Vector2i in keys_for(Vector2(center.x, center.z), radius):
			needed[Vector3i(key.x, layers[peer], key.y)] = true
	return needed
