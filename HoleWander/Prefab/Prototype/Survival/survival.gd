extends Node3D
## Host writes survival state. Clients send only an action and epoch, never a position or item count.

const ConfigCatalog = preload("res://Config/config_manage.gd")
const Item = preload("res://Config/Items/item_definition.gd")
const Recipe = preload("res://Config/Recipes/recipe_definition.gd")
const Layout = preload("res://Prefab/VoxelLab/lab_layout.gd")
const HOST := 1
const PICKUP_REACH := 2.3
const STATION_REACH := 2.8
const ACTION_INTERVAL_MS := 120
const CAMP_SPACING := 2.0
const FLOOR_DEPTH := 26
const MEAL_ITEM := &"fried_pork"
const NEAR_TILES := [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, -1), Vector2i.ZERO]

var _lab: Node
var _epoch := -1
var _active := false
var _inventories: Dictionary = {}
var _drops: Dictionary = {}
var _pending_drops: Array[Dictionary] = []
var _camp: Dictionary = {}
var _next_id := 1
var _serial := 0
var _dirty := false
var _intents: Array[Dictionary] = []
var _last_action_ms: Dictionary[int, int] = {}
var _feedback: Dictionary[int, String] = {}
var _feedback_until: Dictionary[int, int] = {}
var _pending_feedback: Dictionary[int, String] = {}
var _visuals: Dictionary[int, Node3D] = {}
var _floor_recheck := 0.0

func configure(lab: Node) -> void:
	_lab = lab

func reset(epoch: int) -> void:
	_epoch = epoch
	_active = false
	_inventories.clear()
	_drops.clear()
	_pending_drops.clear()
	_camp.clear()
	_intents.clear()
	_last_action_ms.clear()
	_feedback.clear()
	_feedback_until.clear()
	_pending_feedback.clear()
	_next_id = 1
	_serial = 0
	_dirty = false
	_floor_recheck = 0.0
	_sync_visuals()

func begin(epoch: int) -> void:
	if _epoch != epoch:
		reset(epoch)
	if _active:
		return
	_active = true
	if _is_host() and is_instance_valid(_lab):
		for id: int in _lab.players:
			register_player(id)
		_dirty = true

func register_player(id: int) -> void:
	if _is_host() and id > 0 and not _inventories.has(id):
		_inventories[id] = {}
		_dirty = true

func has_tool(id: int, tool: int) -> bool:
	match tool:
		0: return true
		1: return int(_inventory(id).get(&"axe", 0)) > 0
		2: return int(_inventory(id).get(&"pick", 0)) > 0
	return false

func drop_item(kind: StringName, count: int, pos: Vector3, layer: int = 1) -> void:
	if not _is_host() or not _round_running() or count <= 0 or not pos.is_finite():
		return
	match kind:
		&"cap": kind = &"hard_cap"
		&"ore": kind = &"mycelium_ore"
		&"witness_soil": kind = &"soil"
	var item := _item(kind)
	if item == null or item.is_station:
		return
	var floor_pos := _find_floor(layer, pos, FLOOR_DEPTH)
	if floor_pos.is_finite():
		_spawn_drop(kind, count, floor_pos, layer)
	elif _pending_drops.size() < 96 and layer > 0:
		# A brush/tree edit may have just invalidated a collider. Retry after the physics sync.
		_pending_drops.append({"kind": kind, "count": count, "pos": pos, "layer": layer, "tries": 0})

func _spawn_drop(kind: StringName, count: int, floor_pos: Vector3, layer: int) -> void:
	for stack: Dictionary in _drops.values():
		if stack.layer == layer and stack.kind == kind and floor_pos.distance_squared_to(stack.pos) < 0.75 * 0.75:
			stack.count += count
			_dirty = true
			return
	_drops[_allocate_id()] = {"kind": kind, "count": count, "pos": floor_pos, "layer": layer}
	_dirty = true

func request_action(action: StringName) -> void:
	if not _round_running() or not _is_known_action(action):
		return
	if _is_host():
		_queue_action(HOST, action)
	elif _connected():
		_survival_request.rpc_id(HOST, _epoch, action)

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if not _round_running() or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	var key: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	if key == KEY_E:
		request_action(&"pickup")
		get_viewport().set_input_as_handled()

