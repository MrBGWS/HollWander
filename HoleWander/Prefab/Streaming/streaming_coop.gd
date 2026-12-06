extends "res://Prefab/CoopLab/coop_lab.gd"
## Opt-in streaming test route; the original F5 run uses its existing terrain.
const Stream = preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const Viewers = preload("res://Prefab/Streaming/stream_viewers.gd")
const Far = preload("res://Prefab/Streaming/Far/far_terrain.gd")
const Journal = preload("res://Prefab/Streaming/block_journal.gd")
const Inbox = preload("res://Prefab/Streaming/block_inbox.gd")
const SUB_RADIUS := 72.0
const PREWARM_Y := -12.0
const SHAFT_CELL := 4.0
const SHAFT_PREWARM := 28.0
const SHAFT_GUARD := 5.0
var _shaft_cells: Dictionary[Vector2i, Vector2] = {}
const SYNC_INTERVAL := 0.15
const MAX_PACKETS_PER_TICK := 8
const SEED := 862351
const Harvest = preload("res://Prefab/Streaming/Ecology/harvest_ledger.gd")
const Columns = preload("res://Prefab/Streaming/column_interest.gd")
const Fungi := preload("res://Prefab/Streaming/Ecology/stream_fungi.gd")
const ECO_RADIUS := 40.0
var _harvest := Harvest.new()
var _fungi: Dictionary[int, Node3D] = {}
var _eco_sent: Dictionary = {}
var _local_wood := 0
var _collect_requests: Array[int] = []
var _viewers: Viewers
var _journals: Array[Journal] = []
var _inboxes: Array[Inbox] = []
var _sent: Dictionary = {}
var _edit_requests: Array[Dictionary] = []
var _lower_serial := 0
var _lower_fence := -1
var _lower_center := Vector2.INF
var _remote_landing: Dictionary = {}
var _tick_left := 0.0
var _brush_left := 0.0
var _ready_viewers := false

func _ready() -> void:
	super._ready()
	if not _stream_enabled():
		return
	var env: Environment = $WorldEnvironment.environment.duplicate()
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_density = 1.0
	env.fog_depth_begin = 64.0
	env.fog_depth_end = 128.0
	env.fog_light_color = Color(0.19, 0.26, 0.30)
	env.background_color = env.fog_light_color
	$WorldEnvironment.environment = env
	_viewers = Viewers.new()
	add_child(_viewers)
	player_added.connect(_configure_player)
	run_cleared.connect(_clear_stream_run)

func _configure_player(id: int) -> void:
	if id != multiplayer.get_unique_id():
		return
	var body: Player = players[id]
	body.camera.far = 136.0
	if _uses_sandbox_rules():
		body.surface_editor = _edit_input
	body.movement_filter = _filter_movement

func _clear_stream_run(_epoch: int) -> void:
	_viewers.clear()
	_ready_viewers = false
	_journals.clear()
	_inboxes.clear()
	_sent.clear()
	_fungi.clear()
	_harvest.clear()
	_eco_sent.clear()
	_collect_requests.clear()
	_local_wood = 0
	_edit_requests.clear()
	_remote_landing.clear()
	_shaft_cells.clear()
	_lower_serial = 0
	_lower_fence = -1
	_lower_center = Vector2.INF

## Full-run adapters override these without duplicating native residency and replication.
func _stream_enabled() -> bool:
	return true

func _stream_seed() -> int:
	return SEED

func _uses_sandbox_rules() -> bool:
	return true

func _stream_clearings(_depth: int) -> Array[Vector3]:
	return []

