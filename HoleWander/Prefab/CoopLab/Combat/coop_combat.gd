extends Node
## HP、体力、攻击判定和团灭由房主计算；角色移动仍在本地。

signal party_wiped(next_round: int)

const Host := 1
const Player = preload("res://Prefab/VoxelLab/lab_player.gd")
const EnemyField = preload("res://Prefab/CoopLab/Combat/Enemies/enemy_field.gd")

@export_range(1.0, 200.0) var max_health := 100.0
@export_range(1.0, 200.0) var max_stamina := 100.0
@export var stamina_per_second := 24.0
@export var recovery_delay := 0.65
@export var attack_cost := 22.0
@export var attack_cooldown := 0.42
@export var attack_damage := 25.0
@export var attack_reach := 2.4
@export var dodge_cost := 34.0
@export var dodge_seconds := 0.28
@export var revived_health := 40.0
@export var revive_immunity_seconds := 0.85

var health: Dictionary[int, float] = {}
var stamina: Dictionary[int, float] = {}
var downed: Dictionary[int, bool] = {}
var rescue_hits: Dictionary[int, int] = {}
var round_id := 1
var field: EnemyField
var boss: Node
var _food: Dictionary[int, Array] = {}
var lab: Node
var _wait: Dictionary[int, float] = {}
var _rest: Dictionary[int, float] = {}
var _invulnerable: Dictionary[int, float] = {}
var _actions: Array[Dictionary] = []
var _sync_left := 0.0
var _wipe_pending := false

func _ready() -> void:
	field = EnemyField.new()
	field.name = "Enemies"
	add_child(field)
	field.hit_player.connect(damage_player)

func install_boss(actor: Node, drop_loot: Callable) -> void:
	boss = actor
	add_child(boss)
	boss.hit_player.connect(damage_player)
	boss.hatch_enemy.connect(field.hatch_at)
	boss.defeated.connect(drop_loot)

func start_boss(origin: Vector3, seed_value: int) -> void:
	if boss != null and multiplayer.is_server():
		boss.start(origin, seed_value)

func apply_food(id: int, bonus_health: float, bonus_stamina: float, duration: float) -> bool:
	if not multiplayer.is_server() or not is_alive(id) or not lab.combat_can_act(id) or duration <= 0.0:
		return false
	var old_health := health_limit(id)
	var old_stamina := stamina_limit(id)
	_food[id] = [bonus_health, bonus_stamina, duration]
	health[id] = clampf(health[id] + health_limit(id) - old_health, 1.0, health_limit(id))
	stamina[id] = clampf(stamina[id] + stamina_limit(id) - old_stamina, 0.0, stamina_limit(id))
	_sync_vitals()
	return true

func health_limit(id: int) -> float:
	return max_health + float(_food.get(id, [0.0, 0.0, 0.0])[0])

func stamina_limit(id: int) -> float:
	return max_stamina + float(_food.get(id, [0.0, 0.0, 0.0])[1])

func register_player(id: int) -> void:
	health[id] = max_health
	stamina[id] = max_stamina
	downed[id] = false
	rescue_hits[id] = 0
	_wait[id] = 0.0
	_rest[id] = 0.0
	_invulnerable[id] = 0.0
	_update_body(id)

func reset(new_round: int, roster: Array[int]) -> void:
	round_id = new_round
	health.clear()
	stamina.clear()
	downed.clear()
	rescue_hits.clear()
	_food.clear()
	_wait.clear()
	_rest.clear()
	_invulnerable.clear()
	_actions.clear()
	_wipe_pending = false
	_sync_left = 0.0
	field.clear()
	if boss != null:
		boss.clear()
	for id: int in roster:
		register_player(id)

func start_enemies(origin: Vector3, resolve_floor := Callable()) -> void:
	if multiplayer.is_server():
		field.start(origin, resolve_floor)

func tick_host(delta: float, targets: Dictionary) -> void:
	if _wipe_pending:
		return
	for id: int in health:
		if _food.has(id):
			_food[id][2] = float(_food[id][2]) - delta
			if _food[id][2] <= 0.0:
				_food.erase(id)
				health[id] = minf(health[id], max_health)
				stamina[id] = minf(stamina[id], max_stamina)
		if downed[id]:
			continue
		_wait[id] = maxf(0.0, _wait[id] - delta)
		_rest[id] = maxf(0.0, _rest[id] - delta)
		_invulnerable[id] = maxf(0.0, _invulnerable[id] - delta)
		if _rest[id] <= 0.0:
			stamina[id] = minf(stamina_limit(id), stamina[id] + stamina_per_second * delta)
	for action: Dictionary in _actions:
		_handle_action(action.id, action.kind, action.direction)
	_actions.clear()
	field.tick(delta, targets)
	if boss != null and not _wipe_pending:
		boss.tick(delta, targets)
	if _wipe_pending:
		return
	_sync_left -= delta
	if _sync_left <= 0.0:
		_sync_left = 0.10
		_sync_vitals()
		if not multiplayer.get_peers().is_empty():
			_enemy_snapshot.rpc(round_id, field.snapshot(), boss.snapshot() if boss != null else {})

func request_action(action: StringName, desired_direction := Vector3.ZERO) -> void:
	if lab == null or not lab.combat_running():
		return
	if multiplayer.is_server():
		_queue_action(multiplayer.get_unique_id(), action, desired_direction)
	else:
		_action_request.rpc_id(Host, round_id, action, desired_direction)

@rpc("any_peer", "call_remote", "reliable")
func _action_request(epoch: int, action: StringName, desired_direction: Vector3) -> void:
	if multiplayer.is_server() and epoch == round_id:
		_queue_action(multiplayer.get_remote_sender_id(), action, desired_direction)

