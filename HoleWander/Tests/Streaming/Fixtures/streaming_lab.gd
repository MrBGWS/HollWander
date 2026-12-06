extends Node3D
## Two overlapping vertical slabs, streamed around one logical horizontal coordinate.
const TERRAIN := "res://Prefab/Streaming/Core/stream_terrain.gd"
const FAR := "res://Prefab/Streaming/Far/far_terrain.gd"
const DEPTH := 72.0
@export var world_seed := 862351
@export_range(32, 96, 1) var view_radius := 64
@onready var player := $Player
@onready var status: Label = $UI/Status
var layers: Array[VoxelTerrain] = []
const StreamViewers = preload("res://Prefab/Streaming/stream_viewers.gd")
var viewers: StreamViewers
var _viewers_ready := false
var far_layers: Array[Node3D] = []
var _layer := 0
var _dig_wait := 0.0

func _ready() -> void:
	var terrain_script := load(TERRAIN) as Script
	var far_script := load(FAR) as Script if ResourceLoader.exists(FAR) else null
	for index in 2:
		var terrain := terrain_script.new() as VoxelTerrain
		terrain.call("configure", world_seed, index + 1)
		terrain.set("terminal", index == 1)
		terrain.position.y = -DEPTH * index
		add_child(terrain)
		layers.append(terrain)
		if far_script != null:
			var far_node := far_script.new() as Node3D
			terrain.add_child(far_node)
			far_node.set("near_radius", minf(48.0, view_radius - 12.0))
			far_node.set("overlap_drop", 0.7)
			far_node.call("configure", terrain.generator)
			far_layers.append(far_node)
	viewers = StreamViewers.new()
	add_child(viewers)
	_viewers_ready = viewers.configure(layers, far_layers, view_radius, false, 48)
	if not _viewers_ready:
		status.text = "流送地形的分层加载初始化失败"
		return
	player.surface_editor = _dig
	player.movement_filter = _filter_movement
	player.camera.far = 136.0
	player.camera.make_current()

func _physics_process(delta: float) -> void:
	if not _viewers_ready:
		return
	_dig_wait = maxf(0.0, _dig_wait - delta)
	var pos: Vector3 = player.global_position
	if _layer == 0 and pos.y < -60.0:
		_layer = 1
	viewers.update_local(1, pos, _layer, _layer == 0 and pos.y < -12.0)
	if not player.controls_enabled:
		var floor_sample := _ray(pos + Vector3.UP * 4, pos - Vector3.UP * 30)
		if not floor_sample.is_empty() and _ready_at(0, pos, 8.0):
			player.controls_enabled = true
	var space := "下层" if _layer == 1 else "上层"
	status.text = "%s · X %.1f / Z %.1f · 区块流送 %dm\n点击画面锁定 · WASD 移动 · 1 徒手 / 3 镐 · 长按左键挖掘" % [space, pos.x, pos.z, view_radius]
	if not player.controls_enabled:
		status.text += "\n正在等待出生点碰撞"

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		if DisplayServer.get_name() != "headless" and get_window().has_focus():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			player.suppress_dig_until_release = true
			get_viewport().set_input_as_handled()

func _ready_at(index: int, point: Vector3, radius: float) -> bool:
	var probe := Vector3(point.x, -DEPTH * index, point.z)
	return bool(layers[index].call("area_ready", probe, radius))

func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))

func _filter_movement(direction: Vector3, speed: float) -> Vector3:
	var pos: Vector3 = player.global_position
	var next := pos + direction * maxf(3.0, speed * 0.5)
	if not _ready_at(_layer, next, 3.0):
		return Vector3.ZERO
	if _layer == 0 and pos.y < -15.0 and not _ready_at(1, next, 12.0):
		return Vector3.ZERO
	return direction

func landing_ready(point: Vector3) -> bool:
	if not _ready_at(1, point, 12.0):
		return false
	var column := Vector3(point.x, -DEPTH, point.z)
	var support := _ray(column + Vector3.UP * 12.0, column - Vector3.UP * 26.0)
	return not support.is_empty()

func _dig(_delta: float) -> void:
	if _dig_wait > 0.0 or not Input.is_action_pressed("left_click"):
		return
	var camera: Camera3D = player.camera
	var start := camera.global_position
	var hit := _ray(start, start - camera.global_basis.z * 8.0)
	if hit.is_empty() or player.global_position.distance_to(hit.position) > 6.0:
		return
	var position: Vector3 = hit.position
	var local_y := position.y + DEPTH * _layer
	# Pin the lower viewer directly below before making the final rock cut.
	if _layer == 0 and local_y < -17.0 and not landing_ready(position):
		return
	var normal: Vector3 = hit.normal
	if layers[_layer].call("edit_brush", position - normal * 0.4, 1.65, player.tool_kind == 2):
		_dig_wait = 0.24
