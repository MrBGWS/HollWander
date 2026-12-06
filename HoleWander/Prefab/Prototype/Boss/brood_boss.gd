extends Node3D
## Caller owns authority and round scope. Call start only on the host, on an in-tree node.

signal hit_player(id: int, damage: float)
signal hatch_enemy(kind: StringName, world_position: Vector3)
signal defeated(world_position: Vector3)

const Stats = preload("res://Prefab/Prototype/Boss/brood_boss_stats.gd")
const Views = preload("res://Prefab/Prototype/Boss/brood_boss_view.gd")
const FLASH_SECONDS := 0.24
const SAC_LAUNCH_HEIGHT := 2.55
const SHOT_HEIGHT := 0.87
const SAC_CENTER := Vector3.UP * 0.39
const MAX_SACS := 16
const MAX_SHOTS := 52

enum Phase { IDLE, LOB, FAN, RECOVERY }

@export var config_id: StringName = &"brood_boss"

var stats: Stats
var _host := false
var _alive := false
var _phase: Phase = Phase.IDLE
var _remaining := 0.0
var _duration := 0.0
var _clock := 0.0
var _hp := 0.0
var _flash_until := 0.0
var _next_lob := true
var _engaged := false
var _serial := 0
var _generation := 0
var _sequence := 0
var _sacs: Dictionary[int, Dictionary] = {}
var _shots: Dictionary[int, Dictionary] = {}
var _shot_cooldowns: Dictionary[int, float] = {}
var _lob_plan: Array[Vector3] = []
var _fan_plan: Array[Vector3] = []
var _rng := RandomNumberGenerator.new()
var _view: Views
var _received: Dictionary = {}


func _ready() -> void:
	_view = Views.new()
	_view.name = "BroodPresentation"
	add_child(_view)
	var body := get_node_or_null("BroodBody") as Node3D
	_view.setup(body)
	set_process(false)


func start(origin: Vector3, seed: int) -> void:
	if not is_node_ready() or not origin.is_finite():
		return
	clear()
	# Resolve at runtime so early SceneTree --script preloads can parse this scene.
	var catalog := get_node_or_null("/root/ConfigManage")
	stats = catalog.enemy(config_id) as Stats if catalog != null else null
	if stats == null:
		push_error("Missing Brood Boss stats for '%s'" % config_id)
		return
	_host = true
	_alive = true
	_rng.seed = seed
	global_position = origin
	if stats.snap_base_to_floor:
		var floor_hit := _floor(origin, stats.base_probe_up, stats.base_probe_down)
		if not floor_hit.is_empty():
			global_position = floor_hit.position
	_hp = stats.max_health
	_present_host()


func clear() -> void:
	_host = false
	_alive = false
	_generation += 1
	_sequence = 0
	_phase = Phase.IDLE
	_clock = 0.0
	_hp = 0.0
	_flash_until = 0.0
	_remaining = 0.0
	_duration = 0.0
	_next_lob = true
	_engaged = false
	_sacs.clear()
	_shots.clear()
	_shot_cooldowns.clear()
	_lob_plan.clear()
	_fan_plan.clear()
	_received.clear()
	if is_node_ready():
		set_process(false)
		_view.reset()


func tick(delta: float, targets: Dictionary) -> void:
	if not _host or not _alive or not is_finite(delta) or delta <= 0.0:
		return
	var events: Array[Array] = []
	var players := _valid_players(targets)
	_clock += delta
	_advance_sacs(delta, events)
	_advance_shots(delta, players, events)
	_advance_cycle(delta, players)
	_present_host()
	var generation := _generation
	for event: Array in events:
		if not _alive or _generation != generation: # Signal handlers can reset the round.
			break
		if event[0] == &"hit":
			hit_player.emit(event[1], event[2])
		else:
			hatch_enemy.emit(event[1], event[2])


