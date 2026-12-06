extends StaticBody3D
## Primitive collider and matching cap/stem silhouettes. Foot support is owned by the terrain.

var hp: int
var _max_hp: int
var _height: float
var _radius: float
var _cap_scale: Vector3
var _stem_material: StandardMaterial3D
var _stem_color: Color


func configure(spec: Dictionary, upper: bool, cap_shadows: Color, cap_highlights: Color) -> void:
	position = spec.foot
	rotation.y = spec.yaw
	_height = spec.height
	_radius = spec.radius
	_max_hp = 4 if upper else 3
	hp = _max_hp
	var tone: float = spec.color
	collision_layer = 1
	collision_mask = 0
	_stem_color = Color("cbb28b").lerp(Color("ab7582"), tone)
	_stem_material = _material(_stem_color)
	var stem := CylinderMesh.new()
	stem.top_radius = _radius * 0.76
	stem.bottom_radius = _radius
	stem.height = _height
	stem.radial_segments = 10
	stem.rings = 1
	_mesh(stem, Vector3.UP * _height * 0.5, Vector3.ONE, _stem_material)
	var stem_shape := CylinderShape3D.new()
	stem_shape.radius = _radius * 0.91
	stem_shape.height = _height
	_shape(stem_shape, Vector3.UP * _height * 0.5)
	var shade := cap_shadows.lerp(cap_highlights, tone)
	var cap_radius := _height * (0.34 if upper else 0.41)
	var cap_height := _height * 0.20
	_cap_scale = Vector3(cap_radius, cap_height, cap_radius)
	var cap_at := Vector3.UP * _height
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 16
	sphere.rings = 7
	_mesh(sphere, cap_at, _cap_scale, _material(shade))
	_mesh(sphere, cap_at - Vector3.UP * cap_height * 0.31, _cap_scale * Vector3(0.92, 0.55, 0.92),
		_material(Color("f1bc92") if upper else Color("79c1c7")))
	# A convex cap approximates the mesh without a scaled primitive shape.
	var cap_shape := ConvexPolygonShape3D.new()
	var points := PackedVector3Array([Vector3.UP * cap_height, Vector3.DOWN * cap_height])
	for ring: float in [-0.52, 0.0, 0.52]:
		for i in 12:
			var angle := TAU * i / 12.0
			var r := cap_radius * sqrt(1.0 - ring * ring)
			points.push_back(Vector3(cos(angle) * r, ring * cap_height, sin(angle) * r))
	cap_shape.points = points
	_shape(cap_shape, cap_at)
	var speck_mat := _material(Color("f3c6a2") if upper else Color("b9e7d3"))
	for i in 6:
		var angle := i * 2.4 + tone * TAU
		var r := lerpf(0.25, 0.76, fmod(i * 0.37 + tone, 1.0))
		var speck := cap_at + Vector3(cap_radius * r * cos(angle), cap_height * sqrt(1.0 - r * r), cap_radius * r * sin(angle))
		_mesh(sphere, speck, Vector3(0.12 + r * 0.10, 0.052, 0.12 + r * 0.10), speck_mat)


func distance_to_wood(p: Vector3) -> float:
	var q := p - position
	var radial := Vector2(q.x, q.z).length()
	var stem := maxf(radial - _radius * 0.91, maxf(-q.y, q.y - _height))
	var cap := (((q - Vector3.UP * _height) / _cap_scale).length() - 1.0) * _cap_scale.y
	return minf(stem, cap)


func update_hp(next: int, away: Vector3) -> void:
	if next == hp:
		return
	hp = next
	if hp > 0:
		_stem_material.albedo_color = _stem_color.darkened(0.35 * (1.0 - float(hp) / _max_hp))
		return
	# Collapse is visual only: immediate removal of every collision body is replayable.
	collision_layer = 0
	var fall := Vector3(away.x, 0.0, away.z).normalized()
	if fall.is_zero_approx():
		fall = Vector3.FORWARD.rotated(Vector3.UP, rotation.y)
	var tilt_axis := Vector3.UP.cross(fall)
	var base_rotation := quaternion
	var move := create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	move.tween_method(func(angle: float): quaternion = Quaternion(tilt_axis, angle) * base_rotation, 0.0, 1.40, 0.53)
	move.tween_property(self, "position", position + fall * 0.70 + Vector3.DOWN * 1.0, 0.53)
	move.chain().tween_callback(queue_free)


func _mesh(geometry: Mesh, at: Vector3, stretch: Vector3, material: Material) -> void:
	var child := MeshInstance3D.new()
	child.mesh = geometry
	child.material_override = material
	child.position = at
	child.scale = stretch
	add_child(child)


func _shape(geometry: Shape3D, at: Vector3) -> void:
	var child := CollisionShape3D.new()
	child.shape = geometry
	child.position = at
	add_child(child)


static func _material(tint: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = 0.86
	return mat
