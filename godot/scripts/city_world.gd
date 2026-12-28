extends Node3D
## Procedural night city built along a Route (exported from the web build's 05_maps.js):
## curved road ribbons with real height (underpass trench, flyover ramps), markings, median,
## pavements, retaining walls / bridge parapets, MultiMesh buildings (facade shader), neon signs,
## lamp posts + pooled real lights, sodium/neon pools on the road, checkpoint gantries.
##
## World frame = web road coords: x/z metres, heading A with tangent (sin A, cos A); +d = left.

const BUILDING_OFF := 0.8 # gap between pavement edge and facade
const CHUNK_LEN := 200.0 # route length of each culling chunk
const PROP_VIS_RANGE := 350.0 # 250 m show distance + half a 200 m chunk, measured from chunk centre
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
var _extra_pools: Array = [] # light pools appended by furniture/landmarks: [pos, basis, color]
var _cart_spots: Array = [] # [s, side] of fruit carts for tree spacing
var _road_sign_spots: Array = [] # [s, side] of roadside direction signs for tree spacing
var _lamp_shafts: Array[MeshInstance3D] = []
# wet-road planar reflection rig (half-res mirror camera -> shader in shaders/wet_asphalt.gdshader)
var _refl_vp: SubViewport
var _refl_cam: Camera3D
var _wet_shader: ShaderMaterial
var env_source: Environment # main WorldEnvironment, passed in by main.gd
var _wet_time := 0.0
var _refl_size := Vector2i.ZERO
const MIRROR_EXCLUDED := [
	"AsphaltOncoming", "AsphaltMedian", "AsphaltRace", "AsphaltRoad", "Median", "MedianKerbL", "MedianKerbR",
	"PavementLeft", "PavementRight", "KerbLeft", "KerbRight",
	"LineMedianEdge", "LineKerbEdge", "LineOncomingMedianEdge", "LineOncomingKerbEdge", "LaneDashes",
	"ZebraCrossings", "FinishCheckerLight", "FinishCheckerDark",
	"SideStreetArms", "SideStreetAsphalt", "LampPools", "NeonSpills",
]

# materials shared across builders
var _asphalt_mat: ShaderMaterial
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
	_build_furniture()
	_build_lamps()
	_build_lamp_shafts()
	_build_glow_pools()
	_build_gantry_frames()
	_build_sign_lights()
	_setup_wet_reflection()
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
	_asphalt_mat = ShaderMaterial.new()
	_asphalt_mat.shader = load("res://shaders/wet_asphalt.gdshader")
	_asphalt_mat.set_shader_parameter("albedo_tex", _make_asphalt_tex())
	_asphalt_mat.set_shader_parameter("rough_tex", _make_rough_tex())
	_asphalt_mat.set_shader_parameter("albedo_tint", Color(0.37, 0.43, 0.53))
	_asphalt_mat.set_shader_parameter("metallic", 0.32)
	_asphalt_mat.set_shader_parameter("specular", 0.72)
	_asphalt_mat.set_shader_parameter("wetness", 0.75)
	_wet_shader = _asphalt_mat
	_concrete_mat = _std_mat(Color(0.13, 0.16, 0.23), 0.05, 0.72)
	_concrete_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_kerb_mat = _std_mat(Color(0.26, 0.31, 0.4), 0.05, 0.6)
	_kerb_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_paint_mat = _std_mat(Color(0.74, 0.82, 0.92), 0.1, 0.22) # wet lane paint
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


## Shared grouping helper for every chunked object: each entry carries its route s at index 0
## and is bucketed into a 200 m route chunk.
func _group_route_chunks(entries: Array) -> Dictionary:
	var groups := {}
	for e in entries:
		var key := int(floor(clampf(float(e[0]), 0.0, maxf(0.0, route.L - 0.001)) / CHUNK_LEN))
		if not groups.has(key):
			groups[key] = []
		groups[key].append(e)
	return groups


func _sorted_chunk_keys(groups: Dictionary) -> Array:
	var keys := groups.keys()
	keys.sort()
	return keys


func _chunk_center(key: int) -> Vector3:
	var mid_s := clampf((float(key) + 0.5) * CHUNK_LEN, 0.0, route.L)
	var fr := route.frame_at(mid_s, 0.0)
	return Vector3(fr.x, fr.y, fr.z)


## Builds one MultiMeshInstance3D per route chunk, each centred on its chunk so frustum culling,
## shadow splits and visibility_range_end measure from the chunk instead of the whole 8 km route.
## items: Array of [route_s, Transform3D, optional Color].
func _chunked_multimesh(mesh: Mesh, items: Array, base_name: String, use_colors := false,
		vis_range_end := 0.0, cast_shadow := true) -> Array:
	var out: Array = []
	var groups := _group_route_chunks(items)
	for key in _sorted_chunk_keys(groups):
		var group: Array = groups[key]
		var c := _chunk_center(int(key))
		var mmi := _multimesh(mesh, group.size(), use_colors)
		mmi.name = "%s_%d" % [base_name, int(key)]
		mmi.position = c
		for i in group.size():
			var e: Array = group[i]
			var xf: Transform3D = e[1]
			mmi.multimesh.set_instance_transform(i, Transform3D(xf.basis, xf.origin - c))
			if use_colors:
				mmi.multimesh.set_instance_color(i, e[2])
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if vis_range_end > 0.0:
			mmi.visibility_range_end = vis_range_end
		out.append(mmi)
	return out


# ============================================================ road ribbons

## Builds a ribbon chunk along the route between lateral offsets d0..d1, from s_begin to s_end.
## `skip_under` skips stretches through an underpass. Vertices are relative to `origin`.
func _ribbon_mesh(d0: float, d1: float, y_off: float, step: float, uv_v_scale: float,
		skip_under: bool, s_begin: float, s_end: float, origin: Vector3) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev_valid := false
	var p_va := Vector3.ZERO
	var p_vb := Vector3.ZERO
	var p_v := 0.0
	var has_verts := false
	var s := s_begin
	while true:
		if not (skip_under and route.height_at(s) < -0.05):
			var fa := route.frame_at(s, d0)
			var fb := route.frame_at(s, d1)
			var va := Vector3(fa.x, fa.y + y_off, fa.z) - origin
			var vb := Vector3(fb.x, fb.y + y_off, fb.z) - origin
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
				has_verts = true
			prev_valid = true
			p_va = va
			p_vb = vb
			p_v = v
		else:
			prev_valid = false
		if s >= s_end - 0.0001:
			break
		s = minf(s_end, s + step)
	return st.commit() if has_verts else null


func _frame_normal(fr: Dictionary) -> Vector3:
	# surface normal for a road frame tilted along its tangent by grade g
	var g: float = fr.g
	return Vector3(-g * sin(fr.a), 1.0, -g * cos(fr.a)).normalized()


func _add_ribbon(d0: float, d1: float, y_off: float, step: float, mat: Material, name: String, skip_under := false) -> Array:
	var spans: Array = []
	var s0 := 0.0
	while s0 < route.L - 0.001:
		var s1 := minf(route.L, s0 + CHUNK_LEN)
		spans.append([(s0 + s1) * 0.5, s0, s1])
		s0 = s1
	var out: Array = []
	var groups := _group_route_chunks(spans)
	for key in _sorted_chunk_keys(groups):
		for span in groups[key]:
			var sb := float(span[1])
			var se := float(span[2])
			var spanning_center := route.frame_at((sb + se) * 0.5, (d0 + d1) * 0.5)
			var origin := Vector3(spanning_center.x, spanning_center.y, spanning_center.z)
			var mesh := _ribbon_mesh(d0, d1, y_off, step, 0.02, skip_under, sb, se, origin)
			if mesh == null:
				continue
			var mi := MeshInstance3D.new()
			mi.name = "%s_%d" % [name, int(key)]
			mi.mesh = mesh
			mi.material_override = mat
			mi.position = origin
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			out.append(mi)
	return out


# ============================================================ road, kerbs, pavements, walls

