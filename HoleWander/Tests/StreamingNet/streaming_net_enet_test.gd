extends Node
## Files coordinate the two processes and carry a read-only sample oracle.
## The production ENet room replicates poses, assignments and terrain patches.

const SCENE := "res://Tests/Streaming/Fixtures/streaming_coop.tscn"
const Coop := preload("res://Prefab/CoopLab/coop_lab.gd")
const Shell := preload("res://Prefab/CoopLab/coop_shell.gd")
const Player := preload("res://Prefab/VoxelLab/lab_player.gd")
const Terrain := preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const HOST := 1
const HOST_SITE := Vector3(-110, 0, 23)
const GUEST_SITE := Vector3(110, 0, 23)
const RETURN_SITE := HOST_SITE + Vector3(0, 0, 3)
const EDIT_SITE := HOST_SITE + Vector3(3, 0, 0)
const SHAFT := Vector3(-98, 0, 22)
const STEP_MS := 12000
const LANDING_TOLERANCE := 0.7
const FUNGUS_COLUMN := Vector2i(-4, 1)
const FULL_TREE_HP := 4
const WOOD_PER_TREE := 3

var lab: Coop
var upper: Terrain
var role := ""
var sync_dir := ""
var me := 0
var guest := 0
var _last_changes: Dictionary = {}


func _ready() -> void:
	print("[StreamingNet ENet] START ", OS.get_cmdline_user_args())
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _require(args.size() == 3 or (args.size() == 4 and args[3] == "fungus"),
			"expected -- <host|guest> <UDP port> <fresh barrier directory> [fungus]"):
		return
	role = args[0]
	sync_dir = args[2]
	var port := args[1].to_int()
	if not _require(role in ["host", "guest"] and args[1].is_valid_int() and port > 0 and port <= 65535
			and DirAccess.dir_exists_absolute(sync_dir), "valid role, UDP port and existing barrier directory"):
		return
	if not _require(ResourceLoader.exists(SCENE, "PackedScene"), "missing production scene " + SCENE):
		return
	var packed := load(SCENE) as PackedScene
	if not _require(packed != null, "production scene loads"):
		return
	var instance := packed.instantiate()
	lab = instance as Coop
	if not _require(lab != null and lab.has_method("_stream") and lab.has_method("try_stream_edit"), "production streaming CoopLab adapter"):
		if instance != null:
			instance.free()
		return
	add_child(lab)
	if not _require(lab.stage_origin(0) == Vector3(16, 30, 20) and lab.stage_origin(1) == Vector3.ZERO
			and lab.stage_origin(2) == Vector3(0, -72, 0), "room and two layers use expected world coordinates"):
		return
	if not await _enter_and_drop(port) or not await _separate():
		return
	if role == "host":
		if not await _host_edit():
			return
	else:
		if not await _guest_return():
			return
	if args.size() == 4 and not await _streamed_fungus():
		return
	if not await _second_layer_drop():
		return
	if not _mark("verified_" + role):
		return
	if not await _wait("both processes verified", func(): return _marked("verified_host") and _marked("verified_guest")):
		return
	print(_prefix(), "PASS")
	get_tree().quit(0)


