extends "res://Prefab/Streaming/streaming_coop.gd"
## Playable run adapter. It deliberately keeps the older block lab as a regression fixture.

const RunUI = preload("res://Prefab/Prototype/UI/run_ui.gd")
const ForestConfig = preload("res://Prefab/Prototype/Ecology/forest_config.gd")
const FOREST_PATH := "res://Prefab/Prototype/Ecology/forest_terrain.gd"
const BOSS_PATH := "res://Prefab/Prototype/Boss/brood_boss.tscn"
const CHARACTER_PATH := "res://Prefab/Prototype/Character/character_visual.tscn"
const FOREST_BOUNDS := AABB(Vector3(0, -32, 0), Vector3(32, 48, 32))
const BRUSH_RADIUS := 1.65
const BOSS_XZ := Vector2(27, 8)
@export var use_streaming := false
@export var world_seed := 862351
@export var forest_config: ForestConfig = ForestConfig.new()
@onready var survival: Node = $Survival
var _brush_timer := 0.0
var _surface_queue: Array[Dictionary] = []
var _forest_patches: Dictionary[int, Array] = {}
var _marker: MeshInstance3D
var _run_ui: RunUI
var _ui_model_cache: Dictionary = {}
var _ui_refresh_left := 0.0

func _ready() -> void:
	super._ready()
	var cursor_hint := shell.get_node("Interface/Frame/SessionCard/SessionRow/Readout/CursorHint") as Label
	cursor_hint.text = "点击画面锁定鼠标 · Esc 菜单 · 切窗释放"
	survival.configure(self)
	_run_ui = RunUI.new()
	_run_ui.name = "RunUI"
	add_child(_run_ui)
	_run_ui.setup(survival.request_action, _survival_ui_model)
	_run_ui.click_captured.connect(func():
		var body: Player = players.get(multiplayer.get_unique_id())
		if body != null:
			body.suppress_dig_until_release = true)
	player_added.connect(_prototype_player_added)
	run_began.connect(_prototype_run_began)
	run_cleared.connect(_prototype_run_cleared)
	combat.field.enemy_defeated.connect(_enemy_loot)
	var sphere := SphereMesh.new()
	sphere.radius = 0.08
	sphere.height = 0.16
	var tint := StandardMaterial3D.new()
	tint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tint.albedo_color = Color("ffca71")
	sphere.material = tint
	_marker = MeshInstance3D.new()
	_marker.mesh = sphere
	_marker.hide()
	add_child(_marker)
	if ResourceLoader.exists(BOSS_PATH):
		var scene := load(BOSS_PATH) as PackedScene
		combat.install_boss(scene.instantiate(), _boss_loot)

func _client_connected() -> void:
	# The server's reliable seed packet must arrive before a replica builds terrain.
	shell.set_connection("已连接 · 接收世界种子", true)

func _peer_joined(id: int) -> void:
	if _is_host() and not _started and assignment.size() == 1:
		_world_seed.rpc_id(id, world_seed)
	super._peer_joined(id)

@rpc("authority", "call_remote", "reliable")
func _world_seed(seed_value: int) -> void:
	world_seed = seed_value
	_prepare_world()
	shell.set_connection("已加入 · 一起站上压塌板", true)

func _ensure_stage(layer: int) -> Stage:
	if stages.has(layer):
		return stages[layer]
	if not ResourceLoader.exists(FOREST_PATH):
		push_error("Missing prototype ecology: " + FOREST_PATH)
		return null
	var stage := Stage.new()
	stage.name = "Layer%d" % layer
	stage.embedded = true
	stage.position = stage_origin(layer)
	if layer == 1:
		stage.safety_floor = false
		stage.wall_bottom = stage_origin(2).y + 4.5
	var forest: Variant = load(FOREST_PATH).new()
	forest.name = "Forest"
	forest.world_seed = world_seed
	forest.depth_layer = layer
	forest.config = forest_config
	stage.add_child(forest)
	var viewer := VoxelViewer.new()
	viewer.position = Vector3(16, -8, 16)
	viewer.view_distance = 56
	stage.add_child(viewer)
	stages[layer] = stage
	$Levels.add_child(stage)
	if layer == 1:
		_waypoint(stage, forest, Vector2(16, 13), "蘑菇森林 · 前方偏右为育母菇")
		_waypoint(stage, forest, Vector2(16, 20), "南侧：震地菇、香菇猪")
	else:
		_waypoint(stage, forest, Vector2(16, 16), "已到达 · 蘑菇森林下方")
	return stage

