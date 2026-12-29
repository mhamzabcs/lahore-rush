extends SceneTree
## Frame cost at a fixed spot, vsync off. Run it alone: other GPU work skews the result.
##   godot --path godot --script "$PWD/visuals/graphics-v3/perf.gd" -- [start_s] [map] [off] [WxH] [scale:mode]
## Optional third arg "off" is a comma list of features to disable for cost isolation:
##   fog, spots (pooled lamp lights), rain, glow, fx (grain layer), hud, mirror, shadow
## Optional fourth arg "WxH" sets the window size for the measurement (e.g. 3024x1890);
## the old three-argument usage keeps the project's default 1280x720 window.
func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var want_size := Vector2i.ZERO
	if args.size() > 3:
		var sz_s := String(args[3]).to_lower()
		if sz_s.contains("x"):
			var parts := sz_s.split("x")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				want_size = Vector2i(int(parts[0]), int(parts[1]))
	if want_size != Vector2i.ZERO:
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		root.size = want_size
		DisplayServer.window_set_size(want_size)
		await process_frame
		await process_frame
	var main = load("res://scenes/main.tscn").instantiate()
	main.start_s_override = float(args[0]) if args.size() > 0 else 300.0
	if args.size() > 1:
		main.selected_map = args[1]
	root.add_child(main)
	for i in 90:
		await process_frame
	var off_label := "none"
	if args.size() > 2 and String(args[2]) != "":
		off_label = String(args[2])
		var off := off_label.split(",")
		if "fog" in off:
			var we := main.get_node_or_null("WorldEnvironment") as WorldEnvironment
			if we != null and we.environment != null:
				we.environment.volumetric_fog_enabled = false
		if "spots" in off or "lights" in off:
			main.world.set_process(false)
			for l in main.world.get("_lamp_lights"):
				if l is Light3D:
					(l as Light3D).visible = false
		var env2: Environment = (main.get_node("WorldEnvironment") as WorldEnvironment).environment
		if "glow" in off:
			env2.glow_enabled = false
		if "fx" in off:
			main.screen_fx.visible = false
		if "mirror" in off:
			main.world._refl_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if "shadow" in off:
			main.get_node("Moon").shadow_enabled = false
		if "hud" in off:
			for c in main.get_children():
				if c is CanvasLayer and c != main.screen_fx.get_parent():
					c.visible = false
		if "rain" in off:
			main.world.set_process(false)
			var rain = main.world.get("_rain")
			if rain is GPUParticles3D:
				(rain as GPUParticles3D).visible = false
				(rain as GPUParticles3D).emitting = false
	if args.size() > 4: # 3D scale and mode override: "0.6:1" (0 bilinear, 1 FSR1, 3 MetalFX spatial)
		var sm := String(args[4]).split(":")
		root.scaling_3d_scale = float(sm[0])
		root.scaling_3d_mode = int(sm[1]) if sm.size() > 1 else 0
	for i in 20:
		await process_frame
	var rv := root.get_viewport_rid()
	var mv: RID = main.world._refl_vp.get_viewport_rid()
	main._gpu_wait = 1e9 # hold the quality ladder still while measuring
	RenderingServer.viewport_set_measure_render_time(rv, true)
	RenderingServer.viewport_set_measure_render_time(mv, true)
	var parts := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	var ms: Array[float] = []
	var last := Time.get_ticks_usec()
	for i in 300:
		await process_frame
		var now := Time.get_ticks_usec()
		ms.append((now - last) / 1000.0)
		last = now
		parts[0] += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		parts[1] += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		parts[2] += RenderingServer.viewport_get_measured_render_time_cpu(rv)
		parts[3] += RenderingServer.viewport_get_measured_render_time_gpu(rv)
		parts[4] += RenderingServer.viewport_get_measured_render_time_cpu(mv)
		parts[5] += RenderingServer.viewport_get_measured_render_time_gpu(mv)
		parts[6] += RenderingServer.get_frame_setup_time_cpu()
	ms.sort()
	var total := 0.0
	for v in ms:
		total += v
	var vp_size := root.get_visible_rect().size
	print("PERF s=%.0f map=%s size=%dx%d median=%.2fms p95=%.2fms p99=%.2fms max=%.2fms avg=%.2fms draws=%d prims=%d scale=%.3f mode=%d renderer=%s off=%s" % [
		main.start_s_override, main.selected_map, int(vp_size.x), int(vp_size.y),
		ms[150], ms[285], ms[297], ms[299], total / 300.0,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		float(root.scaling_3d_scale), int(root.scaling_3d_mode),
		RenderingServer.get_current_rendering_method(), off_label])
	print("SPLIT process=%.2f physics_step=%.2f main_cpu=%.2f main_gpu=%.2f mirror_cpu=%.2f mirror_gpu=%.2f setup=%.2f" % parts.map(func(v): return v / 300.0))
	quit()
