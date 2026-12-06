extends Node3D
## 同一物理空间内的双人实验。角色始终用世界坐标移动；层号只用于玩法与体素同步。

signal run_began(epoch: int)
signal run_cleared(epoch: int)
signal player_added(id: int)

const Motion = preload("res://Prefab/CoopLab/remote_motion.gd")
var _remote_tracks: Dictionary[int, Motion] = {}

const Stage = preload("res://Prefab/VoxelLab/voxel_lab.gd")
const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
const SHELL = preload("res://Prefab/CoopLab/coop_shell.gd")
const Combat = preload("res://Prefab/CoopLab/Combat/coop_combat.gd")
const STAGE_SCENE := preload("res://Prefab/VoxelLab/voxel_lab.tscn")
const PLAYER_SCENE := preload("res://Prefab/VoxelLab/lab_player.tscn")
const HOST := 1
const INTERVAL := 0.05
const CROSS_Y := Layout.BOTTOM_Y - 1.25
const ENTRY_HEIGHT := 8.0 # 可编辑方块的上界，进入此范围即允许瞄准目标层。

@export_range(48, 112, 1) var layer_spacing := 72
@onready var shell: SHELL = $Shell
@onready var combat: Combat = $Combat
var _grounded: Dictionary[int, bool] = {}
var assignment: Dictionary[int, int] = {}
var players: Dictionary[int, Player] = {}
var stages: Dictionary[int, Stage] = {}
var revision: Dictionary[int, int] = {}
var _pose: Dictionary[int, Vector3] = {}
var _pending: Dictionary[int, Array] = {}
var _edits: Array[Dictionary] = []
var _peer: ENetMultiplayerPeer
var _send_after := 0.0
var _reported_ready := false
var _guest_ready := false
var _started := false

func _ready() -> void:
	shell.position = stage_origin(0)
	combat.lab = self
	combat.party_wiped.connect(_host_restart, CONNECT_DEFERRED)
	shell.host_pressed.connect(host_room)
	shell.join_pressed.connect(join_room)
	shell.leave_pressed.connect(_close.bind("已离开房间"))
	multiplayer.peer_connected.connect(_peer_joined)
	multiplayer.peer_disconnected.connect(_peer_left)
	multiplayer.connected_to_server.connect(_client_connected)
	multiplayer.connection_failed.connect(_close.bind("连接失败 · 检查地址、端口与房主防火墙"))
	multiplayer.server_disconnected.connect(_close.bind("房主已断开"))
	shell.set_connection("开房，或输入房主地址加入", false)

func host_room(port: int) -> void:
	if _peer != null:
		return
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_server(port, 1)
	if result != OK:
		shell.set_connection("开房失败 · UDP 端口 %d 不可用" % port, false)
		return
	_peer = peer
	multiplayer.multiplayer_peer = _peer
	_spawn(HOST, shell.to_global(SHELL.SPAWN_HOST))
	shell.set_connection("已开房 · UDP %d · 等待第二名玩家" % port, true)

func join_room(address: String, port: int) -> void:
	if _peer != null:
		return
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(address, port)
	if result != OK:
		shell.set_connection("地址或端口无效", false)
		return
	_peer = peer
	multiplayer.multiplayer_peer = _peer
	shell.set_connection("正在加入 %s:%d…" % [address, port], true)

func _client_connected() -> void:
	_prepare_world()
	shell.set_connection("已加入 · 一起站上压塌板", true)

func _peer_joined(id: int) -> void:
	if not _is_host():
		return
	if _started or assignment.size() != 1:
		_peer.disconnect_peer(id)
		return
	_prepare_world()
	_spawn(id, shell.to_global(SHELL.SPAWN_GUEST))
	_spawn_on_guest.rpc_id(id, HOST, _pose[HOST], combat.round_id)
	_spawn_on_guest.rpc_id(id, id, _pose[id], combat.round_id)
	shell.set_connection("队友已加入 · 一起站上压塌板", true)

func _peer_left(id: int) -> void:
	if _is_host() and assignment.has(id):
		_close("队友已离开 · 实验局已结束")

func _close(message: String) -> void:
	if _peer == null:
		return
	var peer := _peer
	_peer = null
	peer.close()
	multiplayer.multiplayer_peer = null
	for player: Player in players.values():
		player.queue_free()
	for stage: Stage in stages.values():
		stage.queue_free()
	players.clear()
	stages.clear()
	assignment.clear()
	revision.clear()
	_pose.clear()
	_remote_tracks.clear()
	_grounded.clear()
	combat.reset(combat.round_id + 1, [])
	run_cleared.emit(combat.round_id)
	_pending.clear()
	_edits.clear()
	_started = false
	_send_after = 0.0
	_reported_ready = false
	_guest_ready = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	shell.reset_plate()
	shell.set_play_hud("", false)
	shell.set_connection(message, false)

