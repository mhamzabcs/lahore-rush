extends Node3D
## AI rivals — road-coordinate racers ported from src/30_game.js (AI_DEFS, aiPlan/aiThink/AI_V/
## aiClearSpeed/updateAI): 7 rivals in the same roadster with the player's motor, 6-speed gearbox,
## nitro, slipstream and momentum/knock dynamics. The player starts P1 on the grid; rivals fill the
## 7 slots behind (gridSlot(7 - i)). Rivals render with the player's race car in their own colour.

signal player_hit(world_pos: Vector3, power: float, dir: Vector3)
signal net_bump(racer, dvx: float, dvz: float) # player hit an online ghost: tell its owner

const CAR_LEN := 4.28
const CAR_WID := 2.08
const CAR_HALF_LEN := 2.14
const CAR_HALF_WID := 1.04
const WHEEL_R := 0.31
const TRACK := 0.91
const FRONT_Z := 1.28
const REAR_Z := -1.22
const AI_BRAKE := 18.0
const AI_GRIP := 36.0
const PLAN_DT := 0.3
const PLAN_N := 14
const PLAN_W := 0.4
const KNOCK_TIME := 2.2
const AI_LO_DIVIDED := 1.5
const AI_DEFS := [
	{"name": "TEJA", "color": Color(0.95, 0.76, 0.11), "plate": "LEB 1412"},
	{"name": "GILANG", "color": Color(0.18, 0.49, 0.88), "plate": "LHR 2251"},
	{"name": "RIZKY", "color": Color(0.18, 0.67, 0.36), "plate": "LEA 3190"},
	{"name": "BAGAS", "color": Color(0.93, 0.93, 0.93), "plate": "LEB 4726"},
	{"name": "DIMAS", "color": Color(0.14, 0.16, 0.18), "plate": "LHR 5327"},
	{"name": "FARHAN", "color": Color(0.89, 0.45, 0.12), "plate": "LEA 6841"},
	{"name": "YOGA", "color": Color(0.55, 0.33, 0.78), "plate": "LEB 7520"},
]

const RaceCar := preload("res://scripts/race_car.gd")

var route: Route
var traffic # traffic.gd node
var player: RigidBody3D
var rivals: Array[Racer] = [] # active racers: AI in solo, remote humans in online races
var ai_racers: Array[Racer] = []
var net_racers: Array[Racer] = []
const NET_PULL := 3.0 # how fast a remote car closes on its predicted place, per second
var online := false
var num_racers := 8
var active := true
var last_hit := 0.0
var last_rank := 1
var last_overtake_t := -9.0
var race_time := 0.0
var race_state := "countdown"

var _AI_V: PackedFloat32Array
var _plan_c := 0
var _plan_busy: PackedByteArray
var _plan_cost: PackedFloat32Array
var _plan_from: PackedInt32Array
var _ai_lo := AI_LO_DIVIDED
var _ai_vmax := 52.0
var _ai_vmax_boost := 68.0
var _shadow_mat: StandardMaterial3D
var _t := 0.0
var _rng := RandomNumberGenerator.new()


class Racer:
	var idx := 0
	var name := ""
	var color := Color.WHITE
	var plate := ""
	var s := 0.0
	var d := 0.0
	var target_d := 0.0
	var speed := 0.0
	var vmax := 52.0
	var gear := 1
	var shift_t := 0.0
	var load := 0.0
	var draft := 0.0
	var finish := -1.0
	var hit_t := 0.0
	var think_t := 0.0
	var home := 2.0
	var path: PackedFloat32Array = PackedFloat32Array()
	var open := 0.0
	var cap := 99.0
	var v_lat := 0.0
	var fuel := 100.0
	var boost_t := 0.0
	var boost_cool := 0.0
	var boost_glow := 0.0 # eased boost for the flames
	var flames: Node3D
	var jets: Node3D # online players only
	var jet_t := 0.0
	var jet_glow := 0.0
	var vs := 0.0
	var vd := 0.0
	var yaw_off := 0.0
	var yaw_rate := 0.0
	var knock_t := 0.0
	var yaw_v := 0.0
	var prev_v := 0.0
	var haz_t := 0.0
	var nm_cool := -9.0
	var rel_prev := 0.0
	# common obstacle interface (dir 0 = racer, not traffic)
	var dir := 0
	var wid := CAR_WID
	var len := CAR_LEN
	var half_len := CAR_HALF_LEN
	var half_wid := CAR_HALF_WID
	var node: Node3D
	var body: Node3D
	var wheels: Array = [] # [{pivot, spin, front}]
	var visible := true
	# online ghost fields (web net.racers: carried on at the last velocity between packets)
	var net_id := ""
	var slot := 0
	var paint := 0 # online: colour and number, the same on every screen
	var is_net := false
	var t_s := 0.0
	var t_d := 0.0
	var t_yaw := 0.0
	var v_s := 0.0
	var v_d := 0.0
	var d_s := 0.0
	var d_d := 0.0
	var d_yaw := 0.0
	var net_age := 0.0
	var net_clock := 0.0
	var net_at := -1.0 # when the last packet was sent, on net_clock
	var acc := 0.0 # from the last packets, so braking and turning carry on between them
	var yaw_v_net := 0.0
	var p_vs := 0.0
	var p_yaw := 0.0
	var seen := false
	var net_y := 0.0
	var bump_t := 0.0


class PlayerProxy:
	var s := 0.0
	var d := 0.0
	var target_d := 0.0
	var speed := 0.0
	var vs := 0.0
	var dir := 0
	var wid := CAR_WID
	var len := CAR_LEN
	var half_len := CAR_HALF_LEN
	var half_wid := CAR_HALF_WID
	var lane_d := 0.0


var _player := PlayerProxy.new()


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 424242
	_shadow_mat = StandardMaterial3D.new()
	_shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shadow_mat.albedo_texture = JRUtil.make_radial_tex(32, 1.6)
	_shadow_mat.albedo_color = Color(0.0, 0.0, 0.0, 0.55)
	_shadow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


func setup(p_route: Route, p_traffic, p_player: RigidBody3D) -> void:
	route = p_route
	traffic = p_traffic
	player = p_player
	_ai_lo = AI_LO_DIVIDED if route.divided else (1.25 - route.road_half)
	_plan_c = int(floor((route.road_half - 1.3 - _ai_lo - 0.1) / PLAN_W)) + 1
	_plan_busy = PackedByteArray()
	_plan_busy.resize(PLAN_N * _plan_c)
	_plan_cost = PackedFloat32Array()
	_plan_cost.resize((PLAN_N + 1) * _plan_c)
	_plan_from = PackedInt32Array()
	_plan_from.resize((PLAN_N + 1) * _plan_c)
	_ai_vmax = _top_speed(false)
	_ai_vmax_boost = _top_speed(true)
	_build_ai_v()
	_build_racers()


