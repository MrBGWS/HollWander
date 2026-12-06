extends SceneTree
## Run with --headless --fixed-fps 1000 --quit-after 2900 --script
## res://Tests/Prototype/survival_enet_smoke.gd res://Prefab/Prototype/Survival/survival.tscn.
## Two real ENet peers; fixtures only supply the lab's terrain and combat interfaces.

const SurvivalScene := preload("res://Prefab/Prototype/Survival/survival.tscn")
const Survival = preload("res://Prefab/Prototype/Survival/survival.gd")

class CombatFixture extends RefCounted:
	var round_id := 7
	var dead := {}
	var reject_food := false
	var meal := []

	func is_alive(id: int) -> bool:
		return not dead.has(id)

	func apply_food(id: int, hp: float, stamina: float, duration: float) -> bool:
		if reject_food:
			return false
		meal = [id, hp, stamina, duration]
		return true

class LabFixture extends Node3D:
	var players := {}
	var assignment := {}
	var feet := {}
	var combat := CombatFixture.new()
	var blocked := false
	var floor_available := true

	func combat_running() -> bool:
		return true

	func combat_can_act(id: int) -> bool:
		return assignment.has(id)

	func combat_feet(id: int) -> Vector3:
		return feet[id]

	func survival_floor(layer: int, near: Vector3) -> Dictionary:
		if not floor_available:
			return {}
		return {"position": Vector3(near.x, (1 - layer) * 72, near.z), "normal": Vector3.UP}

	func survival_clear_path(_layer: int, _from: Vector3, _to: Vector3) -> bool:
		return not blocked

var failures := 0
var host: Survival
var guest: Survival
var host_lab: LabFixture
var guest_lab: LabFixture
var guest_id: int

func _initialize() -> void:
	print("[survival] ENet smoke started")
	_run.call_deferred()

func _check(ok: bool, description: String) -> void:
	if not ok:
		failures += 1
		push_error("[survival] " + description)

func _lab(name_suffix: String, peer: ENetMultiplayerPeer) -> LabFixture:
	var lab := LabFixture.new()
	lab.name = name_suffix
	root.add_child(lab)
	var api := SceneMultiplayer.new()
	set_multiplayer(api, lab.get_path())
	api.multiplayer_peer = peer
	var survival := SurvivalScene.instantiate() as Survival
	lab.add_child(survival)
	survival.configure(lab)
	return lab

func _until(predicate: Callable) -> bool:
	for i: int in range(220):
		if predicate.call():
			return true
		await physics_frame
	return false

func _action(action: StringName) -> void:
	var serial := guest._serial
	# The wall-clock throttle is not what this fixture checks.
	host._last_action_ms.erase(guest_id)
	guest.request_action(action)
	_check(await _until(func() -> bool: return guest._serial > serial), "guest action acknowledged: " + action)

func _loot(item: StringName, count: int) -> void:
	var serial := guest._serial
	host.drop_item(item, count, host_lab.feet[guest_id])
	_check(await _until(func() -> bool: return guest._serial > serial), "drop snapshot: " + item)
	await _action(&"pickup")

