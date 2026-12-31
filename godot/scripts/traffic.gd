extends Node3D
## Road-coordinate traffic simulator ported from the web build (src/30_game.js):
## 3 race-direction lanes + 3 oncoming lanes of cars, rickshaws, jingle trucks and buses;
## IDM car-following, lane changes around slower traffic / wrecks, knock & pull-over dynamics,
## traffic-traffic collisions, wrap-around, and momentum-based collisions with the player car.
## Vehicles are kinematic in road coordinates; only the player is a rigid body.

const PLAYER_HALF_LEN := 2.14
const PLAYER_HALF_WID := 1.04
const KNOCK_TIME := 2.2
const WALL_HOLD := 0.45
const WALL_CLEAR_AHEAD := 32.0
const WALL_BOOST_MAX := 28.0

const TRAFFIC_DEFS := {
	"car": {"w": 1.6, "h": 1.46, "l": 3.7, "speed": [12.0, 18.0], "glb": "hatch", "mass": 1350.0,
		"variants": [
			{"color": "#d9dce0"}, {"color": "#8e96a0"}, {"color": "#1b1e24"}, {"color": "#22345c"},
			{"color": "#5c1f24"}, {"color": "#c9a22a"}, {"color": "#3c4a46"},
		]},
	"rickshaw": {"w": 1.42, "h": 1.86, "l": 2.95, "speed": [9.6, 13.2], "glb": "rickshaw", "mass": 420.0,
		"variants": [
			{"color": "#1f8a4a", "color2": "#141518"}, {"color": "#d8a21e", "color2": "#141518"}, {"color": "#c0392b", "color2": "#141518"},
		]},
	"truck": {"w": 2.3, "h": 3.05, "l": 6.9, "speed": [8.5, 12.5], "glb": "truck", "mass": 5200.0,
		"variants": [
			{"color": "#2a7f95", "color2": "#e0a41e"}, {"color": "#c94a2a", "color2": "#1f8a6a"}, {"color": "#3e9a56", "color2": "#c8322a"},
		]},
	"bus": {"w": 2.52, "h": 3.16, "l": 11.2, "speed": [9.5, 13.5], "glb": "bus", "mass": 9500.0,
		"variants": [
			{"color": "#d95a1e", "color2": "#f2efe8"}, {"color": "#2f7a4a", "color2": "#f2efe8"},
		]},
}

# Open Plains paints by kind and variant: strong colours that read against the dark road at speed
const PLAINS_PAINT := {
	"car": ["#e8543a", "#f1e6cf", "#2f9a94", "#f0b531", "#7fb4d6", "#d9793a", "#6484d6"],
	"truck": ["#2f9a94", "#e8543a", "#f0b531"],
	"bus": ["#d9793a", "#6484d6"],
}

signal player_hit(world_pos: Vector3, power: float, dir: Vector3)
signal player_traffic_hit(e) # online guest: tell the host we hit traffic car `e` (web net.trafficHit)

var route: Route
var player: RigidBody3D
var peds = null # peds.gd: crossers brake traffic
var vehicles: Array[Veh] = []
var active := false
var last_player_hit := 0.0 # 0..1 strength of the last player impact (for HUD / audio hooks later)
var follow_host := false # online guest: traffic goes where the host says (web followHost)

var _sorted: Array[Veh] = []
var _rng := RandomNumberGenerator.new()
var _kind_meshes: Dictionary = {} # glb name -> Mesh
var _variant_mats: Dictionary = {} # "kind:vi" -> Array[GeometryInstance materials] by surface index
var _traffic_body_shader: Shader = null
var _traffic_lamps_shader: Shader = null
var _traffic_atlas: Texture2D = null
var _traffic_lamps_mat: ShaderMaterial = null
var _plate_i := 0
var _shadow_mat: StandardMaterial3D = null
var _flash: StandardMaterial3D = null
var _max_len := 11.2
var _rh := 11.0
var _rt := 14.0
var _med := 3.0
var _divided := true


class Veh:
	var kind := "car"
	var vi := 0
	var s := 0.0
	var d := 0.0
	var lane_d := 0.0
	var dir := 1
	var lane_idx := 0
	var lane_idx0 := 0
	var lanes: Array = []
	var speed := 12.0
	var base_speed := 12.0
	var lc_timer := 0.0
	var lc_cool := 0.0
	var vs := 0.0
	var vd := 0.0
	var yaw_off := 0.0
	var yaw_rate := 0.0
	var knock_t := 0.0
	var pull := 0.0
	var haz_t := 0.0
	var wall_t := 0.0
	var wall_boost_t := 0.0
	var wall_boost_v := 0.0
	var wall_boost_a: Variant = null
	var wall_boost_b: Variant = null
	var len := 3.7
	var wid := 1.6
	var half_len := 1.85
	var half_wid := 0.8
	var height := 1.46
	var turn := 0.0
	var brk := false
	var nm_cool := -9.0
	var hoot_t := -9.0 # when it last hooted and flashed at the player
	var rel_prev := 0.0
	var obs_has := false
	var obs_o: Variant = null # Veh, or null with obs_player / obs_ped true
	var obs_player := false
	var obs_ped := false
	var obs_gap := 0.0
	var node: Node3D
	var mi: MeshInstance3D = null
	var roll := 0.0
	var visible := true
	var inited := false
	# online guest: host snapshot [s, d, ds/dt, yawOff, laneD, age] + brief hold after we hit it
	var net: Array = []
	var hold := 0.0


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_shadow_mat = StandardMaterial3D.new()
	_shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shadow_mat.albedo_texture = JRUtil.make_radial_tex(32, 1.6)
	_shadow_mat.albedo_color = Color(0.08, 0.05, 0.18, 0.6) if route.plains else Color(0.0, 0.0, 0.0, 0.55)
	_shadow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