func _motor(v: float, boost: bool, g: int) -> float:
	var vmax := 57.0 if boost else 46.5
	var pull: float = [1.30, 1.24, 1.18, 1.13, 1.08, 1.0][clampi(g, 1, 6) - 1]
	return (23.0 if boost else 14.5) * (1.0 - 0.72 * minf(1.0, v / vmax)) * pull - (0.018 + 0.00065 * v) * v


func _top_speed(boost: bool) -> float:
	var v := 40.0
	while _motor(v, boost, 6) > 0.0:
		v += 0.1
	return v


func _build_ai_v() -> void:
	_AI_V = PackedFloat32Array()
	_AI_V.resize(route.N)
	_AI_V.fill(99.0)
	for i in range(5, route.N - 5):
		_AI_V[i] = minf(99.0, sqrt(AI_GRIP / maxf(1.0e-4, absf(route.A[i + 5] - route.A[i - 5]) / 10.0)))
	for i in range(route.N - 2, -1, -1):
		_AI_V[i] = minf(_AI_V[i], sqrt(_AI_V[i + 1] * _AI_V[i + 1] + 1.6 * AI_BRAKE))


func _ai_bend_v(s: float) -> float:
	return _AI_V[clampi(roundi(s), 0, route.N - 1)]


func _grid_slot(i: int) -> Dictionary:
	var row := int(floor(float(i) / 2.0))
	var col := i % 2
	return {"s": 18.0 + float(row) * 7.0, "d": 2.3 if col == 0 else 5.7}


func _build_racers() -> void:
	if not rivals.is_empty():
		return
	for i in AI_DEFS.size():
		var def: Dictionary = AI_DEFS[i]
		var r := Racer.new()
		r.idx = i
		r.name = def.name
		r.color = def.color
		r.plate = def.plate
		r.vmax = _ai_vmax
		r.home = [2.0, 5.6, 9.2][i % 3] + float(i % 3 - 1) * 0.3
		r.path = PackedFloat32Array()
		r.path.resize(PLAN_N + 1)
		r.node = _make_racer_visual(r)
		add_child(r.node)
		rivals.append(r)
		ai_racers.append(r)


## The driver's name over an online car, the same size on screen at any distance.
func _add_name_tag(r: Racer) -> void:
	var tag := Label3D.new()
	tag.text = r.name
	tag.font_size = 48
	tag.outline_size = 14
	tag.pixel_size = 0.0005
	tag.fixed_size = true
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.modulate = r.color.lerp(Color.WHITE, 0.35)
	tag.outline_modulate = Color(0.02, 0.025, 0.035, 0.85)
	tag.position.y = 1.65
	tag.visibility_range_end = 220.0
	r.node.add_child(tag)


func _make_racer_visual(r: Racer) -> Node3D:
	var root := Node3D.new()
	root.name = "Rival_" + r.name
	var body := Node3D.new()
	body.position = Vector3(0.0, 0.42, 0.0)
	root.add_child(body)
	r.body = body
	var holder := Node3D.new()
	holder.position = Vector3(0.0, -0.42, 0.0)
	holder.rotation.y = PI * 0.5 # model: +X forward -> Godot -Z forward
	body.add_child(holder)
	var mi := MeshInstance3D.new()
	mi.mesh = RaceCar.mesh(RaceCar.BODY)
	mi.lod_bias = 4.0 # keep lamps, slats and numbers intact at racing distance
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# racing number: first two digits of the plate, or the grid slot for an online racer
	var digits := r.plate.get_slice(" ", 1)
	var number := int(digits.left(2)) if digits.length() >= 2 else 11 * (r.paint + 1)
	RaceCar.dress(mi, RaceCar.body_mats(r.color, clampi(number, 10, 99), 0.0 if RaceCar.clean else 0.10 + 0.04 * float(r.idx % 4)))
	holder.add_child(mi)
	r.flames = RaceCar.add_flames(body)
	r.flames.position = holder.position # back down to road level
	for wi in 4:
		var front := wi < 2
		var side := 1.0 if (wi % 2 == 0) else -1.0
		var pivot := Node3D.new()
		# visual root sits at road level; wheel pivots are children of root
		pivot.position = Vector3(side * TRACK, WHEEL_R, -FRONT_Z if front else -REAR_Z)
		root.add_child(pivot)
		r.wheels.append({"pivot": pivot, "spin": RaceCar.add_wheel(pivot, side, 1.0 if front else RaceCar.WIDE_REAR), "front": front})
	RaceCar.add_headlight_glow(root)
	# contact shadow on the road
	var sh := MeshInstance3D.new()
	sh.layers = 2
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.6, 4.8)
	pm.material = _shadow_mat
	sh.mesh = pm
	sh.position = Vector3(0.0, 0.035, 0.0)
	sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(sh)
	root.visible = false
	return root


# ============================================================ race reset

func reset_grid() -> void:
	if online:
		for a in net_racers:
			var g := _grid_slot(mini(a.slot, 7)) # room order = grid slots (host first)
			a.s = g.s
			a.d = g.d
			a.target_d = g.d
			a.speed = 0.0
			a.finish = -1.0
			a.hit_t = 0.0
			a.vs = 0.0
			a.vd = 0.0
			a.yaw_off = 0.0
			a.yaw_rate = 0.0
			a.knock_t = 0.0
			a.yaw_v = 0.0
			a.prev_v = 0.0
			a.nm_cool = -9.0
			a.rel_prev = 0.0
			a.t_s = g.s
			a.t_d = g.d
			a.v_s = 0.0
			a.v_d = 0.0
			a.d_s = g.s
			a.d_d = g.d
			a.t_yaw = route.road_angle(g.s)
			a.d_yaw = a.t_yaw
			a.net_age = 0.0
			a.seen = false
			a.net_y = 0.0
			a.bump_t = 0.0
			a.boost_t = 0.0
			a.boost_glow = 0.0
			_place_net(a)
		return
	for i in rivals.size():
		var a: Racer = rivals[i]
		var g := _grid_slot(7 - i) # rivals take slots 7..1; the player takes slot 0
		a.s = g.s
		a.d = g.d
		a.target_d = g.d
		a.speed = 0.0
		a.finish = -1.0
		a.hit_t = 0.0
		a.think_t = 0.0
		a.path.fill(g.d)
		a.open = 0.0
		a.cap = 99.0
		a.v_lat = 0.0
		a.fuel = 100.0
		a.boost_t = 0.0
		a.boost_glow = 0.0
		a.boost_cool = _rng.randf_range(1.5, 5.0)
		a.gear = 1
		a.shift_t = 0.0
		a.load = 0.0
		a.draft = 0.0
		a.vs = 0.0
		a.vd = 0.0
		a.yaw_off = 0.0
		a.yaw_rate = 0.0
		a.knock_t = 0.0
		a.yaw_v = 0.0
		a.prev_v = 0.0
		a.haz_t = 0.0
		a.nm_cool = -9.0
		a.rel_prev = 0.0
		_place_racer(a, 0.0)
	last_rank = 1
	last_overtake_t = -9.0


