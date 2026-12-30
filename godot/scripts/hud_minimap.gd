extends Control
## Heading-up circular minimap ported from drawMinimap() in src/40_hud.js: route ribbon around
## the player, closed-off side streets, checkpoint stars (next one pinned to the rim), rival dots
## in their liveries and the player arrow. Drawn in 402 x 360 logical units, bottom-left corner.

const LOGICAL_W := 402.0
const LOGICAL_H := 360.0
const CX := 237.0
const CY := 171.0
const R := 150.0
const K := 0.6 # logical units per metre -> rim is 250 m away
const HUD_CYAN := Color("5fe3f0")
const HUD_DIM := Color(0.667, 0.843, 0.882, 0.2)

var route: Route
var car
var rivals
var cp := 0
var combo := 0
var combo_t := 0.0
var race_state := "countdown"
var _s := 1.0
var _origin := Vector2.ZERO
var _font: SystemFont
var _arms: Array = [] # [x0, z0, x1, z1, length, line width] of each closed-off side street


func _ready() -> void:
	name = "Minimap"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Impact", "Helvetica Neue"])
	_font.font_weight = 700


func _process(_delta: float) -> void:
	if JRUtil.hud_due(1):
		queue_redraw()


func _build_arms() -> void:
	for a in route.arms:
		var side: float = float(a[1])
		var w: float = float(a[3])
		var fr := route.frame_at(float(a[0]), 5.5 if side > 0.0 else -8.5)
		var ang: float = fr.a + float(a[2]) * PI / 180.0
		var ln: float = 150.0 if w > 10.0 else 105.0
		_arms.append([fr.x, fr.z, fr.x + sin(ang) * ln, fr.z + cos(ang) * ln, ln, 10.0 if w > 20.0 else 6.0])


func _pt(px: float, pz: float, cxr: float, czr: float, c: float, s: float) -> Vector2:
	var dx := px - cxr
	var dz := pz - czr
	return Vector2(CX - dx * c + dz * s, CY - dx * s - dz * c)


func _clamp_rim(p: Vector2) -> Vector2:
	var d := p - Vector2(CX, CY)
	var l := d.length()
	if l <= R:
		return p
	return Vector2(CX, CY) + d / l * R