func _build_road() -> void:
	var rh := route.road_half
	var rt := route.right
	var nd := -route.med
	if route.divided:
		# asphalt: race carriageway + median strip + oncoming (ring-aware frames on the oncoming side)
		for mi in _add_ribbon(-rt, nd, 0.0, 2.0, _asphalt_mat, "AsphaltOncoming"):
			mi.mesh.surface_set_material(0, _asphalt_mat)
		_add_ribbon(nd, 0.0, 0.0, 2.0, _asphalt_mat, "AsphaltMedian")
		_add_ribbon(0.0, rh, 0.0, 2.0, _asphalt_mat, "AsphaltRace")
		# median (skipped through the underpass trench) + kerbs
		_add_ribbon(-route.med, 0.0, 0.2, 2.0, _concrete_mat, "Median", true)
		_add_ribbon(-0.28, 0.0, 0.24, 2.0, _kerb_mat, "MedianKerbL", true)
		_add_ribbon(-route.med, -route.med + 0.28, 0.24, 2.0, _kerb_mat, "MedianKerbR", true)
	else:
		# Old City: single carriageway with oncoming lanes on the same road
		for mi in _add_ribbon(-rt, rh, 0.0, 2.0, _asphalt_mat, "AsphaltRoad"):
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
		for mi in _add_ribbon(spec[0], spec[1], 0.015, 2.0, _paint_mat, spec[2]):
			mi.mesh.surface_set_material(0, _paint_mat)

	# dashed lane dividers: chunked merged meshes of short quads hugging the road
	var lines: Array = [3.8, 7.4, -6.8, -10.4] if route.divided else [3.8, 7.4, -4.1, -7.7]
	var dash_len := 2.8
	var period := 9.0
	var dashes: Array = []
	for ld in lines:
		var s := 6.0
		while s + dash_len < route.L - 4.0:
			dashes.append([s + dash_len * 0.5, s, ld])
			s += period
	var dash_groups := _group_route_chunks(dashes)
	for key in _sorted_chunk_keys(dash_groups):
		var origin := _chunk_center(int(key))
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for e in dash_groups[key]:
			_emit_road_quad(st, float(e[1]), float(e[1]) + dash_len, float(e[2]) - 0.07, float(e[2]) + 0.07, 0.016, origin)
		var mi := MeshInstance3D.new()
		mi.name = "LaneDashes_%d" % int(key)
		mi.mesh = st.commit()
		mi.material_override = _paint_mat
		mi.position = origin
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


func _emit_road_quad(st: SurfaceTool, s0: float, s1: float, d0: float, d1: float, y_off: float, origin := Vector3.ZERO) -> void:
	var f00 := route.frame_at(s0, d0)
	var f01 := route.frame_at(s0, d1)
	var f10 := route.frame_at(s1, d0)
	var f11 := route.frame_at(s1, d1)
	var v00 := Vector3(f00.x, f00.y + y_off, f00.z) - origin
	var v01 := Vector3(f01.x, f01.y + y_off, f01.z) - origin
	var v10 := Vector3(f10.x, f10.y + y_off, f10.z) - origin
	var v11 := Vector3(f11.x, f11.y + y_off, f11.z) - origin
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
			for v in [o0, c0, c1, o0, c1, o1]:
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

	var building_items: Array = [] # [route_s, Transform3D, Color]
	var sign_items: Array = [] # [route_s, Transform3D, Color]

	# side streets open through the facade line: leave a gap on the side each arm leaves to
	var gaps: Array = [[], []]
	if route.minar > 0.0:
		# Iqbal Park: open ground around the Minar landmark on the left
		gaps[0].append([route.minar - 95.0, route.minar + 95.0])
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
				var b := _rng.randf_range(0.45, 1.05)
				var tp := _rng.randf()
				building_items.append([s_mid, Transform3D(basis, Vector3(fr.x, 0.2 + h * 0.5, fr.z)),
					Color(b * (0.86 if tp > 0.5 else 1.0), b * (0.96 if tp < 0.3 else 1.0), b * (1.12 if tp > 0.4 else 1.0), 1.0)])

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
					sign_items.append([ss, Transform3D(Basis(x_axis * sw, Vector3.UP * sh, z_axis), origin), col])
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
		var arm_s: float = float(arm.s)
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
				var br := _rng.randf_range(0.5, 1.0)
				building_items.append([arm_s, Transform3D(ab * Basis.from_scale(Vector3(bdep, bh, blen)), Vector3(arm.x + atx * mt + anx * lat, abase + bh * 0.5, arm.z + atz * mt + anz * lat)),
					Color(br * 0.92, br * 0.98, br * 1.06, 1.0)])
			bt += blen + _rng.randf_range(1.0, 2.5)
		# closing building across the far end of the side street
		var ch := _rng.randf_range(11.0, 22.0)
		var cdep := _rng.randf_range(8.0, 12.0)
		var endt: float = alt + cdep * 0.5 - 1.0
		building_items.append([arm_s, Transform3D(ab * Basis.from_scale(Vector3(aw + 14.0, ch, cdep)), Vector3(arm.x + atx * endt, abase + ch * 0.5, arm.z + atz * endt)),
			Color(0.85, 0.9, 1.0, 1.0)])

	var bmesh := BoxMesh.new()
	bmesh.size = Vector3(1.0, 1.0, 1.0)
	bmesh.material = facade_mat
	_chunked_multimesh(bmesh, building_items, "Buildings", true)

	var sign_shader := ShaderMaterial.new()
	sign_shader.shader = load("res://shaders/sign.gdshader")
	sign_shader.set_shader_parameter("boost", 3.4)
	var smesh := QuadMesh.new()
	smesh.size = Vector2(1.0, 1.0)
	smesh.material = sign_shader
	_chunked_multimesh(smesh, sign_items, "NeonSigns", true, 0.0, false)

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
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
		am.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
	w_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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



# ============================================================ street furniture & landmarks (web 10_world.js)

func _build_furniture() -> void:
	_build_zebra_and_finish()
	_build_traffic_lights()
	_build_bus_shelters()
	_build_gate()
	_build_flyovers()
	_build_billboards()
	_build_bazaar_bulbs()
	_build_minar()
	_build_road_signs()
	_build_fruit_carts()
	_build_trees()


func _flat_quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3) -> void:
	for v in [p0, p1, p2, p0, p2, p3]:
		st.set_normal(Vector3.UP)
		st.add_vertex(v)


func _build_zebra_and_finish() -> void:
	var rh := route.road_half
	var rt := route.right
	var med := route.med
	# zebra crossings: worn white stripes across both carriageways
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	for s0 in route.zebra:
		var s := float(s0)
		if s < 4.0 or s > route.L - 4.0 or route.height_at(s) < -0.2:
			continue
		var base_y := route.height_at(s) + 0.024
		var d := -rt + 0.8
		while d < rh - 0.8:
			if route.divided and d < 0.3 and d > -med - 0.8:
				d += 0.96
				continue
			var p0 := route.frame_at(s - 1.9, d)
			var p1 := route.frame_at(s - 1.9, d + 0.5)
			var p2 := route.frame_at(s + 1.9, d + 0.5)
			var p3 := route.frame_at(s + 1.9, d)
			_flat_quad(st, Vector3(p0.x, base_y, p0.z), Vector3(p1.x, base_y, p1.z), Vector3(p2.x, base_y, p2.z), Vector3(p3.x, base_y, p3.z))
			any = true
			d += 0.96
	if any:
		var mi := MeshInstance3D.new()
		mi.name = "ZebraCrossings"
		mi.mesh = st.commit()
		var zm := StandardMaterial3D.new()
		zm.albedo_color = Color(0.89, 0.89, 0.85, 0.78)
		zm.roughness = 0.28 # wet stripes
		zm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		zm.cull_mode = BaseMaterial3D.CULL_DISABLED
		mi.material_override = zm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)

	# checkered finish line under the FINISH gantry (race carriageway, 3 m deep)
	var fs := route.finish_s
	if fs > 2.0 and fs < route.L - 2.0:
		var y := route.height_at(fs) + 0.026
		var d_lo := 0.0 if route.divided else -rh
		var cols := 14
		var cw := (rh - d_lo) / float(cols)
		var dark := SurfaceTool.new()
		var light := SurfaceTool.new()
		dark.begin(Mesh.PRIMITIVE_TRIANGLES)
		light.begin(Mesh.PRIMITIVE_TRIANGLES)
		for row in 2:
			var sa := fs - 1.5 + float(row) * 1.5
			var sb := sa + 1.5
			for col in cols:
				var da := d_lo + float(col) * cw
				var db := da + cw
				var p0 := route.frame_at(sa, da)
				var p1 := route.frame_at(sa, db)
				var p2 := route.frame_at(sb, db)
				var p3 := route.frame_at(sb, da)
				var target := light if (row + col) % 2 == 0 else dark
				_flat_quad(target, Vector3(p0.x, y, p0.z), Vector3(p1.x, y, p1.z), Vector3(p2.x, y, p2.z), Vector3(p3.x, y, p3.z))
		for pair in [[light, Color(0.86, 0.86, 0.83)], [dark, Color(0.035, 0.035, 0.04)]]:
			var mi2 := MeshInstance3D.new()
			mi2.name = "FinishCheckerLight" if pair[1].r > 0.5 else "FinishCheckerDark"
			mi2.mesh = (pair[0] as SurfaceTool).commit()
			var m2 := StandardMaterial3D.new()
			m2.albedo_color = pair[1]
			m2.roughness = 0.28
			mi2.material_override = m2
			mi2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi2)