func _prepare_world() -> void:
	if not _stream_enabled():
		super._prepare_world()
		return
	if _ready_viewers:
		return
	var terrain_nodes: Array = []
	var far_nodes: Array = []
	for depth in [1, 2]:
		var stage := Stage.new()
		stage.name = "StreamLayer%d" % depth
		stage.embedded = true
		stage.build_boundary = false
		stage.position = stage_origin(depth)
		var terrain := Stream.new()
		terrain.name = "StreamTerrain"
		terrain.configure(_stream_seed(), depth)
		terrain.terminal = depth == 2
		stage.add_child(terrain)
		stages[depth] = stage
		$Levels.add_child(stage)
		terrain_nodes.append(terrain)
		var fungus := Fungi.new()
		fungus.configure(terrain, _stream_seed(), depth, ECO_RADIUS, 4)
		fungus.reserved_clearings.assign(_stream_clearings(depth))
		terrain.add_child(fungus)
		_fungi[depth] = fungus
		var far_mesh := Far.new()
		terrain.add_child(far_mesh)
		far_mesh.overlap_drop = 0.7
		far_mesh.ground_color = terrain.soil_tint()
		far_mesh.configure(terrain.generator)
		far_nodes.append(far_mesh)
		_journals.append(Journal.new())
		var inbox := Inbox.new()
		inbox.reset(combat.round_id)
		_inboxes.append(inbox)
		terrain.blocks_edited.connect(_record_edit.bind(depth))
	_ready_viewers = _viewers.configure(terrain_nodes, far_nodes, 64, _is_host(), 48)
	if not _ready_viewers:
		push_error("StreamingCoop could not configure native viewer bands")

func _spawn_on_guest(id: int, world_position: Vector3, epoch: int) -> void:
	super._spawn_on_guest(id, world_position, epoch)
	if _ready_viewers and _inboxes[0].epoch != combat.round_id:
		for inbox in _inboxes:
			inbox.reset(combat.round_id)

func _bind_layer_controls(_body: Player, _layer: int) -> void:
	pass

func _stream(layer: int) -> Stream:
	return stages[layer].get_node("StreamTerrain") if stages.has(layer) else null

func _pose_in_world(point: Vector3) -> bool:
	if not _stream_enabled():
		return super._pose_in_world(point)
	return absf(point.x) < Stream.WORLD_RADIUS and absf(point.z) < Stream.WORLD_RADIUS and point.y > stage_origin(2).y - 31.0 and point.y < 45.0

func _falling_between_layers(id: int) -> bool:
	return (assignment[id] == 0 and _started) or (assignment[id] == 1 and _pose[id].y < stage_origin(1).y + Stream.ROCK_BOTTOM - 0.5)

func _layer_ready(layer: int) -> bool:
	if not _ready_viewers:
		return false
	# At hatch, only layer one is needed; layer two is requested by depth later.
	return layer == 2 or _supported(1, shell.to_global(SHELL.PLATE_CENTER), 5.0)

func _open_hatch() -> void:
	super._open_hatch()
	if _uses_sandbox_rules():
		combat.field.clear()

func _shaft_cell(center: Vector2) -> Vector2i:
	return Vector2i((center / SHAFT_CELL).floor())

func _shaft_distance(point: Vector3, radius: float) -> float:
	var center := Vector2(point.x, point.z)
	var first := _shaft_cell(center - Vector2.ONE * radius)
	var last := _shaft_cell(center + Vector2.ONE * radius)
	var best := INF
	for z in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, z)
			if _shaft_cells.has(cell):
				best = minf(best, center.distance_to(_shaft_cells[cell]))
	return best

func _announce_shaft(point: Vector3) -> void:
	var center := Vector2(point.x, point.z)
	var cell := _shaft_cell(center)
	if _shaft_cells.has(cell):
		return
	# Use the cell center and expand the approach margin to cover all cuts in it.
	_shaft_cells[cell] = (Vector2(cell) + Vector2.ONE * 0.5) * SHAFT_CELL
	_shaft_notice.rpc(combat.round_id, cell)

@rpc("authority", "call_remote", "reliable")
func _shaft_notice(epoch: int, cell: Vector2i) -> void:
	if epoch == combat.round_id:
		_shaft_cells[cell] = (Vector2(cell) + Vector2.ONE * 0.5) * SHAFT_CELL

func _wants_lower(layer: int, point: Vector3) -> bool:
	return layer == 1 and (point.y < stage_origin(1).y + PREWARM_Y or _shaft_distance(point, SHAFT_PREWARM) <= SHAFT_PREWARM)