@rpc("any_peer", "call_remote", "reliable")
func _survival_request(epoch: int, action: StringName) -> void:
	if _is_host() and _round_running() and epoch == _epoch and _is_known_action(action):
		_queue_action(multiplayer.get_remote_sender_id(), action)

func _queue_action(id: int, action: StringName) -> void:
	if not _can_act(id) or _intents.size() >= 16:
		return
	var now := Time.get_ticks_msec()
	if now < int(_last_action_ms.get(id, -ACTION_INTERVAL_MS)) + ACTION_INTERVAL_MS:
		return
	_last_action_ms[id] = now
	_intents.append({"id": id, "action": action})

func _physics_process(delta: float) -> void:
	if not _round_running():
		return
	var host := _is_host()
	var scoped_visuals := _lab.has_method("survival_area_ready")
	if not host and not scoped_visuals:
		return
	_floor_recheck -= delta
	var recheck := _floor_recheck <= 0.0
	if recheck:
		_floor_recheck = 0.3
	if host:
		if recheck:
			_refresh_floor()
		for intent: Dictionary in _intents:
			_commit_action(intent.id, intent.action)
		_intents.clear()
		if _dirty:
			_publish()
			return
	if recheck and scoped_visuals:
		# Viewer motion can change residency without changing the replicated state.
		_sync_visuals()

func _commit_action(id: int, action: StringName) -> void:
	if not _can_act(id):
		return
	register_player(id)
	var layer: int = _lab.assignment.get(id, 0)
	var feet: Vector3 = _lab.combat_feet(id)
	match action:
		&"pickup": _pickup(id, layer, feet)
		&"eat": _eat(id)
		_: _craft(id, action, layer, feet)

func _pickup(id: int, layer: int, feet: Vector3) -> void:
	var nearest := _nearest_drop(layer, feet)
	if nearest == 0:
		_note(id, "附近没有可拾取的物品")
		return
	var stack: Dictionary = _drops[nearest]
	# The winner removes the stack on the host before the next queued action runs.
	_drops.erase(nearest)
	_add_item(id, stack.kind, stack.count)
	_note(id, "拾取：%s ×%d" % [_item_label(stack.kind), stack.count])

func _eat(id: int) -> void:
	if int(_inventory(id).get(MEAL_ITEM, 0)) < 1:
		_note(id, "背包里没有%s" % _item_label(MEAL_ITEM))
		return
	var meal := _item(MEAL_ITEM)
	if meal == null or not _lab.combat.has_method("apply_food"):
		_note(id, "暂时无法进食")
		return
	var accepted: Variant = _lab.combat.call("apply_food", id, meal.food_bonus_health, meal.food_bonus_stamina, meal.food_duration_seconds)
	if accepted is bool and not accepted:
		_note(id, "现在不能进食")
		return
	_add_item(id, MEAL_ITEM, -1)
	_note(id, "进食：生命 +%s，耐力 +%s（%s 分钟）" % [str(meal.food_bonus_health), str(meal.food_bonus_stamina), str(meal.food_duration_seconds / 60.0)])

func _craft(id: int, action: StringName, layer: int, feet: Vector3) -> void:
	var recipe := _recipe(action)
	if recipe == null:
		return
	var pack := _inventory(id)
	if _item(recipe.output).unique_in_inventory and int(pack.get(recipe.output, 0)) > 0:
		_note(id, "已经拥有%s" % _item_label(recipe.output))
		return
	for item: StringName in recipe.ingredients:
		if int(pack.get(item, 0)) < recipe.ingredients[item]:
			_note(id, "%s需要：%s" % [_item_label(recipe.output), _cost_text(recipe)])
			return
	if recipe.requires_working_pot and not _working_pot_near(layer, feet):
		_note(id, "需要靠近同层的%s和%s" % [_item_label(&"campfire"), _item_label(&"pot")])
		return
	if recipe.requires_campfire and not _camp_near(&"campfire", layer, feet, STATION_REACH):
		_note(id, "先靠近同层%s" % _item_label(&"campfire"))
		return
	var spot := Vector3.INF
	if recipe.place_in_world:
		if _camp_near(recipe.output, layer, feet, CAMP_SPACING):
			_note(id, "附近已经有%s" % _item_label(recipe.output))
			return
		spot = _placement(recipe, layer, feet)
		if not spot.is_finite():
			_note(id, "附近没有安全的空地")
			return
	for item: StringName in recipe.ingredients:
		_add_item(id, item, -recipe.ingredients[item])
	if recipe.place_in_world:
		_camp[_allocate_id()] = {"kind": recipe.output, "pos": spot, "layer": layer}
	else:
		_add_item(id, recipe.output, recipe.output_count)
	_note(id, ("放置：%s" if recipe.place_in_world else "制作：%s") % _item_label(recipe.output))

