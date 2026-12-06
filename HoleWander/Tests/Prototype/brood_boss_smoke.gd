extends Node
## Run via --headless --fixed-fps 1000 res://Tests/Prototype/brood_boss_smoke.tscn.

const Encounter = preload("res://Prefab/Prototype/Boss/brood_boss.tscn")
const Boss = preload("res://Prefab/Prototype/Boss/brood_boss.gd")
const BASE := Vector3(17, 0, -11)
const TARGET := BASE + Vector3.FORWARD * 6.0
const STEP := 1.0 / 60.0

var _fails := 0
var _world: Node3D
var _host: Boss
var _guest: Boss
var _hits: Array[int] = []
var _hatches: Array = []
var _deaths: Array[Vector3] = []
var _targets := {2: {"feet": TARGET, "grounded": true}, 4: {"feet": BASE + Vector3(0, 0, 8), "grounded": true}}


func _ready() -> void:
	print("[brood] initialized")
	_run.call_deferred()


func _run() -> void:
	_world = Node3D.new()
	add_child(_world)
	_box(BASE - Vector3.UP, Vector3(48, 2, 48))
	_host = Encounter.instantiate() as Boss
	_guest = Encounter.instantiate() as Boss
	_host.name = "Host"
	_guest.name = "Guest"
	_world.add_child(_host)
	_world.add_child(_guest)
	_host.hit_player.connect(func(id: int, damage: float) -> void:
		_check(damage == _host.stats.shot_damage, "damage is the configured value")
		_hits.append(id))
	_host.hatch_enemy.connect(func(kind: StringName, pos: Vector3) -> void: _hatches.append([kind, pos]))
	_host.defeated.connect(func(pos: Vector3) -> void: _deaths.append(pos))
	_guest.hit_player.connect(func(_id: int, _damage: float) -> void: _check(false, "guest emits no damage"))
	_guest.hatch_enemy.connect(func(_kind: StringName, _pos: Vector3) -> void: _check(false, "guest emits no hatch"))
	_guest.defeated.connect(func(_pos: Vector3) -> void: _check(false, "guest emits no defeat"))
	await get_tree().physics_frame
	await get_tree().physics_frame
	_host.start(BASE + Vector3.UP * 0.65, 123)
	_check(_host.global_position.is_equal_approx(BASE), "base snaps to ground and stays at the world origin supplied")
	for _i in 210:
		_host.tick(STEP, {7: {"feet": BASE + Vector3.RIGHT * 13.0, "grounded": true}})
	_check(_host.snapshot().phase == 0 and _host.snapshot().sacs.is_empty(), "distant startup players do not aggro")
	var pinned: Dictionary = {}
	var peak := 0.0
	var saw_lob := false
	var saw_fan := false
	var saw_recovery := false
	var saw_shot_model := false
	var checked_fan_direction := false
	var earliest := _host.snapshot()
	for i in 510:
		_host.tick(STEP, _targets)
		var packet := _host.snapshot()
		var sacs: Array = packet.sacs
		var shots: Array = packet.shots
		_check(sacs.size() <= _host.stats.max_active_sacs and shots.size() <= _host.stats.max_active_shots, "active caps hold")
		saw_lob = saw_lob or packet.phase == 1
		saw_fan = saw_fan or packet.phase == 2
		saw_recovery = saw_recovery or packet.phase == 3
		for row: Array in sacs:
			var pos: Vector3 = row[1]
			peak = maxf(peak, pos.y)
			if row[3]:
				if pinned.has(row[0]):
					_check(pos == pinned[row[0]] and row[2] == Vector3.ZERO, "landed sacs are immobile")
				pinned[row[0]] = pos
		if not checked_fan_direction and packet.phase == 2 and not packet.fan_plan.is_empty():
			checked_fan_direction = true
			var center: Vector3 = packet.fan_plan[0]
			_check(center.dot(Vector3.FORWARD) > 0.95, "main fan aims at the closest target")
			_check(packet.fan_plan.size() > _host.stats.fan_aimed_shots, "fan includes off-angle radial coverage")
		if i % 6 == 0:
			_guest.apply_snapshot(bytes_to_var(var_to_bytes(packet)))
			_guest.tick(STEP, _targets)
			if not shots.is_empty():
				var view := _guest.get_node_or_null("BroodPresentation/Projectiles/Shot_%d" % shots[0][0])
				saw_shot_model = saw_shot_model or (view != null and view.is_visible_in_tree())
	_check(saw_lob and saw_fan and saw_recovery, "there are visible windups and recovery for both attack types")
	_check(peak > 3.0 and not pinned.is_empty(), "sacs travel a real arc and reach the floor")
	_check(not _hatches.is_empty() and _hatches[0][0] in [&"quake_mushroom", &"boar"], "landed sacs produce one supported hatch kind")
	if not _hatches.is_empty():
		_check(absf(_hatches[0][1].y) < 0.01, "hatch signal uses terrain floor position")
	_check(_hits.has(2), "moving barrage collides with and damages the aimed target")
	_check(saw_shot_model, "guest sees a projectile with the stable host ID")
	var latest := _guest.snapshot()
	_guest.apply_snapshot(earliest)
	_check(_guest.snapshot() == latest, "stale snapshots do not roll back guest state")
	_check(not _guest.hit_near(BASE + Vector3.FORWARD * 2, Vector3.BACK, 2.4, 150), "guest cannot do melee damage")
	var first_hatches := _hatches.duplicate(true)
	_hatches.clear()
	_host.start(BASE, 123)
	for _i in 510:
		_host.tick(STEP, _targets)
	_check(_hatches == first_hatches, "same seed and inputs produce identical hatch choices and positions")
	print("[brood] deterministic replay + replication checked")
	_host.start(BASE, 123)
	_hatches.clear()
	var destroyed := 0
	for _i in 250:
		_host.tick(STEP, _targets)
		for row: Array in _host.snapshot().sacs:
			if row[3]:
				var pos: Vector3 = row[1]
				if _host.hit_near(pos + Vector3.FORWARD, Vector3.BACK, 1.1, 25):
					destroyed += 1
	_check(destroyed > 0 and _hatches.is_empty(), "melee can destroy a stationary sac before hatching")
	var melee_feet := BASE + Vector3.RIGHT * 3.0
	_check(not _host.hit_near(melee_feet, Vector3.RIGHT, 2.4, 150), "wrong-facing melee misses")
	_check(_host.hit_near(melee_feet, Vector3.LEFT, 2.4, 25), "melee can reach the visible boss edge")
	_check(_host.snapshot().hp == 125.0, "damage changes owner health")
	_check(_host.hit_near(melee_feet, Vector3.LEFT, 2.4, 125), "boss can be defeated")
	_check(_deaths.size() == 1 and _deaths[0].is_equal_approx(BASE) and not _host.snapshot().alive, "defeat emits once at the world base")
	_guest.apply_snapshot(_host.snapshot())
	_check(not _guest.get_node("BroodBody").visible, "terminal state clears guest boss visuals")
	_host.clear()
	_guest.apply_snapshot({})
	_check(_host.snapshot().is_empty() and _guest.snapshot().is_empty(), "clear leaves no snapshots or active entities")
	# A wall inserted between boss and closest target must absorb the moving bullets.
	_box(BASE + Vector3.FORWARD * 3.0 + Vector3.UP * 1.5, Vector3(8, 3, 0.35))
	await get_tree().physics_frame
	await get_tree().physics_frame
	_hits.clear()
	_host.start(BASE, 123)
	for _i in 450:
		_host.tick(STEP, {2: _targets[2]})
	_check(not _hits.has(2), "terrain blocks barrage damage")
	print("[brood] %s" % ("PASS" if _fails == 0 else "FAIL (%d)" % _fails))
	get_tree().quit(0 if _fails == 0 else 1)


func _box(center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.position = center
	body.add_child(collision)
	_world.add_child(body)


func _check(condition: bool, description: String) -> void:
	if not condition:
		_fails += 1
		push_error("[brood] " + description)