func _enter_and_drop(port: int) -> bool:
	if role == "host":
		lab.host_room(port)
		if not _require(lab.multiplayer.multiplayer_peer is ENetMultiplayerPeer and lab.multiplayer.is_server()
				and lab.assignment.get(HOST) == 0, "host created a real ENet room") or not _mark("listening"):
			return false
	else:
		if not await _wait("host listening", func(): return _marked("listening")):
			return false
		lab.join_room("127.0.0.1", port)
	if not await _wait("real ENet roster, both players in lobby", func():
		var peer := lab.multiplayer.multiplayer_peer as ENetMultiplayerPeer
		return peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
			and lab.multiplayer.get_peers().size() == 1 and lab.players.size() == 2 \
			and lab.assignment.size() == 2 and lab.assignment.values().count(0) == 2):
		return false
	me = lab.multiplayer.get_unique_id()
	guest = lab.multiplayer.get_peers()[0] if role == "host" else me
	if not _require(guest != HOST and lab.players.has(HOST) and lab.players.has(guest)
			and lab.multiplayer.get_peers()[0] == (guest if role == "host" else HOST), "roster matches actual ENet peer IDs"):
		return false
	upper = lab.call("_stream", 1) as Terrain
	var lower := lab.call("_stream", 2) as Terrain
	if not _require(upper != null and lower != null and upper.global_position == lab.stage_origin(1)
			and lower.global_position == lab.stage_origin(2), "production native upper and lower terrains exist"):
		return false
	var plate := lab.stage_origin(0) + Shell.PLATE_CENTER
	var column := plate + Vector3(-1 if role == "host" else 1, 0, 0)
	var body := _body()
	var camera := body.camera
	var collider := lab.shell.get_node("Lobby/Plate/Collision") as CollisionShape3D
	if not _require(not collider.disabled and not lab._started, "hatch begins closed"):
		return false
	if role == "host":
		_relocate(column + Vector3.UP * 0.12)
		if not await _wait("only host standing on closed hatch", func():
			return (body.is_on_floor() and lab._stands_on_plate(lab._pose[HOST])
				and not lab._stands_on_plate(lab._pose[guest]) and not collider.disabled and not lab._started)):
			return false
		if not _mark("host_on_plate"):
			return false
	else:
		if not await _wait("host on hatch before guest steps on", func(): return _marked("host_on_plate")):
			return false
		_relocate(column + Vector3.UP * 0.12)
	var crossed_airborne := false
	var floor_y := upper.height_at(column.x, column.z)
	print(_prefix(), "follow physical hatch drop")
	var deadline := Time.get_ticks_msec() + STEP_MS
	while Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		var p := body.global_position
		if not _require(lab.players.get(me) == body and body.camera == camera and camera.is_current(), "body and active camera retained during hatch drop"):
			return false
		if not _require(_xz_distance(p, column) < 0.15, "hatch drop remains in the original column: %s" % p):
			return false
		if p.y < plate.y - 8.0 and p.y > floor_y + 8.0 and not body.is_on_floor():
			crossed_airborne = true
		if lab._started and collider.disabled and lab.assignment.get(me) == 1 and body.is_on_floor() \
				and absf(p.y - floor_y) < LANDING_TOLERANCE:
			if not _require(crossed_airborne and upper.area_ready(p, 3.0), "hatch opened; airborne passage precedes landing on resident upper terrain"):
				return false
			return _mark("hatch_" + role) and await _wait("both upper assignments after hatch landing", func():
				return _marked("hatch_host") and _marked("hatch_guest") and _both_upper())
		OS.delay_msec(1)
	return _require(false, "timeout: physical hatch drop to upper surface (feet=%s; collider disabled=%s)" % [body.global_position, collider.disabled])


func _separate() -> bool:
	# Both peers visit the same column first. On the guest this proves the
	# witness is actually unloaded during separation, rather than never loaded.
	if not await _stage_site(HOST_SITE if role == "host" else RETURN_SITE):
		return false
	if not await _wait("original edit location present before separation", func():
		return upper.area_ready(_surface(EDIT_SITE), 5.0) and is_finite(upper.density_at(_surface(EDIT_SITE)))):
		return false
	if not _mark("visited_" + role):
		return false
	if not await _wait("both peers visited the original column", func(): return _marked("visited_host") and _marked("visited_guest")):
		return false
	if role == "guest" and not await _stage_site(GUEST_SITE):
		return false
	if not await _wait("both upper world-space poses replicated at X=-110/+110", _separated_poses):
		return false
	if role == "host":
		return await _wait("host native terrain has both players' surface blocks", func():
			return _separated_poses() and _has_sample_block(_surface(HOST_SITE)) and _has_sample_block(_surface(GUEST_SITE)))
	if not await _wait("guest has local surface block but unloaded host and edit blocks", _guest_isolated):
		return false
	return _mark("guest_isolated")