# ============================================================ online ghosts (web net.racers)

## Swap the 7 AI rivals for the humans in the room: park + hide the AI, spawn a car per other player.
func start_online(players: Array, you_id: String) -> void:
	online = true
	for i in ai_racers.size():
		var a: Racer = ai_racers[i]
		a.node.visible = false
		a.s = -900.0 - float(i) * 40.0
		a.speed = 0.0
		a.knock_t = 0.0
		a.finish = -1.0
		a.vs = 0.0
		a.vd = 0.0
		a.yaw_off = 0.0
		a.yaw_rate = 0.0
	for r in net_racers:
		if r.node != null and is_instance_valid(r.node):
			r.node.queue_free()
	net_racers.clear()
	var idx := 0
	for pi in players.size():
		var p: Dictionary = players[pi]
		var pid := String(p.get("id", ""))
		if pid == you_id:
			continue
		var r := Racer.new()
		r.is_net = true
		r.net_id = pid
		r.slot = pi
		r.idx = idx
		r.name = String(p.get("name", "RIVAL"))
		r.paint = int(p.get("slot", pi))
		r.color = NET_COLORS[posmod(r.paint, NET_COLORS.size())]
		r.plate = ""
		r.vmax = _ai_vmax
		r.home = 2.0
		r.path = PackedFloat32Array()
		r.path.resize(PLAN_N + 1)
		r.node = _make_racer_visual(r)
		r.node.name = "Net_" + r.name
		_add_name_tag(r)
		add_child(r.node)
		net_racers.append(r)
		var g := _grid_slot(mini(pi, 7))
		r.s = g.s
		r.d = g.d
		r.target_d = g.d
		r.t_s = g.s
		r.d_s = g.s
		r.t_d = g.d
		r.d_d = g.d
		r.t_yaw = route.road_angle(g.s)
		r.d_yaw = r.t_yaw
		_place_net(r)
		r.node.visible = true
		idx += 1
	rivals = net_racers


const NET_COLORS := [
	Color("ffd23a"), Color("3a8cff"), Color("3aff8a"), Color("ff8a2a"),
	Color("b06aff"), Color("ff4fd0"), Color("9fe8ff"), Color("f2f6ff"),
]


## Back to the solo AI grid (leaving the room / disconnect).
func stop_online() -> void:
	if not online and net_racers.is_empty():
		return
	online = false
	for r in net_racers:
		if r.node != null and is_instance_valid(r.node):
			r.node.queue_free()
	net_racers.clear()
	rivals = ai_racers
	for a in ai_racers:
		a.node.visible = true
	reset_grid()


## A remote state packet arrived: carry the ghost on at its velocity for the one-way lag.
func apply_net_state(id: String, s: float, d: float, y: float, yaw: float, vs: float, vd: float, fin: float, late: float, nitro := false) -> void:
	for r in net_racers:
		if r.net_id != id:
			continue
		var at := r.net_clock - late
		var gap := at - r.net_at
		if r.seen and gap > 0.015 and gap < 0.5:
			r.acc = lerpf(r.acc, clampf((vs - r.p_vs) / gap, -30.0, 20.0), 0.35)
			r.yaw_v_net = lerpf(r.yaw_v_net, clampf(wrapf(yaw - r.p_yaw, -PI, PI) / gap, -3.0, 3.0), 0.35)
		elif not r.seen or gap >= 0.5:
			r.acc = 0.0
			r.yaw_v_net = 0.0
		r.net_at = at
		r.p_vs = vs
		r.p_yaw = yaw
		var carry := minf(late, 0.3) # a turn or a braking rarely lasts longer
		r.t_s = s + vs * late + 0.5 * r.acc * carry * carry
		r.t_d = d + vd * late
		r.t_yaw = yaw + r.yaw_v_net * carry
		r.v_s = maxf(minf(vs, 0.0), vs + r.acc * carry)
		r.v_d = vd
		if y > r.net_y + 0.02:
			r.jet_t = 0.12 # climbing: thrusters on
		r.net_y = y
		r.boost_t = 1.0 if nitro else 0.0 # drives the flames only
		r.net_age = 0.0
		r.seen = true
		if fin >= 0.0:
			r.finish = fin
		return


## Someone left the room mid-race: remove their ghost.
func drop_missing_net(players_now: Array) -> void:
	var i := net_racers.size() - 1
	while i >= 0:
		var r: Racer = net_racers[i]
		var found := false
		for p in players_now:
			if String(p.get("id", "")) == r.net_id:
				found = true
				break
		if not found and r.finish < 0.0: # whoever finished keeps their place in the results
			if r.node != null and is_instance_valid(r.node):
				r.node.queue_free()
			net_racers.remove_at(i)
			rivals.remove_at(rivals.find(r))
		i -= 1


func _place_net(r: Racer) -> void:
	if r.node == null:
		return
	var fr := route.frame_at(r.s, r.d)
	var yaw: float = r.d_yaw
	var slope := -atan(fr.g) * cos(yaw - fr.a)
	r.node.global_transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, slope), Vector3(fr.x, fr.y + r.net_y, fr.z))


