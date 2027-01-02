extends "res://scripts/city_world.gd"
## Open country by day (Route.plains): a dry six-lane highway, three lanes each way with no divider,
## through fields. The grass is drivable up to a fence (Route.verge). Road mesh helpers, collider,
## lane dashes, finish line and gantries come from the city; everything else is built here.

const GROUND_Y := -0.05 # just under the road surface; the collider is level with the road
const CELL := 20.0
const TILE := 16 # cells per side of one terrain mesh
const REACH := 620.0 # terrain ends here, inside the haze
const HILL_FROM := 55.0 # flat this far from the road, so nothing rises inside the fence
const HAZE := Color(0.96, 0.85, 0.64)
const SHADE := Color(0.70, 0.62, 0.92) # light in the shadows: lavender against the warm sun
const SUN_ANGLES := Vector3(-38.0, 112.0, 0.0) # light from the left, a little behind: cars ahead show lit paint
const DISC_ANGLES := Vector3(-13.0, 34.0, 0.0) # the disc is drawn further round, where the driver sees it
# grass patch levels: blades, curved blades, shown up to this far (m, from the middle of an 18 m piece:
# plains_grass.gdshader has thinned the blades out 14 m before that)
const GRASS_LODS := [[420, true, 48.0], [110, false, 125.0], [34, false, 260.0]]

var _noise_tex: ImageTexture
var _grass_mat: ShaderMaterial
var _trail: Array[Vector4] = []
var _hills := FastNoiseLite.new()
var _farms: Array[Vector3] = [] # x, z and radius to keep clear of trees


static func make_sun() -> DirectionalLight3D:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.90, 0.71)
	sun.light_energy = 1.3
	sun.rotation_degrees = SUN_ANGLES
	# the browser renderer draws a shadowed light in a second pass that burns out the colours; vehicles
	# keep their soft contact shadow there
	sun.shadow_enabled = RenderingServer.get_current_rendering_method() != "gl_compatibility"
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 130.0
	return sun


static func make_environment() -> WorldEnvironment:
	var puff := FastNoiseLite.new() # round bumps for the edges of the clouds
	puff.seed = 9
	puff.noise_type = FastNoiseLite.TYPE_CELLULAR
	puff.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	puff.frequency = 0.014
	puff.fractal_octaves = 3
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/day_sky.gdshader")
	mat.set_shader_parameter("puff_tex", ImageTexture.create_from_image(puff.get_seamless_image(512, 512, true)))
	mat.set_shader_parameter("horizon_color", HAZE)
	mat.set_shader_parameter("sun_dir", Basis.from_euler(DISC_ANGLES * (PI / 180.0)).z)
	var sky := Sky.new()
	sky.sky_material = mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = SHADE
	env.ambient_light_energy = 0.72
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR # keeps the flat colours as picked
	env.fog_enabled = true
	env.fog_light_color = HAZE
	env.fog_density = 0.0013
	env.fog_sky_affect = 0.0
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	return we


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var n := FastNoiseLite.new()
	n.seed = 31
	n.frequency = 0.02
	n.fractal_octaves = 3
	var img := n.get_seamless_image(256, 256)
	img.generate_mipmaps()
	_noise_tex = ImageTexture.create_from_image(img)
	_hills.seed = 12
	_hills.frequency = 0.0032
	_hills.fractal_octaves = 3
	_make_materials()
	_clear = load("res://scripts/road_clear.gd").build(route, [])
	_build_road()
	_build_collider()
	_build_markings()
	_build_zebra_and_finish()
	_build_gantry_frames()
	_build_ground()
	_build_roadside()
	_build_furniture()
	_build_farms()
	_build_scatter()
	print("plains built: %s  L=%.0f m" % [route.name, route.L])


## No lamps, rain or wet-road mirror to follow the car here, only the grass.
func _process(delta: float) -> void:
	if target != null and _grass_mat != null:
		_update_trail(delta)


## The grass lies down under the car, stays down behind it for a while and is blown aside by its draught.
## The shader gets nose, tail and the last places the tail has been: x, z, pressed, draught.
func _update_trail(delta: float) -> void:
	const PAST := 6
	const RISE_TIME := 3.0
	const CALM_TIME := 0.9
	var xf := target.get_global_transform_interpolated()
	var at := Vector2(xf.origin.x, xf.origin.z)
	var ahead := Vector2(-xf.basis.z.x, -xf.basis.z.z).normalized() * 1.9
	var tail := at - ahead
	var speed: float = absf(target.v_f)
	var press := 1.0 if target.grounded else 0.0
	var wash := clampf(speed / 45.0, 0.0, 1.0)
	var gap := maxf(1.6, speed * 0.13)
	for i in _trail.size():
		_trail[i].z = maxf(0.0, _trail[i].z - delta / RISE_TIME)
		_trail[i].w = maxf(0.0, _trail[i].w - delta / CALM_TIME)
	if _trail.is_empty() or tail.distance_to(Vector2(_trail[0].x, _trail[0].y)) > gap * 4.0: # start, restart
		_trail.clear()
		for i in PAST:
			_trail.append(Vector4(tail.x, tail.y, 0.0, 0.0))
	elif tail.distance_to(Vector2(_trail[0].x, _trail[0].y)) > gap:
		_trail.push_front(Vector4(tail.x, tail.y, press, wash))
		_trail.resize(PAST)
	var out: Array[Vector4] = [Vector4(at.x + ahead.x, at.y + ahead.y, press, wash), Vector4(tail.x, tail.y, press, wash)]
	for p in _trail: # fades out with distance too, so nothing jumps up when the oldest place is dropped
		var k := 1.0 - clampf(tail.distance_to(Vector2(p.x, p.y)) / (gap * (PAST - 1)), 0.0, 1.0)
		out.append(Vector4(p.x, p.y, p.z * k, p.w * k))
	_grass_mat.set_shader_parameter("trail", out)
	var mid := (Vector2(out[0].x, out[0].y) + Vector2(out[-1].x, out[-1].y)) * 0.5
	var reach := 0.0
	for p in out:
		reach = maxf(reach, mid.distance_to(Vector2(p.x, p.y)))
	_grass_mat.set_shader_parameter("trail_area", Vector3(mid.x, mid.y, reach + 5.5)) # 5.5: how far the draught reaches


