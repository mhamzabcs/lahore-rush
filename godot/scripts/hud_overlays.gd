extends Control
## Title, online room, pause and result screens. Title, room and result share one row of map cards
## (_draw_map_cards): picking a card only selects it (no loading / no lag); the map loads when the
## race starts.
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
var _font_r: SystemFont # rounded, for the full-screen menus
var _previews: Dictionary = {} # map id -> its route drawn once in metres, see _bake_preview
var _map_rects: Dictionary = {}
var _start_rect := Rect2()
var _back_rect := Rect2()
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
const NAVY := Color("0c1a33")
const BLUE := Color("1597e5")
const GREEN := Color("3fae3a")
# card paper and route edge per map; a map without an entry gets the first one
const CARD_LOOK := {
	"rahbar": [Color("1f63a6"), Color("f0568c")],
	"city": [Color("b98a52"), Color("5a3416")],
	"plains": [Color("4d9a4a"), Color("f2a93b")],
}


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
	_font_r = SystemFont.new()
	_font_r.font_names = PackedStringArray(["Arial Rounded MT Bold", "Avenir Next", "Trebuchet MS", "Arial"])
	_font_r.font_weight = 800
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
	for map_id in Route.IDS:
		_bake_preview(map_id)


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
				if main.race_state == "result":
					main.back_to_title()
				elif main.can_pause():
					main.toggle_pause()
			KEY_P:
				if main.can_pause():
					main.toggle_pause()
			KEY_R:
				if main.race_state == "result":
					main.result_primary_action()
				elif main.race_state != "title":
					main.restart_to_countdown()
			KEY_ENTER, KEY_KP_ENTER:
				if main.race_state == "title":
					main.start_race()
				elif main.race_state == "result":
					main.result_primary_action()
			KEY_LEFT:
				if main.race_state == "title" or main.race_state == "result":
					main.select_map(-1)
			KEY_RIGHT:
				if main.race_state == "title" or main.race_state == "result":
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
					if (_map_rects[map_id] as Rect2).has_point(pos):
						if net.in_lobby:
							net.pick_map(map_id) # the host's choice; nothing happens for the others
						else:
							main.select_map_id(map_id)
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
			if _start_rect.has_point(pos):
				main.result_primary_action()
			elif _back_rect.has_point(pos):
				if net != null and net.racing:
					net.back_to_room()
				else:
					main.back_to_title()
			else:
				for map_id in _map_rects:
					if (_map_rects[map_id] as Rect2).has_point(pos):
						main.select_map_id(map_id)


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


# ============================================================ draw dispatch

func _draw() -> void:
	if main == null or not _active:
		return
	_vp = get_viewport_rect().size
	_vmin = minf(_vp.x, _vp.y) / 100.0
	_map_rects.clear()
	if main.race_state == "title":
		_draw_title()
	elif main.paused:
		_draw_backdrop()
		_draw_pause()
	elif main.race_state == "result":
		_draw_result()


# ============================================================ full-screen menu pieces

