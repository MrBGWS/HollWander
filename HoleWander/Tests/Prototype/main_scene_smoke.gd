extends Node


func _ready() -> void:
	print("[main scene] START")
	_run.call_deferred()


func _run() -> void:
	var path := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	var packed := load(path) as PackedScene if not path.is_empty() else null
	if packed == null:
		_fail("cannot load the configured F5 scene: " + path)
		return
	var run := packed.instantiate()
	if run == null:
		_fail("cannot instantiate the configured F5 scene: " + path)
		return
	add_child(run)
	await get_tree().process_frame
	if not run.has_method("_stream_enabled") or not run.call("_stream_enabled"):
		_fail("F5 does not activate the streaming route")
		return
	for node_path in [^"Shell", ^"Levels", ^"Players", ^"Combat", ^"Survival", ^"RunUI"]:
		if not run.has_node(node_path):
			_fail("F5 is missing %s" % node_path)
			return
	if not is_instance_valid(run.get_node(^"Combat").get("boss")):
		_fail("the dynamically loaded boss was not installed")
		return
	print("[main scene] PASS: ", path)
	get_tree().quit(0)


func _fail(reason: String) -> void:
	push_error("[main scene] FAIL: " + reason)
	get_tree().quit(1)
