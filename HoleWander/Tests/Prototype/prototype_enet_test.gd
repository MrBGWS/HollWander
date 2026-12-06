extends Node
## The barrier files only coordinate observations; gameplay uses the real prototype
## APIs and peer RPCs. Only local bodies are staged, never peer poses or assignments.

const LAB = preload("res://Prefab/Prototype/prototype.tscn")
const STREAM_LAB := "res://Prefab/Prototype/prototype_streaming.tscn"
const StreamTerrain = preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const Fungi = preload("res://Prefab/Streaming/Ecology/stream_fungi.gd")
const CLEARING := Vector3(16, 0, 16)
const Shell = preload("res://Prefab/CoopLab/coop_shell.gd")
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
const ForestLayout = preload("res://Prefab/Prototype/Ecology/forest_layout.gd")
const Terrain = preload("res://Prefab/VoxelLab/lab_terrain.gd")
const HOST := 1
const STEP_MS := 10000
const LONG_MS := 24000

var lab: Variant
var combat: Variant
var survival: Variant
var role := ""
var sync_dir := ""
var peer: ENetMultiplayerPeer
var me: int
var guest: int
var epoch: int
var baseline: String
var start_seed: int
var shaft := Vector3.INF
var first_shaft := Vector3.INF
var failed := false
var fall_trace: Array[Vector3] = []
var trace_fall := false
var streaming := false
var early_checkpoint := false
var shaft_open_observed := false


func _ready() -> void:
	print("[Prototype ENet] START ", OS.get_cmdline_user_args())
	_run.call_deferred()


func _physics_process(_delta: float) -> void:
	if trace_fall and not failed:
		var body := _body()
		fall_trace.append(Vector3(body.global_position.y, body.velocity.y, float(body.is_on_floor())))
		if streaming and shaft.is_finite() and lab.assignment.get(me) == 1 and not shaft_open_observed:
			shaft_open_observed = _stream_shaft_open()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _require(args.size() >= 3 and args.size() <= 5, "expected -- <host|guest> <port> <fresh barrier directory> [streaming|f5] [hatch-combat-harvest]"):
		return
	role = args[0]
	sync_dir = args[2]
	var port := args[1].to_int()
	if not _require(role in ["host", "guest"] and port > 0 and port < 65536 and DirAccess.dir_exists_absolute(sync_dir), "valid launcher arguments"):
		return
	for option in args.slice(3):
		if not _require(option in ["streaming", "f5", "hatch-combat-harvest"], "known test option: " + option):
			return
	var f5 := "f5" in args.slice(3)
	if not _require(not (f5 and "streaming" in args.slice(3)), "one scene selection mode"):
		return
	streaming = f5 or "streaming" in args.slice(3)
	early_checkpoint = "hatch-combat-harvest" in args.slice(3)
	var entry: String = ProjectSettings.get_setting("application/run/main_scene") if f5 else STREAM_LAB
	var scene := load(entry) as PackedScene if streaming else LAB
	if not _require(scene != null, "requested Prototype scene loads"):
		return
	lab = scene.instantiate()
	if not _require(lab.use_streaming == streaming, "requested Prototype terrain route is active"):
		return
	start_seed = lab.world_seed
	if role == "guest":
		lab.world_seed ^= 0x5A5A  # A meaningful seed replication check, before either world exists.
	add_child(lab)
	combat = lab.combat
	survival = lab.survival
	if not _require(is_instance_valid(survival) and is_instance_valid(combat.boss), "real prototype installs Survival and Boss"):
		return
	if not await _connect_room(port) or not await _enter_forest():
		return
	if not await _chop(HOST, 0, Terrain.Tool.HAND) or not await _defeat(1, &"hard_cap") \
			or not await _craft(HOST, &"axe", &"axe") or not await _chop(HOST, 1, Terrain.Tool.AXE) \
			or not await _chop(guest, 4, Terrain.Tool.HAND) or not await _defeat(2, &"pork"):
		return
	if early_checkpoint:
		await _finish("hatch_combat_harvest")
		return
	if not await _meal() or not await _defeat(0, &"mycelium_ore") or not await _craft(HOST, &"pick", &"pick"):
		return
	if not await _dig_to_rock(guest, "guest") or not await _pickup(guest, &"mycelium_ore", Vector3.INF, "boss_second_stack") \
			or not await _craft(guest, &"pick", &"pick") or not await _break_through(guest, "guest"):
		return
	first_shaft = shaft
	if not await _dig_to_rock(HOST, "host") or not await _break_through(HOST, "host") or not await _wipe():
		return
	await _finish("full_run")


func _finish(tag: String) -> void:
	if await _barrier("verified_" + tag, false):
		print(_prefix() + "PASS")
		get_tree().quit(0)


func _connect_room(port: int) -> bool:
	if role == "host":
		lab.host_room(port)
		if not _require(lab.multiplayer.multiplayer_peer is ENetMultiplayerPeer, "host listening on real ENet") or not _mark("listening"):
			return false
	else:
		if not await _wait("host listening", func(): return _marked("listening")):
			return false
		lab.join_room("127.0.0.1", port)
	if not await _wait("real ENet roster of two", func():
		var enet := lab.multiplayer.multiplayer_peer as ENetMultiplayerPeer
		return enet != null and enet.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
			and lab.multiplayer.get_peers().size() == 1 and _on_layers(0, 0)):
		return false
	peer = lab.multiplayer.multiplayer_peer as ENetMultiplayerPeer
	me = lab.multiplayer.get_unique_id()
	guest = lab.multiplayer.get_peers()[0] if role == "host" else me
	epoch = combat.round_id
	return _require(_link_intact(), "both original player IDs belong to this ENet connection")