func hit_near(feet: Vector3, forward: Vector3, reach: float, damage: float) -> bool:
	if not _host or not _alive or not feet.is_finite() or not forward.is_finite():
		return false
	if not is_finite(reach) or not is_finite(damage) or reach <= 0.0 or damage <= 0.0:
		return false
	var direction := Vector3(forward.x, 0, forward.z).normalized()
	if direction.is_zero_approx():
		return false
	var boss_base := global_position
	var best := _melee_score(feet, direction, reach, boss_base, stats.body_melee_radius)
	var selected := -1
	for id: int in _sacs:
		var sac := _sacs[id]
		if not sac.landed:
			continue
		var score := _melee_score(feet, direction, reach, sac.pos, stats.sac_melee_radius)
		if score < best:
			selected = id
			best = score
	if best == INF:
		return false
	if selected >= 0:
		var sac := _sacs[selected]
		sac.hp = maxf(0.0, sac.hp - damage)
		if sac.hp == 0.0:
			_sacs.erase(selected)
		else:
			sac.flash_until = _clock + FLASH_SECONDS
	else:
		_hp = maxf(0.0, _hp - damage)
		_flash_until = _clock + FLASH_SECONDS
		if _hp == 0.0:
			_alive = false
			_phase = Phase.IDLE
			_sacs.clear()
			_shots.clear()
			_lob_plan.clear()
			_fan_plan.clear()
			_present_host()
			defeated.emit(boss_base)
			return true
	_present_host()
	return true


func snapshot() -> Dictionary:
	if not _host:
		return _received.duplicate(true)
	var sacs: Array = []
	var shots: Array = []
	for id: int in _sacs:
		var sac := _sacs[id]
		sacs.append([id, sac.pos, sac.vel, sac.landed, sac.hp, sac.hatch_at, sac.flash_until])
	for id: int in _shots:
		var shot := _shots[id]
		shots.append([id, shot.pos, shot.vel])
	return {
		"generation": _generation, "sequence": _sequence, "alive": _alive,
		"origin": global_position, "clock": _clock, "hp": _hp, "max_hp": stats.max_health,
		"phase": int(_phase), "remaining": _remaining, "duration": _duration,
		"flash_until": _flash_until, "hatch_delay": stats.sac_hatch_delay,
		"sacs": sacs, "shots": shots, "lob_plan": _lob_plan.duplicate(), "fan_plan": _fan_plan.duplicate(),
	}


func apply_snapshot(packet: Dictionary) -> void:
	if _host or not is_node_ready():
		return
	if packet.is_empty():
		clear()
		return
	# The coordinator only forwards authority packets, with its own round filtering.
	var generation: int = packet.get("generation", -1)
	var sequence: int = packet.get("sequence", -1)
	var previous_generation: int = _received.get("generation", -1)
	if generation < previous_generation or (generation == previous_generation and sequence <= int(_received.get("sequence", -1))):
		return
	if generation != previous_generation:
		_view.reset()
	_received = packet.duplicate(true)
	global_position = packet.origin
	_view.present(_received, true)
	set_process(packet.alive)


func _process(delta: float) -> void:
	_view.advance_remote(delta)


func _present_host() -> void:
	_sequence += 1
	_view.present(snapshot(), false)


func _valid_players(targets: Dictionary) -> Dictionary[int, Vector3]:
	var players: Dictionary[int, Vector3] = {}
	for id: Variant in targets:
		if not id is int or not targets[id] is Dictionary:
			continue
		var feet: Variant = targets[id].get("feet")
		if feet is Vector3 and feet.is_finite():
			players[id] = feet
	return players


func _advance_cycle(delta: float, players: Dictionary[int, Vector3]) -> void:
	_remaining = maxf(0.0, _remaining - delta)
	if _phase == Phase.RECOVERY:
		if _remaining <= 0.0:
			_set_phase(Phase.IDLE, stats.idle_between_attacks)
		return
	var aim := _closest_target(players)
	if _phase == Phase.IDLE:
		if not aim.is_finite():
			_engaged = false
			return
		if not _engaged:
			_engaged = true
			_remaining = stats.first_attack_delay
			return
		if _remaining <= 0.0:
			if _next_lob and _plan_lob(aim):
				_set_phase(Phase.LOB, stats.lob_windup)
				_next_lob = false
			else:
				_plan_fan(aim)
				_set_phase(Phase.FAN, stats.fan_windup)
				_next_lob = true
		return
	if not aim.is_finite():
		# Dropping aggro cancels the windup; already released projectiles remain live.
		_lob_plan.clear()
		_fan_plan.clear()
		_engaged = false
		_set_phase(Phase.IDLE, 0.0)
		return
	if _remaining <= 0.0:
		if _phase == Phase.LOB:
			_launch_sacs()
		else:
			_launch_fan()
		_lob_plan.clear()
		_fan_plan.clear()
		_set_phase(Phase.RECOVERY, stats.recovery_seconds)


func _set_phase(phase: Phase, seconds: float) -> void:
	_phase = phase
	_duration = seconds
	_remaining = seconds