func _update_net_racers(dt: float) -> void:
	# gentle: at 60 m/s a few ms of timing noise is a quarter metre, and chasing it shows up close
	var k := 1.0 - exp(-NET_PULL * dt)
	var kd := 1.0 - exp(-11.0 * dt)
	for r in net_racers:
		r.net_clock += dt
		r.bump_t = maxf(0.0, r.bump_t - dt)
		r.net_age += dt
		if r.seen:
			# carry on at the last known velocity, so the car is where it is now, not where it was
			if r.net_age < 1.0: # longer than a tunnel usually stalls
				if r.net_age < 0.2:
					r.v_s = maxf(minf(r.v_s, 0.0), r.v_s + r.acc * dt)
					r.t_yaw += r.yaw_v_net * dt
					r.d_yaw += r.yaw_v_net * dt
				elif r.net_age > 0.5: # silent: roll to a stop, not on at full speed
					r.v_s *= exp(-4.0 * dt)
					r.v_d *= exp(-4.0 * dt)
				r.t_s += r.v_s * dt
				r.t_d += r.v_d * dt
				r.d_s += r.v_s * dt
				r.d_d += r.v_d * dt
			else:
				r.boost_t = 0.0 # packets stopped
			var err := r.t_s - r.d_s
			if absf(err) > 15.0:
				r.d_s += err
			elif r.v_s < -0.5: # really reversing
				r.d_s += err * k
			else: # too far ahead: slow down and let it catch up; standing still, creep back
				r.d_s += maxf(err * k, -maxf(r.v_s * 0.75, 2.0) * dt)
			r.d_d += (r.t_d - r.d_d) * kd
			r.d_yaw = JRUtil.damp_angle(r.d_yaw, r.t_yaw, 11.0, dt)
		r.s = r.d_s
		r.d = r.d_d
		r.speed = r.v_s
		r.vs = 0.0
		r.vd = 0.0
		r.yaw_off = 0.0
		r.knock_t = 0.0


func _place_racer(a: Racer, dt: float) -> void:
	var fr := route.frame_at(a.s, a.d)
	var yaw: float = fr.a + PI + a.yaw_v + a.yaw_off # rival model forward is local -Z (like the player's)
	var slope := -atan(fr.g) * cos(yaw - fr.a)
	var basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, slope)
	a.node.global_transform = Transform3D(basis, Vector3(fr.x, fr.y, fr.z))


# ============================================================ planning (port of aiPlan/aiThink)

func _heading_d(o) -> float:
	if o is Racer:
		return (o as Racer).target_d
	if o is PlayerProxy:
		return (o as PlayerProxy).target_d
	return o.lane_d


func _obs_speed(o) -> float:
	var dir_mul: float = -1.0 if o.dir < 0 else 1.0
	var mult: float = float(o.dir) if o.dir != 0 else 1.0
	return dir_mul * maxf(0.0, float(o.speed) + mult * float(o.vs))


func _collect_obstacles(a: Racer, look: float) -> Array:
	var out: Array = []
	# traffic: only the s-sorted window around this racer (traffic._sorted is kept sorted by traffic.gd)
	if traffic != null and traffic.active and traffic._sorted.size() > 0:
		var arr: Array = traffic._sorted
		var n: int = arr.size()
		var i: int = traffic._lower_bound_s(arr, a.s - 25.0)
		while i < n:
			var o = arr[i]
			var ds: float = o.s - a.s
			if ds >= look:
				break
			if ds > -25.0 and not (route.divided and o.dir < 0 and o.d < 0.0):
				out.append([o, ds, (a.wid + o.wid) * 0.5 + 0.12])
			i += 1
	for o in rivals:
		if o == a:
			continue
		var ds: float = o.s - a.s
		if ds > -25.0 and ds < look:
			out.append([o, ds, (a.wid + o.wid) * 0.5 + 0.12])
	var pds: float = _player.s - a.s
	if pds > -25.0 and pds < look:
		out.append([_player, pds, (a.wid + _player.wid) * 0.5 + 0.12])
	return out


func _plan_d(c: int) -> float:
	return _ai_lo + 0.1 + float(c) * PLAN_W


func _ai_plan(a: Racer, hold: float, wait: int) -> Dictionary:
	var run: Array = [0.0]
	var v: float = hold if wait > 0 else a.speed
	for k in PLAN_N:
		run.append(float(run[k]) + v * PLAN_DT)
		if k >= wait:
			v = maxf(v, minf(a.vmax, v + 9.0 * PLAN_DT))
	_plan_busy.fill(0)
	_plan_cost.fill(1.0e9)
	var look: float = 40.0 + float(run[PLAN_N]) * (1.0 if route.divided else 1.5)
	for ob in _collect_obstacles(a, look):
		var o = ob[0]
		var ds: float = ob[1]
		var need: float = ob[2]
		var ov := _obs_speed(o)
		var sum_len: float = (a.len + float(o.len)) * 0.5
		var half: float = minf(sum_len + 0.5, maxf(sum_len * 0.9, absf(ds) - 0.05))
		var od: float = o.d
		var ohd := _heading_d(o)
		var d0 := _plan_d(0)
		var c0: int = maxi(0, int(ceil((minf(od, ohd) - need - d0) / PLAN_W)))
		var c1: int = mini(_plan_c - 1, int(floor((maxf(od, ohd) + need - d0) / PLAN_W)))
		for k in PLAN_N:
			var x: float = ds + ov * float(k) * PLAN_DT - float(run[k])
			var y: float = ds + ov * float(k + 1) * PLAN_DT - float(run[k + 1])
			if minf(x, y) < half and maxf(x, y) > -half:
				for c in range(c0, c1 + 1):
					_plan_busy[k * _plan_c + c] = 1
	var start := clampi(roundi((a.d - _plan_d(0)) / PLAN_W), 0, _plan_c - 1)
	var reach: int = maxi(1, int(floor(minf(6.5, 1.2 + a.speed * 0.2) * PLAN_DT * 0.9 / PLAN_W)))
	_plan_cost[start] = 0.0
	var end := 0
	var end_c := start
	var gain := -1.0e9
	for k in PLAN_N:
		var alive := false
		for c in _plan_c:
			var was: float = _plan_cost[k * _plan_c + c]
			if was > 1.0e8 or (k > 0 and _plan_busy[k * _plan_c + c] != 0):
				continue
			var n_lo: int = maxi(0, c - reach)
			var n_hi: int = mini(_plan_c - 1, c + reach)
			for n in range(n_lo, n_hi + 1):
				if _plan_busy[k * _plan_c + n] != 0:
					continue
				var to: int = (k + 1) * _plan_c + n
				var d := _plan_d(n)
				var cost: float = was + float(absf(float(n - c))) * (0.2 + 0.02 * float(k)) + (0.2 if d < 0.0 else 0.0) + absf(d - a.home) * 0.02
				if cost < _plan_cost[to]:
					_plan_cost[to] = cost
					_plan_from[to] = c
					alive = true
		if not alive:
			break
		for n in _plan_c:
			var cost: float = _plan_cost[(k + 1) * _plan_c + n]
			if cost > 1.0e8:
				continue
			var left: float = float(PLAN_N - 1 - k) * PLAN_DT
			var bonus: float = left * 10.0 if (_plan_d(n) > 1.0 or route.divided) else (-25.0 if left > 0.0 else 0.0)
			var g: float = float(run[k + 1]) - cost + bonus
			if g > gain:
				gain = g
				end = k + 1
				end_c = n
	var path := PackedFloat32Array()
	path.resize(PLAN_N + 1)
	path.fill(_plan_d(end_c))
	var cc := end_c
	for k in range(end, 0, -1):
		path[k] = _plan_d(cc)
		cc = _plan_from[k * _plan_c + cc]
	path[0] = a.d
	return {"path": path, "open": float(end) * PLAN_DT, "gain": gain, "cap": (maxf(hold, 1.0) if wait > 0 else 99.0)}