func _enter_forest() -> bool:
	if not await _wait("original terrain hatch support and local room floor ready", func():
		return lab._layer_ready(1) and lab._layer_ready(2) and _body().is_on_floor() and _hatch_closed(), LONG_MS):
		return false
	if not _require(_seed_matches() and _revisions_zero(), "host seed replaced differing guest seed before either layer generated"):
		return false
	baseline = _world_signature()
	if not await _barrier("baseline_" + baseline):
		return false
	# First stage only the host on the plate; prove one body does not open it.
	var plate: Vector3 = lab.shell.to_global(Shell.PLATE_CENTER)
	if me == HOST:
		_stage(plate + Vector3(-0.85, 0.12, 0.0))
	if not await _wait("host stands on closed plate while guest is off", func():
		return lab._stands_on_plate(lab._pose[HOST]) and not lab._stands_on_plate(lab._pose[guest]) and _hatch_closed()):
		return false
	if not await _barrier("single_on_plate"):
		return false
	if me == guest:
		_stage(plate + Vector3(0.85, 0.12, 0.0))
	fall_trace.clear()
	trace_fall = true
	if not await _wait("both bodies naturally reach the upper forest after hatch opens", func():
		return _on_layers(1, 1) and not _hatch_closed() and _body().is_on_floor() \
			and absf(lab._pose[HOST].y - lab.stage_origin(1).y) < 1.0 \
			and absf(lab._pose[guest].y - lab.stage_origin(1).y) < 1.0):
		return false
	trace_fall = false
	if not _require(_continuous_fall(18.0, 9.0), "real local body crossed intermediate room-to-forest heights while airborne"):
		return false
	if not await _wait("both original foes and Boss are active", func():
		return not _enemy(1).is_empty() and not _enemy(2).is_empty() and _boss().get("alive", false) and survival._active):
		return false
	return _require(_inventory(me).is_empty() and survival._drops.is_empty() and survival._camp.is_empty(), "run starts without grants")


func _chop(actor: int, index: int, tool: int) -> bool:
	if streaming:
		return await _chop_stream(actor, index, tool)
	var forest: Variant = lab._forest(1)
	var tree: StaticBody3D = forest._trees[index]
	var key := "tree_%d" % index
	if not _require(is_instance_valid(tree) and tree.hp > 0, key + " is a live seeded terrain-owned tree"):
		return false
	var foot := tree.global_position
	if not await _barrier(key + "_ready"):
		return false
	if not await _synced_stage(actor, foot + Vector3.LEFT * 1.6, key):
		return false
	if me == actor:
		while is_instance_valid(tree) and tree.hp > 0:
			var aim := foot + Vector3.UP * 1.35
			var hit := _ray(aim + Vector3.LEFT * 1.6, aim + Vector3.RIGHT)
			if not _require(hit.get("collider") == tree and forest.describe_surface(hit.position, hit.normal) == &"wood", key + " native stem collider classifies as wood"):
				return false
			var before: int = tree.hp
			var expected := maxi(0, before - (2 if tool == Terrain.Tool.AXE else 1))
			lab.try_surface_edit(hit.position, hit.normal, tool)
			if not await _wait(key + " legitimate chop HP %d -> %d" % [before, expected], func():
				return (not is_instance_valid(tree) and expected == 0) or (is_instance_valid(tree) and tree.hp == expected)):
				return false
	if not await _wait(key + " collapse replicated and produces physical wood", func():
		return (not is_instance_valid(tree) or tree.hp == 0) and _drop_id(&"wood", foot) != 0):
		return false
	return await _pickup(actor, &"wood", foot, key)


func _chop_stream(actor: int, index: int, tool: int) -> bool:
	var fungi: Variant = lab._fungi[1]
	# Take stable identities from seeded nearby columns, but require the actual
	# terrain-supported and ray-hittable trees on both peers before cutting.
	var sites: Array[Dictionary] = []
	for column in [Vector2i(0, 0), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1)]:
		for spec: Dictionary in fungi.column_specs(column):
			if Vector2(spec.foot.x, spec.foot.z).distance_to(Vector2(16, 16)) < 33.0:
				sites.append(spec)
	sites.sort_custom(func(a: Dictionary, b: Dictionary):
		return a.foot.distance_squared_to(CLEARING) < b.foot.distance_squared_to(CLEARING))
	var slot := 2 if index == 4 else index
	if not _require(sites.size() > slot, "seeded clearing has enough nearby stream fungus sites"):
		return false
	var tree_id: Vector3i = sites[slot].id
	var key := "stream_tree_%d_%d_%d" % [tree_id.x, tree_id.y, tree_id.z]
	if not await _wait(key + " mature collider resident", func():
		var node: Variant = fungi.resident_tree(tree_id)
		return is_instance_valid(node) and node.hp > 0):
		return false
	var tree: Variant = fungi.resident_tree(tree_id)
	var foot: Vector3 = tree.global_position
	if not await _barrier(key + "_ready") or not await _synced_stage(actor, foot + Vector3.LEFT * 1.6, key):
		return false
	if me == actor:
		var hp: int = tree.hp
		while hp > 0:
			var aim := foot + Vector3.UP * 1.35
			var hit := _ray(aim + Vector3.LEFT * 1.6, aim + Vector3.RIGHT)
			if not _require(hit.get("collider") == tree and fungi.tree_id(tree) == tree_id, key + " ray hits native streamed stem"):
				return false
			var expected := maxi(0, hp - (2 if tool == Terrain.Tool.AXE else 1))
			lab.try_surface_edit(hit.position, hit.normal, tool)
			if not await _wait(key + " legitimate chop HP %d -> %d" % [hp, expected], func():
				return int(fungi.sparse_state().get(tree_id, {}).get("hp", -1)) == expected):
				return false
			hp = expected
	if not await _wait(key + " replicated felling removes stem and drops physical wood", func():
		return fungi.resident_tree(tree_id) == null and int(fungi.sparse_state().get(tree_id, {}).get("hp", -1)) == 0 \
			and _drop_id(&"wood", foot) != 0):
		return false
	return await _pickup(actor, &"wood", foot, key)


