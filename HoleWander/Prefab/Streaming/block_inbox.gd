extends RefCounted
## Guest-side revision gate. Residency and epoch are checked independently.
var epoch := -1
var _pending: Dictionary[Vector3i, Dictionary] = {}
var _applied: Dictionary[Vector3i, int] = {}

func reset(new_epoch: int) -> void:
	epoch = new_epoch
	_pending.clear()
	_applied.clear()

func offer(packet_epoch: int, entry: Dictionary) -> bool:
	if packet_epoch != epoch or not entry.get("block") is Vector3i or not entry.get("revision") is int or not entry.get("samples") is Dictionary:
		return false
	var block: Vector3i = entry.block
	var revision: int = entry.revision
	if revision <= maxi(_applied.get(block, 0), int(_pending.get(block, {}).get("revision", 0))):
		return false
	_pending[block] = entry.duplicate(true)
	return true

func flush(apply_samples: Callable, max_checks := 16) -> int:
	var applied := 0
	if max_checks <= 0:
		return applied
	for block: Vector3i in _pending.keys().slice(0, max_checks):
		var entry: Dictionary = _pending[block]
		_pending.erase(block)
		if apply_samples.call(block, entry.samples):
			_applied[block] = entry.revision
			applied += 1
		else:
			# Rotate unavailable blocks behind ready work rather than starving it.
			_pending[block] = entry
	return applied

func has_pending_matching(matches: Callable) -> bool:
	for block: Vector3i in _pending:
		if matches.call(block):
			return true
	return false

func forget_outside(keep: Callable) -> void:
	for block: Vector3i in _pending.keys():
		if not keep.call(block):
			_pending.erase(block)
