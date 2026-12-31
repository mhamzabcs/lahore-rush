extends Control
## In-race HUD, rebuilt to match the web build's DOM/CSS exactly (src/index.template.html + style.css +
## updateHud/drawCallouts in 40_hud.js):
##   top-left POSITION panel (rank + gap/name ahead & behind) · top-centre next-checkpoint box with
##   turning arrow & distance · top-right TIME panel (time + CHECKPOINT n/8) · skewed callout strips
##   at 22% (places, checkpoints, overtakes, close calls, hops, drifts, OOPS!, CRASH!) · DRIFT live
##   counter · bottom-centre key hint pill · big italic centre overlay message (3-2-1 / GO! /
##   NTH PLACE / WRONG WAY!) with the pop-in animation.

var main # scripts/main.gd
var _font: SystemFont
var _font_i: SystemFont
var _font_kbd: SystemFont
var _vp := Vector2(1280, 720)
var _vmin := 7.2
var _vw := 12.8

const CYAN := Color("5fe3f0")
const GOLD := Color("ffd83a")
const GRAY := Color("aeb6c2")
const DIM := Color("8f98a6")
const WHITE := Color(1, 1, 1)
const GOOD_A := Color("7bd66b")
const GOOD_B := Color("a6ec9a")
const BAD_A := Color("ff5638")
const BAD_B := Color("ff9b85")
const DRIFT_A := Color("ff7ad9")
const DRIFT_B := Color("ffb3ea")
const KBD_BG := Color(1, 1, 1, 0.14)
const KBD_BORDER := Color(1, 1, 1, 0.28)
const PANEL_TEXT_SHADOW := Color(0, 0, 0, 0.75)
const PANEL_SHADE := Color(0.02, 0.025, 0.035, 0.72)
var _shade_left: ImageTexture
var _shade_right: ImageTexture


func _ready() -> void:
	name = "HudPanels"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade_left = _make_panel_shade(false)
	_shade_right = _make_panel_shade(true)
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Helvetica Neue", "Impact", "Arial"])
	_font.font_weight = 700
	_font_i = SystemFont.new()
	_font_i.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Helvetica Neue", "Impact", "Arial"])
	_font_i.font_weight = 700
	_font_i.font_italic = false # synthetic oblique applied in _italic()
	_font_kbd = SystemFont.new()
	_font_kbd.font_names = PackedStringArray(["Arial Narrow", "Helvetica Neue", "Arial"])
	_font_kbd.font_weight = 700


func _make_panel_shade(mirror_x: bool) -> ImageTexture:
	# soft dark corner scrim behind the POSITION (top-left) and TIME (top-right) panels
	var n := 96
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		var dy := float(y) / float(n - 1)
		for x in n:
			var dx := float(x) / float(n - 1)
			if mirror_x:
				dx = 1.0 - dx
			var t := clampf(1.0 - sqrt(dx * dx + dy * dy), 0.0, 1.0)
			var a := PANEL_SHADE.a * pow(t, 0.8)
			img.set_pixel(x, y, Color(PANEL_SHADE.r, PANEL_SHADE.g, PANEL_SHADE.b, a))
	return ImageTexture.create_from_image(img)


func _process(delta: float) -> void:
	if main == null:
		return
	if main.race_state == "title":
		return
	var vp := get_viewport_rect().size
	_vmin = minf(vp.x, vp.y) / 100.0
	_vw = vp.x / 100.0
	_vp = vp
	# overlay message lifetime (web showMsg timer)
	if main.msg_active:
		main.msg_age += delta
		if main.msg_dur > 0.0 and main.msg_age >= main.msg_dur:
			main.msg_active = false
	# callouts: 1.9 s visible + 0.32 s exit
	var cs: Array = main.callouts
	var i := cs.size() - 1
	while i >= 0:
		cs[i].age += delta
		if cs[i].age > 2.22:
			cs.remove_at(i)
		i -= 1
	# hint pill: starts fading when hint_t < 0.6 (web #hint.fade transition .6s)
	if main.msg_active or JRUtil.hud_due(0):
		queue_redraw()


# ============================================================ text helpers

var _char_w := {} # single letters are measured many times a frame by the letter-spaced labels