func _physics_process(delta: float) -> void:
	_tick_left -= delta
	_brush_left = maxf(0.0, _brush_left - delta)
	if _ready_viewers and _peer != null:
		var me := multiplayer.get_unique_id()
		for id: int in players:
			var depth := maxi(1, assignment[id])
			var point: Vector3 = players[id].global_position if id == me else _pose[id]
			var prewarm := _wants_lower(depth, point)
			if id == me:
				_viewers.update_local(id, point, depth - 1, prewarm)
			elif _is_host():
				_viewers.update_remote(id, point, depth - 1, prewarm)
		_update_ecology(me)
		if _tick_left <= 0.0:
			_tick_left = SYNC_INTERVAL
			if _is_host():
				for id in multiplayer.get_peers():
					if assignment.has(id):
						_sync_interest(id)
						_sync_ecology(id)
			elif players.has(me):
				_send_landing_ready(players[me].global_position)
	super._physics_process(delta)

func _update_ecology(me: int) -> void:
	for depth: int in _fungi:
		var centers: Array[Vector3] = []
		for id: int in players:
			if assignment[id] != depth or (id != me and not _is_host()):
				continue
			var point: Vector3 = players[id].global_position if id == me else _pose[id]
			centers.append(_stream(depth).to_local(point))
		_fungi[depth].call("update_interest", centers)

func _sync_ecology(id: int) -> void:
	var depth: int = assignment.get(id, 0)
	if not _fungi.has(depth):
		_eco_sent.erase(id)
		return
	var p := _stream(depth).to_local(_pose[id])
	var records := _harvest.within(depth, Columns.keys_for(Vector2(p.x, p.z), ECO_RADIUS + 16.0))
	var old: Dictionary = _eco_sent.get(id, {})
	var current := {}
	var updates := {}
	for tree: Vector3i in records:
		var key := Vector4i(tree.x, tree.y, tree.z, depth)
		var rev: int = records[tree].revision
		if old.get(key, 0) >= rev:
			current[key] = rev
		elif updates.size() < 32:
			updates[tree] = records[tree]
			current[key] = rev
	_eco_sent[id] = current
	if not updates.is_empty():
		_eco_snapshot.rpc_id(id, combat.round_id, depth, updates)

@rpc("authority", "call_remote", "reliable")
func _eco_snapshot(epoch: int, depth: int, entries: Dictionary) -> void:
	if epoch != combat.round_id or not _fungi.has(depth):
		return
	for tree: Vector3i in entries:
		_fungi[depth].call("apply_state", tree, entries[tree])

@rpc("authority", "call_remote", "reliable")
func _wood_count(epoch: int, amount: int) -> void:
	if epoch == combat.round_id:
		_local_wood = amount

func try_collect_wood() -> void:
	if _peer == null:
		return
	if _is_host():
		_queue_collect(HOST)
	else:
		_collect_wood_request.rpc_id(HOST, combat.round_id)

@rpc("any_peer", "call_remote", "reliable")
func _collect_wood_request(epoch: int) -> void:
	if _is_host() and epoch == combat.round_id:
		_queue_collect(multiplayer.get_remote_sender_id())

func _queue_collect(id: int) -> void:
	if id in assignment and not _collect_requests.has(id):
		_collect_requests.append(id)

func _commit_collect(id: int) -> void:
	if not combat_can_act(id):
		return
	var depth: int = assignment[id]
	if not _fungi.has(depth):
		return
	var point: Vector3 = _pose[id]
	var local := _stream(depth).to_local(point)
	var closest := 2.8
	var selected := Vector3i.ZERO
	var found := false
	for tree: Vector3i in _harvest.within(depth, Columns.keys_for(Vector2(local.x, local.z), 3.0)):
		var drop: Node3D = _fungi[depth].call("resident_drop", tree)
		if drop == null:
			continue
		var distance := point.distance_to(drop.global_position)
		if distance < closest:
			var from := point + Vector3.UP * 0.8
			var to := drop.global_position + Vector3.UP * 0.3
			var ray := PhysicsRayQueryParameters3D.create(from, to, 1)
			if get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
				closest = distance
				selected = tree
				found = true
	if not found:
		return
	var next := _harvest.collect(depth, selected, id)
	if next.is_empty():
		return
	_fungi[depth].call("apply_state", selected, next)
	if id == HOST:
		_local_wood = _harvest.wood(id)
	else:
		_wood_count.rpc_id(id, combat.round_id, _harvest.wood(id))