func _waypoint(stage: Node3D, forest: Variant, spot: Vector2, text: String) -> void:
	var sign_node := Label3D.new()
	sign_node.text = text
	sign_node.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign_node.pixel_size = 0.012
	sign_node.font_size = 42
	sign_node.modulate = Color("ffe1a3")
	stage.add_child(sign_node)
	var surface_y: float = float(forest.height_at(spot.x, spot.y)) + stage.global_position.y if forest is Stream else float(forest.surface_height(spot.x, spot.y))
	sign_node.global_position = Vector3(spot.x, surface_y + 2.1, spot.y)

func _forest(layer: int) -> Variant:
	return stages[layer].get_node("Forest") if stages.has(layer) else null

func _stream_enabled() -> bool:
	return use_streaming

func _prepare_world() -> void:
	var already_prepared := not stages.is_empty()
	super._prepare_world()
	if use_streaming and not already_prepared and _ready_viewers:
		var upper := _stream(1)
		var lower := _stream(2)
		_waypoint(stages[1], upper, Vector2(16, 13), "蘑菇森林 · 前方偏右为育母菇")
		_waypoint(stages[1], upper, Vector2(16, 20), "南侧：震地菇、香菇猪")
		_waypoint(stages[2], lower, Vector2(16, 16), "已到达 · 蘑菇森林下方")

func _stream_seed() -> int:
	return world_seed

func _uses_sandbox_rules() -> bool:
	return false

func _stream_clearings(depth: int) -> Array[Vector3]:
	return [Vector3(BOSS_XZ.x, BOSS_XZ.y, 5.5)] if depth == 1 else []

func stage_origin(layer: int) -> Vector3:
	if use_streaming and layer == 2:
		return Vector3.DOWN * 72.0
	return super.stage_origin(layer)

func _layer_ready(layer: int) -> bool:
	if use_streaming:
		if not super._layer_ready(layer):
			return false
		if layer == 1 and _is_host():
			var spots: Array[Vector3] = [Vector3(BOSS_XZ.x, 0.0, BOSS_XZ.y)]
			spots.append_array(combat.field.starter_spawn_offsets())
			for spot in spots:
				if not _stream_spawn_floor(spot).is_finite():
					return false
		return true
	var forest: Variant = _forest(layer)
	return forest != null and forest.data_is_ready() and forest.is_area_meshed(FOREST_BOUNDS) and _forest_patches.get(layer, []).is_empty()

func _stream_spawn_floor(spot: Vector3) -> Vector3:
	var center := Vector3(spot.x, stage_origin(1).y, spot.z)
	if not survival_area_ready(1, center, 2.0):
		return Vector3.INF
	var hit := _stream_floor_hit(1, center + Vector3.UP * 12.0, center - Vector3.UP * 24.0)
	return hit.position if not hit.is_empty() and hit.normal.y > 0.5 else Vector3.INF

func _start_round_enemies() -> void:
	if use_streaming:
		combat.start_enemies(stage_origin(1), _stream_spawn_floor)
	else:
		super._start_round_enemies()

func _prototype_player_added(id: int) -> void:
	survival.register_player(id)
	var body: Player = players[id]
	var visual_scene := load(CHARACTER_PATH) as PackedScene
	if visual_scene != null:
		body.silhouette.get_node("Body").hide()
		body.silhouette.get_node("Cap").hide()
		body.silhouette.add_child(visual_scene.instantiate())
	if id == multiplayer.get_unique_id():
		body.surface_editor = _local_edit
		body.input_managed = true
		body.look_sensitivity = _run_ui.sensitivity

func _prototype_run_began(epoch: int) -> void:
	survival.begin(epoch)
	if _is_host():
		var site := Vector3(BOSS_XZ.x, 0.0, BOSS_XZ.y)
		if use_streaming:
			site = _stream_spawn_floor(site)
		else:
			site.y = _forest(1).surface_height(BOSS_XZ.x, BOSS_XZ.y)
		if site.is_finite():
			combat.start_boss(site, world_seed)