func _is_host() -> bool:
	return _peer != null and multiplayer.is_server()

func stage_origin(layer: int) -> Vector3:
	match layer:
		0: return Vector3(16, 30, 20)
		2: return Vector3(0, -layer_spacing, 0)
		_: return Vector3.ZERO

func _prepare_world() -> void:
	_ensure_stage(1)
	_ensure_stage(2)

func _ensure_stage(layer: int) -> Stage:
	if stages.has(layer):
		return stages[layer]
	var stage := STAGE_SCENE.instantiate() as Stage
	stage.name = "Layer%d" % layer
	stage.configure_as_layer()
	stage.position = stage_origin(layer)
	if layer == 1:
		stage.safety_floor = false
		stage.wall_bottom = stage_origin(2).y + 4.5
	else:
		var terrain := stage.get_node("Terrain") as Terrain
		terrain.soil_color = Color("346a64")
		terrain.wood_color = Color("dfb468")
		terrain.with_test_shafts = false
		stage.get_node("ShaftASign").hide()
		stage.get_node("ShaftBSign").hide()
	stages[layer] = stage
	$Levels.add_child(stage)
	return stage

@rpc("authority", "call_remote", "reliable")
func _spawn_on_guest(id: int, world_position: Vector3, epoch: int) -> void:
	if players.is_empty() and epoch != combat.round_id:
		combat.reset(epoch, [])
	_spawn(id, world_position)

func _spawn(id: int, world_position: Vector3) -> void:
	if players.has(id):
		return
	var local := id == multiplayer.get_unique_id()
	var body := PLAYER_SCENE.instantiate() as Player
	body.name = "Wanderer%d" % id
	body.is_local = local
	body.allow_reload = false
	body.controls_enabled = local
	if local:
		body.edit_request = try_edit
		body.combat_request = combat.request_action
	players[id] = body
	$Players.add_child(body)
	# 唯一的角色出生定位。后续层号变更不会碰 transform、velocity 或 camera。
	body.global_position = world_position
	body.reset_physics_interpolation()
	assignment[id] = 0
	_pose[id] = world_position
	_grounded[id] = false
	combat.register_player(id)
	player_added.emit(id)
	if local:
		body.camera.make_current()
	else:
		var label := Label3D.new()
		label.text = "房主" if id == HOST else "队友"
		label.position.y = 1.95
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.modulate = Color("ffd58d")
		body.add_child(label)

@rpc("authority", "call_remote", "reliable")
func _set_layer(id: int, layer: int) -> void:
	if not assignment.has(id) or layer <= assignment[id]:
		return
	assignment[id] = layer
	if id == multiplayer.get_unique_id():
		var body: Player = players[id]
		if body.target_marker != null:
			body.target_marker.hide()
		_bind_layer_controls(body, layer)
		body.status = ""

func _bind_layer_controls(body: Player, layer: int) -> void:
	body.terrain = stages[layer].terrain
	body.target_marker = stages[layer].get_node("Target")

func _process(delta: float) -> void:
	for id: int in _remote_tracks:
		var body: Player = players.get(id)
		if body != null:
			body.global_position = _remote_tracks[id].advance(delta, body.global_position)

func _physics_process(delta: float) -> void:
	if _peer == null:
		return
	_apply_pending()
	var me := multiplayer.get_unique_id()
	if not assignment.has(me):
		return
	var body: Player = players[me]
	_pose[me] = body.global_position
	_grounded[me] = body.is_on_floor()
	_send_after -= delta
	if _send_after <= 0.0:
		_send_after += INTERVAL
		var stamp := float(Engine.get_physics_frames()) / Engine.physics_ticks_per_second
		if _is_host():
			if assignment.size() > 1:
				_remote_pose.rpc(combat.round_id, me, _pose[me], body.silhouette.rotation.y, _grounded[me], stamp)
		else:
			_client_pose.rpc_id(HOST, combat.round_id, _pose[me], body.silhouette.rotation.y, _grounded[me], stamp)
	if _is_host():
		_process_host()
		if _started:
			var targets: Dictionary = {}
			for id: int in assignment:
				if assignment[id] == 1 and combat.is_alive(id):
					targets[id] = {"feet": combat_feet(id), "grounded": combat_grounded(id)}
			combat.tick_host(delta, targets)
	elif not _reported_ready and _world_ready():
		_reported_ready = true
		_world_ready_on_guest.rpc_id(HOST, combat.round_id)
	_update_hud(me)