func _ai_think(a: Racer, finish_s: float, player_s: float) -> void:
	var plan := _ai_plan(a, 0.0, 0)
	if plan.open < 4.0:
		var tries: Array = [[0.0, 4], [0.0, 8]] if a.speed < 5.0 else [[1.0, 3], [1.0, 6], [0.7, 4], [0.4, 6]]
		for tr in tries:
			var k: float = tr[0]
			var wait: int = tr[1]
			var p := _ai_plan(a, minf(a.speed, maxf(a.speed * k, 8.0 if k > 0.0 else k)), wait)
			if p.gain > plan.gain + 1.0:
				plan = p
	a.path = plan.path
	a.open = plan.open
	a.cap = plan.cap
	a.target_d = a.path[1]
	# nitro on a clear straight, saved to last to the line, thrown early when the player is near
	var left: float = 1.0 - a.s / finish_s
	var near: bool = absf(player_s - a.s) < 60.0
	var straight: bool = minf(_ai_bend_v(a.s + 40.0), _ai_bend_v(a.s + 90.0)) > a.vmax * (_ai_vmax_boost / _ai_vmax) * 0.9
	if a.boost_t <= 0.0 and a.boost_cool <= 0.0 and a.hit_t <= 0.0 and a.speed > 12.0 and straight and a.open > 2.6 and a.fuel > maxf(8.0, left * 100.0 - (30.0 if near else 8.0)):
		a.boost_t = _rng.randf_range(1.8, 3.4)
	elif a.boost_t > 0.0 and (a.open < 1.0 or not straight):
		a.boost_t = 0.0


func _clear_from(a: Racer, v: float, o, ds: float) -> float:
	var need: float = (a.wid + o.wid) * 0.5 + 0.12
	var vo := _obs_speed(o)
	var gap: float = maxf(0.0, ds - (a.len + float(o.len)) * 0.5 - 1.2)
	var k: int = mini(PLAN_N, int(floor(gap / maxf(a.speed - vo, 0.1) / PLAN_DT)))
	var planned_d: float = a.d if (k == 0 or a.path.size() == 0) else a.path[k]
	if absf(float(o.d) - planned_d) >= need:
		return v
	if gap < 1.0 and ds > (a.len + float(o.len)) * 0.5 + 0.3:
		return minf(v, maxf(vo, 2.5))
	return minf(v, sqrt(maxf(0.0, vo) * maxf(0.0, vo) + 2.0 * AI_BRAKE * 0.7 * gap * (0.5 if vo < 0.0 else 1.0)))


func _ai_clear_speed(a: Racer) -> float:
	var v: float = a.cap
	var max_ds: float = 30.0 + a.speed * 2.0
	if traffic != null and traffic.active and traffic._sorted.size() > 0:
		var arr: Array = traffic._sorted
		var n: int = arr.size()
		var i: int = traffic._lower_bound_s(arr, a.s)
		while i < n:
			var o = arr[i]
			var ds: float = o.s - a.s
			if ds > max_ds:
				break
			if ds > 0.0 and not (route.divided and o.dir < 0 and o.d < 0.0):
				v = _clear_from(a, v, o, ds)
			i += 1
	for o in rivals:
		if o == a:
			continue
		var ds: float = o.s - a.s
		if ds > 0.0 and ds < max_ds:
			v = _clear_from(a, v, o, ds)
	var pds: float = _player.s - a.s
	if pds > 0.0 and pds < max_ds:
		v = _clear_from(a, v, _player, pds)
	return v


# ============================================================ per-frame tick

func set_player_proxy(car: RigidBody3D) -> void:
	_player.s = car.road_s
	_player.d = car.road_d
	_player.target_d = car.road_d
	_player.speed = maxf(0.0, car.v_f)
	_player.vs = 0.0


func tick(dt: float, state: String, p_race_time: float, car: RigidBody3D) -> void:
	if not active or route == null or rivals.is_empty():
		return
	last_hit = 0.0
	race_state = state
	race_time = p_race_time
	_t += dt
	set_player_proxy(car)
	var finish_s := route.finish_s
	if online:
		_update_net_racers(dt)
	else:
		for a in rivals:
			_update_racer(a, dt, finish_s)
	# player <-> rivals (momentum model)
	for a in rivals:
		if absf(a.s - _player.s) < 30.0:
			_collide_player_racer(a, car)
			if a.is_net: # the push stays and eases out, instead of snapping back next frame
				a.d_s = a.s
				a.d_d = a.d
	# rivals <-> traffic (traffic edges: traffic vehicles bounce off racers so nothing phases)
	if traffic != null:
		_collide_racers_traffic()
		for a in net_racers: # traffic gives way here; what it does to a remote car is its driver's to say
			a.s = a.d_s
			a.d = a.d_d
			a.speed = a.v_s
	_update_visuals(dt, car)


