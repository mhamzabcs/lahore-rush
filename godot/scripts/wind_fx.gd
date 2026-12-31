extends MeshInstance3D
## Slipstream wind ribbons around the player car (port of makeSlipstreamFx in src/25_roadster.js):
## 24 additive light-cyan ribbon strips — moving slipstream wisps hugging the flanks / roof edges
## (draft, plus a burst when pulling out of a tow), wing-tip vortices, and raw-speed wake ribbons
## off the rear bumper / wheel arches above ~137 km/h. Built in car-local space (forward = -Z).

const SIDE := 8
const ROOF := 4
const WING := 2
const FAST_BUMPER := 4
const FAST_SIDE := 6
const N := SIDE + ROOF + WING + FAST_BUMPER + FAST_SIDE
const SEG := 8
const PTS := SEG + 1

var _ribbons: Array = []
var _flow := 0.0
var _stretch := 1.0 # the ribbons behind the car grow longer above 216 km/h
var _t := 0.0
var _im: ImmediateMesh
var _mat: StandardMaterial3D


func _ready() -> void:
	name = "WindFx"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 100.0
	visible = false
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_mat.albedo_texture = JRUtil.make_wind_tex()
	_mat.albedo_color = Color(0.46, 0.5, 0.58, 1.0)
	_mat.vertex_color_use_as_albedo = true
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	if "disable_fog" in _mat:
		_mat.set("disable_fog", true)
	_im = ImmediateMesh.new()
	# one invisible triangle, so main's shader warm-up has something to draw
	_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 3:
		_im.surface_set_color(Color.BLACK)
		_im.surface_set_uv(Vector2.ZERO)
		_im.surface_add_vertex(Vector3.ZERO)
	_im.surface_end()
	mesh = _im
	material_override = _mat
	_build_ribbons()


func _rnd(seed_box: Array) -> float:
	seed_box[0] = (int(seed_box[0]) * 16807) % 2147483647
	return float(int(seed_box[0]) - 1) / 2147483646.0


func _build_ribbons() -> void:
	_ribbons.clear()
	if not _ribbons.is_empty():
		return
	var seed_box: Array = [23]
	var fast0 := SIDE + ROOF + WING
	for i in N:
		var kind := 0
		if i < SIDE:
			kind = 0
		elif i < SIDE + ROOF:
			kind = 1
		elif i < fast0:
			kind = 2
		elif i < fast0 + FAST_BUMPER:
			kind = 3
		else:
			kind = 4
		var side := 1.0 if (i % 2 == 0) else -1.0
		var fast := kind >= 3
		var j := 0
		if kind == 3:
			j = (i - fast0) >> 1
		elif kind == 4:
			j = (i - fast0 - FAST_BUMPER) >> 1
		var r := {"kind": kind, "side": side, "fast": fast, "ph": _rnd(seed_box) * TAU, "off": _rnd(seed_box), "amp": 0.035 + _rnd(seed_box) * 0.045}
		if kind == 0:
			r["y"] = 0.24 + _rnd(seed_box) * 0.68
			r["speed"] = 9.5 + _rnd(seed_box) * 5.5
			r["len"] = 2.4 + _rnd(seed_box) * 1.0
			r["w"] = 0.055 + _rnd(seed_box) * 0.04
			r["lum"] = 0.7 + _rnd(seed_box) * 0.3
		elif kind == 1:
			r["speed"] = 9.5 + _rnd(seed_box) * 5.5
			r["len"] = 2.0 + _rnd(seed_box) * 0.6
			r["w"] = 0.045 + _rnd(seed_box) * 0.025
			r["lum"] = 0.55 + _rnd(seed_box) * 0.2
		elif kind == 2:
			r["speed"] = 0.0
			r["len"] = 2.3 + _rnd(seed_box) * 0.7
			r["w"] = 0.034 + _rnd(seed_box) * 0.016
			r["lum"] = 0.7 + _rnd(seed_box) * 0.3
		elif kind == 3:
			r["x0"] = 0.55 + float(j) * 0.28
			r["y"] = 0.2 + _rnd(seed_box) * 0.1
			r["z0"] = -2.2
			r["speed"] = 15.0 + _rnd(seed_box) * 5.0
			r["len"] = 2.2 + _rnd(seed_box) * 0.9
			r["w"] = 0.038 + _rnd(seed_box) * 0.02
			r["amp"] = 0.018 + _rnd(seed_box) * 0.022
			r["lum"] = 0.6 + _rnd(seed_box) * 0.18
		else:
			r["x0"] = 1.0 + _rnd(seed_box) * 0.03
			r["y"] = 0.26 + _rnd(seed_box) * 0.32
			r["z0"] = -1.35 - _rnd(seed_box) * 0.5
			r["speed"] = 15.0 + _rnd(seed_box) * 5.0
			r["len"] = 1.9 + _rnd(seed_box) * 0.8
			r["w"] = 0.034 + _rnd(seed_box) * 0.018
			r["amp"] = 0.018 + _rnd(seed_box) * 0.02
			r["lum"] = 0.55 + _rnd(seed_box) * 0.18
		_ribbons.append(r)