func _process_host() -> void:
	if not _started and assignment.size() == 2 and _guest_ready and _world_ready():
		var all_on := true
		for id: int in assignment:
			all_on = all_on and _stands_on_plate(_pose[id])
		if all_on:
			_open_hatch()
			_open_hatch.rpc()
	if _started:
		for id: int in assignment:
			var feet: Vector3 = _pose[id]
			var layer: int = assignment[id]
			if layer < 2 and feet.y <= stage_origin(layer + 1).y + ENTRY_HEIGHT:
				_set_layer(id, layer + 1)
				_set_layer.rpc(id, layer + 1)
	for edit: Dictionary in _edits:
		_commit_edit(edit.id, edit.layer, edit.cell, edit.tool, edit.place)
	_edits.clear()

@rpc("authority", "call_remote", "reliable")
func _open_hatch() -> void:
	_started = true
	shell.collapse_plate()
	shell.set_connection("局域网双人 · 已连接", true)
	if _is_host():
		_start_round_enemies()
	run_began.emit(combat.round_id)

func _start_round_enemies() -> void:
	combat.start_enemies(stage_origin(1))

func combat_running() -> bool:
	return _peer != null and _started

func combat_can_act(id: int) -> bool:
	return combat_running() and assignment.get(id, 0) > 0 and not _falling_between_layers(id)

func combat_feet(id: int) -> Vector3:
	return _pose[id]

func combat_grounded(id: int) -> bool:
	return _grounded.get(id, false)

func _host_restart(epoch: int) -> void:
	if not _is_host() or not _started or epoch != combat.round_id + 1:
		return
	_restart_round.rpc(epoch)
	_restart_round(epoch)

@rpc("authority", "call_remote", "reliable")
func _restart_round(epoch: int) -> void:
	if epoch <= combat.round_id:
		return
	_started = false
	_reported_ready = false
	_guest_ready = false
	_send_after = 0.0
	_remote_tracks.clear()
	_pending.clear()
	_edits.clear()
	revision.clear()
	var roster: Array[int] = []
	for id: int in players:
		roster.append(id)
		var body: Player = players[id]
		body.reset_for_room()
		body.global_position = shell.to_global(SHELL.SPAWN_HOST if id == HOST else SHELL.SPAWN_GUEST)
		body.reset_physics_interpolation()
		assignment[id] = 0
		_pose[id] = body.global_position
		_grounded[id] = false
	combat.reset(epoch, roster)
	run_cleared.emit(epoch)
	for stage: Stage in stages.values():
		$Levels.remove_child(stage)
		stage.queue_free()
	stages.clear()
	shell.reset_plate()
	shell.set_connection("全队倒地 · 本局已重置；一起上板再出发", true)
	_prepare_world()

func _stands_on_plate(p: Vector3) -> bool:
	var d := p - shell.to_global(SHELL.PLATE_CENTER)
	var safe_half_width := SHELL.PLATE_RADIUS - 0.56
	return absf(d.x) < safe_half_width and absf(d.z) < safe_half_width and absf(d.y) < 0.28

func _layer_ready(layer: int) -> bool:
	if not stages.has(layer) or not _pending.get(layer, []).is_empty():
		return false
	var terrain: Terrain = stages[layer].terrain
	return terrain.data_is_ready() and terrain.is_area_meshed(Terrain.EDIT_BOUNDS)

func _world_ready() -> bool:
	return _layer_ready(1) and _layer_ready(2)

@rpc("any_peer", "call_remote", "reliable")
func _world_ready_on_guest(epoch: int) -> void:
	if _is_host() and epoch == combat.round_id and assignment.has(multiplayer.get_remote_sender_id()):
		_guest_ready = true

func _falling_between_layers(id: int) -> bool:
	return (assignment[id] == 0 and _started) or (assignment[id] == 1 and _pose[id].y < CROSS_Y)

func _update_hud(me: int) -> void:
	var layer: int = assignment[me]
	if _falling_between_layers(me):
		shell.set_play_hud("正在下落 · 可移动与转动镜头", true)
	elif layer == 0:
		var count := 0
		for id: int in assignment:
			if _stands_on_plate(_pose[id]):
				count += 1
		var preparing := "   ·   正在准备下方地形" if assignment.size() == 2 and (not _world_ready() or (_is_host() and not _guest_ready)) else ""
		shell.set_play_hud("等候房 · 压塌板 %d/2%s" % [count, preparing], true)
	else:
		var other := ""
		for id: int in assignment:
			if id != me:
				other = "队友：下落中" if _falling_between_layers(id) else "队友：第 %d 层" % assignment[id]
		for id: int in assignment:
			if id != me and combat.downed.get(id, false):
				other += "（倒地 %d/2）" % int(combat.rescue_hits.get(id, 0))
		var body: Player = players[me]
		var tool: String = ["徒手", "菌盖斧", "菌矿镐"][body.tool_kind]
		shell.set_play_hud("第 %d 层   %s   %s\n%s\n%s" % [layer, tool, other, combat.hud_text(me), body.status], true)

