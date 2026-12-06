extends VoxelTerrain
## 格子是事实来源。这里负责规则与提交；角色只提交选格和工具意图。

const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const EDIT_BOUNDS := AABB(Vector3(0, -20, 0), Vector3(32, 28, 32))
const NEIGHBORS: Array[Vector3i] = [Vector3i.UP, Vector3i.LEFT, Vector3i.RIGHT,
	Vector3i.FORWARD, Vector3i.BACK, Vector3i.DOWN]

enum Tool { HAND, AXE, PICK }

@export_group("挖掘耗时（秒）")
@export var soil_seconds := 0.65
@export var hand_wood_seconds := 1.25
@export var axe_wood_seconds := 0.24
@export var rock_seconds := 0.38
@export_group("测试体素颜色")
@export var soil_color := Color("85507a")
@export var rock_color := Color("a3b8c6")
@export var wood_color := Color("cb8e4e")

@export var with_test_shafts := true

var _tool: VoxelTool

func _ready() -> void:
	_tool = get_voxel_tool()
	_tool.channel = VoxelBuffer.CHANNEL_TYPE

func _enter_tree() -> void:
	# 先配好参数，再让常驻 Viewer 载入整个有限测试图。
	bounds = AABB(Vector3(0, -32, 0), Vector3(32, 48, 32))
	max_view_distance = 64
	collision_layer = 1
	collision_mask = 0
	var library := VoxelBlockyLibrary.new()
	library.add_model(VoxelBlockyModelEmpty.new()) # 空气必须是 0。
	for tint: Color in [soil_color, rock_color, wood_color]:
		var model := VoxelBlockyModelCube.new()
		var material := StandardMaterial3D.new()
		material.albedo_color = tint
		model.set_material_override(0, material)
		library.add_model(model)
	library.bake()
	var block_mesher := VoxelMesherBlocky.new()
	block_mesher.library = library
	mesher = block_mesher
	var layout := Layout.new()
	layout.with_test_shafts = with_test_shafts
	generator = layout

func data_is_ready() -> bool:
	return _tool != null and _tool.is_area_editable(EDIT_BOUNDS)

func cell(p: Vector3i) -> int:
	if not EDIT_BOUNDS.has_point(Vector3(p)):
		return Layout.Cell.AIR
	return _tool.get_voxel(p)

func aim(origin: Vector3, direction: Vector3, reach: float) -> VoxelRaycastResult:
	return _tool.raycast(origin, direction, reach)

# The host sends resolved cell values instead of replaying tool intents on replicas.
func apply_patch(cells: Array[Vector3i], material: int) -> void:
	for p: Vector3i in cells:
		_tool.set_voxel(p, material)

func dig_seconds(material: int, tool_kind: int) -> float:
	match material:
		Layout.Cell.SOIL:
			return soil_seconds
		Layout.Cell.WOOD:
			return axe_wood_seconds if tool_kind == Tool.AXE else hand_wood_seconds
		Layout.Cell.ROCK:
			return rock_seconds if tool_kind == Tool.PICK else -1.0
	return -1.0

func mine(p: Vector3i, tool_kind: int) -> Array[Vector3i]:
	var removed: Array[Vector3i] = []
	if not data_is_ready() or dig_seconds(cell(p), tool_kind) < 0.0:
		return removed
	_tool.set_voxel(p, Layout.Cell.AIR)
	removed.append(p)
	var detached: Dictionary[Vector3i, bool] = {}
	for offset: Vector3i in NEIGHBORS:
		var start := p + offset
		if cell(start) == Layout.Cell.AIR or detached.has(start):
			continue
		var component := _unsupported_component(start)
		for part: Vector3i in component:
			detached[part] = true
	for part: Vector3i in detached:
		_tool.set_voxel(part, Layout.Cell.AIR)
		removed.append(part)
	return removed

func place_soil(p: Vector3i) -> bool:
	# 底板挖掉后可在邻格有支撑时以朽壤回填；不会生成新的锚点。
	if not data_is_ready() or not EDIT_BOUNDS.has_point(Vector3(p)) or cell(p) != Layout.Cell.AIR:
		return false
	for offset: Vector3i in NEIGHBORS:
		if cell(p + offset) != Layout.Cell.AIR:
			_tool.set_voxel(p, Layout.Cell.SOIL)
			return true
	return false

func _unsupported_component(start: Vector3i) -> Array[Vector3i]:
	var visited: Dictionary[Vector3i, bool] = {start: true}
	var stack: Array[Vector3i] = [start]
	while not stack.is_empty():
		var p: Vector3i = stack.pop_back()
		if p.y == Layout.BOTTOM_Y and cell(p) == Layout.Cell.ROCK:
			return []
		for offset: Vector3i in NEIGHBORS:
			var next := p + offset
			if not visited.has(next) and cell(next) != Layout.Cell.AIR:
				visited[next] = true
				stack.append(next)
	return visited.keys()
