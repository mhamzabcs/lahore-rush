extends SceneTree
## Night close-ups for graphics v3 prompt 9 (people + traffic vehicles).
## NOT headless. Writes into <out_dir>/:
##   ped_cap, ped_waistcoat, ped_dupatta, ped_shirt, ped_walk_1..3, ped_down,
##   rickshaw_front/back, truck_front/back, hatch_front/back, bus_front/back
##   godot --path godot --script res://tools/capture_v3p9.gd -- [out_dir] [map] [start_s]

var _main: Node3D
var _cam: Camera3D
var _out := "res://captures/v3p9-tmp"


func _init() -> void:
	call_deferred("_run")


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("%s/%s.png" % [_out, name]) if _out.begins_with("res://") else "%s/%s.png" % [_out, name]
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var err := img.save_png(abs_path)
	print("capture_v3p9: %s (%dx%d) -> %s" % [abs_path, img.get_width(), img.get_height(), error_string(err)])


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else _out
	var map_id := args[1] if args.size() > 1 else "rahbar"
	var start_s := float(args[2]) if args.size() > 2 else 300.0
	var packed := load("res://scenes/main.tscn") as PackedScene
	_main = packed.instantiate()
	_main.set("start_s_override", start_s)
	if map_id != "rahbar":
		_main.set("selected_map", map_id)
	root.add_child(_main)
	if _main.get("race_state") == "title":
		_main.call("start_race")
		_main.call("skip_countdown")
	var hud := _main.get_node_or_null("HUD")
	if hud != null:
		hud.visible = false
	if _main.get("screen_fx") != null:
		_main.get("screen_fx").visible = false
	if _main.get("wind_fx") != null:
		_main.get("wind_fx").visible = false
	if _main.get("camera") != null:
		_main.camera.current = false
	_cam = Camera3D.new()
	_cam.name = "CloseupCamera"
	_cam.near = 0.05
	_cam.far = 1100.0
	_cam.current = true
	root.add_child(_cam)
	for i in 3:
		await process_frame
	await _ped_shots()
	await _vehicle_shots()
	quit(0)


func _ped_look(world: Vector3, eye: Vector3) -> void:
	_cam.global_position = eye
	_cam.look_at(world, Vector3.UP)
	_cam.fov = 34.0


func _find_ped(kind: int) -> Object:
	var peds_node = _main.get("peds")
	var arr: Array = peds_node.get("peds")
	# New bodies carry body_kind; the old primitive people have no such property.
	for p in arr:
		var bk = p.get("body_kind")
		if bk != null and int(bk) == kind:
			return p
	if kind == 0:
		return arr[0]
	return arr[min(kind * 7 + 3, arr.size() - 1)]


func _place_ped(pd, s: float, d: float, forward: bool) -> void:
	var peds_node = _main.get("peds")
	var route = _main.get("route")
	pd.set("s", s)
	pd.set("s_min", -1.0e9)
	pd.set("s_max", 1.0e9)
	pd.set("d", d)
	pd.set("side", 1.0)
	pd.set("dir_s", 1.0 if forward else -1.0)
	pd.set("pause_t", 0.0)
	pd.set("speed", 0.0)
	pd.set("move_amt", 1.0)
	pd.set("phase", 0.0)
	pd.set("rot_x", 0.0)
	pd.set("rot_z", 0.0)
	pd.set("state", "walk")
	pd.set("kind", "walker")
	pd.set("hit_cool", 99.0)
	peds_node.call("_sync_pose", pd, 0.0)
	# keep every other pedestrian out of the shot
	for p in peds_node.get("peds"):
		if p != pd:
			p.set("s", float(p.get("s")) + 5000.0)


func _ped_eye(pd, fwd_off: float, side_off: float, height: float, look_y: float) -> void:
	var route = _main.get("route")
	var s := float(pd.get("s"))
	var d := float(pd.get("d"))
	var fr = route.frame_at(s, d)
	# route-frame axes: tangent from s+1 - s, normal from d+1 - d
	var fr2 = route.frame_at(s + 1.0, d)
	var fr3 = route.frame_at(s, d + 1.0)
	var tan := Vector3(fr2.x - fr.x, 0.0, fr2.z - fr.z).normalized()
	var nrm := Vector3(fr3.x - fr.x, 0.0, fr3.z - fr.z).normalized()
	var base := Vector3(fr.x, fr.y + 0.2, fr.z)
	var eye := base + tan * fwd_off + nrm * side_off
	eye.y = base.y + height
	_ped_look(Vector3(pd.get("px"), float(pd.get("py")) + look_y, pd.get("pz")), eye)


