extends RefCounted
## Personal layout only: quantities remain in the host-owned inventory.
const SIZE := 32
const HOTBAR_SIZE := 8
var _ids: Array[StringName] = []
var selected := 0
var _items: Dictionary = {}

func _init() -> void:
	reset()

func reset() -> void:
	_ids.resize(SIZE)
	_ids.fill(&"")
	_items.clear()
	selected = 0

func update_items(items: Array) -> Array[Dictionary]:
	_items.clear()
	for item: Dictionary in items:
		_items[StringName(item.id)] = item
	for index in SIZE:
		if not _items.has(_ids[index]):
			_ids[index] = &""
	for id: StringName in _items:
		if not _ids.has(id):
			var free_slot := _ids.find(&"")
			if free_slot >= 0:
				_ids[free_slot] = id
	return slots()

func slots() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id: StringName in _ids:
		result.append(_items.get(id, {}))
	return result

func swap(from: int, to: int) -> void:
	if from < 0 or from >= SIZE or to < 0 or to >= SIZE or from == to or _ids[from] == &"":
		return
	var item := _ids[from]
	_ids[from] = _ids[to]
	_ids[to] = item

func selected_item() -> StringName:
	return _ids[selected]
