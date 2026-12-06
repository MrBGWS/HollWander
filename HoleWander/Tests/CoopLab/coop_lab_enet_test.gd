extends Node
## Run via run_enet_test.ps1. Marker files are test barriers only: all room,
## pose, assignment and terrain replication still use the production ENet peer.

const LAB := preload("res://Prefab/CoopLab/coop_lab.tscn")
const Coop = preload("res://Prefab/CoopLab/coop_lab.gd")
const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const Stage = preload("res://Prefab/VoxelLab/voxel_lab.gd")
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
const Shell = preload("res://Prefab/CoopLab/coop_shell.gd")
const HOST := 1
const RACE := Vector3i(16, -1, 18)
const REMOTE := Vector3i(17, -1, 19)
# In reach of the A landing at (6, 7), but not beneath the capsule.
const LOWER := Vector3i(8, -1, 7)
const XZ_TOLERANCE := 0.12
const LANDING_TOLERANCE := 0.15
const STEP_MS := 8000
const CROSS_PROCESS_TRANSITION_MS := 16000
const SHAFT_STAGING_OFFSET := Vector3(1.65, 1, 0)

var lab: Coop
var role: String
var sync_dir: String
var me: int
var guest: int
var _failed := false
var _layer_one: Stage
var _preserved: Array[Vector3i] = []
var _min_layer_one_revision := 0


func _ready() -> void:
	print("[CoopLab ENet] START ", OS.get_cmdline_user_args())
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _require(args.size() == 3, "expected -- <host|guest> <UDP port> <fresh barrier directory>"):
		return
	role = args[0]
	sync_dir = args[2]
	var port := args[1].to_int()
	if not _require(role in ["host", "guest"] and port > 0 and port <= 65535 and DirAccess.dir_exists_absolute(sync_dir),
			"valid role, port and existing barrier directory"):
		return
	lab = LAB.instantiate() as Coop
	add_child(lab)
	if not _require(lab.stage_origin(0) == Vector3(16, 30, 20) and lab.stage_origin(1) == Vector3.ZERO
			and lab.stage_origin(2) == Vector3(0, -72, 0), "room and layers share the intended world coordinates"):
		return
	if not await _enter_room(port):
		return
	if not await _race_and_remote_edit():
		return
	if role == "host":
		if not await _host_lower():
			return
	else:
		if not await _guest_lower():
			return
	# Both roles have finished checking live state before announcing PASS;
	# a peer may then exit and let the production disconnect handler clean up.
	set_process(false)
	if not _mark("verified_" + role):
		return
	if not await _wait("both processes verified lower terrain", func(): return _marked("verified_host") and _marked("verified_guest")):
		return
	print(_prefix(), "PASS")
	get_tree().quit(0)


