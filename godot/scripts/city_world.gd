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
const TREE_SPECIES: Array[String] = ["neem", "palm", "amaltas", "peepal"]
const TREE_BAND_LEN := 100.0 # species palette band along the route (separate RNG)
const TREE_NEAR_STEP := 200.0 # LOD chunks: 100 m max offset + 68 m fade end < 185 m range
const TREE_FAR_STEP := 200.0 # far LOD chunks: same 200 m grouping as the other city props
const TREE_NEAR_RANGE := 185.0
const TREE_FAR_RANGE := PROP_VIS_RANGE
const TREE_ATLAS := "res://assets/textures/trees/tree_atlas.png"
const TREE_MESH_DIR := "res://assets/models/trees/"
# sign atlas layout, must match tools/bake_signs.gd + shaders/sign.gdshader
const SIGN_ATLAS_PATH := "res://assets/textures/signs/signs_atlas.png"
const SIGN_H_COUNT := 24 # horizontal cells 512x128, 4 cols x 6 rows
const SIGN_V_COUNT := 10 # vertical stacked-letter cells 128x512, 10 cols x 1 row
const SIGN_H_ASPECT := 4.0 # 512 / 128
const SIGN_V_ASPECT := 0.25 # 128 / 512
const SIGN_H_GROW := 1.75 # readable from ~40 m
const SIGN_V_GROW := 1.5
const SIGN_BOTTOM_Y := 3.45 # clears street-level shop bays (glass ends 2.95, awnings 3.24)
const ROOF_TUBE_OFF := 0.35 # roof outline tube height above the roof line (must match facade.gdshader)
const TUBE_Z := 0.135 # outline tubes sit just proud of the facade plane
const TEX_ASPHALT := "res://assets/textures/asphalt/asphalt_02_"
const TEX_PLASTER := "res://assets/textures/plaster/painted_plaster_wall_"
const TEX_CONCRETE := "res://assets/textures/concrete/concrete_wall_008_"
# building plaster paint palette: cream, ochre, faded green, pale blue, brick
const FACADE_PAINTS: Array[Color] = [
	Color(0.78, 0.70, 0.55), Color(0.74, 0.49, 0.20), Color(0.37, 0.53, 0.39),
	Color(0.41, 0.52, 0.67), Color(0.59, 0.30, 0.21),
]
const NEON_BUILDING_WEIGHTS: Array[float] = [0.30, 0.25, 0.25, 0.16, 0.04] # pink, violet, teal, amber, electric blue
const NEON_BUILDING_COLORS: Array = [
	[Color(1.0, 0.10, 0.52), Color(1.0, 0.16, 0.66)], # magenta-pink
	[Color(0.58, 0.22, 1.0), Color(0.46, 0.18, 0.94)], # violet
	[Color(0.02, 0.68, 0.66), Color(0.02, 0.58, 0.76)], # cyan-teal
	[Color(0.78, 0.20, 0.01), Color(0.84, 0.25, 0.015)], # amber (deep orange-amber, never pale yellow)
	[Color(0.10, 0.26, 0.92)], # electric blue, only a little
]
const LAMP_SPACING := 26.0
const LAMP_FIRST_S := 20.0
const LAMP_MEDIAN_D := -1.5
const LAMP_H := 10.45 # lamp head height above the median / pavement
const LAMP_ENERGY := 19.0
const LAMP_WHITE := Color(1.0, 0.95, 0.86)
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
# facade kit: must stay in step with shaders/facade.gdshader
const KIT_VIS_RANGE := 280.0 # 180 m show distance + half a 200 m chunk
const WINDOW_W := 2.2
const WINDOW_H := 1.75
const WINDOW_BOTTOM := 3.9
const SHOP_BAY := 7.0
const SHOP_CENTER_FRAC := 0.45
const SHOP_OPEN_HALF := 1.61
const KIT_PLASTER: Array[Color] = [
	Color(0.34, 0.26, 0.17), Color(0.40, 0.24, 0.11), Color(0.16, 0.25, 0.18),
	Color(0.20, 0.27, 0.34), Color(0.35, 0.17, 0.11), Color(0.26, 0.23, 0.19),
]
const KIT_BALCONY: Array[Color] = [
	Color(0.30, 0.28, 0.24), Color(0.22, 0.27, 0.25), Color(0.08, 0.085, 0.10),
	Color(0.27, 0.19, 0.14), Color(0.14, 0.22, 0.23),
]
const KIT_SHUTTERS: Array[Color] = [
	Color(0.24, 0.27, 0.30), Color(0.18, 0.22, 0.28), Color(0.30, 0.22, 0.17),
	Color(0.14, 0.20, 0.19), Color(0.26, 0.15, 0.14), Color(0.28, 0.26, 0.20),
]
const KIT_AWNINGS: Array[Color] = [
	Color(0.42, 0.10, 0.12), Color(0.48, 0.34, 0.10), Color(0.09, 0.27, 0.19),
	Color(0.09, 0.18, 0.36), Color(0.45, 0.22, 0.08), Color(0.40, 0.25, 0.28),
]
const KIT_AC: Array[Color] = [
	Color(0.36, 0.36, 0.33), Color(0.33, 0.30, 0.25), Color(0.24, 0.26, 0.27), Color(0.28, 0.27, 0.24),
]
const KIT_TANKS: Array[Color] = [
	Color(0.05, 0.06, 0.07), Color(0.07, 0.08, 0.12), Color(0.28, 0.15, 0.10),
	Color(0.09, 0.15, 0.15), Color(0.25, 0.27, 0.28),
]
const KIT_DISHES: Array[Color] = [
	Color(0.32, 0.33, 0.33), Color(0.37, 0.35, 0.29), Color(0.20, 0.21, 0.23), Color(0.28, 0.19, 0.13),
]
const KIT_CABLES: Array[Color] = [Color(0.025, 0.025, 0.03), Color(0.04, 0.04, 0.045)]
const KIT_JHAROKHA: Array[Color] = [
	Color(0.20, 0.11, 0.06), Color(0.27, 0.17, 0.09), Color(0.10, 0.21, 0.16),
	Color(0.33, 0.22, 0.09), Color(0.24, 0.13, 0.09),
]

var route: Route
var target: Node3D # car; lamp & sign lights follow it
var _rng := RandomNumberGenerator.new()
var _lamp_lights: Array[SpotLight3D] = []
var _sign_lights: Array[OmniLight3D] = []
var _rain: GPUParticles3D
var _rain_mat: ShaderMaterial
var _lamps: Array = [] # [{s, z, heads: [[posL, posR]]}]
var _sign_spots: Array = [] # sorted by s: [{s, pos, color}]
var _lamp_center := -99999
var _arm_spots: Array = [] # side-street arms that open at street level
var _extra_pools: Array = [] # light pools appended by furniture/landmarks: [pos, basis, color]
var _cart_spots: Array = [] # [s, side] of fruit carts for tree spacing
var _road_sign_spots: Array = [] # [s, side] of roadside direction signs for tree spacing
var _lamp_shafts: Array[MeshInstance3D] = []
var _neon_spots: Array = [] # [{s, s0, s1, side, color}] neon buildings for spills + sign lights
var _tree_spots: Array = [] # [s, side 0 left / 1 right] for blade-sign clearance
var _pending_sign_items: Array = [] # final sign instances (facade + blades)
var _pending_facade_signs: Array = [] # horizontal signs waiting for blade-overlap resolution
var _pending_blades: Array = [] # vertical sign candidates -> double-sided blade signs
var _pending_sign_mesh: QuadMesh
# wet-road planar reflection rig (half-res mirror camera -> shader in shaders/wet_asphalt.gdshader)
var _refl_vp: SubViewport
var _tree_mat: ShaderMaterial
var puddle_lattice: Image # random lattice behind the puddles, read by the road shader and splash.gd
var peds = null # peds.gd, set by main
var _refl_cam: Camera3D
var _wet_shader: ShaderMaterial
var env_source: Environment # main WorldEnvironment, passed in by main.gd
var _clear # RoadClear helper (scripts/road_clear.gd): footprint vs road corridor checks
var _filler_specs: Array = []
var _filler_records: Array = []
var _fill_rng := RandomNumberGenerator.new()
var clearance_buildings: Array = [] # placed building footprints for tests/road_clear_test.gd
var clearance_props: Array = [] # placed street-prop footprints for tests/road_clear_test.gd
var clearance_log: Array = [] # Prompt 10B before -> after changes (for the report / debugging)
const PLACED_CELL := 16.0
var _placed_cells: Dictionary = {}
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
var _concrete_mat: ShaderMaterial
var _kerb_mat: ShaderMaterial
var _paint_mat: StandardMaterial3D
var _dark_metal: StandardMaterial3D
var _wall_mat: ShaderMaterial


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 786
	if route == null:
		route = Route.load_map("rahbar")
	_make_materials()
	_arm_spots = _collect_arms()
	_clear = load("res://scripts/road_clear.gd").build(route, _arm_spots)
	clearance_buildings.clear()
	clearance_props.clear()
	clearance_log.clear()
	_placed_cells.clear()
	_build_road()
	_build_collider()
	_build_markings()
	_build_edges_and_walls()
	_lamp_positions()
	_build_buildings_and_signs()
	_build_arms()
	_build_underpass_lamps()
	_build_furniture()
	_build_final_signs()
	_build_lamps()
	_build_lamp_shafts()
	_build_glow_pools()
	_build_gantry_frames()
	_build_sign_lights()
	_setup_wet_reflection()
	_build_rain()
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

func _load_tex(path: String) -> Texture2D:
	var tex := load(path) as Texture2D
	if tex == null:
		push_error("Missing required texture: " + path)
	return tex


func _palette_color(roll: float, shade: float) -> Color:
	var idx := clampi(int(roll * float(FACADE_PAINTS.size())), 0, FACADE_PAINTS.size() - 1)
	var c: Color = FACADE_PAINTS[idx]
	return Color(c.r * shade, c.g * shade, c.b * shade, 1.0)


## Feed the main environment's fog and sky gradient into facade.gdshader so distant buildings
## fade into the actual sky colour behind them (and keep a flat fog fallback on Compatibility).
func _sync_facade_haze(mat: ShaderMaterial) -> void:
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	mat.set_shader_parameter("haze_mode", 1.0 if forward_plus else 0.0)
	if env_source == null:
		return
	if forward_plus:
		mat.set_shader_parameter("haze_begin", env_source.fog_depth_begin)
		mat.set_shader_parameter("haze_end", env_source.fog_depth_end)
		mat.set_shader_parameter("haze_curve", env_source.fog_depth_curve)
		mat.set_shader_parameter("haze_density", env_source.fog_density)
		if env_source.sky != null and env_source.sky.sky_material is ShaderMaterial:
			var sm := env_source.sky.sky_material as ShaderMaterial
			var zc = sm.get_shader_parameter("zenith_color")
			var hc = sm.get_shader_parameter("horizon_color")
			var gc = sm.get_shader_parameter("glow_color")
			var gh = sm.get_shader_parameter("glow_height")
			if zc is Vector3:
				mat.set_shader_parameter("sky_zenith_color", zc)
			elif zc is Color:
				mat.set_shader_parameter("sky_zenith_color", Vector3(zc.r, zc.g, zc.b))
			if hc is Vector3:
				mat.set_shader_parameter("sky_horizon_color", hc)
			elif hc is Color:
				mat.set_shader_parameter("sky_horizon_color", Vector3(hc.r, hc.g, hc.b))
			if gc is Vector3:
				mat.set_shader_parameter("sky_glow_color", gc)
			elif gc is Color:
				mat.set_shader_parameter("sky_glow_color", Vector3(gc.r, gc.g, gc.b))
			if (gh is float or gh is int):
				mat.set_shader_parameter("sky_glow_height", float(gh))
	else:
		mat.set_shader_parameter("haze_exp_density", env_source.fog_density)
		var fc: Color = env_source.fog_light_color
		var fe: float = env_source.fog_light_energy
		mat.set_shader_parameter("haze_flat_color", Vector3(fc.r * fe, fc.g * fe, fc.b * fe))