func _box(rect: Rect2, bg: Color, radius: float, border := Color.TRANSPARENT, bw := 0.0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(int(round(bw)))
	sb.set_corner_radius_all(int(round(radius)))
	draw_style_box(sb, rect)


## Rounded text with a dark edge, centred on cy; align as in _spaced. Returns its width.
func _label(x: float, cy: float, text: String, size: int, color := Color.WHITE, align := 0, edge := true) -> float:
	text = JRUtil.glyph(_font_r, text)
	var w := _tw(_font_r, text, size)
	var at := Vector2(x - w * 0.5 * float(align), cy + (_font_r.get_ascent(size) - _font_r.get_descent(size)) * 0.5)
	if edge:
		draw_string_outline(_font_r, at + Vector2(0.0, float(size) * 0.05), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, maxi(2, int(float(size) * 0.28)), Color(0.02, 0.05, 0.12, 0.9))
	draw_string(_font_r, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	return w


func _fs(vmins: float) -> int:
	return maxi(9, int(round(vmins * _vmin)))


func _fit_label(text: String, size: int, max_w: float) -> int:
	return _fit_size(_font_r, JRUtil.glyph(_font_r, text), size, max_w, 0.0)


## Blue sheet over the whole screen with a title bar; returns the bar's height.
func _draw_menu_page(title: String, back: bool) -> float:
	var top := Color("24528a", 0.95)
	var bottom := Color("10264a", 0.97)
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(_vp.x, 0.0), _vp, Vector2(0.0, _vp.y)]), PackedColorArray([top, top, bottom, bottom]))
	var h := 9.6 * _vmin
	draw_rect(Rect2(0.0, 0.0, _vp.x, h), NAVY)
	draw_rect(Rect2(0.0, h, _vp.x, 0.5 * _vmin), Color(0, 0, 0, 0.22))
	_label(_vp.x * 0.5, h * 0.5, title, _fs(4.4), Color.WHITE, 1)
	_back_rect = Rect2()
	if back:
		_back_rect = Rect2(0.0, 0.0, 15.0 * _vmin, h)
		var hot := _back_rect.has_point(get_local_mouse_position())
		var r := Rect2(-3.0 * _vmin, 1.2 * _vmin, 16.0 * _vmin, h - 2.4 * _vmin)
		_box(Rect2(r.position + Vector2(0.0, 0.5 * _vmin), r.size), Color("6d7684"), 3.0 * _vmin)
		_box(r, Color.WHITE if hot else Color("c9d0da"), 3.0 * _vmin)
		var c := Vector2(6.6 * _vmin, h * 0.5)
		var a := 1.7 * _vmin
		draw_polyline(PackedVector2Array([c + Vector2(a * 0.6, -a), c - Vector2(a * 0.6, 0.0), c + Vector2(a * 0.6, a)]), NAVY, 0.9 * _vmin, true)
	else:
		_label(3.0 * _vmin, h * 0.5, "LAHORE RUSH", _fs(2.5), GOLD)
	return h


## Section heading with a dark count pill, centred on cy.
func _draw_section(x: float, cy: float, text: String, count: String) -> void:
	var size := _fs(2.7)
	var cx := x + _label(x, cy, text, size) + 1.8 * _vmin
	var w := _tw(_font_r, count, size) + 3.6 * _vmin
	_box(Rect2(cx, cy - 1.9 * _vmin, w, 3.8 * _vmin), NAVY, 1.9 * _vmin)
	_label(cx + w * 0.5, cy, count, _fs(2.2), Color.WHITE, 1, false)


func _big_button_w(text: String, key: String) -> float:
	return _tw(_font_r, text, _fs(3.0)) + _tw(_font_kbd, key, _fs(1.7)) * 1.04 + float(_fs(1.7)) + 7.4 * _vmin


## Chunky button with its key next to the label.
func _draw_big_button(rect: Rect2, text: String, key: String, color: Color) -> void:
	var hot := rect.has_point(get_local_mouse_position())
	var rad := 1.6 * _vmin
	_box(Rect2(rect.position + Vector2(0.0, 0.8 * _vmin), rect.size), color.darkened(0.45), rad)
	_box(rect, color.lightened(0.15) if hot else color, rad, Color(1, 1, 1, 0.3), maxf(1.0, 0.25 * _vmin))
	var cy := rect.get_center().y
	var x := rect.position.x + 3.0 * _vmin
	x += _label(x, cy, text, _fs(3.0)) + 1.4 * _vmin
	_kbd(x, cy, key, _fs(1.7), true)


## Big buttons side by side, centred; each is [text, key, color]. Returns their rects.
func _draw_big_buttons(y: float, h: float, buttons: Array) -> Array:
	var gap := 2.4 * _vmin
	var total := gap * float(buttons.size() - 1)
	for b in buttons:
		total += _big_button_w(b[0], b[1])
	var x := (_vp.x - total) * 0.5
	var rects := []
	for b in buttons:
		var r := Rect2(x, y, _big_button_w(b[0], b[1]), h)
		_draw_big_button(r, b[0], b[1], b[2])
		rects.append(r)
		x += r.size.x + gap
	return rects


# ============================================================ map cards

