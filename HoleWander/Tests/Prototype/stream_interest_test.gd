extends Node
const Interest = preload("res://Prefab/Streaming/column_interest.gd")

func _ready() -> void:
	print("[StreamInterest] START")
	var centers: Dictionary[int, Vector3] = {1: Vector3(-160, 0, -12), 2: Vector3(160, -72, 12)}
	var depths: Dictionary[int, int] = {1: 1, 2: 2}
	var keys := Interest.union_for(centers, depths, 64.0)
	var ok := Interest.column_at(Vector2(-0.01, -32.01)) == Vector2i(-1, -2)
	ok = ok and keys.has(Vector3i(-5, 1, -1)) and keys.has(Vector3i(5, 2, 0))
	ok = ok and not keys.has(Vector3i(0, 1, 0)) and not keys.has(Vector3i(0, 2, 0)) and keys.size() < 65
	print("[StreamInterest] ", "PASS" if ok else "FAIL", " · ", keys.size(), " columns")
	get_tree().quit(0 if ok else 1)