func _make_concrete_mat(tint: Color, base_roughness: float, kerb: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/concrete.gdshader")
	m.set_shader_parameter("diff_tex", _load_tex(TEX_CONCRETE + "diff_1k.jpg"))
	m.set_shader_parameter("normal_tex", _load_tex(TEX_CONCRETE + "nor_gl_1k.jpg"))
	m.set_shader_parameter("rough_tex", _load_tex(TEX_CONCRETE + "rough_1k.jpg"))
	m.set_shader_parameter("ao_tex", _load_tex(TEX_CONCRETE + "ao_1k.jpg"))
	m.set_shader_parameter("albedo_tint", tint)
	m.set_shader_parameter("base_roughness", base_roughness)
	m.set_shader_parameter("kerb_blocks", 1.0 if kerb else 0.0)
	return m


func _std_mat(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	return m


func _make_materials() -> void:
	_asphalt_mat = ShaderMaterial.new()
	_asphalt_mat.shader = load("res://shaders/wet_asphalt.gdshader")
	_asphalt_mat.set_shader_parameter("albedo_tex", _load_tex(TEX_ASPHALT + "diff_1k.jpg"))
	_asphalt_mat.set_shader_parameter("normal_tex", _load_tex(TEX_ASPHALT + "nor_gl_1k.jpg"))
	_asphalt_mat.set_shader_parameter("rough_tex", _load_tex(TEX_ASPHALT + "rough_1k.jpg"))
	_asphalt_mat.set_shader_parameter("ao_tex", _load_tex(TEX_ASPHALT + "ao_1k.jpg"))
	_asphalt_mat.set_shader_parameter("albedo_tint", Color(0.52, 0.52, 0.525))
	_asphalt_mat.set_shader_parameter("metallic", 0.0)
	_asphalt_mat.set_shader_parameter("specular", 0.55)
	_asphalt_mat.set_shader_parameter("wetness", 0.78)
	_asphalt_mat.set_shader_parameter("normal_strength", 1.1)
	_wet_shader = _asphalt_mat
	puddle_lattice = load("res://scripts/splash.gd").make_lattice()
	_asphalt_mat.set_shader_parameter("puddle_lattice", ImageTexture.create_from_image(puddle_lattice))
	_concrete_mat = _make_concrete_mat(Color(0.52, 0.50, 0.48), 0.78, false)
	_kerb_mat = _make_concrete_mat(Color(0.60, 0.58, 0.55), 0.64, true)
	_paint_mat = _std_mat(Color(0.70, 0.70, 0.72), 0.08, 0.22) # wet lane paint, near-neutral
	_paint_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_dark_metal = _std_mat(Color(0.07, 0.075, 0.09), 0.6, 0.45)
	_wall_mat = _make_concrete_mat(Color(0.44, 0.44, 0.48), 0.80, false)


func _multimesh(mesh: Mesh, count: int, use_colors := false, use_custom_data := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = use_colors
	mm.use_custom_data = use_custom_data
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
## items: Array of [route_s, Transform3D, optional Color, optional custom data Color].
func _chunked_multimesh(mesh: Mesh, items: Array, base_name: String, use_colors := false,
		vis_range_end := 0.0, cast_shadow := true, use_custom_data := false) -> Array:
	var out: Array = []
	var groups := _group_route_chunks(items)
	for key in _sorted_chunk_keys(groups):
		var group: Array = groups[key]
		var c := _chunk_center(int(key))
		var mmi := _multimesh(mesh, group.size(), use_colors, use_custom_data)
		mmi.name = "%s_%d" % [base_name, int(key)]
		mmi.position = c
		for i in group.size():
			var e: Array = group[i]
			var xf: Transform3D = e[1]
			mmi.multimesh.set_instance_transform(i, Transform3D(xf.basis, xf.origin - c))
			if use_colors:
				mmi.multimesh.set_instance_color(i, e[2])
			if use_custom_data:
				var cd: Color = e[3] if e.size() > 3 else Color(0.0, 0.0, 0.0, 0.0)
				mmi.multimesh.set_instance_custom_data(i, cd)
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


# ============================================================ clearance helpers (Prompt 10B)

func _shape_of_xf(xf: Transform3D) -> Dictionary:
	var axv := Vector2(xf.basis.x.x, xf.basis.x.z)
	var azv := Vector2(xf.basis.z.x, xf.basis.z.z)
	var sx := axv.length()
	var sz := azv.length()
	var h := xf.basis.y.length()
	return {
		"x": xf.origin.x, "z": xf.origin.z,
		"ax": axv.normalized(), "az": azv.normalized(),
		"hx": sx * 0.5, "hz": sz * 0.5,
		"base": xf.origin.y - h * 0.5, "top": xf.origin.y + h * 0.5,
	}


func _record_building(label: String, xf: Transform3D) -> void:
	var p := _shape_of_xf(xf)
	p["label"] = label
	clearance_buildings.append(p)
	_add_placed_building(p)


func _add_placed_building(p: Dictionary) -> void:
	var ext_x: float = absf(p.ax.x) * float(p.hx) + absf(p.az.x) * float(p.hz)
	var ext_z: float = absf(p.ax.y) * float(p.hx) + absf(p.az.y) * float(p.hz)
	var ix0 := int(floor((float(p.x) - ext_x) / PLACED_CELL))
	var ix1 := int(floor((float(p.x) + ext_x) / PLACED_CELL))
	var iz0 := int(floor((float(p.z) - ext_z) / PLACED_CELL))
	var iz1 := int(floor((float(p.z) + ext_z) / PLACED_CELL))
	for ix in range(ix0, ix1 + 1):
		for iz in range(iz0, iz1 + 1):
			var k := ix * 100000 + iz
			if _placed_cells.has(k):
				_placed_cells[k].append(p)
			else:
				_placed_cells[k] = [p]


func _obb_overlap(a: Dictionary, b: Dictionary) -> bool:
	if float(a.base) >= float(b.top) or float(b.base) >= float(a.top):
		return false
	var dx: float = float(b.x) - float(a.x)
	var dz: float = float(b.z) - float(a.z)
	for ax_v in [a.ax, a.az, b.ax, b.az]:
		var axis: Vector2 = ax_v
		var ra: float = float(a.hx) * absf(a.ax.x * axis.x + a.ax.y * axis.y) + float(a.hz) * absf(a.az.x * axis.x + a.az.y * axis.y)
		var rb: float = float(b.hx) * absf(b.ax.x * axis.x + b.ax.y * axis.y) + float(b.hz) * absf(b.az.x * axis.x + b.az.y * axis.y)
		if absf(dx * axis.x + dz * axis.y) > ra + rb - 0.02:
			return false
	return true


func _filler_hits_placed(p: Dictionary) -> bool:
	var ext_x: float = absf(p.ax.x) * float(p.hx) + absf(p.az.x) * float(p.hz)
	var ext_z: float = absf(p.ax.y) * float(p.hx) + absf(p.az.y) * float(p.hz)
	var ix0 := int(floor((float(p.x) - ext_x - 0.5) / PLACED_CELL))
	var ix1 := int(floor((float(p.x) + ext_x + 0.5) / PLACED_CELL))
	var iz0 := int(floor((float(p.z) - ext_z - 0.5) / PLACED_CELL))
	var iz1 := int(floor((float(p.z) + ext_z + 0.5) / PLACED_CELL))
	for ix in range(ix0, ix1 + 1):
		for iz in range(iz0, iz1 + 1):
			var k := ix * 100000 + iz
			if not _placed_cells.has(k):
				continue
			for o in _placed_cells[k]:
				if _obb_overlap(p, o):
					return true
	return false


func _record_prop(kind: String, label: String, x: float, z: float, ax: Vector2, az: Vector2,
		hx: float, hz: float, base: float, top: float) -> void:
	clearance_props.append({"kind": kind, "label": label, "x": x, "z": z, "ax": ax, "az": az,
		"hx": hx, "hz": hz, "base": base, "top": top})


func _hit_shape(p: Dictionary, flags: int = 1, pad: float = 0.0) -> bool:
	return _clear.overlaps(float(p.x), float(p.z), p.ax, p.az, float(p.hx), float(p.hz),
		float(p.base), float(p.top), flags, pad)


func _hit_shape_shift(p: Dictionary, dx: float, dz: float, hx: float = -1.0, hz: float = -1.0) -> bool:
	var ehx: float = float(p.hx) if hx < 0.0 else hx
	var ehz: float = float(p.hz) if hz < 0.0 else hz
	return _clear.overlaps(float(p.x) + dx, float(p.z) + dz, p.ax, p.az, ehx, ehz,
		float(p.base), float(p.top), 1)


func _try_depth_trim_x(p: Dictionary, u: Vector2, min_full: float) -> float:
	var hx: float = p.hx
	if _hit_shape_shift(p, -u.x * (hx - 0.05), -u.y * (hx - 0.05), 0.05, -1.0):
		return -1.0
	var lo := 0.05
	var hi := hx
	for _it in 9:
		var mid := (lo + hi) * 0.5
		if _hit_shape_shift(p, -u.x * (hx - mid), -u.y * (hx - mid), mid, -1.0):
			hi = mid
		else:
			lo = mid
	if lo * 2.0 < min_full:
		return -1.0
	return maxf(0.05, lo - 0.01)


func _try_depth_trim_z(p: Dictionary, u: Vector2, min_full: float) -> float:
	var hz: float = p.hz
	if _hit_shape_shift(p, -u.x * (hz - 0.05), -u.y * (hz - 0.05), -1.0, 0.05):
		return -1.0
	var lo := 0.05
	var hi := hz
	for _it in 9:
		var mid := (lo + hi) * 0.5
		if _hit_shape_shift(p, -u.x * (hz - mid), -u.y * (hz - mid), -1.0, mid):
			hi = mid
		else:
			lo = mid
	if lo * 2.0 < min_full:
		return -1.0
	return maxf(0.05, lo - 0.01)


func _try_width_trim_z(p: Dictionary, min_full: float) -> float:
	var hz: float = p.hz
	if _hit_shape_shift(p, 0.0, 0.0, -1.0, 0.05):
		return -1.0
	var lo := 0.05
	var hi := hz
	for _it in 9:
		var mid := (lo + hi) * 0.5
		if _hit_shape_shift(p, 0.0, 0.0, -1.0, mid):
			hi = mid
		else:
			lo = mid
	if lo * 2.0 < min_full:
		return -1.0
	return maxf(0.05, lo - 0.01)


func _try_width_trim_x(p: Dictionary, min_full: float) -> float:
	var hx: float = p.hx
	if _hit_shape_shift(p, 0.0, 0.0, 0.05, -1.0):
		return -1.0
	var lo := 0.05
	var hi := hx
	for _it in 9:
		var mid := (lo + hi) * 0.5
		if _hit_shape_shift(p, 0.0, 0.0, mid, -1.0):
			hi = mid
		else:
			lo = mid
	if lo * 2.0 < min_full:
		return -1.0
	return maxf(0.05, lo - 0.01)


func _try_push(p: Dictionary, u: Vector2, max_d: float) -> float:
	if _hit_shape_shift(p, u.x * max_d, u.y * max_d):
		return -1.0
	var lo := 0.0
	var hi := max_d
	for _it in 9:
		var mid := (lo + hi) * 0.5
		if _hit_shape_shift(p, u.x * mid, u.y * mid):
			lo = mid
		else:
			hi = mid
	return hi + 0.02


func _choose_fix(p: Dictionary, depth_on_z: bool, u: Vector2, max_push: float,
		min_depth: float, min_width: float) -> Dictionary:
	# Least visible change first: trim the hidden depth, then a small push-back along the
	# outward normal, then narrow the frontage, else drop (caller may fill the lot).
	if depth_on_z:
		var ndz := _try_depth_trim_z(p, u, min_depth)
		if ndz >= 0.0:
			return {"kind": "depth", "half": ndz}
	else:
		var ndx := _try_depth_trim_x(p, u, min_depth)
		if ndx >= 0.0:
			return {"kind": "depth", "half": ndx}
	var pd := _try_push(p, u, max_push)
	if pd >= 0.0:
		return {"kind": "push", "shift": pd}
	if depth_on_z:
		var nwx := _try_width_trim_x(p, min_width)
		if nwx >= 0.0:
			return {"kind": "width", "half": nwx}
	else:
		var nwz := _try_width_trim_z(p, min_width)
		if nwz >= 0.0:
			return {"kind": "width", "half": nwz}
	return {"kind": "drop"}


func _spawn_main_filler(fill: Dictionary, building_items: Array) -> bool:
	if fill.is_empty():
		return false
	var xf: Transform3D = fill.xf
	var w: float = fill.w
	var h: float = fill.h
	var depth: float = fill.depth
	var s_mid: float = fill.s_mid
	var side: int = int(fill.side)
	var dirx: float = fill.dirx
	var d_face: float = fill.d_face
	var bcol := _palette_color(_fill_rng.randf(), _fill_rng.randf_range(0.65, 0.95))
	var spec := _make_facade_spec(s_mid, xf, Vector3(-dirx, 0.0, 0.0), w, h, depth, 0.2)
	spec["neon"] = false
	spec["filler"] = true
	var idx := building_items.size()
	building_items.append([s_mid, xf, bcol, Color(0.0, 0.0, 0.0, 0.0)])
	_filler_specs.append(spec)
	_record_building("fill_s%d_s%.1f" % [side, s_mid], xf)
	var rec := {"s": fill.s_mid - w * 0.5, "s_mid": s_mid, "w": w, "h": h, "depth": depth, "side": side,
		"d_face": d_face, "dirx": dirx, "spec": spec, "item_idx": idx,
		"neon": false, "neon_col": Color(0.0, 0.0, 0.0), "ledge_code": 0, "signs": [], "dropped": false,
		"fixed": true}
	if _fill_rng.randf() < 0.7:
		var col: Color = NEON_COLORS[_fill_rng.randi() % NEON_COLORS.size()]
		var max_w := maxf(0.4, w - 0.35)
		var max_h := maxf(0.4, h - 3.35)
		var draw_w := clampf(w * _fill_rng.randf_range(0.35, 0.62), 1.2, max_w)
		if draw_w > max_w:
			draw_w = max_w
		var draw_h := draw_w / SIGN_H_ASPECT
		if draw_h < 0.5:
			draw_h = minf(0.5, max_h)
			draw_w = draw_h * SIGN_H_ASPECT
			if draw_w > max_w:
				draw_w = max_w
				draw_h = draw_w / SIGN_H_ASPECT
		if draw_h > max_h:
			draw_h = max_h
			draw_w = draw_h * SIGN_H_ASPECT
		var resolved := _resolve_sign_placement(s_mid, 4.35, draw_w, draw_h, fill.s_mid - w * 0.5, w, h, max_w, max_h, [])
		var cell_idx := _fill_rng.randi_range(0, SIGN_H_COUNT - 1)
		var style := 0.0 if _fill_rng.randf() < 0.75 else 1.0
		var flicker := 0.0
		if _fill_rng.randf() < 0.05:
			flicker = _fill_rng.randf_range(0.15, 0.95)
		rec.signs.append({"ss": resolved[0], "sy": resolved[1], "w": resolved[2], "h": resolved[3],
			"vertical": false, "cell": cell_idx, "style": style, "flicker": flicker, "col": col})
	_filler_records.append(rec)
	return true


func _find_main_filler(s_lot: float, w_lot: float, d_face: float, dirx: float, side: int,
		depth_orig: float, h_orig: float, base_y: float) -> Dictionary:
	var backs := [0.0, 1.5, 3.0, 5.0, 8.0, 11.0, 14.0, 18.0, 22.0, 27.0, 33.0, 38.0, 42.0]
	var w_mults := [1.0, 0.8, 0.65, 0.5, 0.4, 0.3, 0.25]
	var hf := clampf(h_orig * _fill_rng.randf_range(0.6, 1.0), 7.0, maxf(7.0, minf(30.0, h_orig)))
	for back_v in backs:
		var back: float = back_v
		var d_mid := d_face + dirx * back
		for wm in w_mults:
			var wf: float = clampf(w_lot * float(wm), 3.0, w_lot)
			if wm < 1.0 and wf < 4.0:
				continue
			for df_v in [minf(depth_orig, 8.0), minf(depth_orig, 5.5), minf(depth_orig, 3.5)]:
				var df: float = float(df_v)
				if df < 3.0:
					continue
				var s_mid_f := s_lot + w_lot * 0.5
				var fr := route.frame_at(s_mid_f, d_mid + dirx * df * 0.5)
				var xf := Transform3D(Basis(Vector3.UP, float(fr.a)) * Basis.from_scale(Vector3(df, hf, wf)),
					Vector3(fr.x, base_y + hf * 0.5, fr.z))
				var p := _shape_of_xf(xf)
				if _hit_shape(p) or _filler_hits_placed(p):
					continue
				return {"xf": xf, "s_mid": s_mid_f, "w": wf, "depth": df, "h": hf,
					"d_face": d_face + dirx * back, "a": float(fr.a), "side": side, "dirx": dirx}
	return {}


func _find_arm_filler(arm: Dictionary, sd: float, bt: float, blen: float, bdep: float, bh: float) -> Dictionary:
	var aa: float = arm.a
	var atx := sin(aa)
	var atz := cos(aa)
	var anx := cos(aa)
	var anz := -sin(aa)
	var aw: float = arm.w
	var abase: float = arm.y + 0.27
	var ab := Basis(Vector3.UP, aa)
	var backs := [0.0, 1.5, 3.0, 5.0, 8.0, 12.0, 16.0, 20.0, 25.0]
	var m_mults := [1.0, 0.75, 5.5, 0.5, 0.35, 0.25]
	var d_mults := [1.0, 0.7, 0.45]
	var bh_f := clampf(bh * _fill_rng.randf_range(0.6, 1.0), 6.5, maxf(6.5, minf(22.0, bh)))
	for back_v in backs:
		var back: float = back_v
		for lm in m_mults:
			var blen_f: float = clampf(blen * float(lm), 3.0, blen) if lm <= 1.0 else minf(blen, float(lm))
			if blen_f < 3.0 or blen_f > blen:
				continue
			for dm in d_mults:
				var bdep_f: float = clampf(bdep * float(dm), 3.0, bdep)
				var mt := bt + blen * 0.5
				var lat: float = sd * (aw * 0.5 + 2.2 + bdep_f * 0.5 + back)
				var xf := Transform3D(ab * Basis.from_scale(Vector3(bdep_f, bh_f, blen_f)),
					Vector3(float(arm.x) + atx * mt + anx * lat, abase + bh_f * 0.5, float(arm.z) + atz * mt + anz * lat))
				var p := _shape_of_xf(xf)
				if _hit_shape(p) or _filler_hits_placed(p):
					continue
				return {"xf": xf, "s": float(arm.s), "h": bh_f, "w": blen_f, "depth": bdep_f}
	return {}


func _find_close_filler(arm: Dictionary, ch: float, aw: float, cdep: float) -> Dictionary:
	var aa: float = arm.a
	var atx := sin(aa)
	var atz := cos(aa)
	var ab := Basis(Vector3.UP, aa)
	var abase: float = arm.y + 0.27
	var alt: float = arm.len
	var w_orig: float = aw + 14.0
	var shifts := [0.0, 1.0, 2.0, 4.0, 7.0, 11.0, 16.0, 22.0]
	var w_mults := [0.9, 0.7, 0.55, 0.4, 0.28]
	var d_mults := [0.9, 0.65, 0.45]
	var hf := clampf(ch * _fill_rng.randf_range(0.6, 1.0), 7.0, maxf(7.0, minf(22.0, ch)))
	for sh_v in shifts:
		var shift: float = sh_v
		for wm in w_mults:
			var wf: float = clampf(w_orig * float(wm), 3.0, w_orig)
			for dm in d_mults:
				var df: float = clampf(cdep * float(dm), 3.0, cdep)
				var endt: float = alt + df * 0.5 - 1.0 + shift
				var xf := Transform3D(ab * Basis.from_scale(Vector3(wf, hf, df)),
					Vector3(float(arm.x) + atx * endt, abase + hf * 0.5, float(arm.z) + atz * endt))
				var p := _shape_of_xf(xf)
				if _hit_shape(p) or _filler_hits_placed(p):
					continue
				return {"xf": xf, "s": float(arm.s), "h": hf, "w": wf, "depth": df}
	return {}


# ============================================================ buildings & neon signs

func _build_buildings_and_signs() -> void:
	var facade_mat := ShaderMaterial.new()
	facade_mat.shader = load("res://shaders/facade.gdshader")
	facade_mat.set_shader_parameter("plaster_diff_tex", _load_tex(TEX_PLASTER + "diff_1k.jpg"))
	facade_mat.set_shader_parameter("plaster_normal_tex", _load_tex(TEX_PLASTER + "nor_gl_1k.jpg"))
	facade_mat.set_shader_parameter("plaster_rough_tex", _load_tex(TEX_PLASTER + "rough_1k.jpg"))
	facade_mat.set_shader_parameter("plaster_ao_tex", _load_tex(TEX_PLASTER + "ao_1k.jpg"))
	facade_mat.set_shader_parameter("lit_fraction", 0.09)
	if not route.divided: # single-arm posts on alternating kerbs, closer to the wall
		facade_mat.set_shader_parameter("lamp_dist", 8.2)
		facade_mat.set_shader_parameter("lamp_step", LAMP_SPACING * 2.0)
	facade_mat.set_shader_parameter("energy", 0.30)
	facade_mat.set_shader_parameter("shop_energy", 0.045)
	_sync_facade_haze(facade_mat)

	var rh := route.road_half
	var rt := route.right
	var bd_left := rh + route.sidewalk + BUILDING_OFF
	var bd_right := -(rt + route.sidewalk + BUILDING_OFF)

	var building_items: Array = [] # [route_s, Transform3D, Color, custom data]
	var facade_specs: Array = [] # road-facing faces for the facade kit
	var road_records: Array = [[], []] # road-facing buildings per side, in increasing s
	var sign_rng := RandomNumberGenerator.new() # detail rng: never touches the layout _rng
	sign_rng.seed = 421337
	_neon_spots.clear()
	_pending_sign_items.clear()
	_pending_facade_signs.clear()
	_pending_blades.clear()
	_tree_spots.clear()
	_filler_specs.clear()
	_filler_records.clear()
	_fill_rng.seed = 918273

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
				var s_layout := s
				var w_orig := minf(_rng.randf_range(10.0, 22.0), s_end - s)
				if w_orig < 4.0:
					break
				var h := _rng.randf_range(7.0, 23.0)
				if _rng.randf() < 0.12:
					h = _rng.randf_range(26.0, 42.0)
				var depth_orig := _rng.randf_range(9.0, 17.0)
				var w := w_orig
				var depth := depth_orig
				var s_mid := s_layout + w_orig * 0.5
				var d_mid := d_face + dirx * depth * 0.5
				var fr := route.frame_at(s_mid, d_mid)
				var a: float = fr.a
				var box_xf := Transform3D(Basis(Vector3.UP, a) * Basis.from_scale(Vector3(depth, h, w)), Vector3(fr.x, 0.2 + h * 0.5, fr.z))
				var b := _rng.randf_range(0.45, 1.05)
				var tp := _rng.randf()
				var bcol := _palette_color(tp, 0.78 + (b - 0.45) * 0.45)
				# ---- road-corridor clearance check / minimal fix
				var nvec := Vector2(cos(a), -sin(a))
				var outward := nvec if side == 0 else -nvec
				var shape := _shape_of_xf(box_xf)
				var fix := {"kind": "keep"}
				if _hit_shape(shape):
					fix = _choose_fix(shape, false, outward, 6.0, 4.0, 4.0)
				var rec_s := s_layout
				var rec_d_face := d_face
				var dropped := String(fix.kind) == "drop"
				if String(fix.kind) == "depth":
					depth = float(fix.half) * 2.0
					d_mid = d_face + dirx * depth * 0.5
					fr = route.frame_at(s_mid, d_mid)
					a = float(fr.a)
					box_xf = Transform3D(Basis(Vector3.UP, a) * Basis.from_scale(Vector3(depth, h, w)), Vector3(fr.x, 0.2 + h * 0.5, fr.z))
				elif String(fix.kind) == "push":
					var sh: float = float(fix.shift)
					rec_d_face = d_face + dirx * sh
					d_mid = rec_d_face + dirx * depth * 0.5
					fr = route.frame_at(s_mid, d_mid)
					a = float(fr.a)
					box_xf = Transform3D(Basis(Vector3.UP, a) * Basis.from_scale(Vector3(depth, h, w)), Vector3(fr.x, 0.2 + h * 0.5, fr.z))
				elif String(fix.kind) == "width":
					w = float(fix.half) * 2.0
					rec_s = s_mid - w * 0.5
					box_xf = Transform3D(Basis(Vector3.UP, a) * Basis.from_scale(Vector3(depth, h, w)), Vector3(fr.x, 0.2 + h * 0.5, fr.z))
				var spec := _make_facade_spec(s_mid, box_xf, Vector3(-dirx, 0.0, 0.0), w, h, depth, 0.2)
				spec["neon"] = false
				var item_idx := -1
				if not dropped:
					item_idx = building_items.size()
					building_items.append([s_mid, box_xf, bcol, Color(0.0, 0.0, 0.0, 0.0)])
					_record_building("main_s%d_s%.1f" % [side, s_mid], box_xf)
					if String(fix.kind) == "width":
						var orig_spec := spec.duplicate()
						orig_spec["w"] = w_orig
						spec["kit_local"] = true
						spec["rng_orig_spec"] = orig_spec
						spec["kit_seed"] = int(absf(s_mid * 131.0 + h * 17.0 + float(side) * 7.0)) + 4242
					facade_specs.append(spec)
				else:
					# use the untouched original dimensions so the shared kit/neon RNG stays in step
					rec_s = s_layout
					w = w_orig
					depth = depth_orig
					rec_d_face = d_face
					box_xf = Transform3D(Basis(Vector3.UP, a) * Basis.from_scale(Vector3(depth, h, w)), Vector3(fr.x, 0.2 + h * 0.5, fr.z))
					spec = _make_facade_spec(s_mid, box_xf, Vector3(-dirx, 0.0, 0.0), w, h, depth, 0.2)
					spec["neon"] = false
					spec["dropped"] = true
					facade_specs.append(spec)
				var rec := {"s": rec_s, "s_mid": s_mid, "w": w, "h": h, "depth": depth, "side": side,
					"d_face": rec_d_face, "dirx": dirx, "spec": spec, "item_idx": item_idx,
					"neon": false, "neon_col": Color(0.0, 0.0, 0.0), "ledge_code": 0, "signs": [],
					"dropped": dropped, "fixed": String(fix.kind) != "keep"}

				# neon signs on the facade facing the road (exact original layout _rng calls)
				var n_signs := 1 if _rng.randf() < 0.65 else 2
				var placed_signs: Array = []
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
						ss = rec_s + _rng.randf_range(1.2, maxf(1.5, w - 1.2))
					else:
						sw = _rng.randf_range(2.4, minf(6.5, w * 0.55))
						sh = _rng.randf_range(0.7, 1.35)
						sy = _rng.randf_range(3.55, 5.1)
						ss = s_mid + _rng.randf_range(-0.22, 0.22) * maxf(0.0, w - sw)
					# match the quad shape to its atlas cell, then enlarge to read from ~40 m
					var sign_area := maxf(sw * sh, 0.05)
					var max_w := maxf(0.4, w - 0.35)
					var max_h := maxf(0.4, h - 3.35)
					var draw_h: float
					var draw_w: float
					if vertical:
						draw_h = sqrt(sign_area / SIGN_V_ASPECT) * SIGN_V_GROW
						draw_w = draw_h * SIGN_V_ASPECT
						draw_w = minf(draw_w, max_w)
						draw_h = draw_w / SIGN_V_ASPECT
						if draw_h > max_h:
							draw_h = max_h
							draw_w = draw_h * SIGN_V_ASPECT
					else:
						draw_h = sqrt(sign_area / SIGN_H_ASPECT) * SIGN_H_GROW
						draw_w = draw_h * SIGN_H_ASPECT
						draw_w = minf(draw_w, max_w)
						draw_h = draw_w / SIGN_H_ASPECT
						if draw_h > max_h:
							draw_h = max_h
							draw_w = draw_h * SIGN_H_ASPECT
					# clamp inside the building's own face, clear of shop bays / roof, and clear of each other
					var resolved := _resolve_sign_placement(ss, sy, draw_w, draw_h, rec_s, w, h, max_w, max_h, placed_signs)
					ss = resolved[0]
					sy = resolved[1]
					draw_w = resolved[2]
					draw_h = resolved[3]
					placed_signs.append({"ss": ss, "sy": sy, "w": draw_w, "h": draw_h})
					var cell_idx := sign_rng.randi_range(0, SIGN_H_COUNT - 1)
					if vertical:
						cell_idx = SIGN_H_COUNT + sign_rng.randi_range(0, SIGN_V_COUNT - 1)
					# tube lettering on ~80% of signs overall (blades are always tubes); rest are backlit boxes
					var style := 0.0 if sign_rng.randf() < 0.75 else 1.0
					var flicker := 0.0
					if sign_rng.randf() < 0.05:
						flicker = sign_rng.randf_range(0.15, 0.95)
					rec.signs.append({"ss": ss, "sy": sy, "w": draw_w, "h": draw_h,
						"vertical": vertical, "cell": cell_idx, "style": style, "flicker": flicker, "col": col})
				road_records[side].append(rec)
				if String(fix.kind) != "keep" or dropped:
					var fixed := false
					if dropped:
						var fill := _find_main_filler(s_layout, w_orig, d_face, dirx, side, depth_orig, h, 0.2)
						fixed = _spawn_main_filler(fill, building_items)
					var acts: String = String(fix.kind)
					var amt := 0.0
					if acts == "depth":
						amt = depth_orig - depth
					elif acts == "width":
						amt = w_orig - w
					elif acts == "push":
						amt = float(fix.shift)
					clearance_log.append({"map": route.id, "kind": "main", "side": side,
						"s": s_layout, "s_end": s_layout + w_orig, "w": w_orig, "depth": depth_orig, "h": h,
						"action": acts, "amount": amt, "filled": fixed})
				s += w_orig

	# side-street arm buildings: shop-front rows flanking the arm + a closing block at the end
	for arm_i in _arm_spots.size():
		var arm: Dictionary = _arm_spots[arm_i]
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
				var arm_xf := Transform3D(ab * Basis.from_scale(Vector3(bdep, bh, blen)), Vector3(arm.x + atx * mt + anx * lat, abase + bh * 0.5, arm.z + atz * mt + anz * lat))
				var bcol := _palette_color(fposmod(br * 7.31, 1.0), 0.76 + (br - 0.5) * 0.5)
				var keep_box := true
				var filled_a := false
				var fix_a := {"kind": "keep"}
				var shape_a := _shape_of_xf(arm_xf)
				if _hit_shape(shape_a):
					var na := Vector2(cos(aa), -sin(aa))
					var out_a: Vector2 = na if sd > 0.0 else -na
					fix_a = _choose_fix(shape_a, false, out_a, 6.0, 4.0, 4.0)
					if String(fix_a.kind) == "depth":
						var ndp := float(fix_a.half) * 2.0
						var lat2: float = sd * (aw * 0.5 + 2.2 + ndp * 0.5)
						arm_xf = Transform3D(ab * Basis.from_scale(Vector3(ndp, bh, blen)), Vector3(arm.x + atx * mt + anx * lat2, abase + bh * 0.5, arm.z + atz * mt + anz * lat2))
					elif String(fix_a.kind) == "push":
						var latp: float = lat + sd * float(fix_a.shift)
						arm_xf = Transform3D(ab * Basis.from_scale(Vector3(bdep, bh, blen)), Vector3(arm.x + atx * mt + anx * latp, abase + bh * 0.5, arm.z + atz * mt + anz * latp))
					elif String(fix_a.kind) == "width":
						var nwlen := float(fix_a.half) * 2.0
						arm_xf = Transform3D(ab * Basis.from_scale(Vector3(bdep, bh, nwlen)), Vector3(arm.x + atx * mt + anx * lat, abase + bh * 0.5, arm.z + atz * mt + anz * lat))
					else:
						keep_box = false
						var fill_a := _find_arm_filler(arm, sd, bt, blen, bdep, bh)
						if not fill_a.is_empty():
							filled_a = true
							var fcol := _palette_color(fposmod(_fill_rng.randf() * 7.31, 1.0), _fill_rng.randf_range(0.65, 0.95))
							building_items.append([arm_s, fill_a.xf, fcol])
							_record_building("arm%d_sd%d_fill_bt%.1f" % [arm_i, int(sd), bt], fill_a.xf)
				if keep_box:
					building_items.append([arm_s, arm_xf, bcol])
					_record_building("arm%d_sd%d_bt%.1f" % [arm_i, int(sd), bt], arm_xf)
				if String(fix_a.kind) != "keep":
					var amt_a := 0.0
					if String(fix_a.kind) == "depth":
						amt_a = bdep - float(fix_a.half) * 2.0
					elif String(fix_a.kind) == "width":
						amt_a = blen - float(fix_a.half) * 2.0
					elif String(fix_a.kind) == "push":
						amt_a = float(fix_a.shift)
					clearance_log.append({"map": route.id, "kind": "arm_row", "arm": arm_i, "arm_s": arm_s,
						"sd": int(sd), "bt": bt, "len": blen, "depth": bdep, "h": bh,
						"action": String(fix_a.kind), "amount": amt_a, "filled": filled_a})
			bt += blen + _rng.randf_range(1.0, 2.5)
		# closing building across the far end of the side street
		var ch := _rng.randf_range(11.0, 22.0)
		var cdep := _rng.randf_range(8.0, 12.0)
		var endt: float = alt + cdep * 0.5 - 1.0
		var close_xf := Transform3D(ab * Basis.from_scale(Vector3(aw + 14.0, ch, cdep)), Vector3(arm.x + atx * endt, abase + ch * 0.5, arm.z + atz * endt))
		var ccol := _palette_color(0.62, 0.92)
		var keep_close := true
		var filled_c := false
		var fix_c := {"kind": "keep"}
		var shape_c := _shape_of_xf(close_xf)
		if _hit_shape(shape_c):
			var out_c := Vector2(sin(aa), cos(aa))
			fix_c = _choose_fix(shape_c, true, out_c, 10.0, 4.0, 4.0)
			if String(fix_c.kind) == "depth":
				var ncd := float(fix_c.half) * 2.0
				var endt2: float = alt + ncd * 0.5 - 1.0
				close_xf = Transform3D(ab * Basis.from_scale(Vector3(aw + 14.0, ch, ncd)), Vector3(arm.x + atx * endt2, abase + ch * 0.5, arm.z + atz * endt2))
			elif String(fix_c.kind) == "width":
				var nwc := float(fix_c.half) * 2.0
				close_xf = Transform3D(ab * Basis.from_scale(Vector3(nwc, ch, cdep)), Vector3(arm.x + atx * endt, abase + ch * 0.5, arm.z + atz * endt))
			elif String(fix_c.kind) == "push":
				var endt3: float = endt + float(fix_c.shift)
				close_xf = Transform3D(ab * Basis.from_scale(Vector3(aw + 14.0, ch, cdep)), Vector3(arm.x + atx * endt3, abase + ch * 0.5, arm.z + atz * endt3))
			else:
				keep_close = false
				var fill_c := _find_close_filler(arm, ch, aw, cdep)
				if not fill_c.is_empty():
					filled_c = true
					building_items.append([arm_s, fill_c.xf, ccol])
					_record_building("arm%d_close_fill" % arm_i, fill_c.xf)
		if keep_close:
			building_items.append([arm_s, close_xf, ccol])
			_record_building("arm%d_close" % arm_i, close_xf)
		if String(fix_c.kind) != "keep":
			var amt_c := 0.0
			if String(fix_c.kind) == "depth":
				amt_c = cdep - float(fix_c.half) * 2.0
			elif String(fix_c.kind) == "width":
				amt_c = aw + 14.0 - float(fix_c.half) * 2.0
			elif String(fix_c.kind) == "push":
				amt_c = float(fix_c.shift)
			clearance_log.append({"map": route.id, "kind": "arm_close", "arm": arm_i, "arm_s": arm_s,
				"len": cdep, "h": ch, "action": String(fix_c.kind), "amount": amt_c, "filled": filled_c})

	# choose the neon buildings (clusters 2-4 with dark gaps, denser on commercial stretches)
	_assign_neon_buildings(road_records)
	for side in 2:
		for rec in road_records[side]:
			var idx: int = int(rec.item_idx)
			if idx < 0:
				continue
			var custom := Color(0.0, 0.0, 0.0, 0.0)
			if bool(rec.neon):
				var ncol: Color = rec.neon_col
				# alpha encodes ledge code + 1, plus 0.5 when the front face is local +X (right side)
				var front_frac := 0.5 if int(rec.side) == 1 else 0.0
				custom = Color(ncol.r, ncol.g, ncol.b, float(rec.ledge_code) + 1.0 + front_frac)
			building_items[idx][3] = custom
			var tone: Color = building_items[idx][2]
			tone.a = _wall_lamp(building_items[idx][1], float(rec.s_mid), side)
			building_items[idx][2] = tone
	_queue_building_signs(road_records)

	var bmesh := BoxMesh.new()
	bmesh.size = Vector3(1.0, 1.0, 1.0)
	bmesh.material = facade_mat
	_chunked_multimesh(bmesh, building_items, "Buildings", true, 0.0, true, true)
	_build_facade_kit(facade_specs)


## Weighted neon-building colour picker: magenta-pink, violet, cyan-teal, amber, a little electric
## blue. `prev_cat` (or -1) keeps neighbours visually different.
func _pick_neon_color(rng: RandomNumberGenerator, prev_cat: int) -> Array:
	for attempt in 8:
		var r := rng.randf()
		var acc := 0.0
		var cat := 0
		for ci in NEON_BUILDING_WEIGHTS.size():
			acc += NEON_BUILDING_WEIGHTS[ci]
			if r <= acc:
				cat = ci
				break
		if cat == prev_cat:
			continue
		var variants: Array = NEON_BUILDING_COLORS[cat]
		var base: Color = variants[rng.randi() % variants.size()]
		var k := rng.randf_range(0.92, 1.0)
		return [Color(base.r * k, base.g * k, base.b * k), cat]
	var c2 := (prev_cat + 1) % NEON_BUILDING_COLORS.size()
	var v2: Array = NEON_BUILDING_COLORS[c2]
	return [v2[0], c2]


## 0..1 commercial factor along the route: clusters of side streets, bazaar bulb strings, named
## markets and the busy start stretch are denser than quiet residential runs.
func _commercial_density(s: float) -> float:
	var dens := 0.30 if route.id != "city" else 0.55
	var near_arms := 0
	for arm in _arm_spots:
		if absf(float(arm.s) - s) < 85.0:
			near_arms += 1
	dens = maxf(dens, clampf(float(near_arms) / 4.0, 0.0, 1.0) * 0.92)
	for b in route.bulbs:
		if s > float(b) - 30.0 and s < float(b) + 75.0:
			dens = maxf(dens, 0.85)
	if not route.places.is_empty():
		for pl in route.places:
			var nm := String(pl[1]) + " " + String(pl[2])
			if nm.contains("MARKET") or nm.contains("BAZAAR") or nm.contains("CHOWK"):
				if absf(float(pl[0]) - s) < 170.0:
					dens = maxf(dens, 0.82)
	if route.id == "rahbar" and s < 420.0:
		dens = maxf(dens, 0.88)
	return clampf(dens, 0.0, 1.0)


## Assigns about 45% of road-facing buildings as neon buildings, in clusters of 2-4 with at least
## one dark building between clusters. One colour per building, neighbours differ.
func _assign_neon_buildings(road_records: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 919283
	var total := 0
	var neon_count := 0
	var clusters := 0
	for side in 2:
		var recs: Array = road_records[side]
		var n := recs.size()
		total += n
		var i := 0
		var prev_cat := -1
		while i < n:
			var dens := _commercial_density(float(recs[i].s_mid))
			var p_start := lerpf(0.28, 0.74, dens)
			if i + 1 < n and rng.randf() < p_start:
				var max_size := 4 if dens > 0.55 else 3
				if i + max_size > n:
					max_size = n - i
				var csize := rng.randi_range(2, max_size)
				clusters += 1
				for j in csize:
					var rec: Dictionary = recs[i + j]
					var picked := _pick_neon_color(rng, prev_cat)
					var col: Color = picked[0]
					prev_cat = int(picked[1])
					rec["neon"] = true
					rec["neon_col"] = col
					var h: float = rec.h
					var floor_count := 0
					while WINDOW_BOTTOM + float(floor_count) * WINDOW_H <= 0.2 + h - 0.06:
						floor_count += 1
					var valid_codes: Array = [0]
					if floor_count >= 2:
						valid_codes.append(1)
					if floor_count >= 3:
						valid_codes.append(2)
					if floor_count >= 4:
						valid_codes.append(3)
						valid_codes.append(4)
					var code: int = int(valid_codes[rng.randi() % valid_codes.size()])
					rec["ledge_code"] = code
					var spec: Dictionary = rec.spec
					spec["neon"] = true
					spec["neon_col"] = col
					spec["ledge_code"] = code
					if not bool(rec.get("dropped", false)):
						_neon_spots.append({"s": float(rec.s_mid), "s0": float(rec.s), "s1": float(rec.s) + float(rec.w),
							"side": side, "color": col})
						neon_count += 1
				i += csize
				i += (rng.randi_range(1, 3) if dens > 0.55 else rng.randi_range(1, 4))
			else:
				i += 1
	print("city neon: %d/%d road-facing buildings (%.1f%%), %d clusters, %d spill spots" % [
		neon_count, total, 100.0 * float(neon_count) / maxf(1.0, float(total)), clusters, _neon_spots.size()])


## Builds horizontal facade sign quads and queues vertical signs as double-sided blade candidates.
func _queue_building_signs(road_records: Array) -> void:
	for side in 2:
		for rec in road_records[side]:
			if bool(rec.get("dropped", false)):
				continue
			_queue_sign_record(rec)
	for rec in _filler_records:
		_queue_sign_record(rec)


func _queue_sign_record(rec: Dictionary) -> void:
	var side: int = int(rec.side)
	var is_neon: bool = bool(rec.neon)
	var neon_col: Color = rec.neon_col
	var d_face: float = rec.d_face
	var dirx: float = rec.dirx
	var has_blade := false
	for sd in rec.signs:
		var sign_col: Color = neon_col if is_neon else sd.col
		if bool(sd.vertical):
			if not has_blade:
				has_blade = true
				_pending_blades.append({"rec": rec, "sign": sd, "color": sign_col})
			continue
		var ss: float = sd.ss
		var sy: float = sd.sy
		var draw_w: float = sd.w
		var draw_h: float = sd.h
		var x_axis: Vector3
		var z_axis: Vector3
		var origin: Vector3
		if bool(rec.get("fixed", false)):
			# moved / reshaped building: place the sign exactly on its final front plane
			var spec: Dictionary = rec.spec
			x_axis = spec.basis.x
			z_axis = spec.basis.z
			var u_along: float = (ss - float(rec.s_mid)) * (1.0 if side == 0 else -1.0)
			origin = spec.origin + x_axis * u_along + z_axis * 0.09 + Vector3(0.0, sy, 0.0)
		else:
			var sfr := route.frame_at(ss, d_face - dirx * 0.09)
			origin = Vector3(sfr.x, 0.2 + sy, sfr.z)
			var A: float = sfr.a
			var T := Vector3(sin(A), 0.0, cos(A))
			x_axis = T if side == 0 else -T
			z_axis = x_axis.cross(Vector3.UP)
		var item := [ss, Transform3D(Basis(x_axis * draw_w, Vector3.UP * draw_h, z_axis), origin),
			sign_col, Color(float(sd.cell), float(sd.style), float(sd.flicker), 0.0)]
		var spot_col := sign_col
		var near := _neon_near_color(ss, side, 5.0)
		if near.a > 0.0:
			spot_col = near
		var spot := {"s": ss, "pos": Vector3(origin.x, clampf(origin.y, 3.4, 5.6), origin.z) + z_axis * 0.8,
			"color": spot_col}
		_pending_facade_signs.append({"side": side, "sd": sd, "item": item, "spot": spot})


func _neon_near_color(s: float, side: int, margin: float) -> Color:
	var best := Color(0.0, 0.0, 0.0, 0.0)
	var best_d := 1e9
	for ns in _neon_spots:
		if int(ns.side) != side:
			continue
		var d := 0.0
		if s < float(ns.s0):
			d = float(ns.s0) - s
		elif s > float(ns.s1):
			d = s - float(ns.s1)
		if d <= margin and d < best_d:
			best_d = d
			best = ns.color
	return best


func _blade_is_clear(s_b: float, side: int) -> bool:
	for t in _tree_spots:
		if int(t[1]) == side and absf(s_b - float(t[0])) < 4.5:
			return false
	for c in _cart_spots:
		var cs := 0 if float(c[1]) > 0.0 else 1
		if cs == side and absf(s_b - float(c[0])) < 4.0:
			return false
	for rs in _road_sign_spots:
		var rside := int(rs[1])
		var match_side := rside == 0 or (rside < 0 and side == 1) or (rside > 0 and side == 0)
		if match_side and absf(s_b - float(rs[0])) < 4.5:
			return false
	for b in route.bulbs:
		for k in 6:
			if absf(s_b - (float(b) + float(k) * 9.0)) < 2.4:
				return false
	var ls := LAMP_FIRST_S
	while ls < route.L - 10.0:
		if route.height_at(ls) > -0.05 and absf(s_b - ls) < 2.2:
			return false
		ls += LAMP_SPACING
	for hlt in route.halts:
		if side == 0 and absf(s_b - float(hlt)) < 4.5:
			return false
	for lt in route.lights:
		if absf(s_b - float(lt)) < 2.4:
			return false
	return true


## Places vertical signs as tall, double-sided blades sticking out over the pavement (1.0-1.4 m
## wide, 5-9 m tall, bottom edge >= 3.5 m up), clear of lamps, trees, bulbs, carts and road signs.
func _add_blade_if_clear(rec: Dictionary, sd: Dictionary, col: Color, rng: RandomNumberGenerator) -> void:
	var spec: Dictionary = rec.spec
	var w: float = rec.w
	var h: float = rec.h
	var s_mid: float = rec.s_mid
	var side: int = int(rec.side)
	var origin: Vector3 = spec.origin
	var along: Vector3 = spec.basis.x
	var outward: Vector3 = spec.basis.z
	var fr0 := route.frame_at(s_mid, 0.0)
	var T0 := Vector3(sin(fr0.a), 0.0, cos(fr0.a))
	var along_sign := 1.0 if along.dot(T0) >= 0.0 else -1.0
	var u_lo := -(w * 0.5 - 0.75)
	var u_hi := w * 0.5 - 0.75
	if u_hi < u_lo:
		return
	var u_pref := clampf((float(sd.ss) - s_mid) * along_sign, u_lo, u_hi)
	# horizontal signs on this same facade: along-facade centre and half width
	var h_intervals: Array = []
	for sd2 in rec.signs:
		if bool(sd2.vertical):
			continue
		var u2 := (float(sd2.ss) - s_mid) * along_sign
		h_intervals.append([u2, float(sd2.w) * 0.5, sd2])
	var valid: Array = []
	var u := u_lo
	while u <= u_hi + 0.001:
		if _blade_is_clear(s_mid + along_sign * u, side):
			valid.append(u)
		u += 0.5
	if valid.is_empty():
		return
	var clear_span := 2.2 # visual clearance between a blade edge and its own horizontal sign
	var best_u := 0.0
	var found_clear := false
	var best_clear_d := 1e9
	for uv in valid:
		var ok := true
		for hi in h_intervals:
			if absf(float(uv) - float(hi[0])) < float(hi[1]) + clear_span:
				ok = false
				break
		if ok and absf(float(uv) - u_pref) < best_clear_d:
			best_clear_d = absf(float(uv) - u_pref)
			best_u = float(uv)
			found_clear = true
	if not found_clear:
		# no room to move the blade clear of its horizontal sign: keep the blade and skip the
		# overlapping horizontal sign(s) instead
		var best_d := 1e9
		for uv in valid:
			if absf(float(uv) - u_pref) < best_d:
				best_d = absf(float(uv) - u_pref)
				best_u = float(uv)
		for hi in h_intervals:
			if absf(best_u - float(hi[0])) < float(hi[1]) + clear_span:
				var hsd: Dictionary = hi[2]
				hsd["skip"] = true
	var width := rng.randf_range(1.0, 1.4)
	var bottom := 3.72 + rng.randf_range(0.0, 0.5)
	var avail := 0.2 + h - 0.28 - bottom
	if avail < 5.0:
		return
	var bh := rng.randf_range(5.0, minf(9.0, avail))
	var p := Vector3(origin.x, bottom + bh * 0.5, origin.z) + along * best_u + outward * (0.15 + width * 0.5)
	var z_axis := outward.cross(Vector3.UP)
	var xf := Transform3D(Basis(outward * width, Vector3.UP * bh, z_axis), p)
	var s_pos := s_mid + along_sign * best_u
	_pending_sign_items.append([s_pos, xf, col, Color(float(sd.cell), 0.0, float(sd.flicker), 1.0)])
	var spot_col := col
	var near := _neon_near_color(s_pos, side, 4.0)
	if near.a > 0.0:
		spot_col = near
	_sign_spots.append({"s": s_pos, "pos": Vector3(p.x, clampf(bottom + 1.0, 3.5, 5.6), p.z), "color": spot_col})


## Called after furniture (trees/carts/road signs) is built so blade signs can avoid them and
## avoid covering their own building's horizontal sign.
func _build_final_signs() -> void:
	var blade_rng := RandomNumberGenerator.new()
	blade_rng.seed = 884421
	for cand in _pending_blades:
		_add_blade_if_clear(cand.rec, cand.sign, cand.color, blade_rng)
	for pf in _pending_facade_signs:
		var fsd: Dictionary = pf.sd
		if bool(fsd.get("skip", false)):
			continue
		_pending_sign_items.append(pf.item)
		_sign_spots.append(pf.spot)
	var sign_shader := ShaderMaterial.new()
	sign_shader.shader = load("res://shaders/sign.gdshader")
	sign_shader.set_shader_parameter("boost", 2.8)
	var sign_tex := load(SIGN_ATLAS_PATH) as Texture2D
	if sign_tex != null:
		sign_shader.set_shader_parameter("atlas", sign_tex)
	var smesh := QuadMesh.new()
	smesh.size = Vector2(1.0, 1.0)
	smesh.material = sign_shader
	_chunked_multimesh(smesh, _pending_sign_items, "NeonSigns", true, 0.0, false, true)
	_sign_spots.sort_custom(func(a, b): return a.s < b.s)


func _signs_overlap(a_ss: float, a_sy: float, a_w: float, a_h: float, b: Dictionary) -> bool:
	return absf(a_ss - float(b["ss"])) < (a_w + float(b["w"])) * 0.5 + 0.15 \
		and absf(a_sy - float(b["sy"])) < (a_h + float(b["h"])) * 0.5 + 0.15


## Keeps each sign inside its building face and clear of shop bays / roof and of the other sign
## on the same building. All _rng values are already drawn by the caller; this only adjusts the
## derived rectangle (shrinking only if the building has no free slot).
func _resolve_sign_placement(ss: float, sy: float, draw_w: float, draw_h: float, s: float, w: float,
		h: float, max_w: float, max_h: float, placed: Array) -> Array:
	var aspect := draw_w / maxf(draw_h, 0.001)
	var left_lim := s + 0.12
	var right_lim := s + w - 0.12
	var bot_lim := 3.25
	var top_lim := h - 0.10
	ss = clampf(ss, left_lim + draw_w * 0.5, right_lim - draw_w * 0.5)
	sy = clampf(sy, bot_lim + draw_h * 0.5, maxf(bot_lim + draw_h * 0.5, top_lim - draw_h * 0.5))
	for p in placed:
		if not _signs_overlap(ss, sy, draw_w, draw_h, p):
			continue
		var pw: float = p["w"]
		var ph: float = p["h"]
		var pss: float = p["ss"]
		var psy: float = p["sy"]
		var gap := 0.16
		var best_scale := 0.55 # below this a tiny sign is worse than a tight fit
		var best := [ss, sy, draw_w, draw_h]
		# try stacking above / below first (keeps the full widened sign width)
		var above := top_lim - (psy + ph * 0.5 + gap)
		if above > 0.3:
			var nh := minf(draw_h, above)
			var nw := nh * aspect
			if nw <= max_w:
				var sc := nw / draw_w
				if sc > best_scale:
					best_scale = sc
					best = [ss, psy + ph * 0.5 + gap + nh * 0.5, nw, nh]
		var below := (psy - ph * 0.5 - gap) - bot_lim
		if below > 0.3:
			var nh := minf(draw_h, below)
			var nw := nh * aspect
			if nw <= max_w:
				var sc := nw / draw_w
				if sc > best_scale:
					best_scale = sc
					best = [ss, psy - ph * 0.5 - gap - nh * 0.5, nw, nh]
		# otherwise try beside it on the same band
		var right := right_lim - (pss + pw * 0.5 + gap)
		if right > 0.3:
			var nw := minf(draw_w, right)
			var nh := nw / aspect
			if nh <= max_h and nh <= top_lim - bot_lim:
				var sc := nw / draw_w
				if sc > best_scale:
					best_scale = sc
					var ny := clampf(sy, bot_lim + nh * 0.5, maxf(bot_lim + nh * 0.5, top_lim - nh * 0.5))
					best = [pss + pw * 0.5 + gap + nw * 0.5, ny, nw, nh]
		var left := (pss - pw * 0.5 - gap) - left_lim
		if left > 0.3:
			var nw := minf(draw_w, left)
			var nh := nw / aspect
			if nh <= max_h and nh <= top_lim - bot_lim:
				var sc := nw / draw_w
				if sc > best_scale:
					best_scale = sc
					var ny := clampf(sy, bot_lim + nh * 0.5, maxf(bot_lim + nh * 0.5, top_lim - nh * 0.5))
					best = [pss - pw * 0.5 - gap - nw * 0.5, ny, nw, nh]
		ss = float(best[0])
		sy = float(best[1])
		draw_w = float(best[2])
		draw_h = float(best[3])
	return [ss, sy, draw_w, draw_h]


# ============================================================ facade kit (instanced modules on road-facing sides)

func _make_facade_spec(route_s: float, box_xf: Transform3D, outward_local: Vector3, width: float,
		height: float, depth: float, base_y: float) -> Dictionary:
	var rot := box_xf.basis.orthonormalized()
	var outward := (rot * outward_local).normalized()
	outward.y = 0.0
	outward = outward.normalized()
	var along := Vector3.UP.cross(outward).normalized()
	var origin := Vector3(box_xf.origin.x + outward.x * depth * 0.5, base_y, box_xf.origin.z + outward.z * depth * 0.5)
	# shader's horizontal coordinate: along_dir = (-flat_n.y, flat_n.x) for flat_n = outward.xz
	var along_center := origin.x * (-outward.z) + origin.z * outward.x
	return {
		"s": route_s, "origin": origin, "basis": Basis(along, Vector3.UP, outward),
		"along_center": along_center, "w": width, "h": height, "depth": depth,
	}


func _kit_material(roughness: float, metallic := 0.0, double_sided := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color.WHITE
	m.vertex_color_use_as_albedo = true
	m.roughness = roughness
	m.metallic = metallic
	if double_sided:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _kit_begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


func _kit_commit(st: SurfaceTool, mat: Material) -> ArrayMesh:
	var mesh := st.commit() as ArrayMesh
	mesh.surface_set_material(0, mat)
	return mesh


func _st_box(st: SurfaceTool, center: Vector3, size: Vector3, rot := Basis.IDENTITY) -> void:
	var h := size * 0.5
	var px := rot * Vector3(h.x, 0.0, 0.0)
	var py := rot * Vector3(0.0, h.y, 0.0)
	var pz := rot * Vector3(0.0, 0.0, h.z)
	var nx := rot * Vector3.RIGHT
	var ny := rot * Vector3.UP
	var nz := rot * Vector3.BACK
	_st_quad(st, center - px + py + pz, center + px + py + pz, center + px - py + pz, center - px - py + pz, nz)
	_st_quad(st, center + px + py - pz, center - px + py - pz, center - px - py - pz, center + px - py - pz, -nz)
	_st_quad(st, center + px + py + pz, center + px + py - pz, center + px - py - pz, center + px - py + pz, nx)
	_st_quad(st, center - px + py - pz, center - px + py + pz, center - px - py + pz, center - px - py - pz, -nx)
	_st_quad(st, center - px + py - pz, center + px + py - pz, center + px + py + pz, center - px + py + pz, ny)
	_st_quad(st, center - px - py + pz, center + px - py + pz, center + px - py - pz, center - px - py - pz, -ny)


func _st_cylinder_y(st: SurfaceTool, base: Vector3, r_bottom: float, r_top: float, height: float, segs: int) -> void:
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var am := (a0 + a1) * 0.5
		var b0 := base + Vector3(cos(a0) * r_bottom, 0.0, sin(a0) * r_bottom)
		var b1 := base + Vector3(cos(a1) * r_bottom, 0.0, sin(a1) * r_bottom)
		var t0 := base + Vector3(cos(a0) * r_top, height, sin(a0) * r_top)
		var t1 := base + Vector3(cos(a1) * r_top, height, sin(a1) * r_top)
		var n := Vector3(cos(am), (r_bottom - r_top) / maxf(height, 0.001), sin(am)).normalized()
		_st_quad(st, b0, b1, t1, t0, n)
		var tc := base + Vector3(0.0, height, 0.0)
		_st_tri(st, tc, t1, t0, Vector3.UP)


func _st_tri(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, normal: Vector3) -> void:
	for p in [p0, p1, p2]:
		st.set_normal(normal)
		st.add_vertex(p)


func _st_quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, normal: Vector3) -> void:
	for p in [p0, p1, p2, p0, p2, p3]:
		st.set_normal(normal)
		st.add_vertex(p)


func _kit_xf(face: Transform3D, pos: Vector3, scale: Vector3, rot := Basis.IDENTITY) -> Transform3D:
	return Transform3D(face.basis * rot * Basis.from_scale(scale), face * pos)


func _vary_color(base: Color, rng: RandomNumberGenerator, amount: float) -> Color:
	var k := 1.0 + rng.randf_range(-amount, amount)
	return Color(clampf(base.r * k, 0.0, 1.0), clampf(base.g * k, 0.0, 1.0), clampf(base.b * k, 0.0, 1.0), 1.0)


func _kit_color(palette: Array[Color], rng: RandomNumberGenerator, amount := 0.08) -> Color:
	return _vary_color(palette[rng.randi() % palette.size()], rng, amount)


func _make_ledge_mesh() -> ArrayMesh:
	# 24 tris: stepped string course, unit length along x, wall plane z = 0
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, -0.02, 0.045), Vector3(1.0, 0.12, 0.09))
	_st_box(st, Vector3(0.0, 0.055, 0.050), Vector3(1.0, 0.05, 0.10))
	return _kit_commit(st, _kit_material(0.82))


func _make_parapet_mesh() -> ArrayMesh:
	# 24 tris: roof parapet wall + coping cap, unit length along x, origin at roof edge
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, 0.22, -0.02), Vector3(1.0, 0.44, 0.20))
	_st_box(st, Vector3(0.0, 0.49, -0.01), Vector3(1.0, 0.10, 0.26))
	return _kit_commit(st, _kit_material(0.85))


