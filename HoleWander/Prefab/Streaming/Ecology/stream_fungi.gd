extends Node3D
## One layer of streamed mushroom trees. Mount at identity under StreamTerrain.
## The caller supplies layer-local interest and authoritative sparse state; this
## node never creates network messages or mutates the harvest ledger.

const MushroomTree := preload("res://Prefab/Prototype/Ecology/mushroom_tree.gd")
const Terrain := preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const COLUMN_SIZE := 32.0
const DEFAULT_RADIUS := 40.0
const DEFAULT_BUDGET := 4
const UPPER_CLEARING := Vector2(16.0, 20.0)
const UPPER_CLEARING_RADIUS := 9.0
const GROUND_TOLERANCE := 0.75
const FOOT_SINK := 0.12
const TREE_META := &"stream_tree"

var radius := DEFAULT_RADIUS
var budget := DEFAULT_BUDGET
var reserved_clearings: Array[Vector3] = [] # x, z, radius in layer-local space
var _terrain: Terrain
var _seed: int
var _depth: int
var _columns: Dictionary[Vector2i, Array] = {}
var _state: Dictionary[Vector3i, Dictionary] = {}
var _trees: Dictionary[Vector3i, MushroomTree] = {}
var _drops: Dictionary[Vector3i, Node3D] = {}
var _cursor := 0


## Configure before adding this node as an identity child of terrain.
func configure(terrain: Terrain, world_seed: int, depth: int, interest_radius: float = DEFAULT_RADIUS, work_budget: int = DEFAULT_BUDGET) -> void:
	if is_inside_tree() or _terrain != null or terrain == null:
		push_error("StreamFungi.configure() requires a terrain and must run once before entering the tree.")
		return
	_terrain = terrain
	_seed = world_seed
	_depth = depth
	radius = interest_radius
	budget = work_budget


static func column_at(point: Vector3) -> Vector2i:
	return Vector2i(floori(point.x / COLUMN_SIZE), floori(point.z / COLUMN_SIZE))


## Pure seeded specs, not including runtime support or harvest state. An ID's Y
## is its fixed slot, not a height or a layer index. Skipped slots are never reused.
func column_specs(column: Vector2i) -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	if not is_instance_valid(_terrain) or not _column_in_bounds(column):
		return specs
	var rng := RandomNumberGenerator.new()
	for slot: int in 4:
		rng.seed = _seed ^ (_depth * 104729) ^ (column.x * 73856093) ^ (column.y * 19349663) ^ (slot * 83492791)
		var offset := Vector2(8.0 + 16.0 * (slot % 2), 8.0 + 16.0 * (slot >> 1))
		var site := Vector2(column) * COLUMN_SIZE + offset
		site += Vector2(rng.randf_range(-2.25, 2.25), rng.randf_range(-2.25, 2.25))
		if (_depth <= 1 and site.distance_squared_to(UPPER_CLEARING) < UPPER_CLEARING_RADIUS ** 2) \
				or (_depth > 1 and rng.randf() < 0.32):
			continue
		var reserved := false
		for clearing in reserved_clearings:
			if site.distance_squared_to(Vector2(clearing.x, clearing.y)) < clearing.z * clearing.z:
				reserved = true
				break
		if reserved:
			continue
		var surface := _terrain.height_at(site.x, site.y)
		if not is_finite(surface):
			continue
		specs.append({
			"id": Vector3i(column.x, slot, column.y),
			"foot": Vector3(site.x, surface - FOOT_SINK, site.y),
			"height": rng.randf_range(3.5, 6.0) if _depth <= 1 else rng.randf_range(2.3, 4.0),
			"radius": rng.randf_range(0.37, 0.62),
			"yaw": rng.randf_range(0.0, TAU),
			"color": rng.randf(),
		})
	return specs


