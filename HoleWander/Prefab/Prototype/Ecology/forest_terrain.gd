extends VoxelTerrain
## Finite, seeded SDF terrain + a small registry of separately editable mushrooms.
## Set world_seed and depth_layer before entering the tree. Translate only (unit SDF grid).

const Config := preload("res://Prefab/Prototype/Ecology/forest_config.gd")
const Layout := preload("res://Prefab/Prototype/Ecology/forest_layout.gd")
const Mushroom := preload("res://Prefab/Prototype/Ecology/mushroom_tree.gd")
const Palette := preload("res://Prefab/Prototype/Ecology/forest_palette.gdshader")
const EDIT_BOUNDS := Layout.EDIT_BOUNDS
const SDF := VoxelBuffer.CHANNEL_SDF
const SDF_MASK := 1 << SDF
const BRUSH_HALO := 2.0
const COLLAPSE_HALO := 4.0
const NEIGHBORS := [
    Vector3i(-1,-1,-1), Vector3i(0,-1,-1), Vector3i(1,-1,-1), Vector3i(-1,0,-1), Vector3i(0,0,-1), Vector3i(1,0,-1), Vector3i(-1,1,-1), Vector3i(0,1,-1), Vector3i(1,1,-1),
    Vector3i(-1,-1,0), Vector3i(0,-1,0), Vector3i(1,-1,0), Vector3i(-1,0,0), Vector3i(1,0,0), Vector3i(-1,1,0), Vector3i(0,1,0), Vector3i(1,1,0),
    Vector3i(-1,-1,1), Vector3i(0,-1,1), Vector3i(1,-1,1), Vector3i(-1,0,1), Vector3i(0,0,1), Vector3i(1,0,1), Vector3i(-1,1,1), Vector3i(0,1,1), Vector3i(1,1,1),
]
const MAX_RADIUS := 6.0
const PALETTE_MAP_SIZE := 33
const PALETTE_HEIGHT_SCALE := 8.0
const PICK := 2
const AXE := 1

@export var config: Config
var world_seed: int = 0
var depth_layer: int = 1
var _layout: Layout
var _voxels: VoxelTool
var _trees: Array[Mushroom] = []
var _pending: Array[Dictionary] = []
# Refills can restore the original strata shape, but not mined resource samples.
var _depleted_ore: Dictionary[Vector3i, bool] = {}


func _enter_tree() -> void:
    # Keep one-block padding outside editable bounds so the last row has real mesh neighbors.
    bounds = AABB(Vector3(-16, -48, -16), Vector3(64, 80, 64))
    max_view_distance = 64
    generate_collisions = true
    collision_layer = 1
    collision_mask = 0
    if config == null:
        config = Config.new()
    _layout = Layout.new()
    _layout.configure(world_seed, depth_layer, config)
    generator = _layout
    mesher = VoxelMesherTransvoxel.new()
    _voxels = get_voxel_tool()
    _voxels.channel = SDF


func _ready() -> void:
    set_material_override(_make_material())
    for i in _layout.trees.size():
        var tree := Mushroom.new()
        tree.name = "Mushroom%02d" % i
        var cap_shadows := config.upper_cap_shadows if _layout.upper else config.lower_cap_shadows
        var cap_highlights := config.upper_cap_highlights if _layout.upper else config.lower_cap_highlights
        tree.configure(_layout.trees[i], _layout.upper, cap_shadows, cap_highlights)
        _trees.push_back(tree)
        add_child(tree)
    if not _pending.is_empty():
        _flush_after_load()


func _exit_tree() -> void:
    _voxels = null


func _flush_after_load() -> void:
    while not data_is_ready():
        await get_tree().process_frame
    for delta in _pending:
        _replay(delta)
    _pending.clear()


## Data readiness is independent of asynchronous physics mesh readiness.
func data_is_ready() -> bool:
    return _voxels != null and _voxels.is_area_editable(EDIT_BOUNDS)


