extends RefCounted
## Direct links between the browsers in a room (WebRTC), set up through the relay. Car states and the
## host's traffic go this way, unordered and never resent, so a lost packet does not hold up the next one.
## Hits go both ways: here to be quick, through the relay so that none is lost.
## Whoever has no working link keeps getting everything through the relay.

# to find a direct route; the server may send its own list, with a relay for networks that block direct links
const STUN := [{"urls": ["stun:stun.cloudflare.com:3478", "stun:stun.l.google.com:19302"]}]
const PING_EVERY := 0.5
const DEAD_AFTER := 2.0 # an open channel can hide a dead link: no pong for this long = use the relay
const REPORT_EVERY := 5.0
## Godot does not show how a link runs, so keep the browser's own objects: lrLink(i) gives the i-th
## connection's route and the browser's round trip, as found by the previous call.
const WATCH := """(() => {
	if (window.lrLink) return;
	const all = [], last = [], PC = window.RTCPeerConnection;
	window.RTCPeerConnection = class extends PC { constructor(c) { super(c); all.push(this); } };
	window.lrLinks = () => all.length;
	window.lrLink = (i) => {
		if (all[i]) all[i].getStats().then((r) => {
			const st = [...r.values()], tr = st.find((x) => x.type === 'transport' && x.selectedCandidatePairId);
			const p = st.find((x) => x.type === 'candidate-pair' && (tr ? x.id === tr.selectedCandidatePairId : x.nominated));
			if (!p) { last[i] = all[i].iceConnectionState; return; }
			const a = r.get(p.localCandidateId) || {}, b = r.get(p.remoteCandidateId) || {};
			last[i] = `${a.candidateType}${a.relayProtocol ? '/' + a.relayProtocol : ''} to ${b.candidateType} ${Math.round(p.currentRoundTripTime * 1000)} ms`;
		}).catch(() => {});
		return last[i] || '';
	};
})()"""
const CHUNK := 25 # vehicles per packet, about 1 KB: a big unreliable message is lost if any piece is

var net # scripts/net.gd
var enabled := OS.has_feature("web") # desktop Godot has no WebRTC without a plugin
var ice: Array = STUN
## A browser takes the first route that works, not the quickest: through one provider a friend's relay was
## 400 ms away while ours was 25. So every route gets its own link and we send on the quickest.
const ROUTES := ["direct", "relay of p-low", "relay of p-high", "both relays"] # p-low = the smaller player number
const SWITCH := 0.01 # another route must be this much quicker, or we would hop between equals
var peers := {} # player id -> its Links
var used := {} # player id -> the Link we send on
var _report_t := REPORT_EVERY
var _frames := 0
var _worst := 0.0


class Link:
	var id := ""
	var route := 0 # in ROUTES; both players number them alike
	var open := false
	var pc: WebRTCPeerConnection
	var ch: WebRTCDataChannel
	var ping_t := 0.0
	var js := -1 # its number in WATCH
	var trip := -1.0 # the newest round trip; `samples` is for the quickest
	var pong_at := -99.0
	var samples: Array = [] # [round trip, their clock minus ours], latest few


## The room list changed: link to whoever is new, drop whoever left.
func sync(players: Array, you: String, servers: Variant) -> void:
	if not enabled:
		return
	if servers is Array and not servers.is_empty():
		ice = servers
	var here := {}
	for p in players:
		var id := String(p.get("id", ""))
		if id != "" and id != you:
			here[id] = true
			if not peers.has(id):
				# one side offers, both know which: ids are "p<number>"
				var low := int(you.substr(1)) < int(id.substr(1))
				peers[id] = []
				_open(id, 0, low, false)
				if ice.any(func(x): return x.has("credential")):
					_open(id, 1, low, low)
					_open(id, 2, low, not low)
					_open(id, 3, low, true)
	for id in peers.keys():
		if not here.has(id):
			_drop(id)


func close_all() -> void:
	for id in peers.keys():
		_drop(id)


func _drop(id: String) -> void:
	for l in peers[id]:
		l.pc.close()
	peers.erase(id)
	used.erase(id)


func _open(id: String, route: int, offer: bool, relay: bool) -> void:
	JavaScriptBridge.eval(WATCH, true)
	var p := Link.new()
	p.id = id
	p.route = route
	p.pc = WebRTCPeerConnection.new()
	if p.pc.initialize({"iceServers": ice if relay else ice.filter(func(x): return not x.has("credential")), "iceTransportPolicy": "relay" if relay else "all"}) != OK:
		return
	p.js = int(JavaScriptBridge.eval("lrLinks()", true)) - 1 # the newest: Godot makes a spare one before this
	p.pc.session_description_created.connect(_on_local_sdp.bind(p))
	p.pc.ice_candidate_created.connect(_on_local_ice.bind(p))
	p.ch = p.pc.create_data_channel("fast", {"negotiated": true, "id": 1, "ordered": false, "maxRetransmits": 0})
	if p.ch == null:
		p.pc.close()
		return
	p.ch.write_mode = WebRTCDataChannel.WRITE_MODE_TEXT
	peers[id].append(p)
	if offer:
		p.pc.create_offer()


func _on_local_sdp(type: String, sdp: String, p: Link) -> void:
	if peers.has(p.id):
		p.pc.set_local_description(type, sdp)
		net.send({"t": "rtc", "to": p.id, "r": p.route, "type": type, "sdp": sdp})