## Call on the physics tick after updating native terrain viewers. Empty interest
## deactivates everything immediately. Budget caps native support checks per call;
## a rotating cursor retries unloaded and edited sites without starving others.
func update_interest(local_centers: Array) -> void:
	if not is_instance_valid(_terrain) or not _terrain.is_inside_tree() or get_parent() != _terrain:
		return
	var centers: Array[Vector2] = []
	var wanted_columns: Dictionary[Vector2i, bool] = {}
	var reach := clampf(radius, 0.0, float(Terrain.NEAR_VIEW_LIMIT)) if is_finite(radius) else 0.0
	if reach > 0.0:
		for value: Variant in local_centers:
			if not value is Vector3 or not value.is_finite():
				continue
			var center := Vector2(value.x, value.z)
			if maxf(absf(center.x), absf(center.y)) > Terrain.WORLD_RADIUS + reach:
				continue
			centers.append(center)
			var first := Vector2i(((center - Vector2.ONE * reach) / COLUMN_SIZE).floor())
			var last := Vector2i(((center + Vector2.ONE * reach) / COLUMN_SIZE).floor())
			for z: int in range(first.y, last.y + 1):
				for x: int in range(first.x, last.x + 1):
					var column := Vector2i(x, z)
					if _column_in_bounds(column):
						wanted_columns[column] = true
	for column: Vector2i in _columns.keys():
		if not wanted_columns.has(column):
			_columns.erase(column)
	for column: Vector2i in wanted_columns:
		if not _columns.has(column):
			_columns[column] = column_specs(column)
	var candidates: Array[Dictionary] = []
	var wanted: Dictionary[Vector3i, bool] = {}
	for specs: Array in _columns.values():
		for spec: Dictionary in specs:
			var entry: Dictionary = _state.get(spec.id, {})
			if entry.get("hp", 1) == 0 and entry.get("drop", 0) == 0:
				continue
			var foot: Vector3 = entry.get("foot", spec.foot) if entry.get("hp", 1) == 0 else spec.foot
			var site := Vector2(foot.x, foot.z)
			for center: Vector2 in centers:
				if site.distance_squared_to(center) <= reach * reach:
					wanted[spec.id] = true
					candidates.append(spec)
					break
	for id: Vector3i in _trees.keys():
		if not wanted.has(id):
			_remove_tree(id)
	for id: Vector3i in _drops.keys():
		if not wanted.has(id):
			_remove_drop(id)
	if candidates.is_empty():
		_cursor = 0
		return
	_cursor %= candidates.size()
	for i: int in mini(maxi(0, budget), candidates.size()):
		_refresh_site(candidates[_cursor])
		_cursor = (_cursor + 1) % candidates.size()


func resident_tree(id: Vector3i) -> MushroomTree:
	var tree: MushroomTree = _trees.get(id)
	return tree if is_instance_valid(tree) and not tree.is_queued_for_deletion() else null


func resident_drop(id: Vector3i) -> Node3D:
	var drop: Node3D = _drops.get(id)
	return drop if is_instance_valid(drop) and not drop.is_queued_for_deletion() else null


func tree_id(collider: Object) -> Variant:
	if not is_instance_valid(collider) or not collider.has_meta(TREE_META):
		return null
	var id: Variant = collider.get_meta(TREE_META)
	return id if id is Vector3i and resident_tree(id) == collider else null


## Cache a host ledger entry even when its column is unloaded. Revisions are
## strictly increasing; zero-HP/zero-drop entries are persistent tombstones.
func apply_state(id: Vector3i, entry: Dictionary, away := Vector3.ZERO) -> bool:
	var hp: Variant = entry.get("hp")
	var drop: Variant = entry.get("drop")
	var rev: Variant = entry.get("revision")
	var foot: Variant = entry.get("foot")
	if not hp is int or not drop is int or not rev is int or not foot is Vector3 or not foot.is_finite():
		return false
	if hp < 0 or hp > (4 if _depth <= 1 else 3) or drop < 0 or (hp > 0 and drop > 0):
		return false
	var old: Dictionary = _state.get(id, {})
	if rev <= old.get("revision", 0) or not _valid_foot(id, foot):
		return false
	_state[id] = {"hp": hp, "drop": drop, "revision": rev, "foot": foot}
	if hp == 0:
		_remove_tree(id)
	else:
		var tree := resident_tree(id)
		if tree != null:
			tree.update_hp(hp, away)
	if drop == 0 or old.get("foot") != foot:
		_remove_drop(id)
	return true


func sparse_state() -> Dictionary:
	return _state.duplicate(true)


func _valid_foot(id: Vector3i, foot: Vector3) -> bool:
	for spec: Dictionary in column_specs(Vector2i(id.x, id.z)):
		var seeded: Vector3 = spec.foot
		if spec.id == id and Vector2(seeded.x, seeded.z).distance_squared_to(Vector2(foot.x, foot.z)) < 0.01 \
				and absf(seeded.y - foot.y) <= GROUND_TOLERANCE:
			return true
	return false


