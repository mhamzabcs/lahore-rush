extends RefCounted
## Direct links between the browsers in a room (WebRTC), set up through the relay. Only the constant
## streams go this way: car states and the host's traffic, unordered and never resent, so a lost packet
## does not hold up the next one. Whoever has no working link keeps getting them through the relay.

# to find a direct route; the server may send its own list, with a relay for networks that block direct links
const STUN := [{"urls": ["stun:stun.cloudflare.com:3478", "stun:stun.l.google.com:19302"]}]
const PING_EVERY := 0.5
const DEAD_AFTER := 2.0 # an open channel can hide a dead link: no pong for this long = use the relay
const CHUNK := 25 # vehicles per packet, about 1 KB: a big unreliable message is lost if any piece is

var net # scripts/net.gd
var enabled := OS.has_feature("web") # desktop Godot has no WebRTC without a plugin
var ice: Array = STUN
var peers := {} # player id -> Peer


class Peer:
	var id := ""
	var pc: WebRTCPeerConnection
	var ch: WebRTCDataChannel
	var ping_t := 0.0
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
				_open(id, int(you.substr(1)) < int(id.substr(1)))
	for id in peers.keys():
		if not here.has(id):
			_drop(id)


func close_all() -> void:
	for id in peers.keys():
		_drop(id)


func _drop(id: String) -> void:
	peers[id].pc.close()
	peers.erase(id)


func _open(id: String, offer: bool) -> void:
	var p := Peer.new()
	p.id = id
	p.pc = WebRTCPeerConnection.new()
	if p.pc.initialize({"iceServers": ice}) != OK:
		return
	p.pc.session_description_created.connect(_on_local_sdp.bind(id))
	p.pc.ice_candidate_created.connect(_on_local_ice.bind(id))
	p.ch = p.pc.create_data_channel("fast", {"negotiated": true, "id": 1, "ordered": false, "maxRetransmits": 0})
	if p.ch == null:
		p.pc.close()
		return
	p.ch.write_mode = WebRTCDataChannel.WRITE_MODE_TEXT
	peers[id] = p
	if offer:
		p.pc.create_offer()


func _on_local_sdp(type: String, sdp: String, id: String) -> void:
	if peers.has(id):
		peers[id].pc.set_local_description(type, sdp)
		net.send({"t": "rtc", "to": id, "type": type, "sdp": sdp})


func _on_local_ice(media: String, index: int, cand: String, id: String) -> void:
	net.send({"t": "rtc", "to": id, "media": media, "index": index, "cand": cand})


## Set-up message from another player, through the relay.
func on_signal(m: Dictionary) -> void:
	var p: Peer = peers.get(String(m.get("id", "")))
	if p == null:
		return
	if m.has("sdp"):
		p.pc.set_remote_description(String(m.get("type", "")), String(m["sdp"]))
	elif m.has("cand"):
		p.pc.add_ice_candidate(String(m.get("media", "")), int(m.get("index", 0)), String(m["cand"]))


func poll(dt: float) -> void:
	for id in peers.keys():
		var p: Peer = peers.get(id)
		if p == null:
			continue
		p.pc.poll()
		if p.ch.get_ready_state() != WebRTCDataChannel.STATE_OPEN:
			continue
		p.ping_t -= dt
		if p.ping_t <= 0.0:
			p.ping_t = PING_EVERY
			_put(p, {"t": "dp", "a": net._now()})
		while p.ch.get_available_packet_count() > 0:
			var m = JSON.parse_string(p.ch.get_packet().get_string_from_utf8())
			if m is Dictionary:
				_on_packet(p, m)


func _on_packet(p: Peer, m: Dictionary) -> void:
	var now: float = net._now()
	var t := String(m.get("t", ""))
	if t == "dp":
		_put(p, {"t": "dq", "a": m.get("a", 0.0), "at": now})
	elif t == "dq":
		var trip := maxf(0.0, now - float(m.get("a", 0.0)))
		p.pong_at = now
		p.samples.append([trip, float(m.get("at", 0.0)) + trip * 0.5 - now])
		if p.samples.size() > 10:
			p.samples.pop_front()
	elif t == "s" or (t == "tr" and p.id == net.host): # nobody checked these on the way: only what we expect
		m["id"] = p.id
		net._on_msg(m, now)


func _put(p: Peer, m: Dictionary) -> void:
	p.ch.put_packet(JSON.stringify(m).to_utf8_buffer())


func live(id: String) -> bool:
	var p: Peer = peers.get(id)
	return p != null and p.ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN and net._now() - p.pong_at < DEAD_AFTER


## Quickest recent [round trip, clock difference] with this player, or [] before the first pong.
func best(id: String) -> Array:
	var p: Peer = peers.get(id)
	var out: Array = []
	if p != null:
		for s in p.samples:
			if out.is_empty() or s[0] < out[0]:
				out = s
	return out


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
		if live(id):
			for part in parts:
				_put(peers[id], part)
		else:
			all = false
	return all
