extends SceneTree
## Frame cost at a fixed spot, vsync off. Run it alone: other GPU work skews the result.
##   godot --path godot --script "$PWD/visuals/graphics-v3/perf.gd" -- [start_s] [map] [off]
## Optional third arg "off" is a comma list of features to disable for cost isolation:
##   fog (volumetric fog), spots (pooled lamp SpotLight3Ds), rain (GPUParticles3D)
func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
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
		if "rain" in off:
			main.world.set_process(false)
			var rain = main.world.get("_rain")
			if rain is GPUParticles3D:
				(rain as GPUParticles3D).visible = false
				(rain as GPUParticles3D).emitting = false
	for i in 20:
		await process_frame
	var ms: Array[float] = []
	var last := Time.get_ticks_usec()
	for i in 300:
		await process_frame
		var now := Time.get_ticks_usec()
		ms.append((now - last) / 1000.0)
		last = now
	ms.sort()
	print("PERF s=%.0f median=%.2fms p95=%.2fms draws=%d prims=%d renderer=%s off=%s" % [main.start_s_override, ms[150], ms[285],
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		RenderingServer.get_current_rendering_method(), off_label])
	quit()
