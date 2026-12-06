extends CharacterBody3D
## Host-only simulation. Feet are the CharacterBody origin; forward is local -Z.

const Stats = preload("res://Prefab/CoopLab/Combat/Enemies/enemy_stats.gd")
const TERRAIN_MASK := 1
const GRAVITY := 18.0
const HEIGHT_WINDOW := 1.55
const FALL_LIMIT := 2.4
const LANDING_HEIGHT_TOLERANCE := 0.65
const RESCUE_OFFSETS := [Vector3.ZERO, Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK,
	Vector3(2, 0, 0), Vector3(-2, 0, 0), Vector3(0, 0, 2), Vector3(0, 0, -2)]

var stats: Stats
var enemy_id: int
var hp: float
var yaw := 0.0
var _home: Vector3
var _last_safe: Vector3
var _action := "idle"
var _timer := 0.0
var _direction := Vector3.FORWARD
var _tell_origin := Vector3.ZERO
var _charge_left := 0.0
var _charge_hits: Dictionary[int, bool] = {}
var _rescue_delay := 0.0

func setup(id: int, data: Stats, world_home: Vector3) -> void:
	enemy_id = id
	stats = data
	hp = data.max_hp
	_home = world_home
	_last_safe = world_home
	# Only contact terrain. Player collisions and damage use the authoritative feet input.
	collision_layer = 0
	collision_mask = TERRAIN_MASK
	floor_snap_length = 0.2
	var hitbox := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = data.body_radius
	capsule.height = maxf(data.body_height, data.body_radius * 2.0)
	hitbox.shape = capsule
	hitbox.position.y = capsule.height * 0.5
	add_child(hitbox)

func place_at_home() -> void:
	global_position = _home + Vector3.UP * 0.12
	reset_physics_interpolation()

func advance(delta: float, targets: Dictionary, hits: Array[Dictionary]) -> void:
	if _action == "stranded" or global_position.y < _home.y - FALL_LIMIT:
		if _rescue_delay <= 0.0:
			_rescue()
			_rescue_delay = 0.5
		else:
			_rescue_delay -= delta
		return
	_rescue_delay = 0.0
	var before := global_position
	var grounded := is_on_floor() and _supported(before)
	var motion := Vector3.ZERO
	var charging := false
	var stop_charge := false
	_timer -= delta
	match _action:
		"quake_windup":
			if not grounded:
				_recover(stats.quake_recovery)
			elif _timer <= 0.0:
				_action = "quake_jump"
				velocity.y = stats.jump_speed
		"quake_jump":
			pass # Jump in place: landing stays aligned with the fixed circle.
		"gore_windup":
			if not grounded:
				_recover(stats.gore_recovery)
			elif _timer <= 0.0:
				_gore(targets, hits)
				_action = "gore"
				_timer = 0.12
		"gore":
			if _timer <= 0.0:
				_recover(stats.gore_recovery)
		"charge_windup":
			if not grounded:
				_recover(stats.charge_recovery)
			elif _timer <= 0.0:
				_action = "charge"
				_charge_left = stats.charge_distance
				_charge_hits.clear()
		"charge":
			var step := minf(stats.charge_speed * delta, _charge_left)
			if grounded and _supported(before + _direction * (step + stats.body_radius * 0.8)):
				motion = _direction * step / delta
				charging = true
			else:
				stop_charge = true
		"recover":
			if _timer <= 0.0 and grounded:
				_action = "idle"
		"idle", "chase":
			if grounded:
				_last_safe = before
				motion = _choose_movement(targets, before)
	velocity.x = motion.x
	velocity.z = motion.z
	# Keep jump impulse on launch; otherwise gravity also handles terrain edits underfoot.
	if not grounded or _action == "quake_jump":
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -1.0 # Keep floor contact even while the horizontal velocity is zero.
	move_and_slide()
	if global_position.y < _home.y - FALL_LIMIT:
		_rescue()
		return
	if _action == "quake_jump" and is_on_floor():
		if absf(global_position.y - _tell_origin.y) <= LANDING_HEIGHT_TOLERANCE:
			_quake(targets, hits)
		_recover(stats.quake_recovery)
	if charging:
		var travelled := maxf(0.0, _flat(global_position - before).dot(_direction))
		_charge_left -= travelled
		_charge_sweep(before, travelled, targets, hits)
		stop_charge = (_charge_left < 0.015 or travelled + 0.02 < motion.length() * delta
			or is_on_wall() or not is_on_floor())
	if stop_charge:
		_recover(stats.charge_recovery)

func _choose_movement(targets: Dictionary, feet: Vector3) -> Vector3:
	var target := _nearest_target(targets, feet)
	var offset := _flat(_home - feet)
	if not target.is_empty():
		offset = _flat((target.feet as Vector3) - feet)
		if offset.length_squared() > 0.001:
			_direction = offset.normalized()
			yaw = atan2(-_direction.x, -_direction.z)
		if stats.kind == Stats.Kind.QUAKE_MUSHROOM and offset.length() <= stats.quake_radius * 0.82:
			_begin_windup("quake_windup", stats.quake_windup, feet)
			return Vector3.ZERO
		if stats.kind == Stats.Kind.BOAR:
			if offset.length() <= stats.gore_reach * 0.92:
				_begin_windup("gore_windup", stats.gore_windup, feet)
				return Vector3.ZERO
			if offset.length() <= stats.charge_distance and _supported(feet + _direction * 0.75):
				_begin_windup("charge_windup", stats.charge_windup, feet)
				return Vector3.ZERO
	var walk := offset.normalized()
	if offset.length_squared() > 0.09 and _supported(feet + walk * (stats.body_radius + 0.12)):
		yaw = atan2(-walk.x, -walk.z)
		_action = "chase" if not target.is_empty() else "idle"
		return walk * stats.move_speed
	_action = "idle"
	return Vector3.ZERO

