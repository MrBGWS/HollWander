extends Node3D
## 独立的平滑几何试验。角色沿用原控制器，原方块实验和联机不接这个后端。

const Terrain = preload("res://Tests/SmoothLab/Fixture/smooth_terrain.gd")
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
const Tools = preload("res://Prefab/VoxelLab/lab_terrain.gd")

@export_range(0.8, 2.8, 0.05) var brush_radius := 1.65
@export var hand_seconds := 0.42
@export var pick_seconds := 0.22
@onready var terrain: Terrain = $Terrain
@onready var player: Player = $Player
@onready var marker: MeshInstance3D = $BrushIndicator
@onready var status: Label = $HUD/Status
var _brush_left := 0.0

func _ready() -> void:
	player.camera.make_current()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
	if not player.controls_enabled:
		if not terrain.data_is_ready() or not terrain.is_area_meshed(Terrain.EDIT_BOUNDS):
			return
		var spawn := player.global_position
		var floor_ray := PhysicsRayQueryParameters3D.create(spawn + Vector3.UP, spawn - Vector3.UP * 9.0, 1)
		if get_world_3d().direct_space_state.intersect_ray(floor_ray).is_empty():
			return
		player.controls_enabled = true
	var pick := player.tool_kind == Tools.Tool.PICK
	var tool := "菌矿镐" if pick else "菌盖斧（此图无树）" if player.tool_kind == Tools.Tool.AXE else "徒手"
	status.text = "%s · 朝脚边或坡面瞄准" % tool
	_brush_left = maxf(0.0, _brush_left - delta)
	marker.hide()
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	var direction := -player.camera.global_basis.z.normalized()
	var origin := player.camera.global_position
	var hit := aim_surface(origin, direction, player.reach + player.arm.spring_length)
	if hit.is_empty():
		return
	var surface: Vector3 = hit.position
	if (player.global_position + Vector3.UP * 0.82).distance_to(surface) > player.reach:
		return
	var carve_center := surface + direction * 0.38
	var fill_center := surface - direction * 0.50
	marker.global_position = surface
	marker.show()
	var rock := terrain.is_rock_surface(surface)
	status.text = "%s   ·   %s" % [tool, "岩层（需菌矿镐）" if rock and not pick else "岩层" if rock else "朽壤"]
	if Input.is_action_just_pressed("right_click"):
		if _fill_overlaps_player(fill_center):
			status.text += "   ·   距身体太近，不能回填"
		elif terrain.fill(fill_center, brush_radius):
			_brush_left = 0.25
	elif Input.is_action_pressed("left_click") and _brush_left <= 0.0:
		_brush_left = pick_seconds if pick else hand_seconds
		if not terrain.carve(carve_center, brush_radius, pick):
			status.text += "   ·   此处无可挖材料"

func aim_surface(origin: Vector3, direction: Vector3, reach: float) -> Dictionary:
	# Use the actual triangulated surface, not the first integer SDF sample.
	var ray := PhysicsRayQueryParameters3D.create(origin, origin + direction.normalized() * reach, 1)
	ray.exclude = [$SafetyPlatform.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(ray)

func _fill_overlaps_player(center: Vector3) -> bool:
	var feet := player.global_position
	var spine := Vector3(feet.x, clampf(center.y, feet.y + 0.53, feet.y + 1.10), feet.z)
	return spine.distance_to(center) < brush_radius + 0.60
