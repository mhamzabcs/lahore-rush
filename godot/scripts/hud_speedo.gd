extends Control
## Speed cluster ported from drawSpeedo() in src/40_hud.js — nitro bar, rev arc, shift chevrons,
## gear + cog and slanted seven-segment speed, drawn in the web's 600 x 388 logical units and
## scaled to the bottom-right corner.

const HUD_CYAN := Color("5fe3f0")
const HUD_RED := Color("ff3b2e")
const HUD_AMBER := Color("ffb03a")
const HUD_CREAM := Color("f1ecd2")
const HUD_DIM := Color(0.667, 0.843, 0.882, 0.2)
const HUD_RED_DIM := Color(1.0, 0.231, 0.18, 0.32)
const SEG7 := [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f]
const SEG_AT := [[0, 0, 1, 0], [1, 0, 1, 1], [1, 1, 1, 2], [0, 2, 1, 2], [0, 1, 0, 2], [0, 0, 0, 1], [0, 1, 1, 1]]
const LOGICAL_W := 600.0
const LOGICAL_H := 388.0

var car: RigidBody3D
var fuel := 100.0
var boosting := false
var _font: Font
var _s := 1.0
var _origin := Vector2.ZERO
var _shown: Array = [] # what the last drawing showed


func _ready() -> void:
	name = "Speedo"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Impact", "Helvetica Neue"])
	sf.font_weight = 700
	sf.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	_font = sf


func _process(_delta: float) -> void:
	if car == null or not visible or not JRUtil.hud_due(1):
		return
	# redraw only when something would look different (needle steps of 1/200, one bar pixel of fuel)
	var now := [roundf(absf(car.v_f) * 3.6), car.gear, roundf(car.rpm * 200.0), car.shifting, car.shift_dir,
		roundf(car.shift_jerk * 20.0), roundf(fuel * 3.0), get_viewport_rect().size]
	if now != _shown:
		_shown = now
		queue_redraw()


func _draw() -> void:
	if car == null:
		return
	var vp := get_viewport_rect().size
	var vmin := minf(vp.x, vp.y)
	_s = clampf(0.24 * vmin, 155.0, 325.0) / LOGICAL_H
	_origin = Vector2(vp.x - 0.03 * vmin - LOGICAL_W * _s, vp.y - 0.02 * vmin - LOGICAL_H * _s)
	_set_base_transform()

	var kmh: float = absf(car.v_f) * 3.6
	_draw_speedo(minf(999.0, roundf(kmh)), car.gear, car.rpm, car.shifting, car.shift_dir, car.shift_jerk)


func _set_base_transform() -> void:
	draw_set_transform_matrix(Transform2D(Vector2(_s, 0.0), Vector2(0.0, _s), _origin))


func _band(cx: float, cy: float, r: float, from_v: float, to_v: float, color: Color, width: float) -> void:
	if to_v <= from_v:
		return
	var a0 := deg_to_rad(75.0 - 7.0 * clampf(from_v, 0.0, 10.0))
	var a1 := deg_to_rad(75.0 - 7.0 * clampf(to_v, 0.0, 10.0))
	var pts := PackedVector2Array()
	var steps := maxi(2, int(ceil(absf(a1 - a0) / 0.03)))
	for i in steps + 1:
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(Vector2(cx + cos(a) * r, cy + sin(a) * r))
	draw_polyline(pts, color, width, true)