func _build_traffic_lights() -> void:
	# mast-arm signals over the race lanes at the junctions listed in MAP.lights (alternating red / green)
	var rh := route.road_half
	var red_mat := StandardMaterial3D.new()
	red_mat.albedo_color = Color(0.1, 0.02, 0.02)
	red_mat.emission_enabled = true
	red_mat.emission = Color(1.0, 0.16, 0.1)
	red_mat.emission_energy_multiplier = 6.0
	var green_mat := StandardMaterial3D.new()
	green_mat.albedo_color = Color(0.02, 0.1, 0.04)
	green_mat.emission_enabled = true
	green_mat.emission = Color(0.2, 1.0, 0.45)
	green_mat.emission_energy_multiplier = 6.0
	var idx := 0
	for s0 in route.lights:
		var s := float(s0)
		if s < 6.0 or s > route.L - 6.0 or route.height_at(s) < -0.2:
			continue
		var pole_d: float = -route.med * 0.5 if route.divided else -(rh + 1.15)
		var y0 := route.height_at(s)
		var root := Node3D.new()
		root.name = "TrafficLight%d" % idx
		add_child(root)
		var fr := route.frame_at(s, pole_d)
		var basis := Basis(Vector3.UP, fr.a)
		# pole
		var pole := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.3, 7.2, 0.3)
		pm.material = _concrete_mat
		pole.mesh = pm
		pole.transform = Transform3D(basis, Vector3(fr.x, y0 + 3.6, fr.z))
		root.add_child(pole)
		# mast arm reaching over the lanes
		var arm := MeshInstance3D.new()
		var am := BoxMesh.new()
		am.size = Vector3(6.8, 0.2, 0.22)
		am.material = _dark_metal
		arm.mesh = am
		var fa := route.frame_at(s, pole_d + 3.4)
		arm.transform = Transform3D(basis, Vector3(fa.x, y0 + 6.95, fa.z))
		root.add_child(arm)
		# head housing + lit lens
		var fh := route.frame_at(s, pole_d + 5.6)
		var head := MeshInstance3D.new()
		var hm := BoxMesh.new()
		hm.size = Vector3(0.46, 1.3, 0.34)
		hm.material = _dark_metal
		head.mesh = hm
		head.transform = Transform3D(basis, Vector3(fh.x, y0 + 6.15, fh.z))
		root.add_child(head)
		var lens := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.3, 0.86, 0.06)
		lm.material = red_mat if idx % 2 == 0 else green_mat
		lens.mesh = lm
		var tdir := Vector3(sin(fr.a), 0.0, cos(fr.a))
		lens.transform = Transform3D(basis, Vector3(fh.x, y0 + 6.12, fh.z) - tdir * 0.2)
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(lens)
		idx += 1


func _text_label(text: String, font_size: int, pixel_size: float, color: Color, outline: Color, outline_size: int, pos: Vector3, basis: Basis) -> Label3D:
	var lbl := Label3D.new()
	lbl.text = text
	lbl.font_size = font_size
	lbl.pixel_size = pixel_size
	lbl.modulate = color
	lbl.outline_modulate = outline
	lbl.outline_size = outline_size
	lbl.shaded = false
	lbl.double_sided = false
	lbl.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	lbl.transform = Transform3D(basis, pos)
	add_child(lbl)
	return lbl


func _build_bus_shelters() -> void:
	# "HALTE" shelters on the left pavement: posts, roof, glass back, bench, strip light, sign with text
	var rh := route.road_half
	var sb := rh + 0.9
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.62, 0.77, 0.84, 0.3)
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.roughness = 0.2
	glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var sign_bg := StandardMaterial3D.new()
	sign_bg.albedo_color = Color(0.07, 0.24, 0.48)
	sign_bg.roughness = 0.6
	var sign_stripe := StandardMaterial3D.new()
	sign_stripe.albedo_color = Color(1.0, 0.847, 0.227)
	sign_stripe.emission_enabled = true
	sign_stripe.emission = Color(1.0, 0.847, 0.227)
	sign_stripe.emission_energy_multiplier = 1.4
	var strip_mat := StandardMaterial3D.new()
	strip_mat.albedo_color = Color(0.1, 0.08, 0.06)
	strip_mat.emission_enabled = true
	strip_mat.emission = Color(1.0, 0.9, 0.74)
	strip_mat.emission_energy_multiplier = 4.0
	for s0 in route.halts:
		var s := float(s0)
		if s < 8.0 or s > route.L - 8.0 or route.height_at(s) < -0.2 or route.height_at(s) > 0.15:
			continue
		var y0 := route.height_at(s)
		var root := Node3D.new()
		root.name = "BusShelter_%d" % int(s)
		add_child(root)
		for off in [[0.05, -2.9], [0.05, 2.9], [1.85, -2.9], [1.85, 2.9]]:
			var fr := route.frame_at(s + float(off[1]), sb + float(off[0]))
			var post := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(0.16, 3.2, 0.16)
			pm.material = _concrete_mat
			post.mesh = pm
			post.transform = Transform3D(Basis(Vector3.UP, fr.a), Vector3(fr.x, y0 + 0.2 + 1.6, fr.z))
			root.add_child(post)
		var frc := route.frame_at(s, sb + 0.95)
		var basis := Basis(Vector3.UP, frc.a)
		# roof
		var roof := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(2.7, 0.14, 6.7)
		rm.material = _concrete_mat
		roof.mesh = rm
		roof.transform = Transform3D(basis, Vector3(frc.x, y0 + 0.2 + 3.24, frc.z))
		root.add_child(roof)
		# glass back
		var fg := route.frame_at(s, sb + 1.9)
		var glass := MeshInstance3D.new()
		var gm := BoxMesh.new()
		gm.size = Vector3(0.05, 2.7, 5.7)
		gm.material = glass_mat
		glass.mesh = gm
		glass.transform = Transform3D(basis, Vector3(fg.x, y0 + 0.2 + 1.64, fg.z))
		glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(glass)
		# bench
		var fb := route.frame_at(s, sb + 1.5)
		var bench := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.55, 0.1, 3.6)
		bm.material = _dark_metal
		bench.mesh = bm
		bench.transform = Transform3D(basis, Vector3(fb.x, y0 + 0.2 + 0.6, fb.z))
		root.add_child(bench)
		# warm strip light under the roof
		var fl := route.frame_at(s, sb + 0.95)
		var strip := MeshInstance3D.new()
		var sm := BoxMesh.new()
		sm.size = Vector3(0.25, 0.05, 4.6)
		sm.material = strip_mat
		strip.mesh = sm
		strip.transform = Transform3D(basis, Vector3(fl.x, y0 + 0.2 + 3.15, fl.z))
		strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(strip)
		_extra_pools.append([Vector3(frc.x, y0 + 0.2 + 0.24, frc.z), Basis(Vector3.UP, frc.a) * Basis.from_scale(Vector3(5.5, 1.0, 8.5)), Color(0.4, 0.34, 0.26, 0.9)])
		# sign board at the road end of the shelter (faces approaching traffic)
		var fsn := route.frame_at(s - 3.345, sb + 0.95)
		var T := Vector3(sin(fsn.a), 0.0, cos(fsn.a))
		var N := Vector3(cos(fsn.a), 0.0, -sin(fsn.a))
		var lbasis := Basis(-N, Vector3.UP, -T)
		var board := MeshInstance3D.new()
		var bdm := BoxMesh.new()
		bdm.size = Vector3(2.5, 0.86, 0.1)
		bdm.material = sign_bg
		board.mesh = bdm
		board.transform = Transform3D(basis, Vector3(fsn.x, y0 + 0.2 + 3.64, fsn.z))
		root.add_child(board)
		var stripe := MeshInstance3D.new()
		var stm := BoxMesh.new()
		stm.size = Vector3(2.42, 0.07, 0.12)
		stm.material = sign_stripe
		stripe.mesh = stm
		stripe.transform = Transform3D(basis, Vector3(fsn.x, y0 + 0.2 + 3.64 - 0.36, fsn.z))
		stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(stripe)
		_text_label("BUS STOP · LAHORE", 64, 0.0062, Color(1, 1, 1), Color(0.05, 0.1, 0.2), 10, Vector3(fsn.x, y0 + 0.2 + 3.7, fsn.z) - T * 0.08, lbasis)
		_text_label("LAHORE METRO · CITY LINE", 28, 0.0062, Color(0.8, 0.88, 1.0), Color(0.05, 0.1, 0.2), 6, Vector3(fsn.x, y0 + 0.2 + 3.43, fsn.z) - T * 0.08, lbasis)