@rpc("any_peer", "call_remote", "unreliable_ordered")
func _client_pose(epoch: int, world_position: Vector3, yaw: float, grounded: bool, stamp: float) -> void:
	if _is_host() and epoch == combat.round_id:
		_accept_pose(multiplayer.get_remote_sender_id(), world_position, yaw, grounded, stamp)

@rpc("authority", "call_remote", "unreliable_ordered")
func _remote_pose(epoch: int, id: int, world_position: Vector3, yaw: float, grounded: bool, stamp: float) -> void:
	if epoch == combat.round_id and id != multiplayer.get_unique_id():
		_accept_pose(id, world_position, yaw, grounded, stamp)

func _accept_pose(id: int, world_position: Vector3, yaw: float, grounded: bool, stamp: float) -> void:
	if not assignment.has(id) or not world_position.is_finite() or not is_finite(yaw) or not is_finite(stamp):
		return
	if not _pose_in_world(world_position):
		return
	_pose[id] = world_position
	_grounded[id] = grounded
	if not _remote_tracks.has(id):
		_remote_tracks[id] = Motion.new()
	_remote_tracks[id].push(stamp, world_position)
	players[id].silhouette.rotation.y = yaw

func _pose_in_world(point: Vector3) -> bool:
	var bottom := stage_origin(2).y - 31.0
	return AABB(Vector3(-1, bottom, -1), Vector3(34, 45.0 - bottom, 34)).has_point(point)

func try_edit(cell: Vector3i, tool: int, place: bool = false) -> void:
	if _peer == null:
		return
	var me := multiplayer.get_unique_id()
	var layer: int = assignment.get(me, 0)
	if layer <= 0:
		return
	if _is_host():
		_edits.append({"id": me, "layer": layer, "cell": cell, "tool": tool, "place": place})
	else:
		_request_edit.rpc_id(HOST, combat.round_id, layer, cell, tool, place)

@rpc("any_peer", "call_remote", "reliable")
func _request_edit(epoch: int, layer: int, cell: Vector3i, tool: int, place: bool) -> void:
	if _is_host() and epoch == combat.round_id and _edits.size() < 32:
		_edits.append({"id": multiplayer.get_remote_sender_id(), "layer": layer, "cell": cell, "tool": tool, "place": place})

func _commit_edit(id: int, layer: int, cell: Vector3i, tool: int, place: bool) -> void:
	if layer <= 0 or assignment.get(id) != layer or not combat.is_alive(id) or tool < Terrain.Tool.HAND or tool > Terrain.Tool.PICK:
		return
	var terrain: Terrain = stages[layer].terrain
	if terrain == null or not Terrain.EDIT_BOUNDS.has_point(Vector3(cell)) or not terrain.data_is_ready():
		return
	var center := terrain.to_global(Vector3(cell) + Vector3.ONE * 0.5)
	var feet: Vector3 = _pose[id]
	if (feet + Vector3.UP).distance_to(center) > players[id].reach + 0.65:
		return
	var changed: Array[Vector3i] = []
	var material := Layout.Cell.AIR
	if place:
		for occupant: int in assignment:
			if _placement_overlaps(center, _pose[occupant]):
				return
		if terrain.place_soil(cell):
			changed.append(cell)
			material = Layout.Cell.SOIL
	else:
		changed = terrain.mine(cell, tool)
	if changed.is_empty():
		return
	revision[layer] = int(revision.get(layer, 0)) + 1
	_voxel_patch.rpc(combat.round_id, layer, changed, material)

func _placement_overlaps(center: Vector3, feet: Vector3) -> bool:
	var dx := clampf(feet.x, center.x - 0.5, center.x + 0.5) - feet.x
	var dz := clampf(feet.z, center.z - 0.5, center.z + 0.5) - feet.z
	return dx * dx + dz * dz < 0.55 * 0.55 and feet.y + 0.03 < center.y + 0.5 and feet.y + 1.62 > center.y - 0.5

@rpc("authority", "call_remote", "reliable")
func _voxel_patch(epoch: int, layer: int, cells: Array[Vector3i], material: int) -> void:
	if epoch != combat.round_id:
		return
	if not _pending.has(layer):
		_pending[layer] = []
	_pending[layer].append({"cells": cells, "material": material})

func _apply_pending() -> void:
	for layer: int in _pending.keys():
		if not stages.has(layer) or not stages[layer].terrain.data_is_ready():
			continue
		var terrain: Terrain = stages[layer].terrain
		for patch: Dictionary in _pending[layer]:
			terrain.apply_patch(patch.cells, patch.material)
			revision[layer] = int(revision.get(layer, 0)) + 1
		_pending.erase(layer)