func _text_centered(text: String, center: Vector2, size: int, color: Color) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var asc := _font.get_ascent(size)
	var desc := _font.get_descent(size)
	var baseline := center.y + (asc - desc) * 0.5
	draw_string(_font, Vector2(center.x - w * 0.5, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func _seg7(x: float, y: float, w: float, h: float, bits: int, color: Color, line_w: float) -> void:
	for i in 7:
		if (bits >> i) & 1 == 0:
			continue
		var s: Array = SEG_AT[i]
		var x0: float = s[0]
		var y0: float = s[1]
		var x1: float = s[2]
		var y1: float = s[3]
		var ex := 0.0 if x0 == x1 else 3.0
		var ey := 0.0 if ex != 0.0 else 3.0
		var p0 := Vector2(x + x0 * w + ex, y + y0 * h * 0.5 + ey)
		var p1 := Vector2(x + x1 * w - ex, y + y1 * h * 0.5 - ey)
		draw_line(p0, p1, color, line_w, true)


func _nitro_icon(color: Color, cx: float, cy: float) -> void:
	# simplified nitrous bottle + lightning bolt (web ICON.nitro, 24x24)
	var k := 54.0 / 24.0
	var p := func(px: float, py: float) -> Vector2:
		return Vector2(cx - 27.0 + px * k, cy - 27.0 + py * k)
	var bottle := PackedVector2Array([
		p.call(9, 1), p.call(15, 1), p.call(15, 4), p.call(14, 4), p.call(14, 6),
		p.call(17, 8), p.call(17, 20), p.call(15, 22), p.call(9, 22), p.call(7, 20),
		p.call(7, 10), p.call(9, 8), p.call(9, 4), p.call(9, 1),
	])
	draw_colored_polygon(bottle, color)
	var bolt := PackedVector2Array([
		p.call(13, 9), p.call(9, 15), p.call(11, 15), p.call(10, 20), p.call(14.5, 13),
		p.call(12, 13), p.call(13, 9),
	])
	draw_colored_polygon(bolt, Color(0.03, 0.06, 0.09))


func _draw_speedo(kmh: float, gear: int, rpm: float, shifting: bool, shift_dir: int, shift_jerk: float) -> void:
	# ---- nitro bar
	var bar_col := HUD_RED if fuel < 20.0 else HUD_CYAN
	var bx := 70.0
	var by := 35.0
	var bw := 284.0
	var bh := 26.0
	draw_rect(Rect2(bx, by, bw, bh), bar_col, false, 3.0)
	draw_rect(Rect2(bx + 4.0, by + 4.0, bw - 8.0, bh - 8.0), Color(0.024, 0.063, 0.086, 0.5), true)
	draw_rect(Rect2(bx + 4.0, by + 4.0, (bw - 8.0) * clampf(fuel / 100.0, 0.0, 1.0), bh - 8.0), bar_col, true)
	_nitro_icon(bar_col, 392.0, 48.0)

	# ---- rev counter: band curving up the right edge, 0 bottom -> 10 top
	var cx := 250.0
	var cy := 60.0
	var rpm10 := rpm * 10.0
	_band(cx, cy, 250.0, 0.0, 8.0, HUD_DIM, 28.0)
	_band(cx, cy, 250.0, 8.0, 10.0, HUD_RED_DIM, 28.0)
	_band(cx, cy, 250.0, 0.0, minf(rpm10, 8.0), HUD_CREAM, 28.0)
	_band(cx, cy, 250.0, 8.0, rpm10, HUD_RED, 28.0)
	for v in [2, 4, 6, 8, 10]:
		var a := deg_to_rad(75.0 - 7.0 * float(v))
		var dir := Vector2(cos(a), sin(a))
		draw_line(Vector2(cx, cy) + dir * 236.0, Vector2(cx, cy) + dir * 264.0, Color(0.02, 0.047, 0.063, 0.9), 3.0, true)
		_text_centered(str(v), Vector2(cx, cy) + dir * 294.0, 34, Color("ff8a78") if v >= 8 else HUD_CYAN)

	# ---- shift chevrons
	var shift_up := gear != 0 and (shift_dir > 0 if shifting else rpm10 > 9.0)
	var chev_col := HUD_RED if shift_up else HUD_DIM
	for yy in [22.0, 38.0]:
		var cpts := PackedVector2Array([Vector2(486.0, yy + 12.0), Vector2(502.0, yy), Vector2(518.0, yy + 12.0)])
		draw_polyline(cpts, chev_col, 6.0, false)

	# ---- gear + cog (amber while shifting, white pulse as the next gear bites)
	var pulse := clampf(absf(shift_jerk), 0.0, 1.0)
	var gear_col := HUD_AMBER if shifting else (Color.WHITE if pulse > 0.1 else HUD_CYAN)
	var gear_text := "R" if gear <= 0 else str(gear)
	_text_centered(gear_text, Vector2(26.0, 250.0), int(round(56.0 * (1.0 + pulse * 0.15))), gear_col)
	# cog rings
	var cog_c := Vector2(64.0, 246.0)
	draw_arc(cog_c, 9.0, 0.0, TAU, 24, gear_col, 7.0, true)
	var dash_n := 12
	for i in dash_n:
		if i % 2 == 0:
			var a0 := TAU * float(i) / float(dash_n)
			var a1 := TAU * float(i + 1) / float(dash_n)
			draw_arc(cog_c, 14.0, a0, a1, 4, gear_col, 6.0, true)

	# ---- speed: slanted seven-segment digits over their unlit segments
	var txt := str(int(kmh)).pad_zeros(3)
	draw_set_transform_matrix(Transform2D(Vector2(_s, 0.0), Vector2(-0.1 * _s, _s), _origin))
	for i in 3:
		var x := 126.0 + float(i) * 60.0
		_seg7(x, 208.0, 38.0, 82.0, 0x7f, Color(0.784, 0.922, 0.941, 0.13), 12.0)
		var ch := txt.unicode_at(i) - 48
		if ch >= 0 and ch <= 9:
			_seg7(x, 208.0, 38.0, 82.0, SEG7[ch], Color("f4fbfc"), 12.0)
	_set_base_transform()
	_text_centered("KM/H", Vector2(190.0, 334.0), 34, HUD_CYAN)