func clear() -> void:
	for e in vehicles:
		if e.node != null and is_instance_valid(e.node):
			e.node.queue_free()
	vehicles.clear()
	_sorted.clear()
	active = false


## Spawn the rush-hour fleet. Deterministic for a given seed (the web build uses a fresh random seed
## each run; online rooms have shared one seed — same hook for later).
func spawn(seed_value: int = -1) -> void:
	clear()
	_rh = route.road_half
	_rt = route.right
	_med = route.med
	_divided = route.divided
	if seed_value < 0:
		seed_value = int(Time.get_ticks_usec() & 0x7fffffff)
	_rng.seed = seed_value
	var thin := 1.45 if route.divided else 1.0 # a little more air than the web's 1.35 (GDScript 120 Hz budget)
	_add_lanes(route.race_lanes, 1, 68.0, 128.0, [1.08, 0.97, 0.86], thin)
	_add_lanes(route.onc_lanes, -1, 85.0, 175.0, [1.06, 0.96, 0.86], thin)
	active = true
	_sorted = vehicles.duplicate()
	_sorted.sort_custom(_cmp_s)
	_sync_visuals(0.0)


func _add_lanes(lanes: Array, dir: int, step_min: float, step_max: float, mul: Array, thin: float) -> void:
	for lane_idx in lanes.size():
		var lane_d: float = lanes[lane_idx]
		var s := 62.0 + _rng.randf_range(0.0, 30.0)
		while s < route.L - 34.0:
			var kind := _pick_kind(_rng.randf())
			if route.plains and kind == "rickshaw":
				kind = "car"
			var def: Dictionary = TRAFFIC_DEFS[kind]
			var variants: Array = def.variants
			var vi := _rng.randi() % variants.size()
			var spd: float = _rng.randf_range(def.speed[0], def.speed[1]) * float(mul[lane_idx])
			var e := Veh.new()
			e.kind = kind
			e.vi = vi
			e.s = s
			e.d = lane_d
			e.lane_d = lane_d
			e.dir = dir
			e.lane_idx = lane_idx
			e.lane_idx0 = lane_idx
			e.lanes = lanes
			e.speed = spd
			e.base_speed = spd
			e.lc_cool = _rng.randf_range(1.5, 5.0)
			e.len = def.l
			e.wid = def.w
			e.half_len = def.l * 0.5
			e.half_wid = def.w * 0.5
			e.height = def.h
			e.node = _make_vehicle_node(kind, vi)
			e.mi = e.node.get_child(0) as MeshInstance3D
			add_child(e.node)
			vehicles.append(e)
			s += def.l + _rng.randf_range(step_min, step_max) * thin


func _pick_kind(r: float) -> String:
	return "car" if r < 0.6 else ("rickshaw" if r < 0.8 else ("truck" if r < 0.91 else "bus"))


# ============================================================ vehicle visuals

func _kind_mesh(glb: String) -> Mesh:
	if _kind_meshes.has(glb):
		return _kind_meshes[glb]
	var scene := load("res://assets/models/traffic/%s.glb" % glb) as PackedScene
	var inst := scene.instantiate()
	var mi := _find_mesh(inst)
	var mesh: Mesh = mi.mesh if mi != null else null
	inst.free()
	_kind_meshes[glb] = mesh
	return mesh


func _find_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return node as MeshInstance3D
	for c in node.get_children():
		var r := _find_mesh(c)
		if r != null:
			return r
	return null


func _variant_materials(kind: String, vi: int) -> Array:
	var key := "%s:%d" % [kind, vi]
	if _variant_mats.has(key):
		return _variant_mats[key]
	var def: Dictionary = TRAFFIC_DEFS[kind]
	var v: Dictionary = def.variants[vi]
	var c1 := Color(v.get("color", "#cccccc"))
	var c2 := Color(v.get("color2", v.get("color", "#cccccc")))
	if _traffic_body_shader == null:
		_traffic_body_shader = load("res://shaders/traffic_body.gdshader") as Shader
		_traffic_lamps_shader = load("res://shaders/traffic_lamps.gdshader") as Shader
		_traffic_atlas = load("res://assets/textures/traffic/traffic_atlas.png") as Texture2D
		_traffic_lamps_mat = ShaderMaterial.new()
		_traffic_lamps_mat.shader = _traffic_lamps_shader
		_traffic_lamps_mat.set_shader_parameter("atlas", _flat_tex(Color.BLACK) if route.plains else _traffic_atlas) # no city names on the plains
	var body_mat := ShaderMaterial.new()
	body_mat.shader = _traffic_body_shader
	body_mat.set_shader_parameter("atlas", _traffic_atlas)
	body_mat.set_shader_parameter("color1", c1.srgb_to_linear())
	body_mat.set_shader_parameter("color2", c2.srgb_to_linear())
	body_mat.set_shader_parameter("plates", load("res://assets/textures/traffic/plates.png"))
	var glass_mat := ShaderMaterial.new()
	glass_mat.shader = load("res://shaders/traffic_glass.gdshader")
	if kind == "bus":
		glass_mat.set_shader_parameter("interior", 0.42)
	var by_name := {"body": body_mat, "glass": glass_mat, "lamps": _traffic_lamps_mat}
	var mesh := _kind_mesh(def.glb)
	var out: Array = []
	for si in mesh.get_surface_count():
		out.append(by_name[mesh.surface_get_material(si).resource_name])
	if route.plains:
		body_mat.set_shader_parameter("color1", Color(PLAINS_PAINT[kind][vi]).srgb_to_linear())
		body_mat.set_shader_parameter("dirt_amount", 0.0)
		# plain vans and coaches: no painted panels, destination boards or local plates
		body_mat.set_shader_parameter("atlas", _flat_tex(c2))
		body_mat.set_shader_parameter("plates", _flat_tex(Color(0.82, 0.82, 0.78)))
	_variant_mats[key] = out
	return out