func _update_hud(me: int) -> void:
	if not _stream_enabled() or not _uses_sandbox_rules() or assignment[me] == 0:
		super._update_hud(me)
		return
	var point: Vector3 = _pose[me]
	var body: Player = players[me]
	var tool := "镐" if body.tool_kind == Terrain.Tool.PICK else "徒手"
	shell.set_play_hud("流送联机 · 第 %d 层 · X %.1f Z %.1f\n1 徒手 / 3 镐 · 左键挖掘/砍菌木 · E 拾取\n木材 %d · %s%s" % [assignment[me], point.x, point.z, _local_wood, tool, " · 下层待就绪" if _wants_lower(assignment[me], point) and not landing_ready(point) else ""], true)

func _record_edit(changes: Dictionary, layer: int) -> void:
	if not _is_host():
		return
	_journals[layer - 1].record(changes)
	if layer == 2:
		_lower_serial += 1
	else:
		var size := _stream(1).get_data_block_size()
		for block: Vector3i in changes:
			if block.y * size > -18:
				continue
			for address: int in changes[block]:
				@warning_ignore("integer_division")
				var local := Vector3i(address % size, (address / size) % size, address / (size * size))
				var sample := block * size + local
				if sample.y <= -18:
					_announce_shaft(Vector3(sample))

func _sync_interest(id: int) -> void:
	var center := Vector2(_pose[id].x, _pose[id].z)
	var depth := maxi(1, assignment[id])
	var lower := _wants_lower(depth, _pose[id])
	var previous: Dictionary = _sent.get(id, {})
	var current := {}
	var budget := MAX_PACKETS_PER_TICK
	var lower_finished := true
	for layer in ([depth, 2] if lower else [depth]):
		var entries := _journals[layer - 1].within(center, SUB_RADIUS, _stream(layer).get_data_block_size())
		for entry: Dictionary in entries:
			var key: Vector4i = Vector4i(entry.block.x, entry.block.y, entry.block.z, layer)
			var sent_rev: int = previous.get(key, 0)
			if sent_rev < entry.revision:
				if budget > 0:
					_block_snapshot.rpc_id(id, combat.round_id, layer, entry)
					sent_rev = entry.revision
					budget -= 1
				elif layer == 2:
					lower_finished = false
			if sent_rev > 0:
				current[key] = sent_rev
	_sent[id] = current
	if lower and lower_finished:
		_landing_fence.rpc_id(id, combat.round_id, _lower_serial, center)

@rpc("authority", "call_remote", "reliable")
func _block_snapshot(epoch: int, layer: int, entry: Dictionary) -> void:
	if _ready_viewers and layer in [1, 2]:
		_inboxes[layer - 1].offer(epoch, entry)

func _apply_pending() -> void:
	if not _ready_viewers or _is_host():
		return
	var me := multiplayer.get_unique_id()
	if not players.has(me):
		return
	var point: Vector3 = players[me].global_position
	var depth := maxi(1, assignment[me])
	var lower := _wants_lower(depth, point)
	for layer in [1, 2]:
		var terrain := _stream(layer)
		var inbox := _inboxes[layer - 1]
		var size := terrain.get_data_block_size()
		inbox.forget_outside(func(block: Vector3i):
			return (layer == depth or (layer == 2 and lower)) and Vector2(point.x, point.z).distance_to(Vector2(block.x, block.z) * size + Vector2.ONE * size * 0.5) <= SUB_RADIUS + size)
		inbox.flush(terrain.apply_block_samples, 8)

@rpc("authority", "call_remote", "reliable")
func _landing_fence(epoch: int, serial: int, center: Vector2) -> void:
	if epoch == combat.round_id:
		_lower_fence = serial
		_lower_center = center

func _send_landing_ready(point: Vector3) -> void:
	var me := multiplayer.get_unique_id()
	if _wants_lower(assignment.get(me, 0), point) and landing_ready(point):
		_landing_ack.rpc_id(HOST, combat.round_id, _lower_fence, Vector2(point.x, point.z))