## The route, its side streets and checkpoints in metres around the middle of the map. Tall routes
## are turned a quarter so they fill a landscape card.
func _bake_preview(map_id: String) -> void:
	var rt := Route.load_map(map_id)
	if rt == null:
		return
	var pts := PackedVector2Array()
	var step := maxi(1, int(rt.N / 160.0))
	for i in range(0, rt.N, step):
		pts.append(Vector2(rt.X[i], rt.Z[i]))
	pts.append(Vector2(rt.X[rt.N - 1], rt.Z[rt.N - 1]))
	var arms := PackedVector2Array()
	for a in rt.arms:
		var fr := rt.frame_at(float(a[0]), 0.0)
		var ang: float = fr.a + float(a[2]) * PI / 180.0
		var at := Vector2(fr.x, fr.z)
		arms.append(at)
		arms.append(at + Vector2(sin(ang), cos(ang)) * rt.L * (0.05 if float(a[3]) > 10.0 else 0.03))
	var cps := PackedVector2Array()
	for ci in rt.checkpoints.size() - 1:
		var i := clampi(int(round(rt.checkpoints[ci])), 0, rt.N - 1)
		cps.append(Vector2(rt.X[i], rt.Z[i]))
	var b := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		b = b.expand(p)
	var turn := Transform2D(-PI * 0.5 if b.size.y > b.size.x * 1.15 else 0.0, Vector2.ZERO)
	var xf := turn * Transform2D(0.0, -b.get_center())
	_previews[map_id] = {"name": rt.name, "info": rt.info.replace("·", "|"), "size": (turn * b).size, "pts": xf * pts, "arms": xf * arms, "cps": xf * cps}


## One row of every map, filling `area`. `clickable` is off for guests in a room: the host picks.
func _draw_map_cards(area: Rect2, clickable: bool) -> void:
	var n := Route.IDS.size()
	var gap := 2.4 * _vmin
	var pill_h := 4.2 * _vmin
	var w := (area.size.x - gap * float(n - 1)) / float(n)
	var h := area.size.y - pill_h * 0.5 # the name hangs over the lower edge
	# ponytail: one row that always fits; make it scroll when there are more than about five maps
	for i in n:
		var map_id: String = Route.IDS[i]
		if not _previews.has(map_id):
			continue
		var pv: Dictionary = _previews[map_id]
		var look: Array = CARD_LOOK.get(map_id, CARD_LOOK["rahbar"])
		var sel: bool = map_id == main.selected_map
		var card := Rect2(area.position.x + float(i) * (w + gap), area.position.y, w, h)
		var hit := Rect2(card.position, Vector2(w, area.size.y))
		if clickable:
			_map_rects[map_id] = hit
		var hot := clickable and hit.has_point(get_local_mouse_position())
		var dim := 1.0 if sel or clickable else 0.55
		var bw := maxf(2.0, (0.75 if sel else 0.45) * _vmin)
		var paper: Color = look[0]
		_box(Rect2(card.position + Vector2(0.0, 0.9 * _vmin), card.size), Color(0, 0, 0, 0.3), 1.2 * _vmin)
		_box(card, paper.lightened(0.1) if hot else paper, 1.2 * _vmin)
		# drawing-paper grid
		var grid := PackedVector2Array()
		var cell := 3.2 * _vmin
		var gx := card.position.x + cell
		while gx < card.end.x - bw:
			grid.append(Vector2(gx, card.position.y))
			grid.append(Vector2(gx, card.end.y))
			gx += cell
		var gy := card.position.y + cell
		while gy < card.end.y - bw:
			grid.append(Vector2(card.position.x, gy))
			grid.append(Vector2(card.end.x, gy))
			gy += cell
		draw_multiline(grid, Color(1, 1, 1, 0.11), 1.0)
		# route: coloured edge, cream road, checkpoints, start and finish
		var space := card.grow_individual(-w * 0.1, -h * 0.14, -w * 0.1, -h * 0.14 - pill_h * 0.4)
		var size: Vector2 = pv.size
		var k := minf(space.size.x / maxf(size.x, 1.0), space.size.y / maxf(size.y, 1.0))
		var xf := Transform2D(0.0, Vector2(k, k), 0.0, space.get_center())
		var road := clampf(h * 0.04, 2.5, 1.2 * _vmin)
		var arms: PackedVector2Array = xf * (pv.arms as PackedVector2Array)
		if not arms.is_empty():
			draw_multiline(arms, Color(1, 1, 1, 0.28), maxf(1.0, road * 0.3))
		var pts: PackedVector2Array = xf * (pv.pts as PackedVector2Array)
		draw_polyline(pts, look[1], road * 1.9, true)
		draw_polyline(pts, Color("fff3dc"), road, true)
		for p in xf * (pv.cps as PackedVector2Array):
			draw_circle(p, road * 0.62, look[1], true, -1.0, true)
		for e in [[pts[0], GREEN], [pts[pts.size() - 1], Color("e8362e")]]:
			draw_circle(e[0], road * 1.45, Color.WHITE, true, -1.0, true)
			draw_circle(e[0], road * 1.0, e[1], true, -1.0, true)
		if sel: # gold corner with a star
			var c := minf(7.5 * _vmin, h * 0.4)
			draw_colored_polygon(PackedVector2Array([card.position + Vector2(0.9 * _vmin, 0.0), card.position + Vector2(c, 0.0), card.position + Vector2(0.0, c), card.position + Vector2(0.0, 0.9 * _vmin)]), Color("f2b61c"))
			var star := PackedVector2Array()
			for j in 10:
				star.append(card.position + Vector2(c, c) * 0.31 + Vector2.UP.rotated(float(j) * PI / 5.0) * c * (0.09 if j % 2 == 1 else 0.2))
			draw_colored_polygon(star, Color.WHITE)
		if dim < 1.0:
			_box(card, Color(NAVY, 1.0 - dim), 1.2 * _vmin)
		_box(card, Color.TRANSPARENT, 1.2 * _vmin, GOLD if sel else Color.WHITE if hot else Color("8fc3ee"), bw)
		var fs := _fit_label(pv.name, _fs(2.1), w * 0.9 - 3.0 * _vmin)
		var pw := _tw(_font_r, JRUtil.glyph(_font_r, pv.name), fs) + 3.6 * _vmin
		var pill := Rect2(card.get_center().x - pw * 0.5, card.end.y - pill_h * 0.5, pw, pill_h)
		_box(pill, Color("f2b61c") if sel else Color("3d78b4"), pill_h * 0.5)
		_label(pill.get_center().x, pill.get_center().y, pv.name, fs, Color.WHITE, 1)