func _run() -> void:
	var server_peer := ENetMultiplayerPeer.new()
	var port := 29547 + OS.get_process_id() % 1000
	if server_peer.create_server(port, 1) != OK:
		push_error("[survival] test server failed to listen")
		quit(1)
		return
	var client_peer := ENetMultiplayerPeer.new()
	if client_peer.create_client("127.0.0.1", port) != OK:
		push_error("[survival] test client failed to connect")
		quit(1)
		return
	host_lab = _lab("HostLab", server_peer)
	guest_lab = _lab("GuestLab", client_peer)
	host = host_lab.get_node("Survival")
	guest = guest_lab.get_node("Survival")
	if not await _until(func() -> bool: return host.multiplayer.get_peers().size() == 1 and guest._connected()):
		push_error("[survival] peers failed to establish ENet")
		quit(1)
		return
	guest_id = guest.multiplayer.get_unique_id()
	for lab: LabFixture in [host_lab, guest_lab]:
		lab.players = {1: true, guest_id: true}
		lab.assignment = {1: 1, guest_id: 1}
		lab.feet = {1: Vector3(3.5, 0, 4.5), guest_id: Vector3(4.5, 0, 4.5)}
		lab.get_node("Survival").begin(7)
	_check(await _until(func() -> bool: return guest._serial > 0), "round start snapshot")
	print("[survival] peers ready; testing loot authority")
	_check(host.has_tool(1, 0) and not host.has_tool(1, 1), "initial tool state")
	guest.drop_item(&"axe", 1, guest_lab.feet[guest_id])
	_check(guest._drops.is_empty(), "guest cannot spawn drops")
	host.drop_item(&"soil", 1, host_lab.feet[guest_id] + Vector3.DOWN * 72.0, 2)
	await _action(&"pickup")
	_check(not guest._inventory(guest_id).has(&"soil"), "cross-layer pickup blocked")
	host.drop_item(&"wood", 2, host_lab.feet[guest_id])
	host_lab.blocked = true
	await _action(&"pickup")
	_check(not guest._inventory(guest_id).has(&"wood"), "blocked pickup did not grant wood")
	host_lab.blocked = false
	host._commit_action(1, &"pickup")
	host._commit_action(guest_id, &"pickup")
	_check(host._inventory(1).get(&"wood", 0) == 2 and not host._inventory(guest_id).has(&"wood"), "serialized pickup had exactly one winner")
	host_lab.floor_available = false
	host.drop_item(&"soil", 1, host_lab.feet[guest_id])
	_check(host._pending_drops.size() == 1, "unmeshed drop waits for floor")
	host_lab.floor_available = true
	host._refresh_floor()
	await _action(&"pickup")
	_check(host._pending_drops.is_empty() and guest._inventory(guest_id).get(&"soil", 0) == 1, "drop recovered when the floor returned")
	print("[survival] crafting; testing rollback, stations and food")
	await _loot(&"wood", 4)
	await _loot(&"cap", 3)
	await _loot(&"ore", 1)
	await _loot(&"pork", 1)
	_check(guest._inventory(1).is_empty(), "remote pack stays private")
	await _action(&"axe")
	await _action(&"pick")
	_check(guest.has_tool(guest_id, 1) and guest.has_tool(guest_id, 2), "craft both tools and replicate ownership")
	await _action(&"pot")
	_check(host._camp.is_empty() and guest._inventory(guest_id).get(&"hard_cap", 0) == 2, "pot needs a fire; failed action retains materials")
	host_lab.floor_available = false
	await _action(&"campfire")
	_check(host._camp.is_empty() and guest._inventory(guest_id).get(&"wood", 0) == 2, "camp needs safe floor; failed action retains materials")
	host_lab.floor_available = true
	await _action(&"campfire")
	await _action(&"campfire")
	_check(guest._camp.size() == 1 and guest._inventory(guest_id).get(&"wood", 0) == 1, "duplicate camp denied and shared fire replicated")
	await _action(&"pot")
	_check(guest._camp.size() == 2 and guest._visuals.size() == 3, "both stations and layer 2 loot have replicated visuals")
	await _action(&"meal")
	_check(guest._inventory(guest_id).get(&"fried_pork", 0) == 1, "working stations cook meal")
	host_lab.combat.reject_food = true
	await _action(&"eat")
	_check(guest._inventory(guest_id).has(&"fried_pork"), "combat can reject food without consuming it")
	host_lab.combat.reject_food = false
	await _action(&"eat")
	_check(host_lab.combat.meal == [guest_id, 20.0, 10.0, 1800.0] and not guest._inventory(guest_id).has(&"fried_pork"), "food consumed once with correct host effect arguments")
	for lab: LabFixture in [host_lab, guest_lab]:
		lab.combat.round_id = 8
		lab.get_node("Survival").reset(8)
		lab.get_node("Survival").begin(8)
	guest._survival_request.rpc_id(1, 7, &"axe")
	_check(await _until(func() -> bool: return guest._serial > 0), "new round snapshot")
	_check(guest._drops.is_empty() and guest._camp.is_empty() and guest._visuals.is_empty() and not guest.has_tool(guest_id, 1), "reset cleared mirrored state and tools")
	print("[survival] %s (%d checks failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