## Plain box truck for the open plains, the size of the truck it replaces. Laid out nose along -Z, then
## turned: traffic models face +Z.
## ponytail: wheels do not turn and the tail lamps do not brighten; model it in Blender if that shows.
func _box_truck(cab: Color) -> Mesh:
	var key := "box_truck:" + cab.to_html()
	if _kind_meshes.has(key):
		return _kind_meshes[key]
	var mesh := ArrayMesh.new()
	var turn := Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
	# [colour, glow, boxes of [centre, size]]
	for part in [
		[cab, 0.0, [[Vector3(0, 1.45, -2.65), Vector3(2.15, 1.9, 1.6)]]],
		[Color(0.86, 0.84, 0.78), 0.0, [[Vector3(0, 1.98, 0.85), Vector3(2.3, 2.14, 5.2)]]],
		[Color(0.09, 0.09, 0.12), 0.0, [
			[Vector3(0, 0.75, 0.3), Vector3(1.7, 0.3, 6.0)], [Vector3(0, 0.5, -3.4), Vector3(2.2, 0.3, 0.12)],
			[Vector3(0, 1.85, -3.44), Vector3(1.9, 0.75, 0.05)], [Vector3(0, 1.85, -2.85), Vector3(2.19, 0.65, 0.8)],
			[Vector3(0, 0.6, 3.38), Vector3(2.2, 0.16, 0.1)]]],
		[Color(1.0, 0.12, 0.06), 1.0, [[Vector3(-0.9, 0.78, 3.42), Vector3(0.3, 0.16, 0.06)], [Vector3(0.9, 0.78, 3.42), Vector3(0.3, 0.16, 0.06)]]],
		[Color(1.0, 0.95, 0.8), 1.0, [[Vector3(-0.8, 0.82, -3.45), Vector3(0.32, 0.2, 0.06)], [Vector3(0.8, 0.82, -3.45), Vector3(0.32, 0.2, 0.06)]]],
	]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for b in part[2]:
			var bm := BoxMesh.new()
			bm.size = b[1]
			st.append_from(bm, 0, turn * Transform3D(Basis.IDENTITY, b[0]))
		if part[0].v < 0.2: # wheels go with the dark parts
			var wheel := CylinderMesh.new()
			wheel.top_radius = 0.5
			wheel.bottom_radius = 0.5
			wheel.height = 0.34
			wheel.radial_segments = 12
			wheel.rings = 0
			for x in [-0.95, 0.95]:
				for z in [-2.55, 1.3, 2.4]:
					st.append_from(wheel, 0, turn * Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3(x, 0.5, z)))
		var m := StandardMaterial3D.new()
		m.albedo_color = part[0]
		m.roughness = 0.8
		m.emission_enabled = part[1] > 0.0
		m.emission = part[0]
		st.set_material(m)
		st.commit(mesh)
	_kind_meshes[key] = mesh
	return mesh


func _flat_tex(c: Color) -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return ImageTexture.create_from_image(img)


## Headlights of cars that just hooted blink for 0.6 s.
func flash_lamps(now: float) -> void:
	for e in vehicles:
		var t: float = now - e.hoot_t
		if t < 0.8 and e.mi != null:
			var k := 1.0 if t > 0.6 else (4.0 if fmod(t, 0.2) < 0.1 else 0.1)
			if route.plains and e.kind == "truck": # built in code, with plain materials: a white lens instead
				e.mi.set_surface_override_material(4, _flash_mat() if k > 1.0 else null)
			else:
				e.mi.set_instance_shader_parameter("flash", k)


func _flash_mat() -> StandardMaterial3D:
	if _flash == null:
		_flash = StandardMaterial3D.new()
		_flash.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash.albedo_color = Color(1.6, 1.6, 1.5)
	return _flash


func _make_vehicle_node(kind: String, vi: int) -> Node3D:
	var def: Dictionary = TRAFFIC_DEFS[kind]
	var mesh := _kind_mesh(def.glb)
	var node := Node3D.new()
	var mi := MeshInstance3D.new()
	var box_truck: bool = route.plains and kind == "truck"
	mi.mesh = _box_truck(Color(PLAINS_PAINT.truck[vi])) if box_truck else mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if route.plains else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mats := [] if box_truck else _variant_materials(kind, vi)
	for si in mats.size():
		mi.set_surface_override_material(si, mats[si])
	mi.lod_bias = 2.0
	mi.set_instance_shader_parameter("plate", _plate_i % 8)
	_plate_i += 3 # neighbours in the pool never share a plate
	node.add_child(mi)
	# soft contact shadow blob on the road
	var sh := MeshInstance3D.new()
	sh.layers = 2 # contact shadow decal: skipped by the wet-road mirror pass
	var pm := PlaneMesh.new()
	pm.size = Vector2(def.w + 0.7, def.l + 0.8)
	pm.material = _shadow_mat
	sh.mesh = pm
	sh.position = Vector3(0.0, 0.035, 0.0)
	sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(sh)
	node.visible = false
	return node


# ============================================================ simulation (120 Hz)

func _cmp_s(a: Veh, b: Veh) -> bool:
	return a.s < b.s


