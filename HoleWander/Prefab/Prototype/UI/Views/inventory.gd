extends Control

signal action_requested(action: StringName)
signal close_requested
signal slot_swap_requested(from_index: int, to_index: int)

const SLOT_COUNT := 32
const HOTBAR_COUNT := 8

class SlotButton extends Button:
	var slot_index: int
	var item_id: StringName
	var inventory: Control

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if item_id == &"":
			return null
		inventory._clear_swap_source()
		var preview := Label.new()
		preview.text = tooltip_text
		preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_drag_preview(preview)
		return {"inventory": inventory, "from_index": slot_index, "id": item_id}

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return inventory._can_drop_on(slot_index, data)

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		if inventory._can_drop_on(slot_index, data):
			inventory._request_swap(data["from_index"], slot_index)


@export var show_craft_button := true:
	set(value):
		show_craft_button = value
		if is_node_ready():
			%Craft.visible = value

var _buttons: Array[SlotButton] = []
var _swap_source := -1
var _source_id: StringName
var _hotbar_style: StyleBoxFlat
var _source_style: StyleBoxFlat


func _ready() -> void:
	%Craft.visible = show_craft_button
	_hotbar_style = _make_slot_style(Color(0.08, 0.16, 0.18), Color(0.29, 0.51, 0.53))
	_source_style = _make_slot_style(Color(0.16, 0.32, 0.34), Color(0.62, 0.91, 0.87))
	for index in range(SLOT_COUNT):
		var button := SlotButton.new()
		button.name = "Slot%d" % index
		button.inventory = self
		button.slot_index = index
		button.custom_minimum_size = Vector2(52, 48)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.text = _empty_slot_text(index)
		button.add_theme_font_size_override(&"font_size", 14)
		if index < HOTBAR_COUNT:
			button.add_theme_stylebox_override(&"normal", _hotbar_style)
		button.pressed.connect(_on_slot_pressed.bind(index))
		%Slots.add_child(button)
		_buttons.append(button)
	visibility_changed.connect(_on_visibility_changed)


func render(model: Dictionary) -> void:
	var slots: Array = model.get("slots", [])
	var has_meal := false
	for index in range(SLOT_COUNT):
		var item: Dictionary = slots[index] if index < slots.size() else {}
		var id := StringName(item.get("id", &""))
		var count := int(item.get("count", 0))
		var button := _buttons[index]
		if id == &"" or count <= 0:
			button.item_id = &""
			button.text = _empty_slot_text(index)
			button.tooltip_text = ""
		else:
			var label := String(item.get("label", id))
			var summary := "%s ×%d" % [label, count]
			button.item_id = id
			button.tooltip_text = summary
			button.text = "%d · %s\n×%d" % [index + 1, label, count] if index < HOTBAR_COUNT else "%s\n×%d" % [label, count]
			if id == &"fried_pork":
				has_meal = true
	if _swap_source >= 0 and _buttons[_swap_source].item_id != _source_id:
		_clear_swap_source()
	%Eat.disabled = not has_meal
	%Feedback.text = model.get("feedback", "")
	%Feedback.visible = not %Feedback.text.is_empty()


func _empty_slot_text(index: int) -> String:
	return "%d · —" % (index + 1) if index < HOTBAR_COUNT else "—"


func _make_slot_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.content_margin_left = 4.0
	style.content_margin_right = 4.0
	return style


func _on_slot_pressed(index: int) -> void:
	if _swap_source >= 0:
		if index == _swap_source:
			_clear_swap_source()
		else:
			_request_swap(_swap_source, index)
	elif _buttons[index].item_id != &"":
		_swap_source = index
		_source_id = _buttons[index].item_id
		_buttons[index].add_theme_stylebox_override(&"normal", _source_style)
		_buttons[index].add_theme_stylebox_override(&"hover", _source_style)


func _can_drop_on(to_index: int, data: Variant) -> bool:
	if not data is Dictionary or data.get("inventory") != self:
		return false
	var from: Variant = data.get("from_index")
	if not from is int or from < 0 or from >= SLOT_COUNT or from == to_index:
		return false
	var id := _buttons[from].item_id
	return id != &"" and id == data.get("id", &"")


func _request_swap(from_index: int, to_index: int) -> void:
	_clear_swap_source()
	slot_swap_requested.emit(from_index, to_index)


func _clear_swap_source() -> void:
	if _swap_source < 0:
		return
	var button := _buttons[_swap_source]
	button.remove_theme_stylebox_override(&"hover")
	if _swap_source < HOTBAR_COUNT:
		button.add_theme_stylebox_override(&"normal", _hotbar_style)
	else:
		button.remove_theme_stylebox_override(&"normal")
	_swap_source = -1
	_source_id = &""


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_clear_swap_source()


func _on_eat_pressed() -> void:
	if not %Eat.disabled:
		action_requested.emit(&"eat")


func _on_craft_pressed() -> void:
	if show_craft_button:
		action_requested.emit(&"open_crafting")


func _on_close_pressed() -> void:
	close_requested.emit()