func _flat(col: Color) -> StandardMaterial3D:
	var m := _std_mat(col, 0.0, 1.0)
	m.metallic_specular = 0.0
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _make_materials() -> void:
	_paint_mat = _flat(Color(0.93, 0.89, 0.78))
	_dark_metal = _flat(Color(0.16, 0.15, 0.20))


func _build_road() -> void:
	var rh := route.road_half
	_add_ribbons([[-rh, rh, 0.0, false]], _flat(Color(0.225, 0.208, 0.270)), "RoadAsphalt")
	# gravel shoulder, just above the grass
	_add_ribbons([[rh, rh + 1.3, -0.02, false], [-rh - 1.3, -rh, -0.02, false]], _flat(Color(0.66, 0.58, 0.42)), "Shoulder")


func _build_markings() -> void:
	super._build_markings()
	# double yellow line between the two directions; there is nothing in the way of crossing it
	_add_ribbons([[-0.32, -0.16, 0.016, false], [0.06, 0.22, 0.016, false]], _flat(Color(0.95, 0.72, 0.16)), "CentreLine")


## A dark board behind the finish label: the text is lost against the bright sky without it.
func _build_gantry_frames() -> void:
	super._build_gantry_frames()
	var board := BoxMesh.new()
	board.size = Vector3(14.0, 1.9, 0.12)
	board.material = _dark_metal
	for g in _gantry_posts:
		var mi := MeshInstance3D.new()
		mi.mesh = board
		var ahead := Vector3(sin(g.yaw), 0.0, cos(g.yaw)) * 0.12
		mi.transform = Transform3D(Basis(Vector3.UP, g.yaw), g.pos + Vector3(0.0, 1.35, 0.0) + ahead)
		add_child(mi)


## Hill height for a point `dist` metres from the road.
func _hill(x: float, z: float, dist: float) -> float:
	return GROUND_Y + smoothstep(HILL_FROM, 420.0, dist) * (9.0 + 42.0 * maxf(0.0, _hills.get_noise_2d(x, z) + 0.12))


func _build_ground() -> void:
	# distance to the road at every grid point within reach
	var dist := {}
	var r := int(ceil(REACH / CELL))
	for i in range(0, route.N, 20):
		var cx := roundi(route.X[i] / CELL)
		var cz := roundi(route.Z[i] / CELL)
		for gx in range(cx - r, cx + r + 1):
			var dx := gx * CELL - route.X[i]
			for gz in range(cz - r, cz + r + 1):
				var dz := gz * CELL - route.Z[i]
				var d2 := dx * dx + dz * dz
				var key := Vector2i(gx, gz)
				if d2 < dist.get(key, REACH * REACH):
					dist[key] = d2
	var tiles := {}
	for key: Vector2i in dist:
		var t := Vector2i(floori(key.x / float(TILE)), floori(key.y / float(TILE)))
		if not tiles.has(t):
			tiles[t] = []
		tiles[t].append(key)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/plains_ground.gdshader")
	mat.set_shader_parameter("noise_tex", _noise_tex)
	for t: Vector2i in tiles:
		var origin := Vector3(t.x, 0.0, t.y) * CELL * TILE
		var index := {}
		var verts := PackedVector3Array()
		var norms := PackedVector3Array()
		var idx := PackedInt32Array()
		for c: Vector2i in tiles[t]:
			var quad: Array[int] = []
			for o in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var k: Vector2i = c + o
				if not dist.has(k):
					break
				if not index.has(k):
					index[k] = verts.size()
					var x := k.x * CELL
					var z := k.y * CELL
					var d := sqrt(dist[k])
					var y := _hill(x, z, d)
					verts.append(Vector3(x, y, z) - origin)
					norms.append(Vector3(y - _hill(x + 1.0, z, d), 1.0, y - _hill(x, z + 1.0, d)).normalized())
				quad.append(index[k])
			if quad.size() == 4:
				idx.append_array(PackedInt32Array([quad[0], quad[1], quad[2], quad[0], quad[2], quad[3]]))
		if idx.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mi := MeshInstance3D.new()
		mi.name = "Ground_%d_%d" % [t.x, t.y]
		mi.mesh = mesh
		mi.material_override = mat
		mi.position = origin
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


