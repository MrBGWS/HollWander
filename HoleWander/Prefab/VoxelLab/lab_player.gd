extends CharacterBody3D

const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")

@export var move_speed := 5.5
@export var jump_speed := 5.0
@export var reach := 6.0
@onready var arm: SpringArm3D = $Arm
@onready var camera: Camera3D = $Arm/Camera3D
@onready var silhouette: Node3D = $Silhouette
var terrain: Terrain
var target_marker: MeshInstance3D
var controls_enabled := false
var is_local := true
var allow_reload := true
var edit_request: Callable
var combat_request: Callable
var surface_editor: Callable
var movement_filter: Callable
var input_managed := false
var suppress_dig_until_release := false
var look_sensitivity := 1.0
var downed := false
var _dodge_left := 0.0
var _dodge_direction := Vector3.ZERO
var _swing_tween: Tween
var tool_kind: int = Terrain.Tool.HAND
var status := ""
var _target := Vector3i(0, 128, 0)
var _dig_elapsed := 0.0
var _box := BoxShape3D.new()

func _ready() -> void:
	arm.add_excluded_object(get_rid())
	_box.size = Vector3.ONE * 0.998
	if not is_local:
		camera.current = false
		arm.process_mode = Node.PROCESS_MODE_DISABLED
	else:
		get_window().focus_exited.connect(_release_mouse)

func _release_mouse() -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _unhandled_input(event: InputEvent) -> void:
	if not is_local or not controls_enabled:
		return
	if not input_managed and event.is_action_pressed("esc"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_release_mouse()
		elif get_window().has_focus() and DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()
		return
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	if event is InputEventMouseMotion:
		arm.rotation.y = wrapf(arm.rotation.y - event.relative.x * 0.0025 * look_sensitivity, -PI, PI)
		arm.rotation.x = clampf(arm.rotation.x - event.relative.y * 0.0025 * look_sensitivity, -1.53, 0.65)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_F:
				if combat_request.is_valid():
					combat_request.call(&"attack", Vector3.ZERO)
			KEY_SHIFT:
				if combat_request.is_valid():
					combat_request.call(&"dodge", _move_direction())
			KEY_1: _equip(Terrain.Tool.HAND)
			KEY_2: _equip(Terrain.Tool.AXE)
			KEY_3: _equip(Terrain.Tool.PICK)
			KEY_R:
				if allow_reload:
					get_tree().reload_current_scene.call_deferred()

func _physics_process(delta: float) -> void:
	if not controls_enabled:
		return
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var rolling := _dodge_left > 0.0
	_dodge_left = maxf(0.0, _dodge_left - delta)
	var direction := Vector3.ZERO
	if not downed:
		direction = _dodge_direction if rolling else (_move_direction() if captured else Vector3.ZERO)
	var speed := move_speed * 2.05 if rolling else move_speed
	if movement_filter.is_valid() and not direction.is_zero_approx():
		direction = movement_filter.call(direction, speed)
	velocity.x = direction.x * speed
	velocity.z = direction.z * speed
	if not is_on_floor():
		velocity += get_gravity() * delta
	elif not downed and not rolling and captured and Input.is_physical_key_pressed(KEY_SPACE):
		velocity.y = jump_speed
	if direction.length_squared() > 0.01:
		silhouette.rotation.y = atan2(-direction.x, -direction.z)
	move_and_slide()
	if suppress_dig_until_release and not Input.is_action_pressed("left_click"):
		suppress_dig_until_release = false
	if captured and not downed and not rolling and surface_editor.is_valid() and not suppress_dig_until_release:
		surface_editor.call(delta)
	elif captured and not downed and not rolling and terrain != null:
		_update_edit(delta)
	else:
		if target_marker != null:
			target_marker.hide()
		_dig_elapsed = 0.0
		status = ""

func _move_direction() -> Vector3:
	var axes := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	return Vector3(axes.x, 0, axes.y).rotated(Vector3.UP, arm.rotation.y)

func start_dodge(direction: Vector3, duration: float) -> void:
	if not downed:
		_dodge_direction = direction
		_dodge_left = duration

func set_downed(value: bool) -> void:
	if value == downed:
		return
	downed = value
	if value:
		_dodge_left = 0.0
	silhouette.rotation.x = -1.38 if value else 0.0
	silhouette.position.y = 0.34 if value else 0.0

func reset_for_room() -> void:
	set_downed(false)
	_dodge_left = 0.0
	_equip(Terrain.Tool.HAND)
	velocity = Vector3.ZERO
	if target_marker != null:
		target_marker.hide()
	terrain = null
	target_marker = null
	status = ""

func show_swing() -> void:
	var swing := $Silhouette/Swing as Node3D
	if _swing_tween != null:
		_swing_tween.kill()
	swing.rotation.y = -0.95
	swing.show()
	_swing_tween = create_tween()
	_swing_tween.tween_property(swing, "rotation:y", 0.95, 0.19)
	_swing_tween.tween_callback(swing.hide)

func equip_tool(value: int) -> void:
	if tool_kind != value:
		_equip(value)

func _equip(value: int) -> void:
	tool_kind = value
	_dig_elapsed = 0.0

func _update_edit(delta: float) -> void:
	status = ""
	var hit := terrain.aim(camera.global_position, -camera.global_basis.z, reach + arm.spring_length)
	if hit == null or (Vector3(hit.position) + Vector3.ONE * 0.5).distance_to(terrain.to_local(global_position + Vector3.UP)) > reach:
		target_marker.hide()
		_dig_elapsed = 0.0
		return
	var p := hit.position
	if p != _target:
		_target = p
		_dig_elapsed = 0.0
	target_marker.global_position = terrain.to_global(Vector3(p) + Vector3.ONE * 0.5)
	target_marker.show()
	var seconds := terrain.dig_seconds(terrain.cell(p), tool_kind)
	var labels := ["空气", "朽壤", "岩石", "木头"]
	status = "%s  %s" % [labels[terrain.cell(p)], p]
	if Input.is_action_pressed("left_click"):
		if seconds < 0.0:
			status += "  ·  需要菌矿镐"
		else:
			_dig_elapsed += delta
			if _dig_elapsed >= seconds:
				if edit_request.is_valid():
					edit_request.call(p, tool_kind, false)
				else:
					terrain.mine(p, tool_kind)
				_dig_elapsed = 0.0
			else:
				status += "  ·  %d%%" % int(100.0 * _dig_elapsed / seconds)
	else:
		_dig_elapsed = 0.0
	if Input.is_action_just_pressed("right_click") and not _overlaps_player(hit.previous_position):
		if edit_request.is_valid():
			edit_request.call(hit.previous_position, tool_kind, true)
		else:
			terrain.place_soil(hit.previous_position)

func _overlaps_player(p: Vector3i) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _box
	query.transform.origin = terrain.to_global(Vector3(p) + Vector3.ONE * 0.5)
	query.collision_mask = 2
	return not get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()