func _update_racer(a: Racer, dt: float, finish_s: float) -> void:
	if a.haz_t > 0.0:
		a.haz_t -= dt
	if a.knock_t > 0.0:
		a.knock_t -= dt
		a.boost_t = 0.0
		a.load = 0.0
		a.s += (a.speed + a.vs) * dt
		a.d += a.vd * dt
		a.vs *= exp(-1.75 * dt)
		a.vd *= exp(-2.3 * dt)
		a.speed = maxf(0.0, a.speed - (5.5 + absf(a.yaw_off) * 7.0) * dt)
		a.yaw_off += a.yaw_rate * dt
		a.yaw_rate += (-a.yaw_off * 2.7 - a.yaw_rate * 1.45) * dt
		var d_lim: float = route.road_half - 1.2
		var d_low: float = 1.2 if route.divided else -d_lim
		if a.d > d_lim:
			a.d = d_lim
			if a.vd > 0.0:
				a.vd *= -0.3
			a.vs *= 0.75
		elif a.d < d_low:
			a.d = d_low
			if a.vd < 0.0:
				a.vd *= -0.3
			a.vs *= 0.75
		if a.knock_t <= 0.0:
			a.speed = maxf(0.0, a.speed + a.vs)
			a.vs = 0.0
			a.vd = 0.0
			a.yaw_rate = 0.0
			a.think_t = 0.0
			a.v_lat = 0.0
			a.boost_t = 0.0
			a.target_d = clampf(a.d, _ai_lo + 0.1, route.road_half - 1.3)
			a.path.fill(a.target_d)
		if a.finish < 0.0 and a.s >= finish_s:
			a.finish = race_time
		a.yaw_v = JRUtil.damp(a.yaw_v, 0.0, 4.0, dt)
		a.prev_v = a.speed
		return
	a.think_t -= dt
	var racing := race_state == "race"
	a.boost_cool -= dt
	if racing:
		a.fuel = maxf(0.0, a.fuel - (0.38 + (5.2 if a.boost_t > 0.0 else 0.0)) * dt)
	if a.boost_t > 0.0:
		a.boost_t -= dt
		if a.boost_t <= 0.0 or a.fuel <= 0.0 or not racing:
			a.boost_t = 0.0
			a.boost_cool = _rng.randf_range(1.5, 4.0)
	var boosting := a.boost_t > 0.0
	var v_target: float = minf(a.vmax * 1.5, _ai_bend_v(a.s))
	if a.hit_t > 0.0:
		a.hit_t -= dt
		v_target *= 0.9
	if race_state == "countdown" or race_state == "title":
		v_target = 0.0
	elif race_state == "finished" or race_state == "result":
		v_target = minf(v_target, 16.0)
	if a.think_t <= 0.0 and racing:
		_ai_think(a, finish_s, _player.s)
		a.think_t = 0.12 + _rng.randf_range(0.0, 0.06)
	v_target = minf(v_target, _ai_clear_speed(a))
	a.load = 0.0 if (a.shift_t > 0.0 or a.speed > v_target + 0.3 or not racing) else 1.0
	# the player's gearbox and motor: drive cut for each shift, hills push 2.4x
	var kmh := a.speed * 3.6
	a.shift_t = maxf(0.0, a.shift_t - dt)
	if a.gear < 6 and kmh >= [30.0, 56.0, 85.0, 117.0, 153.0, 240.0][a.gear - 1] - 0.3:
		a.gear += 1
		a.shift_t = 0.20 * (0.82 + 0.18 * float(a.gear - 2) / 4.0)
	elif a.gear > 1 and kmh <= [30.0, 56.0, 85.0, 117.0, 153.0, 240.0][a.gear - 2] * 0.82:
		a.gear -= 1
	# slipstream / close-call fuel
	var tow := 0.0
	if racing:
		tow = _scan_tow(a, dt)
	a.draft = JRUtil.damp(a.draft, tow, 1.6 if tow > 0.0 else 2.5, dt)
	if a.speed < v_target:
		var acc: float = (-1.2 - (0.018 + 0.00065 * a.speed) * a.speed if a.shift_t > 0.0 else _motor(a.speed, boosting, a.gear)) - 17.0 * route.grade_at(a.s) * 2.4 + a.draft * 3.2
		a.speed = clampf(a.speed + acc * dt, 0.0, v_target)
	else:
		a.speed = maxf(v_target, a.speed - AI_BRAKE * dt)
	# steer laterally
	var m_lat: float = minf(6.5, 1.2 + a.speed * 0.2)
	a.v_lat = JRUtil.damp(a.v_lat, clampf((a.target_d - a.d) * 3.2, -m_lat, m_lat), 11.0, dt)
	a.d += a.v_lat * dt
	a.d = clampf(a.d, _ai_lo, route.road_half - 1.25)
	if a.speed > 0.01:
		a.s += a.speed * dt
	if a.finish < 0.0 and a.s >= finish_s:
		a.finish = race_time
	# nose follows the lane change; body leans
	a.yaw_v = JRUtil.damp(a.yaw_v, atan2(a.v_lat, a.speed + 6.0) if a.speed > 4.0 else 0.0, 6.0, dt)
	a.yaw_off = JRUtil.damp(a.yaw_off, 0.0, 3.0, dt)


func _tow_from(a: Racer, o, ds: float, dt: float, tow: float) -> float:
	if o.dir < 0:
		return tow
	var side: float = absf(o.d - a.d)
	var m: float = ds - float(o.half_len) - a.half_len
	if a.speed > 20.0 and m > 0.0 and m < 22.0 and side < float(o.half_wid) + 0.5:
		tow = 1.0
	var gap: float = side - float(o.half_wid) - a.half_wid - 0.25
	if a.speed > 12.0 and ds <= 0.0 and ds + (a.speed - _obs_speed(o)) * dt > 0.0 and gap > -0.05 and gap < 1.15:
		a.fuel = minf(100.0, a.fuel + 2.0 * dt)
	return tow


func _scan_tow(a: Racer, dt: float) -> float:
	var tow := 0.0
	if traffic != null and traffic.active and traffic._sorted.size() > 0:
		var arr: Array = traffic._sorted
		var n: int = arr.size()
		var i: int = traffic._lower_bound_s(arr, a.s - 30.0)
		while i < n:
			var o = arr[i]
			var ds: float = o.s - a.s
			if ds >= 40.0:
				break
			tow = _tow_from(a, o, ds, dt, tow)
			i += 1
	for o in rivals:
		if o == a:
			continue
		var ds: float = o.s - a.s
		if ds > -30.0 and ds < 40.0:
			tow = _tow_from(a, o, ds, dt, tow)
	var pds: float = _player.s - a.s
	if pds > -30.0 and pds < 40.0:
		tow = _tow_from(a, _player, pds, dt, tow)
	return tow


