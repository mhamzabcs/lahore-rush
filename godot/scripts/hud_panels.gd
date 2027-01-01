extends "res://scripts/hud_sign.gd"
## In-race HUD as road signs: place and the cars either side of us on a route shield, the whole race on a
## strip of road, time, speed on a limit sign with the turbo arrows under it, and a sign at the top for turns
## and street names. Everything that happens while driving is small text left of the turbo arrows: nothing
## is ever drawn over the cars or the road ahead.

const TAG_TIME := 1.4
const FLIP_TIME := 0.4

var _shield := PackedVector2Array()
var _rank := 0
var _flip := 0.0
var _fuel := 100.0
var _earned := 0.0 # seconds left of the flash on the turbo arrow just won


func _ready() -> void:
	name = "HudPanels"
	var at := Vector2(-34, -36)
	for q in [[17, 7, 34, 0], [17, 7, 34, 0], [9, 15, 5, 33], [-5, 28, -39, 42], [-34, -14, -39, -42], [-4, -18, 5, -33]]:
		for i in 6:
			var t := i / 6.0
			_shield.append(at + 2.0 * (1.0 - t) * t * Vector2(q[0], q[1]) + t * t * Vector2(q[2], q[3]))
		at += Vector2(q[2], q[3])


func _process(delta: float) -> void:
	if main == null or main.race_state == "title":
		return
	if main.msg_active:
		main.msg_age += delta
		if main.msg_dur > 0.0 and main.msg_age >= main.msg_dur:
			main.msg_active = false
	var cs: Array = main.callouts
	for i in range(cs.size() - 1, -1, -1):
		cs[i].age += delta
		if cs[i].age > 2.2:
			cs.remove_at(i)
	_flip = maxf(0.0, _flip - delta)
	_earned = maxf(0.0, _earned - delta)
	if main.fuel > _fuel + 0.2:
		_earned = 0.6
	_fuel = main.fuel
	if main.rank != _rank and _flip <= 0.0:
		_flip = FLIP_TIME if _rank > 0 and main.race_state == "race" else 0.0
		if _flip <= 0.0:
			_rank = main.rank
	elif _flip > 0.0 and _flip < FLIP_TIME * 0.5:
		_rank = main.rank # the number changes while the shield is edge-on
	if main.msg_active or JRUtil.hud_due(0):
		queue_redraw()


func _draw() -> void:
	if main == null or main.car == null or main.race_state == "title":
		return
	fit()
	_draw_strip()
	if main.online_active():
		_draw_ranking()
	_draw_position()
	_draw_time()
	_draw_speed()
	_draw_notes()
	_draw_top_sign()
	_draw_message()
	_draw_hint()


func _draw_position() -> void:
	var rows := []
	for o in [[main.ahead, 1.0, "LEADER"], [main.behind, -1.0, "LAST"]]:
		var gap := ""
		var close := false
		if o[0] != null:
			var dist := maxi(0, roundi((float(o[0].s) - main.car.road_s) * o[1]))
			gap = "FIN" if o[0].fin else str(mini(999, dist))
			close = o[1] < 0.0 and not o[0].fin and dist < 10
		rows.append([o[0].name if o[0] != null else o[2], gap, close])
	var w := 176.0 * u
	for r in rows:
		w = maxf(w, 60.0 * u + tw(r[0], 19) + tw("000 ", 19))
	var left := 92.0 * u
	plate(Rect2(left, 40.0 * u, w, 64.0 * u), green, edge)
	for i in 2:
		var y := (60.0 + 24.0 * i) * u
		tri(Vector2(128.0 * u, y), 7.0, i == 0, yellow)
		text(Vector2(142.0 * u, y), rows[i][0], 19, cream)
		text(Vector2(left + w - 12.0 * u, y), rows[i][1], 19, red.lightened(0.5) if rows[i][2] else yellow, 2)
	var c := Vector2(72.0, 72.0) * u
	var squash := absf(cos(PI * _flip / FLIP_TIME)) # turns over like a station board
	var at := Transform2D(0.0, Vector2(u, u * maxf(0.04, squash)), 0.0, c)
	draw_colored_polygon(at * _shield, green if night else edge)
	draw_colored_polygon(at.scaled_local(Vector2(0.9, 0.9)) * _shield, green)
	var rim := at.scaled_local(Vector2(0.86, 0.86)) * _shield
	rim.append(rim[0])
	draw_polyline(rim, edge, maxf(1.0, 2.2 * u), true)
	if squash > 0.35:
		text(c - Vector2(0.0, 2.0 * u), str(_rank), 42, cream, 1)


