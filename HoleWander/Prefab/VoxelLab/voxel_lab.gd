extends Node3D

const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
signal bottom_crossed

@onready var terrain: Terrain = get_node_or_null("Terrain")
@onready var player: Player = get_node_or_null("Player")
@onready var status: Label = get_node_or_null("HUD/Status")
var fell_through := false
var embedded := false
var safety_floor := true
var build_boundary := true
var wall_bottom := -28.5

func configure_as_layer() -> void:
	embedded = true
	for child_name in ["Player", "HUD", "WorldEnvironment", "Sun"]:
		var child := get_node(child_name)
		remove_child(child)
		child.free()

func _ready() -> void:
	if build_boundary:
		_make_boundary()
	if embedded:
		return
	player.terrain = terrain
	player.target_marker = $Target
	player.camera.make_current()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(_delta: float) -> void:
	if embedded:
		return
	if not player.controls_enabled:
		if not terrain.data_is_ready() or not terrain.is_area_meshed(Terrain.EDIT_BOUNDS):
			return
		player.controls_enabled = true
	var p := player.global_position
	if not fell_through and p.y < Layout.BOTTOM_Y - 1.25 and Layout.in_map(Vector3i(p.floor())):
		fell_through = true
		bottom_crossed.emit()
	var name_text: String = ["徒手", "菌盖斧", "菌矿镐"][player.tool_kind]
	status.text = "已穿过底层 · 这里是测试落地点，R 重置" if fell_through else "%s     %s" % [name_text, player.status]

func _make_boundary() -> void:
	var mid := Layout.MAP_SIZE * 0.5
	var width := float(Layout.MAP_SIZE)
	# 联机连续空间的上层不放兜底板；侧壁向下接到下层，空中可横向移动。
	if safety_floor:
		_make_box(Vector3(mid, -28, mid), Vector3(width, 1, width), Color("2f6970"))
	var wall_top := 4.5
	var height := wall_top - wall_bottom
	var center := (wall_top + wall_bottom) * 0.5
	_make_box(Vector3(-0.5, center, mid), Vector3(1, height, width), Color("364753"))
	_make_box(Vector3(width + 0.5, center, mid), Vector3(1, height, width), Color("364753"))
	_make_box(Vector3(mid, center, -0.5), Vector3(width + 2, height, 1), Color("364753"))
	_make_box(Vector3(mid, center, width + 0.5), Vector3(width + 2, height, 1), Color("364753"))

func _make_box(center: Vector3, dimensions: Vector3, tint: Color) -> void:
	var body := StaticBody3D.new()
	body.position = center
	var collider := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = dimensions
	collider.shape = box_shape
	body.add_child(collider)
	var visual := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = dimensions
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	box_mesh.material = material
	visual.mesh = box_mesh
	body.add_child(visual)
	add_child(body)
