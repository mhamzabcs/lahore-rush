extends SceneTree
## Remote-car smoothness over a tunnel: a car at a varying speed, its packets delivered in order (TCP)
## with jitter and the odd stall, on two machines whose clocks disagree. The ghost must stay near the
## true position and never step backwards.
##   godot --headless --path godot --script res://tests/net_jitter_test.gd

const BASE := 0.15 # one way, seconds, sender -> relay -> us
const CLOCK_SKEW := 5000.0


class FakeMain:
	var rivals
	var traffic = null


func _init() -> void:
	var plain := _sim(false)
	var res := _sim(true)
	print("  without send times: ", plain)
	print("  with send times:    ", res)
	var both := _sim(true, true)
	print("  direct link:        ", both)
	var ok: bool = both.back == 0 and both.err_p95 < 0.5 and both.wobble_p99 < 2.0 and res.back == 0 and res.err_p95 < 1.6 and res.wobble_p99 < 2.0 and res.yaw_p95 < 0.08
	print("NET JITTER TEST ", "OK" if ok else "FAILED")
	quit(0 if ok else 1)


## One minute at 45-70 m/s with hard braking and weaving. The sender's position is its last 120 Hz physics
## step; both machines draw at 60 fps, with the clock read a few ms into the frame.
## `switch`: halfway, packets start coming over a direct link instead: 15 ms, some lost, some out of order.
func _sim(stamped: bool, switch := false) -> Dictionary:
	var net = load("res://scripts/net.gd").new()
	var riv = load("res://scripts/rivals.gd").new()
	var fm := FakeMain.new()
	fm.rivals = riv
	net.main = fm
	net.lag = BASE * 0.5
	var r = riv.Racer.new()
	r.net_id = "p1"
	riv.net_racers.append(r)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var dt := 1.0 / 60.0
	var tick := 1.0 / 120.0
	var ss: Array = [] # truth at every physics step
	var vv: Array = []
	var s := 0.0
	var v := 50.0
	for i in 120 * 61:
		var t := i * tick
		v = clampf(v + (-14.0 if fmod(t, 6.0) > 5.0 else 8.0) * tick, 40.0, 70.0)
		s += v * tick
		ss.append(s)
		vv.append(v)
	var queue: Array = []
	var next_send := 0.0
	var last_arrive := 0.0
	var errs: Array = []
	var wobbles: Array = []
	var yaws: Array = []
	var back := 0
	var prev := 0.0
	var prev_v := 0.0
	for f in 60 * 60:
		var t := f * dt
		if t >= next_send:
			next_send += net.SEND_EVERY
			var st := t + 0.0037 + rng.randf() * 0.004 # sender's clock when it sends
			var i := int(st / tick)
			var hold := rng.randf_range(0.2, 0.4) if rng.randf() < 0.2 * net.SEND_EVERY else 0.0
			last_arrive = maxf(last_arrive, st + BASE + rng.randf() * rng.randf() * 0.12 + hold)
			var m := {"t": "s", "id": "p1", "lag": BASE * 0.5, "s": ss[i], "d": 3.0, "y": 0.0, "yaw": 0.25 * sin(st * 2.0), "vs": vv[i], "vd": 0.0}
			if stamped:
				m["at"] = net.sample_time(st, st / tick - i) + CLOCK_SKEW
			if switch and t > 30.0:
				if rng.randf() > 0.05:
					queue.append([st + 0.015 + rng.randf() * 0.05, m])
					queue.sort_custom(func(a, b): return a[0] < b[0])
			else:
				queue.append([last_arrive, m])
			if switch and t > 28.0 and net.rtc.peers.is_empty(): # the link is up, its pings answered
				var peer = net.rtc.Link.new()
				peer.samples = [[0.03, CLOCK_SKEW]]
				net.rtc.peers["p1"] = [peer]
		var now := t + rng.randf() * 0.003
		riv._update_net_racers(dt) # as in the game: main moves the cars, then its child net reads the socket
		while not queue.is_empty() and queue[0][0] <= t:
			net._on_msg(queue.pop_front()[1], now)
		if t > (31.0 if switch else 3.0): # after a switch, only the direct part
			errs.append(absf(r.d_s - ss[int(t / tick)]))
			yaws.append(absf(wrapf(r.d_yaw - 0.25 * sin(t * 2.0), -PI, PI)))
			var shown_v: float = (r.d_s - prev) / dt
			wobbles.append(absf(shown_v - prev_v)) # m/s the shown speed changes from one frame to the next
			prev_v = shown_v
			if r.d_s < prev:
				back += 1
		prev = r.d_s
	errs.sort()
	wobbles.sort()
	yaws.sort()
	net.free()
	riv.free()
	return {"err_p95": snappedf(errs[int(errs.size() * 0.95)], 0.01), "err_max": snappedf(errs[-1], 0.01),
		"wobble_p95": snappedf(wobbles[int(wobbles.size() * 0.95)], 0.01), "wobble_p99": snappedf(wobbles[int(wobbles.size() * 0.99)], 0.01),
		"yaw_p95": snappedf(yaws[int(yaws.size() * 0.95)], 0.001), "back": back}
