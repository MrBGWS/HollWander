extends RefCounted
## Play sender-time poses behind the live simulation. Never simulate gravity
## or extrapolate the remote replica through its next landing.
const DELAY := 0.12
const MAX_SAMPLES := 24
var _poses: Array[Vector3] = []
var _times: Array[float] = []
var _clock := 0.0

func push(stamp: float, position: Vector3) -> void:
	if not _times.is_empty() and stamp <= _times.back():
		return
	if _times.is_empty():
		_clock = stamp - DELAY
	_poses.append(position)
	_times.append(stamp)
	if _times.size() > MAX_SAMPLES:
		_times.pop_front()
		_poses.pop_front()

func advance(delta: float, fallback: Vector3) -> Vector3:
	if _times.is_empty():
		return fallback
	var buffered: float = _times.back() - _clock
	# Slowly recenter the buffer after jitter, without reversing playback time.
	var rate := clampf(1.0 + (buffered - DELAY) * 2.0, 0.85, 1.15)
	_clock = minf(float(_times.back()), _clock + delta * rate)
	while _times.size() >= 2 and _times[1] <= _clock:
		_times.pop_front()
		_poses.pop_front()
	if _times.size() == 1 or _clock <= _times[0]:
		return _poses[0]
	return _poses[0].lerp(_poses[1], inverse_lerp(_times[0], _times[1], _clock))
