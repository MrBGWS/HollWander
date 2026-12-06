extends Control

signal action_requested(action: StringName)
signal close_requested

const RECIPE_ROW := preload("res://Prefab/Prototype/UI/Views/recipe_row.tscn")


func render(model: Dictionary) -> void:
	var station: String = model.get("station", "hands")
	%Station.text = "烹饪锅" if station == "pot" else "徒手制作"
	%Feedback.text = model.get("feedback", "")
	%Feedback.visible = not %Feedback.text.is_empty()

	var items := PackedStringArray()
	for item: Dictionary in model.get("items", []):
		items.append("%s ×%d" % [item.get("label", item.get("id", "")), int(item.get("count", 0))])
	%Items.text = "携带：%s" % ("无" if items.is_empty() else "、".join(items))

	var recipes: Array = model.get("recipes", [])
	var rows: VBoxContainer = %RecipeRows
	%Empty.visible = recipes.is_empty()
	# Keep existing buttons while updating so repeated snapshots preserve keyboard focus.
	while rows.get_child_count() > recipes.size():
		var extra := rows.get_child(rows.get_child_count() - 1)
		rows.remove_child(extra)
		extra.queue_free()
	for index in recipes.size():
		var row: Control
		if index < rows.get_child_count():
			row = rows.get_child(index)
		else:
			row = RECIPE_ROW.instantiate()
			rows.add_child(row)
			var new_button: Button = row.get_node("Action")
			new_button.pressed.connect(_on_recipe_pressed.bind(new_button))
		_render_recipe(row, recipes[index])


func _render_recipe(row: Control, recipe: Dictionary) -> void:
	var button: Button = row.get_node("Action")
	var ingredients: Label = row.get_node("Ingredients")
	var reason: Label = row.get_node("Reason")
	var action := StringName(recipe.get("action", &""))
	var parts := PackedStringArray(recipe.get("ingredients", []))
	button.set_meta(&"recipe_action", action)
	button.text = recipe.get("label", str(action))
	button.disabled = not bool(recipe.get("enabled", false)) or action == &""
	ingredients.text = "材料：%s" % "、".join(parts) if not parts.is_empty() else ""
	ingredients.visible = not parts.is_empty()
	reason.text = recipe.get("reason", "")
	reason.visible = not reason.text.is_empty()


func _on_recipe_pressed(button: Button) -> void:
	if not button.disabled:
		action_requested.emit(button.get_meta(&"recipe_action"))


func _on_close_pressed() -> void:
	close_requested.emit()