func _make_balcony_mesh() -> ArrayMesh:
	# 96 tris: slab + top rail + 4 front bars + 2 side rails, real 2.2 m window-bay width
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, -0.06, 0.43), Vector3(2.2, 0.12, 0.86))
	_st_box(st, Vector3(0.0, 0.92, 0.82), Vector3(2.2, 0.06, 0.06))
	for bx in [-0.78, -0.26, 0.26, 0.78]:
		_st_box(st, Vector3(bx, 0.45, 0.82), Vector3(0.05, 0.90, 0.05))
	for sx in [-1.07, 1.07]:
		_st_box(st, Vector3(sx, 0.92, 0.42), Vector3(0.06, 0.06, 0.82))
	return _kit_commit(st, _kit_material(0.78, 0.05))


func _make_ac_mesh() -> ArrayMesh:
	# 48 tris: split-unit body + 2 louvre slats + bottom bracket, real ~0.9 m width
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, 0.0, 0.18), Vector3(0.88, 0.46, 0.34))
	for sy in [-0.09, 0.09]:
		_st_box(st, Vector3(0.0, sy, 0.36), Vector3(0.74, 0.055, 0.04))
	_st_box(st, Vector3(0.0, -0.27, 0.16), Vector3(0.78, 0.08, 0.30))
	return _kit_commit(st, _kit_material(0.60, 0.15))


