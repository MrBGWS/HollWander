extends Node3D
## Presentation only. The same packet drives both the local owner and remote visuals.

const Body = preload("res://Prefab/Prototype/Boss/brood_body.tscn")
const Sac = preload("res://Prefab/Prototype/Boss/spore_sac.tscn")
const Shot = preload("res://Prefab/Prototype/Boss/spore_shot.tscn")
const REMOTE_PREDICT_LIMIT := 0.14
const FAN_HEIGHT := 0.87

var _body: Node3D
var _body_scale := Vector3.ONE
var _body_meshes: Array[GeometryInstance3D] = []
var _label: Label3D
var _pieces: Node3D
var _guides: Node3D
var _models: Dictionary[int, Node3D] = {}
var _targets: Dictionary[int, Array] = {}
var _last_packet: Dictionary = {}
var _guide_phase := -1
var _guide_count := 0
var _remote_elapsed := 0.0
var _ground_ring: TorusMesh
var _aim_dash: BoxMesh
var _amber := _unlit(Color(1.0, 0.55, 0.15))
var _green := _unlit(Color(0.73, 1.0, 0.27))
var _flash := _unlit(Color(1.0, 0.89, 0.74))
var _warn_fan := _unlit(Color(1.0, 0.33, 0.23))


func setup(body: Node3D) -> void:
	_body = body
	if _body == null:
		_body = Body.instantiate() as Node3D
		add_child(_body)
	_body_scale = _body.scale
	_collect_meshes(_body, _body_meshes)
	_label = Label3D.new()
	_label.position = Vector3.UP * 3.48
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.pixel_size = 0.0075
	_label.font_size = 48
	_label.outline_size = 12
	add_child(_label)
	_pieces = Node3D.new()
	_pieces.name = "Projectiles"
	add_child(_pieces)
	_guides = Node3D.new()
	_guides.name = "WindupGuides"
	add_child(_guides)
	_ground_ring = TorusMesh.new()
	_ground_ring.inner_radius = 0.46
	_ground_ring.outer_radius = 0.53
	_ground_ring.rings = 16
	_ground_ring.ring_segments = 6
	_aim_dash = BoxMesh.new()
	_aim_dash.size = Vector3(0.075, 0.06, 0.46)
	reset()


func reset() -> void:
	_body.hide()
	_label.hide()
	_last_packet = {}
	_remote_elapsed = 0.0
	_targets.clear()
	for model: Node3D in _models.values():
		_remove(model)
	_models.clear()
	for guide: Node in _guides.get_children():
		_remove(guide)
	_guide_phase = -1
	_guide_count = 0


func present(packet: Dictionary, remote: bool) -> void:
	if not packet.alive:
		reset()
		return
	_remote_elapsed = 0.0
	_last_packet = packet
	var seen: Dictionary[int, bool] = {}
	for row: Array in packet.sacs:
		_sac_row(row, remote)
		seen[row[0]] = true
	for row: Array in packet.shots:
		_shot_row(row, remote)
		seen[row[0]] = true
	for id: int in _models.keys():
		if not seen.has(id):
			_remove(_models[id])
			_models.erase(id)
			_targets.erase(id)
	_sync_guides(packet)
	_update_style(float(packet.clock))


func advance_remote(delta: float) -> void:
	if _last_packet.is_empty():
		return
	_remote_elapsed += delta
	var prediction := minf(_remote_elapsed, REMOTE_PREDICT_LIMIT)
	for id: int in _targets:
		var state := _targets[id]
		if state[2]:
			continue # Landed sacs have no client-side motion.
		var goal: Vector3 = state[0] + state[1] * prediction
		var model := _models[id]
		model.global_position = model.global_position.lerp(goal, 1.0 - exp(-23.0 * delta))
	_update_style(float(_last_packet.clock) + prediction)


func _sac_row(row: Array, remote: bool) -> void:
	var id: int = row[0]
	var feet: Vector3 = row[1]
	var landed: bool = row[3]
	var model: Node3D = _models.get(id)
	if model == null:
		model = Sac.instantiate() as Node3D
		model.name = "Sac_%d" % id
		_pieces.add_child(model)
		model.global_position = feet
		var halo := _mesh(_ground_ring, _green)
		halo.name = "IncubationRing"
		halo.position.y = 0.09
		model.add_child(halo)
		var meshes: Array[GeometryInstance3D] = []
		_collect_meshes(model, meshes)
		meshes.erase(halo)
		model.set_meta(&"shell_meshes", meshes)
		_models[id] = model
	if not remote or landed:
		model.global_position = feet
	if remote:
		_targets[id] = [feet, row[2], landed]
	var ring := model.get_node("IncubationRing") as MeshInstance3D
	ring.visible = landed


