extends HBoxContainer

const SLOT_COUNT := 8

var _cells: Array[PanelContainer] = []
var _labels: Array[Label] = []
var _normal_style: StyleBoxFlat
var _selected_style: StyleBoxFlat
var _selected_slot := -1


func _ready() -> void:
	_normal_style = _make_slot_style(Color(0.047, 0.073, 0.092, 0.92), Color(0.26, 0.36, 0.39))
	_selected_style = _make_slot_style(Color(0.13, 0.28, 0.29, 0.96), Color(0.62, 0.91, 0.87))
	for index in range(SLOT_COUNT):
		var cell := PanelContainer.new()
		cell.name = "Slot%d" % index
		cell.custom_minimum_size = Vector2(64, 56)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_theme_stylebox_override(&"panel", _normal_style)
		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.add_theme_font_size_override(&"font_size", 13)
		label.text = "%d\n—" % (index + 1)
		cell.add_child(label)
		add_child(cell)
		_cells.append(cell)
		_labels.append(label)


func render(model: Dictionary) -> void:
	var slots: Array = model.get("slots", [])
	var selected := int(model.get("selected_slot", -1))
	if selected < 0 or selected >= SLOT_COUNT:
		selected = -1
	if selected != _selected_slot:
		if _selected_slot >= 0:
			_cells[_selected_slot].add_theme_stylebox_override(&"panel", _normal_style)
		if selected >= 0:
			_cells[selected].add_theme_stylebox_override(&"panel", _selected_style)
		_selected_slot = selected
	for index in range(SLOT_COUNT):
		var item: Dictionary = slots[index] if index < slots.size() else {}
		var id := StringName(item.get("id", &""))
		var count := int(item.get("count", 0))
		if id != &"" and count > 0:
			_labels[index].text = "%d\n%s\n×%d" % [index + 1, item.get("label", id), count]
		else:
			_labels[index].text = "%d\n—" % (index + 1)


func _make_slot_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	style.content_margin_left = 4.0
	style.content_margin_right = 4.0
	style.content_margin_top = 2.0
	style.content_margin_bottom = 2.0
	return style
