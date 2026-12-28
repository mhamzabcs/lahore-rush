extends Control
## Title / pause / result overlays rebuilt from the web build's DOM/CSS (overlay-title,
## overlay-result, overlay-pause), adapted to the new map picker: selection only previews the
## chosen track on an enlarged route map (no loading / no lag); the map loads when the race starts.
## Pause menu (Esc / P) offers Resume and Back to map selection. This node keeps processing while
## the tree is paused, so it also owns the global menu keys and clicks.

var main # scripts/main.gd
var _font: SystemFont
var _font_i: SystemFont
var _font_kbd: SystemFont
var _vp := Vector2(1280, 720)
var _vmin := 7.2
var _t := 0.0
var _backdrop: ImageTexture
var _route_cache: Dictionary = {}
var _map_rects: Dictionary = {}
var _start_rect := Rect2()
var _res_start_rect := Rect2()
var _pause_rects: Array[Rect2] = [Rect2(), Rect2()]
var _pause_sel := 0
var _active := false

const CYAN := Color("5fe3f0")
const GOLD := Color("ffd83a")
const GRAY := Color("aeb6c2")
const DIM := Color("8f98a6")
const LIGHT := Color("e9edf2")
const OPTIONS := ["rahbar", "city"]


func _ready() -> void:
	name = "Overlays"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Helvetica Neue", "Impact", "Arial"])
	_font.font_weight = 700
	_font_i = SystemFont.new()
	_font_i.font_names = PackedStringArray(["DIN Condensed", "Arial Narrow", "Helvetica Neue", "Impact", "Arial"])
	_font_i.font_weight = 700
	_font_i.font_italic = false # synthetic oblique in _italic()
	_font_kbd = SystemFont.new()
	_font_kbd.font_names = PackedStringArray(["Arial Narrow", "Helvetica Neue", "Arial"])
	_font_kbd.font_weight = 700
	# radial backdrop: centre rgba(6,7,18,.42) -> edge rgba(5,6,16,.86)
	var s := 160
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	for y in s:
		for x in s:
			var u := (float(x) + 0.5) / float(s) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(s) * 2.0 - 1.0
			var r := sqrt(u * u * 0.82 + (v + 0.16) * (v + 0.16) * 1.15)
			var t := clampf((r - 0.15) / 0.9, 0.0, 1.0)
			img.set_pixel(x, y, Color(6.0 / 255.0, 7.0 / 255.0, 18.0 / 255.0, lerpf(0.42, 0.86, t)))
	_backdrop = ImageTexture.create_from_image(img)
	# pre-build both route outlines once (map data only, no world) so switching the picker never lags
	_route_for("rahbar")
	_route_for("city")


func _process(delta: float) -> void:
	_t += delta
	if main == null:
		return
	var want: bool = main.race_state == "title" or main.race_state == "result" or main.paused
	if want != _active:
		_active = want
		visible = want # clears the last frame's canvas when the overlay closes
		mouse_filter = Control.MOUSE_FILTER_STOP if _active else Control.MOUSE_FILTER_IGNORE
		if not want:
			_pause_sel = 0
		queue_redraw()
	if _active:
		queue_redraw()


# ============================================================ input (always processes, even paused)

func _input(event: InputEvent) -> void:
	if main == null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var kc: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		# pause menu keys first
		if main.paused:
			match kc:
				KEY_ESCAPE, KEY_P:
					main.toggle_pause()
				KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_TAB:
					_pause_sel = 1 - _pause_sel
				KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
					_activate_pause_option()
				KEY_R:
					main.restart_to_countdown()
				KEY_M:
					main.audio.toggle_mute()
			return
		match kc:
			KEY_M:
				main.audio.toggle_mute()
			KEY_ESCAPE:
				if main.can_pause():
					main.toggle_pause()
			KEY_P:
				if main.can_pause():
					main.toggle_pause()
			KEY_R:
				if main.race_state != "title":
					main.restart_to_countdown()
			KEY_ENTER, KEY_KP_ENTER:
				if main.race_state == "title":
					main.start_race()
				elif main.race_state == "result":
					main.restart_to_countdown()
			KEY_LEFT:
				if main.race_state == "title":
					main.select_map(-1)
			KEY_RIGHT:
				if main.race_state == "title":
					main.select_map(1)


func _activate_pause_option() -> void:
	if not main.paused:
		return
	if _pause_sel == 0:
		main.toggle_pause()
	else:
		main.back_to_title()


