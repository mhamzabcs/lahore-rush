extends Node3D
## Pedestrians (ported from src/35_peds.js in spirit): low-poly locals strolling the pavements,
## walkers in the kerb lane and jaywalkers crossing the carriageway. Traffic brakes for crossers;
## hit one (player or rival) and they fly, tumble, lie for a moment and walk off again — cartoonish,
## with an "OOPS!" callout and the recorded scream.
## Graphics v3 prompt 9: four Blender bodies (kameez+cap, kameez+waistcoat, dupatta, shirt+trousers)
## drawn as four MultiMeshes (one draw per body). Limbs swing in shaders/ped.gdshader from baked
## UV2 limb ids/weights; cloth colours come from the existing PED_ palettes through instance data.

signal ped_hit(world_pos: Vector3, by_player: bool)

const PED_SHIRTS: Array[Color] = [
	Color("#8a4a42"), Color("#4a6484"), Color("#4f6b52"), Color("#a3854a"), Color("#cfc8b8"), Color("#a06a80"),
	Color("#4a7a7c"), Color("#9a6238"), Color("#64587e"), Color("#a49e92"), Color("#d8d6ce"), Color("#3e5c50"),
]
const PED_PANTS: Array[Color] = [Color("#27364d"), Color("#1c1e22"), Color("#5b5345"), Color("#3d4a5a"), Color("#6b6f75"), Color("#d8d2c4")]
const PED_SKINS: Array[Color] = [Color("#f1c27d"), Color("#e0ac69"), Color("#c68642"), Color("#a36a3d"), Color("#8d5524")]
const PED_HAIR: Array[Color] = [Color("#17181a"), Color("#2e2118"), Color("#4a3524"), Color("#d6d2c8")]
const PED_CAPS: Array[Color] = [Color("#e8e2d4"), Color("#f0ece2"), Color("#dcd6c8"), Color("#cfc8b8")]
const PED_FAR := 150.0
const BODY_FILES: Array[String] = ["ped_cap", "ped_waistcoat", "ped_dupatta", "ped_shirt"]

var route: Route
var peds: Array[Ped] = []
var crossers: Array = [] # on-road jaywalkers (traffic brakes for them)
var active := true

var _rng := RandomNumberGenerator.new()
var _t := 0.0
var _mms: Array = [] # Array[MultiMesh], one per body
var _mm_nodes: Array = [] # Array[MultiMeshInstance3D]
var _ped_mat: ShaderMaterial
var _hidden_xf := Transform3D(Basis.IDENTITY.scaled(Vector3(0.001, 0.001, 0.001)), Vector3(0.0, -2000.0, 0.0))


class Ped:
	var id := 0
	var kind := "walker" # walker | edge | crosser
	var state := "walk" # walk | fly | down
	var s := 0.0
	var d := 0.0
	var s0 := 0.0
	var dir_s := 1.0
	var d_dir := 1.0
	var side := 1.0
	var s_min := 0.0
	var s_max := 0.0
	var speed := 1.3
	var pause_t := 0.0
	var phase := 0.0
	var move_amt := 0.0
	var px := 0.0
	var py := 0.0
	var pz := 0.0
	var yaw := 0.0
	var vx := 0.0
	var vy := 0.0
	var vz := 0.0
	var spin_x := 0.0
	var spin_y := 0.0
	var spin_z := 0.0
	var rot_x := 0.0
	var rot_z := 0.0
	var down_t := 0.0
	var hit_cool := 0.0
	var ground_y := 0.0
	var visible := false
	var body_kind := 0
	var mm_idx := 0
	var shown := false
	var shirt_i := 0
	var pants_i := 0
	var skin_i := 0
	var hair_i := 0
	var accent_i := 0
	# legacy fields kept for scripts that probe pedestrians
	var node: Node3D
	var body: Node3D
	var leg_l: Node3D
	var leg_r: Node3D
	var arm_l: Node3D
	var arm_r: Node3D

	func ground_offset() -> float:
		return 0.2 # pavement height above road


func _ready() -> void:
	name = "Peds"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 777001
	spawn()


