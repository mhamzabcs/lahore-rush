extends Node
## Online rooms over the existing repo-root relay (`../server.js`) — same tiny JSON protocol as the
## web build's src/45_net.js: each human broadcasts their car's road position/velocity 15x/s, the
## host simulates the traffic and sends it 10x/s, ghosts are solid, traffic hits are reported back.
## The relay URL defaults to ws://localhost:8080 (start it with `node server.js`) and can be
## overridden with the LR_SERVER env var (e.g. wss://your-host). In a browser it is the page's own host.

const NET_COLORS := [
	Color("ffd23a"), Color("3a8cff"), Color("3aff8a"), Color("ff8a2a"),
	Color("b06aff"), Color("ff4fd0"), Color("9fe8ff"), Color("f2f6ff"),
]
const MAX_PLAYERS := 8
const MAP_IDS := ["rahbar", "city"]
const MAX_RETRIES := 3
const RETRY_DELAY := 0.35

var main # scripts/main.gd
var ws: WebSocketPeer = null
var _was_open := false
var _closing := false

var connected := false
var ui_open := false
var in_lobby := false
var racing := false
var code := ""
var you := ""
var host := ""
var players: Array = [] # [{id, name}]
var started := false

var lag := 0.0
var pings: Array = []
var ping_t := 0.0
var ping_at := 0.0
var send_t := 0.0
var traffic_t := 0.0
var traffic_n := 0
var pending_action := ""
var _pending_code := ""
var _pending_name := ""
var _retries_left := 0
var _retry_wait := -1.0
var _rejoining := false
var _rejoin_code := ""

# form state (title online panel)
var name_input := "PLAYER"
var code_input := ""
var status := "Run node server.js and everyone opens the same link: the printed Network one on your Wi-Fi, or a tunnel or hosted address over the internet. One player creates a room and shares the 4-letter code."
var status_kind := "info" # info | error | ok


func _ready() -> void:
	name = "Net"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	tick(delta)


func ws_url() -> String:
	var env := OS.get_environment("LR_SERVER")
	if env != "":
		return env
	if OS.has_feature("web"): # the page and the relay come from the same server
		return String(JavaScriptBridge.eval("location.origin.replace(/^http/, 'ws')", true))
	return "ws://localhost:8080"


func name_val() -> String:
	var out := ""
	for i in name_input.length():
		var ch := name_input[i].to_upper()
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == " " or ch == "_" or ch == "-":
			out += ch
	out = out.strip_edges().substr(0, 10)
	return out if out != "" else "PLAYER"


func guest() -> bool:
	return racing and you != host


# ============================================================ panel / form / socket lifecycle

func show_form() -> void:
	# (the form is the default when not in the lobby; nothing to toggle — kept for parity)
	pass


func open_panel(open: Variant = null) -> void:
	var want: bool = (not ui_open) if open == null else bool(open)
	if not want:
		if racing:
			return
		close_socket()
		ui_open = false
		return
	if main == null or main.race_state != "title" or racing:
		return
	ui_open = true


func close_socket() -> void:
	if ws != null:
		_closing = true
		ws.close()
	_cancel_retries()
	was_open_reset()
	_pending_code = ""
	_pending_name = ""
	_rejoining = false
	_rejoin_code = ""


func _cancel_retries() -> void:
	_retries_left = 0
	_retry_wait = -1.0


func _open_socket() -> void:
	_closing = false
	_was_open = false
	var w := WebSocketPeer.new()
	if "outbound_buffer_size" in w:
		w.set("outbound_buffer_size", 131072)
		w.set("inbound_buffer_size", 131072)
	var err := w.connect_to_url(ws_url())
	if err != OK:
		ws = null
		_on_connect_failed()
		return
	ws = w


func _open_with_retries(action: String, code_s := "", name_s := "", tries := MAX_RETRIES) -> void:
	pending_action = action
	_pending_code = code_s
	_pending_name = name_s
	_retries_left = tries
	_retry_wait = -1.0
	if action == "rejoin":
		_rejoining = true
		_rejoin_code = code_s
	_open_socket()


func _on_connect_failed() -> void:
	if _retries_left > 0:
		_retries_left -= 1
		_retry_wait = RETRY_DELAY
		status = ("Connection lost — reconnecting to room %s…" % _rejoin_code) if _rejoining else "Cannot reach the relay — retrying…"
		status_kind = "info"
		return
	if _rejoining:
		var rc := _rejoin_code
		_rejoining = false
		leave("Disconnected from the relay — room %s closed." % rc)
		ui_open = true
		return
	was_open_reset()
	_pending_code = ""
	_pending_name = ""
	if main != null and main.race_state == "title":
		ui_open = true
	status = "Connection failed — is server.js running? (node server.js → %s)" % ws_url()
	status_kind = "error"