func _ped_shots() -> void:
	var peds_node = _main.get("peds")
	var route = _main.get("route")
	var traffic = _main.get("traffic")
	var car = _main.get("car")
	traffic.set("active", false)
	for e in traffic.get("vehicles"):
		e.get("node").visible = false
	var s0: float = float(_main.get("start_s_override")) + 8.0
	var d0: float = float(car.get("road_d")) + 2.8
	var names := ["ped_cap", "ped_waistcoat", "ped_dupatta", "ped_shirt"]
	for kind in 4:
		var pd = _find_ped(kind)
		if pd == null:
			continue
		_place_ped(pd, s0 + float(kind) * 0.15, d0, true)
		await process_frame
		_ped_eye(pd, 3.5, -0.55, 1.22, 1.02)
		for i in 3:
			await process_frame
			_ped_eye(pd, 3.5, -0.55, 1.22, 1.02)
		await _save(names[kind])
	# walk cycle: three clearly different stride phases seen from the side
	var pw = _find_ped(2)
	if pw != null:
		for k in 3:
			_place_ped(pw, s0 + 0.4, d0, true)
			pw.set("phase", [0.0, 1.57, 4.71][k])
			await process_frame
			pw.set("phase", [0.0, 1.57, 4.71][k])
			pw.set("move_amt", 1.0)
			_ped_eye(pw, 0.7, -3.7, 1.05, 0.95)
			for i in 2:
				await process_frame
				pw.set("phase", [0.0, 1.57, 4.71][k])
				pw.set("move_amt", 1.0)
				_ped_eye(pw, 0.7, -3.7, 1.05, 0.95)
			await _save("ped_walk_%d" % (k + 1))
	# knocked down on the road
	var pd2 = _find_ped(1)
	if pd2 != null:
		_place_ped(pd2, s0 + 0.2, float(d0) - 1.0, true)
		pd2.set("state", "down")
		pd2.set("down_t", 99.0)
		pd2.set("rot_x", -PI * 0.5)
		pd2.set("py", float(pd2.get("py")) + 0.06)
		pd2.set("phase", 0.0)
		await process_frame
		var base := Vector3(pd2.get("px"), float(pd2.get("py")) + 0.25, pd2.get("pz"))
		var fr = route.frame_at(float(pd2.get("s")) + 3.4, float(pd2.get("d")) - 0.8)
		var eye := Vector3(fr.x, fr.y + 1.7, fr.z)
		_cam.global_position = eye
		_cam.look_at(base, Vector3.UP)
		_cam.fov = 38.0
		for i in 3:
			await process_frame
			_cam.global_position = eye
			_cam.look_at(base, Vector3.UP)
		await _save("ped_down")


func _vehicle_shots() -> void:
	var traffic = _main.get("traffic")
	var route = _main.get("route")
	var car = _main.get("car")
	traffic.set("active", false)
	var kinds := ["rickshaw", "truck", "car", "bus"]
	var files := {"rickshaw": "rickshaw", "truck": "truck", "car": "hatch", "bus": "bus"}
	var dists := {"rickshaw": 5.6, "truck": 8.8, "car": 6.0, "bus": 12.0}
	var heights := {"rickshaw": 1.15, "truck": 1.75, "car": 1.05, "bus": 1.75}
	var looks := {"rickshaw": 0.95, "truck": 1.55, "car": 0.72, "bus": 1.45}
	var offsets := {"rickshaw": 0.75, "truck": 1.0, "car": 0.8, "bus": 1.25}
	var s_off := {"rickshaw": 14.0, "truck": 21.0, "car": 17.0, "bus": 25.0}
	var chosen := {}
	for kind in kinds:
		for e in traffic.get("vehicles"):
			if String(e.get("kind")) == kind and int(e.get("vi")) == 0:
				chosen[kind] = e
				break
		if not chosen.has(kind):
			for e in traffic.get("vehicles"):
				if String(e.get("kind")) == kind:
					chosen[kind] = e
					break
	for e in traffic.get("vehicles"):
		e.get("node").visible = false
	var car_s: float = float(car.get("road_s"))
	var car_d: float = float(car.get("road_d"))
	for kind in kinds:
		if not chosen.has(kind):
			continue
		var e = chosen[kind]
		var ss: float = car_s + float(s_off[kind])
		var fr = route.frame_at(ss, car_d)
		var fr2 = route.frame_at(ss + 0.5, car_d)
		var yaw: float = atan2(fr2.x - fr.x, fr2.z - fr.z)
		var node: Node3D = e.get("node")
		node.visible = true
		node.global_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(fr.x, fr.y, fr.z))
		var cpos := Vector3(fr.x, fr.y + float(looks[kind]), fr.z)
		var d := float(dists[kind])
		var off := float(offsets[kind])
		for side in ["front", "back"]:
			var cs: float = ss + (d if side == "front" else -d)
			var cd: float = car_d - off if side == "front" else car_d + off
			var cf = route.frame_at(cs, cd)
			var eye := Vector3(cf.x, cf.y + float(heights[kind]), cf.z)
			_cam.global_position = eye
			_cam.look_at(cpos, Vector3.UP)
			_cam.fov = 36.0
			for i in 4:
				await process_frame
				_cam.global_position = eye
				_cam.look_at(cpos, Vector3.UP)
			await _save("%s_%s" % [files[kind], side])
		# side profile (wheels, doors, painted panels)
		var side_lat := {"rickshaw": 5.2, "truck": 8.6, "car": 6.1, "bus": 12.4}
		var side_h := {"rickshaw": 1.10, "truck": 1.55, "car": 1.05, "bus": 1.70}
		var sf = route.frame_at(ss + 0.35, car_d + float(side_lat[kind]))
		var seye := Vector3(sf.x, sf.y + float(side_h[kind]), sf.z)
		_cam.global_position = seye
		_cam.look_at(cpos, Vector3.UP)
		_cam.fov = 36.0
		for i in 4:
			await process_frame
			_cam.global_position = seye
			_cam.look_at(cpos, Vector3.UP)
		await _save("%s_side" % files[kind])
		node.visible = false