func _enter_room(port: int) -> bool:
	if role == "host":
		lab.host_room(port)
		me = HOST
		if not _require(lab.multiplayer.multiplayer_peer is ENetMultiplayerPeer and _both_room_or_solo(), "host created real ENet room"):
			return false
		_teleport(lab.stage_origin(0) + Shell.PLATE_CENTER + Vector3(-1, 0.12, 0))
		if not await _wait("host settles on plate alone", func(): return _on_plate(HOST) and _body().is_on_floor()):
			return false
		if not await _hold("one player on plate cannot start", 350, func():
			return _both_room_or_solo() and lab.multiplayer.get_peers().is_empty() and _on_plate(HOST)):
			return false
		if not _mark("solo_checked"):
			return false
	else:
		if not await _wait("host finishes solo plate check", func(): return _marked("solo_checked")):
			return false
		lab.join_room("127.0.0.1", port)

	if not await _wait("real ENet roster of two, both in room", func():
		var peer := lab.multiplayer.multiplayer_peer as ENetMultiplayerPeer
		return peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
			and lab.multiplayer.get_peers().size() == 1 and lab.players.size() == 2 \
			and lab.assignment.size() == 2 and lab.assignment.values().count(0) == 2):
		return false
	me = lab.multiplayer.get_unique_id()
	guest = lab.multiplayer.get_peers()[0] if role == "host" else me
	if not _require(guest != HOST and lab.players.has(guest) and lab.players.has(HOST)
			and lab.multiplayer.get_peers()[0] == (guest if role == "host" else HOST), "roster matches actual ENet peer IDs"):
		return false
	if not await _wait("both stages prewarm while both players are in the room", func():
		return _both_on(0) and lab._layer_ready(1) and lab._layer_ready(2), CROSS_PROCESS_TRANSITION_MS):
		return false
	_layer_one = lab.stages[1]
	var plate := lab.stage_origin(0) + Shell.PLATE_CENTER
	var plate_feet := plate + Vector3(-1 if role == "host" else 1, 0, 0)
	if role == "host":
		if not await _hold("host still cannot start while guest is off plate", 300, func():
			return _both_on(0) and _on_plate(HOST) and not _on_plate(guest) and _body().is_on_floor()):
			return false
		if not _mark("waited_for_guest"):
			return false
	else:
		if not await _wait("host verified guest is off plate", func(): return _marked("waited_for_guest")):
			return false
		_teleport(plate_feet + Vector3.UP * 0.12)
	if not await _follow_drop("pressure plate", plate_feet, 0, 1, plate.y - 10.0):
		return false
	if not await _wait("both players reach resident layer 1 with world-space feet replicated", func():
		var p: Vector3 = lab._pose[guest if role == "host" else HOST]
		var expected := plate - (plate_feet - plate)
		expected.y = lab.stage_origin(1).y
		return _both_on(1) and p.distance_to(expected) < LANDING_TOLERANCE):
		return false
	var target := _shaft_cells(0)[0]
	var terrain := _layer_one.terrain
	var hit := terrain.aim(terrain.to_global(Vector3(target) + Vector3(0.5, 3, 0.5)), Vector3.DOWN, 5.0)
	return _require(terrain.global_position.is_equal_approx(Vector3.ZERO) and hit != null
		and hit.position == target and hit.previous_position == target + Vector3i.UP,
		"global aim on upper terrain returns local floor cell %s and previous cell (got %s)" % [target,
			"null" if hit == null else "%s / %s" % [hit.position, hit.previous_position]])


func _race_and_remote_edit() -> bool:
	var terrain := _layer_one.terrain
	var base := _revision(1)
	if not _require(base == 0 and terrain.cell(RACE) == Layout.Cell.SOIL and terrain.cell(REMOTE) == Layout.Cell.SOIL,
			"both race and witness cells have original soil, with no prior revision"):
		return false
	if not _mark("race_ready_" + role):
		return false
	if not await _wait("both contenders ready on layer 1", func(): return _marked("race_ready_host") and _marked("race_ready_guest")):
		return false
	lab.try_edit(RACE, Terrain.Tool.HAND)
	if not _mark("race_sent_" + role):
		return false
	if not await _wait("same-cell race converges to one revision", func():
		return _marked("race_sent_host") and _marked("race_sent_guest") and _revision(1) == base + 1 and terrain.cell(RACE) == Layout.Cell.AIR):
		return false
	if not _mark("race_checked_" + role):
		return false
	if role == "guest":
		if not await _wait("host and guest checked same-cell revision", func(): return _marked("race_checked_host")):
			return false
		# Ordered behind the guest race request on the same reliable channel.
		# Accepting this distinct edit also proves that request has been drained.
		lab.try_edit(REMOTE, Terrain.Tool.HAND)
	if not await _wait("guest-only edit accepted and replicated, total layer 1 revisions = 2", func():
		return _revision(1) == base + 2 and terrain.cell(REMOTE) == Layout.Cell.AIR and terrain.cell(RACE) == Layout.Cell.AIR):
		return false
	_preserved.assign([RACE, REMOTE])
	_min_layer_one_revision = base + 2
	if not _mark("remote_checked_" + role):
		return false
	return await _wait("both saw the guest-only patch", func(): return _marked("remote_checked_host") and _marked("remote_checked_guest"))