func connect_server(action: String) -> void:
	close_socket()
	status = "Connecting…"
	status_kind = "info"
	_open_with_retries(action)


func create_room() -> void:
	if main == null or main.race_state != "title":
		return
	connect_server("create")


func join_room() -> void:
	if main == null or main.race_state != "title":
		return
	var c := code_input.strip_edges().to_upper()
	if c.length() != 4:
		status = "Enter the 4-letter room code."
		status_kind = "error"
		return
	code_input = c
	connect_server("join")


func send(o: Dictionary) -> void:
	if ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(JSON.stringify(o))


func send_start() -> void:
	if in_lobby and you == host:
		send({"t": "start"})


## Leave the room / close the panel: reset local state and return the game to the title screen.
func leave(disconnected_status: String = "") -> void:
	racing = false
	in_lobby = false
	ui_open = false
	racer_leave()
	close_socket()
	if disconnected_status != "":
		status = disconnected_status
		status_kind = "error"
	if main != null:
		main.on_net_leave(disconnected_status != "")
	# on a plain leave the old status text is stale
	if disconnected_status == "":
		status = "Run node server.js and everyone opens the same link: the printed Network one on your Wi-Fi, or a tunnel or hosted address over the internet. One player creates a room and shares the 4-letter code."
		status_kind = "info"


func racer_leave() -> void:
	if main != null and main.rivals != null:
		main.rivals.stop_online()


# ============================================================ polling / timers

func tick(dt: float) -> void:
	if _retry_wait >= 0.0:
		_retry_wait -= dt
		if _retry_wait <= 0.0:
			_retry_wait = -1.0
			_open_socket()
	_poll_socket()
	if not racing:
		return
	send_t -= dt
	if send_t <= 0.0:
		send_t = 1.0 / 15.0
		if main != null and main.race_state != "title":
			send_state()
	ping_t -= dt
	if ping_t <= 0.0:
		ping_t = 2.0
		ping_at = Time.get_ticks_usec() / 1000.0
		send({"t": "ping"})
	traffic_t -= dt
	if traffic_t <= 0.0 and not guest():
		traffic_t = 0.1
		send_traffic()


func _poll_socket() -> void:
	if ws == null:
		return
	ws.poll()
	var st := ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		if not _was_open:
			_was_open = true
			connected = true
			if pending_action != "":
				var a := pending_action
				pending_action = ""
				var nm := _pending_name if _pending_name != "" else name_val()
				if a == "create":
					send({"t": "create", "name": nm, "map": main.MAP_NAME()})
				elif a == "join":
					var c := _pending_code if _pending_code != "" else code_input.strip_edges().to_upper()
					send({"t": "join", "code": c, "name": nm})
				elif a == "rejoin":
					send({"t": "join", "code": _pending_code, "name": nm})
		while ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN and ws.get_available_packet_count() > 0:
			var sock := ws
			var pkt := sock.get_packet()
			var txt := pkt.get_string_from_utf8()
			var parsed = JSON.parse_string(txt)
			if parsed is Dictionary:
				_on_msg(parsed)
				if ws != sock:
					break # the handler closed the socket (leave / map mismatch)
	elif st == WebSocketPeer.STATE_CLOSED:
		if _closing:
			_closing = false
			ws = null
			return
		# unexpected close (or a connect attempt failed before opening)
		var had_open := _was_open
		var tries := _retries_left
		var act := pending_action
		var pcode := _pending_code
		var pname := _pending_name
		ws = null
		connected = false
		_was_open = false
		pending_action = ""
		if racing:
			leave("Disconnected from the relay. Start it with node server.js → ws://localhost:8080")
			ui_open = true
			return
		# guest dropped while waiting in the lobby / mid-reconnect: auto-rejoin the same room
		var lost_lobby := in_lobby and code != "" and you != "" and host != "" and you != host
		if had_open and lost_lobby:
			var rc0 := code
			var rname := name_val()
			was_open_reset()
			_pending_code = ""
			_pending_name = ""
			status = "Connection lost — reconnecting to room %s…" % rc0
			status_kind = "info"
			ui_open = true
			_open_with_retries("rejoin", rc0, rname)
			return
		if not had_open and tries > 0:
			_retries_left = tries - 1
			_retry_wait = RETRY_DELAY
			pending_action = act
			_pending_code = pcode
			_pending_name = pname
			if _rejoining:
				status = "Connection lost — reconnecting to room %s…" % _rejoin_code
			else:
				status = "Cannot reach the relay — retrying…"
			status_kind = "info"
			return
		if _rejoining:
			var rc := _rejoin_code
			_rejoining = false
			leave("Disconnected from the relay — room %s closed." % rc)
			ui_open = true
			return
		if had_open:
			var had_lobby := in_lobby
			was_open_reset()
			_pending_code = ""
			_pending_name = ""
			if had_lobby:
				leave("Disconnected from the relay. Start it with node server.js and open ws://localhost:8080 (or set LR_SERVER).")
				ui_open = true
				return
		else:
			was_open_reset()
			_pending_code = ""
			_pending_name = ""
		if main != null and main.race_state == "title":
			ui_open = true
			status = "Connection failed — is server.js running? (node server.js → %s)" % ws_url()
			status_kind = "error"