func _make_shutter_mesh() -> ArrayMesh:
	# 84 tris: roller shutter slab + 4 ribs + top housing + bottom rail, real 2.95 m width
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, 1.125, 0.03), Vector3(2.95, 2.25, 0.06))
	for sy in [0.32, 0.86, 1.40, 1.94]:
		_st_box(st, Vector3(0.0, sy, 0.08), Vector3(2.83, 0.12, 0.04))
	_st_box(st, Vector3(0.0, 2.20, 0.09), Vector3(3.0, 0.18, 0.18))
	_st_box(st, Vector3(0.0, 0.10, 0.075), Vector3(2.89, 0.12, 0.05))
	return _kit_commit(st, _kit_material(0.55, 0.25))


func _make_awning_mesh() -> ArrayMesh:
	# 6 tris: sloped fabric awning + hanging valance + 2 side gussets, real 2.9 m width
	var st := _kit_begin()
	var n_top := Vector3(0.0, 0.94, 0.34).normalized()
	_st_quad(st, Vector3(-1.45, 0.0, 0.0), Vector3(1.45, 0.0, 0.0), Vector3(1.45, -0.36, 1.0), Vector3(-1.45, -0.36, 1.0), n_top)
	_st_quad(st, Vector3(-1.45, -0.36, 1.0), Vector3(1.45, -0.36, 1.0), Vector3(1.45, -0.56, 1.0), Vector3(-1.45, -0.56, 1.0), Vector3(0, 0, 1))
	_st_tri(st, Vector3(-1.45, 0.0, 0.0), Vector3(-1.45, -0.36, 1.0), Vector3(-1.45, -0.36, 0.0), Vector3(-1, 0, 0))
	_st_tri(st, Vector3(1.45, 0.0, 0.0), Vector3(1.45, -0.36, 0.0), Vector3(1.45, -0.36, 1.0), Vector3(1, 0, 0))
	return _kit_commit(st, _kit_material(0.94, 0.0, true))