## Marker posts along the shoulder and the fence where the drivable grass ends.
func _build_roadside() -> void:
	var post := _kit_begin()
	_st_box(post, Vector3(0.0, 0.45, 0.0), Vector3(0.14, 0.9, 0.10))
	var band := _kit_begin()
	_st_box(band, Vector3(0.0, 0.76, 0.0), Vector3(0.16, 0.16, 0.12))
	var fence := _kit_begin() # one 1 m long bay along +Z, stretched to the spacing
	_st_box(fence, Vector3(0.0, 0.6, 0.0), Vector3(0.16, 1.3, 0.025))
	for y in [0.5, 1.0]:
		_st_box(fence, Vector3(0.0, y, 0.5), Vector3(0.07, 0.14, 1.0))
	var posts := []
	var bays := []
	for side in [1.0, -1.0]:
		var s := 20.0
		while s < route.L - 5.0:
			if not route.rails.any(func(r): return r[2] == side and s > r[0] - 2.0 and s < r[1] + 2.0):
				var fr := route.frame_at(s, side * (route.road_half + 1.5))
				posts.append([s, Transform3D(Basis(Vector3.UP, fr.a), Vector3(fr.x, GROUND_Y, fr.z))])
			s += 20.0
		s = 0.0
		while s < route.L - 1.0:
			var e := minf(s + 6.0, route.L)
			var d: float = side * (route.road_half + route.verge + 0.3)
			var a := route.point_at(s, d, GROUND_Y)
			var b := route.point_at(e, d, GROUND_Y)
			bays.append([s, Transform3D(Basis(Vector3.UP, atan2(b.x - a.x, b.z - a.z)) * Basis.from_scale(Vector3(1, 1, a.distance_to(b))), a)])
			s = e
	for s in [0.5, route.L - 0.5]: # and across both ends of the road
		var d: float = -route.road_half - route.verge
		while d < route.road_half + route.verge:
			var fr := route.frame_at(s, d)
			bays.append([s, Transform3D(Basis(Vector3.UP, fr.a + PI * 0.5) * Basis.from_scale(Vector3(1, 1, 6.2)), Vector3(fr.x, GROUND_Y, fr.z))])
			d += 6.2
	_chunked_multimesh(_kit_commit(post, _flat(Color(0.93, 0.91, 0.84))), posts, "MarkerPosts", false, 400.0)
	_chunked_multimesh(_kit_commit(band, _flat(Color(0.86, 0.28, 0.16))), posts, "MarkerBands", false, 400.0, false)
	_chunked_multimesh(_kit_commit(fence, _flat(Color(0.52, 0.39, 0.26))), bays, "Fence", false, 450.0, false)


## A piece of a long run (rail, wire) from a to b: the mesh is 1 m along +Z, stretched to fit.
func _bay(s: float, a: Vector3, b: Vector3) -> Array:
	return [s, Transform3D(Basis(Vector3.UP, atan2(b.x - a.x, b.z - a.z)) * Basis.from_scale(Vector3(1, 1, a.distance_to(b))), a)]