func _shot_row(row: Array, remote: bool) -> void:
	var id: int = row[0]
	var center: Vector3 = row[1]
	var velocity: Vector3 = row[2]
	var model: Node3D = _models.get(id)
	if model == null:
		model = Shot.instantiate() as Node3D
		model.name = "Shot_%d" % id
		_pieces.add_child(model)
		model.global_position = center
		if not velocity.is_zero_approx():
			model.look_at(center + velocity, Vector3.UP)
		_models[id] = model
	if not remote:
		model.global_position = center
	else:
		_targets[id] = [center, velocity, false]


func _sync_guides(packet: Dictionary) -> void:
	var phase: int = packet.phase
	var lobs: Array = packet.lob_plan
	var lanes: Array = packet.fan_plan
	var count := lobs.size() + lanes.size()
	if phase == _guide_phase and count == _guide_count:
		return
	_guide_phase = phase
	_guide_count = count
	for guide: Node in _guides.get_children():
		_remove(guide)
	for destination: Vector3 in lobs:
		var ring := _mesh(_ground_ring, _green)
		_guides.add_child(ring)
		ring.global_position = destination + Vector3.UP * 0.09
	for direction: Vector3 in lanes:
		var marker := _mesh(_aim_dash, _warn_fan)
		_guides.add_child(marker)
		marker.global_position = global_position + Vector3.UP * FAN_HEIGHT + direction * 1.65
		marker.look_at(marker.global_position + direction, Vector3.UP)


func _update_style(clock: float) -> void:
	var packet := _last_packet
	var phase: int = packet.phase
	var elapsed := clock - float(packet.clock)
	var progress := 1.0 - clampf((float(packet.remaining) - elapsed) / maxf(float(packet.duration), 0.01), 0, 1)
	var hit := clock < float(packet.flash_until)
	var body_shape := Vector3.ONE
	var tint := Color(0.98, 0.94, 0.94)
	match phase:
		1: # Lob: swell upward, green landing markers.
			body_shape = Vector3(1.0 + 0.1 * progress, 1.0 + 0.12 * progress, 1.0 + 0.1 * progress)
			tint = _green.albedo_color
		2: # Fan: lower its cap and expose coral launch lanes.
			body_shape = Vector3(1.0 + 0.11 * progress, 1.0 - 0.12 * progress, 1.0 + 0.11 * progress)
			tint = _warn_fan.albedo_color
		3: # Recovery: return from visible recoil before beginning the next windup.
			body_shape = Vector3(1.0, lerpf(0.83, 1.0, progress), 1.0)
			tint = Color(0.67, 0.85, 1.0)
	_body.show()
	_body.scale = _body_scale * body_shape
	for mesh: GeometryInstance3D in _body_meshes:
		mesh.set_material_overlay(_flash if hit else null)
	_label.show()
	_label.modulate = tint
	_label.text = "GIANT BROOD  %d/%d" % [ceili(float(packet.hp)), ceili(float(packet.max_hp))]
	for guide: Node3D in _guides.get_children():
		guide.scale = Vector3.ONE * (0.73 + progress * 0.55)
	for row: Array in packet.sacs:
		var model := _models[int(row[0])]
		var meshes: Array[GeometryInstance3D] = model.get_meta(&"shell_meshes")
		for mesh: GeometryInstance3D in meshes:
			mesh.set_material_overlay(_flash if clock < float(row[6]) else null)
		if row[3]:
			var remaining := float(row[5]) - clock
			var urgent := remaining < minf(1.1, float(packet.hatch_delay) * 0.35)
			var ring := model.get_node("IncubationRing") as MeshInstance3D
			ring.material_override = _amber if urgent else _green
			ring.scale = Vector3.ONE * (1.0 + 0.10 * sin(clock * (19.0 if urgent else 6.0)))


func _remove(node: Node) -> void:
	node.get_parent().remove_child(node)
	node.queue_free()


func _collect_meshes(parent: Node, meshes: Array[GeometryInstance3D]) -> void:
	for child: Node in parent.get_children():
		if child is GeometryInstance3D:
			meshes.append(child)
		_collect_meshes(child, meshes)


func _mesh(shape: Mesh, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = shape
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


func _unlit(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material