func _lower_bound_s(arr: Array[Veh], s: float) -> int:
	var lo := 0
	var hi := arr.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if arr[mid].s < s:
			lo = mid + 1
		else:
			hi = mid
	return lo


func _d_lo(dir: int) -> float:
	if not _divided:
		return -_rh + 0.95
	return 0.95 if dir > 0 else -_rt + 0.95


func _d_hi(dir: int) -> float:
	if not _divided:
		return _rh - 0.95
	return _rh - 0.95 if dir > 0 else -_med - 0.95


func _obs_speed(e: Veh) -> float:
	if e.obs_ped:
		return 0.4
	if e.obs_player:
		return maxf(0.0, player.v_f) if player != null else 0.0
	var o: Veh = e.obs_o
	return maxf(0.0, o.speed + o.dir * o.vs)


## Finds the closest obstacle ahead in the vehicle's lane (traffic + the player car) and stores it on e
## (e.obs_has / obs_o / obs_player / obs_gap) — no allocations in the hot loop.
func _scan_obstacle(e: Veh, max_look: float) -> void:
	var best_gap := max_look
	var has := false
	var best_o: Variant = null
	var best_player := false
	var best_ped := false
	var arr := _sorted
	var n := arr.size()
	var reach := max_look + (e.len + _max_len) * 0.5
	var has_player := player != null and player.route != null
	if e.dir > 0:
		var i := _lower_bound_s(arr, e.s) + 1
		while i < n:
			var o := arr[i]
			var ds := o.s - e.s
			if ds > reach:
				break
			if o != e and o.dir == 1 and absf(o.d - e.d) <= 2.3:
				var gap := ds - (e.len + o.len) * 0.5
				if gap <= best_gap:
					best_gap = gap
					has = true
					best_o = o
					best_player = false
			i += 1
		if has_player:
			var ds: float = player.road_s - e.s
			if ds > 0.0 and absf(player.road_d - e.d) < 2.15:
				var gap: float = ds - (e.len + 4.0) * 0.5
				if gap < best_gap:
					best_gap = gap
					has = true
					best_o = null
					best_player = true
	else:
		var i := _lower_bound_s(arr, e.s) - 1
		while i >= 0:
			var o := arr[i]
			var ds := e.s - o.s
			if ds > reach:
				break
			if o != e and o.dir == -1 and absf(o.d - e.d) <= 2.3:
				var gap := ds - (e.len + o.len) * 0.5
				if gap <= best_gap:
					best_gap = gap
					has = true
					best_o = o
					best_player = false
			i -= 1
		if has_player:
			var ds: float = (player.road_s - e.s) * e.dir
			if ds > 0.0 and absf(player.road_d - e.d) < 2.2:
				var gap: float = ds - (e.len + 4.0) * 0.5
				if gap < best_gap:
					best_gap = gap
					has = true
					best_o = null
					best_player = true
	# yielding to jaywalkers on the carriageway
	if peds != null and not peds.crossers.is_empty():
		for pd in peds.crossers:
			var ds: float = (pd.s - e.s) * e.dir
			if ds <= 0.0 or ds - e.len * 0.5 > best_gap:
				continue
			if absf(pd.d - e.d) > 1.9:
				continue
			var gap: float = ds - e.len * 0.5 - 0.35
			if gap < best_gap:
				best_gap = gap
				has = true
				best_o = null
				best_player = false
				best_ped = true
	e.obs_has = has
	e.obs_o = best_o
	e.obs_player = best_player
	e.obs_ped = best_ped
	e.obs_gap = maxf(0.25, best_gap) if has else best_gap


func _lane_clear_for(e: Veh, li: int) -> bool:
	var target_d: float = e.lanes[li]
	for o in vehicles:
		if o == e or o.dir != e.dir:
			continue
		if absf(o.d - target_d) > 2.35:
			continue
		var ds := (o.s - e.s) * e.dir
		var ahead := (e.len + o.len) * 0.5 + 11.0 + e.speed * 0.55
		var behind := (e.len + o.len) * 0.5 + 7.0 + e.speed * 0.3
		if ds > -behind and ds < ahead:
			return false
	return true


func _break_wall(e: Veh, dt: float) -> void:
	if e.dir != 1 or e.lane_idx != 1 or e.knock_t > 0 or e.pull > 0:
		e.wall_t = 0.0
		return
	var arr := _sorted
	var n := arr.size()
	var span := (e.len + _max_len) * 0.5 + 5.0
	var inner: Variant = null
	var outer: Variant = null
	for i in range(_lower_bound_s(arr, e.s - span), n):
		var o := arr[i]
		if o.s > e.s + span:
			break
		if o == e or o.dir != 1 or o.knock_t > 0 or o.pull > 0 or o.wall_boost_t > 0:
			continue
		if absf(o.s - e.s) > (e.len + o.len) * 0.5 + 3.5:
			continue
		if o.d < e.d - 2.0:
			inner = o
		elif o.d > e.d + 2.0:
			outer = o
	if inner == null or outer == null:
		e.wall_t = maxf(0.0, e.wall_t - dt * 2.0)
		return
	e.wall_t += dt
	if e.wall_t < WALL_HOLD:
		return
	e.wall_t = 0.0
	var pick: Veh = null
	var best := -1.0e9
	var max_v := maxf(e.speed, maxf((inner as Veh).speed, (outer as Veh).speed))
	for c in [e, inner, outer]:
		var cv: Veh = c
		if cv.wall_boost_t > 0:
			return
		_scan_obstacle(cv, 140.0)
		var gap: float = cv.obs_gap if cv.obs_has else 140.0
		var score: float = gap + cv.base_speed * 1.5 + (cv.speed - max_v) * 2.0
		if score > best:
			best = score
			pick = cv
	if pick == null:
		return
	pick.wall_boost_t = 8.0
	pick.wall_boost_v = minf(WALL_BOOST_MAX, maxf(pick.base_speed + 8.0, maxf(max_v + 6.0, 20.0)))
	if pick == e:
		pick.wall_boost_a = inner
		pick.wall_boost_b = outer
	elif pick == inner:
		pick.wall_boost_a = e
		pick.wall_boost_b = outer
	else:
		pick.wall_boost_a = e
		pick.wall_boost_b = inner