func was_open_reset() -> void:
	ws = null
	connected = false
	_was_open = false
	in_lobby = false
	code = ""
	you = ""
	host = ""
	players = []
	started = false
	pending_action = ""


# ============================================================ incoming protocol

func delay(m: Dictionary) -> float:
	return minf(0.3, lag + float(m.get("lag", 0.0)))


func _on_msg(m: Dictionary) -> void:
	var t := String(m.get("t", ""))
	if t == "room":
		var mp := String(m.get("map", "")) if m.get("map", null) != null else ""
		if mp != "" and main != null and mp != main.route.id and mp in MAP_IDS:
			var mname: String = main.map_display_name(mp)
			leave()
			ui_open = true
			status = "Room %s races on %s. Pick that map on the title screen, then join again." % [String(m.get("code", "")), mname]
			status_kind = "error"
			return
		code = String(m.get("code", ""))
		you = String(m.get("you", ""))
		host = String(m.get("host", ""))
		players = m.get("players", [])
		started = bool(m.get("started", false))
		if racing and main != null and main.rivals != null:
			# someone left mid-race: remove their ghost
			main.rivals.drop_missing_net(players)
		var i_am_in := false
		for p in players:
			if String(p.get("id", "")) == you:
				i_am_in = true
				break
		if i_am_in and main != null and main.race_state == "title" and not racing:
			in_lobby = true
			ui_open = true
			if _rejoining:
				_rejoining = false
				status = "Reconnected to room %s." % code
				status_kind = "ok"
	elif t == "error":
		if _rejoining:
			var rc := _rejoin_code
			_rejoining = false
			leave("Disconnected from the relay — room %s closed." % rc)
			ui_open = true
			return
		status = String(m.get("msg", "Something went wrong."))
		status_kind = "error"
	elif t == "start":
		var in_room := false
		for p in players:
			if String(p.get("id", "")) == you:
				in_room = true
				break
		if not in_room:
			return
		var seed_val := int(m.get("seed", 786)) & 0x7fffffff
		start_online(players, seed_val)
	elif t == "pong":
		var now := Time.get_ticks_usec() / 1000.0
		pings.append((now - ping_at) / 2000.0)
		while pings.size() > 5:
			pings.pop_front()
		var mn: float = pings[0]
		for p in pings:
			if p < mn:
				mn = p
		lag = mn
	elif t == "s":
		if main != null and main.rivals != null:
			var fin: Variant = m.get("fin", null)
			main.rivals.apply_net_state(
				String(m.get("id", "")), float(m.get("s", 0.0)), float(m.get("d", 0.0)), float(m.get("y", 0.0)),
				float(m.get("yaw", 0.0)), float(m.get("vs", 0.0)), float(m.get("vd", 0.0)),
				float(fin) if fin != null else -1.0, delay(m), float(m.get("n", 0.0)) > 0.0)
	elif t == "bump":
		if racing and main != null:
			main.net_apply_bump(String(m.get("id", "")), float(m.get("x", 0.0)), float(m.get("z", 0.0)))
	elif t == "tr":
		if guest() and main != null and main.traffic != null:
			var c = m.get("c", [])
			if c is Array:
				main.traffic.apply_host_traffic(c, delay(m))
	elif t == "th":
		if racing and not guest() and main != null and main.traffic != null:
			var st = m.get("e", {})
			if st is Dictionary:
				main.traffic.apply_remote_hit(int(m.get("i", -1)), st)


# ============================================================ outgoing protocol

func start_online(list: Array, seed_val: int) -> void:
	if racing and main != null and (main.race_state == "countdown" or main.race_state == "race"):
		return # ignore duplicate starts mid-race
	racing = true
	in_lobby = false
	ui_open = false
	send_t = 0.0
	traffic_t = 0.0
	traffic_n = 0
	if main != null:
		main.start_online_race(list.duplicate(true), seed_val)