func _host_edit() -> bool:
	if not await _wait("guest confirmed its native host block was unloaded", func(): return _marked("guest_isolated")):
		return false
	if not _require(_separated_poses() and _has_sample_block(_surface(HOST_SITE)) and _has_sample_block(_surface(GUEST_SITE)),
			"separation and both host-side blocks persist before committing edit"):
		return false
	await get_tree().physics_frame
	var hit := _surface_ray(EDIT_SITE)
	if not _require(not hit.is_empty(), "native collider gives in-reach edit hit"):
		return false
	var point: Vector3 = hit.position
	var normal: Vector3 = hit.normal
	var witness := point.floor()
	var before := upper.density_at(witness)
	if not _require(normal.y > 0.5 and is_finite(before) and upper.area_ready(point, 5.0), "valid upward hit and pre-edit density"):
		return false
	upper.blocks_edited.connect(_record_edit, CONNECT_ONE_SHOT)
	lab.call("try_stream_edit", point, normal, true)
	if not await _wait("host adapter commits exact terrain samples", func(): return not _last_changes.is_empty()):
		return false
	if not _require(_separated_poses() and upper.density_at(witness) > before and _matches_samples(_last_changes),
			"host native data matches the committed patch and the solid witness was excavated"):
		return false
	var file := FileAccess.open(sync_dir.path_join("expected_samples.var"), FileAccess.WRITE)
	if not _require(file != null, "create host sample oracle"):
		return false
	file.store_var(_last_changes)
	file.close()
	return _mark("host_committed")


func _guest_return() -> bool:
	if not await _wait("host commits while the guest is out of interest", func(): return _marked("host_committed")):
		return false
	var file := FileAccess.open(sync_dir.path_join("expected_samples.var"), FileAccess.READ)
	if not _require(file != null, "open host sample oracle"):
		return false
	var value: Variant = file.get_var()
	file.close()
	if not _require(value is Dictionary and not value.is_empty() and _guest_isolated(), "guest remains isolated after the host edit"):
		return false
	var expected: Dictionary = value
	for block: Vector3i in expected:
		if not _require(not upper.has_data_block(block), "edited block %s still absent before guest re-entry" % block):
			return false
	if not await _stage_site(RETURN_SITE):
		return false
	if not await _wait("guest reloads identical raw SDF samples over ENet", func():
		return _both_upper() and _pose_near(me, RETURN_SITE) and _matches_samples(expected)):
		return false
	var count := 0
	for samples: Dictionary in expected.values():
		count += samples.size()
	print(_prefix(), "matched ", count, " exact SDF samples across ", expected.size(), " reloaded blocks")
	return true