# ============================================================ title screen / online form / room

func _draw_title() -> void:
	var net = main.net
	var panel_open: bool = net != null and net.ui_open and not net.racing
	var y := _draw_menu_page("CHOOSE MAP", false) + 3.0 * _vmin
	var m := 5.0 * _vmin
	var content_w := minf(_vp.x - 2.0 * m, 190.0 * _vmin)
	var x := (_vp.x - content_w) * 0.5
	var lobby: bool = panel_open and net.in_lobby
	var picks: bool = not lobby or net.you == net.host
	var panel_w := minf(640.0, content_w)
	var btn_h := 8.0 * _vmin
	var below := 0.0 # what stands under the cards
	if panel_open:
		below = _online_panel_height(net, panel_w) + 2.0 + 4.5 * _vmin
	else:
		below = 6.0 * _vmin + btn_h + 6.0 * _vmin
	var head := 5.4 * _vmin
	var card_h := clampf(_vp.y - y - head - below, 12.0 * _vmin, content_w / float(Route.IDS.size()) * 0.72)
	y += maxf(0.0, (_vp.y - y - head - card_h - below) * 0.4) # tall windows: keep it together
	_draw_section(x, y + 1.9 * _vmin, "All maps" if picks else "The host picks the map", str(Route.IDS.size()))
	y += head
	_draw_map_cards(Rect2(x, y, content_w, card_h), picks)
	y += card_h
	if panel_open:
		_draw_online_panel((_vp.x - panel_w) * 0.5, y + 2.2 * _vmin, panel_w)
		return
	var line: String = _previews[main.selected_map].info
	var best: float = main.bests.get(main.selected_map, 0.0)
	if best > 0.0:
		line += " | BEST " + main.fmt_time(best)
	_label(_vp.x * 0.5, y + 3.0 * _vmin, line, _fit_label(line, _fs(2.1), content_w), Color("cfe3f7"), 1, false)
	var rects := _draw_big_buttons(y + 6.0 * _vmin, btn_h, [["START RACE", "ENTER", GREEN], ["RACE WITH FRIENDS", "O", BLUE]])
	_start_rect = rects[0]
	_online_btn_rect = rects[1]


