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
# online panel / lobby (web #online-panel)
var _online_btn_rect := Rect2()
var _online_rects: Dictionary = {} # control id -> Rect2 ("name","code","join","create","back","start","leave")
var _online_focus := "name"
var _was_online_open := false
var _was_in_lobby := false

const CYAN := Color("5fe3f0")
const GOLD := Color("ffd83a")
const GRAY := Color("aeb6c2")
const DIM := Color("8f98a6")
const LIGHT := Color("e9edf2")


func _ready() -> void:
	name = "Overlays"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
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
	for map_id in Route.IDS:
		_route_for(map_id)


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
	# online panel focus bookkeeping
	if main.net != null:
		if main.net.ui_open and not _was_online_open:
			_online_focus = "name"
			_was_online_open = true
		elif not main.net.ui_open:
			_was_online_open = false
		var lobby_now: bool = main.net.in_lobby
		if lobby_now and not _was_in_lobby:
			_online_focus = "start" if main.net.you == main.net.host else "leave"
		_was_in_lobby = lobby_now
	if _active:
		queue_redraw()


# ============================================================ input (always processes, even paused)

func _input(event: InputEvent) -> void:
	if main == null:
		return
	var net = main.net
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
		# title screen with the online panel / lobby open: owns the keyboard (typing name/code)
		if main.race_state == "title" and net != null and net.ui_open and not net.racing:
			_online_key(event, kc)
			return
		# online race: Esc leaves the room, M mutes; once finished, Esc and Enter go back to the room
		if net != null and net.racing:
			match kc:
				KEY_ESCAPE:
					if main.race_state == "finished" or main.race_state == "result":
						net.back_to_room()
					else:
						net.leave()
				KEY_M:
					main.audio.toggle_mute()
				KEY_ENTER, KEY_KP_ENTER:
					if main.race_state == "result":
						main.result_primary_action()
			return
		match kc:
			KEY_M:
				main.audio.toggle_mute()
			KEY_O:
				if main.race_state == "title" and net != null:
					net.open_panel(true)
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
					main.result_primary_action()
			KEY_LEFT:
				if main.race_state == "title":
					main.select_map(-1)
			KEY_RIGHT:
				if main.race_state == "title":
					main.select_map(1)