func _streamed_fungus() -> bool:
	var modules: Dictionary = lab.get("_fungi")
	var fungi: Node3D = modules.get(1)
	if not _require(fungi != null and _wood() == 0, "upper fungus module and empty local wood inventory"):
		return false
	var specs: Array = fungi.call("column_specs", FUNGUS_COLUMN)
	if not _require(specs.size() >= 3, "fixed seeded column has two harvests and an untouched control"):
		return false
	# The host's file is only a comparison oracle; the guest uses its own specs.
	var oracle := sync_dir.path_join("fungus_specs.var")
	if role == "host":
		var out := FileAccess.open(oracle, FileAccess.WRITE)
		if not _require(out != null, "write deterministic fungus oracle"):
			return false
		out.store_var(specs)
		out.close()
		if not _mark("fungus_specs_written"):
			return false
	else:
		if not await _wait("host writes deterministic fungus oracle", func(): return _marked("fungus_specs_written")):
			return false
		var input := FileAccess.open(oracle, FileAccess.READ)
		if not _require(input != null, "read deterministic fungus oracle"):
			return false
		var expected: Variant = input.get_var()
		input.close()
		if not _require(specs == expected, "both peers independently generated identical full fungus specs"):
			return false
	for i: int in 2:
		var collector := "guest" if i == 0 else "host"
		if not await _harvest_fungus(fungi, specs[i], collector, i):
			return false
	var control_id: Vector3i = specs[2].id
	var control: Vector3 = upper.to_global(specs[2].foot)
	if not await _wait("untouched control tree resident before eviction", func(): return _tree(fungi, control_id) != null):
		return false
	if not await _fungus_barrier("before_eviction") or not await _stage_site(GUEST_SITE):
		return false
	if not await _wait("both players out of fungus interest; control tree and native block evicted", func():
		return _pose_near(HOST, GUEST_SITE) and _pose_near(guest, GUEST_SITE) \
			and _tree(fungi, control_id) == null and not _has_sample_block(control)):
		return false
	if not await _fungus_barrier("evicted"):
		return false
	for i: int in 2:
		var id: Vector3i = specs[i].id
		var foot: Vector3 = upper.to_global(specs[i].foot)
		var site := _fungus_site(foot, role)
		if not await _stage_site(site):
			return false
		if not await _wait("reloaded native ground, untouched control tree and both in-reach poses", func():
			return _has_sample_block(foot) and _tree(fungi, control_id) != null \
				and _pose_near(HOST, _fungus_site(foot, "host")) and _pose_near(guest, _fungus_site(foot, "guest"))):
			return false
		# Repeat E in reach after streaming back. Leave time for real ENet polling
		# as well as multiple simulated ecology ticks under fixed FPS.
		lab.call("try_collect_wood")
		if not await _fungus_barrier("retry_%d" % i):
			return false
		var frames := 0
		var settle_until := Time.get_ticks_msec() + 200
		while frames < 40 or Time.get_ticks_msec() < settle_until:
			await get_tree().physics_frame
			if not _require(_tree(fungi, id) == null and _drop(fungi, id) == null and _wood() == WOOD_PER_TREE
					and _host_tree_state(id, 0, 0, FULL_TREE_HP + 1),
					"reloaded fungus %s remains exhausted; repeat E does not duplicate wood" % id):
				return false
			frames += 1
			OS.delay_msec(1)
		if not await _fungus_barrier("settled_%d" % i):
			return false
	print(_prefix(), "FUNGUS PASS: both players harvested and collected; both tombstones survived eviction")
	return true


func _harvest_fungus(fungi: Node3D, spec: Dictionary, collector: String, index: int) -> bool:
	var id: Vector3i = spec.id
	var foot := upper.to_global(spec.foot)
	var site := _fungus_site(foot, role)
	var phase := "tree_%d_" % index
	if not await _stage_site(site):
		return false
	if not await _wait("both poses in reach of deterministic tree %s" % id, func():
		var tree := _tree(fungi, id)
		return _both_upper() and _pose_near(HOST, _fungus_site(foot, "host")) \
			and _pose_near(guest, _fungus_site(foot, "guest")) and tree != null \
			and tree.get_meta(&"stream_tree", null) == id and int(tree.get("hp")) == FULL_TREE_HP \
			and _xz_distance(tree.global_position, foot) < 0.01 and absf(tree.global_position.y - foot.y) < 0.75):
		return false
	if not await _fungus_barrier(phase + "standing"):
		return false
	for revision: int in range(1, FULL_TREE_HP + 1):
		var hitter := ("host" if collector == "guest" else "guest") if revision % 2 == 1 else collector
		if role == hitter:
			await get_tree().physics_frame
			var hit := _fungus_stem_hit(_tree(fungi, id))
			if not _require(not hit.is_empty(), "%s real in-reach camera ray hits stem %s at strike %d" % [role, id, revision]):
				return false
			lab.call("try_stream_edit", hit.position, hit.normal, false)
		var hp := FULL_TREE_HP - revision
		if not await _wait("%s strike %d replicated for tree %s (HP %d)" % [hitter, revision, id, hp], func():
			var tree := _tree(fungi, id)
			return _host_tree_state(id, hp, WOOD_PER_TREE if hp == 0 else 0, revision) \
				and ((tree == null and _drop(fungi, id) != null) if hp == 0 \
					else (tree != null and int(tree.get("hp")) == hp and _drop(fungi, id) == null))):
			return false
		if not await _fungus_barrier(phase + "strike_%d" % revision):
			return false
	var before := _wood()
	if role == collector:
		lab.call("try_collect_wood")
	var expected := before + (WOOD_PER_TREE if role == collector else 0)
	if not await _wait("%s collects wood from tree %s; correct local total %d" % [collector, id, expected], func():
		return _drop(fungi, id) == null and _tree(fungi, id) == null and _wood() == expected \
			and _host_tree_state(id, 0, 0, FULL_TREE_HP + 1)):
		return false
	return await _fungus_barrier(phase + "collected")