func _gui_input(event: InputEvent) -> void:
	if main == null or not _active:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var pos: Vector2 = event.position
		if main.paused:
			for i in _pause_rects.size():
				if _pause_rects[i].has_point(pos):
					_pause_sel = i
					_activate_pause_option()
					return
		elif main.race_state == "title":
			for map_id in _map_rects:
				if (_map_rects[map_id] as Rect2).has_point(pos):
					main.select_map_id(map_id)
					return
			if _start_rect.has_point(pos):
				main.start_race()
		elif main.race_state == "result":
			if _res_start_rect.has_point(pos):
				main.restart_to_countdown()


# ============================================================ text helpers

func _tw(font: Font, text: String, size: int) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


func _spaced_w(font: Font, text: String, size: int, sp_em: float) -> float:
	var total := 0.0
	for i in text.length():
		total += _tw(font, text[i], size)
	return total + sp_em * float(size) * maxf(0.0, float(text.length() - 1))


func _fit_size(font: Font, text: String, size: int, max_w: float, sp_em: float) -> int:
	var s := size
	while s > 7 and _spaced_w(font, text, s, sp_em) > max_w:
		s -= 1
	return s


## letter-spaced text; align 0 left, 1 center, 2 right; returns width
func _spaced(font: Font, x: float, baseline: float, text: String, size: int, color: Color, sp_em: float, align := 0) -> float:
	var sp := sp_em * float(size)
	var total := _spaced_w(font, text, size, sp_em)
	var start := x
	if align == 1:
		start = x - total * 0.5
	elif align == 2:
		start = x - total
	var cx := start
	for i in text.length():
		draw_string(font, Vector2(cx, baseline), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
		cx += _tw(font, text[i], size) + sp
	return total


func _skew(baseline: float) -> Transform2D:
	return Transform2D(Vector2(1.0, 0.0), Vector2(0.20, 1.0), Vector2(-0.20 * baseline, 0.0))


func _italic(x: float, baseline: float, text: String, size: int, color: Color, align := 0) -> float:
	var w := _tw(_font_i, text, size) * 1.1
	var start := x
	if align == 1:
		start = x - w * 0.5
	elif align == 2:
		start = x - w
	draw_set_transform_matrix(_skew(float(baseline)))
	draw_string(_font_i, Vector2(start, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	return w


func _italic_glow(x: float, baseline: float, text: String, size: int, color: Color, align := 0) -> float:
	var w := _tw(_font_i, text, size) * 1.1
	var start := x - (w * 0.5 if align == 1 else w if align == 2 else 0.0)
	draw_set_transform_matrix(_skew(float(baseline)))
	draw_string(_font_i, Vector2(start - 1.0, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.72, 0.2, 0.30))
	draw_string(_font_i, Vector2(start + 1.0, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.3, 0.5, 0.18))
	draw_string(_font_i, Vector2(start, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	return w


func _wrap(font: Font, text: String, size: int, max_w: float) -> Array:
	var lines: Array = []
	var cur := ""
	for word in text.split(" "):
		var trial := word if cur == "" else cur + " " + word
		if _tw(font, trial, size) > max_w and cur != "":
			lines.append(cur)
			cur = word
		else:
			cur = trial
	if cur != "":
		lines.append(cur)
	return lines


func _wrap_center(font: Font, cx: float, y: float, text: String, size: int, color: Color, max_w: float) -> float:
	var lines := _wrap(font, text, size, max_w)
	var lh := float(size) * 1.3
	for i in lines.size():
		var w := _tw(font, lines[i], size)
		draw_string(font, Vector2(cx - w * 0.5, y + float(i) * lh + float(size) * 0.85), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	return float(lines.size()) * lh


func _blink() -> float:
	return 0.45 + 0.55 * (0.5 + 0.5 * sin(TAU * _t / 1.3))


func _card(rect: Rect2, corner: float, bg := Color(14.0 / 255.0, 16.0 / 255.0, 22.0 / 255.0, 0.84)) -> void:
	var sh := StyleBoxFlat.new()
	sh.bg_color = Color(0, 0, 0, 0.35)
	sh.set_corner_radius_all(int(round(corner)))
	draw_style_box(sh, Rect2(rect.position + Vector2(0.0, 1.2 * _vmin), rect.size))
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = Color(1, 1, 1, 0.10)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(corner)))
	draw_style_box(sb, rect)


func _kbd(x: float, cy: float, text: String, size: int, gold := false) -> float:
	var kw := _tw(_font_kbd, text, size) * 1.04 + 1.0 * float(size)
	var pad_top := 0.28 * float(size)
	var pad_bot := 0.24 * float(size)
	var kh := float(size) + pad_top + pad_bot
	var sb := StyleBoxFlat.new()
	sb.bg_color = GOLD if gold else Color(1, 1, 1, 0.14)
	sb.border_color = Color("c9a81e") if gold else Color(1, 1, 1, 0.28)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 2
	sb.set_corner_radius_all(int(round(float(size) * 0.3)))
	draw_style_box(sb, Rect2(x, cy - kh * 0.5, kw, kh))
	var base := cy + (_font_kbd.get_ascent(size) - _font_kbd.get_descent(size)) * 0.5
	draw_string(_font_kbd, Vector2(x + 0.5 * float(size), base), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0.07, 0.07, 0.07) if gold else Color(1, 1, 1))
	return kw


func _draw_backdrop() -> void:
	draw_texture_rect(_backdrop, Rect2(Vector2.ZERO, _vp), false)


func _route_for(map_id: String) -> Route:
	if not _route_cache.has(map_id):
		_route_cache[map_id] = Route.load_map(map_id)
	return _route_cache[map_id]


# ============================================================ draw dispatch

func _draw() -> void:
	if main == null or not _active:
		return
	_vp = get_viewport_rect().size
	_vmin = minf(_vp.x, _vp.y) / 100.0
	_draw_backdrop()
	if main.race_state == "title":
		_draw_title()
	elif main.paused:
		_draw_pause()
	elif main.race_state == "result":
		_draw_result()


# ============================================================ map drawing helpers

func _route_points(rt: Route, box: Rect2, samples: int) -> Dictionary:
	var minx := 1.0e9
	var maxx := -1.0e9
	var minz := 1.0e9
	var maxz := -1.0e9
	var step := maxi(1, int(rt.N / samples))
	var xs: Array = []
	var zs: Array = []
	var i := 0
	while i < rt.N:
		xs.append(rt.X[i])
		zs.append(rt.Z[i])
		minx = minf(minx, rt.X[i])
		maxx = maxf(maxx, rt.X[i])
		minz = minf(minz, rt.Z[i])
		maxz = maxf(maxz, rt.Z[i])
		i += step
	var w := maxx - minx
	var h := maxz - minz
	# tall, narrow tracks are drawn rotated 90 deg so the enlarged map fills a landscape panel
	var rotate := h > w * 1.15
	var uw := h if rotate else w
	var uh := w if rotate else h
	var k: float = minf(box.size.x / maxf(uw, 1.0), box.size.y / maxf(uh, 1.0)) * 0.94
	var cc := box.position + box.size * 0.5
	var map_pt := func(x: float, z: float) -> Vector2:
		var dx := x - (minx + maxx) * 0.5
		var dz := z - (minz + maxz) * 0.5
		if rotate:
			return cc + Vector2(dz * k, dx * k)
		return cc + Vector2(dx * k, dz * k)
	return {"xs": xs, "zs": zs, "pt": map_pt}


func _draw_route_preview(rt: Route, box: Rect2, selected: bool) -> void:
	# small route outline on the map buttons
	var d := _route_points(rt, box, 90)
	var pts := PackedVector2Array()
	for j in d.xs.size():
		pts.append(d.pt.call(d.xs[j], d.zs[j]))
	draw_polyline(pts, GOLD if selected else Color("8f98a6"), maxf(2.5, 0.45 * _vmin), true)
	if pts.size() > 0:
		draw_circle(pts[0], maxf(2.5, 0.45 * _vmin), Color(1, 1, 1))
		draw_circle(pts[pts.size() - 1], maxf(2.5, 0.45 * _vmin), Color("ff4a4a"))


func _draw_route_big(rt: Route, box: Rect2) -> void:
	# enlarged track outline: whole route fitted in the panel, checkpoints as gold dots,
	# start (white) and finish (red) markers
	var d := _route_points(rt, box, 420)
	var pts := PackedVector2Array()
	for j in d.xs.size():
		pts.append(d.pt.call(d.xs[j], d.zs[j]))
	draw_polyline(pts, Color(0.02, 0.03, 0.05, 0.85), maxf(5.0, 1.25 * _vmin), true)
	draw_polyline(pts, GOLD, maxf(3.0, 0.62 * _vmin), true)
	var cr: float = maxf(3.5, 0.65 * _vmin)
	for ci in range(0, rt.checkpoints.size() - 1):
		var cs := clampf(float(rt.checkpoints[ci]), 0.0, rt.L - 1.0)
		var idx := int(round(cs))
		var cp: Vector2 = d.pt.call(rt.X[idx], rt.Z[idx])
		draw_circle(cp, cr, Color(1.0, 0.85, 0.25))
		draw_arc(cp, cr, 0.0, TAU, 12, Color(0.12, 0.09, 0.02), maxf(1.5, 0.22 * _vmin), true)
	if pts.size() > 0:
		var sr: float = maxf(5.0, 0.95 * _vmin)
		draw_circle(pts[0], sr, Color(1, 1, 1))
		draw_arc(pts[0], sr, 0.0, TAU, 16, Color(0.08, 0.1, 0.14), maxf(2.0, 0.3 * _vmin), true)
		var fin: Vector2 = pts[pts.size() - 1]
		draw_circle(fin, sr, Color("ff4a4a"))
		draw_arc(fin, sr, 0.0, TAU, 16, Color(0.24, 0.05, 0.05), maxf(2.0, 0.3 * _vmin), true)


# ============================================================ title screen

func _draw_title() -> void:
	var px := 5.0 * _vmin
	var ptop := 3.4 * _vmin
	var pbot := 2.8 * _vmin
	var card_w: float = minf(880.0, 0.92 * _vp.x)
	var sec_w := card_w - 2.0 * px
	var kicker_s := int(round(clampf(1.4 * _vmin, 11.0, 16.0)))
	var h1_s := int(round(clampf(9.5 * _vmin, 48.0, 112.0)))
	var tag_s := int(round(clampf(1.8 * _vmin, 13.0, 21.0)))
	var tip_s := int(round(clampf(1.4 * _vmin, 11.0, 16.0)))
	var start_s := int(round(clampf(2.4 * _vmin, 16.0, 30.0)))
	var best_s := int(round(clampf(1.35 * _vmin, 11.0, 15.0)))
	var tag_text := "Rush-hour street race through Lahore after dark. 8 drivers, 8 checkpoints, one winner."
	var tip_text := "Slip past rickshaws and jingle trucks for close-call combos, jump clean over cars — and mind the jaywalkers."
	var tag_lines := _wrap(_font, tag_text, tag_s, minf(sec_w, 42.0 * tag_s))
	var tip_lines := _wrap(_font, tip_text, tip_s, minf(sec_w, 70.0 * tip_s))
	var tag_h := float(tag_lines.size()) * float(tag_s) * 1.25
	var tip_h := float(tip_lines.size()) * float(tip_s) * 1.35
	var canvas_px: float = clampf(6.8 * _vmin, 44.0, 76.0)
	var map_pad_v := 0.8 * _vmin
	var map_item_h := canvas_px + 2.0 * map_pad_v
	var start_h := float(start_s) * 1.35
	var best_h: float = (float(best_s) * 1.25) if main.best_time > 0.0 else 0.0
	# fixed stack height without the enlarged map panel (the map takes whatever the window can spare)
	var fixed: float = ptop + float(kicker_s) * 1.2 + 0.9 * _vmin + float(h1_s) * 0.86 * 2.0 \
		+ 1.1 * _vmin + tag_h + 1.3 * _vmin + tip_h + 1.4 * _vmin \
		+ map_item_h + 1.2 * _vmin + 1.4 * _vmin + start_h + (1.1 * _vmin + best_h if best_h > 0.0 else 0.0) + pbot
	var preview_h: float = clampf(_vp.y * 0.94 - fixed, 110.0, 430.0)
	var card_h: float = fixed + preview_h
	var x0 := (_vp.x - card_w) * 0.5
	var y0 := maxf(0.0, (_vp.y - card_h) * 0.5)
	_card(Rect2(x0, y0, card_w, card_h), 1.6 * _vmin)
	var cx := _vp.x * 0.5
	var y := y0 + ptop
	# kicker
	_spaced(_font, cx, y + float(kicker_s) * 0.9, "LAHORE RUSH  ·  NIGHT RUN PROTOTYPE", kicker_s, GOLD, 0.42, 1)
	y += float(kicker_s) * 1.2 + 0.9 * _vmin
	# h1
	var h1_line := float(h1_s) * 0.86
	var base1 := y + float(h1_s) * 0.76
	_italic(cx, base1, "ONE NIGHT IN", h1_s, Color(1, 1, 1), 1)
	_italic_glow(cx, base1 + h1_line, "LAHORE", h1_s, GOLD, 1)
	y += h1_line * 2.0 + 1.1 * _vmin
	y += _wrap_center(_font, cx, y, tag_text, tag_s, Color("d6dbe3"), minf(sec_w, 42.0 * tag_s)) + 0.25 * float(tag_s)
	y += 1.3 * _vmin - 0.25 * float(tag_s)
	y += _wrap_center(_font, cx, y, tip_text, tip_s, GRAY, minf(sec_w, 70.0 * tip_s)) + 0.15 * float(tip_s)
	y += 1.4 * _vmin - 0.15 * float(tip_s)
	# map picker buttons (selection only; nothing loads until the race starts)
	var grid_w: float = minf(760.0, sec_w)
	var gx := cx - grid_w * 0.5
	var mb_gap := 1.2 * _vmin
	var item_w := (grid_w - mb_gap) * 0.5
	_map_rects.clear()
	for i in OPTIONS.size():
		var map_id: String = OPTIONS[i]
		var rt := _route_for(map_id)
		if rt == null:
			continue
		var rx := gx + float(i) * (item_w + mb_gap)
		var rect := Rect2(rx, y, item_w, map_item_h)
		_map_rects[map_id] = rect
		var sel: bool = map_id == main.selected_map
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1.0, 0.847, 0.227, 0.13) if sel else Color(1, 1, 1, 0.05)
		sb.border_color = GOLD if sel else Color(1, 1, 1, 0.2)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(int(round(0.6 * _vmin)))
		draw_style_box(sb, rect)
		var cpad := 1.1 * _vmin
		var cbox := Rect2(rx + cpad, y + (map_item_h - canvas_px) * 0.5, canvas_px, canvas_px)
		_draw_route_preview(rt, cbox, sel)
		var tx := rx + cpad + canvas_px + 1.1 * _vmin
		var text_w := rx + item_w - cpad - tx
		var name_s := _fit_size(_font, rt.name, int(round(clampf(1.75 * _vmin, 12.0, 20.0))), text_w, 0.08)
		var info_s := _fit_size(_font, rt.info, int(round(clampf(1.26 * _vmin, 9.0, 14.0))), text_w, 0.06)
		var block_h := float(name_s) * 1.1 + float(info_s) * 1.25 + 0.25 * _vmin
		var by := y + (map_item_h - block_h) * 0.5 + float(name_s) * 0.92
		_spaced(_font, tx, by, rt.name, name_s, LIGHT, 0.08, 0)
		_spaced(_font, tx, by + float(info_s) * 1.25 + 0.25 * _vmin, rt.info, info_s, GRAY, 0.06, 0)
	y += map_item_h + 1.2 * _vmin
	# enlarged map of the highlighted route (switches instantly with the picker)
	var sel_rt := _route_for(main.selected_map)
	var pv := Rect2(gx, y, grid_w, preview_h)
	var sbp := StyleBoxFlat.new()
	sbp.bg_color = Color(1, 1, 1, 0.035)
	sbp.border_color = Color(1, 1, 1, 0.12)
	sbp.set_border_width_all(1)
	sbp.set_corner_radius_all(int(round(0.6 * _vmin)))
	draw_style_box(sbp, pv)
	if sel_rt != null:
		var cap_s := int(round(clampf(1.3 * _vmin, 10.0, 15.0)))
		var cap_base := pv.position.y + 0.9 * _vmin + float(cap_s) * 0.9
		_spaced(_font, pv.position.x + 1.4 * _vmin, cap_base, sel_rt.name, cap_s, GOLD, 0.18, 0)
		_spaced(_font, pv.position.x + pv.size.x - 1.4 * _vmin, cap_base, sel_rt.info, cap_s, GRAY, 0.12, 2)
		var top_pad := 0.9 * _vmin + float(cap_s) + 0.8 * _vmin
		_draw_route_big(sel_rt, Rect2(pv.position.x + 2.2 * _vmin, pv.position.y + top_pad, pv.size.x - 4.4 * _vmin, pv.size.y - top_pad - 1.0 * _vmin))
	y += preview_h + 1.4 * _vmin
	# start prompt: PRESS [ENTER] TO START (blinking)
	var kbd_s := int(round(clampf(1.45 * _vmin, 11.0, 17.0)))
	_start_rect = _draw_prompt(cx, y, start_h, "ENTER", "TO START", start_s, kbd_s, _blink())
	y += start_h
	if main.best_time > 0.0:
		y += 1.1 * _vmin
		_spaced(_font, cx, y + float(best_s) * 0.85, "BEST TIME  " + main.fmt_time(main.best_time), best_s, DIM, 0.22, 1)


## "PRESS [KEY] REST" line with kbd chip; returns the clickable rect
func _draw_prompt(cx: float, y: float, h: float, key: String, rest: String, start_s: int, kbd_s: int, alpha: float) -> Rect2:
	var gap := 0.4 * _vmin
	var press_w := _tw(_font_i, "PRESS", start_s) * 1.1
	var rest_w := _tw(_font_i, rest, start_s) * 1.1
	var kbd_w := _tw(_font_kbd, key, kbd_s) * 1.04 + float(kbd_s)
	var total := press_w + gap + kbd_w + gap + rest_w
	var sx := cx - total * 0.5
	var scy := y + h * 0.5
	var base := scy + (_font_i.get_ascent(start_s) - _font_i.get_descent(start_s)) * 0.5
	_italic(sx, base, "PRESS", start_s, Color(1, 1, 1, alpha))
	var kw := _kbd(sx + press_w + gap, scy, key, kbd_s, true)
	_italic(sx + press_w + gap + kw + gap, base, rest, start_s, Color(1, 1, 1, alpha))
	return Rect2(sx - 1.0 * _vmin, y, total + 2.0 * _vmin, h)


# ============================================================ pause menu (Esc / P)

func _draw_pause() -> void:
	var vmin := _vmin
	var px := 4.2 * vmin
	var ptop := 3.2 * vmin
	var pbot := 2.8 * vmin
	var card_w: float = minf(560.0, 0.90 * _vp.x)
	var kicker_s := int(round(clampf(1.5 * vmin, 11.0, 17.0)))
	var btn_s := int(round(clampf(2.1 * vmin, 15.0, 26.0)))
	var tip_s := int(round(clampf(1.35 * vmin, 10.0, 15.0)))
	var btn_h: float = float(btn_s) * 2.15
	var btn_gap := 1.1 * vmin
	var btns := ["RESUME", "BACK TO MAP SELECTION"]
	var card_h: float = ptop + float(kicker_s) * 1.2 + 1.6 * vmin + btn_h * 2.0 + btn_gap + 1.8 * vmin + float(tip_s) * 1.3 + pbot
	var x0 := (_vp.x - card_w) * 0.5
	var y0 := (_vp.y - card_h) * 0.5
	_card(Rect2(x0, y0, card_w, card_h), 1.6 * vmin)
	var cx := _vp.x * 0.5
	var y := y0 + ptop
	_spaced(_font, cx, y + float(kicker_s) * 0.9, "PAUSED", kicker_s, GOLD, 0.42, 1)
	y += float(kicker_s) * 1.2 + 1.6 * vmin
	var btn_w := card_w - 2.0 * px
	var bx := cx - btn_w * 0.5
	for i in btns.size():
		var rect := Rect2(bx, y + float(i) * (btn_h + btn_gap), btn_w, btn_h)
		_pause_rects[i] = rect
		var sel: bool = i == _pause_sel
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1.0, 0.847, 0.227, 0.16) if sel else Color(1, 1, 1, 0.05)
		sb.border_color = GOLD if sel else Color(1, 1, 1, 0.22)
		sb.set_border_width_all(1 if not sel else 2)
		sb.set_corner_radius_all(int(round(0.7 * vmin)))
		draw_style_box(sb, rect)
		var base := rect.position.y + btn_h * 0.5 + (_font_i.get_ascent(btn_s) - _font_i.get_descent(btn_s)) * 0.5
		_italic(cx, base, btns[i], btn_s, GOLD if sel else Color(1, 1, 1), 1)
	y += btn_h * 2.0 + btn_gap + 1.8 * vmin
	_spaced(_font, cx, y + float(tip_s) * 0.85, "ESC — RESUME   ·   ARROWS + ENTER — SELECT   ·   R — RESTART", tip_s, GRAY, 0.12, 1)


# ============================================================ result card

func _ordinal(n: int) -> String:
	var v := n % 100
	if v >= 11 and v <= 13:
		return "%dTH" % n
	var s := "TH"
	match n % 10:
		1: s = "ST"
		2: s = "ND"
		3: s = "RD"
	return "%d%s" % [n, s]


func _fmt_int(n: int) -> String:
	var s := str(maxi(0, n))
	var out := ""
	var cnt := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		cnt += 1
		if cnt % 3 == 0 and i > 0:
			out = "," + out
	return out


func _draw_result() -> void:
	var vmin := _vmin
	var px := 4.2 * vmin
	var ptop := 3.6 * vmin
	var pbot := 3.2 * vmin
	var card_w: float = minf(760.0, 0.92 * _vp.x)
	var inner_w := card_w - 2.0 * px
	var kicker_s := int(round(clampf(1.5 * vmin, 11.0, 17.0)))
	var small_s := int(round(clampf(1.35 * vmin, 10.0, 15.0)))
	var big_s := int(round(clampf(10.0 * vmin, 56.0, 124.0)))
	var val_s := int(round(clampf(3.3 * vmin, 20.0, 40.0)))
	var stat_s := int(round(clampf(1.5 * vmin, 11.0, 17.0)))
	var row_s := int(round(clampf(1.7 * vmin, 12.0, 19.0)))
	var start_s := int(round(clampf(2.6 * vmin, 16.0, 32.0)))
	var kbd_s := int(round(clampf(1.45 * vmin, 11.0, 17.0)))
	var stats: Array = [
		["CLOSE CALLS", str(main.near_misses)], ["HOPS", str(main.hops)], ["PEDESTRIANS", str(main.peds_count)],
		["OVERTAKES", str(main.overtakes)], ["DRIFTS", str(main.drifts_banked)],
		["TOP SPEED", "%d KM/H" % int(round(main.top_speed))], ["CRASHES", str(main.crashes)],
	]
	var stat_row_h := float(stat_s) * 1.45
	var stat_lines: Array = []
	var cur: Array = []
	var cur_w := 0.0
	for st in stats:
		var iw := _spaced_w(_font, "◆", stat_s, 0.1) + 0.45 * vmin + _spaced_w(_font, st[0], stat_s, 0.1) + 0.5 * vmin + _spaced_w(_font, st[1], stat_s, 0.1)
		if not cur.is_empty() and cur_w + 2.0 * vmin + iw > inner_w:
			stat_lines.append(cur)
			cur = []
			cur_w = 0.0
		cur_w += (2.0 * vmin if not cur.is_empty() else 0.0) + iw
		cur.append(st)
	if not cur.is_empty():
		stat_lines.append(cur)
	var stats_h := float(stat_lines.size()) * stat_row_h
	var rows: Array = []
	for a in main.rivals.rivals:
		rows.append({"name": a.name, "color": a.color, "time": a.finish, "me": false})
	rows.append({"name": "YOU", "color": Color("8e1420"), "time": main.finish_time, "me": true})
	rows.sort_custom(func(a, b): return float(a.time) < float(b.time))
	var table_w: float = minf(560.0, inner_w)
	var trow_h := float(row_s) * 2.05
	var table_h := trow_h * float(rows.size())
	var top_h := maxf(float(big_s) * 0.95, float(val_s) + float(small_s) * 1.5) + float(small_s) * 1.3
	var start_h := float(start_s) * 1.35
	var card_h: float = ptop + float(kicker_s) * 1.2 + 1.4 * vmin + top_h + 2.0 * vmin + stats_h + 1.8 * vmin + table_h + 2.4 * vmin + start_h + pbot
	var x0 := (_vp.x - card_w) * 0.5
	var y0 := maxf(0.0, (_vp.y - card_h) * 0.5)
	_card(Rect2(x0, y0, card_w, card_h), 1.6 * vmin, Color(14.0 / 255.0, 16.0 / 255.0, 22.0 / 255.0, 0.90))
	var cx := _vp.x * 0.5
	var y := y0 + ptop
	_spaced(_font, cx, y + float(kicker_s) * 0.9, "RACE COMPLETE", kicker_s, GOLD, 0.42, 1)
	y += float(kicker_s) * 1.2 + 1.4 * vmin
	var pos_x := cx - 1.1 * vmin
	var rank_n: int = main.finish_rank
	var ord := _ordinal(rank_n)
	_spaced(_font, pos_x, y + float(small_s) * 0.9, "FINISH POSITION", small_s, GRAY, 0.24, 1)
	var num_txt := str(rank_n)
	var suf_txt := ord.substr(str(rank_n).length())
	var nsize := big_s
	var nw := _tw(_font_i, num_txt, nsize) * 1.1
	var sw := _tw(_font_i, suf_txt, int(round(float(nsize) * 0.46))) * 1.1
	var div_w := _tw(_font, "/8", int(round(float(nsize) * 0.42)))
	var group_w := nw + sw + 0.02 * float(nsize) + div_w
	var gx := pos_x - group_w * 0.5
	var base_b := y + float(small_s) * 1.3 + float(nsize) * 0.76
	_italic(gx, base_b, num_txt, nsize, GOLD)
	_italic(gx + nw + 0.02 * float(nsize), base_b - float(nsize) * 0.30, suf_txt, int(round(float(nsize) * 0.46)), GOLD)
	draw_string(_font, Vector2(gx + nw + sw + 0.04 * float(nsize), base_b), "/8", HORIZONTAL_ALIGNMENT_LEFT, -1, int(round(float(nsize) * 0.42)), GRAY)
	var times: Array = [
		["TIME", main.fmt_time(main.finish_time)],
		["BEST", main.fmt_time(main.best_time) + (" ★" if main.new_best else "")],
		["SCORE", _fmt_int(main.score)],
	]
	var tx := pos_x + group_w * 0.5 + 4.5 * vmin
	var col_gap := 2.8 * vmin
	for tt in times:
		var lw := _spaced_w(_font, tt[0], small_s, 0.24)
		var vw := _tw(_font, tt[1], val_s) * 1.04
		var base_s := base_b - float(val_s) - 0.35 * vmin
		_spaced(_font, tx, base_s, tt[0], small_s, GRAY, 0.24, 0)
		draw_string(_font, Vector2(tx, base_s + 0.4 * vmin + float(val_s) * 0.95), tt[1], HORIZONTAL_ALIGNMENT_LEFT, -1, val_s, Color(1, 1, 1))
		tx += maxf(lw, vw) + col_gap
	y += top_h + 2.0 * vmin
	for line in stat_lines:
		var total := 0.0
		for st in line:
			total += _spaced_w(_font, "◆", stat_s, 0.1) + 0.45 * vmin + _spaced_w(_font, st[0], stat_s, 0.1) + 0.5 * vmin + _spaced_w(_font, st[1], stat_s, 0.1)
		total += 2.0 * vmin * float(line.size() - 1)
		var sx := cx - total * 0.5
		var by := y + float(stat_s) * 0.9
		for st in line:
			sx += _spaced(_font, sx, by, "◆", stat_s, GOLD, 0.1, 0) + 0.45 * vmin
			sx += _spaced(_font, sx, by, st[0], stat_s, Color("cfd6de"), 0.1, 0) + 0.5 * vmin
			sx += _spaced(_font, sx, by, st[1], stat_s, Color(1, 1, 1), 0.1, 0) + 2.0 * vmin
		y += stat_row_h
	y += 1.8 * vmin - (stat_row_h - float(stat_s) * 1.1)
	var t_x0 := cx - table_w * 0.5
	var dot_r := 0.45 * float(row_s)
	for i in rows.size():
		var r: Dictionary = rows[i]
		var ry := y + float(i) * trow_h
		if r.me:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(1.0, 0.847, 0.227, 0.12)
			sb.set_corner_radius_all(int(round(0.4 * vmin)))
			draw_style_box(sb, Rect2(t_x0, ry + 0.1 * vmin, table_w, trow_h - 0.2 * vmin))
		var rcy := ry + trow_h * 0.5
		var base := rcy + (_font.get_ascent(row_s) - _font.get_descent(row_s)) * 0.5
		draw_string(_font, Vector2(t_x0 + 0.9 * vmin, base), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, row_s, GOLD)
		var dot_x := t_x0 + 0.9 * vmin + float(row_s) * 1.9
		draw_circle(Vector2(dot_x, rcy), dot_r, r.color)
		var nm_x := dot_x + dot_r + 1.0 * vmin
		_spaced(_font, nm_x, base, r.name, row_s, Color(1, 1, 1), 0.06, 0)
		var tm_txt: String = main.fmt_time(float(r.time)) if float(r.time) >= 0.0 else "ON TRACK…"
		var tm_w := _tw(_font, tm_txt, row_s)
		draw_string(_font, Vector2(t_x0 + table_w - 0.9 * vmin - tm_w, base), tm_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, row_s, Color("cfd6de"))
		draw_line(Vector2(t_x0 + 0.9 * vmin, ry + trow_h), Vector2(t_x0 + table_w - 0.9 * vmin, ry + trow_h), Color(1, 1, 1, 0.07), 1.0)
	y += table_h + 2.4 * vmin
	_res_start_rect = _draw_prompt(cx, y, start_h, "ENTER", "TO RACE AGAIN", start_s, kbd_s, _blink())