@rpc("any_peer", "call_remote", "reliable")
func _landing_ack(epoch: int, serial: int, center: Vector2) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not _is_host() or epoch != combat.round_id or serial != _lower_serial or assignment.get(id) != 1 or not center.is_finite():
		return
	var accepted: Vector3 = _pose[id]
	if _wants_lower(1, accepted) and center.distance_to(Vector2(accepted.x, accepted.z)) <= 8.0:
		_remote_landing[id] = {"serial": serial, "center": center}

func _supported(layer: int, point: Vector3, radius: float) -> bool:
	var y := stage_origin(layer).y
	var center := Vector3(point.x, y, point.z)
	var terrain := _stream(layer)
	if terrain == null or not terrain.area_ready(center, radius):
		return false
	var hit := _stream_floor_hit(layer, center + Vector3.UP * 12.0, center + Vector3.DOWN * 27.0)
	return not hit.is_empty() and hit.normal.y > 0.5

func _stream_floor_hit(layer: int, from: Vector3, to: Vector3) -> Dictionary:
	var terrain := _stream(layer)
	if terrain == null or not from.is_finite() or not to.is_finite():
		return {}
	var ray := PhysicsRayQueryParameters3D.create(from, to, 1)
	var excluded: Array[RID] = []
	for i in 10:
		var hit := get_world_3d().direct_space_state.intersect_ray(ray)
		if hit.is_empty() or hit.collider == terrain:
			return hit
		excluded.append(hit.rid)
		ray.exclude = excluded
	return {}

func landing_ready(point: Vector3) -> bool:
	if not _ready_viewers or not _supported(2, point, 12.0):
		return false
	if _is_host():
		return true
	var center := Vector2(point.x, point.z)
	var size := _stream(2).get_data_block_size()
	return _lower_fence >= 0 and _lower_center.distance_to(center) <= 8.0 and not _inboxes[1].has_pending_matching(func(block: Vector3i):
		var corner := Vector2(block.x, block.z) * size
		return center.distance_to(center.clamp(corner, corner + Vector2.ONE * size)) <= 24.0)

func _filter_movement(direction: Vector3, speed: float) -> Vector3:
	var me := multiplayer.get_unique_id()
	var depth: int = assignment.get(me, 0)
	if depth == 0:
		return direction
	var point: Vector3 = players[me].global_position
	var next := point + direction * maxf(2.0, speed * 0.5)
	if not _pose_in_world(next):
		return Vector3.ZERO
	var y := stage_origin(depth).y
	if not _stream(depth).area_ready(Vector3(next.x, y, next.z), 3.0):
		return Vector3.ZERO
	if depth == 1 and point.y > -24.0:
		var approach := _shaft_distance(next, SHAFT_GUARD)
		var entering := approach <= SHAFT_GUARD and approach < _shaft_distance(point, SHAFT_GUARD)
		if (entering or point.y < -17.0) and not landing_ready(next):
			return Vector3.ZERO
	return direction

func _unhandled_input(event: InputEvent) -> void:
	if not _stream_enabled() or not _uses_sandbox_rules():
		return
	if _peer == null or DisplayServer.get_name() == "headless" or not get_window().has_focus():
		return
	if event is InputEventKey and event.physical_keycode == KEY_E and event.pressed and not event.echo and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		try_collect_wood()
		get_viewport().set_input_as_handled()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		var me := multiplayer.get_unique_id()
		if players.has(me):
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			players[me].suppress_dig_until_release = true
			get_viewport().set_input_as_handled()

