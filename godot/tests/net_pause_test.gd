extends SceneTree
## A driver at 50 m/s goes silent for 2 s (window covered: the browser stops their game, car included),
## with and without the "I'm hidden" goodbye packet, then drives on. And one who crashes to a dead stop.
## Their car on our screen may ease back, but must not visibly drive backwards.
##   godot --headless --path godot --script res://tests/net_pause_test.gd

const LATE := 0.15


func _init() -> void:
	var ok := true
	for kind in ["covered", "covered, no goodbye", "crash"]:
		var res := _sim(kind)
		print("  ", kind, ": ", res)
		if kind == "covered, no goodbye": # nothing to go by: rolls on, then jumps back once
			ok = ok and res.overshoot < 45.0 and res.end_err < 1.0
		else:
			ok = ok and res.back_speed <= 2.1 and res.overshoot < 10.0 and res.end_err < 1.0 # 0.8 m = one frame
	print("NET PAUSE TEST ", "OK" if ok else "FAILED")
	quit(0 if ok else 1)


func _sim(kind: String) -> Dictionary:
	var riv = load("res://scripts/rivals.gd").new()
	var r = riv.Racer.new()
	r.net_id = "p1"
	riv.net_racers.append(r)
	var dt := 1.0 / 60.0
	var s := 0.0
	var prev := 0.0
	var back := 0.0
	var over := 0.0
	var queue: Array = []
	for f in 60 * 14:
		var t := f * dt
		var paused := t >= 4.0 and t < 6.0
		var v := 0.0 if paused else 50.0
		s += v * dt
		if f % 2 == 0 and (not paused or kind == "crash" or (kind == "covered" and t < 4.03)):
			queue.append([t + LATE, s, v])
		while not queue.is_empty() and queue[0][0] <= t:
			var p: Array = queue.pop_front()
			riv.apply_net_state("p1", p[1], 3.0, 0.0, 0.0, p[2], 0.0, -1.0, LATE)
		riv._update_net_racers(dt)
		if t > 1.0:
			back = maxf(back, (prev - r.d_s) / dt)
			over = maxf(over, r.d_s - s)
		prev = r.d_s
	var end := absf(r.d_s - s)
	riv.free()
	return {"back_speed": snappedf(back, 0.01), "overshoot": snappedf(over, 0.1), "end_err": snappedf(end, 0.01)}
