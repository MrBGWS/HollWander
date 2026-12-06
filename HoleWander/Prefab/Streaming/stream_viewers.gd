extends Node
## Scene-owned manager for native near terrain and optional local-only far visuals.
## The caller supplies the authoritative layer and decides when a lower landing
## needs prewarming. This manager does not receive RPCs or gate movement itself.

var _near: Array[VoxelTerrain] = []
var _far: Array[Node3D] = []
var _far_modes: Array[int] = []
var _bands: Array[Array] = []
var _active: Dictionary[int, Dictionary] = {} # peer -> layer -> native viewers
var _local_peer := 0
var _far_layer := -1
var _host_remotes := false
var _view_radius := 64
var _prewarm_radius := 24


## Arrays are in top-to-bottom order; far_layers may be empty or contain nulls.
## Near terrains must be in the tree with translated, unit-scale transforms
## and disjoint, mesh-block-aligned vertical bounds. No other VoxelViewers
## should drive these slabs. Returns false if native layer isolation is impossible.
func configure(near_layers: Array, far_layers: Array, view_radius: int, host_remotes := false, prewarm_radius := 24) -> bool:
	if near_layers.is_empty() or view_radius < 1 or prewarm_radius < 1:
		return false
	if not far_layers.is_empty() and far_layers.size() != near_layers.size():
		return false
	var near: Array[VoxelTerrain] = []
	for value: Variant in near_layers:
		if not value is VoxelTerrain or not is_instance_valid(value) or near.has(value):
			return false
		var terrain: VoxelTerrain = value
		if not terrain.is_inside_tree() or not terrain.global_basis.is_equal_approx(Basis.IDENTITY):
			return false
		var block := terrain.get_mesh_block_size()
		if not is_equal_approx(fposmod(terrain.bounds.position.y, block), 0.0) or not is_equal_approx(fposmod(terrain.bounds.end.y, block), 0.0):
			return false
		near.append(terrain)
	var far: Array[Node3D] = []
	for value: Variant in far_layers:
		if value != null and (not value is Node3D or not is_instance_valid(value) or far.has(value) or not value.has_method(&"update_center")):
			return false
		far.append(value)
	var bands: Array[Array] = []
	for terrain: VoxelTerrain in near:
		var layer_bands := _plan_bands(terrain, near)
		if layer_bands.is_empty():
			push_warning("StreamViewers: native viewer padding cannot isolate terrain %s." % terrain.name)
			return false
		bands.append(layer_bands)
	var modes: Array[int] = []
	for node: Node3D in far:
		var previous := _far.find(node) if node != null else -1
		modes.append(_far_modes[previous] if previous >= 0 else node.process_mode if node != null else Node.PROCESS_MODE_INHERIT)
	clear()
	# Release the process-mode override on old far nodes; leave them hidden.
	for i: int in _far.size():
		var node := _far[i]
		if is_instance_valid(node) and not far.has(node):
			node.process_mode = _far_modes[i]
	_near = near
	_far = far
	_far_modes = modes
	_bands = bands
	_view_radius = view_radius
	_prewarm_radius = mini(prewarm_radius, view_radius)
	_host_remotes = host_remotes
	_set_far_layer(-1)
	return true


## Update the single locally controlled peer. World X/Z drive the native slabs
## and the current layer's far visual; Y is pinned separately by each slab.
func update_local(peer_id: int, world_pos: Vector3, layer: int, prewarm_lower := false) -> bool:
	if not _valid_update(peer_id, world_pos, layer):
		return false
	if peer_id != _local_peer:
		remove_peer(_local_peer)
		remove_peer(peer_id) # A former remote had different native viewer flags.
		_local_peer = peer_id
	_update_near(peer_id, world_pos, layer, prewarm_lower, true)
	if layer != _far_layer:
		_set_far_layer(layer)
	if layer < _far.size() and is_instance_valid(_far[layer]) and _far[layer].is_inside_tree():
		_far[layer].call(&"update_center", _far[layer].to_local(world_pos))
	return true


## Host only; these viewers request native data and collision but no rendering.
func update_remote(peer_id: int, world_pos: Vector3, layer: int, prewarm_lower := false) -> bool:
	if not _host_remotes or peer_id == _local_peer or not _valid_update(peer_id, world_pos, layer):
		return false
	_update_near(peer_id, world_pos, layer, prewarm_lower, false)
	return true


func remove_peer(peer_id: int) -> void:
	if _active.has(peer_id):
		for viewers: Array in _active[peer_id].values():
			_free_viewers(viewers)
		_active.erase(peer_id)
	if peer_id != 0 and peer_id == _local_peer:
		_local_peer = 0
		_set_far_layer(-1)


## Use on round/world transition before accepting new positions. Configuration
## is retained so a new peer can be seeded immediately if the slabs are reused.
func clear() -> void:
	for peer_id: int in _active.keys():
		remove_peer(peer_id)
	_set_far_layer(-1)


