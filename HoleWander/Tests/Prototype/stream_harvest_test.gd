extends Node
const Ledger = preload("res://Prefab/Streaming/Ecology/harvest_ledger.gd")

func _ready() -> void:
	print("[StreamHarvest] START")
	var ledger := Ledger.new()
	var tree := Vector3i(-3, 2, 7)
	var foot := Vector3(-81, -2, 228)
	var first := ledger.damage(1, tree, 4, 1, foot)
	var ok: bool = first.hp == 3 and first.revision == 1 and first.drop == 0
	ok = ok and ledger.state(2, tree).is_empty() and ledger.collect(1, tree, 2).is_empty()
	var repl_columns: Array[Vector2i] = [Vector2i(-3, 7)]
	ok = ok and ledger.within(1, repl_columns).has(tree) and ledger.within(2, repl_columns).is_empty()
	var felled := ledger.damage(1, tree, 4, 3, foot)
	ok = ok and felled.hp == 0 and felled.drop == 3 and felled.foot == foot
	ok = ok and ledger.damage(1, tree, 4, 5, foot).is_empty()
	# Returned snapshots are independent of the journal and each other.
	felled.drop = 99
	ok = ok and ledger.state(1, tree).drop == 3
	var picked := ledger.collect(1, tree, 2)
	ok = ok and picked.hp == 0 and picked.drop == 0 and picked.revision == 3
	ok = ok and ledger.collect(1, tree, 3).is_empty() and ledger.wood(2) == 3 and ledger.wood(3) == 0
	ledger.clear()
	ok = ok and ledger.state(1, tree).is_empty() and ledger.wood(2) == 0
	print("[StreamHarvest] ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)