func _prototype_run_cleared(epoch: int) -> void:
	_run_ui.clear_panels()
	_run_ui.pack.reset()
	_run_ui.present_frame(false, false, {}, false)
	_ui_model_cache.clear()
	_ui_refresh_left = 0.0
	_brush_timer = 0.0
	_surface_queue.clear()
	_forest_patches.clear()
	_marker.hide()
	survival.reset(epoch)
	for id: int in players:
		survival.register_player(id)

func _enemy_loot(kind: StringName, feet: Vector3) -> void:
	if _is_host():
		var item := &"hard_cap" if kind == &"quake_mushroom" else &"pork"
		survival.drop_item(item, 5 if item == &"hard_cap" else 3, feet, 1)

func _boss_loot(feet: Vector3) -> void:
	if _is_host():
		# Separate stacks let two players claim one each without a transfer menu.
		survival.drop_item(&"mycelium_ore", 2, feet + Vector3.LEFT * 0.95, 1)
		survival.drop_item(&"mycelium_ore", 1, feet + Vector3.RIGHT * 0.95, 1)

func melee_damage(id: int, base_damage: float) -> float:
	# Auto-use the crafted axe for melee; terrain tools are selected separately.
	return base_damage * 1.4 if survival.has_tool(id, Terrain.Tool.AXE) else base_damage

func _bind_layer_controls(_body: Player, _layer: int) -> void:
	_marker.hide()
	_brush_timer = 0.0

func _process_host() -> void:
	super._process_host()
	for event: Dictionary in _surface_queue:
		_commit_surface(event.id, event.layer, event.hit, event.normal, event.tool, event.place)
	_surface_queue.clear()

func _falling_between_layers(id: int) -> bool:
	if use_streaming:
		return super._falling_between_layers(id)
	return (assignment[id] == 0 and _started) or (assignment[id] == 1 and _pose[id].y < -24.75)

func _physics_process(delta: float) -> void:
	_ui_refresh_left -= delta
	super._physics_process(delta)

func _survival_ui_model(station: String) -> Dictionary:
	return survival.ui_model(multiplayer.get_unique_id(), station)

func _update_hud(me: int) -> void:
	if combat.downed.get(me, false) or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		_marker.hide()
	if not combat_can_act(me):
		_run_ui.present_frame(false, false, {}, players.has(me))
		_ui_refresh_left = 0.0
		super._update_hud(me)
		return
	var body := players[me]
	var other := ""
	for id: int in assignment:
		if id != me:
			other = "队友：下落中" if _falling_between_layers(id) else "队友：第 %d 层" % assignment[id]
			if combat.downed.get(id, false):
				other += " · 倒地 %d/2" % int(combat.rescue_hits.get(id, 0))
	body.look_sensitivity = _run_ui.sensitivity
	var biome := "蘑菇森林" if assignment[me] == 1 else "下层 · 原型到达点"
	shell.set_play_hud("", false)
	if _ui_refresh_left <= 0.0 or _ui_model_cache.get("station") != _run_ui.station():
		_ui_refresh_left = 0.12
		_ui_model_cache = survival.ui_model(me, _run_ui.station())
	var down := bool(combat.downed.get(me, false))
	var prompt := String(_ui_model_cache.get("prompt", ""))
	if down:
		prompt = combat.hud_text(me)
	var goal := "砍菌木、打倒震地菇；按 C 查看菌盖斧配方。"
	if assignment[me] == 2:
		goal = "已抵达下层 · 等待队友会合"
	elif survival.has_tool(me, Terrain.Tool.PICK):
		goal = "用 Tab 将菌矿镐放入第一行，按对应数字装备，找一处普通岩层挖穿。"
	elif survival.has_tool(me, Terrain.Tool.AXE):
		goal = "可先扎营烹饪，再挑战育母菇；用菌丝矿制作菌矿镐。"
	var model := _ui_model_cache.duplicate()
	model.merge({"health": combat.health.get(me, 0.0), "health_max": combat.health_limit(me),
		"stamina": combat.stamina.get(me, 0.0), "stamina_max": combat.stamina_limit(me),
		"title": biome, "teammate": other, "tool": ["徒手", "菌盖斧", "菌矿镐"][body.tool_kind], "target": body.status,
		"goal": goal, "prompt": prompt}, true)
	_run_ui.present_frame(true, not down, model)
	match _run_ui.pack.selected_item():
		&"axe": body.equip_tool(Terrain.Tool.AXE)
		&"pick": body.equip_tool(Terrain.Tool.PICK)
		_: body.equip_tool(Terrain.Tool.HAND)

