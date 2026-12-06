extends Node
## Only scheduling uses shared files. Room start, poses, combat, reset, and edits
## run through the production scene and its two real localhost ENet peers.

const LAB := preload("res://Prefab/CoopLab/coop_lab.tscn")
const Coop = preload("res://Prefab/CoopLab/coop_lab.gd")
const Shell = preload("res://Prefab/CoopLab/coop_shell.gd")
const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
const HOST := 1
const WITNESS := Vector3i(16, -1, 18)
const HOST_FEET := Vector3(16.0, 0.0, 16.0)
const GUEST_FEET := Vector3(16.0, 0.0, 17.6)
const STEP_MS := 8000
const WORLD_MS := 16000

var lab: Coop
var combat: Variant
var role: String
var sync_dir: String
var peer: ENetMultiplayerPeer
var me: int
var guest: int
var first_round: int
var starting_hp: Dictionary[int, float] = {}
var failed := false


func _ready() -> void:
	print("[CoopCombat ENet] START ", OS.get_cmdline_user_args())
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _require(args.size() == 3, "expected -- <host|guest> <UDP port> <fresh barrier directory>"):
		return
	role = args[0]
	sync_dir = args[2]
	var port := args[1].to_int()
	if not _require(role in ["host", "guest"] and port > 0 and port <= 65535 and DirAccess.dir_exists_absolute(sync_dir),
			"valid role, port and barrier directory"):
		return
	lab = LAB.instantiate() as Coop
	add_child(lab)
	combat = lab.get("combat")
	if not _require(is_instance_valid(combat) and combat.has_method("request_action") and combat.has_method("damage_player"),
			"CoopLab exposes its combat controller"):
		return
	if not await _connect_room(port) or not await _start_round("first"):
		return
	if not await _wait("layer 1 quake mushroom and boar are active in the combat snapshot", _enemies_spawned):
		return
	first_round = combat.round_id
	for id in [HOST, guest]:
		starting_hp[id] = _hp(id)
	if not await _barrier("first_stats_recorded") or not await _edit_witness():
		return
	if not await _standing_attack() or not await _dodge() or not await _rescue():
		return
	if not await _wipe() or not await _start_round("second"):
		return
	if not _require(combat.round_id > first_round and _link_intact() and _fresh_terrain()
			and is_equal_approx(_hp(HOST), starting_hp[HOST]) and is_equal_approx(_hp(guest), starting_hp[guest]),
			"second run starts on the same ENet link, with fresh terrain and both players at full health"):
		return
	if not await _enemy_hit() or not await _barrier("verified"):
		return
	print(_prefix(), "PASS")
	get_tree().quit(0)


func _connect_room(port: int) -> bool:
	if role == "host":
		lab.host_room(port)
		if not _require(lab.multiplayer.multiplayer_peer is ENetMultiplayerPeer, "host created real ENet room") or not _mark("listening"):
			return false
	else:
		if not await _wait("host is listening", func(): return _marked("listening")):
			return false
		lab.join_room("127.0.0.1", port)
	if not await _wait("connected ENet roster of two", func():
		var enet := lab.multiplayer.multiplayer_peer as ENetMultiplayerPeer
		return enet != null and enet.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
			and lab.multiplayer.get_peers().size() == 1 and lab.players.size() == 2 and lab.assignment.values().count(0) == 2):
		return false
	peer = lab.multiplayer.multiplayer_peer as ENetMultiplayerPeer
	me = lab.multiplayer.get_unique_id()
	guest = lab.multiplayer.get_peers()[0] if role == "host" else me
	return _require(_link_intact(), "production roster uses the real ENet IDs")


func _start_round(label: String) -> bool:
	if not await _wait(label + ": room hatch is restored and both terrains are ready", func():
		return _on_layers(0, 0) and _hatch_closed() and lab._layer_ready(1) and lab._layer_ready(2), WORLD_MS):
		return false
	if not await _barrier(label + "_ready"):
		return false
	var feet := lab.stage_origin(0) + Shell.PLATE_CENTER + Vector3(-1.0 if me == HOST else 1.0, 0.12, 0.0)
	_teleport(feet)
	return await _wait(label + ": plate opens and both physically land on layer 1 with combat state", func():
		return _on_layers(1, 1) and not _hatch_closed() and _body().is_on_floor() \
			and absf(_body().global_position.y - lab.stage_origin(1).y) < 0.15 \
			and absf(lab._pose[guest if me == HOST else HOST].y - lab.stage_origin(1).y) < 0.15 \
			and _both_standing() and _stamina(HOST) > 0.0 and _stamina(guest) > 0.0, WORLD_MS)