## Keyboard inside the title's online panel / lobby (web 45_net.js + 30_game.js keydown).
func _online_key(event: InputEvent, kc: int) -> void:
	var net = main.net
	if net.in_lobby:
		if kc == KEY_ESCAPE or kc == KEY_O:
			net.leave()
		elif kc == KEY_LEFT or kc == KEY_RIGHT:
			net.pick_map(Route.IDS[posmod(Route.IDS.find(main.selected_map) + (1 if kc == KEY_RIGHT else -1), Route.IDS.size())])
		elif kc == KEY_TAB or kc == KEY_UP or kc == KEY_DOWN:
			_cycle_online_focus(-1 if (event.shift_pressed or kc == KEY_UP) else 1)
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER:
			# guests wait for the host: Enter only starts the race for the host (web Enter handler)
			if net.you == net.host:
				if _online_focus == "leave":
					net.leave()
				else:
					net.send_start()
		return
	var typing: bool = _online_focus == "name" or _online_focus == "code"
	if kc == KEY_ESCAPE:
		net.leave()
		return
	if kc == KEY_TAB:
		_cycle_online_focus(-1 if event.shift_pressed else 1)
		return
	if kc == KEY_ENTER or kc == KEY_KP_ENTER:
		if typing:
			# typing Enter in the code/name inputs submits the form instead of starting a solo race
			if net.code_input.strip_edges().length() == 4:
				net.join_room()
		else:
			_activate_online()
		return
	if not typing:
		if kc == KEY_O:
			net.open_panel(false)
		elif kc == KEY_LEFT or kc == KEY_UP:
			_cycle_online_focus(-1)
		elif kc == KEY_RIGHT or kc == KEY_DOWN:
			_cycle_online_focus(1)
		return
	# text editing
	if kc == KEY_BACKSPACE:
		if _online_focus == "name":
			net.name_input = net.name_input.substr(0, maxi(0, net.name_input.length() - 1))
		else:
			net.code_input = net.code_input.substr(0, maxi(0, net.code_input.length() - 1))
		return
	var uni: int = event.unicode
	if uni >= 32 and uni <= 126:
		var ch := String.chr(uni).to_upper()
		if _online_focus == "name":
			if ((ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == " " or ch == "_" or ch == "-") and net.name_input.length() < 10:
				net.name_input += ch
		else:
			if ((ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")) and net.code_input.length() < 4:
				net.code_input += ch


func _online_order() -> Array:
	var net = main.net
	if net == null:
		return []
	if net.in_lobby:
		return ["start", "leave"] if net.you == net.host else ["leave"]
	return ["name", "code", "join", "create", "back"]


func _cycle_online_focus(dir: int) -> void:
	var order := _online_order()
	if order.is_empty():
		return
	var i := order.find(_online_focus)
	if i < 0:
		i = 0
	else:
		i = posmod(i + dir, order.size())
	_online_focus = order[i]


func _activate_online() -> void:
	var net = main.net
	if net == null:
		return
	match _online_focus:
		"join":
			net.join_room()
		"create":
			net.create_room()
		"back":
			net.open_panel(false)
		"start":
			net.send_start()
		"leave":
			net.leave()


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
		var net = main.net
		if main.paused:
			for i in _pause_rects.size():
				if _pause_rects[i].has_point(pos):
					_pause_sel = i
					_activate_pause_option()
					return
		elif main.race_state == "title":
			if net != null and net.ui_open:
				for id in ["name", "code", "join", "create", "back", "start", "leave"]:
					if _online_rects.has(id) and (_online_rects[id] as Rect2).has_point(pos):
						_online_focus = id
						if id == "name" or id == "code":
							return
						_activate_online()
						return
				for map_id in _map_rects:
					if net.in_lobby and (_map_rects[map_id] as Rect2).has_point(pos):
						net.pick_map(map_id) # the host's choice; nothing happens for the others
				return
			if _online_btn_rect.has_point(pos):
				if net != null:
					net.open_panel(true)
				return
			for map_id in _map_rects:
				if (_map_rects[map_id] as Rect2).has_point(pos):
					main.select_map_id(map_id)
					return
			if _start_rect.has_point(pos):
				main.start_race()
		elif main.race_state == "result":
			if _res_start_rect.has_point(pos):
				if net != null and net.racing:
					main.result_primary_action()
				else:
					main.restart_to_countdown()


# ============================================================ text helpers

func _tw(font: Font, text: String, size: int) -> float:
	return font.get_string_size(JRUtil.glyph(font, text), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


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
	text = JRUtil.glyph(font, text)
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
	text = JRUtil.glyph(_font_i, text)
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
	text = JRUtil.glyph(_font_i, text)
	var w := _tw(_font_i, text, size) * 1.1
	var start := x - (w * 0.5 if align == 1 else w if align == 2 else 0.0)
	draw_set_transform_matrix(_skew(float(baseline)))
	draw_string(_font_i, Vector2(start - 1.0, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.72, 0.2, 0.30))
	draw_string(_font_i, Vector2(start + 1.0, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.3, 0.5, 0.18))
	draw_string(_font_i, Vector2(start, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	return w


func _wrap(font: Font, text: String, size: int, max_w: float) -> Array:
	text = JRUtil.glyph(font, text)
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
		var ln: String = JRUtil.glyph(font, lines[i])
		var w := _tw(font, ln, size)
		draw_string(font, Vector2(cx - w * 0.5, y + float(i) * lh + float(size) * 0.85), ln, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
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
	text = JRUtil.glyph(_font_kbd, text)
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
	var net = main.net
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
	var panel_open: bool = net != null and net.ui_open and not net.racing
	var bar := _online_bar_metrics()
	var panel_w: float = minf(640.0, sec_w)
	var panel_h: float = (_online_panel_height(net, panel_w) + 2.0) if panel_open else 0.0
	# fixed stack height without the enlarged map panel (the map takes whatever the window can spare);
	# while the online panel is open the tips + enlarged map are hidden so everything fits 720p (web CSS)
	var fixed: float = ptop + float(kicker_s) * 1.2 + 0.9 * _vmin + float(h1_s) * 0.86 * 2.0 \
		+ 1.1 * _vmin + tag_h + 1.3 * _vmin
	if not panel_open:
		fixed += tip_h + 1.4 * _vmin
	fixed += map_item_h + 1.2 * _vmin
	if not panel_open:
		fixed += 1.4 * _vmin
	fixed += start_h + (1.1 * _vmin + best_h if best_h > 0.0 else 0.0)
	fixed += 1.5 * _vmin + float(bar["h"])
	if panel_open:
		fixed += 1.5 * _vmin + panel_h
	fixed += pbot
	var preview_h: float = 0.0 if panel_open else clampf(_vp.y * 0.94 - fixed, 110.0, 430.0)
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
	if not panel_open:
		y += _wrap_center(_font, cx, y, tip_text, tip_s, GRAY, minf(sec_w, 70.0 * tip_s)) + 0.15 * float(tip_s)
		y += 1.4 * _vmin - 0.15 * float(tip_s)
	# map picker buttons (selection only; nothing loads until the race starts)
	var grid_w: float = minf(760.0, sec_w)
	var gx := cx - grid_w * 0.5
	var mb_gap := 1.2 * _vmin
	var item_w := (grid_w - mb_gap * float(Route.IDS.size() - 1)) / float(Route.IDS.size())
	_map_rects.clear()
	for i in Route.IDS.size():
		var map_id: String = Route.IDS[i]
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
	if not panel_open:
		# enlarged map panel (the map takes whatever the window can spare, updated instantly with the picker)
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
	# online bar: ◉ ONLINE RACE WITH FRIENDS [O]
	y += 1.5 * _vmin
	_draw_online_bar(cx, y, bar)
	y += float(bar["h"])
	if panel_open:
		y += 1.5 * _vmin
		_draw_online_panel(cx - panel_w * 0.5, y, panel_w)


# ============================================================ online bar / panel / lobby (web #btn-online, #online-panel)

func _online_bar_metrics() -> Dictionary:
	var fs := int(round(clampf(1.65 * _vmin, 12.0, 18.0)))
	var kbd_s := int(round(float(fs) * 0.82))
	var label := "ONLINE RACE WITH FRIENDS"
	var tw := _spaced_w(_font, label, fs, 0.12)
	var icon_w := float(fs) * 1.05
	var kbd_w := _tw(_font_kbd, "O", kbd_s) * 1.04 + float(kbd_s)
	var pad_x := 1.8 * _vmin
	var pad_y := 0.6 * _vmin
	var gap := 0.5 * float(kbd_s)
	var w := pad_x * 2.0 + icon_w + tw + 0.5 * float(fs) + gap + kbd_w
	var h := float(fs) * 1.2 + pad_y * 2.0 + 2.0
	return {"w": w, "h": h, "fs": fs, "kbd": kbd_s, "label": label, "kbd_w": kbd_w, "pad_x": pad_x, "icon_w": icon_w, "gap": gap}


func _draw_online_bar(cx: float, y: float, bar: Dictionary) -> void:
	var w: float = bar["w"]
	var h: float = bar["h"]
	var fs: int = bar["fs"]
	var rect := Rect2(cx - w * 0.5, y, w, h)
	_online_btn_rect = rect
	var hover: bool = rect.has_point(get_local_mouse_position())
	_online_button(rect, false, hover, 0.07)
	var cy := y + h * 0.5
	var x := rect.position.x + float(bar["pad_x"])
	# ◉ icon
	var r := float(fs) * 0.40
	draw_arc(Vector2(x + r, cy), r, 0.0, TAU, 20, Color(1, 1, 1), maxf(1.3, float(fs) * 0.12), true)
	draw_circle(Vector2(x + r, cy), r * 0.42, Color(1, 1, 1))
	x += float(bar["icon_w"])
	var base := cy + (_font_i.get_ascent(fs) - _font_i.get_descent(fs)) * 0.5
	_spaced(_font, x, base, String(bar["label"]), fs, Color(1, 1, 1), 0.12, 0)
	x += _spaced_w(_font, String(bar["label"]), fs, 0.12) + 0.5 * float(fs) + float(bar["gap"])
	_kbd(x, cy, "O", int(bar["kbd"]), true)


func _online_button(rect: Rect2, focused: bool, hovered: bool, bg_alpha := 0.07) -> void:
	var sb := StyleBoxFlat.new()
	var hot := focused or hovered
	sb.bg_color = Color(1.0, 0.847, 0.227, 0.20) if hot else Color(1, 1, 1, bg_alpha)
	sb.border_color = GOLD if hot else Color(1, 1, 1, 0.25)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(0.5 * _vmin)))
	draw_style_box(sb, rect)


func _obtn_w(text: String, fs: int) -> float:
	return _spaced_w(_font, text, fs, 0.12) + 2.0 * 1.8 * _vmin + 2.0


func _obtn_h(fs: int) -> float:
	return float(fs) * 1.2 + 1.2 * _vmin + 2.0


func _draw_obtn(rect: Rect2, text: String, fs: int, focused: bool, with_arrow := false) -> void:
	var hover: bool = rect.has_point(get_local_mouse_position())
	_online_button(rect, focused, hover)
	var cy := rect.position.y + rect.size.y * 0.5
	var base := cy + (_font.get_ascent(fs) - _font.get_descent(fs)) * 0.5
	var tw := _spaced_w(_font, text, fs, 0.12)
	var extra := (0.55 * float(fs)) if with_arrow else 0.0
	var tx := rect.position.x + (rect.size.x - tw - extra) * 0.5
	_spaced(_font, tx, base, text, fs, Color(1, 1, 1), 0.12, 0)
	if with_arrow:
		var ax := tx + tw + 0.3 * float(fs)
		var a := float(fs) * 0.42
		draw_colored_polygon(PackedVector2Array([Vector2(ax, cy - a), Vector2(ax + a * 1.1, cy), Vector2(ax, cy + a)]), Color(1, 1, 1))


func _draw_online_input(rect: Rect2, text: String, placeholder: String, fs: int, focused: bool, caret_on: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.45)
	sb.border_color = GOLD if focused else Color(1, 1, 1, 0.25)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(0.4 * _vmin)))
	draw_style_box(sb, rect)
	var cy := rect.position.y + rect.size.y * 0.5
	var base := cy + (_font.get_ascent(fs) - _font.get_descent(fs)) * 0.5
	var shown := text if text != "" else placeholder
	var col := GOLD if text != "" else Color(1, 1, 1, 0.35)
	var tw := _spaced_w(_font, shown, fs, 0.12)
	var tx := rect.position.x + (rect.size.x - tw) * 0.5
	_spaced(_font, tx, base, shown, fs, col, 0.12, 0)
	if focused and caret_on:
		var cx := tx + tw + 0.12 * float(fs)
		var hh := float(fs) * 0.55
		draw_line(Vector2(cx, cy - hh), Vector2(cx, cy + hh), GOLD, maxf(1.0, float(fs) * 0.09))


## Wrap text with **gold** spans into centered lines of {ch, gold} (web net-status / lobby hint markup).
func _rich_lines(text: String, font: Font, size: int, max_w: float) -> Array:
	text = JRUtil.glyph(font, text)
	var lines: Array = []
	var cur: Array = []
	var cur_w := 0.0
	var gold := false
	var words := text.split(" ")
	for wi in words.size():
		if wi > 0:
			var spw := _tw(font, " ", size)
			if cur_w + spw > max_w and not cur.is_empty():
				lines.append(cur)
				cur = []
				cur_w = 0.0
			else:
				cur.append({"ch": " ", "gold": gold})
				cur_w += spw
		var parts := String(words[wi]).split("**")
		for pi in parts.size():
			if pi > 0:
				gold = not gold
			var part: String = parts[pi]
			if part == "":
				continue
			var part_w := 0.0
			for ci in part.length():
				part_w += _tw(font, part[ci], size)
			if cur_w + part_w > max_w and not cur.is_empty():
				lines.append(cur)
				cur = []
				cur_w = 0.0
				part_w = 0.0
				for ci in part.length():
					part_w += _tw(font, part[ci], size)
			for ci in part.length():
				cur.append({"ch": part[ci], "gold": gold})
			cur_w += part_w
	if not cur.is_empty():
		lines.append(cur)
	return lines


func _rich_h(lines: Array, size: int, lh: float) -> float:
	return float(lines.size()) * lh


func _draw_rich_center(cx: float, y: float, lines: Array, font: Font, size: int, color: Color, gold: Color, lh: float) -> void:
	for li in lines.size():
		var line: Array = lines[li]
		var w := 0.0
		for c in line:
			w += _tw(font, c.ch, size)
		var x := cx - w * 0.5
		var base := y + float(li) * lh + float(size) * 0.92
		for c in line:
			draw_string(font, Vector2(x, base), c.ch, HORIZONTAL_ALIGNMENT_LEFT, -1, size, gold if c.gold else color)
			x += _tw(font, c.ch, size)


func _online_status_text(net) -> String:
	if net.in_lobby:
		if net.loading:
			return "Loading **%s**…" % main.map_display_name(net.map)
		if net.starting:
			return "Starting as soon as everyone has loaded the map…"
		if net.you == net.host:
			for p in net.players:
				if String(p.get("id", "")) != net.you and p.get("racing", false):
					return "**%s** is still in the last race — wait, or press **ENTER** to start a new one for everyone" % p.get("name", "")
			return "Press **ENTER** (or Start Race) when everyone has joined, **LEFT / RIGHT** (or click) to change the map — code **%s** · max 8 players" % net.code
		return "Waiting for the host to start the race…"
	return net.status


## Shared geometry for the online panel (form or lobby): returns a layout dict with rects relative to
## the inner content origin so measuring and drawing can never disagree.
func _online_layout(net, panel_w: float) -> Dictionary:
	var pad_x := 1.8 * _vmin
	var inner_w := panel_w - pad_x * 2.0
	var btn_s := int(round(clampf(1.65 * _vmin, 12.0, 18.0)))
	var lbl_s := int(round(clampf(1.3 * _vmin, 10.0, 14.0)))
	var st_s := int(round(clampf(1.3 * _vmin, 10.0, 15.0)))
	var bh := _obtn_h(btn_s)
	var row_gap := 1.5 * _vmin
	var out := {"lobby": net.in_lobby, "inner_w": inner_w, "btn_s": btn_s, "lbl_s": lbl_s, "st_s": st_s, "bh": bh, "rects": {}, "h": 0.0}
	if net.in_lobby:
		# ROOM [CODE] heading
		var lc_s := int(round(clampf(2.2 * _vmin, 15.0, 26.0)))
		var code_s := int(round(float(lc_s) * 1.35))
		var lc_h := float(code_s) * 1.15
		out["lc_s"] = lc_s
		out["code_s"] = code_s
		out["lc_h"] = lc_h
		# player pills wrapped into lines
		var fs_p := int(round(clampf(1.5 * _vmin, 11.0, 17.0)))
		out["fs_p"] = fs_p
		var pill_h := float(fs_p) * 1.2 + 0.7 * _vmin
		var gap_p := 0.6 * _vmin
		var pills: Array = []
		var line: Array = []
		var lw := 0.0
		for i in net.players.size():
			var p: Dictionary = net.players[i]
			var label := String(p.get("name", "PLAYER"))
			if String(p.get("id", "")) == net.host:
				label += " *"
			if String(p.get("id", "")) == net.you:
				label += " (YOU)"
			elif p.get("racing", false):
				label += " · IN RACE"
			elif not p.get("ready", true):
				label += " · LOADING MAP"
			elif net.rtc.enabled:
				label += " · " + net.link_text(String(p.get("id", "")))
			var dot := 0.85 * float(fs_p)
			var pw := 1.1 * _vmin * 2.0 + dot + 0.5 * _vmin + _tw(_font, label, fs_p) + 2.0
			if not line.is_empty() and lw + gap_p + pw > inner_w:
				pills.append(line)
				line = []
				lw = 0.0
			lw += (gap_p if not line.is_empty() else 0.0) + pw
			line.append({"i": i, "p": p, "label": label, "w": pw, "dot": dot})
		if not line.is_empty():
			pills.append(line)
		out["pills"] = pills
		out["pill_h"] = pill_h
		out["pill_gap"] = gap_p
		var pills_h := float(pills.size()) * pill_h + float(maxi(0, pills.size() - 1)) * gap_p
		out["pills_h"] = pills_h
		# hint lines
		var hint_lines := _rich_lines(_online_status_text(net), _font, st_s, inner_w)
		out["hint_lines"] = hint_lines
		var st_lh := float(st_s) * 1.4
		var hint_h := float(hint_lines.size()) * st_lh
		out["st_lh"] = st_lh
		# buttons row
		var is_host: bool = net.you == net.host
		var start_txt := "START RACE"
		var leave_txt := "LEAVE ROOM"
		var w_start := (_obtn_w(start_txt, btn_s) + 0.55 * float(btn_s)) if is_host else 0.0
		var w_leave := _obtn_w(leave_txt, btn_s)
		var gap_b := 0.9 * _vmin
		var row_w := w_start + (gap_b if is_host else 0.0) + w_leave
		var bx := (inner_w - row_w) * 0.5
		var y := 0.0
		var top := 0.0
		y = top + lc_h + 0.8 * _vmin
		out["pills_y"] = y
		y += pills_h + 0.6 * _vmin + 0.9 * _vmin
		out["hint_y"] = y
		y += hint_h
		y += 0.75 * _vmin
		out["btn_y"] = y
		var rects: Dictionary = out["rects"]
		rects["start"] = Rect2(bx, y, w_start, bh)
		rects["leave"] = Rect2(bx + w_start + (gap_b if is_host else 0.0), y, w_leave, bh)
		y += bh + 0.75 * _vmin
		out["h"] = y
		return out
	# ---- form
	var inp_s := int(round(clampf(1.85 * _vmin, 13.0, 20.0)))
	out["inp_s"] = inp_s
	var ih := float(inp_s) * 2.1 + 2.0
	out["ih"] = ih
	var gap := 0.9 * _vmin
	var name_lbl := "NAME"
	var code_lbl := "ROOM CODE"
	var join_txt := "JOIN ROOM"
	var create_txt := "CREATE ROOM"
	var back_txt := "BACK"
	var l_name := _spaced_w(_font, name_lbl, lbl_s, 0.18)
	var l_code := _spaced_w(_font, code_lbl, lbl_s, 0.18)
	var name_w := float(inp_s) * 10.0 + 1.2 * float(inp_s) + 2.0
	var code_w := float(inp_s) * 5.0 + 1.2 * float(inp_s) + 2.0
	var bw_join := _obtn_w(join_txt, btn_s)
	var bw_create := _obtn_w(create_txt, btn_s)
	var bw_back := _obtn_w(back_txt, btn_s)
	out["texts"] = {"name_lbl": name_lbl, "code_lbl": code_lbl, "join": join_txt, "create": create_txt, "back": back_txt, "name_w": name_w, "code_w": code_w}
	var r1_w := l_name + gap + name_w
	var r2_w := l_code + gap + code_w + gap + bw_join
	var r3_w := bw_create + gap + bw_back
	var r1_h := maxf(float(lbl_s) * 1.2, ih)
	var r2_h := maxf(maxf(float(lbl_s) * 1.2, ih), bh)
	var r3_h := bh
	var y := 0.75 * _vmin
	var rects: Dictionary = out["rects"]
	var r1_x := (inner_w - r1_w) * 0.5
	rects["name_lbl"] = Vector2(r1_x, y + r1_h * 0.5)
	rects["name"] = Rect2(r1_x + l_name + gap, y + (r1_h - ih) * 0.5, name_w, ih)
	y += r1_h + row_gap
	var r2_x := (inner_w - r2_w) * 0.5
	rects["code_lbl"] = Vector2(r2_x, y + r2_h * 0.5)
	rects["code"] = Rect2(r2_x + l_code + gap, y + (r2_h - ih) * 0.5, code_w, ih)
	rects["join"] = Rect2(r2_x + l_code + gap + code_w + gap, y + (r2_h - bh) * 0.5, bw_join, bh)
	y += r2_h + row_gap
	var r3_x := (inner_w - r3_w) * 0.5
	rects["create"] = Rect2(r3_x, y, bw_create, bh)
	rects["back"] = Rect2(r3_x + bw_create + gap, y, bw_back, bh)
	y += r3_h
	y += 0.9 * _vmin
	var status_lines := _rich_lines(net.status, _font, st_s, inner_w)
	out["status_lines"] = status_lines
	var st_lh := float(st_s) * 1.4
	out["st_lh"] = st_lh
	out["status_y"] = y
	y += float(status_lines.size()) * st_lh
	out["h"] = y
	return out


func _online_panel_height(net, panel_w: float) -> float:
	if net == null:
		return 0.0
	var lay := _online_layout(net, panel_w)
	return 1.5 * _vmin + float(lay["h"]) + 1.2 * _vmin


func _draw_online_panel(x: float, y: float, panel_w: float) -> void:
	var net = main.net
	if net == null:
		return
	_online_rects.clear()
	var lay := _online_layout(net, panel_w)
	var total_h := _online_panel_height(net, panel_w) + 2.0
	# #online-panel: rgba(6,8,18,.6), 1px rgba(255,255,255,.14), radius 1vmin
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(6.0 / 255.0, 8.0 / 255.0, 18.0 / 255.0, 0.60)
	sb.border_color = Color(1, 1, 1, 0.14)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(1.0 * _vmin)))
	draw_style_box(sb, Rect2(x, y, panel_w, total_h))
	var ox := x + 1.8 * _vmin
	var oy := y + 1.5 * _vmin
	var inner_w: float = lay["inner_w"]
	var cx := ox + inner_w * 0.5
	var rects: Dictionary = lay["rects"]
	var btn_s: int = lay["btn_s"]
	var caret_on: bool = int(_t * 2.0) % 2 == 0
	if lay["lobby"]:
		# ROOM [CODE]
		var lc_s: int = lay["lc_s"]
		var code_s: int = lay["code_s"]
		var lc_h: float = lay["lc_h"]
		var room_w := _spaced_w(_font, "ROOM", lc_s, 0.14)
		var code_txt := _spaced_w(_font, net.code, code_s, 0.28)
		var tot := room_w + 0.3 * float(code_s) + code_txt
		var base := oy + lc_h * 0.62
		_spaced(_font, cx - tot * 0.5, base, "ROOM", lc_s, Color(1, 1, 1), 0.14, 0)
		_spaced(_font, cx - tot * 0.5 + room_w + 0.3 * float(code_s), base, net.code, code_s, GOLD, 0.28, 0)
		# player pills
		var fs_p: int = lay["fs_p"]
		var pill_h: float = lay["pill_h"]
		var gap_p: float = lay["pill_gap"]
		var pills: Array = lay["pills"]
		var py: float = oy + float(lay["pills_y"])
		for line in pills:
			var lw := 0.0
			for it in line:
				lw += float(it["w"]) + (gap_p if it != line[0] else 0.0)
			var px := cx - lw * 0.5
			for it in line:
				var i: int = it["i"]
				var p: Dictionary = it["p"]
				var pw: float = it["w"]
				var pr := Rect2(px, py, pw, pill_h)
				var me: bool = String(p.get("id", "")) == net.you
				var psb := StyleBoxFlat.new()
				psb.bg_color = Color(1.0, 0.847, 0.227, 0.18) if me else Color(1, 1, 1, 0.07)
				psb.set_corner_radius_all(int(round(pill_h * 0.5)))
				draw_style_box(psb, pr)
				var dot: float = it["dot"]
				var rcy := py + pill_h * 0.5
				draw_circle(Vector2(px + 1.1 * _vmin + dot * 0.5, rcy), dot * 0.5, net.net_color(int(p.get("slot", i))))
				var tbase := rcy + (_font.get_ascent(fs_p) - _font.get_descent(fs_p)) * 0.5
				draw_string(_font, Vector2(px + 1.1 * _vmin + dot + 0.5 * _vmin, tbase), JRUtil.glyph(_font, String(it["label"])), HORIZONTAL_ALIGNMENT_LEFT, -1, fs_p, Color(1, 1, 1))
				px += pw + gap_p
			py += pill_h + gap_p
		# hint
		var st_s: int = lay["st_s"]
		var st_lh: float = lay["st_lh"]
		_draw_rich_center(cx, oy + float(lay["hint_y"]), lay["hint_lines"], _font, st_s, GRAY, GOLD, st_lh)
		# buttons
		var by: float = oy + float(lay["btn_y"])
		var is_host: bool = net.you == net.host
		if is_host:
			var sr: Rect2 = rects["start"]
			sr.position = Vector2(ox + sr.position.x, by)
			_online_rects["start"] = sr
			_draw_obtn(sr, "START RACE", btn_s, _online_focus == "start", true)
		var lr: Rect2 = rects["leave"]
		lr.position = Vector2(ox + lr.position.x, by)
		_online_rects["leave"] = lr
		_draw_obtn(lr, "LEAVE ROOM", btn_s, _online_focus == "leave")
	else:
		var inp_s: int = lay["inp_s"]
		var lbl_s: int = lay["lbl_s"]
		var texts: Dictionary = lay["texts"]
		var R := func(id: String) -> Rect2:
			var r: Rect2 = rects[id]
			return Rect2(ox + r.position.x, oy + r.position.y, r.size.x, r.size.y)
		var name_r: Rect2 = R.call("name")
		var code_r: Rect2 = R.call("code")
		var join_r: Rect2 = R.call("join")
		var create_r: Rect2 = R.call("create")
		var back_r: Rect2 = R.call("back")
		_online_rects["name"] = name_r
		_online_rects["code"] = code_r
		_online_rects["join"] = join_r
		_online_rects["create"] = create_r
		_online_rects["back"] = back_r
		var nl: Vector2 = rects["name_lbl"]
		_spaced(_font, ox + nl.x, oy + nl.y + float(lbl_s) * 0.35, String(texts["name_lbl"]), lbl_s, GRAY, 0.18, 0)
		_draw_online_input(name_r, net.name_input, "PLAYER", inp_s, _online_focus == "name", caret_on)
		var cl: Vector2 = rects["code_lbl"]
		_spaced(_font, ox + cl.x, oy + cl.y + float(lbl_s) * 0.35, String(texts["code_lbl"]), lbl_s, GRAY, 0.18, 0)
		_draw_online_input(code_r, net.code_input, "ABCD", inp_s, _online_focus == "code", caret_on)
		_draw_obtn(join_r, String(texts["join"]), btn_s, _online_focus == "join")
		_draw_obtn(create_r, String(texts["create"]), btn_s, _online_focus == "create")
		_draw_obtn(back_r, String(texts["back"]), btn_s, _online_focus == "back")
		var st_s: int = lay["st_s"]
		var st_lh: float = lay["st_lh"]
		_draw_rich_center(cx, oy + float(lay["status_y"]), lay["status_lines"], _font, st_s, GRAY, GOLD, st_lh)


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
	var net = main.net
	var online: bool = net != null and net.racing
	var n_total: int = main.total_racers()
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
	if online:
		# live standings: other humans may still be finishing (web renderOnlineResultTable)
		for st in net.sorted_standings():
			rows.append({"name": st.name, "color": net.net_color(int(st.slot)), "time": float(st.fin), "me": bool(st.me)})
	else:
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
	var rank_n: int = main.finish_rank
	var ord := _ordinal(rank_n)
	var num_txt := str(rank_n)
	var suf_txt := ord.substr(str(rank_n).length())
	var total_txt := "/%d" % n_total
	var times: Array = [["TIME", main.fmt_time(main.finish_time)], ["SCORE", _fmt_int(main.score)]]
	if not online:
		times.insert(1, ["BEST", main.fmt_time(main.best_time) + (" ★" if main.new_best else "")])
	# position and times side by side, centred, and smaller when they would not fit the card
	var fit := 1.0
	var widths := []
	var nsize := big_s
	var group_w := 0.0
	var total_w := 0.0
	for attempt in 2:
		nsize = int(float(big_s) * fit)
		val_s = int(float(val_s) * fit)
		group_w = maxf((_tw(_font_i, num_txt, nsize) + _tw(_font_i, suf_txt, int(float(nsize) * 0.46))) * 1.1 + 0.04 * float(nsize) + _tw(_font, total_txt, int(float(nsize) * 0.42)),
			_spaced_w(_font, "FINISH POSITION", small_s, 0.24))
		total_w = group_w
		widths = times.map(func(tt): return maxf(_spaced_w(_font, tt[0], small_s, 0.24), _tw(_font, tt[1], val_s) * 1.04))
		for w in widths:
			total_w += 2.8 * vmin + w
		if total_w <= inner_w:
			break
		fit = inner_w / total_w * 0.97
	var gx := cx - total_w * 0.5
	var nw := _tw(_font_i, num_txt, nsize) * 1.1
	var sw := _tw(_font_i, suf_txt, int(float(nsize) * 0.46)) * 1.1
	var base_b := y + float(small_s) * 1.3 + float(nsize) * 0.76
	_spaced(_font, gx, y + float(small_s) * 0.9, "FINISH POSITION", small_s, GRAY, 0.24, 0)
	_italic(gx, base_b, num_txt, nsize, GOLD)
	_italic(gx + nw + 0.02 * float(nsize), base_b - float(nsize) * 0.30, suf_txt, int(float(nsize) * 0.46), GOLD)
	draw_string(_font, Vector2(gx + nw + sw + 0.04 * float(nsize), base_b), total_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, int(float(nsize) * 0.42), GRAY)
	var tx := gx + group_w
	for i in times.size():
		tx += 2.8 * vmin
		var base_s := base_b - float(val_s) - 0.35 * vmin
		_spaced(_font, tx, base_s, times[i][0], small_s, GRAY, 0.24, 0)
		draw_string(_font, Vector2(tx, base_s + 0.4 * vmin + float(val_s) * 0.95), JRUtil.glyph(_font, times[i][1]), HORIZONTAL_ALIGNMENT_LEFT, -1, val_s, Color(1, 1, 1))
		tx += widths[i]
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
		draw_string(_font, Vector2(t_x0 + table_w - 0.9 * vmin - tm_w, base), JRUtil.glyph(_font, tm_txt), HORIZONTAL_ALIGNMENT_LEFT, -1, row_s, Color("cfd6de"))
		draw_line(Vector2(t_x0 + 0.9 * vmin, ry + trow_h), Vector2(t_x0 + table_w - 0.9 * vmin, ry + trow_h), Color(1, 1, 1, 0.07), 1.0)
	y += table_h + 2.4 * vmin
	if online:
		_res_start_rect = _draw_prompt(cx, y, start_h, "ENTER", "BACK TO ROOM", start_s, kbd_s, _blink())
	else:
		_res_start_rect = _draw_prompt(cx, y, start_h, "ENTER", "TO RACE AGAIN", start_s, kbd_s, _blink())