func _build_gate() -> void:
	# housing-society entrance: gantry banner between two heavy stone pillars (MAP.gate)
	if not (route.gate is Dictionary):
		return
	var g: Dictionary = route.gate
	var s := float(g.get("s", -1.0))
	if s < 8.0 or s > route.L - 8.0:
		return
	var main_txt := String(g.get("main", ""))
	var sub_txt := String(g.get("sub", ""))
	var y0 := route.height_at(s)
	var fr := route.frame_at(s, 0.0)
	var basis := Basis(Vector3.UP, fr.a)
	var T := Vector3(sin(fr.a), 0.0, cos(fr.a))
	var N := Vector3(cos(fr.a), 0.0, -sin(fr.a))
	var accent := Color(0.54, 1.0, 0.78)
	# pillars (left kerb + right kerb edge of the whole road)
	var rh := route.road_half
	var rt := route.right
	var pillars := [rh + 2.4, -(rt + 2.4)]
	for pd in pillars:
		var fp := route.frame_at(s, pd)
		for part in [[2.2, 9.2, 2.2, 4.6], [2.8, 0.4, 2.8, 9.4]]:
			var pi := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(part[0], part[1], part[2])
			pm.material = _concrete_mat
			pi.mesh = pm
			pi.transform = Transform3D(basis, Vector3(fp.x, y0 + float(part[3]), fp.z))
			add_child(pi)
		var light := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.7, 0.5, 0.7)
		lm.material = _dark_metal
		light.mesh = lm
		light.transform = Transform3D(basis, Vector3(fp.x, y0 + 9.8, fp.z))
		add_child(light)
	# banner panel across the whole road
	var width := rh + rt + 2.0
	var panel := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(width, 1.45, 0.16)
	bm.material = _dark_metal
	panel.mesh = bm
	panel.transform = Transform3D(basis, Vector3(fr.x, y0 + 6.9, fr.z))
	add_child(panel)
	var lbasis := Basis(-N, Vector3.UP, -T)
	_text_label(main_txt, 112, 0.0086, accent, Color(0.03, 0.07, 0.06), 18, Vector3(fr.x, y0 + 7.12, fr.z) - T * 0.1, lbasis)
	_text_label(sub_txt, 52, 0.0066, Color(0.86, 0.95, 0.92), Color(0.03, 0.07, 0.06), 10, Vector3(fr.x, y0 + 6.44, fr.z) - T * 0.1, lbasis)


func _build_flyovers() -> void:
	# decorative overhead flyovers high above the road (MAP.flyovers, Old City)
	var span := 2.0 * (route.road_half + route.sidewalk + 22.0)
	for fs0 in route.flyovers:
		var s := float(fs0)
		if s < 20.0 or s > route.L - 20.0:
			continue
		var y0 := route.height_at(s)
		var fr := route.frame_at(s, 0.0)
		var basis := Basis(Vector3.UP, fr.a)
		# deck slab
		var deck := MeshInstance3D.new()
		var dm := BoxMesh.new()
		dm.size = Vector3(span, 1.5, 9.0)
		dm.material = _concrete_mat
		deck.mesh = dm
		deck.transform = Transform3D(basis, Vector3(fr.x, y0 + 8.6, fr.z))
		add_child(deck)
		# parapets on both edges
		for lz in [-4.3, 4.3]:
			var fp := route.frame_at(s + float(lz), 0.0)
			var par := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(span, 0.9, 0.35)
			pm.material = _concrete_mat
			par.mesh = pm
			par.transform = Transform3D(basis, Vector3(fp.x, y0 + 9.8, fp.z))
			add_child(par)
		# pillars on the pavements
		for lx in [-(route.road_half + 2.3), route.road_half + 2.3]:
			var pp := route.frame_at(s, lx)
			var pil := MeshInstance3D.new()
			var pmm := BoxMesh.new()
			pmm.size = Vector3(1.7, 7.9, 1.7)
			pmm.material = _concrete_mat
			pil.mesh = pmm
			pil.transform = Transform3D(basis, Vector3(pp.x, y0 + 3.95, pp.z))
			add_child(pil)
			var cap := MeshInstance3D.new()
			var cm := BoxMesh.new()
			cm.size = Vector3(2.6, 0.5, 2.6)
			cm.material = _concrete_mat
			cap.mesh = cm
			cap.transform = Transform3D(basis, Vector3(pp.x, y0 + 7.95, pp.z))
			add_child(cap)


const BILLBOARDS := [
	{"t1": "DOODH PATTI", "t2": "CHAI · 2 CUPS FOR 50", "bg2": Color(0.23, 0.1, 0.29), "accent": Color("ffb03a"), "fg2": Color("ffe9b0")},
	{"t1": "FASTEST 5G", "t2": "STREAM WITHOUT BUFFERING", "bg2": Color(0.07, 0.16, 0.43), "accent": Color("37d6ff"), "fg2": Color("bfe0ff")},
	{"t1": "MEGA SALE 50%", "t2": "ANARKALI BAZAAR · THIS WEEK", "bg2": Color(0.43, 0.07, 0.19), "accent": Color("ffd83a"), "fg2": Color("fff3c4")},
	{"t1": "LAHORE NIGHTS", "t2": "FOOD STREET · EVERY FRIDAY", "bg2": Color(0.05, 0.29, 0.24), "accent": Color("35f0b0"), "fg2": Color("c9f2e2")},
	{"t1": "NIGHT RUN 2026", "t2": "REGISTER AT IQBAL PARK", "bg2": Color(0.23, 0.12, 0.55), "accent": Color("ff4fb0"), "fg2": Color("ffd0ec")},
	{"t1": "STREAMING NOW", "t2": "NEW SERIES EVERY FRIDAY", "bg2": Color(0.11, 0.14, 0.25), "accent": Color("9f8bff"), "fg2": Color("cfd6ff")},
	{"t1": "TOUR LAHORE FORT", "t2": "GUIDED WALKS EVERY HOUR", "bg2": Color(0.06, 0.31, 0.43), "accent": Color("ffc23a"), "fg2": Color("c9ecff")},
	{"t1": "HOTEL SHAHI", "t2": "ROOMS FROM 5,500 / NIGHT", "bg2": Color(0.35, 0.23, 0.09), "accent": Color("f0c060"), "fg2": Color("fff0cc")},
]


func _build_billboards() -> void:
	# roadside billboards every ~330 m (250 m undivided) on alternating sides (web BILLBOARDS loop)
	var rh := route.road_half
	var rt := route.right
	var defs: Array = []
	for d in BILLBOARDS:
		defs.append(d.duplicate())
	for k in route.ads:
		var idx := int(String(k))
		if idx >= 0 and idx < defs.size() and route.ads[k] is Array and (route.ads[k] as Array).size() >= 2:
			defs[idx]["t1"] = String(route.ads[k][0])
			defs[idx]["t2"] = String(route.ads[k][1])
	var halts: Array = route.halts
	var s := 150.0
	var bb_idx := 0
	while s < route.L - 120.0:
		var side := -1 if (bb_idx % 2 == 0) else 1
		var ss := s + float(bb_idx % 3) * 24.0
		if route.gate is Dictionary and absf(float(route.gate.get("s", -9999.0)) - ss) < 24.0:
			ss += 48.0
		for cp in route.checkpoints:
			if absf(float(cp) - ss) < 24.0:
				ss += 48.0
				break
		if route.divided:
			var tries := 0
			while tries < 30 and (route.height_at(ss) < -0.1 or route.height_at(ss) > 0.1):
				ss += 6.0
				tries += 1
			for sg in route.signs:
				if absf(float(sg.get("s", 0.0)) - ss) < 14.0:
					ss += 6.0
			for h in halts:
				if absf(float(h) - ss) < 14.0:
					ss += 6.0
		var d_edge: float = (rh + 1.9) if side > 0 else -(rt + 1.9)
		var fr := route.frame_at(ss, d_edge)
		var y0 := route.height_at(ss)
		if absf(route.height_at(ss)) > 0.15:
			s += 330.0 if route.divided else 250.0
			bb_idx += 1
			continue
		var basis := Basis(Vector3.UP, fr.a)
		var T := Vector3(sin(fr.a), 0.0, cos(fr.a))
		var N := Vector3(cos(fr.a), 0.0, -sin(fr.a))
		var root := Node3D.new()
		root.name = "Billboard%d" % bb_idx
		add_child(root)
		# three concrete poles
		for lz in [-2.4, 0.0, 2.4]:
			var fp := route.frame_at(ss + lz, d_edge)
			var pole := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(0.34, 8.8, 0.34)
			pm.material = _concrete_mat
			pole.mesh = pm
			pole.transform = Transform3D(basis, Vector3(fp.x, y0 + 4.4, fp.z))
			root.add_child(pole)
		var def: Dictionary = defs[bb_idx % defs.size()]
		var accent: Color = def.accent
		var bg2: Color = def.bg2
		# backing + lit face
		var back := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(6.8, 2.65, 0.2)
		bm.material = _dark_metal
		back.mesh = bm
		back.transform = Transform3D(basis, Vector3(fr.x, y0 + 9.6, fr.z))
		root.add_child(back)
		var face_mat := StandardMaterial3D.new()
		face_mat.albedo_color = bg2
		face_mat.emission_enabled = true
		face_mat.emission = bg2
		face_mat.emission_energy_multiplier = 0.9
		face_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		var face := MeshInstance3D.new()
		var fm := BoxMesh.new()
		fm.size = Vector3(6.6, 2.45, 0.06)
		fm.material = face_mat
		face.mesh = fm
		face.transform = Transform3D(basis, Vector3(fr.x, y0 + 9.6, fr.z) - T * 0.12)
		root.add_child(face)
		var stripe_mat := StandardMaterial3D.new()
		stripe_mat.albedo_color = accent
		stripe_mat.emission_enabled = true
		stripe_mat.emission = accent
		stripe_mat.emission_energy_multiplier = 2.2
		stripe_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		for sy in [-1.12, 1.12]:
			var stripe := MeshInstance3D.new()
			var sm := BoxMesh.new()
			sm.size = Vector3(6.6, 0.11, 0.05)
			sm.material = stripe_mat
			stripe.mesh = sm
			stripe.transform = Transform3D(basis, Vector3(fr.x, y0 + 9.6 + sy, fr.z) - T * 0.16)
			stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(stripe)
		# text
		var lbasis := Basis(-N, Vector3.UP, -T)
		var tsize := 92
		var tpx := 0.0060
		while tpx * tsize * 0.62 * float(String(def.t1).length()) > 5.9:
			tsize -= 6
		_text_label(String(def.t1), tsize, tpx, accent, bg2.darkened(0.55), 14, Vector3(fr.x, y0 + 9.82, fr.z) - T * 0.19, lbasis)
		_text_label(String(def.t2), 46, 0.0052, def.fg2, bg2.darkened(0.55), 8, Vector3(fr.x, y0 + 9.16, fr.z) - T * 0.19, lbasis)
		# coloured spill onto the road in front of the billboard
		var fp2 := route.frame_at(ss + 7.0, (rh - 4.4) if side > 0 else -(rt - 4.4))
		_extra_pools.append([Vector3(fp2.x, y0 + 0.035, fp2.z), Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(6.0, 1.0, 13.0)), Color(accent.r * 0.24, accent.g * 0.24, accent.b * 0.24, 0.8)])
		s += 330.0 if route.divided else 250.0
		bb_idx += 1