func _defeat(id: int, loot: StringName) -> bool:
	var is_boss := id == 0
	var label := "boss" if is_boss else ("quake" if id == 1 else "boar")
	var initial := _boss() if is_boss else _enemy(id)
	if not _require(float(initial.get("hp", 0.0)) > 0.0 and _drop_id(loot) == 0, label + " starts alive with no matching loot"):
		return false
	if not await _barrier(label + "_live"):
		return false
	if me == HOST:
		if not await _fight(id, label):
			return false
	if not await _wait(label + " defeated through combat and drop replicated", func():
		return _foe_hp(id) <= 0.0 and _drop_id(loot) != 0, LONG_MS):
		return false
	if is_boss:
		if not await _wait("Boss produces separate stacks of 2 and 1 ore", func():
			return _drop_id(loot, Vector3.INF, 2) != 0 and _drop_id(loot, Vector3.INF, 1) != 0):
			return false
	# Keep the real edible drop around for the streaming eviction check.
	if streaming and not early_checkpoint and loot == &"pork":
		return true
	return await _pickup(HOST, loot, Vector3.INF, label, 2 if is_boss else 0)


func _fight(id: int, label: String) -> bool:
	var expires := Time.get_ticks_msec() + LONG_MS
	var initial_hp := _foe_hp(id)
	var strikes := 0
	var attempts := 0
	while _foe_hp(id) > 0.0 and not failed:
		if not _require(Time.get_ticks_msec() < expires and not combat.downed[me], label + " remains beatable with genuine player actions"):
			return false
		if combat.stamina[me] < combat.attack_cost:
			# Recover in the central clearing, not next to an attacking creature.
			if not await _stage_on_surface(Vector3(16, 0, 15)):
				return false
			if not await _wait(label + " normal stamina recovery", func(): return combat.stamina[me] >= combat.attack_cost * 2.0):
				return false
		await get_tree().create_timer(float(combat.attack_cooldown) + 0.04, true, true).timeout
		var row := _boss() if id == 0 else _enemy(id)
		if row.is_empty():
			break
		var target: Vector3 = row.origin if id == 0 else row.feet
		var directions := [Vector3.LEFT, Vector3.BACK, Vector3.RIGHT, Vector3.FORWARD]
		var at: Vector3 = target + directions[attempts % directions.size()] * (2.05 if id == 0 else 1.45)
		attempts += 1
		var hit := _floor(at)
		if hit.is_empty() or absf(float(hit.position.y) - target.y) > 1.1:
			continue
		_stage(hit.position + Vector3.UP * 0.07)
		await get_tree().physics_frame
		await get_tree().physics_frame
		var fresh := _boss() if id == 0 else _enemy(id)
		if fresh.is_empty():
			break
		target = fresh.origin if id == 0 else fresh.feet
		var d := target - _body().global_position
		_body().silhouette.rotation.y = atan2(-d.x, -d.z)
		var before := _foe_hp(id)
		combat.request_action(&"attack")
		for tick in 4:
			await get_tree().physics_frame
		if _foe_hp(id) < before:
			var strike_damage: float = combat.attack_damage * (1.0 if id == 1 else 1.4)
			if not _require(is_equal_approx(_foe_hp(id), maxf(0.0, before - strike_damage)), label + " real melee applies expected hand or axe damage"):
				return false
			strikes += 1
			print(_prefix(), label, " attack HP ", before, " -> ", _foe_hp(id))
	return _require(strikes > 0 and _foe_hp(id) <= 0.0 and initial_hp > 0.0, label + " took real HP damage and was defeated")


func _meal() -> bool:
	if me == HOST and not await _stage_on_surface(Vector3(16, 0, 15.5)):
		return false
	for station: StringName in [&"campfire", &"pot"]:
		if not await _action(HOST, station, func(): return _station(station), "placed " + station):
			return false
		if not await _wait("replicated same-layer " + station, func(): return _station(station)):
			return false
	if streaming:
		if not await _stream_camp_excursion():
			return false
		if not await _pickup(HOST, &"pork", Vector3.INF, "boar_after_reload"):
			return false
		if not await _synced_stage(HOST, Vector3(16, 0, 15.5), "returned_camp_cooking"):
			return false
	if not await _craft(HOST, &"meal", &"fried_pork"):
		return false
	var hp: float = combat.health_limit(HOST)
	var stamina: float = combat.stamina_limit(HOST)
	if not await _action(HOST, &"eat", func(): return _count(HOST, &"fried_pork") == 0, "meal consumed"):
		return false
	return await _wait("consumed pork meal replicates exact +20 HP / +10 stamina limits", func():
		return is_equal_approx(combat.health_limit(HOST), hp + 20.0) and is_equal_approx(combat.stamina_limit(HOST), stamina + 10.0))