func _update_vehicle(e: Veh, dt: float) -> void:
	if e.haz_t > 0.0:
		e.haz_t -= dt
	if e.hold > 0.0:
		e.hold -= dt
	if e.wall_boost_t > 0.0:
		e.wall_boost_t -= dt
		var a: Variant = e.wall_boost_a
		var b: Variant = e.wall_boost_b
		if e.wall_boost_t <= 0.0 or a == null or b == null or (e.s > (a as Veh).s + WALL_CLEAR_AHEAD and e.s > (b as Veh).s + WALL_CLEAR_AHEAD):
			e.wall_boost_t = 0.0
			e.wall_boost_a = null
			e.wall_boost_b = null
	if follow_host and e.knock_t <= 0.0:
		_follow_host(e, dt)
		return
	var L := route.L
	# knocked by a collision: slide / spin out of shape, then merge into the nearest lane
	if e.knock_t > 0.0:
		e.knock_t -= dt
		e.brk = true
		e.s += (e.dir * e.speed + e.vs) * dt
		e.d += e.vd * dt
		e.vs *= exp(-1.75 * dt)
		e.vd *= exp(-2.3 * dt)
		e.speed = maxf(0.0, e.speed - (6.0 + absf(e.yaw_off) * 7.0) * dt)
		e.yaw_off += e.yaw_rate * dt
		e.yaw_rate += (-e.yaw_off * 2.6 - e.yaw_rate * 1.45) * dt
		var lo_d := _d_lo(e.dir)
		var hi_d := _d_hi(e.dir)
		if e.d > hi_d:
			e.d = hi_d
			if e.vd > 0.0:
				e.vd *= -0.25
			e.vs *= 0.7
		elif e.d < lo_d:
			e.d = lo_d
			if e.vd < 0.0:
				e.vd *= -0.25
			e.vs *= 0.7
		if e.knock_t <= 0.0:
			e.speed = maxf(0.0, e.speed + e.dir * e.vs)
			e.vs = 0.0
			e.vd = 0.0
			e.yaw_rate = 0.0
			e.lc_timer = 0.0
			e.lc_cool = 2.0
			var pushed := false
			if e.dir > 0 and player != null and player.route != null:
				pushed = e.s > player.road_s and e.s - player.road_s < 15.0
			var bi := 0
			var bd := 1.0e9
			for li in e.lanes.size():
				var l: float = e.lanes[li]
				var d2 := absf(l - e.d)
				if pushed and player != null and absf(l - player.road_d) < 2.0:
					d2 += 4.0
				if d2 < bd:
					bd = d2
					bi = li
			e.lane_idx = bi
			e.lane_d = e.lanes[bi]
			if e.pull > 0.0:
				e.lane_idx = 2
				e.lane_d = e.dir * ((_rh if e.dir > 0 else _rt) - e.half_wid - 0.15)
		return

	e.yaw_off = JRUtil.damp(e.yaw_off, 0.0, 3.0, dt)
	_break_wall(e, dt)
	var v0 := minf(e.base_speed, route.bend_v(e.s) * 0.8)
	if absf(e.yaw_off) > 0.2:
		v0 = minf(v0, 5.0)
	if e.pull > 0.0:
		var parked := absf(e.d - e.lane_d) < 0.3
		v0 = 0.01 if parked else 5.0
		e.pull -= dt
		if (parked or e.speed < 1.5) and e.pull <= 0.0:
			e.lane_d = e.lanes[e.lane_idx]
	if e.wall_boost_t > 0.0:
		v0 = maxf(v0, e.wall_boost_v)
	_scan_obstacle(e, 30.0 + e.speed * 2.4)
	var has_obs := e.obs_has
	var acc: float
	if has_obs:
		var v_obs := _obs_speed(e)
		var dv := e.speed - v_obs
		var s_star := 2.6 + maxf(0.0, e.speed * 1.1 + (e.speed * dv) / (2.0 * sqrt(1.5 * 2.6)))
		var g: float = maxf(0.3, e.obs_gap)
		acc = 1.5 * (1.0 - pow(e.speed / v0, 4.0) - (s_star / g) * (s_star / g))
	else:
		acc = 1.5 * (1.0 - pow(e.speed / v0, 4.0))
	var acc_min := -4.0 if (not has_obs and (e.pull > 0.0 or e.yaw_off > 0.2 or e.yaw_off < -0.2)) else -10.0
	acc = clampf(acc, acc_min, 1.8)
	if e.wall_boost_t > 0.0 and not has_obs:
		acc = minf(4.5, acc + 2.6)
	e.brk = acc < -1.3 or e.speed < 0.3
	e.speed = clampf(e.speed + acc * dt, 0.0, maxf(v0 + 3.5, e.speed))
	e.s += e.dir * e.speed * dt

	# blocked for a while -> try to change into a free adjacent lane
	e.lc_cool -= dt
	var blocked: bool = has_obs and e.obs_gap < 10.0 and e.speed < v0 * 0.75
	var wreck := false
	if has_obs and not e.obs_player and not e.obs_ped and e.obs_o != null and e.pull <= 0.0 and e.obs_gap < 50.0:
		var oo: Veh = e.obs_o
		wreck = (oo.knock_t > 0.0 or oo.pull > 0.0) and absf(oo.d - e.lane_d) < 2.3
	if wreck:
		e.lc_timer = 2.0
		e.lc_cool = 0.0
	if blocked:
		e.lc_timer += dt
	else:
		e.lc_timer = maxf(0.0, e.lc_timer - dt * 2.0)
	if e.lc_timer > 1.0 and e.lc_cool <= 0.0 and e.pull <= 0.0:
		var order := [-1, 1] if (wreck or randf() < 0.5) else [1, -1]
		var moved := false
		for off in order:
			var li: int = e.lane_idx + off
			if li < 0 or li >= e.lanes.size():
				continue
			if not _lane_clear_for(e, li):
				continue
			e.lane_idx = li
			e.lane_d = e.lanes[li]
			e.lc_cool = 5.0 + _rng.randf_range(0.0, 5.0)
			moved = true
			break
		e.lc_timer = 0.0
		if not moved:
			e.lc_cool = 0.35 + _rng.randf_range(0.0, 0.4)

	# lateral lane position + turnaround / wrap
	var lost := e.d * e.dir < 0.0 or e.pull > 0.0
	var t_max := 0.7 if e.d * e.dir < 0.0 else 0.2
	e.turn = e.dir * clampf((e.lane_d - e.d) * 1.15 / maxf(e.speed, 6.0), -t_max, t_max)
	if e.knock_t <= 0.0:
		var m := ((2.0 if lost else 0.4) + e.speed * 0.32) * dt
		e.d += clampf(JRUtil.damp(e.d, e.lane_d, 1.15, dt) - e.d, -m, m)
	e.d = clampf(e.d, _d_lo(e.dir), _d_hi(e.dir))
	if e.dir > 0 and e.s > L + 55.0:
		e.s = -28.0 - _rng.randf_range(0.0, 22.0)
		_reset_vehicle_flags(e)
	elif e.dir < 0 and e.s < -45.0:
		e.s = L + 50.0 + _rng.randf_range(0.0, 22.0)
		_reset_vehicle_flags(e)


