extends Control
## Local menu navigation only; the overlay manager handles show/hide and applies settings.

signal close_requested
signal exit_requested
signal sensitivity_changed(value: float)
signal volume_changed(value: float)

var _mode := "menu"


func _ready() -> void:
	render({})
	_focus_page()


## Optional keys: mode (menu/settings/exit), sensitivity (multiplier), volume (linear).
## Omit mode to preserve the current page. External updates don't emit change signals.
func render(model: Dictionary) -> void:
	if model.has("sensitivity"):
		%Sensitivity.set_value_no_signal(float(model["sensitivity"]))
	if model.has("volume"):
		%Volume.set_value_no_signal(float(model["volume"]))
	_update_sensitivity_label(%Sensitivity.value)
	_update_volume_label(%Volume.value)
	if model.has("mode"):
		_show_mode(str(model["mode"]))


func _show_mode(mode: String) -> void:
	if mode != "settings" and mode != "exit":
		mode = "menu"
	if _mode == mode:
		return
	_mode = mode
	%MenuPage.visible = mode == "menu"
	%SettingsPage.visible = mode == "settings"
	%ExitPage.visible = mode == "exit"
	_focus_page()


func _focus_page() -> void:
	if not is_node_ready() or not is_visible_in_tree():
		return
	match _mode:
		"settings": %Sensitivity.grab_focus()
		"exit": %CancelExit.grab_focus()
		_: %Continue.grab_focus()


func _on_continue_pressed() -> void:
	close_requested.emit()


func _on_settings_pressed() -> void:
	_show_mode("settings")


func _on_exit_pressed() -> void:
	_show_mode("exit")


func _on_back_pressed() -> void:
	_show_mode("menu")


func _on_confirm_exit_pressed() -> void:
	exit_requested.emit()


func _on_sensitivity_value_changed(value: float) -> void:
	_update_sensitivity_label(value)
	sensitivity_changed.emit(value)


func _on_volume_value_changed(value: float) -> void:
	_update_volume_label(value)
	volume_changed.emit(value)


func _update_sensitivity_label(value: float) -> void:
	%SensitivityValue.text = "%.2fx" % value


func _update_volume_label(value: float) -> void:
	%VolumeValue.text = "%d%%" % roundi(value * 100.0)
