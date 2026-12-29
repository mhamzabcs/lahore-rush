extends SceneTree
## Deterministic HUD-only capture for before/after pixel comparison.
## Renders the HUD over a black backdrop with frozen game state so text, timer and speed do
## not vary with frame timing. Usage:
##   godot --path godot --script res://tools/verify_hud.gd -- res://captures/hud.png

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "res://captures/hud.png"
	var main = load("res://scenes/main.tscn").instantiate()
	main.start_s_override = 300.0
	root.add_child(main)
	if main.race_state == "title":
		main.start_race()
		main.skip_countdown()
	for i in 24:
		await process_frame
	# Freeze gameplay and force a fixed state the HUD draws from.
	main.set_process(false)
	paused = true
	main.race_state = "race"
	main.race_time = 12.34
	main.fuel = 72.0
	main.combo = 3
	main.comboT = 5.0
	main.cp = 2
	main.rank = 1
	main.msg_active = false
	main.callouts.clear()
	main.hint_t = 6.0
	var car = main.car
	car.v_f = 33.3
	car.gear = 3
	car.rpm = 4800.0
	car.shifting = false
	car.shift_dir = 0
	car.shift_jerk = 0.0
	main.hud.fuel = 72.0
	main.minimap.cp = 2
	main.minimap.race_state = "race"
	main.minimap.combo = 3
	main.minimap.combo_t = 5.0
	var rr = main.rivals
	if rr != null:
		for i in rr.rivals.size():
			rr.rivals[i].s = 340.0 + float(i) * 7.0
			rr.rivals[i].d = 2.0 + float(i % 3)
	# Black backdrop above the 3D view but under the HUD layer (layer 10).
	var bg := CanvasLayer.new()
	bg.layer = 1
	var rect := ColorRect.new()
	rect.color = Color(0, 0, 0, 1)
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(rect)
	root.add_child(bg)
	# Hidden in HUD-only verification too so only the HUD layer is compared.
	var sfx_layer: Node = main.get_node_or_null("ScreenFX")
	if sfx_layer != null:
		(sfx_layer as CanvasLayer).visible = false
	for c in main.get_node("HUD").get_children():
		if c is CanvasItem:
			(c as CanvasItem).queue_redraw()
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path(out) if out.begins_with("res://") else out
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("verify_hud: %s (%dx%d) -> %s" % [abs_path, img.get_width(), img.get_height(), error_string(err)])
	quit(0 if err == OK else 1)
