extends Node3D
## Procedural night city built along a Route (exported from the web build's 05_maps.js):
## curved road ribbons with real height (underpass trench, flyover ramps), markings, median,
## pavements, retaining walls / bridge parapets, MultiMesh buildings (facade shader), neon signs,
## lamp posts + pooled real lights, sodium/neon pools on the road, checkpoint gantries.
##
## World frame = web road coords: x/z metres, heading A with tangent (sin A, cos A); +d = left.

const BUILDING_OFF := 0.8 # gap between pavement edge and facade
const LAMP_SPACING := 26.0
const LAMP_FIRST_S := 20.0
const LAMP_MEDIAN_D := -1.5
const LAMP_HEAD_OFFSET := 4.1 # heads at d = -1.5 +- 4.1 (race 2.6 / oncoming -5.6)
const NEON_COLORS: Array[Color] = [
	Color(0.1, 0.8, 1.0), Color(0.1, 0.9, 0.85), Color(0.25, 0.45, 1.0),
	Color(1.0, 0.16, 0.6), Color(1.0, 0.2, 0.35), Color(0.2, 1.0, 0.55),
	Color(1.0, 0.58, 0.12), Color(0.95, 0.92, 0.85),
]
const SPILL_COLORS: Array[Color] = [
	Color(0.1, 0.78, 1.0), Color(0.1, 0.85, 0.8), Color(0.25, 0.45, 1.0),
	Color(1.0, 0.18, 0.55), Color(0.4, 0.85, 1.0), Color(0.85, 0.25, 1.0),
]

var route: Route
var target: Node3D # car; lamp & sign lights follow it
var _rng := RandomNumberGenerator.new()
var _lamp_lights: Array[OmniLight3D] = []
var _sign_lights: Array[OmniLight3D] = []
var _lamps: Array = [] # [{s, z, heads: [[posL, posR]]}]
var _sign_spots: Array = [] # sorted by s: [{s, pos, color}]
var _lamp_center := -99999
var _arm_spots: Array = [] # side-street arms that open at street level

# materials shared across builders
var _asphalt_mat: StandardMaterial3D
var _concrete_mat: StandardMaterial3D
var _kerb_mat: StandardMaterial3D
var _paint_mat: StandardMaterial3D
var _dark_metal: StandardMaterial3D
var _wall_mat: StandardMaterial3D


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 786
	if route == null:
		route = Route.load_map("rahbar")
	_make_materials()
	_arm_spots = _collect_arms()
	_build_road()
	_build_collider()
	_build_markings()
	_build_edges_and_walls()
	_build_buildings_and_signs()
	_build_arms()
	_build_underpass_lamps()
	_build_lamps()
	_build_glow_pools()
	_build_gantry_frames()
	_build_sign_lights()
	print("city built: %s  L=%.0f m  lamps=%d  signs=%d  arms=%d" % [route.name, route.L, _lamps.size(), _sign_spots.size(), _arm_spots.size()])


## Side-street arms (web MAP.arms): positions where a side street leaves the road at street level.
func _collect_arms() -> Array:
	var rh := route.road_half
	var rt := route.right
	var out: Array = []
	for arm in route.arms:
		if not (arm is Array) or (arm as Array).size() < 4:
			continue
		var s_arm := float(arm[0])
		var side := int(arm[1])
		var rel := float(arm[2])
		var w := float(arm[3])
		if s_arm < 8.0 or s_arm > route.L - 8.0:
			continue
		if absf(route.height_at(s_arm)) > 0.06:
			continue # inside an underpass trench / on a bridge or flyover ramp
		var d_kerb: float = rh if side > 0 else -rt
		var fr := route.frame_at(s_arm, d_kerb)
		out.append({
			"s": s_arm, "side": side, "rel": rel, "w": w, "a": fr.a + deg_to_rad(rel),
			"x": fr.x, "z": fr.z, "y": fr.y,
			"len_in": route.sidewalk + BUILDING_OFF + 0.4, "len": 118.0 if w > 20.0 else 82.0,
			"name": String(arm[4]) if (arm as Array).size() > 4 else "",
		})
	return out


# ============================================================ materials / textures