func _build_bazaar_bulbs() -> void:
	# zig-zag strings of coloured bulbs across the street in the bazaar stretches (MAP.bulbs)
	if route.bulbs.is_empty():
		return
	const COL := [Color(1.0, 0.77, 0.42), Color(1.0, 0.35, 0.54), Color(0.35, 0.85, 1.0), Color(1.0, 0.77, 0.42), Color(0.62, 1.0, 0.48)]
	const NN := 26
	var D := route.sidewalk + 0.6
	var xf: Array[Transform3D] = []
	var cols: Array[Color] = []
	var wire_pts := PackedVector3Array()
	for s0 in route.bulbs:
		for k in 5:
			var flip := -1.0 if k % 2 == 1 else 1.0
			var d1: float = -(route.right + D) * (-flip) if (-flip) > 0.0 else -(route.right + D)
			# edgeD(side, out): side>0 -> ROAD_HALF + out ; side<0 -> -(RIGHT + out)
			var side_a := -flip
			var side_b := flip
			var fr_a := route.frame_at(float(s0) + float(k) * 9.0, (route.road_half + D) if side_a > 0.0 else -(route.right + D))
			var fr_b := route.frame_at(float(s0) + float(k + 1) * 9.0, (route.road_half + D) if side_b > 0.0 else -(route.right + D))
			var base_y: float = (float(fr_a.y) + float(fr_b.y)) * 0.5
			var prev := Vector3.ZERO
			for i in NN + 1:
				var t := float(i) / float(NN)
				var q := Vector3(lerpf(fr_a.x, fr_b.x, t), base_y + 9.3 - 1.5 * sin(PI * t), lerpf(fr_a.z, fr_b.z, t))
				if i > 0:
					wire_pts.append(prev)
					wire_pts.append(q)
				prev = q
				xf.append(Transform3D(Basis(Vector3.UP, 0.6), Vector3(q.x, q.y - 0.12, q.z)))
				cols.append(COL[(i + k) % COL.size()])
	if xf.is_empty():
		return
	var bm := BoxMesh.new()
	bm.size = Vector3(0.16, 0.21, 0.16)
	var bulb_mat := StandardMaterial3D.new()
	bulb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bulb_mat.vertex_color_use_as_albedo = true
	bm.material = bulb_mat
	var mmi := _multimesh(bm, xf.size(), true)
	mmi.name = "BazaarBulbs"
	for i in xf.size():
		mmi.multimesh.set_instance_transform(i, xf[i])
		var c: Color = cols[i]
		mmi.multimesh.set_instance_color(i, Color(c.r * 2.6, c.g * 2.6, c.b * 2.6, 1.0))
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# wires
	var am := ArrayMesh.new()
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = wire_pts
	am.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var wm := StandardMaterial3D.new()
	wm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	wm.albedo_color = Color(0.055, 0.06, 0.07)
	var wmi := MeshInstance3D.new()
	wmi.name = "BazaarWires"
	wmi.mesh = am
	wmi.material_override = wm
	wmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(wmi)


func _build_minar() -> void:
	# Minar-e-Pakistan–style landmark in Iqbal Park (Old City): floodlit tapering tower + golden crescent
	if route.minar <= 0.0:
		return
	var fr := route.frame_at(route.minar, 66.0)
	var grp := Node3D.new()
	grp.name = "Minar"
	grp.position = Vector3(fr.x, 0.0, fr.z)
	grp.rotation.y = fr.a
	grp.scale = Vector3(1.95, 1.95, 1.95)
	add_child(grp)
	var sand := StandardMaterial3D.new()
	sand.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sand.albedo_color = Color(0.58, 0.51, 0.42)
	var sand_dark := StandardMaterial3D.new()
	sand_dark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sand_dark.albedo_color = Color(0.4, 0.34, 0.27)
	var gold := StandardMaterial3D.new()
	gold.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gold.albedo_color = Color(1.0, 0.72, 0.25)
	var parts := [
		[19.0, 21.0, 2.2, 8, sand, 1.1],       # plinth
		[12.5, 14.0, 2.6, 8, sand, 3.5],       # terrace
		[7.5, 9.2, 6.5, 20, sand, 8.05],       # flared base
		[3.9, 6.4, 27.0, 20, sand, 24.8],      # tapering shaft
		[5.0, 4.6, 1.1, 24, sand_dark, 39.0],  # balcony
		[3.3, 3.7, 9.0, 20, sand, 44.0],       # upper shaft
	]
	for pt in parts:
		var cyl := CylinderMesh.new()
		cyl.top_radius = float(pt[0])
		cyl.bottom_radius = float(pt[1])
		cyl.height = float(pt[2])
		cyl.radial_segments = int(pt[3])
		cyl.rings = 1
		cyl.material = pt[4]
		var mi := MeshInstance3D.new()
		mi.mesh = cyl
		mi.position = Vector3(0.0, float(pt[5]), 0.0)
		grp.add_child(mi)
	# dome
	var dome := SphereMesh.new()
	dome.radius = 3.3
	dome.height = 4.75
	dome.radial_segments = 18
	dome.rings = 10
	dome.material = sand_dark
	var dmi := MeshInstance3D.new()
	dmi.mesh = dome
	dmi.position = Vector3(0.0, 49.2, 0.0)
	grp.add_child(dmi)
	# finial cone
	var cone := CylinderMesh.new()
	cone.top_radius = 0.05
	cone.bottom_radius = 0.6
	cone.height = 3.4
	cone.radial_segments = 10
	cone.material = gold
	var cmi := MeshInstance3D.new()
	cmi.mesh = cone
	cmi.position = Vector3(0.0, 52.6, 0.0)
	grp.add_child(cmi)
	# golden crescent (torus arc] + aura
	var torus := TorusMesh.new()
	torus.inner_radius = 1.03
	torus.outer_radius = 1.47
	torus.rings = 22
	torus.ring_segments = 8
	torus.material = gold
	var tmi := MeshInstance3D.new()
	tmi.mesh = torus
	tmi.position = Vector3(0.0, 54.6, 0.0)
	tmi.rotation.z = -0.62
	grp.add_child(tmi)
	var aura_mat := StandardMaterial3D.new()
	aura_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	aura_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	aura_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	aura_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	aura_mat.albedo_texture = JRUtil.make_radial_tex(64, 2.2)
	aura_mat.albedo_color = Color(0.55, 0.36, 0.13)
	aura_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var aura := MeshInstance3D.new()
	var aq := QuadMesh.new()
	aq.size = Vector2(6.5, 6.5)
	aq.material = aura_mat
	aura.mesh = aq
	aura.position = Vector3(0.0, 54.9, -0.3)
	aura.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grp.add_child(aura)
	# warm floodlight glow around the base
	var ol := OmniLight3D.new()
	ol.light_color = Color(1.0, 0.68, 0.36)
	ol.light_energy = 3.0
	ol.omni_range = 85.0
	ol.omni_attenuation = 1.2
	ol.shadow_enabled = false
	ol.position = Vector3(fr.x, 28.0, fr.z)
	add_child(ol)
	_extra_pools.append([Vector3(fr.x, 0.04, fr.z), Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(74.0, 1.0, 74.0)), Color(0.5, 0.34, 0.16, 0.55)])