func _stream_camp_excursion() -> bool:
	var pork_id := _drop_id(&"pork")
	if not _require(pork_id != 0 and survival._camp.size() == 2, "real pork drop and both camp stations exist before leaving"):
		return false
	var camp: Dictionary = survival._camp.duplicate(true)
	var pork: Dictionary = survival._drops[pork_id].duplicate(true)
	var rows := camp.duplicate()
	rows[pork_id] = pork
	var old_visuals := {}
	var terrain: StreamTerrain = lab._stream(1)
	for id: int in rows:
		var row: Dictionary = rows[id]
		if not await _wait("camp excursion original support and visual %d" % id, func():
			return terrain.area_ready(row.pos, 0.5) and is_instance_valid(survival._visuals.get(id))):
			return false
		old_visuals[id] = survival._visuals[id]
	if not await _barrier("camp_before_excursion"):
		return false
	for x in range(-8, -129, -24):
		if not await _stream_travel_stop(Vector3(x, 0, 14.5 if me == HOST else 17.5)):
			return false
	if not await _barrier("camp_both_peers_far"):
		return false
	if not await _wait("both station supports and pork native blocks and visuals evict locally", func():
		for id: int in rows:
			if is_finite(terrain.density_at(rows[id].pos)) or survival._visuals.has(id) or is_instance_valid(old_visuals[id]):
				return false
		return true, LONG_MS):
		return false
	if not _require(survival._camp == camp and survival._drops.get(pork_id) == pork, "native eviction preserves exact camp and pork ledger rows"):
		return false
	if not await _barrier("camp_both_peers_confirmed_eviction"):
		return false
	for x in range(-104, 17, 24):
		if not await _stream_travel_stop(Vector3(x, 0, 15.5 if me == HOST else 18.5)):
			return false
	if not await _wait("original camp and pork visuals rematerialize on reloaded native support", func():
		for id: int in rows:
			var visual: Node3D = survival._visuals.get(id)
			if not is_instance_valid(visual) or not visual.is_inside_tree() or not terrain.area_ready(rows[id].pos, 0.5) \
					or not visual.global_position.is_equal_approx(rows[id].pos):
				return false
		return true, LONG_MS):
		return false
	return _require(survival._camp == camp and survival._drops.get(pork_id) == pork, "same camp and drop rows return with native support") \
		and await _barrier("camp_both_peers_returned")


func _stream_travel_stop(at: Vector3) -> bool:
	# Advance by less than the viewer radius; each staging point has native
	# collision before moving the local body. Never alter viewer state directly.
	at.y = _expected_floor(1, at)
	if not await _wait("next travel stop native support at %s" % at, func(): return lab._supported(1, at, 2.0)):
		return false
	return await _stage_on_surface(at)


func _craft(actor: int, action: StringName, item: StringName) -> bool:
	var before := _count(actor, item)
	return await _action(actor, action, func(): return _count(actor, item) == before + 1, "crafted " + item)


func _action(actor: int, action: StringName, accepted: Callable, label: String) -> bool:
	if me == actor:
		print(_prefix(), "action: ", action, " (", label, ")")
		var deadline := Time.get_ticks_msec() + STEP_MS
		while not accepted.call() and Time.get_ticks_msec() < deadline:
			survival.request_action(action)
			var retry := Time.get_ticks_msec() + int(survival.ACTION_INTERVAL_MS) + 25
			while not accepted.call() and Time.get_ticks_msec() < retry:
				await _frame()
		if not _require(accepted.call(), label + " via gameplay request_action; feedback=" + String(survival._feedback.get(me, ""))):
			return false
	return await _barrier(label.replace(" ", "_") + "_%d" % actor)


func _pickup(actor: int, kind: StringName, near: Vector3, tag: String, stack_count: int = 0) -> bool:
	if not await _barrier(tag + "_drop_seen"):
		return false
	var id := _drop_id(kind, near, stack_count)
	if not _require(id != 0, tag + " replicated pickup stack exists"):
		return false
	var entry: Dictionary = survival._drops[id].duplicate()
	var before := _count(actor, kind)
	if not await _barrier(tag + "_quantity_seen"):
		return false
	if not await _synced_stage(actor, entry.pos, tag + "_pickup"):
		return false
	if not await _action(actor, &"pickup", func(): return _count(actor, kind) == before + int(entry.count), tag + " picked " + kind):
		return false
	return await _wait(tag + " pickup removes stack and updates connected inventory", func():
		return not survival._drops.has(id) and ((me == guest and actor == HOST) or _count(actor, kind) == before + int(entry.count)))


