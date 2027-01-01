extends SceneTree
## A tap is the small hop, holding goes higher but never over a truck, letting go ends the thrust for good,
## and hopping a vehicle pays turbo (more for oncoming, more for the second in one jump):
##   godot --headless --path godot --fixed-fps 120 --script res://tests/jump_test.gd

var main
var _bad := 0


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	print("  ", "ok   " if ok else "FAIL ", what)
	if not ok:
		_bad += 1


## Apex of one jump with the key down during [from, to) pairs (seconds).
func _apex(held: Array) -> float:
	for i in 120:
		await physics_frame
	var top := 0.0
	var low := 9.0 # lowest point of the rear bumper above the road
	for i in 190:
		var down := false
		for h in held:
			down = down or (i / 120.0 >= h[0] and i / 120.0 < h[1])
		if down:
			Input.action_press("jump")
		else:
			Input.action_release("jump")
		await process_frame
		low = minf(low, (main.car.get_global_transform_interpolated() * main.car._visual.transform * main.car._body_pivot.transform * Vector3(0.0, -0.22, 2.1)).y - main.car.road_y)
		top = maxf(top, main.car.height())
	_check(main.car.grounded and main.car.jet_glow < 0.05, "back on the road, jets off")
	_check(low > 0.05 and low < 0.17, "lands heavily but not through the road (bumper down to %.2f m)" % low)
	return top


func _hop(dir: int) -> float:
	var e = main.traffic.vehicles[0]
	main.fuel = 50.0
	e.rel_prev = 1.0
	e.nm_cool = -10.0
	main._check_near_miss(e, main.car.road_s - 1.0, main.car.road_d, dir, 0.8, -1.0)
	return main.fuel - 50.0


func _run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.start_s_override = 300.0
	root.add_child(main)
	for i in 30:
		await physics_frame
	main.start_race()
	main.skip_countdown()
	main.traffic.vehicles.resize(1)
	main.traffic._sorted = main.traffic.vehicles.duplicate()
	main.traffic.vehicles[0].s = main.route.L - 200.0
	var tap: float = await _apex([[0.0, 0.08]])
	var hold: float = await _apex([[0.0, 1.0]])
	var again: float = await _apex([[0.0, 0.08], [0.15, 1.0]])
	print("  apex: tap %.2f m, hold %.2f m, pressed again in the air %.2f m" % [tap, hold, again])
	_check(tap > 1.85 and tap < 2.1, "tap is the small hop")
	_check(hold > 2.6 and hold < 2.95, "hold clears a rickshaw (1.86), not a truck (3.05)")
	_check(absf(again - tap) < 0.05, "pressing again in the air adds nothing")
	main.set_physics_process(false)
	main.car.v_f = 30.0
	main._air_hops = 0
	var one := _hop(1)
	var two := _hop(1)
	main._air_hops = 0
	var oncoming := _hop(-1)
	print("  turbo: %.1f, second %.1f, oncoming %.1f" % [one, two, oncoming])
	_check(one > 0.0 and two > one and oncoming > one, "hops pay turbo")
	print("JUMP TEST: ", "PASSED" if _bad == 0 else "FAILED")
	quit(_bad)
