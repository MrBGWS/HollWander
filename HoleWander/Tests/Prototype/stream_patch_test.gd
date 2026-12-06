extends Node3D
const Terrain = preload("res://Prefab/Streaming/Core/stream_terrain.gd")
const Journal = preload("res://Prefab/Streaming/block_journal.gd")
const Inbox = preload("res://Prefab/Streaming/block_inbox.gd")

func _ready() -> void:
	print("[StreamPatch] START")
	_run.call_deferred()

func _make_terrain(y: float) -> Terrain:
	var terrain := Terrain.new()
	terrain.configure(19, 1)
	terrain.position.y = y
	var viewer := VoxelViewer.new()
	viewer.view_distance = 40
	viewer.position.y = -8.0
	terrain.add_child(viewer)
	add_child(terrain)
	return terrain

func _run() -> void:
	var host := _make_terrain(0)
	var replica := _make_terrain(-72)
	var journal := Journal.new()
	host.blocks_edited.connect(journal.record)
	for i in 1500:
		if host.area_ready(Vector3.ZERO, 6) and replica.area_ready(Vector3.DOWN * 72, 6):
			break
		await get_tree().process_frame
		if i % 3 == 0:
			OS.delay_msec(2)
	var ok := host.edit_brush(Vector3(-0.3, -1, 0), 2.5, false)
	ok = host.edit_brush(Vector3(-0.3, -1, 0), 3.2, false) and ok
	var block_size := host.get_data_block_size()
	var entries := journal.within(Vector2.ZERO, 16, block_size)
	var negative := false
	var positive := false
	var cumulative := false
	var sample_count := 0
	var inbox := Inbox.new()
	inbox.reset(11)
	for entry: Dictionary in entries:
		ok = not inbox.offer(10, entry) and inbox.offer(11, entry) and not inbox.offer(11, entry) and ok
	ok = inbox.flush(func(_block, _samples): return false) == 0 and ok
	ok = inbox.flush(replica.apply_block_samples) == entries.size() and ok
	for entry: Dictionary in entries:
		var block: Vector3i = entry.block
		negative = negative or block.x < 0
		positive = positive or block.x >= 0
		cumulative = cumulative or entry.revision == 2
		ok = not inbox.offer(11, entry) and ok
		for address: int in entry.samples:
			@warning_ignore("integer_division")
			var offset := Vector3i(address % block_size, (address / block_size) % block_size, address / (block_size * block_size))
			var sample := Vector3(block * block_size + offset)
			ok = is_equal_approx(host.density_at(sample), replica.density_at(sample + Vector3.DOWN * 72)) and ok
			sample_count += 1
	ok = ok and negative and positive and cumulative and sample_count > 0
	ok = journal.within(Vector2(500, 500), 32, block_size).is_empty() and ok
	var refill := Vector3(0, -1, 0)
	ok = host.density_at(refill) > 0.0 and ok
	ok = host.edit_brush(refill, 1.3, false, true) and host.density_at(refill) < 0.0 and ok
	for entry: Dictionary in journal.within(Vector2.ZERO, 16, block_size):
		inbox.offer(11, entry)
	inbox.flush(replica.apply_block_samples)
	ok = is_equal_approx(host.density_at(refill), replica.density_at(refill + Vector3.DOWN * 72)) and ok
	ok = not host.edit_brush(Vector3(0, -22, 0), 1.3, false, true) and ok
	print("[StreamPatch] ", "PASS" if ok else "FAIL", ": ", sample_count, " exact samples across ", entries.size(), " blocks")
	get_tree().quit(0 if ok else 1)