func _host_lower() -> bool:
	if not await _open_and_drop(0):
		return false
	if not await _wait("only host landed on layer 2", func():
		return lab.assignment.get(HOST) == 2 and lab.assignment.get(guest) == 1 and _body().is_on_floor()):
		return false
	var lower := lab.stages[2].terrain
	if not _require(_revision(2) == 0 and lower.cell(LOWER) == Layout.Cell.SOIL, "lower witness cell begins unedited"):
		return false
	lab.try_edit(LOWER, Terrain.Tool.HAND)
	if not await _wait("host commits lower patch while guest is on layer 1", func():
		return _revision(2) == 1 and lower.cell(LOWER) == Layout.Cell.AIR and lab.assignment.get(guest) == 1):
		return false
	if not _mark("host_lower_edited"):
		return false
	if not await _wait("guest verified lower patch while still upstairs", func(): return _marked("guest_lower_replicated"), CROSS_PROCESS_TRANSITION_MS):
		return false
	if not await _wait("host receives guest world pose beside shaft B", func():
		var staging := _layer_one.terrain.to_global(_shaft_center(1) + SHAFT_STAGING_OFFSET)
		return lab.assignment.get(guest) == 1 and lab._pose[guest].distance_to(staging) < 0.15):
		return false
	if not _mark("host_saw_guest_at_B"):
		return false
	if not await _wait("guest landing beneath B replicates world feet to host", func():
		var center := _shaft_center(1)
		center.y = lab.stage_origin(2).y
		return _both_on(2) and lab._pose[guest].distance_to(center) < LANDING_TOLERANCE,
		CROSS_PROCESS_TRANSITION_MS):
		return false
	return _require(_revision(2) == 1 and lower.cell(LOWER) == Layout.Cell.AIR and _revision(1) == 10
		and _cells_are_air(_layer_one.terrain, _shaft_cells(1)), "host retains lower patch and both layer 1 openings")


func _guest_lower() -> bool:
	var layer_two: Stage = lab.stages[2]
	var lower := layer_two.terrain
	if not await _wait("guest receives host's patch on prewarmed layer 2 while still upstairs", func():
		return (_marked("host_lower_edited") and lab.assignment.get(HOST) == 2 and lab.assignment.get(guest) == 1
			and _body().is_on_floor() and absf(_body().global_position.y - lab.stage_origin(1).y) < LANDING_TOLERANCE
			and lab.stages.get(2) == layer_two and _revision(2) == 1 and lower.cell(LOWER) == Layout.Cell.AIR),
		CROSS_PROCESS_TRANSITION_MS):
		return false
	if not _require(_revision(1) == 6 and _cells_are_air(_layer_one.terrain, _shaft_cells(0)), "guest received host A opening while remaining on layer 1"):
		return false
	if not _mark("guest_lower_replicated") or not await _open_and_drop(1):
		return false
	return _require(_both_on(2) and lab.stages.get(2) == layer_two and _revision(2) == 1
		and lower.cell(LOWER) == Layout.Cell.AIR, "guest lands on the same lower terrain that received the patch upstairs")


func _open_and_drop(index: int) -> bool:
	var terrain := _layer_one.terrain
	var cells := _shaft_cells(index)
	var center := _shaft_center(index)
	var staging := terrain.to_global(center + SHAFT_STAGING_OFFSET)
	_teleport(staging + Vector3.UP * 0.3)
	if not await _wait("standing on solid shaft %d floor with pose known" % index, func():
		return (_body().is_on_floor() and lab._pose[me].distance_to(staging) < 0.15
			and _floor_matches(terrain, cells, true))):
		return false
	# Host independently validates reach from the last received ENet pose.
	if role == "guest" and not await _wait("host received guest pose near shaft B", func(): return _marked("host_saw_guest_at_B")):
		return false
	var base := _revision(1)
	for cell in cells:
		if not _require(terrain.cell(cell) == Layout.Cell.ROCK, "shaft %d starts as rock at %s" % [index, cell]):
			return false
		lab.try_edit(cell, Terrain.Tool.PICK)
	if not await _wait("shaft %d four edits applied and native collider rebuilt" % index, func():
		return _revision(1) == base + cells.size() and _cells_are_air(terrain, cells) and _floor_matches(terrain, cells, false)):
		return false
	_preserved.append_array(cells)
	_min_layer_one_revision = base + cells.size()
	var feet := terrain.to_global(center + Vector3.UP * 1.65)
	_teleport(feet)
	if not _require(_body().global_position.y > Layout.BOTTOM_Y + 1, "placed feet above floor; no transition forced"):
		return false
	return await _follow_drop("shaft %s" % ["A" if index == 0 else "B"], feet, 1, 2, Coop.CROSS_Y)


