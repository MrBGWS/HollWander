extends Node
## Real-render probe. See README.md for launch command and interpretation.

const RINGS := [16.0, 44.0, 53.0, 62.0, 82.0, 96.0, 109.0, 121.0, 134.0, 148.0]
const ANGLES := [-27.0, -18.0, -9.0, 0.0, 9.0, 18.0, 27.0]
const OUTPUT := "user://streaming_visual_probe"
const READY_TIMEOUT_MS := 15000
const OUTER_RADIUS := 128
const SKY_EPSILON := 0.025

@onready var _lab := $StreamingLab
var _near: VoxelTerrain
var _far: Node3D
var _camera: Camera3D
var _environment: Environment
var _failures := 0


func _ready() -> void:
	print("[streaming visual] started")
	_run.call_deferred()


func _run() -> void:
	var method := RenderingServer.get_current_rendering_method()
	var driver := RenderingServer.get_current_rendering_driver_name()
	print("[streaming visual] display=%s method=%s driver=%s GPU=%s" % [
		DisplayServer.get_name(), method, driver, RenderingServer.get_video_adapter_name()])
	if DisplayServer.get_name() == "headless" or method != "gl_compatibility" or not driver.begins_with("opengl"):
		_expect(false, "requires a real OpenGL Compatibility window, not dummy/headless")
		_finish()
		return
	get_tree().create_timer(40.0).timeout.connect(_on_watchdog_timeout)
	if not _lab._viewers_ready or _lab.layers.is_empty() or _lab.far_layers.is_empty():
		_expect(false, "StreamingLab did not initialize both near and far terrain")
		_finish()
		return
	_near = _lab.layers[0]
	_far = _lab.far_layers[0]
	_environment = $StreamingLab/Environment.environment.duplicate()
	$StreamingLab/Environment.environment = _environment
	_expect(_environment.fog_enabled, "production environment starts with fog enabled")
	_lab.get_node("UI").hide()
	# Hold the player at each site; the real StreamingLab physics update still
	# drives near viewers, far center and the spawn readiness check.
	_lab.player.set_physics_process(false)
	_lab.player.set_process_unhandled_input(false)
	_camera = Camera3D.new()
	_camera.fov = _lab.player.camera.fov
	_camera.far = _lab.player.camera.far
	_lab.add_child(_camera)
	_camera.make_current()
	var output_path := ProjectSettings.globalize_path(OUTPUT)
	_expect(DirAccess.make_dir_recursive_absolute(output_path) == OK, "capture directory is writable")
	print("[streaming visual] captures: ", output_path)
	var boundary := float(_near.get_mesh_block_size())
	for side in [-1.0, 1.0]:
		var x := boundary + float(side) * 2.5
		var z := 4.0
		var label := "before" if side < 0.0 else "after"
		await _probe_site(label, Vector3(x, _height(x, z), z))
	_finish()


func _probe_site(label: String, ground: Vector3) -> void:
	_lab.player.controls_enabled = false
	_lab.player.global_position = ground + Vector3.UP * 0.5
	_camera.global_position = ground + Vector3.UP * 7.5
	_camera.rotation_degrees.x = -4.0
	print("[streaming visual] %s: viewer=%s camera=%s waiting for native mesh/data and far tiles" % [
		label, _lab.player.global_position, _camera.global_position])
	var deadline := Time.get_ticks_msec() + READY_TIMEOUT_MS
	var ready := false
	while Time.get_ticks_msec() < deadline:
		await get_tree().physics_frame
		ready = _lab.player.controls_enabled and _far.is_visible_in_tree() \
			and _far.get_child_count() > 0 and not _far.is_processing()
		for point in [Vector3.ZERO, Vector3(0.0, 0.0, -48.0), Vector3(-20.0, 0.0, -44.0), Vector3(20.0, 0.0, -44.0)]:
			ready = ready and bool(_near.call("area_ready", ground + point, 6.0))
		if ready:
			break
	if not ready:
		_expect(false, "%s: native area/far queue not ready before timeout" % label)
		return
	print("[streaming visual] %s: ready, %d far tiles" % [label, _far.get_child_count()])

	# First capture is the untouched production fog, distance and geometry.
	var combined := await _capture(label + "_production")
	_environment.fog_enabled = false
	# Lengthen the diagnostic camera only, so the production ring shader's
	# radial cutoff can be distinguished from camera far-plane clipping.
	_camera.far = 180.0
	var far_plus_near := await _capture(label + "_no_fog")
	_far.hide()
	var near_only := await _capture(label + "_no_fog_near_only")
	_far.show()
	_environment.fog_enabled = true
	_camera.far = _lab.player.camera.far
	if combined == null or far_plus_near == null or near_only == null:
		return
	var sky := combined.get_pixel(10, 10)
	_expect(_distance(sky, far_plus_near.get_pixel(10, 10)) < SKY_EPSILON, "%s: sky reference is stable" % label)
	print("[streaming visual] viewport rect=%s image size=%s camera fov=%s" % [get_viewport().get_visible_rect(), combined.get_size(), _camera.fov])
	var by_radius := {}
	for radius in RINGS:
		var row := _sample_ring(ground, radius, sky, combined, far_plus_near, near_only)
		by_radius[radius] = row
		print("[streaming visual] %s %5.1fm production=%2d/%d no_fog=%2d/%d near_only=%2d/%d contrast(no_fog->production)=%.3f->%.3f" % [
			label, radius, row.production, row.count, row.no_fog, row.count, row.near_only, row.count, row.no_fog_contrast, row.production_contrast])
	for radius in [16.0, 44.0, 53.0, 62.0]:
		var row: Dictionary = by_radius[radius]
		_expect(row.count > 0 and row.production >= 0.85 * row.count, "%s %.0fm: near/handoff ground coverage" % [label, radius])
	for radius in [82.0, 96.0]:
		var row: Dictionary = by_radius[radius]
		_expect(row.count > 0 and row.production >= 0.8 * row.count and row.no_fog - row.near_only >= 0.5 * row.count,
			"%s %.0fm: the combined render covers ground that is missing without far tiles" % [label, radius])
	var fogged: Dictionary = by_radius[109.0]
	_expect(fogged.no_fog >= 0.8 * fogged.count and fogged.no_fog_contrast > 0.08 \
		and fogged.production_contrast < fogged.no_fog_contrast * 0.7, "%s: production fog reduces distant ground contrast" % label)
	var taper: Dictionary = by_radius[121.0]
	_expect(taper.count > 0 and taper.no_fog > 0 and taper.no_fog < taper.count * 0.85,
		"%s: outer fade leaves partial ground coverage even without fog" % label)
	for radius in [134.0, 148.0]:
		var row: Dictionary = by_radius[radius]
		_expect(row.count > 0 and row.no_fog <= 0.1 * row.count, "%s %.0fm: no ground beyond far cutoff, even without fog or camera clipping" % [label, radius])