func _build_trees() -> void:
	# street trees along the pavements (instanced trunk + low-poly canopy), clear of arms / crossings / halts
	var trunk_items: Array = [] # [route_s, Transform3D]
	var canopy_items: Array = [] # [route_s, Transform3D]
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261
	var rh := route.road_half
	var rt := route.right
	for side in [1.0, -1.0]:
		var s := 22.0 + rng.randf_range(0.0, 10.0)
		while s < route.L - 16.0:
			if rng.randf() < 0.2:
				s += rng.randf_range(8.0, 16.0)
				continue
			var ok := absf(route.height_at(s)) < 0.06
			if ok:
				for arm in _arm_spots:
					if int(arm.side) == int(side) and absf(float(arm.s) - s) < float(arm.w) * 0.5 + 6.0:
						ok = false
						break
			if ok and side > 0.0:
				for h in route.halts:
					if absf(float(h) - s) < 6.0:
						ok = false
						break
			if ok:
				for z in route.zebra:
					if absf(float(z) - s) < 4.0:
						ok = false
						break
			if ok:
				for cs in _cart_spots:
					if int(cs[1]) == int(side) and absf(float(cs[0]) - s) < 4.0:
						ok = false
						break
			if ok:
				for rs in _road_sign_spots:
					if (int(rs[1]) == 0 or int(rs[1]) == int(side)) and absf(float(rs[0]) - s) < 4.0:
						ok = false
						break
			if ok:
				var d: float = (rh + 2.4) * side if side > 0.0 else -(rt + 2.4)
				var fr := route.frame_at(s, d)
				var y0 := route.height_at(s) + 0.2
				var sc := rng.randf_range(0.8, 1.25)
				var yaw := rng.randf_range(0.0, TAU)
				trunk_items.append([s, Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(sc, sc, sc)), Vector3(fr.x, y0 + 1.6 * sc, fr.z))])
				canopy_items.append([s, Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(1.35 * sc, 1.15 * sc, 1.35 * sc)), Vector3(fr.x, y0 + (3.2 + 1.3) * sc, fr.z))])
			s += rng.randf_range(16.0, 34.0)
	if trunk_items.is_empty():
		return
	var tm := CylinderMesh.new()
	tm.top_radius = 0.12
	tm.bottom_radius = 0.17
	tm.height = 3.2
	tm.radial_segments = 6
	tm.rings = 1
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.09, 0.065, 0.045)
	trunk_mat.roughness = 0.95
	tm.material = trunk_mat
	_chunked_multimesh(tm, trunk_items, "TreeTrunks", false, PROP_VIS_RANGE)
	var sm := SphereMesh.new()
	sm.radius = 1.55
	sm.height = 2.6
	sm.radial_segments = 7
	sm.rings = 4
	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = Color(0.045, 0.11, 0.065)
	leaf_mat.roughness = 0.95
	sm.material = leaf_mat
	_chunked_multimesh(sm, canopy_items, "TreeCanopies", false, PROP_VIS_RANGE)



# ============================================================ green direction signs, fruit carts, volumetric lamp shafts (web 10_world.js)

func _build_lamp_shafts() -> void:
	# soft additive light cones under the street lamp heads near the player (pool of 10, follow the lamp pool)
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 tint = vec3(1.0, 0.72, 0.42);
uniform float strength = 0.3;
varying float h;
void vertex() {
	h = clamp(VERTEX.y / 7.9 + 0.5, 0.0, 1.0);
}
void fragment() {
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = ndv * ndv;
	float fall = pow(h, 1.6) * smoothstep(0.0, 0.04, h);
	float near_fade = smoothstep(2.0, 9.0, length(VERTEX));
	ALBEDO = tint;
	ALPHA = strength * edge * fall * near_fade;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var cone := CylinderMesh.new()
	cone.top_radius = 0.22
	cone.bottom_radius = 2.7
	cone.height = 7.9
	cone.radial_segments = 18
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	cone.material = mat
	for i in 10:
		var mi := MeshInstance3D.new()
		mi.name = "LampShaft%d" % i
		mi.mesh = cone
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		mi.extra_cull_margin = 200.0
		add_child(mi)
		_lamp_shafts.append(mi)


func _build_road_signs() -> void:
	# green direction signs over the road: MAP.signs + turn-ahead signs derived from MAP.turns
	if route.signs.is_empty() and route.turns.is_empty():
		return
	var rh := route.road_half
	var side_x: float = -route.med * 0.5 if route.divided else -(rh + 1.2)
	var defs: Array = []
	for sd in route.signs:
		if sd is Dictionary:
			defs.append({"s": float(sd.get("s", 0.0)), "l1": String(sd.get("l1", "")), "l2": String(sd.get("l2", "")), "turn": "S" if route.divided else ""})
	var turns: Array = route.turns
	for ti in turns.size():
		var t: Array = turns[ti]
		if t.size() < 4:
			continue
		var s_t := float(t[0]) - 95.0
		var prev_end := 0.0
		if ti > 0 and (turns[ti - 1] as Array).size() > 1:
			prev_end = float((turns[ti - 1] as Array)[1])
		if s_t <= 200.0 or s_t <= prev_end:
			continue
		var code := String(t[2])
		var nm := String(t[3])
		var l1 := nm
		var l2 := "TURN LEFT"
		if code == "U":
			l1 = "U-TURN"
			l2 = "JOHAR TOWN"
		elif code == "O":
			l1 = "ROUNDABOUT"
			l2 = nm
		defs.append({"s": s_t, "l1": l1, "l2": l2, "turn": code})
	var green := StandardMaterial3D.new()
	green.albedo_color = Color(0.03, 0.3, 0.14)
	green.emission_enabled = true
	green.emission = Color(0.03, 0.34, 0.15)
	green.emission_energy_multiplier = 0.85
	green.roughness = 0.55
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.92, 0.94, 0.92)
	white.emission_enabled = true
	white.emission = Color(0.9, 0.93, 0.9)
	white.emission_energy_multiplier = 0.7
	white.roughness = 0.5
	var idx := 0
	for d in defs:
		var s := float(d.s)
		if s < 12.0 or s > route.L - 12.0 or absf(route.height_at(s)) > 0.12:
			continue
		var y0 := route.height_at(s)
		var root := Node3D.new()
		root.name = "RoadSign%d" % idx
		add_child(root)
		var fp := route.frame_at(s, side_x)
		var basis := Basis(Vector3.UP, fp.a)
		var T := Vector3(sin(fp.a), 0.0, cos(fp.a))
		var N := Vector3(cos(fp.a), 0.0, -sin(fp.a))
		# post + arm
		var post := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.34, 9.6, 0.34)
		pm.material = _concrete_mat
		post.mesh = pm
		post.transform = Transform3D(basis, Vector3(fp.x, y0 + 4.8, fp.z))
		root.add_child(post)
		var arm := MeshInstance3D.new()
		var am := BoxMesh.new()
		am.size = Vector3(6.0, 0.22, 0.22)
		am.material = _dark_metal
		arm.mesh = am
		var fa := route.frame_at(s, side_x + 3.0)
		arm.transform = Transform3D(basis, Vector3(fa.x, y0 + 9.1, fa.z))
		root.add_child(arm)
		# panel (white rim board behind the green face) facing approaching traffic
		_road_sign_spots.append([s, 0.0 if route.divided else -1.0])
		var pc_fr := route.frame_at(s, side_x + 3.6)
		var pc := Vector3(pc_fr.x, y0 + 7.3, pc_fr.z) - T * 0.2
		var lbasis := Basis(-N, Vector3.UP, -T)
		var rim := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(5.76, 2.96, 0.06)
		rm.material = white
		rim.mesh = rm
		rim.transform = Transform3D(lbasis, pc + T * 0.05)
		root.add_child(rim)
		var face := MeshInstance3D.new()
		var fm := BoxMesh.new()
		fm.size = Vector3(5.56, 2.76, 0.08)
		fm.material = green
		face.mesh = fm
		face.transform = Transform3D(lbasis, pc)
		root.add_child(face)
		# text
		_text_label(String(d.l1), 78, 0.0058, Color(1, 1, 1), Color(0.02, 0.16, 0.07), 10, pc + lbasis.x * (-0.45) + Vector3(0.0, 0.42, 0.0) - T * 0.06, lbasis)
		_text_label(String(d.l2), 54, 0.0050, Color(1, 1, 1), Color(0.02, 0.16, 0.07), 8, pc + lbasis.x * (-0.45) + Vector3(0.0, -0.32, 0.0) - T * 0.06, lbasis)
		# arrow icon on the right (white mesh shapes, no font dependency)
		var ax := pc + lbasis.x * 1.95 - T * 0.07
		var turn := String(d.turn)
		var stem_mat := white
		if turn == "O":
			var ring := TorusMesh.new()
			ring.inner_radius = 0.24
			ring.outer_radius = 0.38
			ring.rings = 16
			ring.ring_segments = 6
			ring.material = stem_mat
			var rmi := MeshInstance3D.new()
			rmi.mesh = ring
			rmi.transform = Transform3D(lbasis, ax)
			rmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(rmi)
			var head := _sign_arrow_head(stem_mat)
			root.add_child(_arrow_part(head, lbasis, ax + lbasis.x * 0.3 + Vector3(0.0, -0.36, 0.0), -0.9))
		elif turn == "L" or turn == "U":
			var stem := BoxMesh.new()
			stem.size = Vector3(0.72, 0.16, 0.05)
			stem.material = stem_mat
			var sm := MeshInstance3D.new()
			sm.mesh = stem
			sm.transform = Transform3D(lbasis, ax + lbasis.x * 0.16)
			sm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(sm)
			var head2 := _sign_arrow_head(stem_mat)
			root.add_child(_arrow_part(head2, lbasis, ax - lbasis.x * 0.24, PI * 0.5))
		else:
			var stem2 := BoxMesh.new()
			stem2.size = Vector3(0.16, 0.78, 0.05)
			stem2.material = stem_mat
			var sm2 := MeshInstance3D.new()
			sm2.mesh = stem2
			sm2.transform = Transform3D(lbasis, ax + Vector3(0.0, -0.2, 0.0))
			sm2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(sm2)
			var head3 := _sign_arrow_head(stem_mat)
			root.add_child(_arrow_part(head3, lbasis, ax + Vector3(0.0, 0.36, 0.0), 0.0))
		idx += 1