func _make_asphalt_tex() -> ImageTexture:
	var sz := 256
	var img := Image.create(sz, sz, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	for y in sz:
		for x in sz:
			var n := rng.randf_range(0.4, 0.6)
			if rng.randf() < 0.02:
				n += 0.16
			img.set_pixel(x, y, Color(n, n, n))
	return ImageTexture.create_from_image(img)


func _make_rough_tex() -> ImageTexture:
	var sz := 128
	var noise := FastNoiseLite.new()
	noise.seed = 42
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.035
	noise.fractal_octaves = 3
	var img := Image.create(sz, sz, false, Image.FORMAT_RGB8)
	for y in sz:
		for x in sz:
			var a1 := float(x) / float(sz) * TAU
			var a2 := float(y) / float(sz) * TAU
			var n := noise.get_noise_3d(cos(a1) * 18.0, sin(a1) * 18.0, cos(a2) * 18.0 + sin(a2) * 18.0)
			var v := clampf(0.62 + 0.55 * n, 0.12, 0.95)
			if n < -0.18:
				v = lerpf(v, 0.06, smoothstep(-0.18, -0.45, n))
			img.set_pixel(x, y, Color(v, v, v))
	return ImageTexture.create_from_image(img)


func _std_mat(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	return m


func _make_materials() -> void:
	_asphalt_mat = StandardMaterial3D.new()
	_asphalt_mat.albedo_color = Color(0.37, 0.43, 0.53)
	_asphalt_mat.albedo_texture = _make_asphalt_tex()
	_asphalt_mat.roughness = 1.0
	_asphalt_mat.roughness_texture = _make_rough_tex()
	_asphalt_mat.metallic = 0.32
	_asphalt_mat.metallic_specular = 0.72
	_asphalt_mat.uv1_scale = Vector3(4.0, 1.0, 1.0)
	_asphalt_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_asphalt_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_concrete_mat = _std_mat(Color(0.13, 0.16, 0.23), 0.05, 0.72)
	_concrete_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_kerb_mat = _std_mat(Color(0.26, 0.31, 0.4), 0.05, 0.6)
	_kerb_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_paint_mat = _std_mat(Color(0.74, 0.82, 0.92), 0.1, 0.45)
	_paint_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_dark_metal = _std_mat(Color(0.07, 0.075, 0.09), 0.6, 0.45)
	_wall_mat = _std_mat(Color(0.16, 0.19, 0.26), 0.05, 0.78)
	_wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


func _multimesh(mesh: Mesh, count: int, use_colors := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = use_colors
	mm.mesh = mesh
	mm.instance_count = count
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


# ============================================================ road ribbons

## Builds a ribbon along the route between lateral offsets d0..d1. `sample_fn(s) -> bool` can skip
## stretches (e.g. the median through an underpass). Returns a MeshInstance3D (cull disabled).
func _ribbon_mesh(d0: float, d1: float, y_off: float, step: float, uv_v_scale: float, skip_under := false) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev_valid := false
	var p_va := Vector3.ZERO
	var p_vb := Vector3.ZERO
	var p_v := 0.0
	var n := int(ceil(route.L / step))
	for k in n + 1:
		var s := minf(route.L, float(k) * step)
		if skip_under and route.height_at(s) < -0.05:
			prev_valid = false
			continue
		var fa := route.frame_at(s, d0)
		var fb := route.frame_at(s, d1)
		var va := Vector3(fa.x, fa.y + y_off, fa.z)
		var vb := Vector3(fb.x, fb.y + y_off, fb.z)
		var nrm := _frame_normal(fa)
		var v := s * uv_v_scale
		if prev_valid:
			for item in [
				[p_va, Vector2(0.0, p_v)], [p_vb, Vector2(1.0, p_v)], [vb, Vector2(1.0, v)],
				[p_va, Vector2(0.0, p_v)], [vb, Vector2(1.0, v)], [va, Vector2(0.0, v)],
			]:
				st.set_normal(nrm)
				st.set_uv(item[1])
				st.add_vertex(item[0])
		prev_valid = true
		p_va = va
		p_vb = vb
		p_v = v
	return st.commit()


func _frame_normal(fr: Dictionary) -> Vector3:
	# surface normal for a road frame tilted along its tangent by grade g
	var g: float = fr.g
	return Vector3(-g * sin(fr.a), 1.0, -g * cos(fr.a)).normalized()


func _add_ribbon(d0: float, d1: float, y_off: float, step: float, mat: Material, name: String, skip_under := false) -> MeshInstance3D:
	var mesh := _ribbon_mesh(d0, d1, y_off, step, 0.02, skip_under)
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)
	return mi


# ============================================================ road, kerbs, pavements, walls

func _build_road() -> void:
	var rh := route.road_half
	var rt := route.right
	var nd := -route.med
	if route.divided:
		# asphalt: race carriageway + median strip + oncoming (ring-aware frames on the oncoming side)
		var mi := _add_ribbon(-rt, nd, 0.0, 2.0, _asphalt_mat, "AsphaltOncoming")
		mi.mesh.surface_set_material(0, _asphalt_mat)
		mi = _add_ribbon(nd, 0.0, 0.0, 2.0, _asphalt_mat, "AsphaltMedian")
		mi = _add_ribbon(0.0, rh, 0.0, 2.0, _asphalt_mat, "AsphaltRace")
		# median (skipped through the underpass trench) + kerbs
		_add_ribbon(-route.med, 0.0, 0.2, 2.0, _concrete_mat, "Median", true)
		_add_ribbon(-0.28, 0.0, 0.24, 2.0, _kerb_mat, "MedianKerbL", true)
		_add_ribbon(-route.med, -route.med + 0.28, 0.24, 2.0, _kerb_mat, "MedianKerbR", true)
	else:
		# Old City: single carriageway with oncoming lanes on the same road
		var mi := _add_ribbon(-rt, rh, 0.0, 2.0, _asphalt_mat, "AsphaltRoad")
		mi.mesh.surface_set_material(0, _asphalt_mat)
	# pavements + kerbs (beside an underpass frame_at keeps them at ground level)
	_add_ribbon(rh, rh + route.sidewalk, 0.2, 2.0, _concrete_mat, "PavementLeft")
	_add_ribbon(rh, rh + 0.3, 0.24, 2.0, _kerb_mat, "KerbLeft")
	_add_ribbon(-rt - route.sidewalk, -rt, 0.2, 2.0, _concrete_mat, "PavementRight")
	_add_ribbon(-rt - 0.3, -rt, 0.24, 2.0, _kerb_mat, "KerbRight")


func _build_collider() -> void:
	# drivable surface = race carriageway ribbon (d 0..11) following the road height; trimesh on layer 1
	var faces := PackedVector3Array()
	var step := 2.0
	var n := int(ceil(route.L / step))
	var prev_a := Vector3.ZERO
	var prev_b := Vector3.ZERO
	var prev_valid := false
	var d_a := 0.0 if route.divided else -route.road_half
	for k in n + 1:
		var s := minf(route.L, float(k) * step)
		var fa := route.frame_at(s, d_a)
		var fb := route.frame_at(s, route.road_half)
		var va := Vector3(fa.x, fa.y, fa.z)
		var vb := Vector3(fb.x, fb.y, fb.z)
		if prev_valid:
			faces.append_array(PackedVector3Array([prev_a, prev_b, vb, prev_a, vb, va]))
		prev_valid = true
		prev_a = va
		prev_b = vb
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var body := StaticBody3D.new()
	body.name = "RoadCollider"
	body.collision_layer = 1
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


func _build_markings() -> void:
	var rh := route.road_half
	var rt := route.right
	var nd := -route.med
	# solid edge lines follow the road as thin ribbons
	var line_specs: Array = [
		[0.27, 0.41, "LineMedianEdge"], [rh - 0.41, rh - 0.27, "LineKerbEdge"],
		[nd + 0.27, nd + 0.41, "LineOncomingMedianEdge"], [-rt + 0.27, -rt + 0.41, "LineOncomingKerbEdge"],
	]
	if not route.divided:
		line_specs = [[rh - 0.41, rh - 0.27, "LineKerbEdge"], [-rh + 0.27, -rh + 0.41, "LineOncomingKerbEdge"]]
	for spec in line_specs:
		_add_ribbon(spec[0], spec[1], 0.015, 2.0, _paint_mat, spec[2]).mesh.surface_set_material(0, _paint_mat)

	# dashed lane dividers: one merged mesh of short quads hugging the road
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lines: Array = [3.8, 7.4, -6.8, -10.4] if route.divided else [3.8, 7.4, -4.1, -7.7]
	var dash_len := 2.8
	var period := 9.0
	for ld in lines:
		var s := 6.0
		while s + dash_len < route.L - 4.0:
			_emit_road_quad(st, s, s + dash_len, ld - 0.07, ld + 0.07, 0.016)
			s += period
	var mi := MeshInstance3D.new()
	mi.name = "LaneDashes"
	mi.mesh = st.commit()
	mi.material_override = _paint_mat
	add_child(mi)


func _emit_road_quad(st: SurfaceTool, s0: float, s1: float, d0: float, d1: float, y_off: float) -> void:
	var f00 := route.frame_at(s0, d0)
	var f01 := route.frame_at(s0, d1)
	var f10 := route.frame_at(s1, d0)
	var f11 := route.frame_at(s1, d1)
	var v00 := Vector3(f00.x, f00.y + y_off, f00.z)
	var v01 := Vector3(f01.x, f01.y + y_off, f01.z)
	var v10 := Vector3(f10.x, f10.y + y_off, f10.z)
	var v11 := Vector3(f11.x, f11.y + y_off, f11.z)
	var nrm := _frame_normal(f00)
	for v in [v00, v01, v11, v00, v11, v10]:
		st.set_normal(nrm)
		st.add_vertex(v)


func _build_edges_and_walls() -> void:
	# retaining walls for underpass trenches & parapets on elevated bridges/flyovers
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rh := route.road_half
	var has_wall := false
	var rt := route.right
	var edges := [
		{"d_in": rh, "d_out": rh + 0.32, "side": 1.0},
		{"d_in": -rt, "d_out": -rt - 0.32, "side": -1.0},
	]
	if route.divided:
		edges.append({"d_in": 0.0, "d_out": -0.32, "side": -1.0})
	var step := 2.0
	var k := 0
	var total := int(ceil(route.L / step))
	for e in edges:
		for i in total:
			var s0 := float(i) * step
			var s1 := minf(route.L, s0 + step)
			var y0 := route.height_at(s0)
			var y1 := route.height_at(s1)
			var low0 := false
			var high0 := false
			if y0 < -0.1 or y1 < -0.1:
				low0 = true
			elif y0 > 0.15 or y1 > 0.15:
				high0 = true
			if not low0 and not high0:
				continue
			has_wall = true
			var top0: float
			var top1: float
			var bot0: float
			var bot1: float
			if low0:
				bot0 = minf(y0, 0.2) - 0.3
				bot1 = minf(y1, 0.2) - 0.3
				top0 = 0.55
				top1 = 0.55
			else:
				bot0 = y0 - 0.05
				bot1 = y1 - 0.05
				top0 = y0 + 0.95
				top1 = y1 + 0.95
			var d_in: float = e.d_in
			var d_out: float = e.d_out
			var f0_in := route.frame_at(s0, d_in)
			var f0_out := route.frame_at(s0, d_out)
			var f1_in := route.frame_at(s1, d_in)
			var f1_out := route.frame_at(s1, d_out)
			# inner face (towards the road)
			var a0 := Vector3(f0_in.x, bot0, f0_in.z)
			var a1 := Vector3(f0_in.x, top0, f0_in.z)
			var b0 := Vector3(f1_in.x, bot1, f1_in.z)
			var b1 := Vector3(f1_in.x, top1, f1_in.z)
			var n_in := Vector3(-route.frame_at(s0, d_in).nx * float(e.side), 0.0, -route.frame_at(s0, d_in).nz * float(e.side))
			for v in [a0, a1, b1, a0, b1, b0]:
				st.set_normal(n_in)
				st.add_vertex(v)
			# top cap
			var c0 := Vector3(f0_out.x, top0, f0_out.z)
			var c1 := Vector3(f1_out.x, top1, f1_out.z)
			for v in [a1, c0, c1, a1, c1, b1]:
				st.set_normal(Vector3.UP)
				st.add_vertex(v)
			# outer face (away from the road)
			var o0 := Vector3(f0_out.x, bot0, f0_out.z)
			var o1 := Vector3(f1_out.x, bot1, f1_out.z)
			var n_out := -n_in
			for v in [a1, o1, c1, a1, c0, o1]:
				st.set_normal(n_out)
				st.add_vertex(v)
			k += 1
	if has_wall:
		var mi := MeshInstance3D.new()
		mi.name = "WallsAndParapets"
		mi.mesh = st.commit()
		mi.material_override = _wall_mat
		add_child(mi)


# ============================================================ buildings & neon signs

func _build_buildings_and_signs() -> void:
	var facade_mat := ShaderMaterial.new()
	facade_mat.shader = load("res://shaders/facade.gdshader")
	facade_mat.set_shader_parameter("lit_fraction", 0.2)
	facade_mat.set_shader_parameter("energy", 0.8)
	facade_mat.set_shader_parameter("shop_energy", 0.075)

	var rh := route.road_half
	var rt := route.right
	var bd_left := rh + route.sidewalk + BUILDING_OFF
	var bd_right := -(rt + route.sidewalk + BUILDING_OFF)

	var xforms: Array[Transform3D] = []
	var bcols: Array[Color] = []
	var sign_xf: Array[Transform3D] = []
	var sign_cols: Array[Color] = []

	# side streets open through the facade line: leave a gap on the side each arm leaves to
	var gaps: Array = [[], []]
	for arm in _arm_spots:
		var span: float = maxf(2.2, float(arm.w) * maxf(0.3, absf(sin(deg_to_rad(float(arm.rel))))))
		var gsd := 0 if int(arm.side) > 0 else 1
		gaps[gsd].append([float(arm.s) - span * 0.5 - 3.0, float(arm.s) + span * 0.5 + 3.0])
	for side in 2:
		var dirx := 1.0 if side == 0 else -1.0 # +d away from the road
		var d_face: float = bd_left if side == 0 else bd_right
		# split [0, L-4] into the intervals left free by the arms, then fill each with random-width buildings
		var gs: Array = gaps[side]
		gs.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
		var allowed: Array = []
		var cur := 0.0
		for g in gs:
			if float(g[0]) > cur:
				allowed.append([cur, minf(float(g[0]), route.L - 4.0)])
			cur = maxf(cur, float(g[1]))
		if cur < route.L - 4.0:
			allowed.append([cur, route.L - 4.0])
		for span_ok in allowed:
			var s := float(span_ok[0])
			var s_end := float(span_ok[1])
			while s < s_end - 4.0:
				var w := minf(_rng.randf_range(10.0, 22.0), s_end - s)
				if w < 4.0:
					break
				var h := _rng.randf_range(7.0, 23.0)
				if _rng.randf() < 0.12:
					h = _rng.randf_range(26.0, 42.0)
				var depth := _rng.randf_range(9.0, 17.0)
				var s_mid := s + w * 0.5
				var d_mid := d_face + dirx * depth * 0.5
				var fr := route.frame_at(s_mid, d_mid)
				var a: float = fr.a
				var basis := Basis(Vector3.UP, a) * Basis.from_scale(Vector3(depth, h, w))
				xforms.append(Transform3D(basis, Vector3(fr.x, 0.2 + h * 0.5, fr.z)))
				var b := _rng.randf_range(0.45, 1.05)
				var tp := _rng.randf()
				bcols.append(Color(b * (0.86 if tp > 0.5 else 1.0), b * (0.96 if tp < 0.3 else 1.0), b * (1.12 if tp > 0.4 else 1.0), 1.0))

				# neon signs on the facade facing the road
				var n_signs := 1 if _rng.randf() < 0.65 else 2
				for k in n_signs:
					var col: Color = NEON_COLORS[_rng.randi() % NEON_COLORS.size()]
					var vertical := _rng.randf() < 0.3 and h > 10.0
					var sw: float
					var sh: float
					var sy: float
					var ss: float
					if vertical:
						sw = _rng.randf_range(0.6, 0.9)
						sh = _rng.randf_range(2.6, 4.2)
						sy = _rng.randf_range(6.0, maxf(6.5, h - 2.0))
						ss = s + _rng.randf_range(1.2, maxf(1.5, w - 1.2))
					else:
						sw = _rng.randf_range(2.4, minf(6.5, w * 0.55))
						sh = _rng.randf_range(0.7, 1.35)
						sy = _rng.randf_range(3.55, 5.1)
						ss = s_mid + _rng.randf_range(-0.22, 0.22) * maxf(0.0, w - sw)
					var sfr := route.frame_at(ss, d_face - dirx * 0.09)
					var origin := Vector3(sfr.x, 0.2 + sy, sfr.z)
					var A: float = sfr.a
					var T := Vector3(sin(A), 0.0, cos(A))
					var x_axis := T if side == 0 else -T
					var z_axis := x_axis.cross(Vector3.UP)
					sign_xf.append(Transform3D(Basis(x_axis * sw, Vector3.UP * sh, z_axis), origin))
					sign_cols.append(col)
					_sign_spots.append({"s": ss, "pos": Vector3(sfr.x, clampf(0.2 + sy, 3.4, 5.6), sfr.z) + z_axis * 0.8, "color": col})
				s += w

	# side-street arm buildings: shop-front rows flanking the arm + a closing block at the end
	for arm in _arm_spots:
		var aa: float = arm.a
		var atx := sin(aa)
		var atz := cos(aa)
		var anx := cos(aa)
		var anz := -sin(aa)
		var aw: float = arm.w
		var ali: float = arm.len_in
		var alt: float = arm.len
		var abase: float = arm.y + 0.27
		var ab := Basis(Vector3.UP, aa)
		var bt: float = ali + 9.0
		while bt < alt - 10.0:
			var blen := minf(_rng.randf_range(9.0, 15.0), alt - 10.0 - bt)
			if blen < 4.0:
				break
			var bh := _rng.randf_range(6.5, 15.0)
			if _rng.randf() < 0.18:
				bh = _rng.randf_range(16.0, 24.0)
			var bdep := _rng.randf_range(7.0, 10.0)
			for sd in [-1.0, 1.0]:
				var lat: float = sd * (aw * 0.5 + 2.2 + bdep * 0.5)
				var mt := bt + blen * 0.5
				xforms.append(Transform3D(ab * Basis.from_scale(Vector3(bdep, bh, blen)), Vector3(arm.x + atx * mt + anx * lat, abase + bh * 0.5, arm.z + atz * mt + anz * lat)))
				var br := _rng.randf_range(0.5, 1.0)
				bcols.append(Color(br * 0.92, br * 0.98, br * 1.06, 1.0))
			bt += blen + _rng.randf_range(1.0, 2.5)
		# closing building across the far end of the side street
		var ch := _rng.randf_range(11.0, 22.0)
		var cdep := _rng.randf_range(8.0, 12.0)
		var endt: float = alt + cdep * 0.5 - 1.0
		xforms.append(Transform3D(ab * Basis.from_scale(Vector3(aw + 14.0, ch, cdep)), Vector3(arm.x + atx * endt, abase + ch * 0.5, arm.z + atz * endt)))
		bcols.append(Color(0.85, 0.9, 1.0, 1.0))

	var bmesh := BoxMesh.new()
	bmesh.size = Vector3(1.0, 1.0, 1.0)
	bmesh.material = facade_mat
	var buildings := _multimesh(bmesh, xforms.size(), true)
	buildings.name = "Buildings"
	for i in xforms.size():
		buildings.multimesh.set_instance_transform(i, xforms[i])
		buildings.multimesh.set_instance_color(i, bcols[i])

	var sign_shader := ShaderMaterial.new()
	sign_shader.shader = load("res://shaders/sign.gdshader")
	sign_shader.set_shader_parameter("boost", 3.4)
	var smesh := QuadMesh.new()
	smesh.size = Vector2(1.0, 1.0)
	smesh.material = sign_shader
	var signs := _multimesh(smesh, sign_xf.size(), true)
	signs.name = "NeonSigns"
	for i in sign_xf.size():
		signs.multimesh.set_instance_transform(i, sign_xf[i])
		signs.multimesh.set_instance_color(i, sign_cols[i])

	_sign_spots.sort_custom(func(a, b): return a.s < b.s)


# ============================================================ side streets & underpass wall lamps

## Side-street arms: asphalt slabs cut through the pavement line (a touch above the kerb so the
## junction reads), raised footpaths, a striped barrier and lane dashes — the flanking shops and the
## closing building are appended to the Buildings MultiMesh in _build_buildings_and_signs.
func _build_arms() -> void:
	if _arm_spots.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for arm in _arm_spots:
		var a: float = arm.a
		var tx := sin(a)
		var tz := cos(a)
		var nx := cos(a)
		var nz := -sin(a)
		var w: float = arm.w
		var li: float = arm.len_in
		var lt: float = arm.len
		var base: float = arm.y + 0.262
		var hw := w * 0.5
		var p0 := Vector3(arm.x, arm.y, arm.z)
		var end_c := p0 + Vector3(tx, 0.0, tz) * lt
		# footpaths both sides (beyond the building line)
		var fw := 2.2
		var yf := base + 0.09
		var fs0 := p0 + Vector3(tx, 0.0, tz) * li
		var fs1 := end_c
		for sgn in [1.0, -1.0]:
			var inner0: Vector3 = fs0 + Vector3(nx, 0.0, nz) * (sgn * hw)
			var inner1: Vector3 = fs1 + Vector3(nx, 0.0, nz) * (sgn * hw)
			var outer0: Vector3 = fs0 + Vector3(nx, 0.0, nz) * (sgn * (hw + fw))
			var outer1: Vector3 = fs1 + Vector3(nx, 0.0, nz) * (sgn * (hw + fw))
			for v in ([inner0, inner1, outer1, inner0, outer1, outer0] if sgn > 0.0 else [inner0, outer1, inner1, inner0, outer0, outer1]):
				st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(v.x, yf, v.z))
		count += 1
	if count > 0:
		var mi := MeshInstance3D.new()
		mi.name = "SideStreetArms"
		mi.mesh = st.commit()
		mi.material_override = _concrete_mat
		add_child(mi)
	# asphalt slip laid separately so it keeps the asphalt material (and wet look)
	var sa := SurfaceTool.new()
	sa.begin(Mesh.PRIMITIVE_TRIANGLES)
	for arm in _arm_spots:
		var a2: float = arm.a
		var tx2 := sin(a2)
		var tz2 := cos(a2)
		var nx2 := cos(a2)
		var nz2 := -sin(a2)
		var hw2: float = arm.w * 0.5
		var li2: float = arm.len_in - 0.15
		var lt2: float = arm.len
		var y2: float = arm.y + 0.285
		var b0 := Vector3(arm.x, 0.0, arm.z) + Vector3(tx2, 0.0, tz2) * li2
		var b1 := Vector3(arm.x, 0.0, arm.z) + Vector3(tx2, 0.0, tz2) * lt2
		for v in [b0 + Vector3(nx2, 0.0, nz2) * hw2, b1 + Vector3(nx2, 0.0, nz2) * hw2, b1 - Vector3(nx2, 0.0, nz2) * hw2,
				b0 + Vector3(nx2, 0.0, nz2) * hw2, b1 - Vector3(nx2, 0.0, nz2) * hw2, b0 - Vector3(nx2, 0.0, nz2) * hw2]:
			sa.set_normal(Vector3.UP)
			sa.add_vertex(Vector3(v.x, y2, v.z))
	if _arm_spots.size() > 0:
		var am := MeshInstance3D.new()
		am.name = "SideStreetAsphalt"
		am.mesh = sa.commit()
		am.material_override = _asphalt_mat
		add_child(am)
	# barricades closing the side streets + a few lane dashes
	var bar_mesh := BoxMesh.new()
	bar_mesh.size = Vector3(1.0, 1.0, 1.0)
	bar_mesh.material = _kerb_mat
	var bar_mmi := _multimesh(bar_mesh, _arm_spots.size())
	bar_mmi.name = "SideStreetBarricades"
	for i in _arm_spots.size():
		var arm2: Dictionary = _arm_spots[i]
		var aa: float = arm2.a
		var w2: float = arm2.w
		var lt3: float = arm2.len - 9.0
		var cx: float = arm2.x + sin(aa) * lt3
		var cz: float = arm2.z + cos(aa) * lt3
		var basis := Basis(Vector3.UP, aa) * Basis.from_scale(Vector3(0.42, 1.0, w2 * 0.94))
		bar_mmi.multimesh.set_instance_transform(i, Transform3D(basis, Vector3(cx, arm2.y + 0.29 + 0.5, cz)))


## Warm wall lamps along the underpass retaining walls (web underpass glow): emissive fixtures on the
## inner faces every ~11 m, additive wall-wash quads behind them, plus static warm omni lights.
func _build_underpass_lamps() -> void:
	var rh := route.road_half
	var rt := route.right
	var spots: Array = [] # {pos, y, a, side, nx, nz}
	var lights: Array = []
	var s := 8.0
	var next_light := 20.0
	while s < route.L - 8.0:
		var h := route.height_at(s)
		if h < -0.45:
			for wall in [[rh, 1.0], [-rt, -1.0]]:
				var d_in: float = wall[0]
				var side: float = wall[1]
				var fr := route.frame_at(s, d_in - side * 0.08)
				spots.append({"x": fr.x, "z": fr.z, "y": h + 3.4, "a": fr.a, "side": side, "nx": fr.nx, "nz": fr.nz, "d": d_in})
			if s >= next_light:
				next_light = s + 44.0
				var fc := route.frame_at(s + 5.5, (rh - rt) * 0.5)
				lights.append({"x": fc.x, "y": h + 3.2, "z": fc.z})
			s += 11.0
		else:
			s += 3.0
	if spots.is_empty():
		return
	# emissive fixtures
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(0.06, 0.05, 0.04)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.82, 0.6)
	lamp_mat.emission_energy_multiplier = 6.5
	var box := BoxMesh.new()
	box.size = Vector3(0.16, 0.34, 1.15)
	box.material = lamp_mat
	var f_mmi := _multimesh(box, spots.size())
	f_mmi.name = "UnderpassLamps"
	for i in spots.size():
		var sp: Dictionary = spots[i]
		f_mmi.multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.UP, float(sp.a)), Vector3(float(sp.x) - float(sp.nx) * float(sp.side) * 0.08, float(sp.y), float(sp.z) - float(sp.nz) * float(sp.side) * 0.08)))
	# additive warm wall wash quads (facing the road)
	var wash := StandardMaterial3D.new()
	wash.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	wash.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wash.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	wash.albedo_texture = JRUtil.make_radial_tex(64, 2.2)
	wash.albedo_color = Color(0.5, 0.36, 0.22)
	wash.cull_mode = BaseMaterial3D.CULL_DISABLED
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = wash
	var w_mmi := _multimesh(quad, spots.size(), true)
	w_mmi.name = "UnderpassGlow"
	for i in spots.size():
		var sp2: Dictionary = spots[i]
		var T := Vector3(sin(float(sp2.a)), 0.0, cos(float(sp2.a)))
		var side2: float = sp2.side
		var z_axis := Vector3(-float(sp2.nx) * side2, 0.0, -float(sp2.nz) * side2)
		var basis := Basis(T * side2 * 3.6, Vector3.UP * 2.5, z_axis)
		w_mmi.multimesh.set_instance_transform(i, Transform3D(basis, Vector3(float(sp2.x), float(sp2.y), float(sp2.z))))
		w_mmi.multimesh.set_instance_color(i, Color(1.0, 0.82, 0.6, 0.5))
	# static warm lights inside the trench
	for lp in lights:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.8, 0.58)
		l.light_energy = 2.6
		l.omni_range = 16.0
		l.omni_attenuation = 1.25
		l.shadow_enabled = false
		l.position = Vector3(float(lp.x), float(lp.y), float(lp.z))
		add_child(l)