## Approximate ORIGINAL ground height at WORLD x,z; does not include trees or later edits.
func surface_height(x: float, z: float) -> float:
    return global_position.y + _layout.height_at(x - global_position.x, z - global_position.z)


func describe_surface(world_hit: Vector3, _normal: Vector3) -> StringName:
    var p := to_local(world_hit)
    if _tree_at(p, 0.055) >= 0:
        return &"wood"
    if _layout.ore_at(p):
        return &"ore"
    if p.y <= Layout.ROCK_FACE_TOP:
        return &"bedrock" if _layout.bedrock_at(p) else &"rock"
    return &"soil"


## Host-only. Dictionary fields and positions are JSON-compatible; replay ignores loot.
func edit_brush(center: Vector3, radius: float, tool: int, place: bool) -> Dictionary:
    if not data_is_ready() or not center.is_finite() or not is_finite(radius) or radius <= 0.0 or radius > MAX_RADIUS or tool < 0 or tool > PICK:
        return {}
    var p := to_local(center)
    var direct_tree := _tree_at(p, 0.17) if not place else -1
    var changes: Array[Dictionary] = []
    var drops: Array[Dictionary] = []
    var terrain_changed := false
    if direct_tree >= 0:
        var stem := _trees[direct_tree]
        var hp_after := maxi(0, stem.hp - (2 if tool == AXE else 1))
        _commit_tree(direct_tree, hp_after, p, changes, drops)
    else:
        var counts := _mutate_sdf(p, radius, tool, place)
        terrain_changed = not counts.is_empty()
        if not terrain_changed:
            return {}
        if not place:
            if counts.soil > 0:
                drops.push_back(_drop("soil", 1, center))
            if counts.ore > 0:
                drops.push_back(_drop("mycelium_ore", 1 + int(counts.ore >= 8), center))
            for i in _trees.size():
                var tree := _trees[i]
                if not is_instance_valid(tree) or tree.hp <= 0:
                    continue
                var foot: Vector3 = _layout.trees[i].foot
                if foot.distance_squared_to(p) <= pow(radius + 2.1, 2) and not _has_foot_support(foot):
                    _commit_tree(i, 0, p, changes, drops)
    return {"center": _pack(center), "radius": radius, "tool": tool, "place": place,
        "terrain": terrain_changed, "trees": changes, "drops": drops}


## Apply authoritative deltas in order, once, on identically configured terrain.
func apply_edit(delta: Dictionary) -> void:
    if delta.is_empty():
        return
    if not data_is_ready() or not _pending.is_empty():
        var first := _pending.is_empty()
        _pending.push_back(delta.duplicate(true))
        if first and is_node_ready():
            _flush_after_load()
        return
    _replay(delta)


func _replay(delta: Dictionary) -> void:
    var world_center := _unpack(delta.center)
    var p := to_local(world_center)
    if delta.terrain:
        _mutate_sdf(p, delta.radius, delta.tool, delta.place)
    for update: Dictionary in delta.trees:
        var id: int = update.id
        if id >= 0 and id < _trees.size() and is_instance_valid(_trees[id]):
            _trees[id].update_hp(int(update.hp), _trees[id].position - p)


func _commit_tree(id: int, hp_after: int, p: Vector3, changes: Array[Dictionary], drops: Array[Dictionary]) -> void:
    var tree := _trees[id]
    changes.push_back({"id": id, "hp": hp_after})
    if hp_after == 0:
        drops.push_back(_drop("wood", 2 if _layout.upper else 1, tree.global_position + Vector3.UP * 0.45))
    tree.update_hp(hp_after, tree.position - p)


func _tree_at(p: Vector3, tolerance: float) -> int:
    var best := -1
    var nearest := tolerance
    for i in _trees.size():
        var tree := _trees[i]
        if not is_instance_valid(tree) or tree.hp <= 0:
            continue
        var distance := tree.distance_to_wood(p)
        if distance <= nearest:
            nearest = distance
            best = i
    return best