func _placement(recipe: Recipe, layer: int, feet: Vector3) -> Vector3:
	var p := _cell_at(feet + Vector3.UP * 0.18)
	# Do not build from midair or through roofs; look for nearby level / step-down tiles.
	var under_feet := _find_floor(layer, feet + Vector3.UP * 0.1, 2)
	if not under_feet.is_finite() or absf(under_feet.y - feet.y) > 0.45:
		return Vector3.INF
	var best := Vector3.INF
	var best_distance := STATION_REACH * STATION_REACH
	for offset: Vector2i in NEAR_TILES:
		var point := Vector3(p.x + offset.x + 0.5, feet.y + 0.25, p.z + offset.y + 0.5)
		var spot := _find_floor(layer, point, 2, 0.75)
		if not spot.is_finite() or absf(spot.y - feet.y) > 1.1 or not _clear_path(layer, feet, spot):
			continue
		if recipe.requires_campfire and not _camp_near(&"campfire", layer, spot, STATION_REACH):
			continue
		var blocked := false
		for entry: Dictionary in _camp.values():
			if entry.layer == layer and (spot.distance_squared_to(entry.pos) < 0.8 * 0.8 \
					or (entry.kind == recipe.output and spot.distance_squared_to(entry.pos) < CAMP_SPACING * CAMP_SPACING)):
				blocked = true
		for other: int in _lab.players:
			if _lab.assignment.get(other, 0) == layer and spot.distance_squared_to(_lab.combat_feet(other)) < 0.86 * 0.86:
				blocked = true
		var distance := spot.distance_squared_to(feet)
		if not blocked and distance < best_distance:
			best = spot
			best_distance = distance
	return best

func _working_pot_near(layer: int, feet: Vector3) -> bool:
	for entry: Dictionary in _camp.values():
		if entry.kind == &"pot" and _entry_near(entry, layer, feet, STATION_REACH):
			# Require the same fire to be accessible from both the pot and the player.
			for fire: Dictionary in _camp.values():
				if fire.kind == &"campfire" and _entry_near(fire, layer, feet, STATION_REACH) \
						and _entry_near(fire, layer, entry.pos, STATION_REACH):
					return true
	return false

func _camp_near(kind: StringName, layer: int, feet: Vector3, reach: float) -> bool:
	for entry: Dictionary in _camp.values():
		if entry.kind == kind and _entry_near(entry, layer, feet, reach):
			return true
	return false

func _entry_near(entry: Dictionary, layer: int, feet: Vector3, reach: float) -> bool:
	return entry.layer == layer and feet.distance_squared_to(entry.pos) <= reach * reach \
		and _has_floor(layer, entry.pos) and _clear_path(layer, feet, entry.pos)

func _nearest_drop(layer: int, feet: Vector3) -> int:
	var best := 0
	var best_distance := INF
	for key: int in _drops:
		var entry: Dictionary = _drops[key]
		if _entry_near(entry, layer, feet, PICKUP_REACH):
			var distance := feet.distance_squared_to(entry.pos)
			if distance < best_distance:
				best = key
				best_distance = distance
	return best