func _capture(stem: String) -> Image:
	# Allow visibility/environment changes to reach the renderer, then read back
	# the just-drawn real frame rather than trusting a process-frame callback.
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		_expect(false, stem + ": no framebuffer image")
		return null
	_expect(image.save_png("%s/%s.png" % [OUTPUT, stem]) == OK, stem + ": capture saved")
	return image


func _sample_ring(ground: Vector3, radius: float, sky: Color, production: Image, no_fog: Image, near_only: Image) -> Dictionary:
	var row := {"count": 0, "production": 0, "no_fog": 0, "near_only": 0, "production_contrast": 0.0, "no_fog_contrast": 0.0}
	# canvas_items stretch makes camera projections logical, not framebuffer pixels.
	var screen_scale := Vector2(production.get_size()) / get_viewport().get_visible_rect().size
	for angle: float in ANGLES:
		var heading := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(angle))
		var target := ground + heading * radius
		target.y = _height(target.x, target.z)
		if radius > OUTER_RADIUS and not _cutoff_ray_clear(target):
			continue
		var pixel := Vector2i(_camera.unproject_position(target) * screen_scale)
		if not Rect2i(Vector2i.ONE, production.get_size() - Vector2i.ONE * 2).has_point(pixel):
			continue
		for offset in [Vector2i(-1, 0), Vector2i.ZERO, Vector2i(1, 0)]:
			var p: Vector2i = pixel + offset
			var on := _distance(production.get_pixelv(p), sky)
			var off := _distance(no_fog.get_pixelv(p), sky)
			row.count += 1
			row.production += int(on > SKY_EPSILON)
			row.no_fog += int(off > SKY_EPSILON)
			row.near_only += int(_distance(near_only.get_pixelv(p), sky) > SKY_EPSILON)
			row.production_contrast += on
			row.no_fog_contrast += off
	row.production_contrast /= max(1, row.count)
	row.no_fog_contrast /= max(1, row.count)
	return row


# A projected out-of-range point can appear green if the same sightline hits a
# closer hill. Reject those rays conservatively using the shared height sampler.
func _cutoff_ray_clear(target: Vector3) -> bool:
	var eye := _camera.global_position
	var delta := target - eye
	var length := Vector2(delta.x, delta.z).length()
	for meters in range(2, OUTER_RADIUS + 1, 2):
		var point := eye + delta * (float(meters) / length)
		if point.y <= _height(point.x, point.z) + 0.18:
			return false
	return true


func _height(x: float, z: float) -> float:
	return float(_near.call("height_at", x, z))


func _distance(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


func _expect(ok: bool, text: String) -> void:
	if not ok:
		_failures += 1
		push_error("[streaming visual] " + text)


func _on_watchdog_timeout() -> void:
	_expect(false, "timed out waiting for the render probe")
	_finish()


func _finish() -> void:
	print("[streaming visual] %s (%d failures)" % ["PASS" if _failures == 0 else "FAIL", _failures])
	get_tree().quit(0 if _failures == 0 else 1)