## Guardrails (solid, see Route.rail_limits) with turn arrows behind them, signs over the race lanes
## and a line of poles beyond the fence.
func _build_furniture() -> void:
	var steel := _flat(Color(0.80, 0.77, 0.80))
	var beam := _kit_begin()
	for y in [0.52, 0.76]:
		_st_box(beam, Vector3(0.0, y, 0.5), Vector3(0.09, 0.16, 1.0))
	var leg := _kit_begin()
	_st_box(leg, Vector3(0.0, 0.4, 0.0), Vector3(0.12, 0.8, 0.14))
	var beams := []
	var legs := []
	var boards := []
	var arrows := {-1.0: [], 1.0: []} # by the way the bend turns
	var rail_d := route.road_half + Route.RAIL_D
	for r in route.rails:
		var side: float = r[2]
		var at := func(s: float) -> Vector3: # the ends lean away from the road
			return route.point_at(s, side * (rail_d + 0.8 * (1.0 - smoothstep(0.0, 12.0, minf(s - r[0], r[1] - s)))), GROUND_Y)
		var n := int(ceil((r[1] - r[0]) / 4.0))
		var step: float = (r[1] - r[0]) / n
		for i in n:
			var s: float = r[0] + i * step
			beams.append(_bay(s, at.call(s), at.call(s + step)))
			legs.append([s, Transform3D(Basis(Vector3.UP, route.road_angle(s)), at.call(s))])
		if r[1] - r[0] < 100.0:
			continue
		var s: float = r[0] + 10.0
		while s < r[1] - 10.0:
			var fr := route.frame_at(s, side * (rail_d + 0.55))
			var e := [s, Transform3D(Basis(Vector3.UP, fr.a), Vector3(fr.x, GROUND_Y, fr.z))]
			boards.append(e)
			arrows[-side].append(e)
			s += 30.0
	var plate := _kit_begin() # faces the race direction: -Z
	_st_box(plate, Vector3(0.0, 0.7, 0.05), Vector3(0.1, 1.4, 0.06))
	_st_box(plate, Vector3(0.0, 1.75, 0.0), Vector3(1.3, 1.1, 0.05))
	_chunked_multimesh(_kit_commit(beam, steel), beams, "RailBeams", false, 450.0)
	_chunked_multimesh(_kit_commit(leg, _flat(Color(0.45, 0.42, 0.50))), legs, "RailPosts", false, 250.0, false)
	_chunked_multimesh(_kit_commit(plate, _dark_metal), boards, "TurnBoards", false, 500.0)
	for way: float in arrows:
		var arrow := _kit_begin()
		for up in [1.0, -1.0]:
			var q := [Vector2(-0.42, 0.42), Vector2(-0.02, 0.42), Vector2(0.42, 0.0), Vector2(0.02, 0.0)].map(func(p): return Vector3(p.x * way, 1.75 + p.y * up, -0.04))
			_st_tri(arrow, q[0], q[1], q[2], Vector3.FORWARD)
			_st_tri(arrow, q[0], q[2], q[3], Vector3.FORWARD)
		_chunked_multimesh(_kit_commit(arrow, _flat(Color(1.0, 0.78, 0.16))), arrows[way], "TurnArrows", false, 500.0, false)

	var over := _kit_begin()
	var post_d := rail_d + 0.55
	_st_box(over, Vector3(post_d, 3.6, 0.0), Vector3(0.34, 7.2, 0.34))
	_st_box(over, Vector3((post_d + 0.6) * 0.5, 7.0, 0.0), Vector3(post_d - 0.6, 0.26, 0.26))
	var face := _kit_begin()
	_st_box(face, Vector3(route.road_half * 0.5 + 0.3, 6.9, -0.22), Vector3(9.6, 2.3, 0.1))
	var overs := []
	for s: float in route.overheads:
		var fr := route.frame_at(s, 0.0)
		var yaw := Basis(Vector3.UP, fr.a)
		var o := Vector3(fr.x, 0.0, fr.z)
		overs.append([s, Transform3D(yaw, o)])
		_text_label("FINISH  %.1f KM" % ((route.finish_s - s) / 1000.0), 110, 0.0115, Color(0.98, 0.95, 0.86), Color(0, 0, 0, 0), 0,
			o + yaw * Vector3(route.road_half * 0.5 + 0.3, 6.9, -0.30), Basis(Vector3.UP, fr.a + PI))
	_chunked_multimesh(_kit_commit(over, _dark_metal), overs, "OverheadPosts")
	_chunked_multimesh(_kit_commit(face, _flat(Color(0.12, 0.36, 0.42))), overs, "OverheadBoards")

	var pole := _kit_begin()
	_st_box(pole, Vector3(0.0, 3.9, 0.0), Vector3(0.24, 7.8, 0.24))
	_st_box(pole, Vector3(0.0, 7.2, 0.0), Vector3(2.2, 0.16, 0.16))
	var wire := _kit_begin()
	for x in [-0.95, 0.95]:
		_st_box(wire, Vector3(x, 7.32, 0.5), Vector3(0.04, 0.04, 1.0))
	var poles := []
	var wires := []
	var d: float = -(route.road_half + route.verge + 3.0)
	var s := 12.0
	while s < route.L - 45.0:
		var a := route.point_at(s, d, GROUND_Y)
		poles.append([s, Transform3D(Basis(Vector3.UP, route.road_angle(s)), a)])
		_record_prop("pole", "s%.0f" % s, a.x, a.z, Vector2.RIGHT, Vector2.DOWN, 0.2, 0.2, 0.0, 7.8)
		wires.append(_bay(s, a, route.point_at(s + 42.0, d, GROUND_Y)))
		s += 42.0
	_chunked_multimesh(_kit_commit(pole, _flat(Color(0.40, 0.29, 0.25))), poles, "Poles", false, 600.0)
	_chunked_multimesh(_kit_commit(wire, _dark_metal), wires, "Wires", false, 160.0, false)


