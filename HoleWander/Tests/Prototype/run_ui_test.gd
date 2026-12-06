extends Node

const UI = preload("res://Prefab/Prototype/UI/run_ui.gd")
var _actions: Array[StringName] = []
var _failures := 0

func _ready() -> void:
	print("[RunUI] START")
	_run.call_deferred()

func _model(station: String) -> Dictionary:
	return {"station": station, "health": 80, "health_max": 120, "stamina": 70, "stamina_max": 110,
		"title": "蘑菇森林", "teammate": "队友：第 1 层", "tool": "徒手", "target": "岩层",
		"prompt": "E 使用菌盖锅", "goal": "制作工具", "feedback": "已拾取", "pot_ready": true,
		"items": [{"id": &"fried_pork", "label": "香菇煎肉", "count": 1}],
		"recipes": [{"action": &"meal" if station == "pot" else &"axe", "label": "香菇煎肉" if station == "pot" else "菌盖斧",
			"ingredients": ["材料 1 / 1"], "reason": "", "enabled": true}]}

func _run() -> void:
	var ui := UI.new()
	add_child(ui)
	ui.setup(func(action: StringName): _actions.append(action), _model)
	ui.present_frame(true, true, _model("hands"))
	_check(ui._hud.is_visible_in_tree() and not ui.blocks_gameplay(), "persistent HUD; no modal by default")
	ui.open_panel(&"inventory")
	_check(ui.blocks_gameplay() and ui._screens[&"inventory"].is_visible_in_tree(), "inventory opens and owns local input")
	ui._screens[&"inventory"].emit_signal("action_requested", &"open_crafting")
	var craft: Control = ui._screens[&"crafting"]
	_check(craft.is_visible_in_tree() and not ui._screens[&"inventory"].visible, "crafting stacks above inventory")
	var row_button := craft.find_child("Action", true, false) as Button
	_check(row_button != null and not row_button.disabled, "recipe creates an enabled action button")
	if row_button != null:
		row_button.pressed.emit()
	_check(_actions == [&"axe"], "craft button emits existing survival intent")
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	ui._input(esc)
	_check(ui._screens[&"inventory"].visible, "Escape closes only top modal")
	ui.close_top()
	ui.open_panel(&"crafting", "pot")
	_check(ui.station() == "pot" and ui._screens[&"crafting"] == craft, "pot reuses the same crafting view")
	await get_tree().process_frame
	ui.present_frame(true, false, _model("pot"))
	_check(ui._hud.visible and not ui.blocks_gameplay() and not craft.visible, "downed clears overlays but keeps HUD")
	ui.present_frame(false, false, {})
	_check(not ui._hud.visible and not ui._hotbar.visible, "returning to lobby clears run HUD and hotbar")
	ui._input(esc)
	_check(ui._screens[&"menu"].is_visible_in_tree() and not get_tree().paused, "Escape opens non-pausing game menu")
	ui._input(esc)
	_check(not ui.blocks_gameplay(), "Escape closes menu")
	ui.present_frame(true, true, _model("hands"))
	ui.open_panel(&"inventory")
	ui._screens[&"inventory"].emit_signal("slot_swap_requested", 0, 31)
	var slots := ui.pack.slots()
	_check(slots.size() == 32 and slots[0].is_empty() and slots[31].get("id") == &"fried_pork", "inventory can move an entire stack off the hotbar")
	ui._screens[&"inventory"].emit_signal("slot_swap_requested", 31, 7)
	ui.pack.selected = 7
	ui.present_frame(true, true, _model("hands"))
	_check(ui.pack.selected_item() == &"fried_pork" and ui.pack.slots()[31].is_empty(), "hotbar and inventory share order through refresh")
	print("[RunUI] %s · %d failed" % ["PASS" if _failures == 0 else "FAIL", _failures])
	get_tree().quit(0 if _failures == 0 else 1)

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		push_error(message)