# ============================================================ lamps, lights, pools, gantries

func _lamp_positions() -> void:
	# median twin-arm street lamps every 26 m (skipped through the underpass trench)
	_lamps.clear()
	var s := LAMP_FIRST_S
	while s < route.L - 10.0:
		if route.height_at(s) > -0.05:
			_lamps.append(s)
		s += LAMP_SPACING


func _build_lamps() -> void:
	_lamp_positions()
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(0.05, 0.04, 0.03)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(0.72, 0.86, 1.0)
	lamp_mat.emission_energy_multiplier = 7.5

	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.07
	pole_mesh.bottom_radius = 0.12
	pole_mesh.height = 8.8
	pole_mesh.radial_segments = 8
	pole_mesh.material = _dark_metal
	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(8.6, 0.1, 0.14)
	arm_mesh.material = _dark_metal
	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.8, 0.1, 0.36)
	head_mesh.material = lamp_mat

	var pole_mmi := _multimesh(pole_mesh, _lamps.size())
	var arm_mmi := _multimesh(arm_mesh, _lamps.size())
	var head_mmi := _multimesh(head_mesh, _lamps.size() * 2)
	pole_mmi.name = "LampPoles"
	arm_mmi.name = "LampArms"
	head_mmi.name = "LampHeads"
	var heads: Array = []
	for i in _lamps.size():
		var s: float = _lamps[i]
		var base_y := route.height_at(s) + 0.2
		if route.divided:
			var fc := route.frame_at(s, LAMP_MEDIAN_D)
			var A: float = fc.a
			var up_basis := Basis(Vector3.UP, A)
			pole_mmi.multimesh.set_instance_transform(i, Transform3D(up_basis, Vector3(fc.x, base_y + 4.4, fc.z)))
			arm_mmi.multimesh.set_instance_transform(i, Transform3D(up_basis, Vector3(fc.x, base_y + 8.73, fc.z)))
			var hp: Array = []
			for side in 2:
				var hd: float = LAMP_MEDIAN_D + (LAMP_HEAD_OFFSET if side == 0 else -LAMP_HEAD_OFFSET)
				var fh := route.frame_at(s, hd)
				var hpv := Vector3(fh.x, base_y + 8.65, fh.z)
				hp.append(hpv)
				head_mmi.multimesh.set_instance_transform(i * 2 + side, Transform3D(up_basis, hpv))
			heads.append(hp)
		else:
			# Old City (single carriageway): one kerb-side lamp per post, alternating sides
			var side_sign := 1.0 if (i % 2 == 0) else -1.0
			var d_pole: float = side_sign * (route.road_half + 1.3)
			var fc2 := route.frame_at(s, d_pole)
			var up_basis2 := Basis(Vector3.UP, fc2.a)
			pole_mmi.multimesh.set_instance_transform(i, Transform3D(up_basis2, Vector3(fc2.x, base_y + 4.4, fc2.z)))
			arm_mmi.multimesh.set_instance_transform(i, Transform3D(up_basis2, Vector3(fc2.x, base_y + 8.73, fc2.z)))
			var fh2 := route.frame_at(s, d_pole - side_sign * LAMP_HEAD_OFFSET)
			var hpv2 := Vector3(fh2.x, base_y + 8.65, fh2.z)
			head_mmi.multimesh.set_instance_transform(i * 2, Transform3D(up_basis2, hpv2))
			head_mmi.multimesh.set_instance_transform(i * 2 + 1, Transform3D(up_basis2, hpv2))
			heads.append([hpv2, hpv2])
	for i in 10:
		var l := OmniLight3D.new()
		l.light_color = Color(0.7, 0.84, 1.0)
		l.light_energy = 3.6
		l.omni_range = 21.0
		l.omni_attenuation = 1.3
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_lamp_lights.append(l)
	_lamp_head_positions = heads