func _dig_to_rock(actor: int, tag: String) -> bool:
	# Pick a free, non-scripted column from the terrain-owned seeded layout. Integer
	# x/z aligns the player's capsule with the center of the SDF sample column.
	shaft = _choose_shaft()
	if not _require(shaft.is_finite(), "seeded terrain has a clear shaft point"):
		return false
	print(_prefix(), "chosen free shaft x/z: ", shaft)
	if not await _barrier(tag + "_shaft_%d_%d" % [int(shaft.x), int(shaft.z)]):
		return false
	if not await _synced_stage(actor, shaft, tag + "_top_of_shaft"):
		return false
	if me == actor:
		for pass_index in 24:
			# Mesh replacement can briefly leave no collider. For soil we must
			# see the new solid floor, not infer a breach from that gap.
			if not await _wait("soil collider rebuilt", func(): return not _shaft_floor().is_empty()):
				return false
			var hit := _shaft_floor()
			if not _require(not hit.is_empty(), "soil excavation does not breach foundation"):
				return false
			var hit_y: float = hit.position.y
			if hit_y <= _rock_face_top():
				break
			if not await _cut(hit, Terrain.Tool.HAND, "soil pass %d" % pass_index):
				return false
	# During the second excavation the guest is already below and intentionally
	# has no upper viewer. The actor still has to observe the real intact floor.
	if not streaming or me == actor or actor == guest:
		if not await _wait("resident collider exposes intact rock at the shaft floor", _rock_exposed, LONG_MS):
			return false
	if not await _barrier(tag + "_rock_exposed"):
		return false
	if actor == HOST:
		return _require(_on_layers(1, 2), "guest stays below during host excavation")
	var original_revision := _revision()
	var before := _sdf(1, Vector3i(int(shaft.x), -21, int(shaft.z)))
	if not _require(before < 0.0 and not survival.has_tool(guest, Terrain.Tool.PICK), "real intact negative SDF rock, guest owns no pick"):
		return false
	if not await _barrier("lock_observers_ready"):
		return false
	if me == guest:
		var hit := _shaft_floor()
		if not await _await_reach(hit.position):
			return false
		lab.try_surface_edit(hit.position, hit.normal, Terrain.Tool.HAND)
		lab.try_surface_edit(hit.position, hit.normal, Terrain.Tool.PICK)
		var until := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < until:
			await _frame()
	if not await _barrier("locked_requests_sent"):
		return false
	return _require(_sdf(1, Vector3i(int(shaft.x), -21, int(shaft.z))) == before and _rock_exposed() \
		and _revision() >= original_revision, "hand and unowned pick fail to remove the solid rock witness")


func _break_through(actor: int, tag: String) -> bool:
	if not await _barrier(tag + "_crafts_complete_before_breach"):
		return false
	if not _require(survival.has_tool(me, Terrain.Tool.PICK) and (me != HOST or survival.has_tool(guest, Terrain.Tool.PICK)), "both peers own their crafted pick"):
		return false
	if actor == guest and me == HOST and not await _stage_on_surface(Vector3(16, 0, 15.5)):
		return false
	var rock_floor := _shaft_floor()
	if not streaming or me == actor or actor == guest:
		if not _require(not rock_floor.is_empty(), tag + " physical rock floor present before breach"):
			return false
	# Only the actor (and its authority, if different) needs the rock ray.
	if not await _synced_stage(actor, rock_floor.get("position", Vector3.INF), tag + "_bottom_of_shaft"):
		return false
	if streaming and (me == actor or me == HOST):
		if not await _wait(tag + " lower native collision is ready before pick breach", func(): return lab.landing_ready(shaft), LONG_MS):
			return false
	if me == actor:
		fall_trace.clear()
		shaft_open_observed = false
		trace_fall = true
		for pass_index in 7:
			var hit := _shaft_floor()
			if hit.is_empty():
				break
			if not await _cut(hit, Terrain.Tool.PICK, tag + " crafted pick breach pass %d" % pass_index):
				return false
			if not streaming and actor == HOST and pass_index == 0 and not await _widen_foundation():
				return false
	var host_layer := 1 if actor == guest else 2
	if not await _wait(tag + " opens upper shaft and physically lands below (host layer %d)" % host_layer, func():
		var opening := false
		if streaming:
			# The actor checks before its upper data is unloaded; a host still
			# above can also validate the first shaft directly after the fall.
			opening = shaft_open_observed if me == actor else (actor == HOST or _stream_shaft_open())
		else:
			opening = _shaft_floor().is_empty() and _sdf(1, _shaft_witness(shaft)) > 0.0
		return opening and _on_layers(host_layer, 2) and _body().is_on_floor() \
			and lab.combat_grounded(HOST) and lab.combat_grounded(guest) \
			and _near_layer_floor(guest, 2) and _near_layer_floor(HOST, host_layer), LONG_MS):
		return false
	if me == actor:
		trace_fall = false
		if not _require(_continuous_fall(-35.0, -56.0), tag + " moved continuously, airborne across two mid-gap heights, before physically landing"):
			return false
	return await _barrier(tag + "_physical_descent_verified")


func _widen_foundation() -> bool:
	# A clear center ray is not enough for a capsule: cut the edges of the
	# deep socket with the crafted pick before its final floor disappears.
	for offset: Vector3 in [Vector3(0.85, 0, -0.85), Vector3(-0.85, 0, 0.85), Vector3(0.85, 0, 0.85), Vector3(-0.85, 0, -0.85)]:
		if _shaft_floor().is_empty():
			break
		var at := shaft + offset
		var hit := _ray(at + Vector3.DOWN * 16.0, at + Vector3.DOWN * 26.0)
		if hit.is_empty() or hit.position.y > ForestLayout.ROCK_FACE_TOP or hit.normal.y < 0.25:
			continue
		if not await _await_reach(hit.position):
			return false
		var previous_revision := _revision()
		lab.try_surface_edit(hit.position, hit.normal, Terrain.Tool.PICK)
		if not await _wait("host widens foundation rim at %s" % hit.position, func(): return _revision() > previous_revision):
			return false
	return true