func _make_tank_mesh() -> ArrayMesh:
	# 36 tris: 8-sided rooftop tank on a plinth, origin at roof
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, 0.12, 0.0), Vector3(0.86, 0.24, 0.86))
	_st_cylinder_y(st, Vector3(0.0, 0.25, 0.0), 0.50, 0.55, 1.05, 8)
	return _kit_commit(st, _kit_material(0.68, 0.05))


func _make_dish_mesh() -> ArrayMesh:
	# 46 tris: shallow 10-segment dish, tilted feed arm, pole and base plate
	var st := _kit_begin()
	var tilt := Basis(Vector3.RIGHT, -0.48)
	var axis := (tilt * Vector3(0, 0, 1)).normalized()
	var c := Vector3(0.0, 0.64, 0.0)
	var apex := c - axis * 0.10
	var segs := 10
	var radius := 0.38
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var p0 := c + tilt * Vector3(cos(a0) * radius, sin(a0) * radius, 0.0)
		var p1 := c + tilt * Vector3(cos(a1) * radius, sin(a1) * radius, 0.0)
		_st_tri(st, apex, p1, p0, axis)
	_st_box(st, Vector3(0.0, 0.27, 0.0), Vector3(0.09, 0.54, 0.09))
	_st_box(st, Vector3(0.0, 0.03, 0.0), Vector3(0.36, 0.06, 0.36))
	_st_box(st, c + axis * 0.16, Vector3(0.05, 0.05, 0.34), tilt)
	return _kit_commit(st, _kit_material(0.42, 0.30, true))


func _make_cable_mesh() -> ArrayMesh:
	# 48 tris: three sagging wire ribbons, unit span along x, sag = -1 at the middle
	var st := _kit_begin()
	var segs := 8
	var half_thick := 0.04
	for wire in 3:
		var zoff := 0.035 + float(wire) * 0.035
		var sag_scale := 1.0 - float(wire) * 0.12
		for i in segs:
			var x0 := -0.5 + float(i) / float(segs)
			var x1 := -0.5 + float(i + 1) / float(segs)
			var y0 := -sag_scale * (1.0 - (2.0 * x0) * (2.0 * x0))
			var y1 := -sag_scale * (1.0 - (2.0 * x1) * (2.0 * x1))
			_st_quad(st,
				Vector3(x0, y0 - half_thick, zoff), Vector3(x0, y0 + half_thick, zoff),
				Vector3(x1, y1 + half_thick, zoff), Vector3(x1, y1 - half_thick, zoff), Vector3(0, 0, 1))
	return _kit_commit(st, _kit_material(0.9, 0.0, true))


func _st_quad_n(st: SurfaceTool, p0: Vector3, n0: Vector3, p1: Vector3, n1: Vector3,
		p2: Vector3, n2: Vector3, p3: Vector3, n3: Vector3) -> void:
	for item in [[p0, n0], [p1, n1], [p2, n2], [p0, n0], [p2, n2], [p3, n3]]:
		st.set_normal(item[1])
		st.add_vertex(item[0])


func _make_neon_trim_mesh() -> ArrayMesh:
	# 16 tris: octagonal neon tube along x, unit length, ~7.6 cm diameter, smooth radial normals
	# so the shader gives a saturated coloured rim, hot centre and a bloom halo.
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/neon_trim.gdshader")
	mat.set_shader_parameter("boost", 1.30)
	var st := _kit_begin()
	var r := 0.040
	var segs := 8
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var n0 := Vector3(0.0, cos(a0), sin(a0))
		var n1 := Vector3(0.0, cos(a1), sin(a1))
		var p00 := Vector3(-0.5, n0.y * r, n0.z * r)
		var p01 := Vector3(0.5, n0.y * r, n0.z * r)
		var p10 := Vector3(-0.5, n1.y * r, n1.z * r)
		var p11 := Vector3(0.5, n1.y * r, n1.z * r)
		_st_quad_n(st, p00, n0, p10, n1, p11, n1, p01, n0)
	# end caps (small; visible on free tube ends over corners)
	for xe in [-0.5, 0.5]:
		var nx := Vector3(-1.0 if xe < 0.0 else 1.0, 0.0, 0.0)
		for i in segs:
			var a0 := TAU * float(i) / float(segs)
			var a1 := TAU * float(i + 1) / float(segs)
			var c := Vector3(xe, 0.0, 0.0)
			var q0 := Vector3(xe, cos(a0) * r, sin(a0) * r)
			var q1 := Vector3(xe, cos(a1) * r, sin(a1) * r)
			_st_tri(st, c, q0, q1, nx)
	return _kit_commit(st, mat)


func _plan_neon_trims(spec: Dictionary, rng: RandomNumberGenerator, items: Dictionary) -> void:
	var s: float = spec.s
	var w: float = spec.w
	var h: float = spec.h
	var origin: Vector3 = spec.origin
	var base_y := origin.y
	var face := Transform3D(spec.basis, origin)
	var floor_count := 0
	while WINDOW_BOTTOM + float(floor_count) * WINDOW_H <= base_y + h - 0.06:
		floor_count += 1
	if bool(spec.get("neon", false)):
		# neon building: roof edge + both vertical front corners + 1-2 floor-grid ledges
		var col: Color = spec.neon_col
		var code: int = int(spec.get("ledge_code", 0))
		items["FacadeNeonTrims"].append([s,
			_kit_xf(face, Vector3(0.0, h + ROOF_TUBE_OFF, TUBE_Z), Vector3(maxf(w - 0.16, 0.5), 1.0, 1.0)),
			col])
		var top_local := h + ROOF_TUBE_OFF
		var v_len := maxf(top_local - 0.08, 0.5)
		var rot_z := Basis(Vector3.BACK, PI * 0.5)
		for cx_sign in [-1.0, 1.0]:
			items["FacadeNeonTrims"].append([s,
				_kit_xf(face, Vector3(cx_sign * (w * 0.5 - 0.085), 0.08 + v_len * 0.5, TUBE_Z),
					Vector3(v_len, 1.0, 1.0), rot_z),
				col])
		var rows: Array = []
		if code == 0:
			rows = [0]
		elif code == 1:
			rows = [1]
		elif code == 2:
			rows = [0, 2]
		elif code == 3:
			rows = [0, 3]
		else:
			rows = [1, 3]
		for row in rows:
			if int(row) < floor_count:
				var ly := WINDOW_BOTTOM + float(row) * WINDOW_H - base_y - 0.015
				items["FacadeNeonTrims"].append([s,
					_kit_xf(face, Vector3(0.0, ly, TUBE_Z - 0.01), Vector3(maxf(w - 0.18, 0.5), 1.0, 1.0)),
					col])
		return
	# ordinary buildings: a sparse single-colour trim on some roof edges / ledges
	var roof_want := rng.randf() < 0.16
	var ledge_want := rng.randf() < 0.12 and floor_count > 0
	if not roof_want and not ledge_want:
		return
	var picked := _pick_neon_color(rng, -1)
	var trim_col: Color = picked[0]
	if roof_want:
		items["FacadeNeonTrims"].append([s,
			_kit_xf(face, Vector3(0.0, h + ROOF_TUBE_OFF, TUBE_Z), Vector3(maxf(w - 0.14, 0.5), 1.0, 1.0)),
			trim_col])
	if ledge_want:
		var k := rng.randi_range(0, floor_count - 1)
		var floor_world := WINDOW_BOTTOM + float(k) * WINDOW_H
		items["FacadeNeonTrims"].append([s,
			_kit_xf(face, Vector3(0.0, floor_world - base_y - 0.015, TUBE_Z - 0.01),
				Vector3(maxf(w - 0.18, 0.5), 1.0, 1.0)),
			trim_col])


func _make_jharokha_mesh() -> ArrayMesh:
	# 88 tris: projecting wooden bay window with brackets, sill, eave roof and lattice bars
	var st := _kit_begin()
	_st_box(st, Vector3(0.0, 0.725, 0.36), Vector3(1.35, 1.45, 0.72))
	_st_box(st, Vector3(0.0, 0.05, 0.40), Vector3(1.50, 0.10, 0.80))
	var apex := Vector3(0.0, 2.02, 0.40)
	var c0 := Vector3(-0.82, 1.50, -0.04)
	var c1 := Vector3(0.82, 1.50, -0.04)
	var c2 := Vector3(0.82, 1.50, 0.90)
	var c3 := Vector3(-0.82, 1.50, 0.90)
	_st_tri(st, c2, c3, apex, Vector3(0, 0.7, 0.7).normalized())
	_st_tri(st, c1, c2, apex, Vector3(1, 0.5, 0).normalized())
	_st_tri(st, c0, c1, apex, Vector3(0, 0.7, -0.7).normalized())
	_st_tri(st, c3, c0, apex, Vector3(-1, 0.5, 0).normalized())
	for bx in [-0.48, 0.48]:
		_st_box(st, Vector3(bx, -0.11, 0.28), Vector3(0.16, 0.22, 0.56))
	for mx in [-0.22, 0.22]:
		_st_box(st, Vector3(mx, 0.75, 0.735), Vector3(0.06, 0.95, 0.04))
	_st_box(st, Vector3(0.0, 0.78, 0.735), Vector3(0.72, 0.06, 0.04))
	return _kit_commit(st, _kit_material(0.80, 0.0, true))


