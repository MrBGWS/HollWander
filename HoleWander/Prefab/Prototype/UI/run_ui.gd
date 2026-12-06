extends CanvasLayer
## Scene-local overlay stack. HUD and hotbar are independent of modal panels.
signal click_captured

const HUD = preload("res://Prefab/Prototype/UI/Views/hud.tscn")
const HOTBAR = preload("res://Prefab/Prototype/UI/Views/hotbar.tscn")
const INVENTORY = preload("res://Prefab/Prototype/UI/Views/inventory.tscn")
const CRAFTING = preload("res://Prefab/Prototype/UI/Views/crafting.tscn")
const MENU = preload("res://Prefab/Prototype/UI/Views/game_menu.tscn")
const PackLayout = preload("res://Prefab/Prototype/UI/pack_layout.gd")
const SETTINGS_PATH := "user://prototype_controls.cfg"

var pack := PackLayout.new()
var sensitivity := 1.0
var volume := 1.0
var _hud: Control
var _hotbar: Control
var _screens: Dictionary[StringName, Control] = {}
var _stack: Array[StringName] = []
var _station := "hands"
var _restore_capture := false
var _active := false
var _can_open := false
var _can_capture := false
var _pot_here := false
var _drop_here := false
var _action: Callable
var _read_model: Callable

func setup(action: Callable, read_model: Callable) -> void:
	_action = action
	_read_model = read_model
	layer = 20
	_hud = HUD.instantiate()
	add_child(_hud)
	_hud.hide()
	_hotbar = HOTBAR.instantiate()
	add_child(_hotbar)
	_hotbar.hide()
	var scenes := {&"inventory": INVENTORY, &"crafting": CRAFTING, &"menu": MENU}
	for id: StringName in scenes:
		var view: Control = scenes[id].instantiate()
		add_child(view)
		view.hide()
		view.connect("close_requested", close_top)
		_screens[id] = view
		if id == &"menu":
			view.connect("exit_requested", _exit_game)
			view.connect("sensitivity_changed", _set_sensitivity)
			view.connect("volume_changed", _set_volume)
		else:
			view.connect("action_requested", _on_action)
	_screens[&"inventory"].connect("slot_swap_requested", _swap_slots)
	get_window().focus_exited.connect(_forget_capture)
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) == OK:
		sensitivity = clampf(float(config.get_value("local", "sensitivity", 1.0)), 0.25, 3.0)
		volume = clampf(float(config.get_value("local", "volume", 1.0)), 0.0, 1.0)
	_apply_volume()

func _set_sensitivity(value: float) -> void:
	sensitivity = clampf(value, 0.25, 3.0)
	_save_settings()

func _set_volume(value: float) -> void:
	volume = clampf(value, 0.0, 1.0)
	_apply_volume()
	_save_settings()

func _apply_volume() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.0001)))
	AudioServer.set_bus_mute(0, volume == 0.0)

func _save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value("local", "sensitivity", sensitivity)
	config.set_value("local", "volume", volume)
	var result := config.save(SETTINGS_PATH)
	if result != OK:
		push_warning("Could not save prototype settings: %s" % error_string(result))

func _exit_game() -> void:
	get_tree().quit()

func _forget_capture() -> void:
	_restore_capture = false
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func blocks_gameplay() -> bool:
	return not _stack.is_empty()

func station() -> String:
	return _station

func present_frame(active: bool, can_open: bool, model: Dictionary, can_capture := true) -> void:
	_active = active
	_can_open = can_open
	_can_capture = can_capture
	_pot_here = model.get("pot_ready", false)
	_drop_here = model.get("pick_up_near", false)
	_hud.visible = active
	_hotbar.visible = active
	if not can_open and blocks_gameplay() and _stack.back() != &"menu":
		clear_panels()
	if not active:
		return
	var view_model := _with_slots(model)
	_hud.call("render", view_model)
	_hotbar.call("render", view_model)
	if blocks_gameplay() and _stack.back() != &"menu":
		_screens[_stack.back()].call("render", view_model)

func _with_slots(model: Dictionary) -> Dictionary:
	var data := model.duplicate()
	data["slots"] = pack.update_items(model.get("items", []))
	data["selected_slot"] = pack.selected
	return data

func _swap_slots(from: int, to: int) -> void:
	if not _stack.is_empty() and _stack.back() == &"inventory" and _can_open:
		pack.swap(from, to)
		_show_top()

func open_panel(id: StringName, station_id := "hands") -> void:
	if not _screens.has(id) or (id != &"menu" and (not _active or not _can_open)):
		return
	if _stack.is_empty():
		_restore_capture = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		_screens[_stack.back()].hide()
	_stack.erase(id)
	_stack.append(id)
	_station = station_id
	_show_top()

func _show_top() -> void:
	var id: StringName = _stack.back()
	var view: Control = _screens[id]
	if id == &"menu":
		view.call("render", {"mode": "menu", "sensitivity": sensitivity, "volume": volume})
	else:
		view.call("render", _with_slots(_read_model.call(_station)))
	view.show()

func close_top() -> void:
	if _stack.is_empty():
		return
	_screens[_stack.pop_back()].hide()
	if not _stack.is_empty():
		_station = "hands"
		_show_top()
	elif _restore_capture:
		_capture()
	if _stack.is_empty():
		_restore_capture = false

func clear_panels() -> void:
	for view: Control in _screens.values():
		view.hide()
	_stack.clear()
	_restore_capture = false
	_station = "hands"

func _on_action(action: StringName) -> void:
	if not blocks_gameplay() or not _can_open:
		return
	if action == &"open_crafting":
		open_panel(&"crafting")
	else:
		_action.call(action)

func _capture() -> bool:
	if not _can_capture or not get_window().has_focus() or DisplayServer.get_name() == "headless":
		return false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	return true

func _unhandled_input(event: InputEvent) -> void:
	# Run after GUI handling: only clicks on the playfield capture, not title bar/buttons.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed \
			and not blocks_gameplay() and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and _capture():
		click_captured.emit()
		get_viewport().set_input_as_handled()

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	if key == KEY_ESCAPE:
		if blocks_gameplay():
			close_top()
		else:
			open_panel(&"menu")
		get_viewport().set_input_as_handled()
		return
	if not _active or not _can_open:
		return
	if blocks_gameplay():
		if (key == KEY_TAB and _stack.back() == &"inventory") or (key == KEY_C and _stack.back() == &"crafting"):
			close_top()
			get_viewport().set_input_as_handled()
		return
	if key >= KEY_1 and key <= KEY_8 and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		pack.selected = key - KEY_1
		get_viewport().set_input_as_handled()
		return
	match key:
		KEY_TAB: open_panel(&"inventory")
		KEY_C: open_panel(&"crafting")
		KEY_E:
			if not _pot_here or _drop_here or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				return
			open_panel(&"crafting", "pot")
		_: return
	get_viewport().set_input_as_handled()