func _refresh_site(spec: Dictionary) -> void:
	var id: Vector3i = spec.id
	var state: Dictionary = _state.get(id, {})
	var hp: int = state.get("hp", 4 if _depth <= 1 else 3)
	if hp == 0 and state.get("drop", 0) <= 0:
		_remove_tree(id)
		_remove_drop(id)
		return
	var expected: Vector3 = state.foot if hp == 0 else spec.foot
	var ground := _ground_at(expected + Vector3.UP * FOOT_SINK)
	if not ground.is_finite():
		_remove_tree(id)
		_remove_drop(id)
		return
	if hp == 0:
		if resident_drop(id) == null:
			_spawn_drop(id, ground)
		return
	var tree := resident_tree(id)
	if tree != null:
		# Keep the exact ledger foot stable while this tree is resident. A nearby
		# patch can still invalidate it if its original base is left unsupported.
		if absf(tree.position.y + FOOT_SINK - ground.y) > GROUND_TOLERANCE:
			_remove_tree(id)
		return
	var placed := spec.duplicate()
	placed.foot = ground - Vector3.UP * FOOT_SINK
	tree = MushroomTree.new()
	tree.name = "Tree_%d_%d_%d" % [id.x, id.y, id.z]
	tree.set_meta(TREE_META, id)
	var upper := _depth <= 1
	tree.configure(placed, upper, Color("75424f") if upper else Color("2f5369"),
		Color("bc765d") if upper else Color("62928a"))
	tree.update_hp(hp, Vector3.ZERO)
	_trees[id] = tree
	add_child(tree)


func _ground_at(expected: Vector3) -> Vector3:
	var at := _terrain.to_global(expected)
	if not _terrain.area_ready(at, 1.5):
		return Vector3.INF
	# Reject stale collision immediately when newly committed SDF at the base
	# has already become air, even if the native mesh is still being replaced.
	if not (_terrain.density_at(_terrain.to_global(expected - Vector3.UP * 0.75)) <= 0.0):
		return Vector3.INF
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 1.0, at - Vector3.UP * GROUND_TOLERANCE, 1)
	var skips: Array[RID] = []
	var space := get_world_3d().direct_space_state
	for i: int in 8:
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		if hit.collider == _terrain:
			var local_hit := _terrain.to_local(hit.position)
			if hit.normal.y >= 0.65 and absf(local_hit.y - expected.y) <= GROUND_TOLERANCE:
				return local_hit
			break
		# A tree, player, or prop at the site must not count as native ground.
		skips.append(hit.rid)
		query.exclude = skips
	return Vector3.INF


func _spawn_drop(id: Vector3i, ground: Vector3) -> void:
	var pickup := Node3D.new()
	pickup.name = "Wood_%d_%d_%d" % [id.x, id.y, id.z]
	pickup.position = ground
	pickup.set_meta(&"stream_drop", id)
	var log_mesh := CylinderMesh.new()
	log_mesh.top_radius = 0.13
	log_mesh.bottom_radius = 0.16
	log_mesh.height = 0.72
	log_mesh.radial_segments = 8
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("daa375")
	material.roughness = 0.9
	log_mesh.material = material
	for i: int in 3:
		var log_visual := MeshInstance3D.new()
		log_visual.mesh = log_mesh
		log_visual.rotation = Vector3(0.0, 0.25 * i, PI * 0.5)
		log_visual.position = Vector3(0.0, 0.16 if i < 2 else 0.36, 0.24 * (i % 2) - 0.12 if i < 2 else 0.0)
		pickup.add_child(log_visual)
	_drops[id] = pickup
	add_child(pickup)


func _remove_tree(id: Vector3i) -> void:
	var tree: MushroomTree = _trees.get(id)
	_trees.erase(id)
	if is_instance_valid(tree):
		tree.remove_meta(TREE_META)
		_retire(tree)


func _remove_drop(id: Vector3i) -> void:
	var drop: Node3D = _drops.get(id)
	_drops.erase(id)
	if is_instance_valid(drop):
		_retire(drop)


func _retire(node: Node3D) -> void:
	if node.get_parent() == self:
		remove_child(node)
	node.queue_free()


static func _column_in_bounds(column: Vector2i) -> bool:
	var limit := int(Terrain.WORLD_RADIUS / COLUMN_SIZE)
	return column.x >= -limit and column.x < limit and column.y >= -limit and column.y < limit
