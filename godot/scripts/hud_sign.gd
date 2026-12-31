extends Control
## Drawing kit for the road-sign HUD (hud_panels.gd): enamel signs by day (Route.plains), the
## same shapes as neon on the night maps. Everything is laid out on a 1920 x 1080 sheet: x() hangs on the
## right edge, m() on the middle, by() on the bottom.

var main # scripts/main.gd
var u := 1.0 # screen pixels per sheet unit
var vp := Vector2(1920, 1080)
var night := false
var _font: SystemFont
var _boxes := {}

var green: Color
var edge: Color
var ink: Color
var paper: Color
var cream: Color
var yellow: Color
var red: Color
var road: Color
var board: Color
const DIM := Color("4a4552")
const DARK := Color("1b1a22")
const WHITE := Color("fbf6ea")


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["DIN Alternate", "DIN Condensed", "Arial Narrow", "Helvetica Neue", "Arial"])
	_font.font_weight = 700


func fit() -> void:
	vp = get_viewport_rect().size
	var k := clampf(minf(vp.x / 1920.0, vp.y / 1080.0), 0.5, 3.0) # below half size the text cannot be read
	if k != u:
		u = k
		_boxes.clear()
	if green == Color() or night == main.route.plains:
		_paint(not main.route.plains)


func _paint(at_night: bool) -> void:
	night = at_night
	_boxes.clear()
	var dark := Color(0.027, 0.055, 0.10, 0.86)
	green = dark if night else Color("1f5c6b")
	edge = Color("2fe6d6") if night else Color("fbf3df")
	cream = Color("d9fffb") if night else Color("fbf3df")
	yellow = Color("ffc23d") if night else Color("ffc83a")
	paper = Color(0.04, 0.04, 0.086, 0.88) if night else Color("fbf6ea")
	ink = Color("ffe9f6") if night else Color("1b1a22")
	red = Color("ff3d8b") if night else Color("e0402f")
	road = Color(0.027, 0.04, 0.08, 0.88) if night else Color("3a3448")
	board = dark if night else Color("1b1a22")


func x(v: float) -> float:
	return vp.x - (1920.0 - v) * u


func m(v: float) -> float:
	return vp.x * 0.5 + (v - 960.0) * u


func by(v: float) -> float:
	return vp.y - (1080.0 - v) * u


## A sign: filled plate with an inset line. `r` in pixels.
func plate(r: Rect2, fill: Color, line: Color) -> void:
	var key := [fill, line]
	if not _boxes.has(key):
		var a := StyleBoxFlat.new()
		a.bg_color = fill
		a.set_corner_radius_all(int(8.0 * u))
		if night:
			a.shadow_color = Color(line, 0.22)
			a.shadow_size = int(8.0 * u)
		var b := StyleBoxFlat.new()
		b.draw_center = false
		b.border_color = line
		b.set_border_width_all(maxi(1, roundi(2.5 * u)))
		b.set_corner_radius_all(int(5.0 * u))
		_boxes[key] = [a, b]
	draw_style_box(_boxes[key][0], r)
	draw_style_box(_boxes[key][1], r.grow(-4.0 * u))


func tw(text: String, size: float) -> float:
	return _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(size * u)).x


## `at`: left / centre / right end (align 0 / 1 / 2) and the middle of the letters' height. Size in sheet units.
func text(at: Vector2, s: String, size: float, color: Color, align := 0, outline := Color.TRANSPARENT) -> void:
	var px := roundi(size * u)
	var p := at + Vector2(-0.5 * align * tw(s, size), (_font.get_ascent(px) - _font.get_descent(px)) * 0.5)
	if outline.a > 0.0:
		draw_string_outline(_font, p, s, HORIZONTAL_ALIGNMENT_LEFT, -1, px, maxi(2, int(px * 0.16)), outline)
	draw_string(_font, p, s, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)


func tri(c: Vector2, r: float, up: bool, color: Color) -> void:
	var k := (r if up else -r) * u
	draw_colored_polygon(PackedVector2Array([c + Vector2(-r * u, k * 0.75), c + Vector2(r * u, k * 0.75), c + Vector2(0.0, -k)]), color)