func _on_local_ice(media: String, index: int, cand: String, p: Link) -> void:
	net.send({"t": "rtc", "to": p.id, "r": p.route, "media": media, "index": index, "cand": cand})


## Set-up message from another player, through the relay.
func on_signal(m: Dictionary) -> void:
	for p in peers.get(String(m.get("id", "")), []):
		if p.route != int(m.get("r", -1)):
			continue
		if m.has("sdp"):
			p.pc.set_remote_description(String(m.get("type", "")), String(m["sdp"]))
		elif m.has("cand"):
			p.pc.add_ice_candidate(String(m.get("media", "")), int(m.get("index", 0)), String(m["cand"]))


## Every few seconds, tell the server how our links and our frame rate are doing; it keeps a log (builds/net.log).
func _report(dt: float) -> void:
	_report_t -= dt
	_frames += 1
	_worst = maxf(_worst, dt)
	if _report_t > 0.0:
		return
	var links := []
	for id in peers:
		var p := pick(id)
		var routes := []
		for l in peers[id]:
			routes.append("%s %s" % [ROUTES[l.route], str(roundi(_quickest(l)[0] * 1000.0)) if _live(l) else "none"])
		# the browser's figure comes a report late, so ask about every link and show the one in use
		var web := ""
		for l in peers[id]:
			var w := String(JavaScriptBridge.eval("lrLink(%d)" % l.js, true))
			if l == p:
				web = w
		links.append({"id": id, "live": p != null, "ms": roundi(p.trip * 1000.0) if p != null else -1, "best": roundi(_quickest(p)[0] * 1000.0) if p != null else -1,
			"route": ROUTES[p.route] if p != null else "", "routes": " / ".join(routes), "web": web})
	net.send({"t": "diag", "racing": net.racing, "fps": roundi(_frames / (REPORT_EVERY - _report_t)), "worst": roundi(_worst * 1000.0),
		"server": roundi(net.lag * 2000.0), "links": links})
	_report_t = REPORT_EVERY
	_frames = 0
	_worst = 0.0


func poll(dt: float) -> void:
	if not peers.is_empty():
		_report(dt)
	for id in peers.keys():
		for p in peers.get(id, []): # a packet can make us leave the room
			p.pc.poll()
			p.open = p.ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN
			if not p.open:
				continue
			p.ping_t -= dt
			if p.ping_t <= 0.0:
				p.ping_t = PING_EVERY
				_put(p, {"t": "dp", "a": net._now()})
			while p.ch.get_available_packet_count() > 0:
				var m = JSON.parse_string(p.ch.get_packet().get_string_from_utf8())
				if m is Dictionary:
					_on_packet(p, m)


func _on_packet(p: Link, m: Dictionary) -> void:
	var now: float = net._now()
	var t := String(m.get("t", ""))
	if t == "dp":
		_put(p, {"t": "dq", "a": m.get("a", 0.0), "at": now})
	elif t == "dq":
		var trip := maxf(0.0, now - float(m.get("a", 0.0)))
		p.pong_at = now
		p.trip = trip
		p.samples.append([trip, float(m.get("at", 0.0)) + trip * 0.5 - now])
		if p.samples.size() > 10:
			p.samples.pop_front()
	elif t in ["s", "bump", "th"] or (t == "tr" and p.id == net.host): # nobody checked these on the way: only what we expect
		m["id"] = p.id
		net._on_msg(m, now)


func _put(p: Link, m: Dictionary) -> void:
	p.ch.put_packet(JSON.stringify(m).to_utf8_buffer())


func _live(l: Link) -> bool:
	return l.open and net._now() - l.pong_at < DEAD_AFTER


## Quickest recent [round trip, clock difference] on this link.
func _quickest(l: Link) -> Array:
	var out: Array = l.samples[0]
	for s in l.samples:
		if s[0] < out[0]:
			out = s
	return out


## The link to send on: the quickest that works, or null.
func pick(id: String) -> Link:
	var now: Link = used.get(id)
	if now != null and not _live(now):
		now = null
	for l in peers.get(id, []):
		if _live(l) and (now == null or _quickest(l)[0] < _quickest(now)[0] - SWITCH):
			now = l
	used[id] = now
	return now


func live(id: String) -> bool:
	return pick(id) != null


## Quickest recent [round trip, clock difference] with this player, or [] before the first pong. Outlives the
## link: their clock is still the same when the packets go through the server.
func best(id: String) -> Array:
	var l := pick(id)
	if l != null:
		return _quickest(l)
	for old in peers.get(id, []):
		if not old.samples.is_empty():
			return _quickest(old)
	return []


## Sends to everyone who has a direct link. True if that was everyone.
func cast(m: Dictionary) -> bool:
	var parts: Array = [m]
	if m.get("t") == "tr" and (m["c"] as Array).size() > CHUNK:
		parts = []
		for i in range(0, (m["c"] as Array).size(), CHUNK):
			var part := m.duplicate()
			part["c"] = (m["c"] as Array).slice(i, i + CHUNK)
			parts.append(part)
	var all := true
	for pl in net.players:
		var id := String(pl.get("id", ""))
		if id == net.you:
			continue
		for part in parts:
			if not to(id, part):
				all = false
	return all


## Sends to one player on their quickest link. False if there is none.
func to(id: String, m: Dictionary) -> bool:
	var l := pick(id)
	if l != null:
		_put(l, m)
	return l != null