func _wipe() -> bool:
	# Once both descend, the guest can legitimately forget the upper inbox.
	var edited := _revision() > 0 or (streaming and me != HOST and _marked("guest_physical_descent_verified_guest"))
	if not _require(not survival._camp.is_empty() and edited and not _inventory(me).is_empty(), "reset has actual camp, terrain edits and inventory to clear"):
		return false
	if not await _barrier("before_wipe"):
		return false
	if me == HOST:
		# Same authoritative player damage entry as enemy hits; no foe damage or loot is injected.
		combat.damage_player(HOST, 10000.0)
	if not await _wait("solo down does not wipe the party after both reach the lower forest", func():
		return combat.downed[HOST] and not combat.downed[guest] and _on_layers(2, 2) and combat.round_id == epoch):
		return false
	if not await _barrier("solo_down_verified"):
		return false
	if me == HOST:
		combat.damage_player(guest, 10000.0)
	if not await _wait("all down triggers real reset, room hatch closes and forest rebuilds", func():
		return combat.round_id > epoch and _link_intact() and _on_layers(0, 0) and _hatch_closed() \
			and lab._layer_ready(1) and lab._layer_ready(2) and _body().is_on_floor() \
			and (not streaming or (_shaft_restored(first_shaft) and _shaft_restored(shaft))), LONG_MS):
		return false
	return _require(_inventory(HOST).is_empty() and _inventory(guest).is_empty() and survival._drops.is_empty() \
		and survival._camp.is_empty() and survival._visuals.is_empty() and not survival._active \
		and _seed_matches() and _revisions_zero() and _world_signature() == baseline \
		and _shaft_restored(first_shaft) and _shaft_restored(shaft) \
		and (not streaming or (lab._fungi[1].sparse_state().is_empty() and lab._fungi[2].sparse_state().is_empty())) \
		and combat.field.snapshot().is_empty() and not _boss().get("alive", false) \
		and combat.health_limit(HOST) == combat.max_health and combat.stamina_limit(HOST) == combat.max_stamina,
		"wipe restores original seed/world and room with no loot, items, camp, foes, or food buff")


func _cut(hit: Dictionary, tool: int, label: String) -> bool:
	if not await _await_reach(hit.position):
		return false
	var old_y: float = hit.position.y
	var old_revision := _revision()
	lab.try_surface_edit(hit.position, hit.normal, tool)
	return await _wait(label + " changes replicated ray floor/terrain revision", func():
		var current := _shaft_floor()
		if streaming:
			return _revision() > old_revision and (_stream_shaft_open() if current.is_empty() else current.position.y < old_y - 0.15)
		return _revision() > old_revision and (current.is_empty() or current.position.y < old_y - 0.15))


func _choose_shaft() -> Vector3:
	if streaming:
		return _choose_stream_shaft()
	var layout: Variant = lab._forest(1)._layout
	var lower: Variant = lab._forest(2)._layout
	var starts := [Vector3(14, 0, 13), Vector3(18, 0, 13), Vector3(13, 0, 17), Vector3(18, 0, 18), Vector3(15, 0, 19)]
	for offset in starts.size():
		var point: Vector3 = starts[(posmod(start_seed, starts.size()) + offset) % starts.size()]
		if first_shaft.is_finite() and point.distance_to(first_shaft) < 4.0:
			continue
		var safe := true
		for tree: Dictionary in layout.trees + lower.trees:
			if Vector2(point.x, point.z).distance_to(Vector2(tree.foot.x, tree.foot.z)) < 3.0:
				safe = false
		for y in range(1, -24, -1):
			var p := Vector3(point.x, y, point.z)
			if layout.ore_at(p, 1.7) or layout.bedrock_at(p):
				safe = false
		if safe and absf(lower.height_at(point.x, point.z)) < 1.0:
			return point
	return Vector3.INF


func _choose_stream_shaft() -> Vector3:
	# Use seeded specs to leave clearance for both the shaft and its landing;
	# the staging and cutting checks separately require actual native geometry.
	var starts := [Vector2i(12, 14), Vector2i(19, 13), Vector2i(12, 19), Vector2i(20, 19), Vector2i(16, 23)]
	for index in starts.size():
		var site: Vector2i = starts[(posmod(start_seed, starts.size()) + index) % starts.size()]
		var at := Vector3(site.x, _expected_floor(1, Vector3(site.x, 0, site.y)), site.y)
		if first_shaft.is_finite() and at.distance_to(first_shaft) < 4.0:
			continue
		var clear := true
		for depth in [1, 2]:
			for spec: Dictionary in lab._fungi[depth].column_specs(Vector2i.ZERO):
				if Vector2(spec.foot.x, spec.foot.z).distance_to(Vector2(site)) < 3.0:
					clear = false
		if clear:
			return at
	return Vector3.INF


func _expected_floor(layer: int, point: Vector3) -> float:
	var origin: Vector3 = lab.stage_origin(layer)
	if streaming:
		return origin.y + lab._stream(layer).height_at(point.x - origin.x, point.z - origin.z)
	return origin.y


func _near_layer_floor(id: int, layer: int) -> bool:
	var at: Vector3 = lab._pose[id]
	return absf(at.y - _expected_floor(layer, at)) < 1.8