func _has_foot_support(foot: Vector3) -> bool:
    # Two samples at distinct x/z under the stem prevent both floating trees and flakes
    # lost from a single glancing dig. This is deliberately local, not a connectivity graph.
    var solid := 0
    var seen: Array[Vector3i] = []
    for offset: Vector2 in [Vector2.ZERO, Vector2(0.64, 0), Vector2(-0.64, 0), Vector2(0, 0.64), Vector2(0, -0.64)]:
        var at := Vector3i(Vector3(foot.x + offset.x, floorf(foot.y - 0.4), foot.z + offset.y).round())
        if at in seen:
            continue
        seen.push_back(at)
        if _voxels.get_voxel_f(at) <= -0.045:
            solid += 1
            if solid >= 2:
                return true
    return false


## Buffer/paste once so mesh and collider invalidate as one operation.
func _mutate_sdf(p: Vector3, radius: float, tool: int, place: bool) -> Dictionary:
    var extent := Vector3.ONE * (radius + (BRUSH_HALO if place else COLLAPSE_HALO))
    if not EDIT_BOUNDS.intersects(AABB(p - extent, 2.0 * extent)):
        return {}
    var first := Vector3i((p - extent).floor().max(EDIT_BOUNDS.position))
    var end := Vector3i(((p + extent).ceil() + Vector3.ONE).min(EDIT_BOUNDS.end))
    var span := end - first
    if span.x <= 0 or span.y <= 0 or span.z <= 0:
        return {}
    var area := AABB(Vector3(first), Vector3(span))
    if not _voxels.is_area_editable(area):
        return {}
    var buffer := VoxelBuffer.new()
    buffer.create(span.x, span.y, span.z)
    _voxels.copy(first, buffer, SDF_MASK, false)
    var soil_removed := 0
    var ore_removed := 0
    var worked_solid := false
    var removed: Array[Vector3i] = []
    for z in span.z:
        var pz := float(first.z + z)
        for x in span.x:
            var px := float(first.x + x)
            var edge := Layout.edge_sdf(px, pz)
            for y in span.y:
                var py := float(first.y + y)
                var sample_pos := Vector3(px, py, pz)
                var sphere := p.distance_to(sample_pos) - radius
                if sphere > BRUSH_HALO:
                    continue
                var before := buffer.get_voxel_f(x, y, z, SDF)
                var in_ore := not place and _layout.ore_at(sample_pos)
                var after: float
                if place:
                    after = minf(before, maxf(sphere, maxf(edge, Layout.ROCK_BOTTOM - py)))
                else:
                    if _bedrock_sample(sample_pos) or (tool != PICK and (py <= Layout.ROCK_TOP or in_ore)):
                        continue
                    var cut := -sphere
                    if tool != PICK:
                        cut = minf(cut, py - Layout.ROCK_TOP)
                    after = maxf(before, cut)
                if is_equal_approx(before, after):
                    continue
                var raw_before := buffer.get_voxel(x, y, z, SDF)
                buffer.set_voxel_f(after, x, y, z, SDF)
                if buffer.get_voxel(x, y, z, SDF) == raw_before or sphere >= 0.0:
                    continue
                # No edits awarded merely for moving SDF values in air or fully buried fill.
                if (place and before >= 0.0 and after < 0.0) or (not place and before <= 0.0 and after > 0.0):
                    worked_solid = true
                    if not place:
                        removed.push_back(Vector3i(x, y, z))
                        if in_ore:
                            var key := Vector3i(sample_pos)
                            if py <= _layout.height_at(px, pz) and not _depleted_ore.has(key):
                                _depleted_ore[key] = true
                                ore_removed += 1
                        elif py > Layout.ROCK_TOP:
                            soil_removed += 1
    if not worked_solid:
        return {}
    if not place:
        _cull_cut_islands(buffer, first, span, removed, tool)
    _voxels.paste(first, buffer, SDF_MASK)
    return {"soil": soil_removed, "ore": ore_removed}