func send_state() -> void:
	if main == null or main.car == null:
		return
	var car = main.car
	var route = main.route
	var i: int = clampi(car.road_i, 0, route.N - 2)
	var lin: Vector3 = car.linear_velocity
	var along: float = lin.x * route.TX[i] + lin.z * route.TZ[i]
	var across: float = lin.x * route.NX[i] + lin.z * route.NZ[i]
	var jump_h: float = maxf(0.0, car.global_position.y - 0.5115 - car.road_y)
	var fin: Variant = null
	if main.race_state == "finished" or main.race_state == "result":
		fin = snappedf(main.finish_time, 0.01)
	var msg := {
		"t": "s", "lag": snappedf(lag, 0.001), "s": snappedf(car.road_s, 0.01), "d": snappedf(car.road_d, 0.01),
		"y": snappedf(jump_h, 0.01), "yaw": snappedf(car.heading, 0.001), "vs": snappedf(along, 0.01),
		"vd": snappedf(across, 0.01), "fin": fin, "n": 1 if car.in_boost else 0,
	}
	send(msg)


func send_bump(to_id: String, x: float, z: float) -> void:
	if to_id == "":
		return
	send({"t": "bump", "to": to_id, "x": snappedf(x, 0.01), "z": snappedf(z, 0.01)})


func traffic_hit(e) -> void:
	if not guest() or main == null or main.traffic == null:
		return
	var idx: int = main.traffic.vehicles.find(e)
	if idx < 0:
		return
	e.hold = 0.4
	e.net = []
	var st := {
		"s": snappedf(e.s, 0.01), "d": snappedf(e.d, 0.01), "speed": snappedf(e.speed, 0.01),
		"vs": snappedf(e.vs, 0.01), "vd": snappedf(e.vd, 0.01), "yawRate": snappedf(e.yaw_rate, 0.001),
		"knockT": snappedf(e.knock_t, 0.01),
	}
	if e.pull > 0.0:
		st["pull"] = snappedf(e.pull, 0.01)
	send({"t": "th", "to": host, "i": idx, "e": st})


func send_traffic() -> void:
	if main == null or main.traffic == null:
		return
	var all := traffic_n % 10 == 0
	traffic_n += 1
	var at: Array = [main.car.road_s]
	if main.rivals != null:
		for r in main.rivals.net_racers:
			at.append(r.d_s)
	var c: Array = []
	var vehicles: Array = main.traffic.vehicles
	for i in vehicles.size():
		var e = vehicles[i]
		if all:
			c.append([i, snappedf(e.s, 0.01), snappedf(e.d, 0.01), snappedf(e.dir * e.speed + e.vs, 0.01), snappedf(e.yaw_off, 0.001), snappedf(e.lane_d, 0.01)])
		else:
			var near := false
			for s in at:
				if absf(e.s - float(s)) < 700.0:
					near = true
					break
			if near:
				c.append([i, snappedf(e.s, 0.01), snappedf(e.d, 0.01), snappedf(e.dir * e.speed + e.vs, 0.01), snappedf(e.yaw_off, 0.001), snappedf(e.lane_d, 0.01)])
	send({"t": "tr", "lag": snappedf(lag, 0.001), "c": c})


# ============================================================ standings (web sortedStandings / finishRank)

func racer_slot(id: String) -> int:
	for i in players.size():
		if String(players[i].get("id", "")) == id:
			return i
	return 0


func net_color(slot: int) -> Color:
	return NET_COLORS[posmod(slot, NET_COLORS.size())]


func sorted_standings() -> Array:
	var list: Array = []
	var me_fin := -1.0
	if main != null and (main.race_state == "finished" or main.race_state == "result"):
		me_fin = main.finish_time
	var my_slot := racer_slot(you)
	list.append({"id": you, "name": "YOU", "me": true, "fin": me_fin, "s": main.car.road_s if main != null and main.car != null else 0.0, "slot": my_slot})
	if main != null and main.rivals != null:
		for r in main.rivals.net_racers:
			list.append({"id": r.net_id, "name": r.name, "me": false, "fin": r.finish, "s": r.d_s, "slot": r.slot})
	list.sort_custom(func(a, b):
		var af: float = float(a.fin)
		var bf: float = float(b.fin)
		if af >= 0.0 and bf >= 0.0:
			return af < bf
		if af >= 0.0:
			return true
		if bf >= 0.0:
			return false
		return float(a.s) > float(b.s))
	return list


func finish_rank(my_time: float) -> int:
	var rank := 1
	if main != null and main.rivals != null:
		for r in main.rivals.net_racers:
			if r.finish >= 0.0 and r.finish <= my_time + 0.0001:
				rank += 1
	return rank