func _seed_matches() -> bool:
	if lab.world_seed != start_seed:
		return false
	if not streaming:
		return lab._forest(1).world_seed == start_seed and lab._forest(2).world_seed == start_seed
	for layer in [1, 2]:
		var terrain: StreamTerrain = lab._stream(layer)
		if terrain == null or terrain.generator._relief.seed != ((start_seed ^ (layer * 104729)) & 0x7fffffff) \
				or lab._fungi[layer]._seed != start_seed:
			return false
	return true


func _world_signature() -> String:
	var rows: Array = []
	if streaming:
		# Only the hatch vicinity of the upper slab is resident in the room.
		# Include both seed-derived generators and upper native voxel witnesses.
		var plate: Vector3 = lab.shell.to_global(Shell.PLATE_CENTER)
		for layer in [1, 2]:
			var terrain: StreamTerrain = lab._stream(layer)
			var fungi: Fungi = lab._fungi[layer]
			rows.append([terrain.global_position, fungi.column_specs(Vector2i.ZERO),
				terrain.height_at(plate.x, plate.z), terrain.height_at(plate.x - 17.0, plate.z + 38.0)])
		for y in [1, 0, -1]:
			rows.append(lab._stream(1).density_at(Vector3(roundf(plate.x), y, roundf(plate.z))))
		return var_to_str(rows).sha256_text()
	for layer in [1, 2]:
		var forest: Variant = lab._forest(layer)
		var trees: Array = []
		for tree: Variant in forest._trees:
			trees.append([tree.position, tree.hp])
		var samples: Array = []
		for x in range(4, 30, 5):
			for z in range(4, 30, 5):
				for y in [1, 0, -1, -19, -21, -24]:
					samples.append(_sdf(layer, Vector3i(x, y, z)))
		rows.append([forest.world_seed, forest.position, trees, forest._layout.ore, samples])
	return var_to_str(rows).sha256_text()


func _sdf(layer: int, at: Vector3i) -> float:
	if streaming:
		return lab._stream(layer).density_at(Vector3(at) + lab.stage_origin(layer))
	var tool: VoxelTool = lab._forest(layer).get_voxel_tool()
	tool.channel = VoxelBuffer.CHANNEL_SDF
	return tool.get_voxel_f(at)


func _synced_stage(actor: int, at: Vector3, tag: String) -> bool:
	# A guest's reliable action may overtake its latest unreliable pose. Require
	# the host to witness the staged grounded pose before the action can begin.
	if me == actor and not await _stage_on_surface(at):
		return false
	if me == HOST:
		var hit := _floor(at)
		if not _require(not hit.is_empty(), tag + " host has the same native floor"):
			return false
		if not await _wait(tag + " authority sees staged grounded actor", func():
			return lab.combat_grounded(actor) and lab._pose[actor].distance_to(hit.position) < 0.3):
			return false
	return await _barrier(tag + "_stage_seen")


func _stage_on_surface(at: Vector3) -> bool:
	var hit := _floor(at)
	if not _require(not hit.is_empty(), "staging floor ray at %s" % at):
		return false
	var feet: Vector3 = hit.position
	_stage(feet + Vector3.UP * 0.08)
	return await _wait("staged grounded body/replicated pose near %s" % feet, func():
		return _body().is_on_floor() and lab._pose[me].distance_to(feet) < 0.3)


func _await_reach(point: Vector3) -> bool:
	return await _wait("staged physical body within edit reach of %s" % point, func():
		return lab.combat_can_act(me) and (lab._pose[me] + Vector3.UP).distance_to(point) < _body().reach - 0.15)


func _rock_face_top() -> float:
	# The protected sample is at ROCK_TOP; Transvoxel interpolates
	# its face against the first editable sample one unit above it.
	return StreamTerrain.ROCK_TOP + 1.0 if streaming else ForestLayout.ROCK_FACE_TOP


func _rock_exposed() -> bool:
	var hit := _shaft_floor()
	if hit.is_empty():
		return false
	if streaming:
		return hit.position.y <= _rock_face_top() and _sdf(1, _shaft_witness(shaft)) < 0.0
	return lab._forest(1).describe_surface(hit.position, hit.normal) == &"rock"


func _shaft_witness(at: Vector3) -> Vector3i:
	return Vector3i(int(at.x), -21, int(at.z))


func _shaft_restored(at: Vector3) -> bool:
	var hit := _ray(at + Vector3.UP * 4.0, at + Vector3.DOWN * 27.0)
	return not hit.is_empty() and absf(float(hit.position.y)) < 1.8 and _sdf(1, _shaft_witness(at)) < 0.0


func _shaft_floor() -> Dictionary:
	if streaming:
		return lab._stream_floor_hit(1, shaft + Vector3.UP * 7.0, shaft + Vector3.DOWN * 27.0)
	return _ray(shaft + Vector3.UP * 4.0, shaft + Vector3.DOWN * 27.0)


func _stream_shaft_open() -> bool:
	var density: float = lab._stream(1).density_at(Vector3(_shaft_witness(shaft)))
	return is_finite(density) and density > 0.0 and _shaft_floor().is_empty()


func _floor(at: Vector3) -> Dictionary:
	return _ray(at + Vector3.UP * 0.8, at + Vector3.DOWN * 3.2)


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return lab.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))