func _tw(font: Font, text: String, size: int) -> float:
	if text.length() == 1:
		var key := Vector3i(font.get_instance_id() & 0x7fffffff, text.unicode_at(0), size)
		if not _char_w.has(key):
			_char_w[key] = font.get_string_size(JRUtil.glyph(font, text), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		return _char_w[key]
	return font.get_string_size(JRUtil.glyph(font, text), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


func _text(font: Font, x: float, baseline: float, text: String, size: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0, shadow := true) -> void:
	text = JRUtil.glyph(font, text)
	if shadow:
		var off := maxf(1.0, 0.15 * _vmin)
		draw_string(font, Vector2(x, baseline + off), text, align, width, size, PANEL_TEXT_SHADOW)
	draw_string(font, Vector2(x, baseline), text, align, width, size, color)


## letter-spaced text (CSS letter-spacing); returns total width. align: 0 left, 1 center, 2 right
func _spaced(font: Font, x: float, baseline: float, text: String, size: int, color: Color, spacing_em: float, align := 0, shadow := true) -> float:
	text = JRUtil.glyph(font, text)
	var sp := spacing_em * float(size)
	var total := 0.0
	for i in text.length():
		total += _tw(font, text[i], size)
	total += sp * maxf(0.0, float(text.length() - 1))
	var start := x
	if align == 1:
		start = x - total * 0.5
	elif align == 2:
		start = x - total
	if shadow:
		var off := maxf(1.0, 0.15 * _vmin)
		var cx := start
		for i in text.length():
			draw_string(font, Vector2(cx, baseline + off), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size, PANEL_TEXT_SHADOW)
			cx += _tw(font, text[i], size) + sp
	var cx2 := start
	for i in text.length():
		draw_string(font, Vector2(cx2, baseline), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
		cx2 += _tw(font, text[i], size) + sp
	return total


func _baseline_center(cy: float, size: int) -> float:
	return cy + (_font.get_ascent(size) - _font.get_descent(size)) * 0.5


func _italic(pos: Vector2, text: String, size: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0, glow := false) -> void:
	text = JRUtil.glyph(_font_i, text)
	# italic bold text drawn with a synthetic slant around the baseline (CSS font-style: italic on DIN Condensed)
	draw_set_transform_matrix(Transform2D(Vector2(1, 0), Vector2(0.20, 1), Vector2(-0.20 * pos.y, 0.0)))
	if glow:
		draw_string(_font_i, Vector2(pos.x - 1.5, pos.y + 1.5), text, align, width, size, Color(1.0, 0.85, 0.23, 0.28))
	draw_string(_font_i, Vector2(pos.x, pos.y), text, align, width, size, color)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _clampf(lo: float, v: float, hi: float) -> float:
	return clampf(v, lo, hi)


func _px(label_size: float, vmin_coeff: float, hi: float) -> int:
	return int(round(clampf(label_size, vmin_coeff * _vmin, hi)))


# ============================================================ draw

func _draw() -> void:
	if main == null or main.race_state == "title":
		return
	if main.car == null:
		return
	_draw_panel_shades()
	_draw_position()
	_draw_cp_box()
	_draw_time()
	_draw_callouts()
	_draw_drift_live()
	_draw_overlay_msg()
	_draw_hint()


func _draw_panel_shades() -> void:
	if main.route.plains: # a soft scrim smears a bright sky: small solid labels instead
		var u := maxf(_vmin, 6.0) # the text stops shrinking here too
		var col := Color(0.09, 0.075, 0.15, 0.86)
		var lean := 2.4 * u
		var mid := _vp.x * 0.5
		for q in [[0.0, 30.0 * u, 0.0, 10.8 * u], [_vp.x - 23.0 * u, _vp.x + lean, 0.0, 10.8 * u], [mid - 9.5 * u, mid + 14.0 * u, 1.2 * u, 6.8 * u]]:
			draw_colored_polygon(PackedVector2Array([Vector2(q[0], q[2]), Vector2(q[1], q[2]), Vector2(q[1] - lean, q[3]), Vector2(q[0] - (lean if q[0] > 0.0 else 0.0), q[3])]), col)
		return
	var h := 26.0 * _vmin
	var wl := 56.0 * _vmin
	draw_texture_rect(_shade_left, Rect2(0.0, 0.0, wl, h), false)
	var wr := 44.0 * _vmin
	draw_texture_rect(_shade_right, Rect2(_vp.x - wr, 0.0, wr, h), false)


func _draw_position() -> void:
	var left := 2.2 * _vmin
	var top := 2.2 * _vmin
	var label_size := _px(10.0, 1.25, 15.0)
	_spaced(_font, left, top + label_size * 0.85, "POSITION", label_size, CYAN, 0.22)
	var rank_y := top + label_size * 0.85 + 0.25 * _vmin + _px(38.0, 6.4, 78.0) * 0.92
	var rank: int = main.rank
	var rank_size := _px(38.0, 6.4, 78.0)
	var rank_txt := str(rank)
	var rw := _tw(_font_i, rank_txt, rank_size)
	# italic big rank + "/8" at 0.5em, gray, not italic
	_italic(Vector2(left, rank_y), rank_txt, rank_size, WHITE)
	var span_size := int(round(float(rank_size) * 0.5))
	var total_txt := "/%d" % main.total_racers()
	_text(_font, left + rw + 0.06 * float(rank_size), rank_y, total_txt, span_size, GRAY, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)
	# gaps block: border-left + padding-left 1.2vmin, two rows gap .45vmin
	var gap_x := left + rw + _tw(_font, total_txt, span_size) + 0.06 * float(rank_size) + 1.3 * _vmin + 1.2 * _vmin
	var gap_size := _px(12.0, 1.55, 19.0)
	var block_h := gap_size * 2.0 + 0.45 * _vmin
	var line_x := gap_x - 1.2 * _vmin
	draw_line(Vector2(line_x, rank_y - rank_size * 0.72), Vector2(line_x, rank_y - rank_size * 0.72 + block_h * 1.35), Color(1, 1, 1, 0.14), 1.0)
	var y1 := rank_y - rank_size * 0.72 + gap_size * 0.85
	var y2 := y1 + gap_size + 0.45 * _vmin
	var ahead = main.ahead
	var behind = main.behind
	var g_a := "— m"
	var n_a := "LEADER"
	if ahead != null:
		g_a = "FIN" if ahead.fin else ("%d m" % mini(999, maxi(0, int(round(float(ahead.s) - main.car.road_s)))))
		n_a = ahead.name
	var g_b := "— m"
	var n_b := "LAST"
	if behind != null:
		g_b = "FIN" if behind.fin else ("%d m" % mini(999, maxi(0, int(round(main.car.road_s - float(behind.s))))))
		n_b = behind.name
	_gap_row(gap_x, y1, gap_size, true, g_a, n_a)
	_gap_row(gap_x, y2, gap_size, false, g_b, n_b)
	if main.online_active():
		_draw_ranking(left, rank_y + 2.2 * _vmin)


## Everyone in the race in order, with the distance to the leader and how we reach them.
func _draw_ranking(x: float, y: float) -> void:
	var list: Array = main.net.sorted_standings()
	var fs := _px(11.0, 1.5, 18.0)
	var row := 1.75 * float(fs)
	var name_w := 0.0
	for r in list:
		name_w = maxf(name_w, _tw(_font, r.name, fs))
	var x_gap := x + 3.0 * float(fs) + name_w + float(fs)
	var x_link := x_gap + _tw(_font, "0000 m left", fs) + 0.8 * float(fs)
	var w := x_link - x + (_tw(_font, "0000 ms", fs) if main.net.rtc.enabled else 0.0)
	draw_rect(Rect2(x - 0.6 * float(fs), y, w + 0.6 * float(fs), row * float(list.size()) + 0.5 * float(fs)), Color(0.02, 0.025, 0.035, 0.5))
	for i in list.size():
		var r: Dictionary = list[i]
		var cy := y + 0.25 * float(fs) + row * (float(i) + 0.5)
		var base := _baseline_center(cy, fs)
		if r.me:
			draw_rect(Rect2(x - 0.6 * float(fs), cy - row * 0.5, w + 0.6 * float(fs), row), Color(1.0, 0.847, 0.227, 0.16))
		_text(_font, x, base, str(i + 1), fs, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)
		draw_circle(Vector2(x + 1.9 * float(fs), cy), 0.38 * float(fs), main.net.net_color(int(r.slot)))
		_text(_font, x + 3.0 * float(fs), base, r.name, fs, WHITE, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)
		var gap := "LEADER"
		if float(r.fin) >= 0.0:
			gap = main.fmt_time(float(r.fin))
		elif float(list[0].fin) >= 0.0:
			gap = "%d m left" % maxi(0, roundi(main.route.finish_s - float(r.s)))
		elif i > 0:
			gap = "+%d m" % maxi(0, roundi(float(list[0].s) - float(r.s)))
		_text(_font, x_gap, base, gap, fs, GRAY, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)
		if not r.me and main.net.rtc.enabled:
			_text(_font, x_link, base, main.net.link_text(r.id).trim_prefix("LIVE LINK ").trim_prefix("VIA "), fs, DIM, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)


func _gap_row(x: float, y: float, size: int, up: bool, gap_txt: String, name: String) -> void:
	var c := GOOD_A if up else Color("ff8a6b")
	var arrow_size := int(round(float(size) * 0.85))
	_text(_font, x, y, "▲" if up else "▼", arrow_size, c, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)
	var gx := x + _tw(_font, "▲", arrow_size) + 0.5 * _vmin
	_text(_font, gx, y, gap_txt, size, WHITE, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)
	var nx := gx + maxf(_tw(_font, "000 m", size), _tw(_font, gap_txt, size)) + 0.5 * _vmin
	_spaced(_font, nx, y, name, int(round(float(size) * 0.82)), GRAY, 0.08, 0, false)


func _draw_cp_box() -> void:
	var s: float = main.car.road_s
	var cp: int = main.cp
	var ncp := Route.NCP
	var route: Route = main.route
	var next_idx := mini(cp, ncp - 1)
	var cp_s: float = float(route.checkpoints[next_idx])
	var turn = null
	for t in route.turns:
		if s < float(t[1]) and float(t[0]) - s < 230.0:
			turn = t
			break
	var dist: float = maxf(0.0, (float(turn[0]) if turn != null else cp_s) - s)
	var label := ""
	if turn != null:
		var codes := {"U": "U-TURN", "O": "ROUNDABOUT"}
		label = ("%s · %s" % [codes.get(turn[2], "TURN LEFT"), turn[3]])
	elif cp >= ncp - 1:
		label = "FINISH LINE"
	else:
		label = "NEXT CHECKPOINT %d/%d" % [cp + 1, ncp]
	var dist_size := _px(15.0, 2.1, 26.0)
	var lbl_size := _px(8.0, 1.05, 13.0)
	var arrow_size := _px(18.0, 2.8, 32.0)
	var dist_txt := "%d m" % int(round(dist))
	var arrow_w := float(arrow_size) * 1.2
	var txt_w := maxf(_tw(_font, dist_txt, dist_size), _spaced_width(lbl_size, label, 0.2))
	var total_w := arrow_w + 1.0 * _vmin + txt_w
	var x0 := _vp.x * 0.5 - total_w * 0.5
	var top := 2.4 * _vmin
	var row_h := dist_size * 1.02 + lbl_size * 1.02 + 0.2 * _vmin
	var cy := top + row_h * 0.5
	# arrow: glyph rotated toward the upcoming bend, turn glyph, or finish flag
	var ax := x0 + arrow_w * 0.5
	if turn != null:
		var g: String = {"U": "↷", "O": "↻"}.get(turn[2], "↰")
		_center_text(ax, _baseline_center(cy, arrow_size), g, arrow_size, CYAN)
	else:
		if cp >= ncp - 1:
			_draw_checkered_flag(Vector2(ax, cy), arrow_size * 0.85)
		else:
			var bend: float = wrapf(route.road_angle(minf(s + 10.0, route.L)) - route.road_angle(maxf(s - 4.0, 0.0)), -PI, PI)
			var deg := clampf(bend * 180.0 / PI * 1.5, -80.0, 80.0)
			var deg_r := roundf(deg / 4.0) * 4.0
			draw_set_transform(Vector2(ax, cy), deg_to_rad(deg_r), Vector2.ONE)
			var arr_txt := JRUtil.glyph(_font, "↑")
			draw_string(_font, Vector2(-_tw(_font, arr_txt, arrow_size) * 0.5, (_font.get_ascent(arrow_size) - _font.get_descent(arrow_size)) * 0.5), arr_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, arrow_size, CYAN)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# distance + label
	var tx := x0 + arrow_w + 1.0 * _vmin
	var y1 := top + dist_size * 0.92
	_text(_font, tx, y1, dist_txt, dist_size, WHITE)
	_spaced(_font, tx, y1 + lbl_size * 1.02 + 0.2 * _vmin, label, lbl_size, GRAY, 0.2)


func _center_text(cx: float, baseline: float, text: String, size: int, color: Color) -> void:
	var w := _tw(_font, text, size)
	_text(_font, cx - w * 0.5, baseline, text, size, color, HORIZONTAL_ALIGNMENT_LEFT, -1.0, false)


func _spaced_width(size: int, text: String, spacing_em: float) -> float:
	var total := 0.0
	for i in text.length():
		total += _tw(_font, text[i], size)
	return total + spacing_em * float(size) * maxf(0.0, float(text.length() - 1))


func _draw_checkered_flag(c: Vector2, size: float) -> void:
	# small waving checkered flag icon (the web build used the 🏁 emoji)
	var w := size * 1.05
	var h := size * 0.78
	var x0 := c.x - w * 0.5
	var y0 := c.y - h * 0.55
	draw_line(Vector2(x0, y0 - h * 0.15), Vector2(x0, y0 + h * 1.1), WHITE, maxf(2.0, size * 0.1))
	var cols := 4
	var rows := 3
	for r in rows:
		for col in cols:
			var cw := w / float(cols)
			var ch := h / float(rows)
			if (r + col) % 2 == 0:
				draw_rect(Rect2(x0 + col * cw, y0 + float(r) * ch, cw + 0.5, ch + 0.5), WHITE)
			else:
				draw_rect(Rect2(x0 + col * cw, y0 + float(r) * ch, cw + 0.5, ch + 0.5), Color(0.08, 0.08, 0.1))


func _draw_time() -> void:
	var right := _vp.x - 2.2 * _vmin
	var top := 2.2 * _vmin
	var label_size := _px(10.0, 1.25, 15.0)
	_spaced(_font, right, top + label_size * 0.85, "TIME", label_size, CYAN, 0.22, 2)
	var time_size := _px(28.0, 4.4, 56.0)
	var ty := top + label_size * 0.85 + 0.25 * _vmin + time_size * 0.95
	var shown: float = main.finish_time if (main.race_state == "finished" or main.race_state == "result") else main.race_time
	var txt: String = main.fmt_time(shown) if main.has_method("fmt_time") else "--:--.--"
	_text(_font, right - 400.0, ty, txt, time_size, WHITE, HORIZONTAL_ALIGNMENT_RIGHT, 400.0)
	var frac_size := _px(10.0, 1.35, 16.0)
	var fy := ty + 0.55 * _vmin + frac_size * 0.95
	var ncp := Route.NCP
	var cp: int = main.cp
	var parts := ["CHECKPOINT ", str(cp), "/%d" % ncp]
	var sizes := [_spaced_width(frac_size, parts[0], 0.14), _spaced_width(frac_size, parts[1], 0.14), _spaced_width(frac_size, parts[2], 0.14)]
	var total: float = sizes[0] + sizes[1] + sizes[2]
	var cx := right - total
	_spaced(_font, cx, fy, parts[0], frac_size, Color("cfd6de"), 0.14, 0)
	cx += sizes[0]
	_spaced(_font, cx, fy, parts[1], frac_size, CYAN, 0.14, 0)
	cx += sizes[1]
	_spaced(_font, cx, fy, parts[2], frac_size, Color("cfd6de"), 0.14, 0)


func _draw_callouts() -> void:
	var cs: Array = main.callouts
	if cs.is_empty():
		return
	var top := _vp.y * 0.22
	var y := top
	var cx := _vp.x * 0.5
	for c in cs:
		var age: float = c.age
		var big: bool = c.big
		var kind: String = c.kind
		var bold_size := _px(24.0, 4.3, 56.0) if big else _px(18.0, 3.1, 40.0)
		var sub_size := _px(12.0, 1.7, 22.0)
		var accent := GOLD
		var sub_col := GOLD
		if kind == "good":
			accent = GOOD_A
			sub_col = GOOD_B
		elif kind == "bad":
			accent = BAD_A
			sub_col = BAD_B
		elif kind == "drift":
			accent = DRIFT_A
			sub_col = DRIFT_B
		var text := String(c.text).to_upper()
		var sub := String(c.sub).to_upper()
		var pad_l := 1.2 * _vmin
		var pad_r := 2.2 * _vmin
		var pad_v := 0.75 * _vmin
		var gap := 1.2 * _vmin
		var bar_w := maxf(4.0, 0.75 * _vmin)
		var text_w := _tw(_font_i, text, bold_size) + _tw(_font_i, text, bold_size) * 0.12 # room for slant
		var sub_w := (_tw(_font_i, sub, sub_size) * 1.12 + 0.5 * _vmin) if sub != "" else 0.0
		var content_h := maxf(float(bold_size) * 1.05, float(sub_size) * 1.05)
		var box_w := pad_l + bar_w + gap + text_w + sub_w + pad_r
		var box_h := content_h + pad_v * 2.0
		# animation: in .22s ease-out-back from translateX(-4vw) scale .9; out .28s translateY(-1.2vmin) fade
		var tx := 0.0
		var ty := 0.0
		var sc := 1.0
		var alpha := 1.0
		if age < 0.22:
			var p: float = age / 0.22
			var e: float = _ease_out_back(p)
			tx = -4.0 * _vw * (1.0 - _ease_out_cubic(p))
			sc = lerpf(0.9, 1.0, e)
			alpha = clampf(p / 0.6, 0.0, 1.0)
		elif age > 1.9:
			var o: float = clampf((age - 1.9) / 0.28, 0.0, 1.0)
			ty = -1.2 * _vmin * _ease_out_cubic(o)
			alpha = 1.0 - o
		var cy := y + box_h * 0.5
		var ccx := cx + tx
		# background parallelogram (skewX(-10deg) about centre) with drop shadow
		var sk := tan(deg_to_rad(-10.0))
		var corners := PackedVector2Array()
		for corner in [Vector2(-box_w * 0.5, -box_h * 0.5), Vector2(box_w * 0.5, -box_h * 0.5), Vector2(box_w * 0.5, box_h * 0.5), Vector2(-box_w * 0.5, box_h * 0.5)]:
			var lp: Vector2 = corner * sc
			var gx: float = ccx + lp.x + sk * lp.y
			var gy: float = cy + ty + lp.y
			corners.append(Vector2(gx, gy + 0.3 * _vmin))
		draw_colored_polygon(corners, Color(0.0, 0.0, 0.0, 0.28 * alpha))
		corners = PackedVector2Array()
		for corner in [Vector2(-box_w * 0.5, -box_h * 0.5), Vector2(box_w * 0.5, -box_h * 0.5), Vector2(box_w * 0.5, box_h * 0.5), Vector2(-box_w * 0.5, box_h * 0.5)]:
			var lp: Vector2 = corner * sc
			var gx: float = ccx + lp.x + sk * lp.y
			var gy: float = cy + ty + lp.y
			corners.append(Vector2(gx, gy))
		draw_colored_polygon(corners, Color(10.0 / 255.0, 12.0 / 255.0, 16.0 / 255.0, 0.88 * alpha))
		# content (upright): bar + bold italic text + golden subtext
		var x := ccx - (box_w * sc) * 0.5 + pad_l * sc
		var bar_h := maxf(float(bold_size) * 0.98, float(sub_size) * 1.25) * sc
		draw_rect(Rect2(x, cy + ty - bar_h * 0.5, bar_w * sc, bar_h), Color(accent.r, accent.g, accent.b, alpha))
		x += (bar_w + gap) * sc
		var base := cy + ty + (_font.get_ascent(bold_size * sc) - _font.get_descent(bold_size * sc)) * 0.5
		_draw_italic_raw(Vector2(x, base), text, bold_size * sc, Color(1, 1, 1, alpha))
		x += _tw(_font_i, text, int(round(float(bold_size) * sc))) * 1.12
		if sub != "":
			x += 0.5 * _vmin
			var sub_b := cy + ty + (_font.get_ascent(sub_size * sc) - _font.get_descent(sub_size * sc)) * 0.5
			_draw_italic_raw(Vector2(x, sub_b), sub, sub_size * sc, Color(sub_col.r, sub_col.g, sub_col.b, alpha))
		y += (box_h + 0.9 * _vmin)


func _draw_italic_raw(pos: Vector2, text: String, size: float, color: Color) -> void:
	var isz := int(round(size))
	text = JRUtil.glyph(_font_i, text)
	draw_set_transform_matrix(Transform2D(Vector2(1, 0), Vector2(0.20, 1), Vector2(-0.20 * pos.y, 0.0)))
	draw_string(_font_i, Vector2(pos.x, pos.y + isz * 0.02), text, HORIZONTAL_ALIGNMENT_LEFT, -1, isz, color)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _ease_out_cubic(t: float) -> float:
	var u := 1.0 - clampf(t, 0.0, 1.0)
	return 1.0 - u * u * u


func _ease_out_back(t: float) -> float:
	var x := clampf(t, 0.0, 1.0) - 1.0
	var c1 := 1.70158
	var c3 := c1 + 1.0
	return 1.0 + c3 * x * x * x + c1 * x * x


func _draw_drift_live() -> void:
	if main.drift_active and main.drift_pts > 12.0:
		var size := _px(16.0, 2.3, 30.0)
		var txt := "DRIFT  +%d" % int(round(main.drift_pts))
		var w := _tw(_font_i, txt, size) * 1.12
		var base := _vp.y * 0.44 + (_font.get_ascent(size) - _font.get_descent(size)) * 0.5
		_italic(Vector2(_vp.x * 0.5 - w * 0.5, base), txt, size, DRIFT_B)


func _draw_overlay_msg() -> void:
	if not main.msg_active:
		return
	var text := String(main.msg_text).to_upper()
	if text == "":
		return
	var kind: String = main.msg_kind
	var size_f := clampf(24.0 * _vmin, 90.0, 300.0)
	if kind == "small":
		size_f *= 0.28
	elif kind == "warn":
		size_f *= 0.42
	var size := int(round(size_f))
	var col := WHITE
	if kind == "go":
		col = GOLD
	elif kind == "warn":
		col = BAD_A
	var age: float = main.msg_age
	# pop animation: .9s cubic-bezier(.15,1.5,.35,1): opacity 0->1, scale 2.1->1
	var p := clampf(age / 0.9, 0.0, 1.0)
	var e := _ease_out_back(p)
	var sc := lerpf(2.1, 1.0, e)
	var alpha := clampf(age / 0.18, 0.0, 1.0)
	var w := _tw(_font_i, text, size) * 1.12
	var cx := _vp.x * 0.5
	var cy := _vp.y * 0.5
	# scale about the centre: draw within transform that scales glyph metrics
	var draw_size := int(round(float(size) * sc))
	var w2 := _tw(_font_i, text, draw_size) * 1.12
	var asc := _font.get_ascent(draw_size)
	var desc := _font.get_descent(draw_size)
	var base_y := cy + (asc - desc) * 0.5
	draw_set_transform_matrix(Transform2D(Vector2(1, 0), Vector2(0.20, 1), Vector2(-0.20 * base_y, 0.0)))
	# dark shadow + warm gold glow, then the fill
	draw_string(_font_i, Vector2(cx - w2 * 0.5 + 0.6 * _vmin, base_y + 1.0 * _vmin), text, HORIZONTAL_ALIGNMENT_LEFT, -1, draw_size, Color(0, 0, 0, 0.5 * alpha))
	draw_string(_font_i, Vector2(cx - w2 * 0.5 - 0.3 * _vmin, base_y + 0.3 * _vmin), text, HORIZONTAL_ALIGNMENT_LEFT, -1, draw_size, Color(1.0, 0.85, 0.23, 0.22 * alpha))
	draw_string(_font_i, Vector2(cx - w2 * 0.5, base_y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, draw_size, Color(col.r, col.g, col.b, alpha))
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_hint() -> void:
	if main.hint_t <= 0.0:
		return
	var alpha: float = clampf(main.hint_t / 0.6, 0.0, 1.0)
	var fs := _px(10.0, 1.3, 15.0)
	var kbd_fs := int(round(fs * 0.82))
	# segments: [kbd, text] pairs matching the web #hint line
	var segs: Array = [
		["W", ""], ["", "/"], ["↑", ""], ["", " accelerate  ·  "],
		["S", ""], ["", "/"], ["↓", ""], ["", " brake  ·  "],
		["A", ""], ["D", ""], ["", "/"], ["←", ""], ["→", ""], ["", " steer  ·  "],
		["SPACE", ""], ["", " jump  ·  "], ["C", ""], ["", " handbrake  ·  "],
		["SHIFT", ""], ["", " nitro  ·  "], ["B", ""], ["", " look back  ·  "], ["ESC", ""], ["", " pause  ·  "],
		["R", ""], ["", " restart  ·  "], ["M", ""], ["", " mute"],
	]
	var space_w := _tw(_font, " ", fs)
	var total := 0.0
	var parts: Array = []
	for sg in segs:
		var k: String = sg[0]
		var t: String = sg[1]
		if k != "":
			var kw := _tw(_font_kbd, k, kbd_fs)
			var pad_x := 0.5 * float(kbd_fs)
			var pad_top := 0.28 * float(kbd_fs)
			var pad_bot := 0.24 * float(kbd_fs)
			var kh := float(kbd_fs) + pad_top + pad_bot
			parts.append({"type": "kbd", "text": k, "w": kw + pad_x * 2.0, "h": kh, "px": pad_x, "pt": pad_top})
			total += kw + pad_x * 2.0
		if t != "":
			var tw := _tw(_font, t, fs)
			parts.append({"type": "txt", "text": t, "w": tw})
			total += tw
	var pad_all_x := 1.6 * _vmin
	var pad_y := 0.7 * _vmin
	var pill_w := total + pad_all_x * 2.0
	var pill_h := float(kbd_fs) + 0.52 * float(kbd_fs) + pad_y * 2.0
	var x0 := _vp.x * 0.5 - pill_w * 0.5
	var y0 := _vp.y - 2.2 * _vmin - pill_h
	# pill background
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(10.0 / 255.0, 12.0 / 255.0, 16.0 / 255.0, 0.55 * alpha)
	sb.border_color = Color(1, 1, 1, 0.08 * alpha)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(pill_h * 0.5)))
	draw_style_box(sb, Rect2(x0, y0, pill_w, pill_h))
	var x := x0 + pad_all_x
	var cy := y0 + pill_h * 0.5
	for p in parts:
		if p.type == "kbd":
			var kw: float = p.w
			var kh: float = p.h
			var kb := StyleBoxFlat.new()
			kb.bg_color = Color(1, 1, 1, 0.14 * alpha)
			kb.border_color = Color(1, 1, 1, 0.28 * alpha)
			kb.border_width_left = 1
			kb.border_width_right = 1
			kb.border_width_top = 1
			kb.border_width_bottom = 2
			kb.set_corner_radius_all(int(round(kbd_fs * 0.3)))
			var ky := cy - kh * 0.5
			draw_style_box(kb, Rect2(x, ky, kw, kh))
			var base := cy + (_font_kbd.get_ascent(kbd_fs) - _font_kbd.get_descent(kbd_fs)) * 0.5
			draw_string(_font_kbd, Vector2(x + float(p.px), base), JRUtil.glyph(_font_kbd, p.text), HORIZONTAL_ALIGNMENT_LEFT, -1, kbd_fs, Color(1, 1, 1, alpha))
			x += kw
		else:
			var base2 := cy + (_font.get_ascent(fs) - _font.get_descent(fs)) * 0.5
			draw_string(_font, Vector2(x, base2), JRUtil.glyph(_font, p.text), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.914, 0.929, 0.949, alpha))
			x += float(p.w)