func _terrain(layer: int) -> Node3D:
	if layer <= 0 or not is_instance_valid(_lab) or not _lab.stages.has(layer):
		return null
	var terrain: Node3D = _lab.stages[layer].terrain
	return terrain if is_instance_valid(terrain) and terrain.data_is_ready() else null

func _cell_at(pos: Vector3) -> Vector3i:
	return Vector3i(floori(pos.x), floori(pos.y), floori(pos.z))

func _find_floor(layer: int, pos: Vector3, depth: int, min_normal: float = 0.2) -> Vector3:
	var floor_pos: Variant = _probe_floor(layer, pos, depth, min_normal)
	return floor_pos if floor_pos is Vector3 else Vector3.INF

## null is unknown (a streamed probe is not resident); Vector3.INF is a known miss.
func _probe_floor(layer: int, pos: Vector3, depth: int, min_normal: float = 0.2) -> Variant:
	if not pos.is_finite() or layer <= 0:
		return Vector3.INF
	if _lab.has_method("survival_floor_ready") and not _lab.survival_floor_ready(layer, pos, depth):
		return null
	if _lab.has_method("survival_floor"):
		var result: Dictionary = _lab.survival_floor(layer, pos)
		var point: Vector3 = result.get("position", Vector3.INF)
		var normal: Vector3 = result.get("normal", Vector3.ZERO)
		if point.is_finite() and normal.is_finite() and normal.y >= min_normal and point.y >= pos.y - depth and point.y <= pos.y + 0.85:
			return point
		return Vector3.INF
	var terrain := _terrain(layer)
	if terrain == null:
		return Vector3.INF
	var local_pos := terrain.to_local(pos)
	var cell := _cell_at(local_pos + Vector3.UP * 0.06)
	# A center inside its support (some combat drops) may use the immediately higher surface.
	if terrain.cell(cell) != Layout.Cell.AIR:
		cell += Vector3i.UP
		if terrain.cell(cell) != Layout.Cell.AIR:
			return Vector3.INF
	for step: int in range(depth):
		var air := cell - Vector3i.UP * step
		if terrain.cell(air) == Layout.Cell.AIR and terrain.cell(air - Vector3i.UP) != Layout.Cell.AIR:
			return terrain.to_global(Vector3(local_pos.x, air.y, local_pos.z))
	return Vector3.INF

func _has_floor(layer: int, pos: Vector3) -> bool:
	return _matches_floor(_probe_floor(layer, pos, 1), pos)

func _matches_floor(floor_pos: Variant, pos: Vector3) -> bool:
	return floor_pos is Vector3 and floor_pos.is_finite() and floor_pos.distance_squared_to(pos) <= 0.22 * 0.22

func _clear_path(layer: int, feet: Vector3, target: Vector3) -> bool:
	var start := feet + Vector3.UP * 0.55
	var end := target + Vector3.UP * 0.35
	if _lab.has_method("survival_clear_path"):
		return _lab.survival_clear_path(layer, start, end)
	if _lab.has_method("survival_floor"):
		var query := PhysicsRayQueryParameters3D.create(start, end, 1)
		query.hit_from_inside = true
		return get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	var terrain := _terrain(layer)
	if terrain == null:
		return false
	var a := terrain.to_local(start)
	var b := terrain.to_local(end)
	var steps := maxi(1, ceili(a.distance_to(b) * 7.0))
	for i: int in range(steps + 1):
		if terrain.cell(_cell_at(a.lerp(b, float(i) / float(steps)))) != Layout.Cell.AIR:
			return false
	return true