func spawn() -> void:
	for p in peds:
		if p.node != null and is_instance_valid(p.node):
			p.node.queue_free()
	peds.clear()
	for n in _mm_nodes:
		if n != null and is_instance_valid(n):
			n.queue_free()
	_mm_nodes.clear()
	_mms.clear()
	_rng.seed = 777001
	if route.plains:
		_build_multimeshes()
		return
	var rh := route.road_half
	var rt := route.right
	# 1) strollers on the pavements
	var s := 34.0
	while s < route.L - 24.0:
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var strip := 12.0 + _rng.randf() * 24.0
		var out := 2.8 + _rng.randf() * 1.25
		var d := (rh + out) * side if side > 0.0 else -(rt + out)
		_add_ped("walker", s + _rng.randf() * 24.0, d, side, _rng.randf() < 0.5, 1.0 + _rng.randf() * 0.55, strip, 0.0)
		s += 62.0 + _rng.randf() * 48.0
	# 2) people in the kerb lane (just inside the road edge — hittable if you hug the kerb)
	s = 80.0 + _rng.randf() * 30.0
	while s < route.L - 60.0:
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var strip := 20.0 + _rng.randf() * 26.0
		var off := 0.78 + _rng.randf() * 0.28
		var d := (rh - off) if side > 0.0 else -(rt - off)
		if route.height_at(s) > -0.05 and route.height_at(s) < 0.05:
			_add_ped("edge", s, d, side, _rng.randf() < 0.5, 1.05 + _rng.randf() * 0.35, strip, _rng.randf() * 2.0)
		s += 120.0 + _rng.randf() * 70.0
	# 3) jaywalkers crossing the road
	s = 75.0
	while s < route.L - 110.0:
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var d := (rh + 3.6) if side > 0.0 else -(rt + 3.6)
		if absf(route.height_at(s)) < 0.05 and not route.in_ring(s, 12.0):
			_add_ped("crosser", s + _rng.randf() * 30.0, d, side, true, 1.15 + _rng.randf() * 0.45, 0.0, 1.0 + _rng.randf() * 7.0)
		s += 120.0 + _rng.randf() * 55.0
	_build_multimeshes()
	update_crossers()
	_place_all()


func _add_ped(kind: String, s: float, d: float, side: float, forward: bool, speed: float, strip: float, pause_t: float) -> void:
	var pd := Ped.new()
	pd.id = peds.size()
	pd.kind = kind
	pd.s = s
	pd.s0 = s
	pd.d = d
	pd.side = side
	pd.dir_s = 1.0 if forward else -1.0
	pd.d_dir = -side
	pd.speed = speed
	pd.s_min = maxf(4.0, s - strip)
	pd.s_max = minf(route.L - 8.0, s + strip)
	pd.pause_t = pause_t
	pd.hit_cool = 0.0
	_assign_look(pd)
	peds.append(pd)


func _assign_look(pd: Ped) -> void:
	# Existing palette draws: same calls, same order, so the same people keep their colours.
	var r := mulberry32(pd.id * 7919 + 5)
	var shirt_i := r.randi() % PED_SHIRTS.size()
	var pants_i := r.randi() % PED_PANTS.size()
	var skin_i := r.randi() % PED_SKINS.size()
	var hair_i := r.randi() % PED_HAIR.size()
	var desi: bool = r.randf() < 0.62
	pd.shirt_i = shirt_i
	pd.pants_i = pants_i
	pd.skin_i = skin_i
	pd.hair_i = hair_i
	# New choices (body, accent cloth) use their own RNG.
	var r2 := mulberry32(pd.id * 104729 + 17)
	var pick := r2.randf()
	var bk := 3
	if pick < 0.28:
		bk = 0
	elif pick < 0.52:
		bk = 1
	elif pick < 0.76:
		bk = 2
	pd.body_kind = bk
	if bk == 3:
		# shirt + trousers always keep the separate trousers palette colour
		pd.pants_i = pants_i
		pd.accent_i = 0
	elif bk == 2:
		pd.pants_i = shirt_i
		# dupatta in a different shirt-palette colour from the kameez
		pd.accent_i = (shirt_i + 1 + r2.randi() % (PED_SHIRTS.size() - 1)) % PED_SHIRTS.size()
	elif bk == 1:
		pd.pants_i = shirt_i
		pd.accent_i = 12 + r2.randi() % PED_PANTS.size() # waistcoat colours (dark cloth)
	else:
		pd.pants_i = shirt_i
		pd.accent_i = 27 + r2.randi() % PED_CAPS.size() # cap colours


func _make_palette_tex() -> ImageTexture:
	var cols: Array[Color] = []
	for c in PED_SHIRTS:
		cols.append(c)
	for c in PED_PANTS:
		cols.append(c)
	for c in PED_SKINS:
		cols.append(c)
	for c in PED_HAIR:
		cols.append(c)
	for c in PED_CAPS:
		cols.append(c)
	while cols.size() < 32:
		cols.append(Color(0.5, 0.5, 0.5))
	var img := Image.create(32, 1, false, Image.FORMAT_RGBA8)
	for i in 32:
		img.set_pixel(i, 0, cols[i])
	var tex := ImageTexture.create_from_image(img)
	return tex


func _body_mesh(file: String) -> Mesh:
	var scene := load("res://assets/models/people/%s.glb" % file) as PackedScene
	if scene == null:
		return null
	var inst := scene.instantiate()
	var mi := _find_mesh(inst)
	var mesh: Mesh = mi.mesh if mi != null else null
	inst.free()
	return mesh