# ============================================================ online panel / lobby (web #online-panel)

func _online_button(rect: Rect2, focused: bool, hovered: bool) -> void:
	var sb := StyleBoxFlat.new()
	var hot := focused or hovered
	sb.bg_color = BLUE if hot else Color("2c5f97")
	sb.border_color = GOLD if focused else Color(1, 1, 1, 0.25)
	sb.set_border_width_all(2 if focused else 1)
	sb.set_corner_radius_all(int(round(0.9 * _vmin)))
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
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(NAVY, 0.85)
	sb.border_color = Color(1, 1, 1, 0.14)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(1.6 * _vmin)))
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
	var m := 5.0 * _vmin
	var content_w := minf(_vp.x - 2.0 * m, 190.0 * _vmin)
	var x := (_vp.x - content_w) * 0.5
	var y := _draw_menu_page("RACE COMPLETE", true) + 2.6 * _vmin
	var btn_h := 7.4 * _vmin
	var btn_y := _vp.y - btn_h - 3.0 * _vmin
	var gap := 2.4 * _vmin
	# online the next map is picked in the room, so the table gets the height instead
	var cards_h := 0.0 if online else clampf(_vp.y * 0.27, 18.0 * _vmin, content_w / float(Route.IDS.size()) * 0.72)
	var top_h := minf(btn_y - y - gap - (0.0 if online else cards_h + 5.4 * _vmin + gap), 62.0 * _vmin)
	var left_w := (content_w - gap) * 0.5
	_draw_result_summary(Rect2(x, y, left_w, top_h), online)
	_draw_result_table(Rect2(x + left_w + gap, y, left_w, top_h), online)
	y += top_h + gap
	if online:
		_start_rect = _draw_big_buttons(btn_y, btn_h, [["BACK TO ROOM", "ENTER", GREEN]])[0]
		return
	_draw_section(x, y + 1.9 * _vmin, "Next race", str(Route.IDS.size()))
	_draw_map_cards(Rect2(x, y + 5.0 * _vmin, content_w, cards_h), true)
	var again: bool = main.selected_map == main.route.id
	_start_rect = _draw_big_buttons(btn_y, btn_h, [["RACE AGAIN" if again else "RACE THIS MAP", "ENTER", GREEN]])[0]