var _lamp_head_positions: Array = []


func _build_glow_pools() -> void:
	var radial := JRUtil.make_radial_tex(64, 2.2)
	var glow_shader := ShaderMaterial.new()
	glow_shader.shader = load("res://shaders/glow_quad.gdshader")
	glow_shader.set_shader_parameter("tex", radial)
	glow_shader.set_shader_parameter("boost", 1.1)
	var quad := PlaneMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = glow_shader

	# sodium/LED pools under each lamp head, oriented along the road (flat on ground/road height)
	var pool_mmi := _multimesh(quad, _lamps.size() * 2, true)
	pool_mmi.name = "LampPools"
	for i in _lamps.size():
		var s: float = _lamps[i]
		for side in 2:
			var hp: Vector3 = _lamp_head_positions[i][side]
			var fr := route.frame_at(s, 0.0)
			var y_base := route.height_at(s)
			var basis := Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(6.2, 1.0, 9.0))
			pool_mmi.multimesh.set_instance_transform(i * 2 + side, Transform3D(basis, Vector3(hp.x, y_base + 0.035, hp.z)))
			var pool_alpha := (0.3 if side == 0 else 0.2) if route.divided else (0.26 if side == 0 else 0.0)
			pool_mmi.multimesh.set_instance_color(i * 2 + side, Color(0.62, 0.8, 1.0, pool_alpha))

	# neon spill washes along both kerbs
	var spills: Array = []
	var s := 24.0
	while s < route.L - 20.0:
		if route.height_at(s) > -0.05:
			var fr := route.frame_at(s, 0.0)
			var y := route.height_at(s) + 0.04
			var c1: Color = SPILL_COLORS[_rng.randi() % SPILL_COLORS.size()]
			var p1 := route.frame_at(s, route.road_half - 0.8)
			spills.append([Vector3(p1.x, y, p1.z), Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(_rng.randf_range(4.6, 6.6), 1.0, _rng.randf_range(4.6, 6.8))), Color(c1.r, c1.g, c1.b, 0.34)])
			if _rng.randf() < 0.7:
				var c2: Color = SPILL_COLORS[_rng.randi() % SPILL_COLORS.size()]
				var p2 := route.frame_at(s - 9.0, -route.right + 0.4)
				spills.append([Vector3(p2.x, y, p2.z), Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(_rng.randf_range(4.6, 6.6), 1.0, _rng.randf_range(4.6, 6.8))), Color(c2.r, c2.g, c2.b, 0.2)])
		s += 22.0
	# warm pools down the side-street arms so the openings read at night
	for arm in _arm_spots:
		var aa: float = arm.a
		var atx := sin(aa)
		var atz := cos(aa)
		var aw: float = arm.w
		var at := float(arm.len_in) + 15.0
		while at < float(arm.len) - 12.0:
			spills.append([Vector3(float(arm.x) + atx * at, float(arm.y) + 0.34, float(arm.z) + atz * at), Basis(Vector3.UP, aa) * Basis.from_scale(Vector3(maxf(4.0, aw * 0.72), 1.0, 8.5)), Color(1.0, 0.7, 0.4, 0.30)])
			at += 19.0
	var spill_mmi := _multimesh(quad, spills.size(), true)
	spill_mmi.name = "NeonSpills"
	for i in spills.size():
		spill_mmi.multimesh.set_instance_transform(i, Transform3D(spills[i][1], spills[i][0]))
		spill_mmi.multimesh.set_instance_color(i, spills[i][2])