func _refresh_floor() -> void:
	for i: int in range(_pending_drops.size() - 1, -1, -1):
		var pending: Dictionary = _pending_drops[i]
		var spot: Variant = _probe_floor(pending.layer, pending.pos, FLOOR_DEPTH)
		if spot == null:
			continue
		var all_ready := true
		if not spot.is_finite() and pending.tries >= 2:
			for offset: Vector2i in NEAR_TILES:
				var near: Vector3 = pending.pos + Vector3(offset.x, 0, offset.y) * 0.8
				var candidate: Variant = _probe_floor(pending.layer, near, FLOOR_DEPTH)
				if candidate == null:
					all_ready = false
				elif candidate.is_finite():
					spot = candidate
					break
		if spot.is_finite():
			_spawn_drop(pending.kind, pending.count, spot, pending.layer)
			_pending_drops.remove_at(i)
		elif all_ready:
			pending.tries += 1
			if pending.tries >= 6:
				_pending_drops.remove_at(i)
	for entry_id: int in _drops.keys():
		var entry: Dictionary = _drops[entry_id]
		var floor_pos: Variant = _probe_floor(entry.layer, entry.pos, 1)
		if floor_pos == null or _matches_floor(floor_pos, entry.pos):
			entry.erase("floor_misses")
			continue
		# Collider rebuilds can briefly miss a surface. Never publish a relocation on the first miss.
		entry.floor_misses = mini(int(entry.get("floor_misses", 0)) + 1, 4)
		if entry.floor_misses < 4:
			continue
		var lower: Variant = _probe_floor(entry.layer, entry.pos, FLOOR_DEPTH)
		if lower == null:
			continue
		if lower.is_finite():
			entry.pos = lower
			entry.erase("floor_misses")
		else:
			_drops.erase(entry_id)
		_dirty = true
	for entry_id: int in _camp.keys():
		var entry: Dictionary = _camp[entry_id]
		var floor_pos: Variant = _probe_floor(entry.layer, entry.pos, 1)
		if floor_pos == null or _matches_floor(floor_pos, entry.pos):
			entry.erase("floor_misses")
			continue
		entry.floor_misses = int(entry.get("floor_misses", 0)) + 1
		if entry.floor_misses >= 4:
			_camp.erase(entry_id)
			_dirty = true

func _allocate_id() -> int:
	var id := _next_id
	_next_id += 1
	return id

func _inventory(id: int) -> Dictionary:
	return _inventories.get(id, {})

func _add_item(id: int, kind: StringName, delta: int) -> void:
	var pack := _inventory(id)
	var after := int(pack.get(kind, 0)) + delta
	if after > 0:
		pack[kind] = after
	else:
		pack.erase(kind)
	_dirty = true

func _catalog() -> ConfigCatalog:
	# The custom SceneTree smoke tests preload Survival before the autoload globals are registered.
	return get_node("/root/ConfigManage") as ConfigCatalog

func _item(id: StringName) -> Item:
	return _catalog().item(id) as Item

func _item_label(id: StringName) -> String:
	var item := _item(id)
	return item.display_name if item != null else String(id)

func _ordered_item_ids(pack: Dictionary) -> Array[StringName]:
	var ids: Array[StringName] = []
	for id: StringName in pack:
		if _item(id) != null:
			ids.append(id)
	ids.sort_custom(func(a: StringName, b: StringName) -> bool:
		var left := _item(a).sort_order
		var right := _item(b).sort_order
		return String(a) < String(b) if left == right else left < right)
	return ids

func _ordered_recipe_ids() -> Array[StringName]:
	var catalog := _catalog()
	var ids: Array[StringName] = []
	for id: StringName in catalog.recipes:
		if catalog.recipe(id) is Recipe:
			ids.append(id)
	ids.sort_custom(func(a: StringName, b: StringName) -> bool:
		var left := (catalog.recipe(a) as Recipe).sort_order
		var right := (catalog.recipe(b) as Recipe).sort_order
		return String(a) < String(b) if left == right else left < right)
	return ids

func _is_known_action(action: StringName) -> bool:
	return action == &"pickup" or action == &"eat" or _catalog().recipe(action) is Recipe

func _recipe(action: StringName) -> Recipe:
	var recipe := _catalog().recipe(action) as Recipe
	if recipe == null:
		return null
	var output := _item(recipe.output)
	if output == null or recipe.place_in_world != output.is_station or recipe.output_count <= 0:
		return null
	for id: StringName in recipe.ingredients:
		var ingredient := _item(id)
		if ingredient == null or ingredient.is_station or recipe.ingredients[id] <= 0:
			return null
	return recipe