## Online guest: car `e` goes where the host says it is, carried on at its speed between snapshots.
func _follow_host(e: Veh, dt: float) -> void:
	e.pull = 0.0 # pulling over is the host's business: nothing here would count it down
	if e.net.is_empty():
		e.s += e.dir * e.speed * dt # just hit it: our own guess until the host has heard
		return
	var v: float = float(e.net[2]) if (float(e.net[5]) + dt) < 1.5 else 0.0
	e.net[5] = float(e.net[5]) + dt
	var k := 1.0 - exp(-11.0 * dt)
	e.net[0] = float(e.net[0]) + v * dt
	e.s += v * dt
	var err: float = float(e.net[0]) - e.s
	e.s += err if absf(err) > 15.0 else err * k
	e.d += (float(e.net[1]) - e.d) * k
	e.speed = maxf(0.0, e.dir * float(e.net[2]))
	e.vs = 0.0
	e.yaw_off = float(e.net[3])
	e.lane_d = float(e.net[4])
	e.brk = e.speed < 0.3


## Host traffic snapshot arrived (web net.onMsg 'tr'): [index, s, d, ds/dt, yawOff, laneD].
func apply_host_traffic(c: Array, late: float) -> void:
	for entry in c:
		if not (entry is Array) or (entry as Array).size() < 6:
			continue
		var i := int(entry[0])
		if i < 0 or i >= vehicles.size():
			continue
		var e := vehicles[i]
		if e.hold > 0.0:
			continue
		var v := float(entry[3])
		e.net = [float(entry[1]) + v * late, float(entry[2]), v, float(entry[4]), float(entry[5]), 0.0]


## A guest reported hitting traffic car `i`: host applies their knock state (web net.onMsg 'th').
func apply_remote_hit(i: int, st: Dictionary) -> void:
	if i < 0 or i >= vehicles.size():
		return
	var e := vehicles[i]
	if st.has("s"):
		e.s = float(st["s"])
	if st.has("d"):
		e.d = float(st["d"])
	if st.has("speed"):
		e.speed = float(st["speed"])
	if st.has("vs"):
		e.vs = float(st["vs"])
	if st.has("vd"):
		e.vd = float(st["vd"])
	if st.has("yawRate"):
		e.yaw_rate = float(st["yawRate"])
	if st.has("knockT"):
		e.knock_t = float(st["knockT"])
	if st.has("pull"):
		e.pull = float(st["pull"])


func _reset_vehicle_flags(e: Veh) -> void:
	e.haz_t = 0.0
	e.pull = 0.0
	e.knock_t = 0.0
	e.vs = 0.0
	e.vd = 0.0
	e.yaw_off = 0.0
	e.yaw_rate = 0.0
	e.wall_boost_t = 0.0
	e.wall_boost_a = null
	e.wall_boost_b = null