func _build_gantry_frames() -> void:
	# structural frames of the checkpoint gantries (the FINISH / CHECKPOINT text labels are built by Main's HUD/race layer via gantry_label_pos)
	_gantry_posts.clear()
	for i in route.checkpoints.size():
		var s: float = route.checkpoints[i]
		var y := route.height_at(s)
		var cfr := route.frame_at(s, 5.5 if route.divided else 0.0)
		var A: float = cfr.a
		var T := Vector3(sin(A), 0.0, cos(A))
		var N := Vector3(cos(A), 0.0, -sin(A))
		var yaw_basis := Basis(Vector3.UP, A)
		var g_lo := -0.35 if route.divided else -route.right - 0.35
		var g_hi := 11.35 if route.divided else route.road_half + 0.35
		for d in [g_lo, g_hi]:
			var fr := route.frame_at(s, d)
			var post := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.26, 7.0, 0.26)
			bm.material = _dark_metal
			post.mesh = bm
			post.position = Vector3(fr.x, y + 3.5, fr.z)
			add_child(post)
		var bar := MeshInstance3D.new()
		var barm := BoxMesh.new()
		barm.size = Vector3(g_hi - g_lo + 1.3, 0.62, 0.3)
		barm.material = _dark_metal
		bar.mesh = barm
		bar.transform = Transform3D(yaw_basis, Vector3(cfr.x, y + 6.85, cfr.z))
		add_child(bar)
		_gantry_posts.append({"pos": Vector3(cfr.x, y + 6.85, cfr.z), "yaw": A, "d": 5.5})


