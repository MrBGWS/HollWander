extends Node
## Content definitions are read-only at runtime. All mutable state belongs to the run.
const ROOT := "res://Config"
# Static dependency for export presets that package only selected scenes.
# Lookup still discovers resources by directory and stable ID.
const EXPORT_COLLECTION = preload("res://Config/resource_collection.tres")
var items: Dictionary = {}
var recipes: Dictionary = {}
var enemies: Dictionary = {}
var voxels: Dictionary = {}
var errors: PackedStringArray = []

func _enter_tree() -> void:
	items = _index("Items")
	recipes = _index("Recipes")
	enemies = _index("Enemies")
	voxels = _index("Voxels")

func item(id: StringName) -> Resource:
	return items.get(id)

func recipe(id: StringName) -> Resource:
	return recipes.get(id)

func enemy(id: StringName) -> Resource:
	return enemies.get(id)

func voxel(id: StringName) -> Resource:
	return voxels.get(id)

func _index(category: String) -> Dictionary:
	var directory := ROOT.path_join(category)
	var paths: Array[String] = []
	_collect(directory, paths)
	paths.sort()
	var index := {}
	for path: String in paths:
		var data := ResourceLoader.load(path)
		if data == null:
			_fail("Cannot load %s" % path)
			continue
		var raw: Variant = data.get("id")
		if not (raw is StringName or raw is String) or String(raw).strip_edges().is_empty():
			_fail("Missing stable id in %s" % path)
			continue
		var id := StringName(raw)
		if index.has(id):
			_fail("Duplicate %s id '%s': %s and %s" % [category, id, index[id].resource_path, path])
			continue
		index[id] = data
	return index

func _collect(directory: String, out: Array[String]) -> void:
	# ResourceLoader lists logical resources even inside exported packs.
	for name: String in ResourceLoader.list_directory(directory):
		if name.begins_with(".") or name.begins_with("_"):
			continue
		if name.ends_with("/"):
			_collect(directory.path_join(name.trim_suffix("/")), out)
		elif name.get_extension() == "tres":
			out.append(directory.path_join(name))

func _fail(message: String) -> void:
	errors.append(message)
	push_error("ConfigManage: " + message)