func _closest_target(players: Dictionary[int, Vector3]) -> Vector3:
	var closest := Vector3(INF, INF, INF)
	var best := stats.aggro_radius * stats.aggro_radius
	var best_id := -1
	for id: int in players:
		var feet := players[id]
		var offset := feet - global_position
		var flat := offset.x * offset.x + offset.z * offset.z
		if absf(offset.y) <= stats.aggro_height and (flat < best or (is_equal_approx(flat, best) and (best_id == -1 or id < best_id))):
			best = flat
			best_id = id
			closest = feet
	return closest


func _plan_lob(target: Vector3) -> bool:
	_lob_plan.clear()
	var capacity := clampi(stats.max_active_sacs, 1, MAX_SACS) - _sacs.size()
	var count := mini(stats.sacs_per_lob, capacity)
	if count <= 0:
		return false
	var bearing := _rng.randf_range(0.0, TAU)
	for index: int in count:
		# First landing threatens the aim point; others form a loose cluster around it.
		var point := target
		if index > 0:
			var theta := bearing + TAU * float(index - 1) / float(count - 1)
			point += Vector3(cos(theta), 0.0, sin(theta)) * stats.sac_scatter
		var floor_hit := _floor(point, 1.25, 3.4)
		if floor_hit.is_empty():
			continue
		point = floor_hit.position
		var feet_distance := Vector2(point.x - global_position.x, point.z - global_position.z).length()
		if feet_distance > stats.body_melee_radius + stats.sac_melee_radius:
			_lob_plan.append(point)
	return not _lob_plan.is_empty()


func _launch_sacs() -> void:
	var launch := global_position + Vector3.UP * SAC_LAUNCH_HEIGHT
	for goal: Vector3 in _lob_plan:
		var time := maxf(stats.sac_flight_seconds, 0.05)
		var gravity := 8.0 * stats.sac_arc_height / (time * time)
		var velocity := (goal - launch) / time + Vector3.UP * gravity * time * 0.5
		var kind: StringName = &"quake_mushroom" if _rng.randf() < stats.quake_weight else &"boar"
		_sacs[_allocate_id()] = {"pos": launch, "vel": velocity, "launch": launch, "initial": velocity,
			"time": time, "age": 0.0, "gravity": gravity, "goal": goal, "landed": false,
			"hp": stats.sac_health, "hatch_at": 0.0, "flash_until": 0.0, "kind": kind}


func _advance_sacs(delta: float, events: Array[Array]) -> void:
	for id: int in _sacs.keys():
		var sac := _sacs[id]
		if sac.landed:
			if _clock >= float(sac.hatch_at):
				_sacs.erase(id)
				# Re-check in case terrain has been dug since impact. Do not spawn into air.
				var floor_hit := _floor(sac.pos, 0.45, 0.75)
				if not floor_hit.is_empty():
					events.append([&"hatch", sac.kind, floor_hit.position])
			continue
		var time: float = sac.time
		var gravity: float = sac.gravity
		var age := minf(time, float(sac.age) + delta)
		var next: Vector3 = sac.launch + sac.initial * age - Vector3.UP * (0.5 * gravity * age * age)
		var contact := _ray(sac.pos + SAC_CENTER, next + SAC_CENTER)
		if not contact.is_empty():
			# A wall/ceiling stops the sac, but cannot become a hatch surface.
			var normal: Vector3 = contact.normal
			if normal.y >= stats.floor_min_normal_y:
				_land_sac(sac, contact.position)
			else:
				_sacs.erase(id)
		elif age >= time:
			var floor_hit := _floor(sac.goal, 0.45, 0.75)
			if floor_hit.is_empty():
				_sacs.erase(id)
			else:
				_land_sac(sac, floor_hit.position)
		else:
			sac.age = age
			sac.pos = next
			sac.vel = sac.initial - Vector3.UP * gravity * age


func _land_sac(sac: Dictionary, feet: Vector3) -> void:
	sac.pos = feet
	sac.vel = Vector3.ZERO
	sac.landed = true
	sac.hatch_at = _clock + stats.sac_hatch_delay