func _nearest_target(targets: Dictionary, feet: Vector3) -> Dictionary:
	var nearest: Dictionary = {}
	var best := stats.aggro_range * stats.aggro_range
	for id: int in targets:
		var target: Dictionary = targets[id]
		var target_feet: Vector3 = target.feet
		var gap := _flat(target_feet - feet).length_squared()
		if absf(target_feet.y - feet.y) > HEIGHT_WINDOW or gap > best:
			continue
		if _flat(target_feet - _home).length_squared() > stats.leash_range * stats.leash_range:
			continue
		if not unobstructed(feet, target_feet):
			continue
		nearest = target
		best = gap
	return nearest

func _begin_windup(action: String, duration: float, feet: Vector3) -> void:
	_action = action
	_timer = duration
	_tell_origin = feet

func _recover(duration: float) -> void:
	_action = "recover"
	_timer = duration

func _quake(targets: Dictionary, hits: Array[Dictionary]) -> void:
	var p := global_position
	for id: int in targets:
		var target: Dictionary = targets[id]
		var feet: Vector3 = target.feet
		if target.grounded and absf(feet.y - p.y) <= LANDING_HEIGHT_TOLERANCE \
				and _flat(feet - p).length() <= stats.quake_radius and unobstructed(p, feet):
			hits.append({"id": id, "damage": stats.quake_damage})

func _gore(targets: Dictionary, hits: Array[Dictionary]) -> void:
	var p := global_position
	for id: int in targets:
		var feet: Vector3 = targets[id].feet
		var off := _flat(feet - p)
		if absf(feet.y - p.y) <= 1.05 and off.length() <= stats.gore_reach \
				and (off.length_squared() < 0.001 or off.normalized().dot(_direction) >= 0.56) \
				and unobstructed(p, feet):
			hits.append({"id": id, "damage": stats.gore_damage})

func _charge_sweep(from: Vector3, travelled: float, targets: Dictionary, hits: Array[Dictionary]) -> void:
	if travelled <= 0.0:
		return
	var half_width := stats.charge_width * 0.5
	for id: int in targets:
		if _charge_hits.has(id):
			continue
		var feet: Vector3 = targets[id].feet
		var from_start := _flat(feet - _tell_origin)
		var lane_progress := from_start.dot(_direction)
		if lane_progress < 0.0 or lane_progress > stats.charge_distance:
			continue
		if (from_start - _direction * lane_progress).length() > half_width:
			continue
		var along := _flat(feet - from).dot(_direction)
		if absf(feet.y - from.y) > 1.05 or along < -stats.body_radius or along > travelled + stats.body_radius:
			continue
		if not unobstructed(from + _direction * clampf(along, 0.0, travelled), feet):
			continue
		_charge_hits[id] = true
		hits.append({"id": id, "damage": stats.charge_damage})

func unobstructed(from: Vector3, to: Vector3) -> bool:
	if from.distance_squared_to(to) < 0.0001:
		return true
	var up := Vector3.UP * 0.7
	return _ray(from + up, to + up).is_empty()

func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, TERRAIN_MASK))

func _supported(feet: Vector3) -> bool:
	var hit := _ray(feet + Vector3.UP * 0.22, feet - Vector3.UP * 0.64)
	return not hit.is_empty() and (hit.normal as Vector3).y > 0.65

func _rescue() -> void:
	velocity = Vector3.ZERO
	_charge_hits.clear()
	# Use only near-surface support. Never respawn onto the bottom of a test shaft.
	for origin: Vector3 in [_last_safe, _home]:
		for off: Vector3 in RESCUE_OFFSETS:
			var p := origin + off
			if absf(p.y - _home.y) > 1.0:
				continue
			var hit := _ray(p + Vector3.UP * 0.8, p - Vector3.UP * 0.65)
			if not hit.is_empty() and (hit.normal as Vector3).y > 0.65:
				global_position = (hit.position as Vector3) + Vector3.UP * 0.12
				reset_physics_interpolation()
				_recover(0.35)
				return
	# No nearby floor remains; do not continue simulating or attacking in another layer.
	_action = "stranded"
	_rescue_delay = 0.5

func is_active() -> bool:
	return _action != "stranded" and hp > 0.0

func pose() -> Dictionary:
	var tell := ""
	var tell_length := 0.0
	var tell_width := 0.0
	match _action:
		"quake_windup", "quake_jump":
			tell = "circle"
			tell_width = stats.quake_radius * 2.0
		"gore_windup":
			tell = "lane"
			tell_length = stats.gore_reach
			tell_width = 1.15
		"charge_windup", "charge":
			tell = "lane"
			tell_length = stats.charge_distance
			tell_width = stats.charge_width
	return {"id": enemy_id, "kind": String(stats.id), "feet": global_position, "yaw": yaw,
		"action": _action, "hp": hp, "max_hp": stats.max_hp, "tell": tell,
		"tell_origin": _tell_origin, "tell_length": tell_length, "tell_width": tell_width}

static func _flat(value: Vector3) -> Vector3:
	return Vector3(value.x, 0.0, value.z)