func _update_visuals(dt: float, car: RigidBody3D) -> void:
	var ps: float = car.road_s
	for a in rivals:
		var vis: bool = absf(a.s - ps) < 360.0
		if a.node.visible != vis:
			a.node.visible = vis
		if not vis:
			continue
		var ang0: float = route.road_angle(a.s)
		var ang_a: float = route.road_angle(minf(a.s + 20.0, route.L))
		var fr := route.frame_at(a.s, a.d)
		var yaw: float = a.d_yaw if a.is_net else (fr.a + PI + a.yaw_v + a.yaw_off)
		var slope := -atan(fr.g) * cos(yaw - fr.a)
		a.node.global_transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, slope), Vector3(fr.x, fr.y + a.net_y, fr.z))
		# body lean out of bends/lane changes + squat
		var bend: float = wrapf(ang_a - ang0, -PI, PI) / 20.0 * a.speed
		if a.body != null:
			# Godot model forward = -Z: negative roll leans the body out of the turn
			a.body.rotation.z = JRUtil.damp(a.body.rotation.z, -clampf(a.speed * bend * 0.0024 + a.v_lat * 0.014, -0.08, 0.08), 7.0, dt)
			var accel: float = a.acc if a.is_net else ((a.speed - a.prev_v) / dt if dt > 0.0 else 0.0)
			a.body.rotation.x = JRUtil.damp(a.body.rotation.x, clampf(accel * 0.0034, -0.04, 0.05), 7.0, dt)
		a.prev_v = a.speed
		var boosting := a.boost_t > 0.0
		a.boost_glow = JRUtil.damp(a.boost_glow, 1.0 if boosting else 0.0, 18.0 if boosting else 10.0, dt)
		RaceCar.update_flames(a.flames, a.boost_glow, _t + float(a.idx))
		if a.is_net:
			if a.jets == null:
				a.jets = RaceCar.add_jets(a.node)
			a.jet_t = maxf(0.0, a.jet_t - dt)
			a.jet_glow = JRUtil.damp(a.jet_glow, 1.0 if a.jet_t > 0.0 else 0.0, 30.0 if a.jet_t > 0.0 else 12.0, dt)
			RaceCar.update_jets(a.jets, a.jet_glow, _t, a.net_y)
		for w in a.wheels:
			var sp: Node3D = w.spin
			sp.rotation.x -= a.speed / WHEEL_R * dt
			if w.front:
				(w.pivot as Node3D).rotation.y = clampf(a.v_lat * 0.09 + bend * 0.25, -0.3, 0.3)


# ============================================================ collisions

## player <-> rival (web collideWith for a racer: same momentum model as traffic)
func _collide_player_racer(a: Racer, car: RigidBody3D) -> void:
	var jump_h: float = maxf(0.0, car.global_position.y - 0.5115 - car.road_y)
	if jump_h > 1.18:
		return
	var ds: float = a.s - car.road_s
	var dd: float = a.d - car.road_d
	var o_s: float = (CAR_HALF_LEN + a.half_len) * 0.94 - absf(ds)
	var o_d: float = (CAR_HALF_WID + a.half_wid) * 0.92 - absf(dd)
	# once touching, a few cm of play still counts as touching: they push, instead of tapping again and again
	var skin: float = 0.15 if car.touched(a, 0.1) else 0.0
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
	var c_s: float = absf(lin.x * tx + lin.z * tz - a.speed - a.vs)
	var c_d: float = absf(lin.x * nx + lin.z * nz - a.vd)
	var along: bool = car.contact_along(a, o_s < o_d or (o_d > 0.35 and o_s / maxf(c_s, 1.0) < o_d / maxf(c_d, 1.0)), o_s, o_d)
	if along:
		push_s = -(1.0 if ds >= 0.0 else -1.0) * (o_s + 0.03)
	else:
		push_d = -(1.0 if dd >= 0.0 else -1.0) * (o_d + 0.03)
	var wpx: float = tx * push_s + nx * push_d
	var wpz: float = tz * push_s + nz * push_d
	var pl: float = sqrt(wpx * wpx + wpz * wpz)
	if pl < 1e-6:
		pl = 1.0
	var n_x := wpx / pl
	var n_z := wpz / pl
	# leave them just touching: pushed clear apart, they would only crash again a moment later
	var sep: float = 0.55 * maxf(0.0, pl - 0.08 - skin) / pl
	car.nudge(wpx * sep, wpz * sep)
	a.s -= push_s * sep
	var d_hi: float = route.road_half - 1.2 + (route.verge if a.is_net else 0.0) # friends may be on the grass
	a.d = clampf(a.d - push_d * sep, 1.2 if route.divided else -d_hi, d_hi)
	var m_p := 1400.0
	var m_e := 1400.0
	var ang: float = route.road_angle(a.s)
	var e_tx := sin(ang)
	var e_tz := cos(ang)
	var e_nx := e_tz
	var e_nz := -e_tx
	var evs: float = a.speed + a.vs
	var evx: float = e_tx * evs + e_nx * a.vd
	var evz: float = e_tz * evs + e_nz * a.vd
	var vn: float = (lin.x - evx) * n_x + (lin.z - evz) * n_z
	var hit: float = maxf(0.0, -vn)
	var rub: float = absf((lin.x - evx) * -n_z + (lin.z - evz) * n_x)
	var fresh: bool = car.touch(a, (hit + minf(2.5, rub * 0.1)) if vn < 0.0 else 0.0, along)
	if rub > 4.0 and not along:
		car.scraped.emit(rub)
	if vn < 0.0 and not (a.is_net and a.bump_t > 0.0): # just hit: keep them apart, no second impulse
		var cp_s: float = (maxf(car.road_s - CAR_HALF_LEN, a.s - a.half_len) + minf(car.road_s + CAR_HALF_LEN, a.s + a.half_len)) * 0.5
		var cp_d: float = (maxf(car.road_d - CAR_HALF_WID, a.d - a.half_wid) + minf(car.road_d + CAR_HALF_WID, a.d + a.half_wid)) * 0.5
		if fresh:
			car.dent(cp_s - car.road_s, cp_d - car.road_d, push_s, push_d, hit)
			player_hit.emit(route.point_at(cp_s, cp_d, 0.6), hit + minf(2.5, rub * 0.1), Vector3(n_x, 0.25, n_z))
		var m_eff: float = 1.0 / (1.0 / m_p + 1.0 / m_e)
		var j: float = -(1.08 if fresh else 1.0) * vn * m_eff
		var vn_before: float = lin.x * n_x + lin.z * n_z
		lin.x += n_x * (j / m_p)
		lin.z += n_z * (j / m_p)
		var dvx: float = -n_x * (j / m_e)
		var dvz: float = -n_z * (j / m_e)
		var vn_after: float = lin.x * n_x + lin.z * n_z
		var max_away: float = 0.8 + minf(2.2, absf(vn) * 0.12)
		if vn_after > max_away and vn_before < 0.5: # already moving that way = hit from behind: a push, not a throw
			var excess: float = vn_after - max_away
			lin.x -= n_x * excess
			lin.z -= n_z * excess
			var extra_j: float = excess * m_p
			dvx -= n_x * (extra_j / m_e)
			dvz -= n_z * (extra_j / m_e)
			j += extra_j
		var t_x: float = -n_z
		var t_z: float = n_x
		var vt: float = (lin.x - evx) * t_x + (lin.z - evz) * t_z
		var jt: float = clampf(vt * m_eff, -0.18 * j, 0.18 * j)
		lin.x -= t_x * (jt / m_p)
		lin.z -= t_z * (jt / m_p)
		dvx += t_x * (jt / m_e)
		dvz += t_z * (jt / m_e)
		var e_side: float = signf(dd) if dd != 0.0 else 1.0
		var ahead: float = 1.0 if ds > 0.0 else -1.0
		var yaw_kick: float = -e_side * ahead * (j / m_p) * 0.055
		car.add_yaw_kick(yaw_kick)
		var p_side: float = signf(car.road_d - a.d) if car.road_d != a.d else 1.0
		var p_ahead: float = 1.0 if car.road_s - a.s > 0.0 else -1.0
		var yaw_kick_e: float = clampf(p_side * p_ahead * (j / m_e) * 0.085, -3.4, 3.4)
		var dv_f: float = dvx * e_tx + dvz * e_tz
		var dv_l: float = dvx * e_nx + dvz * e_nz
		var shaken: bool = a.knock_t > 0.0 or absf(a.yaw_off) > 0.1
		if hit > (6.0 if shaken else 3.0):
			a.knock_t = maxf(a.knock_t, KNOCK_TIME * (0.82 + minf(0.45, absf(dv_f) * 0.014)))
		if a.knock_t > 0.0:
			a.vs = clampf(a.vs + dv_f, -32.0, 28.0)
			a.vd = clampf(a.vd + dv_l, -13.0, 13.0)
			a.yaw_rate = clampf(a.yaw_rate + yaw_kick_e, -5.2, 5.2)
		else:
			a.speed = clampf(a.speed + dv_f, 0.0, maxf(a.speed, a.vmax))
		a.hit_t = 0.9
		a.think_t = 0.0
		a.haz_t = 6.0 if hit > 8.0 else a.haz_t
		if a.is_net and hit > 1.0: # leaning on each other: each side works out its own half
			a.bump_t = 0.3 # one hit, one message; also ignores their report of the same hit
			net_bump.emit(a, dvx, dvz) # web net.bump(ent, dvx, dvz): its driver takes the impulse
		var pow: float = hit
		if fresh:
			car.cam_shake = maxf(car.cam_shake, clampf(pow * 0.055 - 0.05, 0.04, 1.5))
		last_hit = maxf(last_hit, clampf(pow / 18.0, 0.0, 1.3))
	car.linear_velocity = Vector3(lin.x, car.linear_velocity.y, lin.z)