## A farm every 600 m or so, well behind the fence: barn and silo, with a windmill or a water tower in turn.
## Everything reaches 2 m into the ground, which slopes out there.
func _build_farms() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 91
	var fence_d: float = route.road_half + route.verge
	var barns := []
	var silos := []
	var mills := []
	var wheels := []
	var towers := []
	var side := 1.0
	var s := 330.0
	while s < route.L - 200.0:
		# the flattest of a few spots that no other part of the road comes near
		var best := Vector2.ZERO
		var best_slope := 1e9
		for i in 16:
			var at := Vector2(s + rng.randf_range(-90.0, 90.0), side * rng.randf_range(fence_d + 36.0, fence_d + 90.0))
			var ys := [[0.0, 0.0], [14.0, 0.0], [-22.0, 0.0], [0.0, 10.0], [0.0, -10.0]].map(func(o): return _on_hill(at.x + o[0], at.y + o[1], 0.0, Vector3.ONE).origin.y)
			var slope: float = ys.max() - ys.min()
			if slope < best_slope and _road_distance(route.point_at(at.x, at.y)) > fence_d + 30.0:
				best_slope = slope
				best = at
		if best_slope < 3.5:
			var yaw := route.road_angle(best.x)
			barns.append([best.x, _on_hill(best.x, best.y, yaw + rng.randf_range(-0.3, 0.3), Vector3.ONE)])
			silos.append([best.x, _on_hill(best.x + 14.0, best.y + side * 2.0, yaw, Vector3.ONE)])
			var extra := _on_hill(best.x - 22.0, best.y - side * 5.0, yaw, Vector3.ONE)
			if mills.size() <= towers.size():
				mills.append([best.x, extra])
				wheels.append([best.x, extra * Transform3D(Basis.IDENTITY, Vector3(0.0, 13.0, -1.0))])
			else:
				towers.append([best.x, extra])
			for back in [20.0, 50.0]: # and a gap in the trees by the fence, to see it from the road
				var gap := route.point_at(best.x - back, side * (fence_d + 12.0))
				_farms.append(Vector3(gap.x, gap.z, 19.0))
			for e in [[barns[-1][1], 11.0, 10.0], [silos[-1][1], 2.6, 13.0], [extra, 2.6, 16.0]]:
				var o: Vector3 = e[0].origin
				_farms.append(Vector3(o.x, o.z, e[1] + 4.5))
				_record_prop("farm", "s%.0f" % best.x, o.x, o.z, Vector2.RIGHT, Vector2.DOWN, e[1], e[1], o.y, o.y + e[2])
		side = -side
		s += 600.0

	var paint := _flat(Color.WHITE)
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	var red := Color(0.66, 0.25, 0.19)
	var cream := Color(0.95, 0.89, 0.77)
	var slate := Color(0.37, 0.31, 0.37)
	var steel := Color(0.76, 0.74, 0.76)
	var wood := Color(0.45, 0.33, 0.27)

	var barn := _kit_begin() # ridge along z, doors in both ends
	barn.set_color(Color(0.55, 0.50, 0.48))
	_st_box(barn, Vector3(0.0, -0.8, 0.0), Vector3(12.3, 2.6, 18.3))
	barn.set_color(red)
	_st_box(barn, Vector3(0.0, 2.6, 0.0), Vector3(12.0, 5.2, 18.0))
	var gable := [Vector2(-6.0, 5.2), Vector2(-4.3, 8.2), Vector2(0.0, 10.0), Vector2(4.3, 8.2), Vector2(6.0, 5.2)]
	for z in [-9.0, 9.0]:
		for i in range(1, 4):
			_st_face(barn, [gable[0], gable[i], gable[i + 1]].map(func(p): return Vector3(p.x, p.y, z)), Vector3(0.0, 0.0, z))
	for z in [-9.05, 9.05]:
		barn.set_color(cream)
		_st_box(barn, Vector3(0.0, 2.1, z), Vector3(5.0, 4.2, 0.1))
		_st_box(barn, Vector3(0.0, 7.0, z), Vector3(1.9, 1.9, 0.1))
		for x in [-5.85, 5.85]:
			_st_box(barn, Vector3(x, 2.6, z), Vector3(0.35, 5.2, 0.15))
		barn.set_color(slate)
		_st_box(barn, Vector3(0.0, 7.0, z), Vector3(1.3, 1.3, 0.16))
		barn.set_color(red.darkened(0.2))
		_st_box(barn, Vector3(0.0, 2.0, z), Vector3(4.4, 3.8, 0.16))
		barn.set_color(cream)
		for way in [1.0, -1.0]:
			_st_box(barn, Vector3(0.0, 2.0, z), Vector3(5.6, 0.28, 0.22), Basis(Vector3.BACK, way * atan2(3.8, 4.4)))
	for x in [-6.05, 6.05]: # windows along the sides
		for z in [-5.5, 0.0, 5.5]:
			barn.set_color(cream)
			_st_box(barn, Vector3(x, 3.0, z), Vector3(0.1, 1.7, 1.7))
			barn.set_color(slate)
			_st_box(barn, Vector3(x, 3.0, z), Vector3(0.16, 1.2, 1.2))
	for i in 4: # roof slabs, over the edge on all sides
		var a: Vector2 = gable[i] + Vector2(0.0, 0.1)
		var b: Vector2 = gable[i + 1] + Vector2(0.0, 0.1)
		if i == 0:
			a -= (b - a) * 0.18
		if i == 3:
			b += (b - a) * 0.18
		var mid := (a + b) * 0.5
		barn.set_color(slate if i == 0 or i == 3 else slate.lightened(0.1))
		_st_box(barn, Vector3(mid.x, mid.y, 0.0), Vector3(a.distance_to(b) + 0.1, 0.25, 19.4), Basis(Vector3.BACK, (b - a).angle()))

	var silo := _kit_begin()
	silo.set_color(Color(0.86, 0.80, 0.74))
	_st_cylinder_y(silo, Vector3(0.0, -2.0, 0.0), 2.4, 2.4, 12.5, 12)
	silo.set_color(Color(0.66, 0.60, 0.60))
	for y in [2.0, 5.0, 8.0]:
		_st_cylinder_y(silo, Vector3(0.0, y, 0.0), 2.47, 2.47, 0.22, 12)
	silo.set_color(slate.lightened(0.15))
	_st_cylinder_y(silo, Vector3(0.0, 10.5, 0.0), 2.55, 1.7, 1.3, 12)
	_st_cylinder_y(silo, Vector3(0.0, 11.8, 0.0), 1.7, 0.02, 0.9, 12)

	var mill := _kit_begin()
	mill.set_color(wood)
	_st_legs(mill, 2.0, 0.35, 12.9, [2.0, 5.5, 9.0], 0.2)
	mill.set_color(steel)
	_st_box(mill, Vector3(0.0, 13.0, 0.0), Vector3(0.5, 0.5, 1.9))
	_st_box(mill, Vector3(0.0, 13.0, 2.0), Vector3(0.1, 0.12, 2.6))
	mill.set_color(red)
	_st_box(mill, Vector3(0.0, 13.0, 3.6), Vector3(0.1, 1.5, 1.5))

	var wheel := _kit_begin()
	for i in 12:
		var turn := Basis(Vector3.BACK, TAU * i / 12.0)
		_st_box(wheel, turn * Vector3(0.0, 1.9, 0.0), Vector3(0.62, 1.9, 0.05), turn * Basis(Vector3.UP, 0.45))
		_st_box(wheel, turn * Vector3(0.0, 0.5, 0.0), Vector3(0.1, 1.0, 0.06), turn)
	var wheel_mat := ShaderMaterial.new()
	wheel_mat.shader = load("res://shaders/windmill.gdshader")
	wheel_mat.set_shader_parameter("color", cream)

	var tower := _kit_begin()
	tower.set_color(wood)
	_st_legs(tower, 2.5, 1.7, 9.6, [3.0, 6.5], 0.3)
	tower.set_color(wood.lightened(0.1))
	_st_cylinder_y(tower, Vector3(0.0, 9.5, 0.0), 2.9, 2.9, 0.3, 12)
	tower.set_color(Color(0.45, 0.60, 0.62))
	_st_cylinder_y(tower, Vector3(0.0, 9.8, 0.0), 2.5, 2.5, 3.8, 12)
	tower.set_color(cream)
	_st_cylinder_y(tower, Vector3(0.0, 11.3, 0.0), 2.56, 2.56, 0.7, 12)
	tower.set_color(red)
	_st_cylinder_y(tower, Vector3(0.0, 13.6, 0.0), 2.8, 0.02, 1.7, 12)

	_chunked_multimesh(_kit_commit(barn, paint), barns, "Barns")
	_chunked_multimesh(_kit_commit(silo, paint), silos, "Silos")
	_chunked_multimesh(_kit_commit(mill, paint), mills, "Windmills")
	_chunked_multimesh(_kit_commit(wheel, wheel_mat), wheels, "WindmillWheels")
	_chunked_multimesh(_kit_commit(tower, paint), towers, "WaterTowers")


