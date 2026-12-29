extends SceneTree
## Headless recorded crash/scrape SFX test:
##   godot --headless --path godot --fixed-fps 120 --script res://tests/audio_sfx_test.gd

var _failed := false


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		_failed = true
		printerr("  FAIL ", what)


func _stream_file_name(st: AudioStream) -> String:
	var p := String(st.resource_path) if st != null else ""
	return p.get_file()


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await physics_frame
	var a = main.get_node("Audio")
	_check(a._crash_clips["light"].size() == 2, "2 light crash clips loaded (%d)" % a._crash_clips["light"].size())
	_check(a._crash_clips["medium"].size() == 2, "2 medium crash clips loaded (%d)" % a._crash_clips["medium"].size())
	_check(a._crash_clips["heavy"].size() == 4, "4 heavy crash clips loaded (%d)" % a._crash_clips["heavy"].size())
	var glass_only_heavy := true
	for cat in ["light", "medium"]:
		for st in a._crash_clips[cat]:
			if _stream_file_name(st).contains("glass"):
				glass_only_heavy = false
	var heavy_has_glass := false
	for st in a._crash_clips["heavy"]:
		if _stream_file_name(st).contains("glass"):
			heavy_has_glass = true
	_check(glass_only_heavy and heavy_has_glass, "glass clip is only in the heavy category")
	var loop_st := a._scrape_stream as AudioStreamWAV
	_check(loop_st != null and loop_st.loop_mode == AudioStreamWAV.LOOP_FORWARD and loop_st.loop_end == int(round(loop_st.get_length() * float(loop_st.mix_rate))),
		"scrape loop set to forward loop over full length (mode=%d end=%d)" % [loop_st.loop_mode if loop_st != null else -1, loop_st.loop_end if loop_st != null else -1])
	# crash categories, never same clip twice in a row
	a._t = 10.0
	var expect := {0.3: "light", 0.6: "medium", 1.0: "heavy"}
	var last := ""
	var cat_ok := true
	var alt_ok := true
	for pw in [0.3, 0.6, 1.0, 0.3, 0.3, 0.6, 0.6, 1.0, 1.0, 1.0, 1.0, 0.3]:
		a._t += 0.2
		a.crash(float(pw))
		var key: String = String(a.last_crash_clip)
		if not key.begins_with(String(expect[pw])):
			cat_ok = false
		if key == last:
			alt_ok = false
		last = key
	_check(cat_ok, "crash() picks light / medium / heavy by power")
	_check(alt_ok, "crash() never plays the same clip twice in a row")
	# puddle splashes: rate-limited, never the same clip twice in a row
	var splash_ok := true
	for i in 8:
		a._t += 0.2
		var before: int = a._splash_i
		a.splash(0.5)
		splash_ok = splash_ok and a._splash_i != before and a._sfx["splash_%d" % a._splash_i] != null
		var held: int = a._splash_i
		a.splash(0.5)
		splash_ok = splash_ok and a._splash_i == held
	_check(splash_ok, "splash() rotates clips and is rate-limited")
	# rate limit
	a._t = 20.0
	a.crash(0.6)
	var k1: String = String(a.last_crash_clip)
	a.crash(0.6)
	var k2: String = String(a.last_crash_clip)
	_check(k1 == k2, "crash() rate-limits same-frame pile-up")
	# scrape loop starts, follows speed, fades in and out with contact
	a._t = 30.0
	a.scrape(12.0)
	_check(a._scrape_player.playing, "scrape() starts the looping player")
	for i in 12:
		a._t += 0.016
		a._update_scrape(0.016)
	var vol_in: float = a._scrape_player.volume_db
	_check(vol_in > -20.0 and a._scrape_cur > 0.1, "scrape fades in with contact (vol %.1f dB)" % vol_in)
	for i in 120:
		a._t += 0.016
		a._update_scrape(0.016)
	_check(not a._scrape_player.playing and a._scrape_cur == 0.0, "scrape fades out and stops after contact ends")
	# pause and mute still work
	a._t = 40.0
	a.scrape(10.0)
	a._t += 0.1
	a._update_scrape(0.016)
	a.set_paused(true)
	var master_idx := AudioServer.get_bus_index("Master")
	_check(AudioServer.is_bus_mute(master_idx) and not a._scrape_player.playing, "pause mutes master and stops scrape")
	a.set_paused(false)
	a.toggle_mute()
	_check(AudioServer.is_bus_mute(master_idx), "mute mutes master bus")
	a.toggle_mute()
	# SFX bus limiter protects the master bus from three simultaneous hits
	var sfx_idx := AudioServer.get_bus_index("SFX")
	var has_limiter := false
	for ei in AudioServer.get_bus_effect_count(sfx_idx):
		if AudioServer.get_bus_effect(sfx_idx, ei) is AudioEffectHardLimiter:
			var hl := AudioServer.get_bus_effect(sfx_idx, ei) as AudioEffectHardLimiter
			if hl.ceiling_db <= -0.5:
				has_limiter = true
	_check(has_limiter, "SFX bus hard limiter present at -1 dB ceiling")
	main.queue_free()
	await process_frame
	await process_frame
	print("AUDIO SFX TEST: ", "FAILED" if _failed else "PASSED")
	quit(1 if _failed else 0)