func _can_act(id: int) -> bool:
	return is_instance_valid(_lab) and _lab.players.has(id) and _lab.assignment.get(id, 0) > 0 \
		and _lab.combat_can_act(id) and _lab.combat.is_alive(id) and _lab.combat_feet(id).is_finite()

func _round_running() -> bool:
	return _active and is_instance_valid(_lab) and _lab.combat_running() and _lab.combat.round_id == _epoch

func _connected() -> bool:
	return is_inside_tree() and multiplayer.has_multiplayer_peer() \
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

func _is_host() -> bool:
	return _connected() and multiplayer.is_server()

func _note(id: int, text: String) -> void:
	_feedback[id] = text
	_feedback_until[id] = Time.get_ticks_msec() + 3200
	_pending_feedback[id] = text
	_dirty = true

func _publish() -> void:
	_dirty = false
	_serial += 1
	_sync_visuals()
	for id: int in multiplayer.get_peers():
		if _lab.players.has(id):
			_receive_snapshot.rpc_id(id, _epoch, _serial, _inventory(id), _drops, _camp, _pending_feedback.get(id, ""))
	_pending_feedback.clear()

@rpc("authority", "call_remote", "reliable")
func _receive_snapshot(epoch: int, serial: int, pack: Dictionary, drops: Dictionary, camp: Dictionary, feedback: String) -> void:
	if _is_host() or not _round_running() or epoch != _epoch or serial <= _serial:
		return
	_serial = serial
	var id := multiplayer.get_unique_id()
	_inventories[id] = pack
	_drops = drops
	_camp = camp
	if not feedback.is_empty():
		_feedback[id] = feedback
		_feedback_until[id] = Time.get_ticks_msec() + 3200
	_sync_visuals()

## Read-only projection for the local HUD and menus. Authority still uses _craft.
func ui_model(id: int, station: String) -> Dictionary:
	var pack := _inventory(id)
	var items: Array[Dictionary] = []
	for item: StringName in _ordered_item_ids(pack):
		if int(pack.get(item, 0)) > 0:
			items.append({"id": item, "label": _item_label(item), "count": pack[item]})
	var rows: Array[Dictionary] = []
	var can_act := _can_act(id)
	var layer: int = _lab.assignment.get(id, 0)
	var feet: Vector3 = _lab.combat_feet(id) if can_act else Vector3.ZERO
	var hot_pot := can_act and _working_pot_near(layer, feet)
	var fire := can_act and _camp_near(&"campfire", layer, feet, STATION_REACH)
	for action: StringName in _ordered_recipe_ids():
		var recipe := _recipe(action)
		if recipe == null or recipe.requires_working_pot != (station == "pot"):
			continue
		var ingredients: Array[String] = []
		var missing := false
		for item: StringName in recipe.ingredients:
			var have := int(pack.get(item, 0))
			var need: int = recipe.ingredients[item]
			ingredients.append("%s %d / %d" % [_item_label(item), have, need])
			missing = missing or have < need
		var reason := ""
		if not can_act:
			reason = "当前不能制作"
		elif _item(recipe.output).unique_in_inventory and int(pack.get(recipe.output, 0)) > 0:
			reason = "已拥有"
		elif recipe.requires_working_pot and not hot_pot:
			reason = "需要靠近有%s的%s" % [_item_label(&"campfire"), _item_label(&"pot")]
		elif recipe.requires_campfire and not fire:
			reason = "需要靠近%s" % _item_label(&"campfire")
		elif missing:
			reason = "材料不足"
		rows.append({"action": recipe.id, "label": _item_label(recipe.output), "ingredients": ingredients, "reason": reason, "enabled": reason.is_empty()})
	var drop := _nearest_drop(layer, feet) if can_act else 0
	var prompt := ""
	if drop != 0:
		var entry: Dictionary = _drops[drop]
		prompt = "E 拾取 %s ×%d" % [_item_label(entry.kind), entry.count]
	elif hot_pot:
		prompt = "E 使用%s" % _item_label(&"pot")
	var feedback := String(_feedback.get(id, "")) if Time.get_ticks_msec() < int(_feedback_until.get(id, 0)) else ""
	return {"items": items, "recipes": rows, "station": station, "feedback": feedback,
		"pot_ready": hot_pot, "pick_up_near": drop != 0, "prompt": prompt, "has_fire": fire}