func _exit_tree() -> void:
	# Native child viewers unregister with the tree. Far nodes are caller-owned.
	_set_far_layer(-1)


func _valid_update(peer_id: int, world_pos: Vector3, layer: int) -> bool:
	return is_inside_tree() and peer_id > 0 and peer_id <= 2147483647 and world_pos.is_finite() and layer >= 0 and layer < _near.size() and is_instance_valid(_near[layer]) and _near[layer].is_inside_tree()


func _update_near(peer_id: int, world_pos: Vector3, layer: int, prewarm_lower: bool, visuals: bool) -> void:
	var peer: Dictionary = _active.get(peer_id, {})
	var wanted := {layer: _view_radius}
	var below := layer + 1
	if prewarm_lower and below < _near.size() and is_instance_valid(_near[below]) and _near[below].is_inside_tree():
		wanted[below] = _prewarm_radius
	for index: int in peer.keys():
		if not wanted.has(index):
			_free_viewers(peer[index])
			peer.erase(index)
	for index: int in wanted:
		var viewers: Array = peer.get(index, [])
		var radius: int = wanted[index]
		var terrain := _near[index]
		for slot: int in _bands[index].size():
			var band: Vector2 = _bands[index][slot] # local Y, vertical voxel radius
			var center := Vector3(world_pos.x, terrain.global_position.y + band.x, world_pos.z)
			var ratio := band.y / float(radius)
			if slot < viewers.size():
				var existing: VoxelViewer = viewers[slot]
				if existing.view_distance != radius:
					existing.view_distance = radius
					existing.view_distance_vertical_ratio = ratio
				existing.global_position = center
			else:
				var viewer := VoxelViewer.new()
				viewer.name = "Peer%dLayer%dBand%d" % [peer_id, index, slot]
				viewer.view_distance = radius
				viewer.view_distance_vertical_ratio = ratio
				viewer.requires_visuals = visuals
				viewer.requires_collisions = true
				viewer.set_network_peer_id(peer_id)
				# Seed the transform before registration. Manager is a plain Node.
				viewer.top_level = true
				viewer.position = center
				add_child(viewer)
				viewers.append(viewer)
		peer[index] = viewers
	_active[peer_id] = peer


func _set_far_layer(index: int) -> void:
	_far_layer = index
	for i: int in _far.size():
		var node := _far[i]
		if is_instance_valid(node):
			node.visible = i == index
			node.process_mode = _far_modes[i] if i == index else Node.PROCESS_MODE_DISABLED


func _free_viewers(viewers: Array) -> void:
	for viewer: VoxelViewer in viewers:
		if is_instance_valid(viewer):
			viewer.free()


## VoxelTerrain sees global VoxelViewers regardless of parent. Plan vertical
## bands using its mesh-block rounding and one native data-block padding. Prefer
## one full-height band; split into two-row bands if it would bleed across layers.
static func _plan_bands(terrain: VoxelTerrain, terrains: Array[VoxelTerrain]) -> Array[Vector2]:
	var root_y := terrain.global_position.y
	var mesh := terrain.get_mesh_block_size()
	var first := floori(terrain.bounds.position.y / mesh)
	var last := ceili(terrain.bounds.end.y / mesh)
	var extent := ceili(float(last - first) * 0.5)
	var whole := _find_band(root_y, first + extent, extent, mesh, terrain, terrains)
	if whole.y > 0.0:
		return [whole]
	var bands: Array[Vector2] = []
	for row: int in range(first, last, 2):
		var band := _find_band(root_y, row + 1, 1, mesh, terrain, terrains)
		if band.y == 0.0 and row == last - 1:
			band = _find_band(root_y, row, 1, mesh, terrain, terrains)
		if band.y == 0.0:
			return []
		bands.append(band)
	return bands


static func _find_band(root_y: float, center_row: int, extent: int, mesh: int, terrain: VoxelTerrain, terrains: Array[VoxelTerrain]) -> Vector2:
	# Use the smallest integer vertical distance that rounds to the desired extent.
	# Quarter-voxel margin keeps float->integer conversion off the cutoff.
	var vertical := float((extent - 1) * mesh + 1) + 0.25
	if terrain.max_view_distance < floori(vertical):
		return Vector2.ZERO
	for offset: int in mesh:
		var local_y := float(center_row * mesh + offset) + 0.5
		var world_y := root_y + local_y
		var isolated := true
		for other: VoxelTerrain in terrains:
			if other == terrain:
				continue
			var other_mesh := other.get_mesh_block_size()
			var other_row := floori((world_y - other.global_position.y) / other_mesh)
			var other_extent := ceili(float(mini(floori(vertical), other.max_view_distance)) / other_mesh)
			var data_pad := other.get_data_block_size()
			var low := (other_row - other_extent) * other_mesh - data_pad
			var high := (other_row + other_extent) * other_mesh + data_pad
			if low < other.bounds.end.y and high > other.bounds.position.y:
				isolated = false
				break
		if isolated:
			return Vector2(local_y, vertical)
	return Vector2.ZERO