func _local_edit(delta: float) -> void:
	var me := multiplayer.get_unique_id()
	_marker.hide()
	_brush_timer = maxf(0.0, _brush_timer - delta)
	if not combat_can_act(me):
		return
	var body := players[me]
	body.status = ""
	var layer: int = assignment[me]
	var camera := body.camera
	var from := camera.global_position
	var ray := PhysicsRayQueryParameters3D.create(from, from - camera.global_basis.z * (body.reach + body.arm.spring_length), 1)
	var aim := get_world_3d().direct_space_state.intersect_ray(ray)
	if aim.is_empty() or not (aim.position is Vector3):
		return
	var hit: Vector3 = aim.position
	var normal: Vector3 = aim.normal
	if hit.distance_to(body.global_position + Vector3.UP) > body.reach or not _in_layer(layer, hit):
		return
	var kind: StringName
	var tool := body.tool_kind
	var blocked := false
	var needs_pick := false
	if use_streaming:
		if aim.collider != null and aim.collider.has_meta(&"stream_tree"):
			kind = &"wood" # Streamed trees are objects, not terrain voxels.
			body.status = "菌木"
		elif aim.collider != _stream(layer):
			return
		else:
			var voxel := _stream(layer).surface_voxel(hit)
			kind = voxel.id
			body.status = voxel.display_name
			blocked = not voxel.can_dig(tool == Terrain.Tool.PICK)
			needs_pick = blocked and tool != Terrain.Tool.PICK and voxel.pick_diggable
	else:
		var forest: Variant = _forest(layer)
		if forest == null or not forest.data_is_ready():
			return
		kind = forest.describe_surface(hit, normal)
		var material_names := {&"soil": "朽壤", &"wood": "菌木", &"rock": "岩层", &"ore": "菌丝矿", &"bedrock": "基岩"}
		body.status = material_names.get(kind, "地形")
		needs_pick = (kind == &"rock" or kind == &"ore") and tool != Terrain.Tool.PICK
		blocked = needs_pick or kind == &"bedrock"
	_marker.global_position = hit
	_marker.show()
	if Input.is_action_just_pressed("right_click"):
		try_surface_edit(hit, normal, tool, true)
	elif Input.is_action_pressed("left_click") and _brush_timer <= 0.0:
		if not survival.has_tool(me, tool):
			body.status += " · 请先制作该工具"
		elif needs_pick:
			body.status += " · 需要菌矿镐"
		elif blocked:
			body.status += " · 不可挖掘"
		else:
			_brush_timer = 0.24 if tool == Terrain.Tool.PICK or (kind == &"wood" and tool == Terrain.Tool.AXE) else (0.72 if kind == &"wood" else 0.42)
			try_surface_edit(hit, normal, tool)

func try_surface_edit(hit: Vector3, normal: Vector3, tool: int, place: bool = false) -> void:
	if _peer == null:
		return
	var me := multiplayer.get_unique_id()
	var layer: int = assignment.get(me, 0)
	if _is_host():
		_enqueue_surface(me, layer, hit, normal, tool, place)
	else:
		_surface_request.rpc_id(HOST, combat.round_id, layer, hit, normal, tool, place)

@rpc("any_peer", "call_remote", "reliable")
func _surface_request(epoch: int, layer: int, hit: Vector3, normal: Vector3, tool: int, place: bool) -> void:
	if _is_host() and epoch == combat.round_id:
		_enqueue_surface(multiplayer.get_remote_sender_id(), layer, hit, normal, tool, place)

func _enqueue_surface(id: int, layer: int, hit: Vector3, normal: Vector3, tool: int, place: bool) -> void:
	if _surface_queue.size() < 32:
		_surface_queue.append({"id": id, "layer": layer, "hit": hit, "normal": normal, "tool": tool, "place": place})

