extends SceneTree
## Windowed car close-up / moving-shot harness for graphics v3 prompt 5.
## NOT headless: it needs a real renderer.
##   godot --path godot --script res://tools/capture_car.gd -- [out.png] [shot] [start_s] [map]
## shot: rear_clean | rear_three_quarter_clean | rear_damaged | moving
## "moving" writes <out>_1.png and <out>_2.png (same damaged car, two frames apart).

var _cam: Camera3D
var _main: Node3D


func _init() -> void:
	call_deferred("_run")


func _cam_pose(pos: Vector3, look: Vector3, fov: float) -> void:
	var car = _main.car
	var xf: Transform3D = car.get_global_transform_interpolated()
	var eye: Vector3 = xf * pos
	var at: Vector3 = xf * look
	_cam.global_position = eye
	_cam.look_at(at, Vector3.UP)
	_cam.fov = fov


func _save(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("capture_car: %s (%dx%d) -> %s" % [abs_path, img.get_width(), img.get_height(), error_string(err)])


func _dent_car(heavy: bool) -> void:
	var car = _main.car
	# dent(ds, dd, push_s, push_d, hit): ds/dd = contact offset from the car centre
	# (forward / left), push = inward direction on the car, hit = closing speed m/s.
	if heavy:
		car.dent(-1.92, 0.30, 1.0, 0.15, 15.0) # rear panel, left of centre
		car.dent(-1.78, -0.62, 0.8, 0.65, 14.0) # rear right corner
		car.dent(-1.25, -1.00, 0.35, 1.0, 16.0) # right rear quarter
		car.dent(-0.45, -1.00, 0.10, 1.0, 13.0) # right door
		car.dent(0.85, 1.00, -0.10, -1.0, 11.0) # left front fender
	else:
		car.dent(-1.85, 0.25, 1.0, 0.10, 9.0)
		car.dent(-1.30, -1.00, 0.30, 1.0, 9.0)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "res://captures/v3p5/car.png"
	var shot := args[1] if args.size() > 1 else "rear_clean"
	var start_s := float(args[2]) if args.size() > 2 else 300.0
	var map_id := args[3] if args.size() > 3 else "rahbar"

	var packed := load("res://scenes/main.tscn") as PackedScene
	_main = packed.instantiate()
	_main.set("start_s_override", start_s)
	if map_id != "rahbar":
		_main.set("selected_map", map_id)
	root.add_child(_main)
	if _main.race_state == "title":
		_main.start_race()
		_main.skip_countdown()
	var hud := _main.get_node_or_null("HUD")
	if hud != null:
		hud.visible = false
	if _main.camera != null:
		_main.camera.current = false
	_cam = Camera3D.new()
	_cam.name = "CloseupCamera"
	_cam.near = 0.05
	_cam.far = 1100.0
	_cam.current = true
	root.add_child(_cam)

	if shot == "rear_clean":
		_cam_pose(Vector3(0.0, 0.78, 4.45), Vector3(0.0, 0.34, 1.75), 40.0)
		for i in 10:
			await process_frame
			_cam_pose(Vector3(0.0, 0.78, 4.45), Vector3(0.0, 0.34, 1.75), 40.0)
		await _save(out)
	elif shot == "rear_three_quarter_clean":
		_cam_pose(Vector3(2.25, 0.86, 3.75), Vector3(0.0, 0.32, 1.25), 42.0)
		for i in 10:
			await process_frame
			_cam_pose(Vector3(2.25, 0.86, 3.75), Vector3(0.0, 0.32, 1.25), 42.0)
		await _save(out)
	elif shot == "rear_damaged":
		_dent_car(true)
		_cam_pose(Vector3(2.05, 0.84, 4.05), Vector3(0.0, 0.32, 1.35), 42.0)
		for i in 12:
			await process_frame
			_cam_pose(Vector3(2.05, 0.84, 4.05), Vector3(0.0, 0.32, 1.35), 42.0)
		await _save(out)
	elif shot == "moving":
		_dent_car(false)
		Input.action_press("accelerate")
		var p1 := out.get_basename() + "_1.png"
		var p2 := out.get_basename() + "_2.png"
		var pos := Vector3(2.15, 0.88, 4.20)
		var look := Vector3(0.0, 0.30, 1.40)
		for i in 96:
			await process_frame
			_cam_pose(pos, look, 42.0)
			if i == 66:
				await _save(p1)
			if i == 94:
				await _save(p2)
		Input.action_release("accelerate")
	else:
		printerr("capture_car: unknown shot '%s'" % shot)
		quit(1)
		return
	quit(0)
