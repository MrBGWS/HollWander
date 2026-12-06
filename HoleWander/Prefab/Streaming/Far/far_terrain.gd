extends Node3D
## Visual-only heightfield. Attach as an identity-transform child of the terrain
## origin and pass that origin's local viewer position to update_center().

const RING_SHADER := preload("res://Prefab/Streaming/Far/far_terrain.gdshader")
const TILE_SIZE := 32
const SAMPLE_STEP := 4
const NEAR_RADIUS := 48.0
const OUTER_RADIUS := 128.0
const TILES_PER_FRAME := 2
const REFRESH_DISTANCE := 4.0
const QUADS := TILE_SIZE / SAMPLE_STEP
const VERTICES_PER_SIDE := QUADS + 1
const PADDED_SIDE := VERTICES_PER_SIDE + 2

## Match the near terrain tint and keep coarse triangles below it in the overlap.
var ground_color := Color("728857")
var overlap_drop := 0.0
var near_radius := NEAR_RADIUS
var _generator: Resource
var _material := ShaderMaterial.new()
var _center := Vector2.ZERO
var _has_center := false
var _queue_center := Vector2.ZERO
var _has_queue_center := false
var _tiles: Dictionary[Vector2i, MeshInstance3D] = {}
var _pending: Array[Vector2i] = []


func _ready() -> void:
	set_process(not _pending.is_empty())


## Supply a configured, deterministic Resource with height_at(x: float, z: float) -> float.
## Calling again rebuilds tiles for the new generator. Pass null to clear the module.
func configure(generator: Resource) -> void:
	for tile: Vector2i in _tiles:
		_unload_tile(tile)
	_tiles.clear()
	_pending.clear()
	_has_queue_center = false
	_generator = null
	set_process(false)
	if generator == null:
		return
	if not generator.has_method(&"height_at"):
		push_error("FarTerrain requires a Resource exposing height_at(x, z).")
		return
	_generator = generator
	_material.shader = RING_SHADER
	_material.set_shader_parameter(&"near_radius", near_radius)
	_material.set_shader_parameter(&"ground_color", ground_color)
	_material.set_shader_parameter(&"overlap_drop", overlap_drop)
	_material.set_shader_parameter(&"outer_radius", OUTER_RADIUS)
	if _has_center:
		_apply_center()


## X/Z are terrain-origin relative; Y is intentionally ignored.
func update_center(world_local: Vector3) -> void:
	var center := Vector2(world_local.x, world_local.z)
	if not center.is_finite() or (_has_center and center == _center):
		return
	_center = center
	_has_center = true
	if _generator != null:
		_apply_center()


func _apply_center() -> void:
	_material.set_shader_parameter(&"center_xz", _center)
	if not _has_queue_center or _queue_center.distance_squared_to(_center) >= REFRESH_DISTANCE * REFRESH_DISTANCE:
		_refresh_queue()


func _refresh_queue() -> void:
	_queue_center = _center
	_has_queue_center = true
	# A small residency margin covers movement between queue refreshes. The shader
	# still clips against the exact center and unpadded radii on every frame.
	var outer := OUTER_RADIUS + REFRESH_DISTANCE
	var inner := near_radius - REFRESH_DISTANCE
	var extent := Vector2.ONE * outer
	var first := _tile_coord(_center - extent)
	var last := _tile_coord(_center + extent)
	var desired: Dictionary[Vector2i, float] = {}
	for z in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var key := Vector2i(x, z)
			var min_offset := Vector2(key) * TILE_SIZE - _center
			var max_offset := min_offset + Vector2.ONE * TILE_SIZE
			var closest := Vector2.ZERO.clamp(min_offset, max_offset)
			var furthest := Vector2(
				maxf(absf(min_offset.x), absf(max_offset.x)),
				maxf(absf(min_offset.y), absf(max_offset.y)))
			var distance_squared := closest.length_squared()
			if distance_squared <= outer * outer and furthest.length_squared() >= inner * inner:
				desired[key] = distance_squared

	for key: Vector2i in _tiles.keys():
		if not desired.has(key):
			_unload_tile(key)
			_tiles.erase(key)
	_pending.clear()
	for key: Vector2i in desired:
		if not _tiles.has(key):
			_pending.append(key)
	# Reverse order so pop_back() gives the closest tile in constant time.
	_pending.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return desired[a] > desired[b])
	set_process(not _pending.is_empty())


func _process(_delta: float) -> void:
	for i in mini(TILES_PER_FRAME, _pending.size()):
		var key: Vector2i = _pending.pop_back()
		_build_tile(key)
	if _pending.is_empty():
		set_process(false)


func _build_tile(key: Vector2i) -> void:
	var origin := Vector2(key) * TILE_SIZE
	# One extra sample outside each edge makes both heights and central-difference
	# normals identical on tile seams, including seams at negative coordinates.
	var heights := PackedFloat32Array()
	heights.resize(PADDED_SIDE * PADDED_SIDE)
	for z in PADDED_SIDE:
		for x in PADDED_SIDE:
			heights[z * PADDED_SIDE + x] = _generator.call(&"height_at",
				origin.x + (x - 1) * SAMPLE_STEP, origin.y + (z - 1) * SAMPLE_STEP)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var coords := PackedVector2Array()
	var indices := PackedInt32Array()
	for z in VERTICES_PER_SIDE:
		for x in VERTICES_PER_SIDE:
			var index := (z + 1) * PADDED_SIDE + x + 1
			var xz := Vector2(x, z) * SAMPLE_STEP
			vertices.append(Vector3(xz.x, heights[index], xz.y))
			normals.append(Vector3(
				heights[index - 1] - heights[index + 1],
				2.0 * SAMPLE_STEP,
				heights[index - PADDED_SIDE] - heights[index + PADDED_SIDE]).normalized())
			coords.append(origin + xz)
	for z in QUADS:
		for x in QUADS:
			var a := z * VERTICES_PER_SIDE + x
			var c := a + VERTICES_PER_SIDE
			# Godot uses clockwise winding for the visible top face.
			indices.append_array([a, a + 1, c, a + 1, c + 1, c])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = coords
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _material)
	var node := MeshInstance3D.new()
	node.position = Vector3(origin.x, 0.0, origin.y)
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tiles[key] = node
	add_child(node)


func _unload_tile(key: Vector2i) -> void:
	var tile := _tiles[key]
	remove_child(tile)
	tile.queue_free()


static func _tile_coord(point: Vector2) -> Vector2i:
	return Vector2i(floori(point.x / TILE_SIZE), floori(point.y / TILE_SIZE))
