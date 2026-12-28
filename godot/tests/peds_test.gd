extends SceneTree
## Headless pedestrians / effects / audio-wiring test:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/peds_test.gd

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
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await physics_frame
	main.start_race()
	main.skip_countdown()
	var car = main.get_node("Car")
	var peds = main.get_node("Peds")
	var audio = main.get_node("Audio")
	var effects = main.get_node("Effects")
	_check(peds.peds.size() > 100, "pedestrians spawned (%d)" % peds.peds.size())
	var walkers := 0
	var edges := 0
	var crossers := 0
	for pd in peds.peds:
		match pd.kind:
			"walker": walkers += 1
			"edge": edges += 1
			"crosser": crossers += 1
	print("  kinds: walkers=%d edge=%d crossers=%d" % [walkers, edges, crossers])
	_check(walkers > 40 and edges > 20 and crossers > 20, "all three pedestrian kinds exist")
	_check(effects != null and audio != null and main.minimap != null, "effects, audio and minimap nodes built")

	# audio wiring: recorded V8 loops playing, voice + scream streams loaded, synth SFX present
	var playing_loops := 0
	for lp in audio._v8_loops:
		if lp.player.stream != null and lp.player.playing:
			playing_loops += 1
	_check(playing_loops == 5, "five V8 engine loops loaded and playing (%d)" % playing_loops)
	_check(audio._voice_streams.has("three") and audio._voice_streams.has("two") and audio._voice_streams.has("one") and audio._voice_streams.has("go"), "countdown voice clips loaded (3/2/1/GO)")
	_check(audio._ped_stream != null, "pedestrian scream clip loaded")
	_check(audio._sfx.has("crash") and audio._sfx.has("chime") and audio._sfx.has("shift_engage"), "synthesised SFX built")

	# walk animation / movement over 2 s
	var pd0 = peds.peds[0]
	var s_before: float = pd0.s
	for i in 240:
		await physics_frame
	_check(absf(pd0.s - s_before) > 0.5 or pd0.pause_t > 0.0, "pedestrians walk along their route (moved %.1f m)" % absf(pd0.s - s_before))

	# run over a jaywalker on the race lanes
	var target = null
	for pd in peds.peds:
		if pd.kind == "crosser" and pd.state == "walk":
			target = pd
			break
	_check(target != null, "found a jaywalker")
	target.d = 5.6
	target.pause_t = 0.0
	target.hit_cool = 0.0
	target.s = 300.0
	car.reset_on_route(300.0, 5.6)
	for i in 6:
		await physics_frame
		await process_frame
	_check(target.state == "fly" or target.state == "down", "pedestrian knocked flying on contact (state=%s)" % target.state)
	var has_oops := false
	for c in main.callouts:
		if c.text == "OOPS!":
			has_oops = true
	_check(has_oops, "OOPS! callout shown")
	_check(main.peds_count == 1 and main.score >= 50, "pedestrian counted & +50 score (count=%d score=%d)" % [main.peds_count, main.score])
	_check(audio._t - audio._ped_last_t < 1.0, "pedestrian scream triggered")
	for i in 360:
		await physics_frame
		await process_frame
	_check(target.state == "walk", "knocked pedestrian gets back up and walks again (state=%s)" % target.state)

	# dent + repair
	car.dent(0.0, 0.5, 0.0, 1.0, 10.0)
	var dented: bool = car._dent_count > 0 and car._shell_mi.mesh is ArrayMesh and (car._shell_mi.mesh as ArrayMesh).get_surface_count() > 0
	_check(dented, "impact dents the player's car shell")
	car.reset_on_route(30.0, 5.6)
	_check(car._dent_count == 0, "reset repairs the car shell")

	main.queue_free()
	await process_frame
	await process_frame
	print("PEDS TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
