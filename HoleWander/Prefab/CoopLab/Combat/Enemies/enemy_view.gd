extends Node3D
## Shared presentation for host and guests. This branch never contains a physics body.

const Stats = preload("res://Prefab/CoopLab/Combat/Enemies/enemy_stats.gd")
const ORANGE := Color(1.0, 0.25, 0.05, 0.45)
const YELLOW := Color(1.0, 0.72, 0.08, 0.4)
const RED := Color(1.0, 0.08, 0.05, 0.53)

var _model: Node3D
var _label: Label3D
var _ring: MeshInstance3D
var _lane: MeshInstance3D
var _material: StandardMaterial3D
var _display_name: String
var _remote: bool
var _has_pose := false
var _feet: Vector3
var _yaw: float

func setup(stats: Stats, remote: bool) -> void:
	_display_name = stats.display_name
	_remote = remote
	set_process(remote)
	_model = stats.appearance.instantiate() as Node3D
	add_child(_model)
	_label = Label3D.new()
	_label.position.y = maxf(stats.body_height + 0.25, 1.55)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.pixel_size = 0.004
	_label.font_size = 42
	_label.modulate = Color("ffe5b3")
	add_child(_label)
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.albedo_color = ORANGE
	var circle := CylinderMesh.new()
	circle.top_radius = 0.5
	circle.bottom_radius = 0.5
	circle.height = 0.025
	circle.radial_segments = 48
	_ring = _new_tell("QuakeCircle", circle)
	var lane := BoxMesh.new()
	lane.size = Vector3(1, 0.025, 1)
	_lane = _new_tell("ChargeLane", lane)

func _new_tell(node_name: String, mesh: Mesh) -> MeshInstance3D:
	var tell := MeshInstance3D.new()
	tell.name = node_name
	tell.mesh = mesh
	tell.material_override = _material
	tell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tell.top_level = true
	tell.hide()
	add_child(tell)
	return tell

func present_pose(data: Dictionary) -> void:
	var old_feet := _feet
	_feet = data.feet
	_yaw = data.yaw
	if not _remote or not _has_pose or old_feet.distance_to(_feet) > 2.5:
		global_position = _feet
		rotation.y = _yaw
		reset_physics_interpolation()
	_has_pose = true
	var text := "%s  %d/%d" % [_display_name, ceili(data.hp), ceili(data.max_hp)]
	if _label.text != text:
		_label.text = text
	_model.scale = Vector3.ONE
	_model.rotation.x = 0.0
	match String(data.action):
		"quake_windup": _model.scale = Vector3(1.15, 0.75, 1.15)
		"quake_jump": _model.scale = Vector3(0.92, 1.12, 0.92)
		"gore_windup": _model.rotation.x = 0.24
		"gore", "charge": _model.rotation.x = -0.17
		"charge_windup": _model.scale = Vector3(1.05, 0.82, 1.07)
		"recover": _model.scale.y = 0.88
	_ring.visible = data.tell == "circle"
	_lane.visible = data.tell == "lane"
	var tell_center: Vector3 = data.tell_origin
	tell_center.y += 0.04
	if _ring.visible:
		_ring.global_position = tell_center
		_ring.scale = Vector3(data.tell_width, 1, data.tell_width)
		_material.albedo_color = ORANGE if data.action == "quake_windup" else RED
	elif _lane.visible:
		var lane_yaw := Basis(Vector3.UP, _yaw)
		_lane.rotation.y = _yaw
		_lane.scale = Vector3(data.tell_width, 1, data.tell_length)
		_lane.global_position = tell_center + lane_yaw * Vector3(0, 0, -float(data.tell_length) * 0.5)
		_material.albedo_color = RED if data.action == "charge" else YELLOW

func _process(delta: float) -> void:
	if not _has_pose:
		return
	var amount := 1.0 - exp(-24.0 * delta)
	global_position = global_position.lerp(_feet, amount)
	rotation.y = lerp_angle(rotation.y, _yaw, amount)