func _cull_cut_islands(buffer: VoxelBuffer, first: Vector3i, span: Vector3i, removed: Array[Vector3i], tool: int) -> void:
    # A component reaching the observation boundary may be connected to room walls
    # or floor elsewhere: preserve it. Cut-adjacent enclosed components are safe to cull.
    var grounded: Dictionary[Vector3i, bool] = {}
    var interior_end := span - Vector3i.ONE
    # AABB.has_point includes the upper face, unlike VoxelBuffer indices.
    for cut in removed:
        for offset: Vector3i in NEIGHBORS:
            var start := cut + offset
            if not _in_buffer(start, Vector3i.ONE, interior_end) or grounded.has(start) or buffer.get_voxel_f(start.x, start.y, start.z, SDF) > 0.0:
                continue
            var queue: Array[Vector3i] = [start]
            var seen: Dictionary[Vector3i, bool] = {start: true}
            var anchored := false
            var cursor := 0
            while cursor < queue.size() and not anchored:
                var at := queue[cursor]
                cursor += 1
                var p := Vector3(first + at)
                if not _in_buffer(at, Vector3i.ONE, interior_end) or grounded.has(at) or _bedrock_sample(p) or (tool != PICK and (p.y <= Layout.ROCK_TOP or _layout.ore_at(p))):
                    anchored = true
                    break
                for direction: Vector3i in NEIGHBORS:
                    var next := at + direction
                    if not seen.has(next) and _in_buffer(next, Vector3i.ZERO, span) and buffer.get_voxel_f(next.x, next.y, next.z, SDF) <= 0.0:
                        seen[next] = true
                        queue.push_back(next)
            for at in queue:
                if anchored:
                    grounded[at] = true
                else:
                    buffer.set_voxel_f(maxf(0.02, -buffer.get_voxel_f(at.x, at.y, at.z, SDF)), at.x, at.y, at.z, SDF)


static func _in_buffer(p: Vector3i, begin: Vector3i, end: Vector3i) -> bool:
    return p.x >= begin.x and p.x < end.x and p.y >= begin.y and p.y < end.y and p.z >= begin.z and p.z < end.z


func _bedrock_sample(p: Vector3) -> bool:
    return p.y <= Layout.ROCK_TOP and p.y >= Layout.ROCK_BOTTOM and _layout.bedrock_at(p)


func _make_material() -> ShaderMaterial:
    var height_map := Image.create_empty(PALETTE_MAP_SIZE, PALETTE_MAP_SIZE, false, Image.FORMAT_R8)
    for z in PALETTE_MAP_SIZE:
        for x in PALETTE_MAP_SIZE:
            var h := _layout.height_at(float(x), float(z))
            height_map.set_pixel(x, z, Color(h / PALETTE_HEIGHT_SCALE + 0.5, 0.0, 0.0))
    var material := ShaderMaterial.new()
    material.shader = Palette
    material.set_shader_parameter("rock_face_top", Layout.ROCK_FACE_TOP)
    material.set_shader_parameter("terrain_origin", global_position)
    material.set_shader_parameter("cover_color", config.upper_cover if _layout.upper else config.lower_cover)
    material.set_shader_parameter("soil_color", config.upper_soil if _layout.upper else config.lower_soil)
    material.set_shader_parameter("rock_color", config.upper_rock if _layout.upper else config.lower_rock)
    material.set_shader_parameter("ore_color", config.ore_tint)
    material.set_shader_parameter("bedrock_color", config.bedrock_tint)
    material.set_shader_parameter("ore_beads", _layout.ore)
    material.set_shader_parameter("bedrock_beads", _layout.bedrock)
    material.set_shader_parameter("reference_height", ImageTexture.create_from_image(height_map))
    return material


static func _drop(kind: String, count: int, at: Vector3) -> Dictionary:
    return {"kind": kind, "count": count, "position": _pack(at)}


static func _pack(p: Vector3) -> Array:
    return [p.x, p.y, p.z]


static func _unpack(p: Array) -> Vector3:
    return Vector3(float(p[0]), float(p[1]), float(p[2]))
