extends SceneTree
## Headless route-model test: checks the exported map data, sampled centreline, height profile,
## road-coordinate round-trips (road_at <-> world_to_road) and checkpoint ordering.
##   godot --headless --path godot --script res://tests/route_test.gd

var _failed := false


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		_failed = true
		printerr("  FAIL ", what)


func _run() -> void:
	for map_id in ["rahbar", "city"]:
		var r := Route.load_map(map_id)
		_check(r != null, "map '%s' loads" % map_id)
		if r == null:
			continue
		print("-- %s: %s  L=%.0f N=%d checkpoints=%s finish=%.0f" % [map_id, r.name, r.L, r.N, str(r.checkpoints), r.finish_s])
		_check(r.N == int(r.L) + 1, "N = L + 1")
		_check(r.checkpoints.size() == 8, "8 checkpoints")
		var increasing := true
		for i in range(1, r.checkpoints.size()):
			if float(r.checkpoints[i]) <= float(r.checkpoints[i - 1]):
				increasing = false
		_check(increasing, "checkpoints increasing")
		_check(is_equal_approx(float(r.checkpoints[r.checkpoints.size() - 1]), roundf(r.finish_s / 10.0) * 10.0), "last checkpoint at finish")
		_check(r.checkpoints[0] > 200.0 and r.finish_s < r.L, "checkpoints inside route")

		# road_at <-> world_to_road round-trip at several d values and positions (incl. underpass, flyover, ring)
		var samples := [5.0, 120.0, 500.0, 1000.0, 2000.0, 3650.0, 4000.0, 5350.0, 5480.0, 6650.0, 7380.0, r.L - 200.0]
		var worst_s := 0.0
		var worst_d := 0.0
		for s in samples:
			if s >= r.L:
				continue
			for d in [2.0, 5.6, 9.2]:
				var p := r.point_at(s, d)
				var wr := r.world_to_road(p.x, p.z, int(s))
				worst_s = maxf(worst_s, absf(wr.s - s))
				worst_d = maxf(worst_d, absf(wr.d - d))
		_check(worst_s < 0.15 and worst_d < 0.15, "road_at->world_to_road round-trip (worst ds=%.3f dd=%.3f)" % [worst_s, worst_d])

		# heights: flat outside slopes, underpass goes down, bridges go up
		_check(is_zero_approx(r.height_at(5.0)), "flat at start")
		var has_under := false
		for u in r.under:
			has_under = true
			var mid: float = (float(u[0]) + float(u[1])) * 0.5
			var h := r.height_at(mid)
			_check(h < -3.0, "underpass at s=%.0f descends (y=%.2f)" % [mid, h])
			_check(r.frame_at(mid, 20.0).y == 0.0, "ground beside underpass stays at y=0")
		for b in r.bridges:
			var mid: float = (float(b[0]) + float(b[1])) * 0.5
			var h := r.height_at(mid)
			_check(h > 1.0, "bridge at s=%.0f climbs (y=%.2f)" % [mid, h])
		if not has_under:
			_check(true, "no underpass on this map")
		# oncoming ring path differs from centreline, stays finite
		for ring in r.rings:
			var s_mid: float = float(ring[0]) + float(ring[1]) + float(ring[2]) * 0.25
			var fr := r.frame_at(s_mid, -8.6)
			_check(is_finite(fr.x) and is_finite(fr.z) and absf(fr.a) < 100.0, "ring oncoming frame finite at s=%.0f" % s_mid)
	print("ROUTE TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