func _edit_input(_delta: float) -> void:
	if _brush_left > 0.0 or not Input.is_action_pressed("left_click"):
		return
	var me := multiplayer.get_unique_id()
	if not combat_can_act(me):
		return
	var body: Player = players[me]
	var origin := body.camera.global_position
	var ray := PhysicsRayQueryParameters3D.create(origin, origin - body.camera.global_basis.z * 8.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	if not hit.is_empty():
		try_stream_edit(hit.position, hit.normal, body.tool_kind == Terrain.Tool.PICK)
		_brush_left = 0.24

func try_stream_edit(hit: Vector3, normal: Vector3, pick: bool) -> void:
	if _peer == null or not _uses_sandbox_rules():
		return
	if _is_host():
		_enqueue_stream_edit(HOST, hit, normal, pick)
	else:
		_stream_edit_request.rpc_id(HOST, combat.round_id, hit, normal, pick)

@rpc("any_peer", "call_remote", "reliable")
func _stream_edit_request(epoch: int, hit: Vector3, normal: Vector3, pick: bool) -> void:
	if _uses_sandbox_rules() and _is_host() and epoch == combat.round_id:
		_enqueue_stream_edit(multiplayer.get_remote_sender_id(), hit, normal, pick)

func _enqueue_stream_edit(id: int, hit: Vector3, normal: Vector3, pick: bool) -> void:
	if _edit_requests.size() < 32 and hit.is_finite() and normal.is_finite():
		_edit_requests.append({"id": id, "hit": hit, "normal": normal, "pick": pick})

func _process_host() -> void:
	super._process_host()
	for request: Dictionary in _edit_requests:
		_commit_stream_edit(request)
	_edit_requests.clear()
	for id: int in _collect_requests:
		_commit_collect(id)
	_collect_requests.clear()

func _commit_stream_edit(request: Dictionary) -> void:
	_commit_stream_surface(request.id, request.hit, request.pick, false, 1)

func _commit_stream_surface(id: int, hit: Vector3, pick: bool, place: bool, tree_damage: int) -> void:
	if not hit.is_finite() or not combat_can_act(id) or not combat.is_alive(id):
		return
	var depth: int = assignment[id]
	var eye: Vector3 = _pose[id] + Vector3.UP
	if eye.distance_to(hit) > 6.5 or absf(hit.y - stage_origin(depth).y) > 25.0:
		return
	var ray := PhysicsRayQueryParameters3D.create(eye, hit + (hit - eye).normalized() * 0.5, 1)
	var physical := get_world_3d().direct_space_state.intersect_ray(ray)
	if physical.is_empty() or (physical.position as Vector3).distance_to(hit) > 0.9:
		return
	var collider: Object = physical.collider
	if collider != null and collider.has_meta(&"stream_tree"):
		if not place and _fungi.has(depth):
			var tree_id: Vector3i = collider.get_meta(&"stream_tree")
			var tree: Node3D = _fungi[depth].call("resident_tree", tree_id)
			if tree == collider:
				var foot := tree.global_position
				var changed := _harvest.damage(depth, tree_id, 4 if depth == 1 else 3, tree_damage, tree.position, 3 if _uses_sandbox_rules() else 0)
				if not changed.is_empty():
					_fungi[depth].call("apply_state", tree_id, changed)
					if changed.hp == 0:
						_stream_tree_felled(depth, foot)
		return
	if collider != _stream(depth):
		return
	if depth == 1 and pick and not place and physical.position.y < -17.0:
		_announce_shaft(physical.position)
		if not landing_ready(hit):
			return
		for peer: int in assignment:
			if peer == HOST or assignment[peer] != 1:
				continue
			var peer_pos: Vector3 = _pose[peer]
			if peer != id and Vector2(peer_pos.x - hit.x, peer_pos.z - hit.z).length() > SHAFT_GUARD + SHAFT_CELL:
				continue
			var ready: Dictionary = _remote_landing.get(peer, {})
			var center: Vector2 = ready.get("center", Vector2.INF)
			if ready.get("serial", -1) != _lower_serial or center.distance_to(Vector2(hit.x, hit.z)) > 16.0:
				return
	var normal: Vector3 = physical.normal
	var center := (physical.position as Vector3) + normal * (0.48 if place else -0.4)
	if place:
		for occupant: int in assignment:
			if assignment[occupant] != depth:
				continue
			var feet: Vector3 = _pose[occupant]
			var spine := Vector3(feet.x, clampf(center.y, feet.y + 0.53, feet.y + 1.10), feet.z)
			if center.distance_to(spine) < 1.65 + 0.6:
				return
	if _stream(depth).edit_brush(center, 1.65, pick, place):
		revision[depth] = int(revision.get(depth, 0)) + 1

func _stream_tree_felled(_depth: int, _foot: Vector3) -> void:
	pass
