extends Node3D
const LAB = preload("res://Tests/Streaming/Fixtures/streaming_lab.tscn")

func _ready() -> void:
	print("[StreamLanding] START")
	_run.call_deferred()

func _run() -> void:
	var lab := LAB.instantiate()
	add_child(lab)
	var body := lab.get_node("Player") as CharacterBody3D
	var site := Vector3(-68, 0, 68)
	body.global_position = site + Vector3.UP * 10.0
	var prepared := false
	for frame in 1100:
		if lab._ready_at(0, site, 8.0):
			prepared = true
			break
		await get_tree().process_frame
		if frame % 3 == 0:
			OS.delay_msec(2)
	if not prepared:
		_finish(false, "streamed destination did not prepare")
		return
	var lower: VoxelTerrain = lab.layers[1]
	var upper: VoxelTerrain = lab.layers[0]
	var lower_y: float = lower.call("height_at", site.x, site.z) - 72.0
	var top_y: float = upper.call("height_at", site.x, site.z)
	if lab.landing_ready(site):
		_finish(false, "surface exploration unexpectedly loaded lower terrain")
		return
	# First dig down only to the lip. The player must trigger prewarm by depth,
	# and the lower collider must actually exist before completing the shaft.
	for y in range(ceili(top_y), -16, -2):
		upper.call("edit_brush", Vector3(site.x, y, site.z), 2.8, false)
	body.global_position = site + Vector3.DOWN * 13.0
	body.velocity = Vector3.ZERO
	prepared = false
	for frame in 1200:
		if lab.landing_ready(site):
			prepared = true
			break
		await get_tree().process_frame
		if frame % 3 == 0:
			OS.delay_msec(2)
	if not prepared:
		_finish(false, "lower collision did not preload at the lip")
		return
	for y in range(-16, -26, -2):
		upper.call("edit_brush", Vector3(site.x, y, site.z), 2.8, true)
	var clear := false
	for frame in 1000:
		var hit: Dictionary = lab._ray(site + Vector3.UP * 12.0, site - Vector3.UP * 90.0)
		if not hit.is_empty() and absf(hit.position.y - lower_y) < 0.8:
			clear = true
			break
		await get_tree().process_frame
		if frame % 3 == 0:
			OS.delay_msec(2)
	if not clear:
		_finish(false, "shaft collider never opened")
		return
	body.global_position = site + Vector3.DOWN * 13.0
	body.velocity = Vector3.ZERO
	var seen_midair := false
	for frame in 260:
		await get_tree().physics_frame
		if body.global_position.y < -24.0 and body.global_position.y > -65.0:
			seen_midair = seen_midair or not body.is_on_floor()
		if body.is_on_floor() and absf(body.global_position.y - lower_y) < 0.8:
			_finish(seen_midair and absf(body.global_position.x - site.x) < 0.1, "continuous fall to streamed lower collider")
			return
	_finish(false, "did not land on preloaded lower ground")

func _finish(ok: bool, context: String) -> void:
	print("[StreamLanding] ", "PASS" if ok else "FAIL", ": ", context)
	get_tree().quit(0 if ok else 1)