func _fungus_site(foot: Vector3, who: String) -> Vector3:
	return foot + (Vector3.LEFT if who == "host" else Vector3.RIGHT) * 2.3


func _fungus_stem_hit(tree: StaticBody3D) -> Dictionary:
	if tree == null:
		return {}
	var eye := _body().camera.global_position
	var target := tree.global_position + Vector3.UP * 1.1
	_body().camera.look_at(target)
	var hit := _terrain_ray(eye, eye - _body().camera.global_basis.z * 6.5)
	if hit.get("collider") != tree:
		return {}
	var shape := tree.shape_owner_get_owner(tree.shape_find_owner(hit.shape)) as CollisionShape3D
	return hit if shape != null and shape.shape is CylinderShape3D else {}


func _tree(fungi: Node3D, id: Vector3i) -> StaticBody3D:
	return fungi.call("resident_tree", id) as StaticBody3D


func _drop(fungi: Node3D, id: Vector3i) -> Node3D:
	return fungi.call("resident_drop", id) as Node3D


func _wood() -> int:
	return int(lab.get("_local_wood"))


func _host_tree_state(id: Vector3i, hp: int, drop: int, revision: int) -> bool:
	if role != "host":
		return true
	var entry: Dictionary = lab.get("_harvest").call("state", 1, id)
	return entry.get("hp") == hp and entry.get("drop") == drop and entry.get("revision") == revision


func _fungus_barrier(phase: String) -> bool:
	var name := "fungus_" + phase + "_"
	return _mark(name + role) and await _wait("both peers: fungus " + phase, func():
		return _marked(name + "host") and _marked(name + "guest"))