func _find_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return node as MeshInstance3D
	for c in node.get_children():
		var r := _find_mesh(c)
		if r != null:
			return r
	return null


func _build_multimeshes() -> void:
	_ped_mat = ShaderMaterial.new()
	_ped_mat.shader = load("res://shaders/ped.gdshader") as Shader
	_ped_mat.set_shader_parameter("palette", _make_palette_tex())
	var counts: Array[int] = [0, 0, 0, 0]
	for pd in peds:
		pd.mm_idx = counts[pd.body_kind]
		counts[pd.body_kind] += 1
	for bk in 4:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _body_mesh(BODY_FILES[bk])
		mm.instance_count = counts[bk]
		mm.visible_instance_count = 0
		mm.set("custom_aabb", AABB(Vector3(-12000.0, -2000.0, -12000.0), Vector3(24000.0, 2300.0, 24000.0)))
		for i in counts[bk]:
			mm.set_instance_transform(i, _hidden_xf)
			mm.set_instance_color(i, Color(0, 0, 0, 0))
			mm.set_instance_custom_data(i, Color(0, 0, 0, 0))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "PedBody%d" % bk
		mmi.multimesh = mm
		mmi.material_override = _ped_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		_mms.append(mm)
		_mm_nodes.append(mmi)


static func mulberry32(seed_value: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed_value & 0x7fffffff
	return r


func _is_on_road(pd: Ped) -> bool:
	return pd.d < route.road_half - 0.15 and pd.d > -route.right + 0.15 and not (pd.d < 0.0 and pd.d > -route.med)


func update_crossers() -> void:
	crossers.clear()
	for pd in peds:
		if pd.kind == "crosser" and pd.state == "walk" and _is_on_road(pd):
			crossers.append(pd)


func _place_all() -> void:
	for pd in peds:
		_sync_pose(pd, 0.0)


func _sync_pose(pd: Ped, dt: float) -> void:
	var fr := route.frame_at(pd.s, pd.d)
	pd.px = fr.x
	pd.pz = fr.z
	pd.ground_y = fr.y + (0.0 if _is_on_road(pd) else 0.2)
	pd.py = pd.ground_y
	var A: float = fr.a
	if pd.kind == "crosser":
		pd.yaw = A + pd.d_dir * PI * 0.5
	else:
		pd.yaw = A + (0.0 if pd.dir_s > 0.0 else PI)


func reset() -> void:
	for pd in peds:
		pd.state = "walk"
		pd.hit_cool = 0.0
		pd.s = pd.s0
		pd.pause_t = 1.0 + float(pd.id % 5) * 0.4
		pd.rot_x = 0.0
		pd.rot_z = 0.0
		pd.move_amt = 0.0
		_sync_pose(pd, 0.0)
	update_crossers()


func tick(dt: float, car: RigidBody3D, rivals, state: String) -> void:
	if not active or route == null:
		return
	_t += dt
	var player_s: float = car.road_s
	for pd in peds:
		if pd.state == "walk" and absf(pd.s - player_s) > 240.0:
			continue # far-away walkers/crossers are frozen until the player gets close (nobody sees them)
		if pd.hit_cool > 0.0:
			pd.hit_cool -= dt
		var moving := 0.0
		if pd.state == "walk":
			if pd.kind == "crosser":
				if pd.pause_t > 0.0:
					pd.pause_t -= dt
				else:
					pd.d += pd.d_dir * pd.speed * dt
					moving = 1.0
					var lim: float = route.road_half + 3.7 if pd.d_dir > 0.0 else route.right + 3.7
					if pd.d * pd.d_dir > lim:
						pd.d = pd.d_dir * lim
						pd.pause_t = 0.8 + float(pd.id % 4) * 0.5
						pd.d_dir = -pd.d_dir
						moving = 0.0
				_sync_pose(pd, dt)
			else:
				if pd.pause_t > 0.0:
					pd.pause_t -= dt
				else:
					pd.s += pd.dir_s * pd.speed * dt
					moving = 1.0
					if pd.s >= pd.s_max:
						pd.s = pd.s_max
						pd.dir_s = -1.0
						if pd.kind == "edge":
							pd.pause_t = 0.8 + float(pd.id % 3) * 0.5
							moving = 0.0
					elif pd.s <= pd.s_min:
						pd.s = pd.s_min
						pd.dir_s = 1.0
						if pd.kind == "edge":
							pd.pause_t = 0.8 + float(pd.id % 3) * 0.5
							moving = 0.0
				_sync_pose(pd, dt)
			pd.move_amt = JRUtil.damp(pd.move_amt, moving, 10.0, dt)
			pd.phase += pd.speed * dt * 4.6
		elif pd.state == "fly":
			pd.vy -= 22.0 * dt
			pd.px += pd.vx * dt
			pd.pz += pd.vz * dt
			pd.py += pd.vy * dt
			pd.rot_x += pd.spin_x * dt
			pd.rot_z += pd.spin_z * dt
			pd.yaw += pd.spin_y * dt
			if pd.py <= pd.ground_y + 0.06 and pd.vy < 0.0:
				pd.py = pd.ground_y + 0.06
				pd.state = "down"
				pd.down_t = 1.1 + float(pd.id % 4) * 0.18
				pd.rot_x = -PI * 0.5
		elif pd.state == "down":
			pd.down_t -= dt
			if pd.down_t <= 0.0:
				pd.state = "walk"
				pd.rot_x = 0.0
				pd.rot_z = 0.0
				pd.s = pd.s0
				pd.d = (route.road_half + 3.6) * pd.side if pd.kind == "crosser" else ((route.road_half + 3.4) if pd.side > 0.0 else -(route.right + 3.4)) if pd.kind == "walker" else pd.d
				pd.d_dir = -pd.side
				pd.pause_t = 0.5
				_sync_pose(pd, 0.0)
	update_crossers()

	# pedestrian hits (player + rivals)
	if state == "race" or state == "finished":
		_check_hits(car, rivals)

	_update_visuals(car, dt)


func _knock(pd: Ped, vx: float, vz: float) -> void:
	pd.state = "fly"
	pd.vx = vx * 0.88 + _rng.randf_range(-2.4, 2.4)
	pd.vz = vz * 0.88 + _rng.randf_range(-2.4, 2.4)
	pd.vy = _rng.randf_range(5.4, 7.4)
	pd.spin_x = _rng.randf_range(-9.0, 9.0)
	pd.spin_y = _rng.randf_range(-5.0, 5.0)
	pd.spin_z = _rng.randf_range(-8.0, 8.0)
	pd.hit_cool = 2.2
	pd.pause_t = 0.0


func _check_hits(car: RigidBody3D, rivals) -> void:
	var car_jump: float = maxf(0.0, car.global_position.y - 0.5115 - car.road_y)
	var car_s: float = car.road_s
	var car_d: float = car.road_d
	for pd in peds:
		if pd.state != "walk" or pd.hit_cool > 0.0:
			continue
		if absf(pd.s - car_s) < 2.14 + 0.3 and absf(pd.d - car_d) < 1.04 + 0.28 and car_jump < 1.05:
			var vx: float = car.linear_velocity.x
			var vz: float = car.linear_velocity.z
			_knock(pd, vx, vz)
			ped_hit.emit(Vector3(pd.px, pd.py + 1.0, pd.pz), true)
			continue
		if rivals == null or not rivals.active:
			continue
		for a in rivals.rivals:
			if a.speed < 4.0:
				continue
			if absf(pd.s - a.s) < a.half_len + 0.3 and absf(pd.d - a.d) < a.half_wid + 0.28:
				var ang: float = route.road_angle(a.s)
				_knock(pd, sin(ang) * a.speed, cos(ang) * a.speed)
				ped_hit.emit(Vector3(pd.px, pd.py + 1.0, pd.pz), false)
				a.speed *= 0.97
				break


func _update_visuals(car: RigidBody3D, dt: float) -> void:
	var ps: float = car.road_s
	var slots: Array[int] = [0, 0, 0, 0]
	for pd in peds:
		var vis: bool = absf(pd.s - ps) < PED_FAR or (pd.state != "walk" and absf(pd.s - ps) < PED_FAR + 20.0)
		if not vis:
			pd.shown = false
			pd.visible = false
			continue
		pd.visible = true
		var slot: int = slots[pd.body_kind]
		slots[pd.body_kind] = slot + 1
		pd.mm_idx = slot
		var bob := -0.045 * absf(sin(pd.phase)) * pd.move_amt
		var basis := Basis(Vector3.UP, pd.yaw) * Basis(Vector3.RIGHT, pd.rot_x) * Basis(Vector3.BACK, pd.rot_z)
		var xf := Transform3D(basis, Vector3(pd.px, pd.py + bob, pd.pz))
		var mm = _mms[pd.body_kind]
		mm.set_instance_transform(slot, xf)
		mm.set_instance_color(slot, Color(float(pd.shirt_i) / 255.0, float(pd.pants_i) / 255.0, float(pd.skin_i) / 255.0, float(pd.hair_i) / 255.0))
		mm.set_instance_custom_data(slot, Color(pd.phase, pd.move_amt, 0.0 if pd.state == "walk" else 1.0, float(pd.accent_i)))
		pd.shown = true
	for bk in 4:
		var mmv = _mms[bk]
		if mmv != null:
			mmv.visible_instance_count = slots[bk]