func _draw() -> void:
	if route == null or car == null:
		return
	var vp := get_viewport_rect().size
	var vmin := minf(vp.x, vp.y)
	_s = clampf(0.24 * vmin, 150.0, 300.0) / LOGICAL_H
	_origin = Vector2(0.03 * vmin, vp.y - 0.02 * vmin - LOGICAL_H * _s)
	draw_set_transform_matrix(Transform2D(Vector2(_s, 0.0), Vector2(0.0, _s), _origin))

	var car_x: float = car.global_position.x
	var car_z: float = car.global_position.z
	var heading: float = car.heading + PI # web-style heading (forward = (sin h, cos h))
	var c := cos(heading) * K
	var s := sin(heading) * K
	var centre := Vector2(CX, CY)

	# backdrop + rim
	draw_circle(centre, R, Color(0.024, 0.063, 0.086, 0.42))

	# route ribbon: samples around the player's road position (1 m samples, step 6)
	var i0: int = maxi(0, car.road_i - 700)
	var i1: int = mini(route.N - 1, car.road_i + 700)
	var pts := PackedVector2Array()
	var last_in := false
	var i := i0
	while i <= i1:
		var p := _pt(route.X[i], route.Z[i], car_x, car_z, c, s)
		var inside := (p - centre).length() <= R + 14.0
		if inside or last_in:
			pts.append(_clamp_rim(p))
		last_in = inside
		i += 6
	if pts.size() >= 2:
		draw_polyline(pts, Color(0.03, 0.078, 0.1, 0.8), 21.0, true)
		draw_polyline(pts, Color(0.93, 0.965, 0.97), 14.0, true)

	# closed-off side streets
	if _arms.is_empty():
		_build_arms()
	for a in _arms:
		var p0 := _pt(a[0], a[1], car_x, car_z, c, s)
		var p1 := _pt(a[2], a[3], car_x, car_z, c, s)
		var mid := (p0 + p1) * 0.5
		if (mid - centre).length() > R + float(a[4]) * K * 0.5:
			continue
		draw_line(_clamp_rim(p0), _clamp_rim(p1), Color(0.745, 0.843, 0.87, 0.4), a[5], true)

	# saved draw commands clip: checkpoint stars + rival dots only inside the rim
	for ci in range(cp, Route.NCP):
		var cs: float = clampf(float(route.checkpoints[ci]), 0.0, route.L - 1.0)
		var idx := int(round(cs))
		var p := _pt(route.X[idx], route.Z[idx], car_x, car_z, c, s)
		var d := p - centre
		if d.length() > R:
			if ci > cp:
				continue
			p = centre + d.normalized() * R
		_draw_star(p, 16.0, Color(1.0, 0.84, 0.18), Color(0.23, 0.17, 0.0, 1.0))

	if rivals != null:
		for a in rivals.rivals:
			var fr := route.frame_at(a.s, a.d)
			var p := _pt(fr.x, fr.z, car_x, car_z, c, s)
			if (p - centre).length() <= R:
				draw_circle(p, 7.0, a.color)
				draw_arc(p, 7.0, 0.0, TAU, 16, Color(0.04, 0.078, 0.094), 2.5, true)

	# rim ring + inner dashed ring
	draw_arc(centre, R, 0.0, TAU, 72, Color(0.88, 0.94, 0.95, 0.75), 3.0, true)
	for k in 28:
		var a0 := TAU * float(k) / 28.0
		draw_arc(centre, R - 6.0, a0, a0 + 0.075, 4, Color(0.88, 0.94, 0.95, 0.75), 6.0, true)

	# combo ring + flame icon around the map (web drawMinimap combo block; always drawn, dim at x0)
	var on := combo > 0
	var frac: float = clampf(combo_t / 6.0, 0.0, 1.0) if on else 1.0
	draw_arc(centre, 178.0, PI * (0.62 + 0.36 * (1.0 - 1.0)), PI * 0.98, 48, HUD_DIM, 15.0, true)
	if on:
		draw_arc(centre, 178.0, PI * (0.62 + 0.36 * (1.0 - frac)), PI * 0.98, 48, HUD_CYAN, 15.0, true)
	_draw_text_c("x%d" % combo, Vector2(44.0, 76.0), 40, HUD_CYAN if on else Color(0.667, 0.843, 0.882, 0.5))
	_draw_flame(Vector2(44.0, 126.0), 50.0, HUD_CYAN if on else Color(0.667, 0.843, 0.882, 0.5))

	# player arrow (pointing up: heading-up map)
	var arrow := PackedVector2Array([
		centre + Vector2(0.0, -18.0), centre + Vector2(13.0, 14.0),
		centre + Vector2(0.0, 7.0), centre + Vector2(-13.0, 14.0),
	])
	draw_colored_polygon(arrow, HUD_CYAN)
	draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[3], arrow[0]]), Color(0.024, 0.15, 0.17), 3.0, true)


func _draw_star(p: Vector2, r: float, fill: Color, outline: Color) -> void:
	var pts := PackedVector2Array()
	for k in 10:
		var a := float(k) * PI / 5.0
		var q := 7.0 if k % 2 == 1 else r
		pts.append(p + Vector2(sin(a) * q, -cos(a) * q) * (r / 16.0))
	draw_colored_polygon(pts, fill)
	var loop := PackedVector2Array(pts)
	loop.append(pts[0])
	draw_polyline(loop, outline, 2.5, true)


func _draw_text_c(text: String, center: Vector2, size: int, color: Color) -> void:
	var sf := _font
	var w := sf.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var asc := sf.get_ascent(size)
	var desc := sf.get_descent(size)
	draw_string(sf, Vector2(center.x - w * 0.5, center.y + (asc - desc) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func _draw_flame(c: Vector2, size: float, color: Color) -> void:
	# simplified web ICON.flame (24x24 path) scaled to `size`
	var k := size / 24.0
	var pts: Array[Vector2] = [
		Vector2(12.5, 1), Vector2(14.5, 6), Vector2(17, 8), Vector2(19, 12), Vector2(19, 15.5),
		Vector2(16.5, 20), Vector2(12, 22), Vector2(7.5, 20), Vector2(5, 15.5),
		Vector2(5.8, 11.5), Vector2(8.2, 8.8), Vector2(7.5, 6), Vector2(9.5, 8), Vector2(10, 10.5),
		Vector2(12.5, 1),
	]
	var poly := PackedVector2Array()
	for p in pts:
		poly.append(c + Vector2((p.x - 12.0) * k, (p.y - 12.0) * k))
	draw_colored_polygon(poly, color)