func _edit_witness() -> bool:
	if not _require(_fresh_terrain(), "first run starts with original terrain and revision zero"):
		return false
	# Keep the players away from enemy spawns, but in melee proximity to one another.
	_teleport(lab.stage_origin(1) + (HOST_FEET if me == HOST else GUEST_FEET) + Vector3.UP * 0.1)
	_set_yaw(0.0)
	if not await _wait("same-layer staging positions and forward facing replicate", func(): return _same_layer_setup(1.0)):
		return false
	if not await _barrier("checked_original_terrain"):
		return false
	if me == HOST:
		lab.try_edit(WITNESS, Terrain.Tool.HAND)
	return await _wait("real host edit produces revision 1 and removes the soil witness on both peers", func():
		return lab.revision.get(1, 0) == 1 and lab.stages[1].terrain.cell(WITNESS) == Layout.Cell.AIR)


func _standing_attack() -> bool:
	if not await _guest_attack("standing", false):
		return false
	if not await _hold("accepted guest attack cannot damage the in-range standing teammate", 150, func():
		return _both_standing() and is_equal_approx(_hp(HOST), starting_hp[HOST])):
		return false
	return await _barrier("standing_checked")


func _dodge() -> bool:
	var before := _hp(HOST)
	var before_stamina := _stamina(HOST)
	if not await _barrier("dodge_observer_ready"):
		return false
	if me == HOST:
		combat.request_action(&"dodge")
	if not await _wait("host dodge drains stamina and the snapshot reaches the other peer", func(): return _stamina(HOST) < before_stamina - 0.01):
		return false
	if me == HOST:
		# Do not wait for the guest's acknowledgement while immunity is ticking.
		combat.damage_player(HOST, 8.0)
		if not _require(is_equal_approx(_hp(HOST), before), "accepted dodge negates enemy-path damage immediately"):
			return false
	if not await _hold("no dodged damage in either combat view", 150, func(): return is_equal_approx(_hp(HOST), before)):
		return false
	if not await _barrier("dodge_checked"):
		return false
	# Wait in both simulation and wall time: a damage call after the same dodge
	# must actually land, proving the unchanged HP above was not a no-op API.
	await get_tree().create_timer(0.8).timeout
	if me == HOST:
		combat.damage_player(HOST, 8.0)
	if not await _wait("normal damage lands after dodge immunity has expired", func(): return is_equal_approx(_hp(HOST), before - 8.0)):
		return false
	return await _barrier("normal_damage_checked")


func _rescue() -> bool:
	if me == HOST:
		# Recenter after dodge in case the controller moves the body.
		_teleport(lab.stage_origin(1) + HOST_FEET + Vector3.UP * 0.1)
		combat.damage_player(HOST, 10000.0)
	if not await _wait("normal damage downs the host only, in melee range of the guest", func():
		return _down(HOST) and not _down(guest) and _hp(HOST) <= 0.0 and _rescue_hits(HOST) == 0 \
			and _same_layer_setup(1.0) and combat.round_id == first_round):
		return false
	if not await _barrier("downed_on_same_layer"):
		return false
	if me == guest:
		_set_yaw(PI)
	if not await _wait("guest facing away is visible in both poses before attack", func(): return _same_layer_setup(-1.0)):
		return false
	if not await _guest_attack("away", false):
		return false
	if not await _hold("accepted back-facing attack earns no rescue hit", 150, func():
		return _down(HOST) and _rescue_hits(HOST) == 0 and combat.round_id == first_round):
		return false
	if not await _barrier("away_checked"):
		return false
	if me == guest:
		_set_yaw(0.0)
	if not await _wait("guest turns to face the downed host; host receives yaw before attacks", func(): return _same_layer_setup(1.0)):
		return false
	if not await _guest_attack("rescue_one", true):
		return false
	if not await _wait("first accepted facing attack awards one rescue hit", func(): return _down(HOST) and _rescue_hits(HOST) == 1):
		return false
	if not await _hold("duplicate immediate attack cannot bypass rescue cooldown", 150, func():
		return _down(HOST) and _hp(HOST) <= 0.0 and _rescue_hits(HOST) == 1 and combat.round_id == first_round):
		return false
	if not await _barrier("first_rescue_checked") or not await _guest_attack("rescue_two", false):
		return false
	if not await _wait("second accepted facing attack revives host with partial HP", func():
		return _both_standing() and _hp(HOST) < starting_hp[HOST] and combat.round_id == first_round):
		return false
	return await _barrier("rescue_checked")


func _guest_attack(label: String, duplicate: bool) -> bool:
	# Use a simulated cooldown between attack phases; the duplicate is sent in
	# the very same frame over ENet, without waiting for the first result.
	await get_tree().create_timer(1.0).timeout
	var before := _stamina(guest)
	if not await _barrier(label + "_observer_ready"):
		return false
	if me == guest:
		combat.request_action(&"attack")
		if duplicate:
			combat.request_action(&"attack")
	return await _wait(label + ": accepted guest attack drains stamina on both peers", func(): return _stamina(guest) < before - 0.01)