static func _ss(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## web point(): u 0 at the front/head → 1 at the tail; returns car-local Godot coords (forward = -Z)
func _point(r: Dictionary, u: float, z_head: float, time: float) -> Vector3:
	var kind: int = r.kind
	var side: float = r.side
	if kind == 0:
		var z: float = z_head - u * float(r.len)
		var arch := sin(clampf((z + 1.2) / 3.8, 0.0, 1.0) * PI)
		return Vector3(side * (1.07 + 0.04 * u + 0.035 * arch + float(r.amp) * sin(z * 0.85 + float(r.ph) + time * 1.9)), float(r.y) + 0.07 * u + 0.03 * sin(z * 1.2 + float(r.ph)), -z)
	if kind == 1:
		var z: float = z_head - u * float(r.len)
		return Vector3(side * (0.6 + 0.04 * u + float(r.amp) * 0.6 * sin(z * 1.0 + float(r.ph) + time * 2.0)), 1.015 + 0.045 * u + 0.035 * sin(z * 1.15 + float(r.ph) * 1.4 + time * 1.6), -z)
	if kind == 2:
		var z: float = -2.2 - u * float(r.len)
		var wav := sin(u * 4.6 - time * 7.0 + float(r.ph))
		return Vector3(side * (0.9 + 0.03 * u + 0.055 * wav * u), 0.92 + 0.075 * sin(u * 3.8 + float(r.ph) + time * 5.5) * (0.25 + 0.75 * u) + 0.05 * u, -z)
	if kind == 3:
		var z: float = float(r.z0) - u * float(r.len) * _stretch
		return Vector3(side * (float(r.x0) + 0.11 * u + float(r.amp) * sin(u * 3.2 - time * 6.5 + float(r.ph)) * u), float(r.y) + 0.04 * u + 0.02 * sin(u * 3.8 + float(r.ph) + time * 5.0) * (0.3 + 0.7 * u), -z)
	var z4: float = float(r.z0) - u * float(r.len) * _stretch
	return Vector3(side * (float(r.x0) + 0.1 * u + float(r.amp) * sin(u * 3.0 - time * 6.0 + float(r.ph)) * u), float(r.y) - 0.02 * u + 0.028 * sin(u * 3.4 + float(r.ph) + time * 4.5) * (0.25 + 0.75 * u), -z4)


func reset() -> void:
	visible = false
	_flow = 0.0
	_t = 0.0


## dt frame seconds, draft 0..1, wind speedWind(vF), burst slipBurst, cam_local camera in car space
func update(dt: float, draft: float, wind: float, burst: float, cam_local: Vector3, live: bool) -> void:
	var slip_amp := clampf(draft * 0.72 + burst * 0.85, 0.0, 1.45)
	var fast_amp := clampf(wind * 1.0 + burst * 0.08, 0.0, 1.6)
	if not live or maxf(slip_amp, fast_amp) < 0.025:
		visible = false
		return
	visible = true
	_t += dt
	var time := _t
	_flow += dt * (1.0 + burst * 0.8)
	_stretch = 1.0 + maxf(0.0, wind - 1.0) * 1.2
	_im.clear_surfaces()
	_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in N:
		var r: Dictionary = _ribbons[i]
		var fast: bool = r.fast
		var amp := fast_amp if fast else slip_amp
		var z_head := 0.0
		var head_in := 1.0
		var head_out := 1.0
		var kind: int = r.kind
		if kind < 2:
			var z0 := 3.4
			var span := 8.2
			var prog := fposmod(_flow * float(r.speed) + float(r.off) * span, span)
			z_head = z0 - prog
			head_in = _ss(z0, z0 - 0.45, z_head)
			head_out = _ss(z0 - span + 0.3, z0 - span + 1.6, z_head)
		var anchored := kind >= 2
		var boost := (0.8 + 0.55 * burst) if kind == 2 else 1.0
		var pa := Vector3.ZERO
		var pb := Vector3.ZERO
		var prev_a := Vector3.ZERO
		var prev_b := Vector3.ZERO
		var prev_col := Color.WHITE
		var prev_v := 0.0
		for s in PTS:
			var u := float(s) / float(SEG)
			var p := _point(r, u, z_head, time)
			var q: Vector3
			if s < SEG:
				q = _point(r, float(s + 1) / float(SEG), z_head, time)
			else:
				q = _point(r, float(s - 0.001) / float(SEG), z_head, time)
			var tan_v: Vector3 = (q - p).normalized() if s < SEG else (p - q).normalized()
			var view: Vector3 = (cam_local - p).normalized()
			var sv: Vector3 = tan_v.cross(view).normalized()
			var taper := pow(sin(PI * clampf(u, 0.001, 0.999)), 0.9)
			var fade_end := pow(1.0 - u, 1.2) * minf(1.0, 0.4 + u * 8.0)
			var fade := fade_end if anchored else taper
			var wt := (pow(1.0 - u, 0.75) * minf(1.0, 0.5 + u * 10.0)) if anchored else taper
			var w: float = float(r.w) * wt * (0.72 + 0.25 * minf(1.6, amp)) * 0.82
			var pulse := (0.78 + 0.22 * sin(u * 6.0 - time * (9.0 + float(r.speed) * 0.4) + float(r.ph))) if fast else 1.0
			var a: float = fade * head_in * head_out * float(r.lum) * boost * pulse * minf(1.6, amp)
			var tr := 0.72 if fast else 0.62
			var tg := 0.9 if fast else 0.88
			var cmul := 1.5 if fast else 1.15
			var col := Color(tr * cmul * a, tg * cmul * a, 1.0 * cmul * a, 1.0)
			pa = p + sv * w
			pb = p - sv * w
			if s > 0:
				var v0 := prev_v
				var v1 := u
				_emit(prev_a, prev_b, pa, pb, prev_col, col, v0, v1)
			prev_a = pa
			prev_b = pb
			prev_col = col
			prev_v = u
	_im.surface_end()


func _emit(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, _col2: Color, v0: float, v1: float) -> void:
	# quad strip: a,b = previous cross-section, c,d = current
	_im.surface_set_color(col)
	_im.surface_set_uv(Vector2(0.0, v0))
	_im.surface_add_vertex(a)
	_im.surface_set_color(col)
	_im.surface_set_uv(Vector2(1.0, v0))
	_im.surface_add_vertex(b)
	_im.surface_set_color(col)
	_im.surface_set_uv(Vector2(0.0, v1))
	_im.surface_add_vertex(c)
	_im.surface_set_color(col)
	_im.surface_set_uv(Vector2(1.0, v0))
	_im.surface_add_vertex(b)
	_im.surface_set_color(col)
	_im.surface_set_uv(Vector2(1.0, v1))
	_im.surface_add_vertex(d)
	_im.surface_set_color(col)
	_im.surface_set_uv(Vector2(0.0, v1))
	_im.surface_add_vertex(c)
