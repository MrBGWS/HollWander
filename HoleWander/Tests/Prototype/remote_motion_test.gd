extends Node

const Motion = preload("res://Prefab/CoopLab/remote_motion.gd")

func _ready() -> void:
	print("[RemoteMotion] START")
	var track := Motion.new()
	var previous := Vector3(0, 30, 0)
	var failures := 0
	var frames_moving := 0
	var midfall_holds := 0
	for frame in 320:
		var t := frame / 120.0
		# 20 Hz sender, alternating 0–25 ms delay and a dropped packet in freefall.
		for index in 49:
			if index == 22 or index * 6 + (index % 2) * 3 != frame:
				continue
			var stamp := index / 20.0
			track.push(stamp, Vector3(0, maxf(0.0, 30.0 - 9.0 * stamp * stamp), 0))
			track.push(stamp - 0.01, Vector3(0, 500, 0)) # stale sample
		var shown := track.advance(1.0 / 120.0, previous)
		if shown.y > previous.y + 0.0001 or shown.y < 0.0 or previous.y - shown.y > 0.38:
			failures += 1
		if shown.y < previous.y - 0.00001:
			frames_moving += 1
		elif shown.y > 4.0 and shown.y < 24.0:
			midfall_holds += 1
		previous = shown
	if not is_zero_approx(previous.y) or frames_moving < 190 or midfall_holds > 2:
		failures += 1
	print("[RemoteMotion] %s moving=%d holds=%d failures=%d" % ["PASS" if failures == 0 else "FAIL", frames_moving, midfall_holds, failures])
	get_tree().quit(0 if failures == 0 else 1)