func _in_layer(layer: int, point: Vector3) -> bool:
	if use_streaming:
		var relative := point - stage_origin(layer)
		return layer in [1, 2] and absf(relative.x) < Stream.WORLD_RADIUS and absf(relative.z) < Stream.WORLD_RADIUS and relative.y >= -25.0 and relative.y <= 16.0
	return layer in [1, 2] and FOREST_BOUNDS.has_point(point - stage_origin(layer))

func _commit_surface(id: int, layer: int, hit: Vector3, normal: Vector3, tool: int, place: bool) -> void:
	if not combat_can_act(id) or not combat.is_alive(id) or assignment.get(id) != layer or not _in_layer(layer, hit):
		return
	if not hit.is_finite() or not normal.is_finite() or not survival.has_tool(id, tool):
		return
	if hit.distance_to(combat_feet(id) + Vector3.UP) > players[id].reach + 0.65:
		return
	if use_streaming:
		_commit_stream_surface(id, hit, tool == Terrain.Tool.PICK, place, 2 if tool == Terrain.Tool.AXE else 1)
		return
	var center := hit + normal.normalized() * (0.48 if place else -0.38)
	if place:
		for occupant: int in assignment:
			if assignment[occupant] != layer:
				continue
			var feet := combat_feet(occupant)
			var spine := Vector3(feet.x, clampf(center.y, feet.y + 0.53, feet.y + 1.10), feet.z)
			if center.distance_to(spine) < BRUSH_RADIUS + 0.6:
				return
	var forest: Variant = _forest(layer)
	var patch: Dictionary = forest.edit_brush(center, BRUSH_RADIUS, tool, place)
	if patch.is_empty():
		return
	revision[layer] = int(revision.get(layer, 0)) + 1
	_forest_patch.rpc(combat.round_id, layer, patch)
	for drop: Dictionary in patch.get("drops", []):
		var kind := StringName(drop.kind)
		if kind not in [&"wood", &"soil", &"mycelium_ore"]:
			continue
		var pos: Variant = drop.position
		var world: Vector3 = pos if pos is Vector3 else Vector3(pos[0], pos[1], pos[2])
		survival.drop_item(kind, int(drop.count), world, layer)

@rpc("authority", "call_remote", "reliable")
func _forest_patch(epoch: int, layer: int, patch: Dictionary) -> void:
	if epoch == combat.round_id:
		if not _forest_patches.has(layer):
			_forest_patches[layer] = []
		_forest_patches[layer].append(patch)

func _apply_pending() -> void:
	if use_streaming:
		super._apply_pending()
		return
	for layer: int in _forest_patches.keys():
		var forest: Variant = _forest(layer)
		if forest == null or not forest.data_is_ready():
			continue
		for patch: Dictionary in _forest_patches[layer]:
			forest.apply_edit(patch)
			revision[layer] = int(revision.get(layer, 0)) + 1
		_forest_patches.erase(layer)

func _stream_tree_felled(depth: int, foot: Vector3) -> void:
	survival.drop_item(&"wood", 3, foot, depth)

func survival_floor_ready(layer: int, near: Vector3, depth: float) -> bool:
	if not use_streaming:
		return true
	var terrain := _stream(layer)
	return terrain != null and terrain.ground_scan_ready(near, depth)

func survival_area_ready(layer: int, near: Vector3, radius: float) -> bool:
	if not use_streaming:
		return true
	var terrain := _stream(layer)
	return terrain != null and terrain.area_ready(near, radius)

func survival_clear_path(layer: int, from: Vector3, to: Vector3) -> bool:
	if use_streaming:
		var steps := maxi(1, ceili(from.distance_to(to) / 4.0))
		for step in range(steps + 1):
			if not survival_area_ready(layer, from.lerp(to, float(step) / steps), 0.5):
				return false
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	query.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func survival_floor(layer: int, near: Vector3) -> Dictionary:
	if not _in_layer(layer, near):
		return {}
	var lowest := stage_origin(layer).y - 25.0
	if use_streaming:
		return _stream_floor_hit(layer, near + Vector3.UP * 0.7, Vector3(near.x, maxf(lowest, near.y - 26.0), near.z))
	var query := PhysicsRayQueryParameters3D.create(near + Vector3.UP * 0.7, Vector3(near.x, maxf(lowest, near.y - 26.0), near.z), 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit if not hit.is_empty() and _in_layer(layer, hit.position) else {}
