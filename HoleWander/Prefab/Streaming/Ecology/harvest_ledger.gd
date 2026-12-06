extends RefCounted
## Authoritative per-run resource ledger. Unlike scene nodes, records survive
## eviction. An untouched deterministic spawn needs no entry.
var _records: Dictionary[Vector4i, Dictionary] = {}
var _wood: Dictionary[int, int] = {}
var _columns: Dictionary[Vector3i, Array] = {}

func state(depth: int, id: Vector3i) -> Dictionary:
	return _records.get(_address(depth, id), {}).duplicate(true)

func damage(depth: int, id: Vector3i, max_hp: int, amount: int, foot: Vector3, drop_count := 3) -> Dictionary:
	if max_hp <= 0 or amount <= 0 or not foot.is_finite():
		return {}
	var key := _address(depth, id)
	var old: Dictionary = _records.get(key, {"hp": max_hp, "drop": 0, "revision": 0})
	if old.hp <= 0:
		return {}
	var hp := maxi(0, int(old.hp) - amount)
	var next := {"hp": hp, "drop": maxi(0, drop_count) if hp == 0 else 0, "revision": int(old.revision) + 1, "foot": foot}
	if not _records.has(key):
		var column := Vector3i(id.x, depth, id.z)
		if not _columns.has(column):
			_columns[column] = []
		_columns[column].append(id)
	_records[key] = next
	return next.duplicate(true)

func within(depth: int, columns: Array[Vector2i]) -> Dictionary[Vector3i, Dictionary]:
	var result: Dictionary[Vector3i, Dictionary] = {}
	for column: Vector2i in columns:
		for id: Vector3i in _columns.get(Vector3i(column.x, depth, column.y), []):
			result[id] = state(depth, id)
	return result

func collect(depth: int, id: Vector3i, peer: int) -> Dictionary:
	var key := _address(depth, id)
	var old: Dictionary = _records.get(key, {})
	var amount: int = old.get("drop", 0)
	if peer <= 0 or amount <= 0:
		return {}
	var next := old.duplicate(true)
	next["revision"] = int(old.revision) + 1
	next["drop"] = 0
	_wood[peer] = wood(peer) + amount
	_records[key] = next
	return next.duplicate(true)

func wood(peer: int) -> int:
	return _wood.get(peer, 0)

func clear() -> void:
	_records.clear()
	_columns.clear()
	_wood.clear()

static func _address(depth: int, id: Vector3i) -> Vector4i:
	return Vector4i(id.x, id.y, id.z, depth)