func _plan_fan(target: Vector3) -> void:
	_fan_plan.clear()
	var available := clampi(stats.max_active_shots, 1, MAX_SHOTS) - _shots.size()
	var offset := target - global_position
	var heading := Vector3(offset.x, 0.0, offset.z).normalized()
	if heading.is_zero_approx():
		heading = Vector3.FORWARD
	var slope := clampf((offset.y + stats.target_height * 0.52 - SHOT_HEIGHT) / maxf(2.0, Vector2(offset.x, offset.z).length()), -0.48, 0.66)
	var aimed := maxi(1, stats.fan_aimed_shots)
	var width := deg_to_rad(stats.fan_aimed_width_degrees)
	var edge_slot := maxf(1.0, floorf(float(aimed) * 0.5))
	# Prioritize the centre of the target fan when the active cap has little room.
	for index: int in mini(aimed, available):
		var signed_slot := floorf(float(index + 1) * 0.5) * (1.0 if index % 2 == 1 else -1.0)
		var angle := width * 0.5 * signed_slot / edge_slot
		_fan_plan.append((heading.rotated(Vector3.UP, angle) + Vector3.UP * slope).normalized())
	var outer := mini(stats.fan_outer_shots, available - _fan_plan.size())
	for index: int in outer:
		var angle := width * 0.5 + (TAU - width) * (float(index) + 0.5) / float(outer)
		_fan_plan.append(heading.rotated(Vector3.UP, angle))


func _launch_fan() -> void:
	var start := global_position + Vector3.UP * SHOT_HEIGHT
	for direction: Vector3 in _fan_plan:
		_shots[_allocate_id()] = {"pos": start, "vel": direction * stats.shot_speed, "expires": _clock + stats.shot_lifetime}


func _advance_shots(delta: float, players: Dictionary[int, Vector3], events: Array[Array]) -> void:
	for id: int in _shot_cooldowns.keys():
		if _clock >= _shot_cooldowns[id]:
			_shot_cooldowns.erase(id)
	for id: int in _shots.keys():
		var shot := _shots[id]
		var start: Vector3 = shot.pos
		var travel_dt := minf(delta, maxf(0.0, float(shot.expires) - (_clock - delta)))
		var end: Vector3 = start + shot.vel * travel_dt
		var terrain := _ray(start, end)
		if not terrain.is_empty():
			end = terrain.position
		var player := _shot_contact(start, end, players)
		if player != -1:
			_shots.erase(id)
			if not _shot_cooldowns.has(player) and stats.shot_damage > 0.0:
				_shot_cooldowns[player] = _clock + stats.shot_player_cooldown
				events.append([&"hit", player, stats.shot_damage])
		elif not terrain.is_empty() or _clock >= float(shot.expires):
			_shots.erase(id)
		else:
			shot.pos = end


func _shot_contact(start: Vector3, end: Vector3, players: Dictionary[int, Vector3]) -> int:
	var nearest := INF
	var result := -1
	var radius := minf(stats.target_radius, stats.target_height * 0.5)
	var combined := radius + stats.shot_radius
	for id: int in players:
		var feet := players[id]
		var pair := Geometry3D.get_closest_points_between_segments(start, end,
			feet + Vector3.UP * radius, feet + Vector3.UP * (stats.target_height - radius))
		if pair[0].distance_squared_to(pair[1]) > combined * combined:
			continue
		var distance := start.distance_squared_to(pair[0])
		if distance > nearest or (is_equal_approx(distance, nearest) and result != -1 and id > result):
			continue
		if not _ray(pair[0], pair[1]).is_empty():
			continue
		nearest = distance
		result = id
	return result


func _melee_score(feet: Vector3, direction: Vector3, reach: float, center: Vector3, radius: float) -> float:
	var diff := center - feet
	var flat := Vector3(diff.x, 0.0, diff.z)
	var distance := flat.length()
	if absf(diff.y) > 1.35 or distance > reach + radius:
		return INF
	if distance > radius and direction.dot(flat / distance) < 0.45:
		return INF
	if not _ray(feet + Vector3.UP * 0.65, center + Vector3.UP * 0.42).is_empty():
		return INF
	return maxf(0.0, distance - radius) + absf(diff.y) * 0.35


func _allocate_id() -> int:
	_serial += 1
	return _serial


func _floor(point: Vector3, up: float, down: float) -> Dictionary:
	var hit := _ray(point + Vector3.UP * up, point - Vector3.UP * down)
	if not hit.is_empty() and float(hit.normal.y) >= stats.floor_min_normal_y:
		return hit
	return {}


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	if stats.terrain_mask == 0 or from.is_equal_approx(to):
		return {}
	var world := get_world_3d()
	if world == null or world.direct_space_state == null:
		return {}
	var query := PhysicsRayQueryParameters3D.create(from, to, stats.terrain_mask)
	return world.direct_space_state.intersect_ray(query)