## The race from start to finish with everyone on it.
func _draw_strip() -> void:
	var left := 44.0 * u
	var y0 := 210.0 * u
	var y1 := 680.0 * u
	plate(Rect2(left, y0 - 12.0 * u, 26.0 * u, y1 - y0 + 24.0 * u), road, edge)
	var cx := left + 13.0 * u
	draw_dashed_line(Vector2(cx, y1), Vector2(cx, y0 + 14.0 * u), yellow, maxf(1.0, 2.5 * u), 11.0 * u)
	for i in 8:
		draw_rect(Rect2(left + (5.0 + (i % 4) * 4.0) * u, y0 + (-6.0 + (i / 4) * 4.0) * u, 4.0 * u, 4.0 * u), Color.WHITE if (i + i / 4) % 2 == 1 else Color("111111"))
	var y := func(s: float) -> float: return lerpf(y1, y0, clampf(s / main.route.finish_s, 0.0, 1.0))
	for a in main.rivals.rivals:
		var p := Vector2(cx, y.call(a.s))
		draw_circle(p, 8.5 * u, Color.WHITE, true, -1.0, true)
		draw_circle(p, 6.5 * u, a.color, true, -1.0, true)
	var me: Color = main.car._paint_mats[0].get_shader_parameter("base_color")
	var here := Vector2(cx, y.call(main.car.road_s))
	draw_circle(here, 13.0 * u, Color.WHITE, true, -1.0, true)
	draw_circle(here, 9.5 * u, me.lightened(0.15), true, -1.0, true)


## Online: everyone in order, with the distance to the leader and how we reach them.
func _draw_ranking() -> void:
	var list: Array = main.net.sorted_standings()
	var rows := []
	var w := [0.0, 0.0, 0.0]
	for i in list.size():
		var r: Dictionary = list[i]
		var gap := "LEADER"
		if float(r.fin) >= 0.0:
			gap = main.fmt_time(float(r.fin))
		elif float(list[0].fin) >= 0.0:
			gap = "%d m left" % maxi(0, roundi(main.route.finish_s - float(r.s)))
		elif i > 0:
			gap = "+%d m" % maxi(0, roundi(float(list[0].s) - float(r.s)))
		var link := ""
		if not r.me and main.net.rtc.enabled:
			link = main.net.link_text(r.id).trim_prefix("LIVE LINK ").trim_prefix("VIA ")
		var cells := [r.name, gap, link]
		for c in 3:
			w[c] = maxf(w[c], tw(cells[c], 17))
		rows.append([cells, main.net.net_color(int(r.slot)), r.me])
	var left := 92.0 * u
	var top := 116.0 * u
	var wide: float = 62.0 * u + w[0] + w[1] + (w[2] + 14.0 * u if w[2] > 0.0 else 0.0)
	plate(Rect2(left, top, wide, (16.0 + 23.0 * rows.size()) * u), green, edge)
	for i in rows.size():
		var y := top + (19.5 + 23.0 * i) * u
		draw_circle(Vector2(left + 20.0 * u, y), 6.0 * u, rows[i][1], true, -1.0, true)
		var cells: Array = rows[i][0]
		text(Vector2(left + 34.0 * u, y), cells[0], 17, yellow if rows[i][2] else cream)
		text(Vector2(left + 48.0 * u + w[0], y), cells[1], 17, cream)
		text(Vector2(left + 62.0 * u + w[0] + w[1], y), cells[2], 17, Color(cream, 0.65))