func _wipe() -> bool:
	if me == guest:
		# Test positioning only. The host must derive depth from this actual ENet
		# world pose; never write _pose/assignment or call a transition RPC.
		_teleport(lab.stage_origin(2) + GUEST_FEET + Vector3.UP * 0.15)
	if not await _wait("host assigns guest to layer 2 from replicated world Y while host stays on layer 1", func():
		return _on_layers(1, 2) and absf(lab._pose[guest].y - lab.stage_origin(2).y) < 0.2 \
			and _body().is_on_floor() and _both_standing()):
		return false
	if not await _barrier("split_checked"):
		return false
	if me == HOST:
		# The revive grants a brief immunity; tick past it on the authority.
		var safety_tick := 2.0 / float(Engine.physics_ticks_per_second)
		await get_tree().create_timer(float(combat.revive_immunity_seconds) + safety_tick, true, true).timeout
		combat.damage_player(HOST, 10000.0)
	if not await _wait("upper host is down with lower guest still standing", func():
		return _on_layers(1, 2) and _down(HOST) and not _down(guest) and _hp(guest) > 0.0):
		return false
	if not await _hold("one downed player across layers does not wipe the run", 350, func():
		return _link_intact() and _on_layers(1, 2) and _down(HOST) and not _down(guest) \
			and combat.round_id == first_round and not _hatch_closed() and lab.revision.get(1, 0) == 1):
		return false
	if not await _barrier("split_down_checked"):
		return false
	if me == HOST:
		combat.damage_player(guest, 10000.0)
	if not await _wait("all active peers down: round advances and both original IDs return to restored room", func():
		return combat.round_id > first_round and _link_intact() and _on_layers(0, 0) and _hatch_closed() \
			and not _down(HOST) and not _down(guest) and _body().is_on_floor() \
			and absf(_body().global_position.y - lab.stage_origin(0).y) < 1.0, WORLD_MS):
		return false
	if not await _wait("both rebuilt terrains are ready; witness is original soil again with zero revisions", _fresh_terrain, WORLD_MS):
		return false
	# Audit damage outside an active run without assuming the lobby keeps HP
	# entries rather than clearing them at wipe.
	var room_health: Dictionary = combat.health.duplicate()
	var after_wipe: int = combat.round_id
	if not await _barrier("room_damage_ready"):
		return false
	if me == HOST:
		combat.damage_player(HOST, 10000.0)
		combat.damage_player(guest, 10000.0)
	if not await _hold("lobby rejects damage without clearing the ENet session", 200, func():
		return _link_intact() and _on_layers(0, 0) and _hatch_closed() and combat.round_id == after_wipe \
			and combat.health == room_health and not _down(HOST) and not _down(guest)):
		return false
	return await _barrier("reset_checked")


func _body() -> Player:
	return lab.players[me]


func _teleport(feet: Vector3) -> void:
	_body().global_position = feet
	_body().velocity = Vector3.ZERO
	_body().reset_physics_interpolation()


func _set_yaw(yaw: float) -> void:
	_body().silhouette.rotation.y = yaw


func _same_layer_setup(direction_sign: float) -> bool:
	if not _on_layers(1, 1) or not _body().is_on_floor():
		return false
	var host_pos: Vector3 = lab._pose[HOST]
	var guest_pos: Vector3 = lab._pose[guest]
	var to_host := host_pos - guest_pos
	var forward := -lab.players[guest].silhouette.global_basis.z
	return host_pos.distance_to(lab.stage_origin(1) + HOST_FEET) < 0.2 \
		and guest_pos.distance_to(lab.stage_origin(1) + GUEST_FEET) < 0.2 \
		and to_host.length() < 2.0 and forward.dot(to_host.normalized()) * direction_sign > 0.9


func _link_intact() -> bool:
	var others := lab.multiplayer.get_peers()
	return peer != null and lab.multiplayer.multiplayer_peer == peer \
		and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
		and lab.multiplayer.get_unique_id() == me and guest != HOST \
		and others.size() == 1 and others[0] == (guest if me == HOST else HOST) \
		and lab.players.size() == 2 and lab.players.has(HOST) and lab.players.has(guest)


func _on_layers(host_layer: int, guest_layer: int) -> bool:
	return lab.assignment.size() == 2 and lab.assignment.get(HOST) == host_layer and lab.assignment.get(guest) == guest_layer


func _hatch_closed() -> bool:
	return not lab.shell._plate_collision.disabled and lab.shell._deck.is_visible_in_tree() \
		and lab.shell._deck.position.is_equal_approx(Vector3.ZERO) and lab.shell._deck.rotation.is_equal_approx(Vector3.ZERO)