func _collide_pair(e: Veh, o: Veh) -> void:
	if absf(o.s - e.s) > 19.0 or absf(o.d - e.d) > 2.9:
		return
	var ds := o.s - e.s
	var dd := o.d - e.d
	var o_s := (e.len + o.len) * 0.5 * 0.9 - absf(ds)
	var o_d := (e.wid + o.wid) * 0.5 * 0.9 - absf(dd)
	if o_s <= 0.0 or o_d <= 0.0:
		return
	if o_s < o_d * 1.3:
		if e.dir == o.dir:
			var o_ahead := ds * e.dir > 0.0
			var rear: Veh = e if o_ahead else o
			var front: Veh = o if o_ahead else e
			rear.s -= rear.dir * o_s * 0.5
			front.s += front.dir * o_s * 0.5
			if rear.speed > front.speed:
				rear.speed = front.speed
			front.speed = minf(front.base_speed + 2.5, front.speed + 0.5)
		else:
			var sgn := -1.0 if ds >= 0.0 else 1.0
			e.s += sgn * o_s * 0.5
			o.s -= sgn * o_s * 0.5
			e.speed *= 0.6
			o.speed *= 0.6
	else:
		var sgn := signf(dd)
		if sgn == 0.0:
			sgn = 1.0
		e.d -= sgn * o_d * 0.5
		o.d += sgn * o_d * 0.5
		e.speed *= 0.97
		o.speed *= 0.97


func _resolve_world_collisions() -> void:
	var n := _sorted.size()
	for i in n:
		var e := _sorted[i]
		for j in range(i + 1, n):
			var o := _sorted[j]
			if o.s - e.s > 19.0:
				break
			if absf(o.d - e.d) > 2.9:
				continue
			_collide_pair(e, o)


func _process(delta: float) -> void:
	# Traffic runs at render frame rate with the player's road coordinates (the web build updates traffic
	# once per rAF frame too); clamp big hitches so nothing tunnels through the fleet.
	if not active or route == null:
		return
	var dt := minf(delta, 0.05)
	# incremental insertion sort: the fleet is almost sorted frame to frame (wrapped cars move to the ends)
	var arr := _sorted
	var n := arr.size()
	for i in range(1, n):
		var x := arr[i]
		var j := i - 1
		while j >= 0 and arr[j].s > x.s:
			arr[j + 1] = arr[j]
			j -= 1
		arr[j + 1] = x
	for e in vehicles:
		_update_vehicle(e, dt)
	_resolve_world_collisions()
	_sync_visuals(dt)
	if player != null and player.route != null:
		var ps: float = player.road_s
		var i := _lower_bound_s(arr, ps - 42.0)
		while i < n:
			var e := arr[i]
			if e.s > ps + 42.0:
				break
			if absf(e.s - ps) < 40.0:
				_collide_with_player(e)
			i += 1


func _sync_visuals(dt: float) -> void:
	var ps := 0.0
	if player != null:
		ps = player.road_s
	for e in vehicles:
		# distance rolled -> wheel spin (vertex shader rotates baked wheels around their axles)
		e.roll += (absf(e.speed) + absf(e.vs)) * dt
		# the route is one long ribbon, so |ds| ~ world distance: only sync the cars around the player
		var vis: bool = absf(e.s - ps) < 370.0
		if vis and e.dir < 0 and route.in_one_way(e.s, 6.0):
			vis = false
		if e.node.visible != vis:
			e.node.visible = vis
		if not vis:
			continue
		var fr := route.frame_at(e.s, e.d)
		var yaw: float = fr.a + (PI if e.dir < 0 else 0.0) + e.yaw_off + e.turn
		var slope := -atan(fr.g) * cos(yaw - fr.a)
		var basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, slope)
		e.node.global_transform = Transform3D(basis, Vector3(fr.x, fr.y, fr.z))
		if e.mi != null:
			e.mi.set_instance_shader_parameter("wheel_dist", e.roll)


# ============================================================ player collisions (momentum model, web collideWith)