func _queue_action(id: int, action: StringName, direction: Vector3) -> void:
	if _actions.size() < 24 and (action == &"attack" or action == &"dodge"):
		_actions.append({"id": id, "kind": action, "direction": direction})

func _handle_action(id: int, action: StringName, desired_direction: Vector3) -> void:
	if _wipe_pending or not is_alive(id) or not lab.combat_can_act(id) or _wait[id] > 0.0:
		return
	var attacker: Player = lab.players[id]
	var forward := -attacker.silhouette.global_basis.z.normalized()
	match action:
		&"attack":
			if not _spend(id, attack_cost, attack_cooldown):
				return
			_animate(id, action, forward)
			_action_visual.rpc(round_id, id, action, forward)
			_attack(id, forward)
		&"dodge":
			if not lab.combat_grounded(id) or not _spend(id, dodge_cost, dodge_seconds):
				return
			_invulnerable[id] = dodge_seconds
			var direction := Vector3(desired_direction.x, 0, desired_direction.z) if desired_direction.is_finite() else Vector3.ZERO
			direction = direction.normalized() if direction.length_squared() > 0.01 else forward
			_animate(id, action, direction)
			_action_visual.rpc(round_id, id, action, direction)
		_:
			return
	_sync_vitals()

func _spend(id: int, cost: float, duration: float) -> bool:
	if stamina[id] < cost:
		return false
	stamina[id] -= cost
	_wait[id] = duration
	_rest[id] = recovery_delay
	return true

func _attack(id: int, forward: Vector3) -> void:
	var layer: int = lab.assignment[id]
	var feet: Vector3 = lab.combat_feet(id)
	for ally: int in downed:
		if ally == id or not downed[ally] or lab.assignment.get(ally) != layer:
			continue
		var offset: Vector3 = lab.combat_feet(ally) - feet
		var horizontal := Vector3(offset.x, 0, offset.z)
		if absf(offset.y) > 1.3 or horizontal.length() > attack_reach or (horizontal.length() > 0.12 and forward.dot(horizontal.normalized()) < 0.25):
			continue
		if not _clear_line(feet, feet + offset):
			continue
		rescue_hits[ally] += 1
		if rescue_hits[ally] >= 2:
			downed[ally] = false
			rescue_hits[ally] = 0
			health[ally] = minf(health_limit(ally), revived_health)
			stamina[ally] = stamina_limit(ally) * 0.5
			_invulnerable[ally] = revive_immunity_seconds
			_update_body(ally)
		return
	if layer == 1:
		var damage := attack_damage
		if lab.has_method("melee_damage"):
			damage = lab.melee_damage(id, attack_damage)
		if not field.hit_near(feet, forward, attack_reach, damage) and boss != null:
			boss.hit_near(feet, forward, attack_reach, damage)

func _clear_line(from: Vector3, target: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from + Vector3.UP * 0.7, target + Vector3.UP * 0.7, 1)
	return field.get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func is_alive(id: int) -> bool:
	return health.has(id) and not downed[id]

func damage_player(id: int, amount: float) -> void:
	if lab == null or not multiplayer.is_server() or _wipe_pending or not is_alive(id) or not lab.combat_can_act(id) or not is_finite(amount) or amount <= 0.0 or _invulnerable[id] > 0.0:
		return
	health[id] = maxf(0.0, health[id] - amount)
	if health[id] == 0.0:
		downed[id] = true
		rescue_hits[id] = 0
		_update_body(id)
	_sync_vitals()
	for ally: int in downed:
		if not downed[ally]:
			return
	_wipe_pending = true
	party_wiped.emit(round_id + 1)

func _sync_vitals() -> void:
	if multiplayer.get_peers().is_empty():
		return
	var packet: Array = []
	for id: int in health:
		packet.append([id, health[id], stamina[id], downed[id], rescue_hits[id], _food.get(id, [])])
	_vitals.rpc(round_id, packet)

@rpc("authority", "call_remote", "reliable")
func _vitals(epoch: int, packet: Array) -> void:
	if round_id != epoch:
		return
	for row: Array in packet:
		var id: int = row[0]
		health[id] = row[1]
		stamina[id] = row[2]
		downed[id] = row[3]
		rescue_hits[id] = row[4]
		if row[5].is_empty():
			_food.erase(id)
		else:
			_food[id] = row[5]
		_update_body(id)

@rpc("authority", "call_remote", "unreliable_ordered")
func _enemy_snapshot(epoch: int, packet: Array, boss_packet: Dictionary) -> void:
	if round_id == epoch:
		field.apply_snapshot(packet)
		if boss != null:
			boss.apply_snapshot(boss_packet)

@rpc("authority", "call_remote", "reliable")
func _action_visual(epoch: int, id: int, action: StringName, direction: Vector3) -> void:
	if round_id == epoch:
		_animate(id, action, direction)

func _animate(id: int, action: StringName, direction: Vector3) -> void:
	var body: Player = lab.players.get(id)
	if body == null:
		return
	if action == &"attack":
		body.show_swing()
	elif body.is_local:
		body.start_dodge(direction, dodge_seconds)

func _update_body(id: int) -> void:
	var body: Player = lab.players.get(id) if lab != null else null
	if body != null:
		body.set_downed(downed[id])

func hud_text(id: int) -> String:
	if downed.get(id, false):
		return "倒地 · 等待同层队友攻击救援 (%d/2)" % rescue_hits[id]
	return "生命 %d/%d   体力 %d/%d" % [ceili(health.get(id, max_health)), int(health_limit(id)), int(stamina.get(id, max_stamina)), int(stamina_limit(id))]
