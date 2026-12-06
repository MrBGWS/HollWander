@tool
extends EditorScript
## Builds only the export dependency list. The runtime index is directory-based.

const ROOT := "res://Config"
const OUTPUT := "res://Config/resource_collection.tres"
const CATEGORIES := ["Items", "Recipes", "Enemies", "Voxels"]
const Collection := preload("res://Config/Resource_Collection.gd")

func _run() -> void:
	var paths: Array[String] = []
	for category: String in CATEGORIES:
		_collect(ROOT.path_join(category), paths)
	paths.sort()
	var collection := Collection.new()
	for path: String in paths:
		var data := ResourceLoader.load(path)
		if data == null:
			push_error("Cannot build config export list: " + path)
			return
		collection.tres_resources.append(data)
	var result := ResourceSaver.save(collection, OUTPUT)
	if result != OK:
		push_error("Cannot save config export list: " + error_string(result))
		return
	print("Config export list updated: %d resources" % paths.size())

func _collect(directory: String, paths: Array[String]) -> void:
	for name: String in ResourceLoader.list_directory(directory):
		if name.begins_with(".") or name.begins_with("_"):
			continue
		if name.ends_with("/"):
			_collect(directory.path_join(name.trim_suffix("/")), paths)
		elif name.get_extension() == "tres":
			paths.append(directory.path_join(name))