func _build_facade_kit(specs: Array) -> void:
	if specs.is_empty() and _filler_specs.is_empty():
		return
	var kit_meshes := {
		"FacadeLedges": _make_ledge_mesh(),
		"FacadeParapets": _make_parapet_mesh(),
		"FacadeBalconies": _make_balcony_mesh(),
		"FacadeACUnits": _make_ac_mesh(),
		"FacadeShutters": _make_shutter_mesh(),
		"FacadeAwnings": _make_awning_mesh(),
		"FacadeWaterTanks": _make_tank_mesh(),
		"FacadeDishes": _make_dish_mesh(),
		"FacadeCables": _make_cable_mesh(),
		"FacadeNeonTrims": _make_neon_trim_mesh(),
	}
	if route.id == "city":
		kit_meshes["FacadeJharokhas"] = _make_jharokha_mesh()
	var kit_items := {}
	var dummy_items := {}
	for key in kit_meshes.keys():
		kit_items[key] = []
		dummy_items[key] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 731905
	for spec in specs:
		if bool(spec.get("dropped", false)):
			_plan_facade_kit(spec, rng, dummy_items)
		elif bool(spec.get("kit_local", false)):
			_plan_facade_kit(spec.rng_orig_spec, rng, dummy_items)
			var lrng := RandomNumberGenerator.new()
			lrng.seed = int(spec.kit_seed)
			_plan_facade_kit(spec, lrng, kit_items)
		else:
			_plan_facade_kit(spec, rng, kit_items)
	if not _filler_specs.is_empty():
		var frng := RandomNumberGenerator.new()
		frng.seed = 731906
		for spec in _filler_specs:
			_plan_facade_kit(spec, frng, kit_items)
	var trim_rng := RandomNumberGenerator.new()
	trim_rng.seed = 550913
	for spec in specs:
		if bool(spec.get("dropped", false)):
			_plan_neon_trims(spec, trim_rng, dummy_items)
		else:
			_plan_neon_trims(spec, trim_rng, kit_items)
	if not _filler_specs.is_empty():
		var ftrim := RandomNumberGenerator.new()
		ftrim.seed = 550914
		for spec in _filler_specs:
			_plan_neon_trims(spec, ftrim, kit_items)
	for key in kit_meshes.keys():
		var items: Array = kit_items[key]
		if items.is_empty():
			continue
		var mesh: Mesh = kit_meshes[key]
		var vis := KIT_VIS_RANGE
		if key == "FacadeNeonTrims":
			vis = 420.0 # building outlines read further down the street
		_chunked_multimesh(mesh, items, key, true, vis, false)


func _plan_facade_kit(spec: Dictionary, rng: RandomNumberGenerator, items: Dictionary) -> void:
	var s: float = spec.s
	var w: float = spec.w
	var h: float = spec.h
	var depth: float = spec.depth
	var origin: Vector3 = spec.origin
	var base_y := origin.y
	var face := Transform3D(spec.basis, origin)
	var along_c: float = spec.along_center
	var is_old_city := route.id == "city"
	var plaster: Color = KIT_PLASTER[rng.randi() % KIT_PLASTER.size()]

	# roof parapet (always) + rooftop furniture near the street edge so it clears the parapet
	items["FacadeParapets"].append([s,
		_kit_xf(face, Vector3(0.0, h, 0.0), Vector3(w + 0.14, rng.randf_range(0.75, 1.0), rng.randf_range(0.9, 1.15))),
		_vary_color(plaster, rng, 0.08)])

	if rng.randf() < 0.55:
		var tx := rng.randf_range(-(w * 0.5 - 0.85), w * 0.5 - 0.85)
		var tmax := minf(1.15, depth - 0.9)
		var tz := -rng.randf_range(0.72, maxf(0.76, tmax))
		items["FacadeWaterTanks"].append([s,
			_kit_xf(face, Vector3(tx, h, tz), Vector3(rng.randf_range(0.9, 1.18), rng.randf_range(0.95, 1.3), rng.randf_range(0.9, 1.18))),
			_kit_color(KIT_TANKS, rng, 0.12)])

	if rng.randf() < 0.42:
		var dx := rng.randf_range(-(w * 0.5 - 0.55), w * 0.5 - 0.55)
		var dmax := minf(0.85, depth - 0.9)
		var dz := -rng.randf_range(0.35, maxf(0.4, dmax))
		var dscale := rng.randf_range(1.0, 1.35)
		items["FacadeDishes"].append([s,
			_kit_xf(face, Vector3(dx, h, dz), Vector3(dscale, dscale, dscale), Basis(Vector3.UP, rng.randf_range(-0.9, 0.9))),
			_kit_color(KIT_DISHES, rng, 0.10)])

	var cable_max := base_y + h - 0.7
	if w >= 6.0 and cable_max > 4.8 and rng.randf() < 0.24:
		var cy_world := rng.randf_range(4.8, minf(9.0, cable_max))
		items["FacadeCables"].append([s,
			_kit_xf(face, Vector3(0.0, cy_world - base_y, 0.0), Vector3(w + rng.randf_range(-0.1, 0.25), rng.randf_range(0.38, 0.72), 1.0)),
			_kit_color(KIT_CABLES, rng, 0.12)])

	# floor ledges on the shader's window-row boundaries
	var floor_count := 0
	while WINDOW_BOTTOM + float(floor_count) * WINDOW_H <= base_y + h - 0.06:
		floor_count += 1
	for k in floor_count:
		var floor_world := WINDOW_BOTTOM + float(k) * WINDOW_H
		items["FacadeLedges"].append([s,
			_kit_xf(face, Vector3(0.0, floor_world - base_y, 0.0), Vector3(w + 0.08, rng.randf_range(0.75, 0.95), rng.randf_range(0.72, 0.88))),
			_vary_color(plaster, rng, 0.08)])

	# upper window columns from the same world-space grid as facade.gdshader
	var window_rows: Array = []
	var row := 0
	while WINDOW_BOTTOM + float(row) * WINDOW_H + 0.74 * WINDOW_H <= base_y + h - 0.12:
		window_rows.append(row)
		row += 1
	var cols: Array = []
	var col_lo := int(floor((along_c - w * 0.5) / WINDOW_W)) - 1
	var col_hi := int(floor((along_c + w * 0.5) / WINDOW_W)) + 1
	for id in range(col_lo, col_hi + 1):
		var u := along_c - (float(id) + 0.5) * WINDOW_W
		if absf(u) <= w * 0.5 - 0.43:
			cols.append([u, id])

	var upper_rows := 0
	for r in window_rows:
		if int(r) >= 1:
			upper_rows += 1
	var balcony_budget := 0
	if upper_rows > 0 and rng.randf() < 0.72:
		balcony_budget = rng.randi_range(1, 3)
	var ac_budget := 0
	if upper_rows > 0 and rng.randf() < 0.85:
		ac_budget = rng.randi_range(1, 4)
	var jharokha_budget := 0
	if is_old_city and upper_rows > 0 and rng.randf() < 0.55:
		jharokha_budget = rng.randi_range(1, 2)

	for r in window_rows:
		var ri := int(r)
		var row_world := WINDOW_BOTTOM + float(ri) * WINDOW_H
		var local_row := row_world - base_y
		if ri < 1:
			continue # keep neon-sign band clear on the lowest window row
		for col in cols:
			var u: float = col[0]
			if jharokha_budget > 0 and absf(u) <= w * 0.5 - 0.72 and local_row + 0.12 + 2.08 <= h + 0.03 and rng.randf() < 0.28:
				items["FacadeJharokhas"].append([s,
					_kit_xf(face, Vector3(u, local_row + 0.12, 0.0), Vector3(rng.randf_range(0.94, 1.08), rng.randf_range(0.88, 1.04), rng.randf_range(0.9, 1.12))),
					_kit_color(KIT_JHAROKHA, rng, 0.08)])
				jharokha_budget -= 1
				continue
			if balcony_budget > 0 and absf(u) <= w * 0.5 - 1.08 and rng.randf() < 0.30:
				items["FacadeBalconies"].append([s,
					_kit_xf(face, Vector3(u, local_row + 0.13, 0.0), Vector3(rng.randf_range(0.95, 1.08), rng.randf_range(0.85, 1.0), rng.randf_range(0.85, 1.0))),
					_kit_color(KIT_BALCONY, rng, 0.08)])
				balcony_budget -= 1
				continue
			if ac_budget > 0 and absf(u) <= w * 0.5 - 0.46 and rng.randf() < 0.26:
				items["FacadeACUnits"].append([s,
					_kit_xf(face, Vector3(u, local_row + 0.235, 0.0), Vector3(rng.randf_range(0.86, 1.0), rng.randf_range(0.9, 1.0), rng.randf_range(0.9, 1.1))),
					_kit_color(KIT_AC, rng, 0.08)])
				ac_budget -= 1

	# street-level shop bays: roller shutters and fabric awnings inside the shader's 7 m bays
	var bays: Array = []
	var bay_lo := int(floor((along_c - w * 0.5) / SHOP_BAY)) - 1
	var bay_hi := int(floor((along_c + w * 0.5) / SHOP_BAY)) + 1
	for bid in range(bay_lo, bay_hi + 1):
		var bu := along_c - (float(bid) + SHOP_CENTER_FRAC) * SHOP_BAY
		if absf(bu) + SHOP_OPEN_HALF + 0.04 <= w * 0.5:
			bays.append(bu)
	var shutter_flags: Array[bool] = []
	var awning_flags: Array[bool] = []
	var any_shop := false
	for i in bays.size():
		var want_s := rng.randf() < 0.43
		var want_a := rng.randf() < 0.40
		shutter_flags.append(want_s)
		awning_flags.append(want_a)
		if want_s or want_a:
			any_shop = true
	if not any_shop and not bays.is_empty():
		if rng.randf() < 0.5:
			shutter_flags[0] = true
		else:
			awning_flags[0] = true
	for i in bays.size():
		var bu: float = bays[i]
		if shutter_flags[i]:
			items["FacadeShutters"].append([s,
				_kit_xf(face, Vector3(bu, 0.62 - base_y, 0.0), Vector3(rng.randf_range(0.96, 1.04), rng.randf_range(0.96, 1.03), rng.randf_range(0.9, 1.15))),
				_kit_color(KIT_SHUTTERS, rng, 0.08)])
		if awning_flags[i]:
			items["FacadeAwnings"].append([s,
				_kit_xf(face, Vector3(bu, 3.24 - base_y, 0.0), Vector3(rng.randf_range(0.94, 1.05), rng.randf_range(0.9, 1.1), rng.randf_range(0.86, 1.08))),
				_kit_color(KIT_AWNINGS, rng, 0.10)])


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
	bar_mesh.material = _concrete_mat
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
	_build_deck()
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
		var fr := route.frame_at(s, pole_d)
		if _clear.overlaps(fr.x, fr.z, Vector2.RIGHT, Vector2(0, 1), 0.2, 0.2, y0, y0 + 7.2, 2):
			continue
		var root := Node3D.new()
		root.name = "TrafficLight%d" % idx
		add_child(root)
		_record_prop("trafficlight", "TrafficLight%d" % idx, fr.x, fr.z, Vector2.RIGHT, Vector2(0, 1), 0.2, 0.2, y0, y0 + 7.2)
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
		var shc := route.frame_at(s, sb + 0.95)
		var sh_ax := Vector2(cos(float(shc.a)), -sin(float(shc.a)))
		var sh_az := Vector2(sin(float(shc.a)), cos(float(shc.a)))
		if _clear.overlaps(shc.x, shc.z, sh_ax, sh_az, 1.35, 3.35, y0 + 0.2, y0 + 3.55, 2):
			continue
		var root := Node3D.new()
		root.name = "BusShelter_%d" % int(s)
		add_child(root)
		_record_prop("shelter", "BusShelter_%d" % int(s), shc.x, shc.z, sh_ax, sh_az, 1.35, 3.35, y0 + 0.2, y0 + 3.55)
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
		_record_prop("gate_pillar", "GatePillar", fp.x, fp.z, Vector2.RIGHT, Vector2(0, 1), 1.4, 1.4, y0, y0 + 9.4)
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
			_record_prop("flyover_pillar", "FlyoverPillar", pp.x, pp.z, Vector2.RIGHT, Vector2(0, 1), 1.3, 1.3, y0, y0 + 9.0)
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


