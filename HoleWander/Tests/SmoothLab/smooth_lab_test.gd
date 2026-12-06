extends Node

const SCENE := preload("res://Tests/SmoothLab/Fixture/smooth_lab.tscn")
const Lab = preload("res://Tests/SmoothLab/Fixture/smooth_lab.gd")
const Terrain = preload("res://Tests/SmoothLab/Fixture/smooth_terrain.gd")
var _lab: Lab
var _failures := 0
var _checks := 0

func _ready() -> void:
	print("[SmoothLab] START")
	_run.call_deferred()

func _run() -> void:
	_lab = SCENE.instantiate() as Lab
	add_child(_lab)
	if _lab.player == null or _lab.terrain == null:
		_check(false, "scene resources must bind before checking physics")
		_finish()
		return
	if not _check(await _wait(func(): return _lab.player.controls_enabled and _lab.player.is_on_floor(), 2000), "native terrain and controller ready"):
		_finish()
		return
	var terrain: Terrain = _lab.terrain
	var p := Vector3(16, 0, 16)
	var before := _surface(p)
	_check(absf(before.y) < 0.6 and absf(_lab.player.global_position.y - before.y) < 0.3, "character lands on the generated smooth surface")
	var origin := p + Vector3.UP * 7.0
	var aim := _lab.aim_surface(origin, Vector3.DOWN, 12.0)
	var target: Vector3 = aim.get("position", Vector3.INF)
	_check(target.is_finite() and target.distance_to(before) < 0.04, "player brush aims at the actual collision surface")
	_check(_sample_slopes(), "native collider has inclined triangles and non-integer surface heights")
	var untouched := _surface(p + Vector3(4, 0, 0))
	var center := Vector3(16, -0.45, 16)
	_check(terrain.carve(center, 2.5, false), "soil brush commits")
	_check(await _wait(func(): return _surface(p).y < before.y - 1.7), "native collider follows carved depression")
	var pit := _surface(p)
	var rim := _surface(p + Vector3(1.6, 0, 0))
	_check(rim.y > pit.y + 0.23 and rim.y < before.y - 0.15, "round excavation has a curved side, not a vertical block wall")
	_check(absf(_surface(p + Vector3(4, 0, 0)).y - untouched.y) < 0.08, "unaffected terrain stays unchanged")
	_check(terrain.fill(center, 2.5), "fill brush commits")
	_check(await _wait(func(): return _surface(p).y > before.y + 1.1), "fill really rebuilds native collision")
	print("[SmoothLab] strata")
	var rock := Vector3i(16, -7, 16)
	var rock_before := terrain.density(rock)
	_check(rock_before < 0.0 and terrain.is_rock(Vector3(rock)), "rock witness starts solid")
	var overlap := Vector3(16, -5, 16)
	for y in [0.8, -1.8, -4.5, -5.0]:
		terrain.carve(Vector3(16, y, 16), 2.5, false)
	_check(await _wait(func(): return _surface(p).y < -5.0), "reproduce the floor left by repeated hand excavation")
	var hand_floor := _surface(p)
	var palette := terrain.get_material_override() as ShaderMaterial
	var visual_seam: float = palette.get_shader_parameter("rock_surface_top")
	print("[SmoothLab] hand floor y=", hand_floor.y, "; shader rock cutoff=", visual_seam)
	_check(terrain.is_rock_surface(hand_floor) and hand_floor.y <= visual_seam, "the blocked hand floor uses full rock color and the rock HUD")
	if DisplayServer.get_name() != "headless" and hand_floor.is_finite():
		var rock_pixel := await _rendered_floor_color(hand_floor)
		print("[SmoothLab] rendered rock color=", rock_pixel)
		_check(rock_pixel.b > rock_pixel.g and rock_pixel.r - rock_pixel.b < 0.10, "actual GPU renders the exposed floor as cool rock, not red-brown soil")
	_check(is_equal_approx(terrain.density(rock), rock_before), "soil brush cannot damage rock even when its edge overlaps")
	_check(terrain.carve(overlap, 2.5, true) and terrain.density(rock) > 0.0, "pick removes the same rock witness")
	print("[SmoothLab] vertical opening")
	for y in [0.8, -2.0, -4.8, -7.5, -9.7]:
		terrain.carve(Vector3(p.x, y, p.z), 2.5, true)
	var cleared := await _wait(func(): return absf(_surface(p).y + 16.5) < 0.1)
	_check(cleared, "through rock exposes the actual platform below, not stale terrain collision")
	if cleared:
		_lab.player.global_position = p + Vector3.UP * 1.0
		_lab.player.velocity = Vector3.ZERO
		_lab.player.reset_physics_interpolation()
		_check(await _wait(func(): return _lab.player.is_on_floor() and absf(_lab.player.global_position.y + 16.5) < 0.15, 2600, false), "player physically descends through the smooth opening")
	_finish()

func _rendered_floor_color(floor: Vector3) -> Color:
	var camera := Camera3D.new()
	_lab.add_child(camera)
	camera.global_position = floor + Vector3.UP * 2.0
	camera.look_at(floor, Vector3.FORWARD)
	camera.make_current()
	var hud := _lab.get_node("HUD") as CanvasLayer
	hud.hide()
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var color := image.get_pixel(image.get_width() / 2, image.get_height() / 2)
	hud.show()
	_lab.player.camera.make_current()
	camera.queue_free()
	return color

func _sample_slopes() -> bool:
	for z in [5.35, 7.45, 9.18, 11.62, 13.38]:
		for x in [13.28, 15.58, 17.42, 19.65]:
			var at := Vector3(x, 0, z)
			var hit := _ray(at)
			var normal: Vector3 = hit.get("normal", Vector3.UP)
			var point: Vector3 = hit.get("position", Vector3.INF)
			if point.is_finite() and absf(point.y - roundf(point.y)) > 0.07 and normal.y > 0.55 and normal.y < 0.98:
				return true
	return false

func _surface(at: Vector3) -> Vector3:
	return _ray(at).get("position", Vector3.INF)

func _ray(at: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 13.0, at + Vector3.DOWN * 20.0, 1)
	return _lab.get_world_3d().direct_space_state.intersect_ray(query)

func _wait(predicate: Callable, frames := 650, native_worker := true) -> bool:
	for frame in frames:
		if predicate.call():
			return true
		await get_tree().process_frame
		if native_worker and frame % 3 == 0:
			OS.delay_msec(2) # native workers need wall time even with fixed simulation FPS
	return false

func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("[SmoothLab] FAIL: " + label)
	return condition

func _finish() -> void:
	print("[SmoothLab] %s · %d checks, %d failed" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	get_tree().quit(0 if _failures == 0 else 1)