func _fresh_terrain() -> bool:
	return lab._layer_ready(1) and lab._layer_ready(2) and lab.revision.get(1, 0) == 0 \
		and lab.revision.get(2, 0) == 0 and lab.stages[1].terrain.cell(WITNESS) == Layout.Cell.SOIL


func _enemy_hit() -> bool:
	# Do this after the second start so getting close to an enemy cannot affect
	# the stamina, rescue or wipe checks in the first run.
	if not await _wait("both enemies return after the second start", _enemies_spawned):
		return false
	var before: float = _mushroom().hp
	var expected := maxf(0.0, before - float(combat.attack_damage))
	if not await _barrier("enemy_hit_observers_ready"):
		return false
	if me == HOST:
		var target: Vector3 = _mushroom().feet
		_teleport(target + Vector3(0.0, 0.06, -1.65))
		if not await _wait("host is grounded in range of the real quake mushroom", func():
			var feet: Vector3 = _mushroom().feet
			return _body().is_on_floor() and lab._pose[HOST].distance_to(feet) < float(combat.attack_reach)):
			return false
		target = _mushroom().feet
		var direction := target - _body().global_position
		_set_yaw(atan2(-direction.x, -direction.z))
		combat.request_action(&"attack")
	return await _wait("host attack changes authoritative enemy HP and mirrors the result to the guest", func():
		var mushroom := _mushroom()
		if expected == 0.0:
			return mushroom.is_empty()
		return not mushroom.is_empty() and is_equal_approx(float(mushroom.hp), expected))


func _mushroom() -> Dictionary:
	var packet: Array = combat.field.snapshot()
	for row: Dictionary in packet:
		if row.kind == "quake_mushroom":
			return row
	return {}


func _enemies_spawned() -> bool:
	var kinds: Dictionary[String, int] = {}
	var packet: Array = combat.field.snapshot()
	for row: Dictionary in packet:
		var feet: Vector3 = row.feet
		if row.hp <= 0.0 or not feet.is_finite() or absf(feet.y - lab.stage_origin(1).y) > 2.0:
			return false
		kinds[String(row.kind)] = int(row.id)
	return packet.size() == 2 and kinds.has("quake_mushroom") and kinds.has("boar") \
		and kinds["quake_mushroom"] != kinds["boar"]


func _hp(id: int) -> float:
	return combat.health.get(id, -1.0)


func _stamina(id: int) -> float:
	return combat.stamina.get(id, -1.0)


func _down(id: int) -> bool:
	return combat.downed.get(id, false)


func _rescue_hits(id: int) -> int:
	return combat.rescue_hits.get(id, 0)


func _both_standing() -> bool:
	return _hp(HOST) > 0.0 and _hp(guest) > 0.0 and not _down(HOST) and not _down(guest)


func _mark(name: String) -> bool:
	var marker := FileAccess.open(sync_dir.path_join(name), FileAccess.WRITE)
	if not _require(marker != null, "write barrier " + name):
		return false
	marker.close()
	return true


func _marked(name: String) -> bool:
	return FileAccess.file_exists(sync_dir.path_join(name))


func _barrier(name: String) -> bool:
	if not _mark(name + "_" + role):
		return false
	return await _wait("both peers checked " + name, func(): return _marked(name + "_host") and _marked(name + "_guest"))


func _wait(label: String, predicate: Callable, budget_ms: int = STEP_MS) -> bool:
	print(_prefix(), "wait: ", label)
	var deadline := Time.get_ticks_msec() + budget_ms
	while not failed:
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
	while not failed:
		if not _require(predicate.call(), label):
			return false
		if Time.get_ticks_msec() >= deadline:
			print(_prefix(), "ok: ", label)
			return true
		await get_tree().process_frame
		_yield_native()
	return false


func _yield_native() -> void:
	# ENet, native voxel jobs, and the other process require wall time.
	if Engine.get_process_frames() % 4 == 0:
		OS.delay_msec(2)


func _require(ok: bool, label: String) -> bool:
	if not ok and not failed:
		failed = true
		push_error(_prefix() + "FAIL: " + label)
		if is_instance_valid(lab):
			printerr(_prefix(), "ids=", lab.players.keys(), " assignment=", lab.assignment, " poses=", lab._pose,
				" revisions=", lab.revision, " stages=", lab.stages.keys())
		if is_instance_valid(combat):
			printerr(_prefix(), "round=", combat.round_id, " HP=", combat.health, " stamina=", combat.stamina,
				" downed=", combat.downed, " rescue hits=", combat.rescue_hits)
		get_tree().quit(1)
	return ok and not failed


func _prefix() -> String:
	return "[CoopCombat ENet %s] " % role