## Four legs from 2 m below the ground, `wide` apart at ground level (half width), narrowing to `top` at
## `height`, with a cross bar on every side at the given heights.
func _st_legs(st: SurfaceTool, wide: float, top: float, height: float, bars: Array, thick: float) -> void:
	var beam := func(a: Vector3, b: Vector3) -> void:
		_st_box(st, (a + b) * 0.5, Vector3(thick, thick, a.distance_to(b)), Basis.looking_at(b - a, Vector3(0.3, 0.1, 1.0)))
	var corner := func(i: int, y: float) -> Vector3:
		return Vector3([1.0, 1.0, -1.0, -1.0][i % 4], 0.0, [1.0, -1.0, -1.0, 1.0][i % 4]) * lerpf(wide, top, y / height) + Vector3.UP * y
	for i in 4:
		beam.call(corner.call(i, -2.0), corner.call(i, height))
		for y: float in bars:
			beam.call(corner.call(i, y), corner.call(i + 1, y))


## Triangle whose front is on the side of `normal`.
func _st_face(st: SurfaceTool, p: Array, normal: Vector3) -> void:
	var flip: bool = (p[1] - p[0]).cross(p[2] - p[0]).dot(normal) > 0.0
	_st_tri(st, p[0], p[2] if flip else p[1], p[1] if flip else p[2], normal.normalized())