func _second_layer_drop() -> bool:
	if not _mark("upper_verified_" + role) or not await _wait("upper edit regression completed on both peers", func():
		return _marked("upper_verified_host") and _marked("upper_verified_guest")):
		return false
	# Stand outside the mouth, but inside the guest fence's landing radius.
	if not await _stage_site(SHAFT + Vector3.LEFT * 7.0):
		return false
	var lower := lab.call("_stream", 2) as Terrain
	var body := _body()
	var camera := body.camera
	if not _require(_both_upper() and not bool(lab.call("landing_ready", SHAFT)), "lower landing is not ready before any shaft edit"):
		return false
	if not _mark("before_shaft_" + role) or not await _wait("both peers witnessed the cold landing", func():
		return _marked("before_shaft_host") and _marked("before_shaft_guest")):
		return false
	if role == "host":
		# Leave native support above the bottom of the rock; never construct the
		# final opening on the guest or supply it through the file barriers.
		for y: float in [1.0, -5.0, -11.0, -14.5]:
			if not _require(upper.edit_brush(SHAFT + Vector3.UP * y, 5.0, true), "prepare host shaft at y=%s" % y):
				return false
		if not _mark("shaft_prepared"):
			return false
	if not await _wait("shaft edit prewarms actual lower collider while both players remain above the depth trigger", func():
		return _marked("shaft_prepared") and _both_upper() and body.global_position.y > -12.0 \
			and bool(lab.call("landing_ready", SHAFT)), true):
		return false
	if not await _wait("native shaft replication leaves an intact deep plug", func():
		var hit := _shaft_floor_ray()
		var density := upper.density_at(SHAFT + Vector3.DOWN * 18.0)
		return is_finite(density) and density > 0.0 and hit.get("collider") == upper \
			and hit.position.y < -18.0 and hit.position.y > -21.0, true):
		return false
	var plug := _shaft_floor_ray()
	# The only relocation for this phase; from here both bodies remain under
	# production movement and gravity, including while the guest cuts the plug.
	_relocate(plug.position + Vector3.UP * 0.15)
	if not await _wait("staged on the intact plug with lower landing ready", func():
		return _both_upper() and _pose_near(me, SHAFT) and body.is_on_floor() \
			and absf(body.global_position.y - plug.position.y) < LANDING_TOLERANCE \
			and bool(lab.call("landing_ready", SHAFT)), true):
		return false
	if not _mark("on_plug_" + role) or not await _wait("both bodies on the plug before the guest's first pick", func():
		return _marked("on_plug_host") and _marked("on_plug_guest")):
		return false
	if not await _reject_pick_before_fresh_ack(lower, plug):
		return false
	var pick_again_at := 0
	var airborne := false
	var deadline := Time.get_ticks_msec() + STEP_MS
	print(_prefix(), "follow physical drop through shaft opened by guest picks")
	while Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		var point := body.global_position
		if not _require(lab.players.get(me) == body and body.camera == camera and camera.is_current() and _xz_distance(point, SHAFT) < 0.25,
				"original body and active camera remain in the shaft column: %s" % point):
			return false
		if role == "guest" and body.is_on_floor() and lab.assignment.get(me) == 1 and Engine.get_physics_frames() >= pick_again_at:
			var hit := _shaft_floor_ray()
			if not hit.is_empty() and absf(point.y - hit.position.y) < LANDING_TOLERANCE:
				lab.call("try_stream_edit", hit.position, hit.normal, true)
				pick_again_at = Engine.get_physics_frames() + 15
		if point.y < -30.0 and point.y > -60.0 and not body.is_on_floor():
			if not _require(body.velocity.y < -5.0 and bool(lab.call("landing_ready", point)), "unassisted downward flight with a ready lower landing: %s" % point):
				return false
			airborne = true
		if lab.assignment.get(me) == 2 and body.is_on_floor():
			var surface := Vector3(SHAFT.x, lower.global_position.y + lower.height_at(SHAFT.x, SHAFT.z), SHAFT.z)
			var floor_hit := _terrain_ray(surface + Vector3.UP * 5.0, surface + Vector3.DOWN * 5.0)
			if not _require(airborne and floor_hit.get("collider") == lower and lower.area_ready(surface, 3.0)
					and absf(point.y - floor_hit.position.y) < LANDING_TOLERANCE and absf(point.y - surface.y) < LANDING_TOLERANCE,
					"airborne passage precedes actual layer-2 ground contact at %s" % point):
				return false
			print(_prefix(), "landed physically on native layer 2 at ", point)
			return _mark("lower_" + role) and await _wait("both layer-2 assignments and grounded poses replicated", func():
				return _marked("lower_host") and _marked("lower_guest") and _landed_pose(HOST, surface) and _landed_pose(guest, surface))
		OS.delay_msec(1)
	return _require(false, "timeout: physical shaft drop (feet=%s, plug=%s)" % [body.global_position, _shaft_floor_ray()])