func hud_text(id: int) -> String:
	if not _round_running() or not _lab.players.has(id) or _lab.assignment.get(id, 0) <= 0:
		return ""
	var pack := _inventory(id)
	var items := PackedStringArray()
	for item: StringName in _ordered_item_ids(pack):
		if pack.has(item):
			items.append("%s %d" % [_item_label(item), pack[item]])
	var info := "背包：%s\nE 拾取 · 4 斧 · 5 %s · 6 锅 · 7 %s · 8 吃 · 9 镐" % ["空" if items.is_empty() else "  ".join(items), _item_label(&"campfire"), _item_label(MEAL_ITEM)]
	if Time.get_ticks_msec() < int(_feedback_until.get(id, 0)):
		return info + "\n" + String(_feedback.get(id, ""))
	var layer: int = _lab.assignment[id]
	var feet: Vector3 = _lab.combat_feet(id)
	var nearest := _nearest_drop(layer, feet)
	if nearest != 0:
		var stack: Dictionary = _drops[nearest]
		return info + "\nE 拾取 %s ×%d" % [_item_label(stack.kind), stack.count]
	if _working_pot_near(layer, feet):
		return info + "\n%s与%s可用 · 7 %s" % [_item_label(&"campfire"), _item_label(&"pot"), _item_label(MEAL_ITEM)]
	return info

func _cost_text(recipe: Recipe) -> String:
	var parts := PackedStringArray()
	for item: StringName in recipe.ingredients:
		parts.append("%s ×%d" % [_item_label(item), recipe.ingredients[item]])
	return " + ".join(parts)

func _sync_visuals() -> void:
	var scoped := is_instance_valid(_lab) and _lab.has_method("survival_area_ready")
	for id: int in _visuals.keys():
		if not _drops.has(id) and not _camp.has(id):
			_remove_visual(id)
	for id: int in _drops:
		_sync_entry_visual(id, _drops[id], false, scoped)
	for id: int in _camp:
		_sync_entry_visual(id, _camp[id], true, scoped)

func _remove_visual(id: int) -> void:
	var visual: Node3D = _visuals.get(id)
	if visual != null:
		remove_child(visual)
		visual.queue_free()
		_visuals.erase(id)

func _sync_entry_visual(id: int, entry: Dictionary, is_camp: bool, scoped: bool) -> void:
	if scoped and not _lab.survival_area_ready(entry.layer, entry.pos, 0.5):
		_remove_visual(id)
		return
	_draw_entry(id, entry, is_camp)

func _draw_entry(id: int, entry: Dictionary, is_camp: bool) -> void:
	var visual: Node3D = _visuals.get(id)
	var item := _item(entry.kind)
	if item == null:
		return
	if visual == null:
		visual = Node3D.new()
		visual.name = ("Camp_" if is_camp else "Drop_") + str(id)
		add_child(visual)
		_visuals[id] = visual
		if is_camp:
			if item.station_scene != null:
				visual.add_child(item.station_scene.instantiate())
		else:
			var gem := BoxMesh.new()
			gem.size = Vector3(0.27, 0.27, 0.27)
			var part := _mesh(visual, gem, item.drop_color, Vector3.UP * 0.25, 0.25)
			part.rotation_degrees = Vector3(20, 38, 24)
		var marker := Label3D.new()
		marker.name = "Marker"
		marker.position.y = 0.86 if is_camp else 0.51
		marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		marker.font_size = 30
		marker.pixel_size = 0.005
		marker.modulate = Color("ffe2ac") if is_camp else Color("fff1cf")
		visual.add_child(marker)
	visual.global_position = entry.pos
	var label := visual.get_node("Marker") as Label3D
	label.text = item.display_name if is_camp else "%s ×%d" % [item.display_name, entry.count]

func _mesh(parent_node: Node3D, mesh: Mesh, color: Color, at: Vector3, emission: float = 0.0) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	if emission > 0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = emission
	part.material_override = mat
	parent_node.add_child(part)
	return part
