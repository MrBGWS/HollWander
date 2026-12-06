extends Node
## Run with --path <project> --scene res://Tests/Streaming/test_far_terrain.tscn
## Use --headless --fixed-fps 1000 for mesh checks only; omit both for the GL pixel probe.

const FarTerrain := preload("res://Prefab/Streaming/Far/far_terrain.gd")

class TestHeight extends Resource:
	var calls := 0
	var flat := false

	func height_at(x: float, z: float) -> float:
		calls += 1
		return 0.0 if flat else x * 0.05 + z * z * 0.0005

var _failures := 0


func _ready() -> void:
	print("[far terrain] started")
	_run.call_deferred()


func _run() -> void:
	var far := FarTerrain.new()
	var height := TestHeight.new()
	far.update_center(Vector3.ZERO) # Supported before configure() and entering the tree.
	far.configure(height)
	add_child(far)
	_expect(height.calls == 0 and far.get_child_count() == 0, "configure only queues work")
	var previous_count := 0
	for frame in 60:
		await get_tree().process_frame
		var count := far.get_child_count()
		_expect(count >= previous_count and count - previous_count <= 2, "at most two builds per frame")
		previous_count = count
	_expect(previous_count > 0 and previous_count <= 100 and not far.is_processing(), "bounded resident set; queue drains")
	_expect(height.calls == previous_count * 121, "81 grid samples plus a one-sample normal border")
	for node: Node in far.get_children():
		_expect(node is MeshInstance3D and node.get_child_count() == 0, "visual-only tile, no physics nodes")

	var west := _tile_at(far, Vector3(-32.0, 0.0, 64.0))
	var east := _tile_at(far, Vector3(0.0, 0.0, 64.0))
	_expect(west != null and east != null, "tiles straddle the origin")
	if west != null and east != null:
		var left: Array = west.mesh.surface_get_arrays(0)
		var right: Array = east.mesh.surface_get_arrays(0)
		_expect(left[Mesh.ARRAY_VERTEX].size() == 81 and left[Mesh.ARRAY_INDEX].size() == 384, "32m tile sampled at 4m intervals")
		for row in 9:
			var l := row * 9 + 8
			var r := row * 9
			_expect(left[Mesh.ARRAY_VERTEX][l] + west.position == right[Mesh.ARRAY_VERTEX][r] + east.position, "shared seam height")
			_expect(left[Mesh.ARRAY_NORMAL][l].is_equal_approx(right[Mesh.ARRAY_NORMAL][r]), "shared seam normal")
		_expect(is_equal_approx(left[Mesh.ARRAY_VERTEX][0].y, height.height_at(-32.0, 64.0)), "generator gets origin-relative sample coordinates")
		far.update_center(Vector3(1.0, 100.0, -1.0))
		var mat := west.mesh.surface_get_material(0) as ShaderMaterial
		_expect(mat.get_shader_parameter(&"center_xz") == Vector2(1.0, -1.0), "exact center updates without moving viewer Y into fade")
		_expect(far.get_child_count() == previous_count and not far.is_processing(), "sub-threshold move does not churn tiles")

	far.update_center(Vector3(1000.0, 0.0, 1000.0))
	_expect(far.get_child_count() == 0 and far.is_processing(), "teleport removes stale resident meshes")
	far.update_center(Vector3(-1000.0, 0.0, -1000.0))
	for frame in 5:
		await get_tree().process_frame
	_expect(far.get_child_count() > 0, "teleport queues replacement meshes")
	for node: MeshInstance3D in far.get_children():
		_expect(node.position.x < -800.0 and node.position.z < -800.0, "superseded queue does not build stale meshes")
	far.configure(null)
	_expect(far.get_child_count() == 0 and not far.is_processing(), "clearing generator cancels pending work")
	far.queue_free()

	if DisplayServer.get_name() != "headless":
		await _probe_pixels()
	print("[far terrain] %s (%d failures)" % ["PASS" if _failures == 0 else "FAIL", _failures])
	get_tree().quit(0 if _failures == 0 else 1)


func _probe_pixels() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(320, 320)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 320.0
	camera.position = Vector3(0.0, 200.0, 0.0)
	camera.rotation_degrees.x = -90.0
	camera.current = true
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color.BLACK
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color.WHITE
	viewport.add_child(camera)
	var far := FarTerrain.new()
	var height := TestHeight.new()
	height.flat = true
	far.configure(height)
	far.update_center(Vector3.ZERO)
	viewport.add_child(far)
	for frame in 60:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	_expect(image != null and not image.is_empty(), "GL viewport returns rendered pixels")
	if image != null and not image.is_empty():
		_expect(_coverage(image, camera, 40.0) == 0, "near terrain aperture is empty")
		var near_cover := _coverage(image, camera, 54.0)
		_expect(near_cover > 0 and near_cover < 16, "near edge is partially covered")
		_expect(_coverage(image, camera, 80.0) == 16, "interior terrain is fully covered and front-facing")
		var outer_cover := _coverage(image, camera, 120.0)
		_expect(outer_cover > 0 and outer_cover < 16, "outer edge is partially covered")
		_expect(_coverage(image, camera, 134.0) == 0, "outside outer radius is empty")
	viewport.queue_free()


func _coverage(image: Image, camera: Camera3D, x: float) -> int:
	var pixel := Vector2i(camera.unproject_position(Vector3(x, 0.0, 0.0)))
	var count := 0
	for dy in range(-2, 2):
		for dx in range(-2, 2):
			if image.get_pixel(pixel.x + dx, pixel.y + dy).g > 0.04:
				count += 1
	return count


func _tile_at(far: Node3D, position: Vector3) -> MeshInstance3D:
	for node: MeshInstance3D in far.get_children():
		if node.position == position:
			return node
	return null


func _expect(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		push_error("[far terrain] " + description)