func _reject_pick_before_fresh_ack(lower: Terrain, plug: Dictionary) -> bool:
	var revision_witness := SHAFT + Vector3.BACK * 5.0
	revision_witness.y = lower.global_position.y + lower.height_at(revision_witness.x, revision_witness.z)
	if role == "guest":
		var before := lower.density_at(revision_witness)
		if not _require(is_finite(before), "guest has the unedited lower SDF witness") \
				or not await _wait("host is holding the edit queue", func(): return _marked("hold_pick")):
			return false
		lab.call("try_stream_edit", plug.position, plug.normal, true)
		if not await _wait("host rejected the queued pick, then got a fresh landing ACK", func(): return _marked("pick_rejected")):
			return false
		var after := lower.density_at(revision_witness)
		return _require(is_finite(after) and after > before, "guest lower terrain already contains the edit covered by its ACK")
	if not await _wait("host has a valid landing ACK and grounded guest pose at the plug", func():
		return _guest_acked() and _pose_near(guest, SHAFT) and lab.combat_grounded(guest) \
			and absf(lab.combat_feet(guest).y - plug.position.y) < LANDING_TOLERANCE):
		return false
	# Suspend only host room physics, not either body or ENet polling. Queue a
	# genuine RPC, then advance the lower serial before the queue can commit it.
	lab.set_physics_process(false)
	if not _mark("hold_pick") or not await _wait("guest deep pick received by the real host RPC", func():
		var requests: Array = lab.get("_edit_requests")
		return requests.size() == 1 and requests[0].id == guest and requests[0].pick \
			and (requests[0].hit as Vector3).distance_to(plug.position) < 0.1):
		return false
	if not _require(lower.edit_brush(revision_witness, 1.65, false) and not _guest_acked(), "lower edit invalidates the previous guest ACK"):
		return false
	var commits: Array[Dictionary] = []
	var record := func(changes: Dictionary): commits.append(changes)
	upper.blocks_edited.connect(record)
	lab.set_physics_process(true)
	if not await _wait("host processes queued pick with stale ACK", func(): return (lab.get("_edit_requests") as Array).is_empty(), true):
		return false
	upper.blocks_edited.disconnect(record)
	if not _require(commits.is_empty(), "host refused a valid in-reach deep pick before fresh guest ACK"):
		return false
	return await _wait("host receives fresh guest landing ACK", _guest_acked) and _mark("pick_rejected")


func _guest_acked() -> bool:
	var remote: Dictionary = lab.get("_remote_landing")
	var ack: Dictionary = remote.get(guest, {})
	var center: Vector2 = ack.get("center", Vector2.INF)
	return ack.get("serial", -1) == lab.get("_lower_serial") and center.distance_to(Vector2(SHAFT.x, SHAFT.z)) <= 8.0


func _landed_pose(id: int, surface: Vector3) -> bool:
	var point: Vector3 = lab._pose.get(id, Vector3.INF)
	return lab.assignment.get(id) == 2 and lab.combat_grounded(id) and point.distance_to(surface) < LANDING_TOLERANCE


func _shaft_floor_ray() -> Dictionary:
	return _terrain_ray(SHAFT + Vector3.DOWN * 16.0, SHAFT + Vector3.DOWN * 29.0)


func _terrain_ray(from: Vector3, to: Vector3) -> Dictionary:
	return upper.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))


func _stage_site(site: Vector3) -> bool:
	# Test-only relocation. Hold local body physics until there is ground at
	# the new site; the room, native viewers and ENet continue running normally.
	var body := _body()
	var surface := _surface(site)
	body.set_physics_process(false)
	_relocate(surface + Vector3.UP * 2.0)
	var ready := await _wait("collider available at staged site %s" % site, func():
		return _pose_near(me, site) and upper.area_ready(surface, 5.0) and not _surface_ray(site).is_empty(), true)
	body.set_physics_process(true)
	if not ready:
		return false
	return await _wait("physical ground contact at %s" % site, func():
		return body.is_on_floor() and absf(body.global_position.y - surface.y) < LANDING_TOLERANCE and _pose_near(me, site))