## Trees, rocks and grass. Items: [route s, transform, tint].
func _build_scatter() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var trees := [[], []]
	var rocks := []
	var tufts := []
	var fence_d: float = route.road_half + route.verge
	for side in [1.0, -1.0]:
		var s := 30.0
		while s < route.L - 10.0:
			# loose groups beyond the fence, with long open stretches between them
			var count := rng.randi_range(1, 5) if rng.randf() < 0.55 else 1
			var d := fence_d + 8.0 + 150.0 * pow(rng.randf(), 1.6)
			for i in count:
				var ts := clampf(s + rng.randf_range(-16.0, 16.0), 0.0, route.L)
				var td: float = maxf(fence_d + 6.0, d + rng.randf_range(-14.0, 14.0))
				var k := rng.randf_range(0.8, 1.5)
				trees[0 if rng.randf() < 0.7 else 1].append([ts, _on_hill(ts, side * td, rng.randf() * TAU, Vector3(k, k * rng.randf_range(0.9, 1.2), k)), _tint(rng)])
			s += rng.randf_range(24.0, 80.0)
		s = 10.0
		while s < route.L - 10.0:
			var k := rng.randf_range(0.5, 1.9)
			rocks.append([s, _on_hill(s, side * (fence_d + 3.0 + rng.randf() * 50.0), rng.randf() * TAU, Vector3(k * 1.3, k * 0.7, k)), _tint(rng)])
			s += rng.randf_range(25.0, 90.0)
		s = 4.0
		while s < route.L - 4.0:
			var k := rng.randf_range(0.7, 1.5)
			tufts.append([s, _on_hill(s, side * (route.road_half + 1.9 + (route.verge + 8.0) * pow(rng.randf(), 1.5)), rng.randf() * TAU, Vector3(k, k, k)), _tint(rng)])
			s += rng.randf_range(0.6, 1.8)
	# close to the road, where speed shows: trees and bushes along the fence, tall grass by the shoulder
	var bushes := []
	for side in [1.0, -1.0]:
		var s := 20.0
		while s < route.L - 10.0:
			for i in rng.randi_range(1, 3):
				var k := rng.randf_range(0.7, 1.25)
				var ts := clampf(s + rng.randf_range(-9.0, 9.0), 0.0, route.L)
				trees[0 if rng.randf() < 0.6 else 1].append([ts, _on_hill(ts, side * (fence_d + rng.randf_range(6.0, 17.0)), rng.randf() * TAU, Vector3(k, k * rng.randf_range(0.9, 1.25), k)), _tint(rng)])
			s += rng.randf_range(22.0, 60.0)
		s = 6.0
		while s < route.L - 6.0:
			var k := rng.randf_range(0.6, 1.4)
			bushes.append([s, _on_hill(s, side * (fence_d + rng.randf_range(1.6, 9.0)), rng.randf() * TAU, Vector3(k * 1.25, k, k)), _tint(rng)])
			s += rng.randf_range(4.0, 18.0)
		s = 3.0
		while s < route.L - 3.0:
			var k := rng.randf_range(0.9, 1.5)
			tufts.append([s, _on_hill(s, side * (route.road_half + rng.randf_range(2.6, 5.5)), rng.randf() * TAU, Vector3(k * 0.8, k, k * 0.8)), _tint(rng)])
			s += rng.randf_range(1.5, 5.0)
	var stone := _flat(Color(0.52, 0.48, 0.44))
	stone.vertex_color_use_as_albedo = true

	var rock := _kit_begin()
	_blob(rock, Vector3(0, 0.25, 0), 0.8)
	var off_farms := func(it: Array) -> bool:
		var o: Vector3 = (it[1] as Transform3D).origin
		return not _farms.any(func(f): return Vector2(o.x - f.x, o.z - f.y).length() < f.z)
	trees = trees.map(func(list): return list.filter(off_farms))
	rocks = rocks.filter(off_farms)
	bushes = bushes.filter(off_farms)
	for it in trees[0] + trees[1] + rocks + bushes: # footprints for tests/plains_test.gd
		var o: Vector3 = (it[1] as Transform3D).origin
		_record_prop("scatter", "s%.0f" % it[0], o.x, o.z, Vector2.RIGHT, Vector2.DOWN, 0.5, 0.5, o.y, o.y + 2.0)
	# broad trees in four kinds, mixed along the road; a few have turned amber
	var kinds := {"oak": [], "elm": [], "amber": [], "poplar": []}
	for i in trees[0].size():
		kinds[["oak", "elm", "oak", "poplar", "elm", "oak", "amber", "elm", "poplar", "oak", "amber"][i * 7 % 11]].append(trees[0][i])
	var green := [Color(0.72, 0.70, 0.33), Color(0.46, 0.53, 0.28), Color(0.28, 0.36, 0.31)]
	_plant("oak", kinds.oak, green)
	_plant("elm", kinds.elm, [Color(0.78, 0.72, 0.36), Color(0.54, 0.55, 0.29), Color(0.33, 0.38, 0.31)])
	_plant("elm", kinds.amber, [Color(0.98, 0.72, 0.36), Color(0.83, 0.49, 0.27), Color(0.52, 0.32, 0.33)])
	_plant("poplar", kinds.poplar, [Color(0.74, 0.73, 0.38), Color(0.47, 0.56, 0.32), Color(0.27, 0.38, 0.33)])
	_plant("pine", trees[1], [Color(0.50, 0.60, 0.37), Color(0.28, 0.44, 0.33), Color(0.19, 0.29, 0.32)])
	_plant("bush", bushes, [Color(0.66, 0.60, 0.30), Color(0.47, 0.48, 0.26), Color(0.31, 0.34, 0.27)], 1.3, 0.22, 350.0)
	_chunked_multimesh(_kit_commit(rock, stone), rocks, "Rocks", true, 400.0)
	_build_meadow(tufts)


## Grass from the shoulder to the field behind the fence: round patches of thin blades, low by the road.
## The field is cut into 18 m pieces that exist once per level of GRASS_LODS, so only the grass near the car
## has all its blades. `tufts` are loose, slightly taller bunches.
func _build_meadow(tufts: Array) -> void:
	const PATCH := 1.7 # radius
	const SPACING := 2.2
	const STRETCH := 8 # rows of patches along one piece
	const LANES := 8 # and across it; two pieces reach 12 m past the fence
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var mat := ShaderMaterial.new()
	_grass_mat = mat
	mat.shader = load("res://shaders/plains_grass.gdshader")
	mat.set_shader_parameter("noise_tex", _noise_tex)
	mat.set_shader_parameter("keep", Vector2(GRASS_LODS[1][0], GRASS_LODS[2][0]) / GRASS_LODS[0][0])
	var meshes := []
	for lod in GRASS_LODS:
		meshes.append(_grass_mesh(lod[0], GRASS_LODS[0][0], PATCH, 0.62, lod[1], mat))
	var rows := int((route.L - 6.0) / SPACING)
	for first in range(0, rows, STRETCH):
		for band: float in [1.0, -1.0, 2.0, -2.0]: # sign: side of the road, 2 = the outer half
			var side := signf(band)
			var near := PATCH + 0.7 + (absf(band) - 1.0) * LANES * SPACING
			var c := route.point_at(3.0 + (first + STRETCH * 0.5) * SPACING, side * (route.road_half + near + LANES * SPACING * 0.5), GROUND_Y)
			var buf := PackedFloat32Array()
			for row in range(first, mini(first + STRETCH, rows)):
				var fr := route.frame_at(3.0 + row * SPACING, 0.0)
				for lane in LANES:
					var at: float = near + lane * SPACING + rng.randf_range(0.0, 0.7)
					var out: float = side * (route.road_half + at)
					var tall := lerpf(0.6, 1.0, smoothstep(2.0, 9.0, at)) * rng.randf_range(0.9, 1.1)
					var yaw := rng.randf() * TAU
					# one MultiMesh transform: three rows of basis and origin
					buf.append_array([cos(yaw), 0.0, sin(yaw), fr.x + fr.nx * out - c.x,
						0.0, tall, 0.0, 0.0,
						-sin(yaw), 0.0, cos(yaw), fr.z + fr.nz * out - c.z])
			var from := 0.0
			for i in GRASS_LODS.size():
				var mmi := _multimesh(meshes[i], buf.size() / 12)
				mmi.name = "Meadow_%d_%d_%d" % [first, int(band), i]
				mmi.multimesh.buffer = buf
				mmi.position = c
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mmi.visibility_range_begin = from
				mmi.visibility_range_end = GRASS_LODS[i][2]
				from = GRASS_LODS[i][2]
	_chunked_multimesh(_grass_mesh(30, 420, 0.3, 0.6, false, mat), tufts, "Tufts", false, 320.0, false)


