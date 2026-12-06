extends Node
## Run verify_character_visual.tscn with Godot --headless --fixed-fps 1000.

const VISUAL_PATH := "res://Prefab/Prototype/Character/character_visual.tscn"
const PROJECTILE_PATH := "res://Prefab/Prototype/Character/projectile_visual.tscn"
const SLOTS := [&"Head", &"Body", &"HeadOverlay", &"BodyOverlay", &"SpecialOverlay", &"Projectile"]

func _ready() -> void:
	print("[character visual] started")
	_run.call_deferred()

func _run() -> void:
	var visual_scene := load(VISUAL_PATH) as PackedScene
	var projectile_scene := load(PROJECTILE_PATH) as PackedScene
	if visual_scene == null or projectile_scene == null:
		_fail("Missing PackedScene")
		return
	var visual := visual_scene.instantiate() as Node3D
	var projectile := projectile_scene.instantiate() as Node3D
	if visual == null or projectile == null:
		_fail("Expected two Node3D roots")
		return
	add_child(visual)
	add_child(projectile)
	if visual.transform != Transform3D.IDENTITY or projectile.transform != Transform3D.IDENTITY:
		_fail("Expected neutral visual roots")
		return
	if visual.get_child_count() != SLOTS.size() or not _visual_only(visual) or not _visual_only(projectile):
		_fail("Invalid root hierarchy or non-visual node")
		return
	for slot_name: StringName in SLOTS:
		var slot := visual.get_node_or_null(NodePath(String(slot_name))) as Node3D
		if slot == null:
			_fail("Missing slot: %s" % slot_name)
			return
		if slot_name == &"Projectile":
			if slot.get_child_count() != 0 or slot.position.z >= 0.0:
				_fail("Projectile must be an empty forward anchor")
				return
		else:
			var part := slot.get_node_or_null("Default") as Node3D
			if slot.get_child_count() != 1 or part == null or not _bounds(part).has_volume():
				_fail("Missing independent mesh content: %s" % slot_name)
				return
	var bounds := _bounds(visual)
	if not is_zero_approx(bounds.position.y) or not is_equal_approx(bounds.end.y, 1.52):
		_fail("Expected y=0 at soles and a crown at y=1.52; got %s" % bounds)
		return
	var shell := visual.get_node("Head/Default/Shell") as MeshInstance3D
	var visor := visual.get_node("Head/Default/Visor") as MeshInstance3D
	if _bounds(visor).position.z >= _bounds(shell).position.z:
		_fail("Visor does not project toward -Z")
		return
	var pellet_bounds := _bounds(projectile)
	if not pellet_bounds.has_volume() or not pellet_bounds.get_center().is_zero_approx():
		_fail("Projectile geometry missing or off-center")
		return
	var overlay := visual.get_node("BodyOverlay") as Node3D
	var old_part := overlay.get_node("Default")
	overlay.remove_child(old_part)
	old_part.free()
	projectile.reparent(overlay, false)
	if overlay.get_child_count() != 1 or projectile.transform != Transform3D.IDENTITY or not _bounds(visual.get_node("Body")).has_volume():
		_fail("Slot replacement altered the anchor or removed another part")
		return
	var doc := GLTFDocument.new()
	var gltf := GLTFState.new()
	var path := ProjectSettings.globalize_path("res://").path_join("../ArtSource/Character/holewander_character.glb").simplify_path()
	if doc.append_from_file(path, gltf) != OK:
		_fail("Blender GLB did not import: " + path)
		return
	var imported := doc.generate_scene(gltf)
	if imported == null:
		_fail("Blender GLB did not instantiate")
		return
	add_child(imported)
	var meshes := imported.find_children("*", "MeshInstance3D", true, false)
	var imported_cap: MeshInstance3D
	for mesh in meshes:
		if String(mesh.name).contains("HeadOverlay"):
			imported_cap = mesh
	if meshes.size() != 8 or imported_cap == null or not _visual_only(imported):
		_fail("Blender export has wrong mesh count or missing HeadOverlay")
		return
	var cap_slot := visual.get_node("HeadOverlay") as Node3D
	var old_cap := cap_slot.get_node("Default")
	cap_slot.remove_child(old_cap)
	old_cap.free()
	imported_cap.reparent(cap_slot, false)
	imported_cap.transform = Transform3D.IDENTITY
	if cap_slot.get_child_count() != 1 or not _bounds(imported_cap).has_volume():
		_fail("Blender-exported module did not replace the Godot overlay")
		return
	print("[character visual] PASS: six slots, Godot/Blender GLB part swaps, forward -Z, bounds %s; projectile %s" % [bounds, pellet_bounds])
	get_tree().quit(0)

func _visual_only(node: Node) -> bool:
	if not (node is Node3D) or node is Camera3D or node is CollisionObject3D or node is CollisionShape3D or node is CollisionPolygon3D:
		return false
	for child: Node in node.get_children():
		if not _visual_only(child):
			return false
	return true

func _bounds(node: Node) -> AABB:
	var bounds := AABB()
	if node is MeshInstance3D and node.mesh != null:
		bounds = node.global_transform * node.get_aabb()
	for child: Node in node.get_children():
		var child_bounds := _bounds(child)
		if child_bounds.has_volume():
			bounds = bounds.merge(child_bounds) if bounds.has_volume() else child_bounds
	return bounds

func _fail(message: String) -> void:
	push_error("[character visual] FAIL: " + message)
	get_tree().quit(1)