func _emissive_mat(col: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color.BLACK
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## Shaukat Ali Road flyover between the two legs of the U-turn (web buildJunctions / deckPath)
func _build_deck() -> void:
	var path := route.deck_path()
	if path.is_empty():
		return
	var conc := SurfaceTool.new()
	conc.begin(Mesh.PRIMITIVE_TRIANGLES)
	var strip := SurfaceTool.new()
	strip.begin(Mesh.PRIMITIVE_TRIANGLES)
	var at := func(q: Array, d: float, y: float) -> Vector3:
		return Vector3(q[0] + cos(q[2]) * d, q[3] + y, q[1] - sin(q[2]) * d)
	var quad := func(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
		for v in ([a, b, c, a, c, d] if (b - a).cross(c - a).dot(n) < 0.0 else [a, c, b, a, d, c]):
			st.set_normal(n)
			st.add_vertex(v)
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	box.material = _concrete_mat
	var piers: Array = []
	var posts: Array = []
	var heads: Array = []
	for i in range(path.size() - 1):
		var p: Array = path[i]
		var q: Array = path[i + 1]
		var side := Vector3(cos(p[2]), 0.0, -sin(p[2]))
		quad.call(conc, at.call(p, 7.5, 0.0), at.call(p, -7.5, 0.0), at.call(q, -7.5, 0.0), at.call(q, 7.5, 0.0), Vector3.UP)
		quad.call(conc, at.call(p, 7.5, -1.2), at.call(p, -7.5, -1.2), at.call(q, -7.5, -1.2), at.call(q, 7.5, -1.2), Vector3.DOWN)
		for e in [7.5, -7.5]:
			var n: Vector3 = side * signf(e)
			var inner: float = e - 0.3 * signf(e)
			quad.call(conc, at.call(p, e, -1.2), at.call(p, e, 1.0), at.call(q, e, 1.0), at.call(q, e, -1.2), n)
			quad.call(conc, at.call(p, inner, 0.0), at.call(p, inner, 1.0), at.call(q, inner, 1.0), at.call(q, inner, 0.0), -n)
			quad.call(conc, at.call(p, e, 1.0), at.call(p, inner, 1.0), at.call(q, inner, 1.0), at.call(q, e, 1.0), Vector3.UP)
			var o: float = e + 0.04 * signf(e)
			quad.call(strip, at.call(p, o, 0.54), at.call(p, o, 0.66), at.call(q, o, 0.66), at.call(q, o, 0.54), n)
		var basis := Basis(Vector3.UP, p[2])
		var h: float = p[3]
		var ax := Vector2(side.x, side.z)
		# piers every other span, but never on the road the flyover crosses
		if i % 2 == 1 and h > 3.5 and not _clear.overlaps(p[0], p[1], ax, Vector2(-ax.y, ax.x), 1.6, 0.85, 0.0, h, 2, 0.5, _clear.DECK_SRC):
			piers.append(Transform3D(basis * Basis.from_scale(Vector3(3.2, h - 1.2, 1.7)), Vector3(p[0], (h - 1.2) * 0.5, p[1])))
			piers.append(Transform3D(basis * Basis.from_scale(Vector3(9.0, 0.9, 1.9)), Vector3(p[0], h - 1.6, p[1])))
		if i % 3 == 0:
			posts.append(Transform3D(basis * Basis.from_scale(Vector3(0.2, 8.0, 0.2)), Vector3(p[0], h + 4.0, p[1])))
			posts.append(Transform3D(basis * Basis.from_scale(Vector3(5.4, 0.14, 0.14)), Vector3(p[0], h + 7.95, p[1])))
			for e in [2.4, -2.4]:
				heads.append(Transform3D(basis * Basis.from_scale(Vector3(1.0, 0.1, 0.35)), at.call(p, e, 7.85)))
	var lamp := box.duplicate() as BoxMesh
	lamp.material = _emissive_mat(Color(1.0, 0.72, 0.40), 3.0)
	for part in [[conc.commit(), _concrete_mat, "Flyover"], [strip.commit(), _emissive_mat(Color(1.0, 0.70, 0.35), 1.6), "FlyoverEdgeLights"]]:
		var mi := MeshInstance3D.new()
		mi.name = part[2]
		mi.mesh = part[0]
		mi.material_override = part[1]
		add_child(mi)
	for part in [[box, piers + posts, "FlyoverPiers"], [lamp, heads, "FlyoverLamps"]]:
		var mmi := _multimesh(part[0], part[1].size())
		mmi.name = part[2]
		for i in part[1].size():
			mmi.multimesh.set_instance_transform(i, part[1][i])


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
		var pole_hit := false
		for lz in [-2.4, 0.0, 2.4]:
			var fp0 := route.frame_at(ss + float(lz), d_edge)
			if _clear.overlaps(fp0.x, fp0.z, Vector2.RIGHT, Vector2(0, 1), 0.2, 0.2, y0, y0 + 8.8, 2):
				pole_hit = true
				break
		if pole_hit:
			clearance_log.append({"map": route.id, "kind": "prop", "prop": "billboard", "s": ss, "side": side, "action": "drop"})
			s += 330.0 if route.divided else 250.0
			bb_idx += 1
			continue
		var root := Node3D.new()
		root.name = "Billboard%d" % bb_idx
		add_child(root)
		# three concrete poles
		for lz in [-2.4, 0.0, 2.4]:
			var fp := route.frame_at(ss + lz, d_edge)
			_record_prop("billboard_pole", "Billboard%d_pole" % bb_idx, fp.x, fp.z, Vector2.RIGHT, Vector2(0, 1), 0.2, 0.2, y0, y0 + 8.8)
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
	var sand := ShaderMaterial.new()
	sand.shader = load("res://shaders/floodlit.gdshader")
	var sand_dark := sand.duplicate() as ShaderMaterial
	sand_dark.set_shader_parameter("stone", Color(0.4, 0.34, 0.27))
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


func _tree_load_mesh(res_name: String) -> Mesh:
	var path := TREE_MESH_DIR + res_name + ".glb"
	if not ResourceLoader.exists(path):
		return null
	var packed := load(path) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate()
	var mi_list := inst.find_children("*", "MeshInstance3D", true, false)
	var mesh: Mesh = null
	if mi_list.size() > 0:
		mesh = (mi_list[0] as MeshInstance3D).mesh
	inst.free()
	return mesh


## 0 = clear night fill, otherwise tint from the nearest neon building (same side counts more).
func _tree_neon_tint(s: float, side_idx: int) -> Color:
	var best_col := Color(0.0, 0.0, 0.0)
	var best_d := 1e9
	for ns in _neon_spots:
		var d := 0.0
		if s < float(ns.s0):
			d = float(ns.s0) - s
		elif s > float(ns.s1):
			d = s - float(ns.s1)
		if int(ns.side) != side_idx:
			d += 7.0
		if d < best_d:
			best_d = d
			best_col = ns.color
	if best_d >= 20.0:
		return Color(0.0, 0.0, 0.0, 0.0)
	var k := clampf(1.0 - best_d / 20.0, 0.0, 1.0)
	k = k * k * (3.0 - 2.0 * k)
	return Color(best_col.r, best_col.g, best_col.b, k)


## True when a pending blade sign may stand from this tree up to ~15 m ahead along the road on
## the same side: the driver approaching from behind sees the blade through this tree's crown.
func _tree_near_blade_candidate(s: float, side_idx: int) -> bool:
	for cand in _pending_blades:
		var rec: Dictionary = cand.rec
		if int(rec.side) != side_idx:
			continue
		var w: float = rec.w
		var lo := float(rec.s) + 0.75
		var hi := float(rec.s) + w - 0.75
		if hi < lo:
			continue
		# blade may be placed anywhere in [lo, hi]; tree is at or up to 15 m before it
		if hi >= s - 4.0 and lo <= s + 15.0:
			return true
	return false


## Species palette per 100 m route band: usually one primary species, sometimes an accent, so
## species stay natural along the street without multiplying tree draw calls. Separate RNG.
func _tree_band_palette(band: int, map_length: float) -> Dictionary:
	var mid_s := clampf((float(band) + 0.5) * TREE_BAND_LEN, 0.0, map_length)
	var dens := _commercial_density(mid_s)
	var prng := RandomNumberGenerator.new()
	prng.seed = 7919 + band * 104729 + (17 if route.id == "city" else 0)
	var weights := {
		"neem": 0.29,
		"palm": 0.03 + 0.36 * pow(dens, 2.6),
		"amaltas": 0.18,
		"peepal": 0.42 if route.id != "city" else 0.46,
	}
	var total := 0.0
	for nm in TREE_SPECIES:
		total += float(weights[nm])
	var roll := prng.randf() * total
	var primary := "neem"
	for nm in TREE_SPECIES:
		roll -= float(weights[nm])
		if roll <= 0.0:
			primary = nm
			break
	var accent := ""
	if prng.randf() < 0.26:
		var w2 := {}
		var t2 := 0.0
		for nm in TREE_SPECIES:
			if nm != primary:
				w2[nm] = float(weights[nm])
				t2 += float(weights[nm])
		var r2 := prng.randf() * t2
		for nm in TREE_SPECIES:
			if w2.has(nm):
				r2 -= float(w2[nm])
				if r2 <= 0.0:
					accent = nm
					break
	return {"primary": primary, "accent": accent}


## One MultiMesh per species per 200 m route chunk. Near LOD (layer 2, main camera only) and far
## LOD (layer 1, also feeds the wet-road mirror) use the same 200 m chunks and crossfade with a
## complementary dither in the tree shader; engine ranges only cut chunks outside the fade band.
func _tree_lod_multimesh(mesh: Mesh, items: Array, species: String, near: bool, mat: ShaderMaterial) -> void:
	if items.is_empty() or mesh == null:
		return
	var step := TREE_NEAR_STEP if near else TREE_FAR_STEP
	var groups := {}
	for e in items:
		var key := int(floor(clampf(float(e[0]), 0.0, maxf(0.0, route.L - 0.001)) / step))
		if not groups.has(key):
			groups[key] = []
		groups[key].append(e)
	var keys := groups.keys()
	keys.sort()
	for key in keys:
		var group: Array = groups[key]
		var mid_s := clampf((float(key) + 0.5) * step, 0.0, route.L)
		var fr := route.frame_at(mid_s, 0.0)
		var c := Vector3(fr.x, fr.y, fr.z)
		# Compatibility multiplies mesh vertex COLOR by the MultiMesh instance-colour stream; with
		# use_colors=false that stream is unset/zero there and every tree vertex colour becomes
		# black (no sway/leaf/near flags, near cards discarded). Enable colours with white
		# instances so both renderers keep the mesh colours unchanged.
		var mmi := _multimesh(mesh, group.size(), true, true)
		mmi.name = ("TreeTrunks_near_%s_%d" if near else "TreeCanopies_far_%s_%d") % [species, int(key)]
		mmi.material_override = mat
		mmi.position = c
		for i in group.size():
			var e: Array = group[i]
			var xf: Transform3D = e[1]
			mmi.multimesh.set_instance_transform(i, Transform3D(xf.basis, xf.origin - c))
			mmi.multimesh.set_instance_color(i, Color(1.0, 1.0, 1.0, 1.0))
			mmi.multimesh.set_instance_custom_data(i, e[2] if e.size() > 2 else Color(0.0, 0.0, 0.0, 0.0))
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF # alpha-card shadows off: no more shadow casting than the old primitive trees
		mmi.layers = 2 if near else 1 # main camera only for near; far also feeds the wet mirror
		mmi.visibility_range_end = TREE_NEAR_RANGE if near else TREE_FAR_RANGE
		mmi.visibility_range_end_margin = 8.0 if near else 12.0


func _build_trees() -> void:
	# street trees along the pavements, clear of arms / crossings / halts. Positions and every
	# existing rng call below are unchanged from the primitive trees; species use separate RNGs.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261
	var sp_rng := RandomNumberGenerator.new()
	sp_rng.seed = 481516234
	var rh := route.road_half
	var rt := route.right
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/tree.gdshader")
	_tree_mat = mat
	var atlas_tex := load(TREE_ATLAS) as Texture2D
	if atlas_tex != null:
		mat.set_shader_parameter("atlas", atlas_tex)
	var meshes := {}
	var far_meshes := {}
	var available: Array[String] = []
	for nm in TREE_SPECIES:
		var m := _tree_load_mesh(nm)
		var mf := _tree_load_mesh(nm + "_far")
		if m != null and mf != null:
			meshes[nm] = m
			far_meshes[nm] = mf
			available.append(nm)
	if available.is_empty():
		push_warning("city_world: no tree GLBs found in " + TREE_MESH_DIR)
		return
	var near_items := {}
	var far_items := {}
	for nm in TREE_SPECIES:
		near_items[nm] = []
		far_items[nm] = []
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
				var sc_raw := rng.randf_range(0.8, 1.25)
				var yaw := rng.randf_range(0.0, TAU)
				var side_idx := 0 if side > 0.0 else 1
				_tree_spots.append([s, side_idx])
				var band := int(floor(clampf(s, 0.0, maxf(0.0, route.L - 0.001)) / TREE_BAND_LEN))
				var pal := _tree_band_palette(band, route.L)
				var sp := String(pal.primary)
				var acc := String(pal.accent)
				if acc != "" and sp_rng.randf() < 0.22:
					sp = acc
				if not available.has(sp):
					sp = available[0]
				var sc := sc_raw
				if _tree_near_blade_candidate(s, side_idx):
					# approaching driver's sight line: slim palm (or neem) with a smaller crown
					if available.has("palm"):
						sp = "palm"
						sc *= 0.86
					elif available.has("neem"):
						sp = "neem"
						sc *= 0.80
				var xf := Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(sc, sc, sc)),
					Vector3(fr.x, y0, fr.z))
				var tint := _tree_neon_tint(s, side_idx)
				var tree_ok: bool = not _clear.overlaps(fr.x, fr.z, Vector2.RIGHT, Vector2(0, 1), 0.25 * sc, 0.25 * sc, y0, y0 + 6.0 * sc, 2)
				if not tree_ok:
					clearance_log.append({"map": route.id, "kind": "prop", "prop": "tree", "s": s, "side": side_idx, "action": "drop"})
				if tree_ok:
					near_items[sp].append([s, xf, tint])
					far_items[sp].append([s, xf, tint])
					_record_prop("tree", "Tree_s%.1f_%d" % [s, side_idx], fr.x, fr.z, Vector2.RIGHT, Vector2(0, 1), 0.25 * sc, 0.25 * sc, y0, y0 + 6.0 * sc)
			s += rng.randf_range(16.0, 34.0)
	if _tree_spots.is_empty():
		return
	for nm in available:
		_tree_lod_multimesh(meshes[nm], near_items[nm], nm, true, mat)
		_tree_lod_multimesh(far_meshes[nm], far_items[nm], nm, false, mat)



# ============================================================ green direction signs, fruit carts, volumetric lamp shafts (web 10_world.js)

func _build_lamp_shafts() -> void:
	# soft additive light cones under the street lamp heads near the player (pool of 10, follow the lamp pool)
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 tint = vec3(1.0, 0.95, 0.86);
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
	# Forward+ gets real volumetric scattering from the SpotLight3Ds; keep the cones subtle.
	# The Compatibility (Web) renderer has no volumetric fog, so the cones carry the shafts.
	mat.set_shader_parameter("strength", 0.085 if RenderingServer.get_current_rendering_method() == "forward_plus" else 0.30)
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
		var fp := route.frame_at(s, side_x)
		if _clear.overlaps(fp.x, fp.z, Vector2.RIGHT, Vector2(0, 1), 0.2, 0.2, y0, y0 + 9.6, 2):
			continue
		var root := Node3D.new()
		root.name = "RoadSign%d" % idx
		add_child(root)
		_record_prop("roadsign", "RoadSign%d" % idx, fp.x, fp.z, Vector2.RIGHT, Vector2(0, 1), 0.2, 0.2, y0, y0 + 9.6)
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
				var c_ax := Vector2(cos(yaw), -sin(yaw))
				var c_az := Vector2(sin(yaw), cos(yaw))
				var c_canopy: Color = canopy_palette[rng.randi() % canopy_palette.size()]
				var cart_ok: bool = not _clear.overlaps(fr.x, fr.z, c_ax, c_az, 0.89, 0.54, y0, y0 + 3.0, 2)
				if not cart_ok:
					clearance_log.append({"map": route.id, "kind": "prop", "prop": "cart", "s": s, "side": side, "action": "drop"})
				if cart_ok:
					var root := Transform3D(Basis(Vector3.UP, yaw), Vector3(fr.x, y0, fr.z))
					body_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.68, 0.0))])
					for wx in [-0.62, 0.62]:
						wheel_items.append([s, root * Transform3D(Basis(Vector3(1, 0, 0), PI * 0.5), Vector3(wx, 0.34, 0.0))])
					for px in [-0.7, 0.7]:
						for pz in [-0.4, 0.4]:
							pole_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(px, 1.92, pz))])
					canopy_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.84, 0.0)), c_canopy])
					bulb_items.append([s, root * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.56, 0.0))])
					_extra_pools.append([Vector3(fr.x, y0 + 0.04, fr.z), Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(3.8, 1.0, 4.8)), Color(0.42, 0.27, 0.12, 0.5)])
					_record_prop("cart", "Cart_s%.1f" % s, fr.x, fr.z, c_ax, c_az, 0.89, 0.54, y0, y0 + 3.0)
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
	# median twin-arm street lamps every 26 m (skipped through the underpass trench and anywhere
	# the pole would stand on a carriageway at a bend/roundabout/side street)
	_lamps.clear()
	_lamp_codes.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 60311
	var s := LAMP_FIRST_S
	var idx := 0
	while s < route.L - 10.0:
		if route.height_at(s) > -0.05:
			var base_y := route.height_at(s) + 0.2
			var pole_d: float = LAMP_MEDIAN_D if route.divided else ((1.0 if (idx % 2 == 0) else -1.0) * (route.road_half + 1.3))
			var fc := route.frame_at(s, pole_d)
			if _clear.overlaps(fc.x, fc.z, Vector2.RIGHT, Vector2(0, 1), 0.22, 0.22, base_y, base_y + LAMP_H + 0.3, 2):
				clearance_log.append({"map": route.id, "kind": "prop", "prop": "lamp", "s": s, "action": "drop"})
			else:
				_lamps.append(s)
				# a few heads are dead (1) or failing (0..1, see lamp_state.gdshaderinc)
				var codes: Array[float] = []
				for h in (2 if route.divided else 1):
					var r := rng.randf()
					codes.append(1.0 if r < 0.03 else (rng.randf_range(0.1, 0.9) if r < 0.07 else 0.0))
				_lamp_codes.append([codes[0], codes[-1]])
			idx += 1
		s += LAMP_SPACING


func _tube(st: SurfaceTool, pts: Array, radii: Array, sides: int) -> void:
	for i in pts.size() - 1:
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		var dir := (b - a).normalized()
		var u := dir.cross(Vector3.BACK).normalized()
		var w := u.cross(dir)
		for k in sides:
			var n0 := u * cos(TAU * k / sides) + w * sin(TAU * k / sides)
			var n1 := u * cos(TAU * (k + 1) / sides) + w * sin(TAU * (k + 1) / sides)
			var q := [[a + n0 * radii[i], n0], [b + n0 * radii[i + 1], n0], [b + n1 * radii[i + 1], n1], [a + n1 * radii[i], n1]]
			for v in [0, 2, 1, 0, 3, 2]:
				st.set_normal(q[v][1])
				st.add_vertex(q[v][0])


