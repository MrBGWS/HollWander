extends Node

func _ready() -> void:
	print("[ConfigCatalog] START")
	var ok := ConfigManage.errors.is_empty()
	var expected := {
		"Items": [ConfigManage.items, [&"wood", &"soil", &"hard_cap", &"pork", &"mycelium_ore", &"axe", &"pick", &"fried_pork", &"campfire", &"pot"]],
		"Recipes": [ConfigManage.recipes, [&"axe", &"pick", &"campfire", &"pot", &"meal"]],
		"Enemies": [ConfigManage.enemies, [&"quake_mushroom", &"boar", &"brood_boss"]],
		"Voxels": [ConfigManage.voxels, [&"air", &"soil", &"rock", &"bedrock"]],
	}
	for category: String in expected:
		var index: Dictionary = expected[category][0]
		for id: StringName in expected[category][1]:
			var resource: Resource = index.get(id)
			if resource == null or not resource.resource_path.begins_with("res://Config/%s/" % category):
				push_error("Missing %s definition %s" % [category, id])
				ok = false
	var packaged := {}
	for resource: Resource in ConfigManage.EXPORT_COLLECTION.tres_resources:
		packaged[resource.resource_path] = true
	for group: Dictionary in [ConfigManage.items, ConfigManage.recipes, ConfigManage.enemies, ConfigManage.voxels]:
		for resource: Resource in group.values():
			if not packaged.has(resource.resource_path):
				push_error("Refresh the export collection: %s" % resource.resource_path)
				ok = false
	for recipe: Resource in ConfigManage.recipes.values():
		if ConfigManage.item(recipe.get("output")) == null:
			push_error("Recipe %s points to an unknown item" % recipe.get("id"))
			ok = false
		for ingredient: StringName in recipe.get("ingredients"):
			if ConfigManage.item(ingredient) == null:
				push_error("Recipe %s uses an unknown ingredient %s" % [recipe.get("id"), ingredient])
				ok = false
	print("[ConfigCatalog] ", "PASS" if ok else "FAIL", " items=", ConfigManage.items.size(), " recipes=", ConfigManage.recipes.size(), " enemies=", ConfigManage.enemies.size(), " voxels=", ConfigManage.voxels.size())
	get_tree().quit(0 if ok else 1)
