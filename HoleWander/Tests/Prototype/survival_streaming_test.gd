extends SceneTree
## Run with --headless --fixed-fps 1000 --quit-after 250 --script
## res://Tests/Prototype/survival_streaming_test.gd res://Prefab/Prototype/Survival/survival.tscn.

const Survival := preload("res://Prefab/Prototype/Survival/survival.gd")
const DROP_POS := Vector3(3.5, 0.0, 4.5)
const CAMP_POS := Vector3(4.5, 0.0, 4.5)

class LabFixture extends Node3D:
	var players := {}
	var combat := {"round_id": 7}
	var resident := true
	var deep_ready := true
	var nearby_ready := true
	var ground_y := 0.0
	var floor_queries := 0

	func combat_running() -> bool:
		return true

	func survival_floor_ready(layer: int, pos: Vector3, depth: int) -> bool:
		return survival_area_ready(layer, pos, 0.0) and (depth < 26 or (deep_ready and (nearby_ready or pos == DROP_POS)))

	func survival_area_ready(layer: int, _pos: Vector3, _radius: float) -> bool:
		return layer == 1 and resident

	func survival_floor(_layer: int, pos: Vector3) -> Dictionary:
		floor_queries += 1
		return {"position": Vector3(pos.x, ground_y, pos.z), "normal": Vector3.UP} if is_finite(ground_y) else {}

	func survival_clear_path(_layer: int, _from: Vector3, _to: Vector3) -> bool:
		return resident

var _failures := 0

func _initialize() -> void:
	print("[survival-streaming] started")
	_run.call_deferred()

func _check(ok: bool, description: String) -> void:
	if not ok:
		_failures += 1
		push_error("[survival-streaming] " + description)

func _tick(survival: Survival, rechecks: int = 1) -> void:
	for i: int in rechecks:
		survival._physics_process(0.31)

func _run() -> void:
	var lab := LabFixture.new()
	root.add_child(lab)
	get_multiplayer().multiplayer_peer = OfflineMultiplayerPeer.new()
	var survival := Survival.new()
	lab.add_child(survival)
	survival.set_physics_process(false)
	survival.configure(lab)
	survival.begin(7)
	survival.drop_item(&"wood", 2, DROP_POS)
	var drop_id: int = survival._drops.keys()[0]
	var camp_id := survival._allocate_id()
	survival._camp[camp_id] = {"kind": &"campfire", "pos": CAMP_POS, "layer": 1}
	_tick(survival)
	_check(survival._visuals.size() == 2 and survival._nearest_drop(1, DROP_POS) == drop_id, "resident items are visible and reachable")

	# Wake up on both sides of a stream transition without a new state snapshot.
	var serial := survival._serial
	var queries := lab.floor_queries
	lab.resident = false
	_tick(survival, 8)
	_check(survival._drops.has(drop_id) and survival._camp.has(camp_id), "unloaded anchors survive repeated checks")
	_check(survival._visuals.is_empty() and survival._serial == serial, "unload hides visuals without changing authority")
	_check(survival._nearest_drop(1, DROP_POS) == 0 and lab.floor_queries == queries, "unavailable support blocks interaction before the ray")
	lab.resident = true
	get_multiplayer().multiplayer_peer = null
	_tick(survival)
	_check(survival._visuals.size() == 2 and survival._serial == serial, "non-host rehydrates local visuals without a snapshot")
	lab.resident = false
	_tick(survival)
	_check(survival._visuals.is_empty() and survival._serial == serial, "non-host also hides visuals after local eviction")
	get_multiplayer().multiplayer_peer = OfflineMultiplayerPeer.new()

	# Local support is genuinely gone; a drop cannot yet resolve the deeper search.
	lab.resident = true
	lab.deep_ready = false
	lab.ground_y = -4.0
	_tick(survival, 3)
	_check(survival._camp.has(camp_id), "a short run of resident misses is debounced")
	_tick(survival, 5)
	_check(not survival._camp.has(camp_id), "confirmed resident support loss removes camp")
	_check(survival._drops.has(drop_id) and survival._drops[drop_id].pos == DROP_POS, "unloaded deeper terrain does not erase the drop")
	lab.deep_ready = true
	_tick(survival)
	_check(survival._drops.has(drop_id) and survival._drops[drop_id].pos == DROP_POS + Vector3.DOWN * 4.0, "drop relocates to a lower confirmed floor")
	lab.ground_y = INF
	_tick(survival, 4)
	_check(survival._drops.is_empty(), "confirmed absence of any lower floor erases a drop")

	lab.resident = false
	survival.drop_item(&"soil", 3, DROP_POS)
	_tick(survival, 8)
	_check(survival._pending_drops.size() == 1 and survival._drops.is_empty(), "unloaded spawn does not expend pending retries")
	lab.resident = true
	lab.ground_y = 0.0
	_tick(survival)
	_check(survival._pending_drops.is_empty() and survival._drops.size() == 1, "pending spawn recovers after reload")

	lab.ground_y = INF
	lab.nearby_ready = false
	survival.drop_item(&"cap", 1, DROP_POS)
	_tick(survival, 8)
	_check(survival._pending_drops.size() == 1, "a pending drop waits if a fallback tile is unknown")
	lab.nearby_ready = true
	_tick(survival, 6)
	_check(survival._pending_drops.is_empty(), "known empty search eventually expires a pending drop")
	print("[survival-streaming] %s (%d checks failed)" % ["PASS" if _failures == 0 else "FAIL", _failures])
	quit(0 if _failures == 0 else 1)