func _collide_with_player(e: Veh) -> void:
	var car := player
	# airborne high enough -> cleanly fly over low vehicles
	var jump_h: float = maxf(0.0, car.global_position.y - 0.5115 - car.road_y)
	if jump_h > e.height - 0.04:
		return
	var ds: float = e.s - car.road_s
	var dd: float = e.d - car.road_d
	var o_s := (PLAYER_HALF_LEN + e.half_len) * 0.94 - absf(ds)
	var o_d := (PLAYER_HALF_WID + e.half_wid) * 0.92 - absf(dd)
	# once touching, a few cm of play still counts as touching: they push, instead of tapping again and again
	var skin: float = 0.15 if car.touched(e, 0.1) else 0.0
	o_s += skin
	o_d += skin
	if o_s <= 0.0 or o_d <= 0.0:
		return
	var i := clampi(car.road_i, 0, route.N - 2)
	var tx: float = route.TX[i]
	var tz: float = route.TZ[i]
	var nx: float = route.NX[i]
	var nz: float = route.NZ[i]
	var lin: Vector3 = car.linear_velocity
	var push_s := 0.0
	var push_d := 0.0
	var c_s := absf(lin.x * tx + lin.z * tz - e.dir * e.speed - e.vs)
	var c_d := absf(lin.x * nx + lin.z * nz - e.vd)
	var along: bool = car.contact_along(e, o_s < o_d or (o_d > 0.35 and o_s / maxf(c_s, 1.0) < o_d / maxf(c_d, 1.0)), o_s, o_d)
	if along:
		push_s = -(1.0 if ds >= 0.0 else -1.0) * (o_s + 0.03)
	else:
		push_d = -(1.0 if dd >= 0.0 else -1.0) * (o_d + 0.03)
	var wpx := tx * push_s + nx * push_d
	var wpz := tz * push_s + nz * push_d
	var pl := sqrt(wpx * wpx + wpz * wpz)
	if pl < 1e-6:
		pl = 1.0
	var n_x := wpx / pl
	var n_z := wpz / pl

	# separate the bodies
	# leave them just touching: pushed clear apart, they would only crash again a moment later
	var sep: float = 0.55 * maxf(0.0, pl - 0.08 - skin) / pl
	car.nudge(wpx * sep, wpz * sep)
	e.s -= push_s * sep
	e.d = clampf(e.d - push_d * sep, _d_lo(e.dir), _d_hi(e.dir))

	# masses + velocities
	var m_p := 1400.0
	var m_e: float = TRAFFIC_DEFS[e.kind].mass
	var ang: float = route.road_angle(e.s)
	var e_tx := sin(ang)
	var e_tz := cos(ang)
	var e_nx := e_tz
	var e_nz := -e_tx
	var evs := e.dir * e.speed + e.vs
	var evx := e_tx * evs + e_nx * e.vd
	var evz := e_tz * evs + e_nz * e.vd
	var vn := (lin.x - evx) * n_x + (lin.z - evz) * n_z
	var hit := maxf(0.0, -vn)
	var rub := absf((lin.x - evx) * -n_z + (lin.z - evz) * n_x)
	var pow_dent := (hit + minf(2.5, rub * 0.1)) if vn < 0.0 else 0.0
	var fresh: bool = car.touch(e, pow_dent, along)
	if rub > 4.0 and not along:
		car.scraped.emit(rub) # sliding along each other: a scrape, not a string of crashes
	if vn < 0.0:
		# contact point (overlap middle) for dents / sparks / audio
		var cp_s := (maxf(car.road_s - PLAYER_HALF_LEN, e.s - e.half_len) + minf(car.road_s + PLAYER_HALF_LEN, e.s + e.half_len)) * 0.5
		var cp_d := (maxf(car.road_d - PLAYER_HALF_WID, e.d - e.half_wid) + minf(car.road_d + PLAYER_HALF_WID, e.d + e.half_wid)) * 0.5
		if fresh:
			car.dent(cp_s - car.road_s, cp_d - car.road_d, push_s, push_d, hit)
			var wpos := route.point_at(cp_s, cp_d, 0.6)
			player_hit.emit(wpos, pow_dent, Vector3(n_x, 0.25, n_z))
		var e_rest := 0.08 if fresh else 0.0
		var m_eff := 1.0 / (1.0 / m_p + 1.0 / m_e)
		var j := -(1.0 + e_rest) * vn * m_eff
		var vn_before := lin.x * n_x + lin.z * n_z
		lin.x += n_x * (j / m_p)
		lin.z += n_z * (j / m_p)
		var dvx := -n_x * (j / m_e)
		var dvz := -n_z * (j / m_e)
		# cap how hard the player is thrown straight back; the rest punts the other vehicle
		var vn_after := lin.x * n_x + lin.z * n_z
		var max_away := 0.8 + minf(2.2, absf(vn) * 0.12)
		if vn_after > max_away and vn_before < 0.5: # already moving that way = hit from behind: a push, not a throw
			var excess := vn_after - max_away
			lin.x -= n_x * excess
			lin.z -= n_z * excess
			var extra_j := excess * m_p
			dvx -= n_x * (extra_j / m_e)
			dvz -= n_z * (extra_j / m_e)
			j += extra_j
		# tangential friction: rubbing along scrubs speed
		var t_x := -n_z
		var t_z := n_x
		var vt := (lin.x - evx) * t_x + (lin.z - evz) * t_z
		var jt := clampf(vt * m_eff, -0.18 * j, 0.18 * j)
		lin.x -= t_x * (jt / m_p)
		lin.z -= t_z * (jt / m_p)
		dvx += t_x * (jt / m_e)
		dvz += t_z * (jt / m_e)
		# yaw whips from offset hits
		var e_side_sign := signf(dd) if dd != 0.0 else 1.0
		var ent_ahead := 1.0 if ds > 0.0 else -1.0
		var yaw_kick := -e_side_sign * ent_ahead * (j / m_p) * 0.055
		car.add_yaw_kick(yaw_kick)
		var p_side: float = signf(car.road_d - e.d) if car.road_d != e.d else 1.0
		var p_ahead: float = 1.0 if (car.road_s - e.s) * e.dir > 0.0 else -1.0
		var yaw_kick_e := clampf(p_side * p_ahead * (j / m_e) * 0.085, -3.4, 3.4)
		var dv_f := dvx * e_tx + dvz * e_tz
		var dv_l := dvx * e_nx + dvz * e_nz
		var shaken: bool = e.knock_t > 0.0 or e.pull > 0.0 or absf(e.yaw_off) > 0.1
		if hit > (6.0 if shaken else 3.0):
			e.knock_t = maxf(e.knock_t, KNOCK_TIME * (0.82 + minf(0.45, absf(dv_f) * 0.014)))
		if e.knock_t > 0.0:
			e.vs = clampf(e.vs + dv_f, -32.0, 28.0)
			e.vd = clampf(e.vd + dv_l, -13.0, 13.0)
			e.yaw_rate = clampf(e.yaw_rate + yaw_kick_e, -5.2, 5.2)
		else:
			var cap: float = maxf(e.speed, 0.0 if e.pull > 0.0 else e.base_speed)
			e.speed = clampf(e.speed + e.dir * dv_f, 0.0, cap)
		if hit > 9.0:
			e.pull = randf_range(3.0, 6.0)
		if fresh:
			car.cam_shake = maxf(car.cam_shake, clampf(pow_dent * 0.055 - 0.05, 0.04, 1.5))
		last_player_hit = clampf(pow_dent / 18.0, 0.0, 1.3)
	if vn < 0.0:
		player_traffic_hit.emit(e)
	car.linear_velocity = Vector3(lin.x, car.linear_velocity.y, lin.z)