func _follow_drop(label: String, start: Vector3, source: int, destination: int, checkpoint_y: float) -> bool:
	print(_prefix(), "sample physics: ", label)
	var body := _body()
	var camera := body.camera
	var scene := get_tree().current_scene
	var previous := body.global_position
	var previous_vy := body.velocity.y
	var previous_frame := -1
	var last_depth := source
	var samples := 0
	var crossed := false
	var landing_y := lab.stage_origin(destination).y
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var deadline := Time.get_ticks_msec() + CROSS_PROCESS_TRANSITION_MS
	if not _require(lab.assignment.get(me) == source and previous.y > checkpoint_y, label + ": observed from above the opening"):
		return false
	while not _failed and Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		var frame := Engine.get_physics_frames()
		if not _require(previous_frame < 0 or frame == previous_frame + 1, label + ": samples are from consecutive physics ticks"):
			return false
		previous_frame = frame
		samples += 1
		if not _require(get_tree().current_scene == scene and is_instance_valid(lab) and is_instance_valid(body)
				and is_instance_valid(camera) and lab.players.get(me) == body and lab.is_ancestor_of(body)
				and body.camera == camera and body.is_ancestor_of(camera) and camera.is_current()
				and body.controls_enabled and body.is_visible_in_tree(), label + ": original scene, visible controlled body and active camera persist"):
			return false
		var p := body.global_position
		var depth: int = lab.assignment.get(me, -1)
		if not _require(depth in [source, destination] and depth >= last_depth,
				"%s: depth cannot be transient or go backwards (depth=%d y=%.3f)" % [label, depth, p.y]):
			return false
		last_depth = depth
		if not _require(Vector2(p.x - start.x, p.z - start.z).length() < XZ_TOLERANCE,
				"%s: feet left the drop column (start=%s feet=%s)" % [label, start, p]):
			return false
		# The faster endpoint covers acceleration and the impact tick (where velocity can reset).
		var max_step := maxf(absf(previous_vy), absf(body.velocity.y)) * dt + 0.04
		if not _require(absf(p.y - previous.y) <= max_step,
				"%s: discontinuous Y step %.3f -> %.3f (limit %.3f)" % [label, previous.y, p.y, max_step]):
			return false
		if destination == 2 and p.y > landing_y + 9.0:
			if not _require(depth == source, "%s: became layer 2 too far above its surface (y=%.3f)" % [label, p.y]):
				return false
		if previous.y >= checkpoint_y and p.y < checkpoint_y:
			if not _require(not body.is_on_floor(), label + ": physically airborne at the checkpoint"):
				return false
			crossed = true
			print(_prefix(), label, " checkpoint at y=", p.y, " depth=", depth)
		if depth == destination and body.is_on_floor() and absf(p.y - landing_y) < LANDING_TOLERANCE \
				and lab._pose[me].distance_to(p) < LANDING_TOLERANCE:
			if not _require(crossed, label + ": traversed the checkpoint before landing"):
				return false
			print(_prefix(), label, " landed at ", p, " after ", samples, " consecutive physics samples")
			return true
		previous = p
		previous_vy = body.velocity.y
		_yield_native()
	return _require(false, label + ": timeout waiting for a physical landing at y=" + str(landing_y))


func _shaft_cells(index: int) -> Array[Vector3i]:
	var corner: Vector2i = Layout.SHAFTS[index] + Vector2i.ONE
	var p := Vector3i(corner.x, Layout.BOTTOM_Y, corner.y)
	return [p, p + Vector3i.RIGHT, p + Vector3i.BACK, p + Vector3i.RIGHT + Vector3i.BACK]