func _continuous_fall(high: float, low: float) -> bool:
	if fall_trace.size() < 6 or not _body().is_on_floor():
		return false
	var airborne_high := false
	var airborne_low := false
	var previous := fall_trace[0].x
	for sample in fall_trace:
		if absf(previous - sample.x) > 2.0:
			return false
		previous = sample.x
		if sample.z == 0.0 and sample.y < -1.0:
			if absf(sample.x - high) < 1.0:
				airborne_high = true
			if absf(sample.x - low) < 1.0:
				airborne_low = true
	return airborne_high and airborne_low


func _body() -> Player:
	return lab.players[me]


func _stage(feet: Vector3) -> void:
	assert(not trace_fall, "no reposition during the observed continuous fall")
	_body().global_position = feet
	_body().velocity = Vector3.ZERO
	_body().reset_physics_interpolation()


func _enemy(id: int) -> Dictionary:
	for row: Dictionary in combat.field.snapshot():
		if int(row.id) == id:
			return row
	return {}


func _boss() -> Dictionary:
	return combat.boss.snapshot()


func _foe_hp(id: int) -> float:
	return float((_boss() if id == 0 else _enemy(id)).get("hp", 0.0))


func _inventory(id: int) -> Dictionary:
	return survival._inventories.get(id, {})


func _count(id: int, kind: StringName) -> int:
	return int(_inventory(id).get(kind, 0))


func _drop_id(kind: StringName, near: Vector3 = Vector3.INF, count: int = 0) -> int:
	var closest := INF
	var best := 0
	for id: int in survival._drops:
		var row: Dictionary = survival._drops[id]
		if row.kind != kind or row.layer != 1 or (count > 0 and int(row.count) != count):
			continue
		var distance: float = near.distance_to(row.pos) if near.is_finite() else 0.0
		if distance < closest and (not near.is_finite() or distance < 4.0):
			closest = distance
			best = id
	return best


func _station(kind: StringName) -> bool:
	for row: Dictionary in survival._camp.values():
		if row.kind == kind and row.layer == 1:
			return true
	return false


func _link_intact() -> bool:
	var peers: PackedInt32Array = lab.multiplayer.get_peers()
	return lab.multiplayer.multiplayer_peer == peer and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
		and lab.multiplayer.get_unique_id() == me and guest != HOST and peers.size() == 1 \
		and peers[0] == (guest if me == HOST else HOST) and lab.players.size() == 2 \
		and lab.players.has(HOST) and lab.players.has(guest)


func _hatch_closed() -> bool:
	return not lab.shell._plate_collision.disabled and lab.shell._deck.is_visible_in_tree() \
		and lab.shell._deck.position.is_equal_approx(Vector3.ZERO) and lab.shell._deck.rotation.is_equal_approx(Vector3.ZERO)


func _on_layers(host_layer: int, guest_layer: int) -> bool:
	if guest == 0:
		return host_layer == 0 and guest_layer == 0 and lab.assignment.size() == 2 and lab.assignment.values().count(0) == 2
	return lab.assignment.size() == 2 and lab.assignment.get(HOST) == host_layer and lab.assignment.get(guest) == guest_layer


func _revision() -> int:
	if streaming and me != HOST:
		var applied := 0
		for revision_value: int in lab._inboxes[0]._applied.values():
			applied += revision_value
		return applied
	return int(lab.revision.get(1, 0))


func _revisions_zero() -> bool:
	return _revision() == 0 and int(lab.revision.get(2, 0)) == 0


func _mark(name: String) -> bool:
	var marker := FileAccess.open(sync_dir.path_join(name), FileAccess.WRITE)
	if not _require(marker != null, "write barrier " + name):
		return false
	marker.close()
	return true


func _marked(name: String) -> bool:
	return FileAccess.file_exists(sync_dir.path_join(name))


func _barrier(name: String, check_link: bool = true) -> bool:
	return _mark(name + "_" + role) and await _wait("both peers checked " + name, func():
		return _marked(name + "_host") and _marked(name + "_guest"), LONG_MS, check_link)


func _wait(label: String, predicate: Callable, budget_ms: int = STEP_MS, check_link: bool = true) -> bool:
	print(_prefix(), "wait: ", label)
	var deadline := Time.get_ticks_msec() + budget_ms
	while not failed:
		if check_link and peer != null and not _link_intact():
			return _require(false, "ENet connection lost while waiting for " + label)
		if predicate.call():
			print(_prefix(), "ok: ", label)
			return true
		if Time.get_ticks_msec() >= deadline:
			break
		await _frame()
	return _require(false, "timeout: " + label)


func _frame() -> void:
	await get_tree().process_frame
	# Native voxel workers and the second process need wall time, independently
	# of the simulation clock accelerated by --fixed-fps.
	if Engine.get_process_frames() % 4 == 0:
		OS.delay_msec(2)


func _require(ok: bool, label: String) -> bool:
	if not ok and not failed:
		failed = true
		push_error(_prefix() + "FAIL: " + label)
		if is_instance_valid(lab):
			printerr(_prefix(), "ids=", lab.players.keys(), " assignment=", lab.assignment, " poses=", lab._pose,
				" revisions=", lab.revision, " round=", combat.round_id if is_instance_valid(combat) else -1)
		if is_instance_valid(combat):
			printerr(_prefix(), "HP=", combat.health, " stamina=", combat.stamina, " downed=", combat.downed)
		if is_instance_valid(survival):
			printerr(_prefix(), "inventories=", survival._inventories, " drops=", survival._drops, " camp=", survival._camp)
		get_tree().quit(1)
	return ok and not failed


func _prefix() -> String:
	return "[Prototype ENet %s] " % role