func _surface(site: Vector3) -> Vector3:
	return Vector3(site.x, upper.height_at(site.x, site.z) + upper.global_position.y, site.z)


func _surface_ray(site: Vector3) -> Dictionary:
	var center := _surface(site)
	var query := PhysicsRayQueryParameters3D.create(center + Vector3.UP * 8.0, center + Vector3.DOWN * 8.0, 1)
	query.exclude = [_body().get_rid()]
	return upper.get_world_3d().direct_space_state.intersect_ray(query)


func _matches_samples(changes: Dictionary) -> bool:
	var n := upper.get_data_block_size()
	var tool := upper.get_voxel_tool()
	var buffer := VoxelBuffer.new()
	buffer.create(n, n, n)
	for block: Vector3i in changes:
		if not upper.has_data_block(block):
			return false
		tool.copy(block * n, buffer, Terrain.SDF_MASK, false)
		var samples: Dictionary = changes[block]
		for address: int in samples:
			@warning_ignore("integer_division")
			var raw := buffer.get_voxel(address % n, (address / n) % n, address / (n * n), Terrain.SDF)
			if raw != samples[address]:
				return false
	return true


func _record_edit(changes: Dictionary) -> void:
	_last_changes = changes.duplicate(true)


func _has_sample_block(p: Vector3) -> bool:
	return upper.has_data_block(upper.voxel_to_data_block(Vector3i(upper.to_local(p).round())))


func _guest_isolated() -> bool:
	return _separated_poses() and _has_sample_block(_surface(GUEST_SITE)) \
		and not _has_sample_block(_surface(HOST_SITE)) and not _has_sample_block(_surface(EDIT_SITE)) \
		and is_inf(upper.density_at(_surface(EDIT_SITE)))


func _separated_poses() -> bool:
	return _both_upper() and _pose_near(HOST, HOST_SITE) and _pose_near(guest, GUEST_SITE)


func _both_upper() -> bool:
	return lab.assignment.get(HOST) == 1 and lab.assignment.get(guest) == 1


func _pose_near(id: int, site: Vector3) -> bool:
	var p: Vector3 = lab._pose.get(id, Vector3.INF)
	return p.is_finite() and _xz_distance(p, site) < 0.2


func _xz_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _body() -> Player:
	return lab.players[me]


func _relocate(p: Vector3) -> void:
	_body().global_position = p
	_body().velocity = Vector3.ZERO
	_body().reset_physics_interpolation()


func _mark(name: String) -> bool:
	var file := FileAccess.open(sync_dir.path_join(name), FileAccess.WRITE)
	if not _require(file != null, "write barrier " + name):
		return false
	file.close()
	return true


func _marked(name: String) -> bool:
	return FileAccess.file_exists(sync_dir.path_join(name))


func _wait(label: String, predicate: Callable, physics := false) -> bool:
	print(_prefix(), "wait: ", label)
	var deadline := Time.get_ticks_msec() + STEP_MS
	while Time.get_ticks_msec() < deadline:
		if physics:
			await get_tree().physics_frame
		elif Engine.get_process_frames() % 4 == 0:
			OS.delay_msec(2) # Give ENet and native workers wall time despite fixed FPS.
		if predicate.call():
			print(_prefix(), "ok: ", label)
			return true
		if physics:
			OS.delay_msec(1)
		else:
			await get_tree().process_frame
	return _require(false, "timeout: " + label)


func _require(ok: bool, label: String) -> bool:
	if not ok:
		push_error(_prefix() + "FAIL: " + label)
		if is_instance_valid(lab):
			printerr(_prefix(), "assignment=", lab.assignment, " poses=", lab._pose)
		get_tree().quit(1)
	return ok


func _prefix() -> String:
	return "[StreamingNet ENet %s] " % role