func _draw_time() -> void:
	var done: bool = main.race_state == "finished" or main.race_state == "result"
	var s: String = main.fmt_time(main.finish_time if done else main.race_time)
	var w := tw("00:00.00", 36) + 34.0 * u
	var r := Rect2(x(1880) - w, 34.0 * u, w, 58.0 * u)
	plate(r, paper, ink)
	text(Vector2(r.position.x + 17.0 * u, r.get_center().y), s, 36, ink) # from the left: the digits do not dance


func _draw_speed() -> void:
	var t := Time.get_ticks_msec() * 0.001
	var on: bool = main.car.in_boost
	var c := Vector2(x(1776), by(886))
	if on and not main._reduce_motion:
		c += Vector2(sin(t * 71.0), cos(t * 57.0)) * 2.2 * u
	draw_circle(c, 98.0 * u, paper, true, -1.0, true)
	draw_circle(c, 84.0 * u, red, false, 16.0 * u, true)
	text(c - Vector2(0.0, 6.0 * u), str(mini(999, roundi(absf(main.car.v_f) * 3.6))), 74, ink, 1)
	text(c + Vector2(0.0, 42.0 * u), "KM/H", 18, ink, 1)

	text(Vector2(x(1642), by(977)), "TURBO", 18, yellow, 0, DARK)
	plate(Rect2(x(1640), by(996), 248.0 * u, 56.0 * u), board, yellow)
	var full := clampf(main.fuel / 100.0, 0.0, 1.0) * 7.0
	var last := maxi(0, ceili(full) - 1)
	var col := red if main.fuel < 20.0 else yellow
	for i in 7:
		var k := DIM.lerp(col, clampf(full - i, 0.0, 1.0))
		if on and i <= last and int(t * 16.0) % (last + 1) == i:
			k = Color.WHITE
		elif i == last and _earned > 0.0 and fmod(_earned, 0.2) > 0.1:
			k = Color.WHITE
		var p := Vector2(x(1658.0 + 30.0 * i), by(1008))
		var pts := PackedVector2Array()
		for q in [[0, 0], [14, 0], [27.5, 16], [14, 32], [0, 32], [13.5, 16]]:
			pts.append(p + Vector2(q[0], q[1]) * u)
		draw_colored_polygon(pts, k)


## Three lines, each with its own place so none of them jumps: slipstream or WRONG WAY, what was just
## earned (a new one replaces the last), combo.
func _draw_notes() -> void:
	var right := x(1622)
	if main.wrong_way_shown:
		text(Vector2(right, by(974)), "WRONG WAY", 24, red.lightened(0.3), 2, DARK)
	elif main.in_tow and main.draft > 0.12:
		var full: bool = main.draft > 0.75 # the point where pulling out pays
		text(Vector2(right, by(974)), "PASS" if full else "SLIPSTREAM", 24, yellow if full else WHITE, 2, DARK)
	var note := {}
	for c in main.callouts:
		if c.kind == "tag" and c.age < TAG_TIME:
			note = c
	if main.drift_active and main.drift_pts > 12.0:
		note = {"text": "DRIFT", "sub": "%.1f s" % main.drift_time, "stars": 0}
	if not note.is_empty():
		var at := right
		if note.stars > 0:
			at -= 82.0 * u
			for i in 3:
				var star := PackedVector2Array()
				for k in 10:
					star.append(Vector2(at + (18.0 + 27.0 * i) * u, by(1006)) + Vector2.UP.rotated(k * PI / 5.0) * (11.0 if k % 2 == 0 else 4.8) * u)
				draw_colored_polygon(star, yellow if i < note.stars else Color("8d8796"))
				star.append(star[0])
				draw_polyline(star, DARK, maxf(1.0, 1.5 * u), true)
		text(Vector2(at, by(1006)), "%s %s" % [note.text, note.sub], 24, WHITE, 2, DARK)
	if main.combo > 1:
		text(Vector2(right, by(1038)), "COMBO x%d" % main.combo, 24, WHITE, 2, DARK)


