extends SceneTree
## Frame cost at a fixed spot, vsync off. Run it alone: other GPU work skews the result.
##   godot --path godot --script "$PWD/visuals/graphics-v3/perf.gd" -- [start_s] [map]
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
	var ms: Array[float] = []
	var last := Time.get_ticks_usec()
	for i in 300:
		await process_frame
		var now := Time.get_ticks_usec()
		ms.append((now - last) / 1000.0)
		last = now
	ms.sort()
	print("PERF s=%.0f median=%.2fms p95=%.2fms draws=%d prims=%d renderer=%s" % [main.start_s_override, ms[150], ms[285],
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		RenderingServer.get_current_rendering_method()])
	quit()