func _shaft_center(index: int) -> Vector3:
	return Vector3(_shaft_cells(index)[0]) + Vector3(1, 0, 1)


func _floor_matches(terrain: Terrain, cells: Array[Vector3i], closed: bool) -> bool:
	for cell in cells:
		var p := terrain.to_global(Vector3(cell) + Vector3(0.5, 0, 0.5))
		var lower_y := lab.stage_origin(2).y
		var query := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3, Vector3(p.x, lower_y - 1, p.z), 1)
		var hit := terrain.get_world_3d().direct_space_state.intersect_ray(query)
		var point: Vector3 = hit.get("position", Vector3.INF)
		var expected := p.y + 1.0 if closed else lower_y  # rock top or unobstructed path to the lower surface
		if absf(point.y - expected) > 0.15:
			return false
	return true


func _cells_are_air(terrain: Terrain, cells: Array[Vector3i]) -> bool:
	for cell in cells:
		if terrain.cell(cell) != Layout.Cell.AIR:
			return false
	return true


func _process(_delta: float) -> void:
	if not _preserved.is_empty() and not _failed:
		_require(is_instance_valid(_layer_one) and lab.stages.get(1) == _layer_one
			and _revision(1) >= _min_layer_one_revision and _cells_are_air(_layer_one.terrain, _preserved),
			"original layer 1 instance and its edited cells persisted through transition")


func _body() -> Player:
	return lab.players[me]


func _teleport(p: Vector3) -> void:
	_body().global_position = p
	_body().velocity = Vector3.ZERO
	_body().reset_physics_interpolation()


func _both_room_or_solo() -> bool:
	return lab.assignment.size() == 1 and lab.assignment.get(HOST) == 0


func _on_plate(id: int) -> bool:
	return lab._stands_on_plate(lab._pose[id])


func _both_on(layer: int) -> bool:
	return lab.assignment.get(HOST) == layer and lab.assignment.get(guest) == layer


func _revision(layer: int) -> int:
	return lab.revision.get(layer, 0)


func _mark(name: String) -> bool:
	var marker := FileAccess.open(sync_dir.path_join(name), FileAccess.WRITE)
	if not _require(marker != null, "write barrier " + name):
		return false
	marker.close()
	return true


func _marked(name: String) -> bool:
	return FileAccess.file_exists(sync_dir.path_join(name))


func _wait(label: String, predicate: Callable, budget_ms: int = STEP_MS) -> bool:
	print(_prefix(), "wait: ", label)
	var deadline := Time.get_ticks_msec() + budget_ms
	while not _failed:
		if predicate.call():
			print(_prefix(), "ok: ", label)
			return true
		if Time.get_ticks_msec() >= deadline:
			break
		await get_tree().process_frame
		_yield_native()
	return _require(false, "timeout: " + label)


func _hold(label: String, duration_ms: int, predicate: Callable) -> bool:
	print(_prefix(), "hold: ", label)
	var deadline := Time.get_ticks_msec() + duration_ms
	while not _failed:
		if not _require(predicate.call(), label):
			return false
		if Time.get_ticks_msec() >= deadline:
			print(_prefix(), "ok: ", label)
			return true
		await get_tree().process_frame
		_yield_native()
	return false


func _yield_native() -> void:
	# ENet and voxel workers need wall time; do not sleep all 1,000 simulated frames/s.
	if Engine.get_process_frames() % 4 == 0:
		OS.delay_msec(2)


func _require(ok: bool, label: String) -> bool:
	if not ok and not _failed:
		_failed = true
		push_error(_prefix() + "FAIL: " + label)
		if lab != null:
			printerr(_prefix(), "assignment=", lab.assignment, " stages=", lab.stages.keys(),
				" revisions=", lab.revision, " pending layers=", lab._pending.keys(), " poses=", lab._pose)
		get_tree().quit(1)
	return ok and not _failed


func _prefix() -> String:
	return "[CoopLab ENet %s] " % role