## One sign at the top: the next turn, else the street just reached.
func _draw_top_sign() -> void:
	var s: float = main.car.road_s
	for t in main.route.turns:
		if s < float(t[1]) and float(t[0]) - s < 230.0:
			var dist := "%d m" % maxi(0, roundi(float(t[0]) - s))
			var w := 118.0 * u + tw(t[3], 26) + tw("000 m", 30)
			var r := Rect2(m(960) - w * 0.5, 34.0 * u, w, 58.0 * u)
			plate(r, green, edge)
			_turn_arrow(Vector2(r.position.x + 40.0 * u, r.get_center().y), t[2])
			text(Vector2(r.position.x + 74.0 * u, r.get_center().y), t[3], 26, cream)
			text(Vector2(r.end.x - 18.0 * u, r.get_center().y), dist, 30, yellow, 2)
			return
	for c in main.callouts:
		if c.kind == "place":
			var w := tw(c.text, 28) + 48.0 * u
			var y := 34.0 * u - 110.0 * u * (1.0 - ease(clampf(minf(c.age, 2.2 - c.age) / 0.2, 0.0, 1.0), 0.4))
			plate(Rect2(m(960) - w * 0.5, y, w, 58.0 * u), green, edge)
			text(Vector2(m(960), y + 29.0 * u), c.text, 28, cream, 1)


func _turn_arrow(c: Vector2, kind: String) -> void:
	var pts := PackedVector2Array()
	var tip := Vector2(-20, -8) # and the way it points
	var way := Vector2.LEFT
	if kind == "U":
		for i in 9:
			pts.append(Vector2(2.0, -4.0) + Vector2.from_angle(-PI * i / 8.0) * 11.0)
		pts.insert(0, Vector2(13, 20))
		tip = Vector2(-9, 14)
		way = Vector2.DOWN
	elif kind == "O":
		for i in 13:
			pts.append(Vector2(0, -2) + Vector2.from_angle(PI * 0.5 - TAU * 0.75 * i / 12.0) * 13.0)
		pts.insert(0, Vector2(0, 22))
		tip = Vector2(-16, -2)
		way = Vector2.DOWN
	else:
		pts = PackedVector2Array([Vector2(12, 20), Vector2(12, -8), Vector2(-8, -8)])
	draw_polyline(Transform2D(0.0, Vector2(u, u), 0.0, c) * pts, cream, 7.0 * u, true)
	var n := way.orthogonal() * 12.0
	draw_colored_polygon(PackedVector2Array([c + tip * u, c + (tip - way * 14.0 + n) * u, c + (tip - way * 14.0 - n) * u]), cream)


## 3 2 1 GO and the finishing place.
func _draw_message() -> void:
	if not main.msg_active or main.msg_text == "":
		return
	var pop := lerpf(1.7, 1.0, ease(clampf(main.msg_age / 0.25, 0.0, 1.0), 0.3))
	var col := yellow if main.msg_kind == "go" else (Color("fbf6ea"))
	text(vp * Vector2(0.5, 0.42), main.msg_text, (230.0 if main.msg_text.length() < 5 else 150.0) * pop, col, 1, Color(0.106, 0.102, 0.133, 0.9))


func _draw_hint() -> void:
	if main.hint_t <= 0.0:
		return
	var parts := [["W A S D", "drive"], ["SPACE", "jump (hold: higher)"], ["C", "handbrake"], ["SHIFT", "turbo"], ["B", "look back"], ["ESC", "pause"], ["R", "restart"], ["M", "mute"]]
	var w := 0.0
	for p in parts:
		w += tw(p[0], 16) + tw(p[1], 16) + 30.0 * u
	var y := by(1044) + 80.0 * u * (1.0 - clampf(main.hint_t / 0.4, 0.0, 1.0))
	draw_rect(Rect2(m(960) - w * 0.5 - 6.0 * u, y - 17.0 * u, w, 34.0 * u), Color(board, 0.8))
	var at := m(960) - w * 0.5 + 6.0 * u
	for p in parts:
		text(Vector2(at, y), p[0], 16, yellow)
		at += tw(p[0], 16) + 8.0 * u
		text(Vector2(at, y), p[1], 16, Color("fbf6ea"))
		at += tw(p[1], 16) + 22.0 * u