func _sign_arrow_head(mat: Material) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = 0.34
	cm.bottom_radius = 0.34
	cm.height = 0.05
	cm.radial_segments = 3
	cm.rings = 1
	cm.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## orient a triangular prism flat on the sign panel, pointing along +Y rotated by `turn` around the panel normal
func _arrow_part(part: MeshInstance3D, lbasis: Basis, pos: Vector3, turn: float) -> MeshInstance3D:
	part.transform = Transform3D(lbasis * Basis(Vector3(0, 0, 1), turn) * Basis(Vector3(1, 0, 0), PI * 0.5), pos)
	return part


func _build_fruit_carts() -> void:
	# roadside fruit carts on the pavements (instanced body / wheels / poles / canopy / glowing bulb), clear of
	# crossings, bus stops, arms, traffic lights and the gate
	var rh := route.road_half
	var rt := route.right
	var rng := RandomNumberGenerator.new()
	rng.seed = 90125
	var body_items: Array = []
	var wheel_items: Array = []
	var pole_items: Array = []
	var canopy_items: Array = []
	var bulb_items: Array = []
	var canopy_palette: Array[Color] = [Color(0.72, 0.16, 0.12), Color(0.86, 0.72, 0.36), Color(0.14, 0.5, 0.34), Color(0.85, 0.42, 0.14), Color(0.24, 0.4, 0.72)]
	for side in [1.0, -1.0]:
		var s := 36.0 + rng.randf_range(0.0, 22.0)
		while s < route.L - 30.0:
			var ok := absf(route.height_at(s)) < 0.05 and rng.randf() > 0.22
			if ok:
				for arm in _arm_spots:
					if int(arm.side) == int(side) and absf(float(arm.s) - s) < float(arm.w) * 0.5 + 7.0:
						ok = false
						break
			if ok and side > 0.0:
				for h in route.halts:
					if absf(float(h) - s) < 7.5:
						ok = false
						break
			if ok:
				for z in route.zebra:
					if absf(float(z) - s) < 5.0:
						ok = false
						break
			if ok:
				for lt in route.lights:
					if absf(float(lt) - s) < 5.0:
						ok = false
						break
			if ok and route.gate is Dictionary and absf(float(route.gate.get("s", -9999.0)) - s) < 9.0:
				ok = false
			if ok:
				_cart_spots.append([s, side])
				var fr := route.frame_at(s, (rh + 2.85) * side if side > 0.0 else -(rt + 2.85))
				var y0 := route.height_at(s) + 0.2
				var yaw: float = fr.a - side * PI * 0.5 + rng.randf_range(-0.12, 0.12)
				var root := Transform3D(Basis(Vector3.UP, yaw), Vector3(fr.x, y0, fr.z))
				body_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.68, 0.0))])
				for wx in [-0.62, 0.62]:
					wheel_items.append([s, root * Transform3D(Basis(Vector3(1, 0, 0), PI * 0.5), Vector3(wx, 0.34, 0.0))])
				for px in [-0.7, 0.7]:
					for pz in [-0.4, 0.4]:
						pole_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(px, 1.92, pz))])
				canopy_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.84, 0.0)), canopy_palette[rng.randi() % canopy_palette.size()]])
				bulb_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.56, 0.0))])
				_extra_pools.append([Vector3(fr.x, y0 + 0.04, fr.z), Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(3.8, 1.0, 4.8)), Color(0.42, 0.27, 0.12, 0.5)])
			s += rng.randf_range(46.0, 86.0)
	if body_items.is_empty():
		return
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.26, 0.17, 0.09)
	wood.roughness = 0.9
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(1.5, 0.72, 0.9)
	body_mesh.material = wood
	_chunked_multimesh(body_mesh, body_items, "CartBodies", false, PROP_VIS_RANGE)
	var tyre := StandardMaterial3D.new()
	tyre.albedo_color = Color(0.05, 0.05, 0.055)
	tyre.roughness = 0.95
	var wheel_mesh := CylinderMesh.new()
	wheel_mesh.top_radius = 0.34
	wheel_mesh.bottom_radius = 0.34
	wheel_mesh.height = 0.08
	wheel_mesh.radial_segments = 14
	wheel_mesh.material = tyre
	_chunked_multimesh(wheel_mesh, wheel_items, "CartWheels", false, PROP_VIS_RANGE)
	var pole_mesh := BoxMesh.new()
	pole_mesh.size = Vector3(0.05, 1.75, 0.05)
	pole_mesh.material = _dark_metal
	_chunked_multimesh(pole_mesh, pole_items, "CartPoles", false, PROP_VIS_RANGE)
	var cloth := StandardMaterial3D.new()
	cloth.vertex_color_use_as_albedo = true
	cloth.roughness = 0.85
	var canopy_mesh := BoxMesh.new()
	canopy_mesh.size = Vector3(1.78, 0.09, 1.08)
	canopy_mesh.material = cloth
	_chunked_multimesh(canopy_mesh, canopy_items, "CartCanopies", true, PROP_VIS_RANGE)
	var bulb_mat := StandardMaterial3D.new()
	bulb_mat.albedo_color = Color(0.2, 0.15, 0.08)
	bulb_mat.emission_enabled = true
	bulb_mat.emission = Color(1.0, 0.78, 0.45)
	bulb_mat.emission_energy_multiplier = 5.0
	var bulb_mesh := SphereMesh.new()
	bulb_mesh.radius = 0.13
	bulb_mesh.height = 0.26
	bulb_mesh.radial_segments = 8
	bulb_mesh.rings = 4
	bulb_mesh.material = bulb_mat
	_chunked_multimesh(bulb_mesh, bulb_items, "CartBulbs", false, PROP_VIS_RANGE, false)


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
	lamp_mat.emission = Color(1.0, 0.72, 0.42)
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

	var pole_items: Array = []
	var arm_items: Array = []
	var head_items: Array = []
	var heads: Array = []
	for i in _lamps.size():
		var s: float = _lamps[i]
		var base_y := route.height_at(s) + 0.2
		if route.divided:
			var fc := route.frame_at(s, LAMP_MEDIAN_D)
			var A: float = fc.a
			var up_basis := Basis(Vector3.UP, A)
			pole_items.append([s, Transform3D(up_basis, Vector3(fc.x, base_y + 4.4, fc.z))])
			arm_items.append([s, Transform3D(up_basis, Vector3(fc.x, base_y + 8.73, fc.z))])
			var hp: Array = []
			for side in 2:
				var hd: float = LAMP_MEDIAN_D + (LAMP_HEAD_OFFSET if side == 0 else -LAMP_HEAD_OFFSET)
				var fh := route.frame_at(s, hd)
				var hpv := Vector3(fh.x, base_y + 8.65, fh.z)
				hp.append(hpv)
				head_items.append([s, Transform3D(up_basis, hpv)])
			heads.append(hp)
		else:
			# Old City (single carriageway): one kerb-side lamp per post, alternating sides
			var side_sign := 1.0 if (i % 2 == 0) else -1.0
			var d_pole: float = side_sign * (route.road_half + 1.3)
			var fc2 := route.frame_at(s, d_pole)
			var up_basis2 := Basis(Vector3.UP, fc2.a)
			pole_items.append([s, Transform3D(up_basis2, Vector3(fc2.x, base_y + 4.4, fc2.z))])
			arm_items.append([s, Transform3D(up_basis2, Vector3(fc2.x, base_y + 8.73, fc2.z))])
			var fh2 := route.frame_at(s, d_pole - side_sign * LAMP_HEAD_OFFSET)
			var hpv2 := Vector3(fh2.x, base_y + 8.65, fh2.z)
			head_items.append([s, Transform3D(up_basis2, hpv2)])
			head_items.append([s, Transform3D(up_basis2, hpv2)])
			heads.append([hpv2, hpv2])
	_chunked_multimesh(pole_mesh, pole_items, "LampPoles", false, PROP_VIS_RANGE)
	_chunked_multimesh(arm_mesh, arm_items, "LampArms", false, PROP_VIS_RANGE)
	_chunked_multimesh(head_mesh, head_items, "LampHeads", false, PROP_VIS_RANGE)
	for i in 10:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.72, 0.42)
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
	pool_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in _lamps.size():
		var s: float = _lamps[i]
		for side in 2:
			var hp: Vector3 = _lamp_head_positions[i][side]
			var fr := route.frame_at(s, 0.0)
			var y_base := route.height_at(s)
			var basis := Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(6.2, 1.0, 9.0))
			pool_mmi.multimesh.set_instance_transform(i * 2 + side, Transform3D(basis, Vector3(hp.x, y_base + 0.035, hp.z)))
			var pool_alpha := (0.3 if side == 0 else 0.2) if route.divided else (0.26 if side == 0 else 0.0)
			pool_mmi.multimesh.set_instance_color(i * 2 + side, Color(1.0, 0.72, 0.42, pool_alpha))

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
	for ep in _extra_pools:
		spills.append(ep)
	var spill_mmi := _multimesh(quad, spills.size(), true)
	spill_mmi.name = "NeonSpills"
	spill_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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