var _gantry_posts: Array = []


func gantry_posts() -> Array:
	return _gantry_posts


func _build_sign_lights() -> void:
	for i in 6:
		var l := OmniLight3D.new()
		l.light_color = Color(0.2, 0.8, 1.0)
		l.light_energy = 2.4
		l.omni_range = 16.0
		l.omni_attenuation = 1.35
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_sign_lights.append(l)


var _last_lamp_s := -9999.0
var _last_sign_s := -9999.0


func _process(_delta: float) -> void:
	if target == null or _lamps.is_empty():
		return
	var car_s: float = target.road_s
	if absf(car_s - _last_lamp_s) > 2.0:
		_last_lamp_s = car_s
		var car_xf := target.get_global_transform_interpolated()
		var tp := car_xf.origin
		var best := 0
		var bd := 1.0e18
		for i in _lamps.size():
			var hp: Vector3 = _lamp_head_positions[i][0]
			var dx := hp.x - tp.x
			var dz := hp.z - tp.z
			var dd := dx * dx + dz * dz
			if dd < bd:
				bd = dd
				best = i
		if best != _lamp_center:
			_lamp_center = best
			var li := 0
			for span in range(-2, 3):
				var i := best + span
				for side in 2:
					var light := _lamp_lights[li]
					li += 1
					if i < 0 or i >= _lamps.size():
						light.visible = false
						continue
					light.visible = true
					light.position = _lamp_head_positions[i][side]
	if absf(car_s - _last_sign_s) > 3.0:
		_last_sign_s = car_s
		_update_sign_lights(target.get_global_transform_interpolated().origin)


func _update_sign_lights(car_pos: Vector3) -> void:
	if _sign_spots.is_empty():
		return
	# coarse nearest by world distance: iterate all spots but only every 2nd frame (cached result otherwise)
	var best: Array = []
	var maxd2 := 45.0 * 45.0
	for sp in _sign_spots:
		var p: Vector3 = sp.pos
		var dx := p.x - car_pos.x
		var dz := p.z - car_pos.z
		var d2 := dx * dx + dz * dz
		if d2 > maxd2:
			continue
		# insert into top 6
		var placed := false
		for k in best.size():
			if d2 < best[k][0]:
				best.insert(k, [d2, sp])
				placed = true
				break
		if not placed:
			best.append([d2, sp])
		if best.size() > 6:
			best.resize(6)
	for i in _sign_lights.size():
		var l := _sign_lights[i]
		if i < best.size():
			var sp: Dictionary = best[i][1]
			l.visible = true
			l.position = sp.pos
			l.light_color = sp.color
		else:
			l.visible = false