## traffic <-> rival physical collisions (web collideTrafficRacer)
func _collide_racers_traffic() -> void:
	if traffic == null or not traffic.active or traffic._sorted.size() == 0:
		return
	var arr: Array = traffic._sorted
	var n: int = arr.size()
	for a in rivals:
		var i: int = traffic._lower_bound_s(arr, a.s - 15.0)
		while i < n:
			var e = arr[i]
			if e.s - a.s > 15.0:
				break
			i += 1
			if absf(e.s - a.s) > 15.0 or absf(e.d - a.d) > 2.8:
				continue
			var ds: float = a.s - e.s
			var dd: float = a.d - e.d
			var o_s: float = (e.len + a.len) * 0.5 * 0.9 - absf(ds)
			var o_d: float = (e.wid + a.wid) * 0.5 * 0.9 - absf(dd)
			if o_s <= 0.0 or o_d <= 0.0:
				continue
			if o_s < o_d * 1.3:
				var sgn: float = signf(ds) if ds != 0.0 else 1.0
				a.s += sgn * o_s * 0.6
				e.s -= sgn * o_s * 0.5
				if e.dir > 0:
					if ds > 0.0:
						# rival ahead: traffic rams it -> traffic backs off, rival gets a shove
						e.speed = minf(e.speed, maxf(0.0, a.speed * 0.88))
						a.speed = minf(a.vmax * 1.03, a.speed + maxf(0.0, e.speed * 0.2))
					else:
						# rival rear-ends traffic -> rival slows, traffic is shunted
						a.speed = minf(a.speed, maxf(e.speed * 0.95, a.speed * 0.72))
						e.speed = minf(e.base_speed + 3.5, maxf(e.speed, a.speed * 0.98 + 0.5))
				else:
					# head-on with oncoming traffic
					a.speed *= 0.5
					e.speed *= 0.5
					# nose to nose neither can drive on: slide apart, the rival to its own side of the road
					a.d += 0.02
					e.d -= 0.02
			else:
				var sgn: float = signf(dd) if dd != 0.0 else 1.0
				a.d += sgn * o_d * 0.6
				e.d -= sgn * o_d * 0.45
				if a.hit_t <= 0.0:
					a.speed *= 0.95
					e.speed *= 0.96
			a.d = clampf(a.d, _ai_lo, route.road_half - 1.2)
			a.think_t = 0.0
			a.hit_t = maxf(a.hit_t, 0.5)


# ============================================================ standings

## live rank of the player (1 = leading) & rival closest ahead/behind
func player_rank(player_s: float, player_finish: float, player_finished: bool) -> int:
	var rank := 1
	for a in rivals:
		if a.finish >= 0.0:
			if not player_finished or player_finish < 0.0 or a.finish < player_finish:
				rank += 1
		elif not player_finished and a.s > player_s:
			rank += 1
	return rank


func finish_rank(player_finish: float) -> int:
	var rank := 1
	for a in rivals:
		if a.finish >= 0.0 and a.finish < player_finish:
			rank += 1
	return rank