# ============================================================ wet-road planar reflection

func exclude_from_mirror(node: Node) -> void:
	if node is GeometryInstance3D:
		var g := node as GeometryInstance3D
		g.layers = 2 # layer 2 only: drawn by the main camera (mask all), skipped by the mirror camera
	for c in node.get_children():
		exclude_from_mirror(c)


func _setup_wet_reflection() -> void:
	if _wet_shader == null:
		return
	_refl_vp = SubViewport.new()
	_refl_vp.name = "WetReflectionViewport"
	_refl_vp.size = Vector2i(640, 360)
	_refl_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_refl_vp.own_world_3d = false
	_refl_vp.transparent_bg = false
	_refl_vp.msaa_3d = Viewport.MSAA_DISABLED
	_refl_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	# Keep the mirror image linear HDR where the renderer supports it (Forward+/Mobile);
	# the Compatibility (Web) renderer has no HDR 2D buffer, so the shader decodes sRGB there.
	var linear_mirror := RenderingServer.get_current_rendering_method() != "gl_compatibility"
	_refl_vp.use_hdr_2d = linear_mirror
	_refl_vp.gui_disable_input = true
	_refl_vp.handle_input_locally = false
	add_child(_refl_vp)
	_refl_cam = Camera3D.new()
	_refl_cam.name = "MirrorCamera"
	_refl_cam.cull_mask = 0xFFFFF & ~2
	_refl_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	_refl_cam.current = true
	var refl_env := _make_mirror_environment()
	if refl_env != null:
		_refl_cam.environment = refl_env
	_refl_vp.add_child(_refl_cam)
	_wet_shader.set_shader_parameter("refl_tex", _refl_vp.get_texture())
	_wet_shader.set_shader_parameter("refl_linear", linear_mirror)
	for child in get_children():
		if child is GeometryInstance3D and _is_mirror_excluded_name(String(child.name)):
			exclude_from_mirror(child)


func _is_mirror_excluded_name(node_name: String) -> bool:
	if node_name in MIRROR_EXCLUDED:
		return true
	var us := node_name.rfind("_")
	return us > 0 and node_name.substr(0, us) in MIRROR_EXCLUDED


## Mirror camera gets its own copy of the main environment without post effects, linear
## tonemap and exposure 1.0, so the road samples an untonemapped HDR image (not bloomed twice).
func _make_mirror_environment() -> Environment:
	var src := env_source
	if src == null and is_inside_tree():
		var we := get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
		if we != null:
			src = we.environment
	if src == null:
		return null
	var e := src.duplicate() as Environment
	e.ssr_enabled = false
	e.glow_enabled = false
	e.volumetric_fog_enabled = false
	e.adjustment_enabled = false
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.tonemap_exposure = 1.0
	return e


func _update_wet_reflection(delta: float) -> void:
	if _wet_shader == null:
		return
	_wet_time += delta
	_wet_shader.set_shader_parameter("time_sec", _wet_time)
	if _refl_cam == null or _refl_vp == null:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	var cam := viewport.get_camera_3d()
	if cam == null or target == null:
		_wet_shader.set_shader_parameter("planar_on", 0.0)
		return
	var win_size := Vector2i(viewport.get_visible_rect().size)
	var mw := clampi(win_size.x / 2, 320, 640)
	var mh := maxi(180, int(round(float(mw) * float(win_size.y) / float(maxi(1, win_size.x)))))
	var want_size := Vector2i(mw, mh)
	if want_size != _refl_size:
		_refl_size = want_size
		_refl_vp.size = want_size
	var car_xf: Transform3D = target.get_global_transform_interpolated()
	var car_s: float = clampf(target.road_s, 0.0, route.L - 0.001)
	var fr := route.frame_at(car_s, 0.0)
	var plane_p := Vector3(car_xf.origin.x, float(fr.y), car_xf.origin.z)
	var plane_n := Vector3(-float(fr.g) * sin(float(fr.a)), 1.0, -float(fr.g) * cos(float(fr.a))).normalized()
	var eye := cam.global_position
	var dist_plane := (eye - plane_p).dot(plane_n)
	if dist_plane < 0.08:
		_wet_shader.set_shader_parameter("planar_on", 0.0)
		return
	var fwd := -cam.global_transform.basis.z
	var up := cam.global_transform.basis.y
	var eye2 := eye - plane_n * (2.0 * dist_plane)
	var f2 := fwd - plane_n * (2.0 * fwd.dot(plane_n))
	var u2 := up - plane_n * (2.0 * up.dot(plane_n))
	if f2.length_squared() < 1e-6:
		_wet_shader.set_shader_parameter("planar_on", 0.0)
		return
	_refl_cam.global_position = eye2
	if u2.length_squared() < 1e-6:
		_refl_cam.look_at(eye2 + f2.normalized(), Vector3.UP)
	else:
		_refl_cam.look_at(eye2 + f2.normalized(), u2.normalized())
	_refl_cam.fov = cam.fov
	_refl_cam.near = cam.near
	_refl_cam.far = cam.far
	_refl_cam.keep_aspect = cam.keep_aspect
	var view_proj := Projection(_refl_cam.global_transform.affine_inverse())
	var vp: Projection = _refl_cam.get_camera_projection() * view_proj
	_wet_shader.set_shader_parameter("refl_vp", vp)
	_wet_shader.set_shader_parameter("plane_p", plane_p)
	_wet_shader.set_shader_parameter("plane_n", plane_n)
	_wet_shader.set_shader_parameter("cam_pos", eye)
	_wet_shader.set_shader_parameter("planar_on", 1.0)


var _last_lamp_s := -9999.0
var _last_sign_s := -9999.0


func _process(delta: float) -> void:
	_update_wet_reflection(delta)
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
				var i2 := best + span
				for side in 2:
					var light := _lamp_lights[li]
					if li < _lamp_shafts.size():
						var shaft := _lamp_shafts[li]
						if i2 < 0 or i2 >= _lamps.size():
							shaft.visible = false
						else:
							shaft.visible = true
							shaft.position = _lamp_head_positions[i2][side] + Vector3(0.0, -3.95, 0.0)
					li += 1
					if i2 < 0 or i2 >= _lamps.size():
						light.visible = false
						continue
					light.visible = true
					light.position = _lamp_head_positions[i2][side]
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