## The first `blades` of a patch of `of` upright blades, see plains_grass.gdshader for the UVs.
func _grass_mesh(blades: int, of: int, radius: float, height: float, curved: bool, mat: Material) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5 # every level starts with the same blades
	var st := _kit_begin()
	for i in blades:
		var root := Vector2.from_angle(rng.randf() * TAU) * radius * sqrt(rng.randf())
		var h := height * rng.randf_range(0.6, 1.0)
		var tris := [1.0, -1.0, 0.0] # side * (1 - t) of every corner
		if curved:
			tris = [1.0, -1.0, 0.5, -1.0, -0.5, 0.5, 0.5, -0.5, 0.0]
		for u: float in tris:
			st.set_normal(Vector3.UP)
			st.set_uv(root)
			st.set_uv2(Vector2(u, float(i) / of))
			st.add_vertex(Vector3(root.x, h * (1.0 - absf(u)), root.y))
	return _kit_commit(st, mat)


## Trees or bushes of one model from tools/build_plains_trees.py. tones: sunlit, middle, shaded.
func _plant(model: String, items: Array, tones: Array, bend_height := 6.0, bend := 0.8, vis_range_end := 0.0) -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/plains_tree.gdshader")
	m.set_shader_parameter("noise_tex", _noise_tex)
	m.set_shader_parameter("leaf_lit", tones[0])
	m.set_shader_parameter("leaf_color", tones[1])
	m.set_shader_parameter("leaf_shade", tones[2])
	m.set_shader_parameter("light_dir", Basis.from_euler(SUN_ANGLES * (PI / 180.0)).z)
	m.set_shader_parameter("disc_dir", Basis.from_euler(DISC_ANGLES * (PI / 180.0)).z)
	m.set_shader_parameter("bend_height", bend_height)
	m.set_shader_parameter("bend", bend)
	var mesh := _tree_load_mesh(model).duplicate() as Mesh # two kinds can share a model
	mesh.surface_set_material(0, m)
	# white instance colour: the browser renderer takes an unset one as black and loses the vertex colours
	_chunked_multimesh(mesh, items.map(func(it): return [it[0], it[1], Color.WHITE, it[2]]), model.capitalize(), true, vis_range_end, true, true)


func _tint(rng: RandomNumberGenerator) -> Color:
	var v := rng.randf_range(0.82, 1.18)
	return Color(v * rng.randf_range(0.95, 1.12), v, v * 0.95)


## Stands on the ground beside the road. Uses the nearest route point, as the terrain does, so it does
## not float where a far tree is closer to another part of the road.
func _on_hill(s: float, d: float, yaw: float, scale_v: Vector3) -> Transform3D:
	var p := route.point_at(s, d)
	if absf(d) < HILL_FROM: # flat there
		p.y = GROUND_Y - 0.03
		return Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(scale_v), p)
	p.y = _hill(p.x, p.z, _road_distance(p)) - 0.03
	return Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(scale_v), p)


func _road_distance(p: Vector3) -> float:
	var best := 1e18
	for i in range(0, route.N, 20):
		var dx := p.x - route.X[i]
		var dz := p.z - route.Z[i]
		best = minf(best, dx * dx + dz * dz)
	return sqrt(best)


## Faceted ball: every triangle keeps its own flat normal.
func _blob(st: SurfaceTool, c: Vector3, r: float) -> void:
	const SEG := 7
	const RINGS := 4
	var at := func(i: int, j: int) -> Vector3:
		var v := PI * j / float(RINGS)
		var u := TAU * (i % SEG) / float(SEG) + j * 0.4
		return c + Vector3(sin(v) * cos(u), cos(v), sin(v) * sin(u)) * r * (1.0 + 0.10 * sin((i % SEG) * 2.4 + j * 1.7))
	for j in RINGS:
		for i in SEG:
			var a: Vector3 = at.call(i, j)
			var b: Vector3 = at.call(i + 1, j)
			var e: Vector3 = at.call(i + 1, j + 1)
			var f: Vector3 = at.call(i, j + 1)
			for tri in [[a, b, e], [a, e, f]]:
				var mid: Vector3 = (tri[0] + tri[1] + tri[2]) / 3.0
				var nrm: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0])
				if nrm.length_squared() < 1e-8:
					continue
				nrm = nrm.normalized()
				if nrm.dot(mid - c) < 0.0:
					nrm = -nrm
				_st_tri(st, tri[0], tri[1], tri[2], nrm)
