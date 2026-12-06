extends RefCounted
## Round-local sparse SDF snapshots. A revision replaces an older snapshot,
## regardless of whether the recipient visited the block before.
var _entries: Dictionary[Vector3i, Dictionary] = {}
var _columns: Dictionary[Vector2i, Array] = {}

func record(changes: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for block: Vector3i in changes:
		var previous: Dictionary = _entries.get(block, {"revision": 0, "samples": {}})
		var samples: Dictionary = previous.samples.duplicate()
		samples.merge(changes[block], true)
		var entry := {"block": block, "revision": int(previous.revision) + 1, "samples": samples}
		if not _entries.has(block):
			var column := Vector2i(block.x, block.z)
			if not _columns.has(column):
				_columns[column] = []
			_columns[column].append(block)
		_entries[block] = entry
		result.append(entry.duplicate(true))
	return result

func within(center: Vector2, radius: float, block_size: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var limit := radius * radius
	var first := Vector2i(((center - Vector2.ONE * radius) / block_size).floor())
	var last := Vector2i(((center + Vector2.ONE * radius) / block_size).floor())
	for z in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var column := Vector2i(x, z)
			if not _columns.has(column):
				continue
			var corner := Vector2(column) * block_size
			if center.distance_squared_to(center.clamp(corner, corner + Vector2.ONE * block_size)) <= limit:
				for block: Vector3i in _columns[column]:
					result.append(_entries[block].duplicate(true))
	return result

func clear() -> void:
	_entries.clear()
	_columns.clear()