## Left half: finish position, times and what happened on the way.
func _draw_result_summary(box: Rect2, online: bool) -> void:
	_box(box, Color(NAVY, 0.8), 1.6 * _vmin, Color(1, 1, 1, 0.14), 1.0)
	var pad := 2.2 * _vmin
	var x := box.position.x + pad
	var w := box.size.x - 2.0 * pad
	var place: int = main.finish_rank
	var num := str(place)
	var head_h := box.size.y * 0.42
	var cy := box.position.y + head_h * 0.54
	var size := int(minf(head_h * 0.72, 17.0 * _vmin))
	var col := GOLD if place == 1 else Color("dfe7f0") if place == 2 else Color("f0a060") if place == 3 else Color.WHITE
	var nw := _label(x, cy, num, size, col)
	_label(x + nw + 0.6 * _vmin, cy - float(size) * 0.2, _ordinal(place).substr(num.length()), int(size * 0.4), col)
	_label(x + nw + 0.6 * _vmin, cy + float(size) * 0.24, "of %d" % main.total_racers(), int(size * 0.24), Color("a9c4e2"), 0, false)
	var times: Array = [["TIME", main.fmt_time(main.finish_time)]]
	if not online:
		times.append(["NEW BEST" if main.new_best else "BEST", main.fmt_time(main.best_time)])
	times.append(["SCORE", _fmt_int(main.score)])
	var tx := x + maxf(w * 0.42, nw + float(size) * 1.1)
	var th := head_h * 0.8 / float(times.size())
	for i in times.size():
		var ty := box.position.y + head_h * 0.14 + (float(i) + 0.5) * th
		var gold: bool = times[i][0] == "NEW BEST"
		_label(tx, ty, times[i][0], _fs(1.7), GOLD if gold else Color("a9c4e2"), 0, false)
		_label(x + w, ty, times[i][1], int(minf(th * 0.62, 3.2 * _vmin)), GOLD if gold else Color.WHITE, 2)
	var stats: Array = [
		["CLOSE CALLS", str(main.near_misses)], ["OVERTAKES", str(main.overtakes)],
		["HOPS", str(main.hops)], ["DRIFTS", str(main.drifts_banked)],
		["PEDESTRIANS", str(main.peds_count)], ["CRASHES", str(main.crashes)],
		["TOP SPEED", "%d KM/H" % int(round(main.top_speed))],
	]
	var g := 0.9 * _vmin
	var sy := box.position.y + head_h + 0.6 * _vmin
	var sh := (box.end.y - pad - sy - 3.0 * g) / 4.0
	for i in stats.size():
		var wide := i == stats.size() - 1
		var r := Rect2(x + float(i % 2) * (w + g) * 0.5, sy + floorf(i / 2.0) * (sh + g), w if wide else (w - g) * 0.5, sh)
		_box(r, Color(1, 1, 1, 0.08), 0.9 * _vmin)
		var fs := int(minf(sh * 0.5, 2.0 * _vmin))
		_label(r.position.x + 1.3 * _vmin, r.get_center().y, stats[i][0], fs, Color("a9c4e2"), 0, false)
		_label(r.end.x - 1.3 * _vmin, r.get_center().y, stats[i][1], int(fs * 1.15), Color.WHITE, 2, false)


## Right half: the standings; whoever is still driving comes last.
func _draw_result_table(box: Rect2, online: bool) -> void:
	_box(box, Color(NAVY, 0.8), 1.6 * _vmin, Color(1, 1, 1, 0.14), 1.0)
	var net = main.net
	var rows: Array = []
	if online:
		# live standings: other humans may still be finishing (web renderOnlineResultTable)
		for st in net.sorted_standings():
			rows.append({"name": st.name, "color": net.net_color(int(st.slot)), "time": float(st.fin), "me": bool(st.me)})
	else:
		for a in main.rivals.rivals:
			rows.append({"name": a.name, "color": a.color, "time": a.finish, "me": false})
		rows.append({"name": "YOU", "color": Color("8e1420"), "time": main.finish_time, "me": true})
		var key := func(r): return float(r.time) if float(r.time) >= 0.0 else INF
		rows.sort_custom(func(a, b): return key.call(a) < key.call(b))
	var pad := 1.2 * _vmin
	var rh := (box.size.y - 2.0 * pad) / 8.0
	var fs := int(minf(rh * 0.52, 2.5 * _vmin))
	for i in rows.size():
		var r: Dictionary = rows[i]
		var row := Rect2(box.position.x + pad, box.position.y + pad + float(i) * rh, box.size.x - 2.0 * pad, rh).grow_individual(0.0, -0.2 * _vmin, 0.0, -0.2 * _vmin)
		_box(row, BLUE if r.me else Color(1, 1, 1, 0.08 if i % 2 == 0 else 0.03), 0.9 * _vmin)
		var cy := row.get_center().y
		_label(row.position.x + 2.4 * _vmin, cy, str(i + 1), fs, GOLD, 1, r.me)
		var dot := Vector2(row.position.x + 6.0 * _vmin, cy)
		draw_circle(dot, minf(rh * 0.27, 1.5 * _vmin), Color.WHITE, true, -1.0, true)
		draw_circle(dot, minf(rh * 0.21, 1.2 * _vmin), r.color, true, -1.0, true)
		_label(row.position.x + 8.6 * _vmin, cy, r.name, fs, Color.WHITE, 0, r.me)
		var done: bool = float(r.time) >= 0.0
		_label(row.end.x - 1.4 * _vmin, cy, main.fmt_time(float(r.time)) if done else "ON TRACK", fs, Color.WHITE if done else Color("a9c4e2"), 2, r.me)