## Tall slim steel post whose arms sweep up and out to flat LED heads; the origin is its foot.
func _lamp_post_mesh(two_arms: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var neck := LAMP_H - 1.25
	_tube(st, [Vector3.ZERO, Vector3(0, 0.5, 0), Vector3(0, 0.52, 0), Vector3(0, neck, 0)], [0.19, 0.19, 0.125, 0.075], 8)
	_tube(st, [Vector3(0, neck - 0.22, 0), Vector3(0, neck + 0.08, 0)], [0.12, 0.12], 8)
	for sx in ([1.0, -1.0] if two_arms else [1.0]):
		var pts: Array = []
		var radii: Array = []
		for i in 9:
			var t := i / 8.0
			pts.append(Vector3(0, neck, 0).bezier_interpolate(Vector3(0.35 * sx, neck + 1.1, 0),
				Vector3(1.7 * sx, LAMP_H + 0.28, 0), Vector3((LAMP_HEAD_OFFSET - 0.4) * sx, LAMP_H + 0.09, 0), t))
			radii.append(lerpf(0.062, 0.04, t))
		_tube(st, pts, radii, 6)
		var box := BoxMesh.new()
		box.size = Vector3(0.95, 0.11, 0.32)
		var f := box.get_faces()
		for i in range(0, f.size(), 3):
			st.set_normal(-(f[i + 1] - f[i]).cross(f[i + 2] - f[i]).normalized())
			for v in 3:
				st.add_vertex(f[i + v] + Vector3(LAMP_HEAD_OFFSET * sx, LAMP_H + 0.08, 0))
	return st.commit()


func _build_lamps() -> void:
	var steel := _std_mat(Color(0.46, 0.48, 0.51), 0.55, 0.42)
	var pole_mesh := _lamp_post_mesh(route.divided)
	pole_mesh.surface_set_material(0, steel)
	var head_mesh := BoxMesh.new() # the lit lens under each head
	head_mesh.size = Vector3(0.62, 0.05, 0.24)
	var lens := ShaderMaterial.new()
	lens.shader = load("res://shaders/lamp_head.gdshader")
	head_mesh.material = lens

	var pole_items: Array = []
	var head_items: Array = []
	var heads: Array = []
	for i in _lamps.size():
		var s: float = _lamps[i]
		var base_y := route.height_at(s) + 0.2
		if route.divided:
			var fc := route.frame_at(s, LAMP_MEDIAN_D)
			if _clear.overlaps(fc.x, fc.z, Vector2.RIGHT, Vector2(0, 1), 0.22, 0.22, base_y, base_y + LAMP_H + 0.3, 2):
				clearance_log.append({"map": route.id, "kind": "prop", "prop": "lamp", "s": s, "action": "drop"})
				var far := Vector3(99999.0, -9999.0, 99999.0)
				heads.append([far, far])
				continue
			_record_prop("lamp", "Lamp_s%.1f" % s, fc.x, fc.z, Vector2.RIGHT, Vector2(0, 1), 0.22, 0.22, base_y, base_y + LAMP_H + 0.3)
			var A: float = fc.a
			var up_basis := Basis(Vector3.UP, A)
			pole_items.append([s, Transform3D(up_basis, Vector3(fc.x, base_y, fc.z))])
			var hp: Array = []
			for side in 2:
				var hd: float = LAMP_MEDIAN_D + (LAMP_HEAD_OFFSET if side == 0 else -LAMP_HEAD_OFFSET)
				var fh := route.frame_at(s, hd)
				var hpv := Vector3(fh.x, base_y + LAMP_H, fh.z)
				hp.append(hpv)
				head_items.append([s, Transform3D(up_basis, hpv), Color(_lamp_codes[i][side], 0.0, 0.0)])
			heads.append(hp)
		else:
			# Old City (single carriageway): one kerb-side lamp per post, alternating sides
			var side_sign := 1.0 if (i % 2 == 0) else -1.0
			var d_pole: float = side_sign * (route.road_half + 1.3)
			var fc2 := route.frame_at(s, d_pole)
			if _clear.overlaps(fc2.x, fc2.z, Vector2.RIGHT, Vector2(0, 1), 0.22, 0.22, base_y, base_y + LAMP_H + 0.3, 2):
				clearance_log.append({"map": route.id, "kind": "prop", "prop": "lamp", "s": s, "action": "drop"})
				var far2 := Vector3(99999.0, -9999.0, 99999.0)
				heads.append([far2, far2])
				continue
			_record_prop("lamp", "Lamp_s%.1f" % s, fc2.x, fc2.z, Vector2.RIGHT, Vector2(0, 1), 0.22, 0.22, base_y, base_y + LAMP_H + 0.3)
			var up_basis2 := Basis(Vector3.UP, fc2.a)
			# the single arm points along local +X, towards the road
			pole_items.append([s, Transform3D(up_basis2.rotated(Vector3.UP, PI if side_sign > 0.0 else 0.0), Vector3(fc2.x, base_y, fc2.z))])
			var fh2 := route.frame_at(s, d_pole - side_sign * LAMP_HEAD_OFFSET)
			var hpv2 := Vector3(fh2.x, base_y + LAMP_H, fh2.z)
			head_items.append([s, Transform3D(up_basis2, hpv2), Color(_lamp_codes[i][0], 0.0, 0.0)])
			heads.append([hpv2, hpv2])
	_chunked_multimesh(pole_mesh, pole_items, "LampPoles", false, PROP_VIS_RANGE)
	_chunked_multimesh(head_mesh, head_items, "LampHeads", true, PROP_VIS_RANGE)
	var glare_quad := QuadMesh.new()
	var glare_mat := ShaderMaterial.new()
	glare_mat.shader = load("res://shaders/lamp_glare.gdshader")
	glare_quad.material = glare_mat
	var glare := _multimesh(glare_quad, head_items.size(), true)
	glare.name = "LampGlare"
	glare.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in head_items.size():
		glare.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, (head_items[i][1] as Transform3D).origin))
		glare.multimesh.set_instance_color(i, head_items[i][2])
	for i in 10:
		var l := SpotLight3D.new()
		l.light_color = LAMP_WHITE
		l.light_energy = LAMP_ENERGY
		l.spot_range = 19.0
		l.spot_angle = 55.0
		l.spot_angle_attenuation = 0.8
		l.spot_attenuation = 1.0
		l.rotation_degrees = Vector3(-90.0, 0.0, 0.0) # point straight down
		l.light_volumetric_fog_energy = 0.9
		l.light_specular = 0.22 # a full-size highlight blooms into a white blob on wet paint
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_lamp_lights.append(l)
		_lamp_sel.append(0.0)
	_lamp_head_positions = heads


var _lamp_head_positions: Array = []
var _lamp_codes: Array = [] # per lamp [left head, right head]
var _lamp_sel: Array[float] = [] # condition of the lamp behind each pooled light
var lamp_time := 0.0 # set by main, the value of the cloud_time shader global


## Same as lamp_on() in shaders/lamp_state.gdshaderinc
func lamp_on(code: float) -> float:
	if code < 0.01:
		return 1.0
	if code > 0.99:
		return 0.0
	if fposmod(floorf(lamp_time * 0.4) * 0.618 + code * 7.0, 1.0) < 0.55:
		return 1.0
	var n := fposmod(floorf(lamp_time * 14.0) + floorf(code * 97.0), 101.0)
	return 0.06 if fposmod(n * 0.7548 + n * n * 0.0123, 1.0) < 0.45 else 1.0


## Position of the nearest working lamp along the front of a building, as 100 + metres; 0 = none.
func _wall_lamp(xf: Transform3D, s_mid: float, side: int) -> float:
	var best := 0.0
	var best_d := 1e9
	for i in range(maxi(0, int((s_mid - LAMP_FIRST_S) / LAMP_SPACING) - 14), _lamps.size()):
		var ls: float = _lamps[i]
		if ls > s_mid + 40.0:
			break
		if not route.divided and i % 2 != side:
			continue
		if absf(ls - s_mid) >= best_d or _lamp_codes[i][side] > 0.99:
			continue
		var fr := route.frame_at(ls, 0.0)
		var along := (xf.affine_inverse() * Vector3(fr.x, xf.origin.y, fr.z)).z * xf.basis.z.length()
		if absf(along) < 34.0:
			best_d = absf(ls - s_mid)
			best = 100.0 + along
	return best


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
	var hdr := RenderingServer.get_current_rendering_method() == "forward_plus"
	var pool_quad := quad
	if hdr:
		pool_quad = quad.duplicate() as PlaneMesh
		var pool_mat := ShaderMaterial.new()
		pool_mat.shader = load("res://shaders/lamp_pool.gdshader")
		pool_quad.material = pool_mat
	var pool_mmi := _multimesh(pool_quad, _lamps.size() * 2, true)
	pool_mmi.name = "LampPools"
	pool_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in _lamps.size():
		var s: float = _lamps[i]
		for side in 2:
			var hp: Vector3 = _lamp_head_positions[i][side]
			if hp.y < -9000.0:
				pool_mmi.multimesh.set_instance_transform(i * 2 + side, Transform3D(Basis.from_scale(Vector3(0.001, 0.001, 0.001)), Vector3(0.0, -9999.0, 0.0)))
				pool_mmi.multimesh.set_instance_color(i * 2 + side, Color(0.0, 0.0, 0.0, 0.0))
				continue
			var fr := route.frame_at(s, 0.0)
			var y_base := route.height_at(s)
			var basis := Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(26.0 if route.divided else 19.0, 1.0, 27.0) if hdr else Vector3(10.5, 1.0, 15.0))
			pool_mmi.multimesh.set_instance_transform(i * 2 + side, Transform3D(basis, Vector3(hp.x, y_base + 0.035, hp.z)))
			var pool_alpha := (0.30 if side == 0 else 0.24) if route.divided else (0.28 if side == 0 else 0.0)
			if hdr: # one wide patch per post, centred between its two heads
				pool_alpha = 1.0 if side == 0 else 0.0
				var mid: Vector3 = (hp + (_lamp_head_positions[i][1] as Vector3)) * 0.5
				pool_mmi.multimesh.set_instance_transform(i * 2 + side, Transform3D(basis if side == 0 else Basis.from_scale(Vector3.ONE * 0.001), Vector3(mid.x, y_base + 0.035, mid.z)))
			if hdr:
				pool_mmi.multimesh.set_instance_color(i * 2 + side, Color(_lamp_codes[i][0], _lamp_codes[i][1], 0.0, pool_alpha))
			else:
				pool_mmi.multimesh.set_instance_color(i * 2 + side, Color(1.0, 0.95, 0.86, pool_alpha if _lamp_codes[i][side] < 0.99 else 0.0))

	# neon spill washes along both kerbs (coloured by a neon building when one is alongside)
	var spills: Array = []
	var s := 24.0
	while s < route.L - 20.0:
		if route.height_at(s) > -0.05:
			var fr := route.frame_at(s, 0.0)
			var y := route.height_at(s) + 0.04
			var c1: Color = SPILL_COLORS[_rng.randi() % SPILL_COLORS.size()]
			var a1 := 0.34
			var n1 := _neon_near_color(s, 0, 12.0)
			if n1.a > 0.0:
				c1 = n1
				a1 = 0.44
			var p1 := route.frame_at(s, route.road_half - 0.8)
			spills.append([Vector3(p1.x, y, p1.z), Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(_rng.randf_range(4.6, 6.6), 1.0, _rng.randf_range(4.6, 6.8))), Color(c1.r, c1.g, c1.b, a1)])
			if _rng.randf() < 0.7:
				var c2: Color = SPILL_COLORS[_rng.randi() % SPILL_COLORS.size()]
				var a2 := 0.2
				var n2 := _neon_near_color(s - 9.0, 1, 12.0)
				if n2.a > 0.0:
					c2 = n2
					a2 = 0.28
				var p2 := route.frame_at(s - 9.0, -route.right + 0.4)
				spills.append([Vector3(p2.x, y, p2.z), Basis(Vector3.UP, fr.a) * Basis.from_scale(Vector3(_rng.randf_range(4.6, 6.6), 1.0, _rng.randf_range(4.6, 6.8))), Color(c2.r, c2.g, c2.b, a2)])
		s += 22.0
	# extra coloured road-edge washes right in front of every neon building
	for ns in _neon_spots:
		var sm: float = float(ns.s)
		if route.height_at(sm) <= -0.05:
			continue
		var side_i := int(ns.side)
		var frn := route.frame_at(sm, 0.0)
		var yn := route.height_at(sm) + 0.045
		var pn := route.frame_at(sm, route.road_half - 1.3) if side_i == 0 else route.frame_at(sm, -(route.right - 1.3))
		var ncol: Color = ns.color
		var span_w := clampf(float(ns.s1) - float(ns.s0), 6.0, 24.0)
		spills.append([Vector3(pn.x, yn, pn.z),
			Basis(Vector3.UP, frn.a) * Basis.from_scale(Vector3(5.2, 1.0, span_w * 0.85)),
			Color(ncol.r, ncol.g, ncol.b, 0.36)])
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
		l.light_volumetric_fog_energy = 1.5
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_sign_lights.append(l)


# ============================================================ rain (one GPUParticles3D following the camera)

func _build_rain() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 lamp_pos[10];
uniform float base_strength = 0.155;
uniform float lamp_strength = 0.55;
varying float v_lamp;
varying vec2 v_uv;
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float lamp = 0.0;
	for (int i = 0; i < 10; i++) {
		vec3 d = wp - lamp_pos[i];
		lamp = max(lamp, exp(-dot(d, d) / 160.0));
	}
	v_lamp = clamp(lamp, 0.0, 1.0);
	v_uv = UV;
	// camera-facing streak, slightly slanted (~9 degrees) and centred on the particle
	vec3 center = MODEL_MATRIX[3].xyz;
	float ca = 0.987;
	float sa = 0.160;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(ca, sa, 0.0, 0.0),
		vec4(-sa, ca, 0.0, 0.0),
		vec4(0.0, 0.0, 1.0, 0.0),
		vec4(center, 1.0));
}
void fragment() {
	float across = 1.0 - smoothstep(0.0, 0.5, abs(v_uv.x - 0.5));
	float along = smoothstep(0.0, 0.32, v_uv.y) * (1.0 - smoothstep(0.68, 1.0, v_uv.y));
	float streak = across * across * along;
	vec3 cool = vec3(0.65, 0.66, 0.78);
	vec3 warm = vec3(1.0, 0.78, 0.55);
	float k = mix(base_strength, lamp_strength, v_lamp);
	ALBEDO = mix(cool, warm, v_lamp) * 1.3;
	ALPHA = streak * k;
}
"""
	_rain_mat = ShaderMaterial.new()
	_rain_mat.shader = sh
	var far := PackedVector3Array()
	far.resize(10)
	for i in 10:
		far[i] = Vector3(0.0, -9999.0, 0.0)
	_rain_mat.set_shader_parameter("lamp_pos", far)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.0105, 0.40)
	quad.material = _rain_mat
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(16.0, 9.0, 16.0)
	pm.direction = Vector3(0.16, -1.0, 0.02)
	pm.spread = 2.5
	pm.initial_velocity_min = 19.0
	pm.initial_velocity_max = 24.0
	pm.gravity = Vector3(0.7, -13.0, 0.2)
	pm.scale_min = 0.75
	pm.scale_max = 1.15
	var rain := GPUParticles3D.new()
	rain.name = "Rain"
	rain.amount = 2000
	rain.lifetime = 0.70
	rain.preprocess = 0.70
	rain.explosiveness = 0.0
	rain.randomness = 0.15
	rain.local_coords = false
	rain.process_material = pm
	rain.draw_pass_1 = quad
	rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rain.layers = 2 # main camera only: skip the wet-road mirror pass
	rain.visibility_aabb = AABB(Vector3(-600.0, -200.0, -600.0), Vector3(1200.0, 400.0, 1200.0))
	rain.extra_cull_margin = 200.0
	add_child(rain)
	_rain = rain


func _update_rain_lamp_positions() -> void:
	var arr := PackedVector3Array()
	arr.resize(10)
	for i in 10:
		if i < _lamp_lights.size() and _lamp_lights[i].visible:
			arr[i] = _lamp_lights[i].position
		else:
			arr[i] = Vector3(0.0, -9999.0, 0.0)
	# rain streaks, trees and people are unshaded, so they get the nearest lamps by position
	for m in [_rain_mat, _tree_mat, peds._ped_mat if peds != null else null]:
		if m != null:
			m.set_shader_parameter("lamp_pos", arr)


func _update_rain() -> void:
	if _rain == null:
		return
	var viewport := get_viewport()
	var cam := viewport.get_camera_3d() if viewport != null else null
	if cam == null or target == null:
		_rain.visible = false
		_rain.emitting = false
		return
	var car_s: float = clampf(target.road_s, 0.0, route.L - 0.001)
	var in_underpass := route.height_at(car_s) <= -0.05
	if _wet_shader != null:
		_wet_shader.set_shader_parameter("ripple_on", 0.0 if in_underpass else 1.0)
	if in_underpass:
		# no rain hitting the covered trench road, and no puddle rings under the roof
		_rain.visible = false
		_rain.emitting = false
		return
	_rain.visible = true
	_rain.emitting = true
	# emitter sits ahead of the camera so drops are already in view at 200 km/h
	_rain.global_position = cam.global_position + Vector3(0.0, 6.0, 0.0) - cam.global_transform.basis.z * 14.0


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
	_refl_cam.cull_mask = 0xFFFFF & ~6 # layer 2 = main-only decals/rain/near trees; layer 3 = main-only flag for the tree LOD fade
	_refl_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	_refl_cam.current = true
	var refl_env := _make_mirror_environment()
	if refl_env != null:
		_refl_cam.environment = refl_env
	_refl_vp.add_child(_refl_cam)
	RenderingServer.viewport_set_measure_render_time(_refl_vp.get_viewport_rid(), true)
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
	# Let the warm far haze soften into the reflection too (volumetric fog stays off).
	if src.fog_enabled:
		e.fog_enabled = true
		e.fog_light_energy = src.fog_light_energy * 0.72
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
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		# every second frame in the browser, where the extra draw calls cost most; the road keeps the
		# matrix the picture was taken with, so reflections stay in place
		if Engine.get_process_frames() % 2 == 1:
			_wet_shader.set_shader_parameter("cam_pos", eye)
			return
		_refl_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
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
	_update_rain()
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
					var code: float = _lamp_codes[i2][side] if i2 >= 0 and i2 < _lamps.size() else 1.0
					_lamp_sel[li] = code
					if li < _lamp_shafts.size():
						var shaft := _lamp_shafts[li]
						if code > 0.99:
							shaft.visible = false
						else:
							shaft.visible = true
							shaft.position = _lamp_head_positions[i2][side] + Vector3(0.0, -4.0, 0.0)
					li += 1
					if code > 0.99:
						light.visible = false
						continue
					light.visible = true
					light.position = _lamp_head_positions[i2][side]
			_update_rain_lamp_positions()
	for i in _lamp_sel.size():
		if _lamp_sel[i] > 0.01 and _lamp_sel[i] < 0.99:
			var on := lamp_on(_lamp_sel[i])
			_lamp_lights[i].light_energy = LAMP_ENERGY * on
			_lamp_shafts[i].visible = on > 0.5
		else:
			_lamp_lights[i].light_energy = LAMP_ENERGY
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
