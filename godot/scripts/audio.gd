extends Node
## Audio manager (port of the web build's layered audio, simplified to Godot buses):
##   Master (compressor) <- Engine (5 recorded V8 loops cross-faded by revs/load, plus a rival bank)
##                       <- SFX (reverb: countdown voice 3-2-1-GO, recorded pedestrian scream,
##                               synthesised crash / scrape / jump / land / gear-shift / nitro / chime)
##                       <- Ambience (synthesised road rumble, tyre squeal, nitro jet loops)
## Loops/SFX are generated into AudioStreamWAV at startup — no extra asset files needed.

const ENGINE_LOOPS := [["idle.wav", 715.0], ["low.mp3", 1546.0], ["mid.mp3", 2735.0], ["high.mp3", 5355.0], ["top.mp3", 6475.0]]
const V8_IDLE := 740.0
const V8_REDLINE := 6400.0
const V8_GAIN := 0.46
const V8_RIVAL_GAIN := 1.1
const GROWL_RPMS := [1500, 2500, 3700, 5000, 6500] # nitro engine: the V8 + itself an octave down
const GROWL_GAIN := 0.8
const NITRO_LIFT_DB := 3.0 # the master compressor flattens GROWL_GAIN, so nitro loudness is set here, after it
const GEAR_TOPS := [30.0, 56.0, 85.0, 117.0, 153.0, 310.0]
const SR := 22050
const CRASH_DIR := "res://assets/audio/sfx/"
const CRASH_LIGHT_FILES := ["crash_light_1.wav", "crash_light_2.wav"]
const CRASH_MEDIUM_FILES := ["crash_medium_1.wav", "crash_medium_2.wav"]
const CRASH_HEAVY_FILES := ["crash_heavy_glass.wav", "crash_heavy_metal_1.wav", "crash_heavy_metal_2.wav", "crash_heavy_metal_3.wav"]
const SCRAPE_LOOP_FILE := "scrape_loop.wav"
const CRASH_LIGHT_MAX := 0.48 # power below this: light metal bump
const CRASH_MEDIUM_MAX := 0.88 # below this: medium crash; above: heavy (glass / loud metal)
const CRASH_MIN_GAP := 0.075 # seconds between crash triggers (pile-up rate limit)
const SCRAPE_CONTACT_HOLD := 0.20 # seconds after last scrape() call that contact counts as active

var muted := false
var _paused := false
var _v8_loops: Array = [] # [{player, rpm}]
var _v8_gain_db := 0.0
var _rival_loops: Array = []
var _layers := {} # name -> {player, cur}
var _sfx_pool: Array[AudioStreamPlayer] = []
var _voice_streams := {}
var _voice: AudioStreamPlayer
var _sfx := {} # name -> AudioStream
var _crash_clips := {"light": [], "medium": [], "heavy": []}
var _crash_players: Array[AudioStreamPlayer] = []
var _crash_last_key := ""
var last_crash_clip := "" # test/inspection: last chosen clip key (category:index)
var _crash_last_t := -99.0
var _scrape_stream: AudioStream
var _load_cur := 0.25
var _rev_cur := 0.0
var _boost_cur := 0.0
var _growl_loops: Array = [] # [{stream, rpm, player}]
var _surge := 0.0 # 1 when nitro kicks in, gone in about a second
var _boosting := false
var dry := false # dry road: no wet-tyre hiss (set by main)
var wet_now := 0.0 # 0..1, how much water the tyres are throwing right now (set by main)
var _splash_t := -9.0
var _splash_i := 0
var _scrape_player: AudioStreamPlayer
var _scrape_cur := 0.0
var _scrape_pitch := 1.0
var _scrape_speed := 0.0
var _scrape_last_call := -99.0
var _ped_stream: AudioStream
var _ped_last_t := -9.0
var _t := 0.0
var _master_idx := 0
var _comp: AudioEffectCompressor
var _engine_idx := 0
var _sfx_idx := 0
var _amb_idx := 0


var _horn := AudioStreamPlayer3D.new()


func _ready() -> void:
	name = "Audio"
	_setup_buses()
	_load_recordings()
	_load_crash_assets()
	_build_v8_banks()
	_build_layers()
	_build_sfx()
	_build_crash_and_scrape_players()
	_voice = AudioStreamPlayer.new()
	_voice.bus = "SFX"
	add_child(_voice)
	for i in 10:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_sfx_pool.append(p)


func _exit_tree() -> void:
	for c in get_children():
		if c is AudioStreamPlayer:
			(c as AudioStreamPlayer).stop()
			(c as AudioStreamPlayer).stream = null


func _setup_buses() -> void:
	_master_idx = AudioServer.get_bus_index("Master")
	var comp := AudioEffectCompressor.new()
	comp.threshold = -14.0
	comp.ratio = 4.5
	comp.attack_us = 5000.0
	comp.release_ms = 220.0
	AudioServer.add_bus_effect(_master_idx, comp)
	_comp = comp
	var names := ["Engine", "SFX", "Ambience"]
	for nm in names:
		var idx := AudioServer.get_bus_index(nm)
		if idx < 0:
			AudioServer.add_bus()
			idx = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, nm)
		AudioServer.set_bus_send(idx, "Master")
		if nm == "Engine":
			_engine_idx = idx
		elif nm == "SFX":
			_sfx_idx = idx
			var rev := AudioEffectReverb.new()
			rev.room_size = 0.35
			rev.damping = 0.6
			rev.wet = 0.09
			rev.dry = 1.0
			rev.spread = 0.8
			AudioServer.add_bus_effect(idx, rev)
			var lim := AudioEffectHardLimiter.new()
			lim.ceiling_db = -1.0
			lim.release = 0.08
			lim.pre_gain_db = 0.0
			AudioServer.add_bus_effect(idx, lim)
		else:
			_amb_idx = idx


func _load_music(path: String, loop: bool) -> AudioStream:
	var st := load(path) as AudioStream
	if st == null:
		return null
	if loop:
		if st is AudioStreamMP3:
			(st as AudioStreamMP3).loop = true
		elif st is AudioStreamOggVorbis:
			(st as AudioStreamOggVorbis).loop = true
		elif st is AudioStreamWAV:
			var w := st as AudioStreamWAV
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			# these files repeat their first 8 samples at the end: the mixer reads past loop_end, and
			# would find silence there (a tick on every loop)
			w.loop_end = int(round(w.get_length() * float(w.mix_rate))) - 8
	return st


func _load_recordings() -> void:
	for pair in ENGINE_LOOPS:
		var st := _load_music("res://assets/audio/engine/%s" % pair[0], true)
		_v8_loops.append({"stream": st, "rpm": pair[1]})
	for clip in ["three", "two", "one", "go"]:
		var st := _load_music("res://assets/audio/voice/%s.mp3" % clip, false)
		if st != null:
			_voice_streams[clip] = st
	_ped_stream = _load_music("res://assets/audio/sfx/infantry_dying.mp3", false)


func _load_crash_assets() -> void:
	_crash_clips = {"light": [], "medium": [], "heavy": []}
	for nm in CRASH_LIGHT_FILES:
		var st := load(CRASH_DIR + nm) as AudioStream
		if st != null:
			_crash_clips["light"].append(st)
	for nm in CRASH_MEDIUM_FILES:
		var st2 := load(CRASH_DIR + nm) as AudioStream
		if st2 != null:
			_crash_clips["medium"].append(st2)
	for nm in CRASH_HEAVY_FILES:
		var st3 := load(CRASH_DIR + nm) as AudioStream
		if st3 != null:
			_crash_clips["heavy"].append(st3)
	_scrape_stream = load(CRASH_DIR + SCRAPE_LOOP_FILE) as AudioStream
	if _scrape_stream is AudioStreamWAV:
		var w := _scrape_stream as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(round(w.get_length() * float(w.mix_rate)))


func _build_crash_and_scrape_players() -> void:
	for i in 3:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		p.volume_db = -80.0
		add_child(p)
		_crash_players.append(p)
	_scrape_player = AudioStreamPlayer.new()
	_scrape_player.bus = "SFX"
	_scrape_player.stream = _scrape_stream
	_scrape_player.volume_db = -80.0
	add_child(_scrape_player)


func _build_v8_banks() -> void:
	for bank in 2:
		var bus := "Engine"
		for i in _v8_loops.size():
			var lp: Dictionary = _v8_loops[i]
			var p := AudioStreamPlayer.new()
			p.bus = bus
			p.stream = lp.stream
			p.volume_db = -80.0
			add_child(p)
			if bank == 0:
				_v8_loops[i]["player"] = p
			else:
				_rival_loops.append({"player": p, "rpm": lp.rpm})
	for rpm in GROWL_RPMS:
		var st := _load_music("res://assets/audio/engine/growl_%d.wav" % rpm, true)
		var gp := AudioStreamPlayer.new()
		gp.bus = "Engine"
		gp.stream = st
		gp.volume_db = -80.0
		add_child(gp)
		gp.play()
		_growl_loops.append({"stream": st, "rpm": float(rpm), "player": gp})
	# start all loops (silent) so crossfades only touch volume/pitch
	for lp in _v8_loops:
		if lp.player.stream != null:
			(lp.player as AudioStreamPlayer).play()
	for lp in _rival_loops:
		if lp.player.stream != null:
			(lp.player as AudioStreamPlayer).play()


func _build_layers() -> void:
	_layers["road"] = _make_layer(_gen_noise_loop(1.2, "lowpass", 150.0, 0.0, 0.9))
	_layers["skid"] = _make_layer(_gen_noise_loop(1.0, "bandpass", 850.0, 1500.0, 0.6))
	var rush := load(CRASH_DIR + "nitro_loop.wav") as AudioStreamWAV
	rush.loop_mode = AudioStreamWAV.LOOP_FORWARD
	rush.loop_end = int(round(rush.get_length() * float(rush.mix_rate)))
	_layers["nitro"] = _make_layer(rush)
	var wet := load(CRASH_DIR + "wet_road_loop.wav") as AudioStreamWAV
	wet.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wet.loop_end = int(round(wet.get_length() * float(wet.mix_rate)))
	_layers["wet"] = _make_layer(wet)


func _make_layer(stream: AudioStream) -> Dictionary:
	var p := AudioStreamPlayer.new()
	p.bus = "Ambience"
	p.stream = stream
	p.volume_db = -80.0
	add_child(p)
	p.play()
	return {"player": p, "cur": 0.0}


# ============================================================ PCM synthesis

func _to_wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SR
	wav.stereo = false
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		var v := clampi(int(samples[i] * 32767.0), -32768, 32767)
		data.encode_s16(i * 2, v)
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = samples.size()
	return wav


func _gen_noise_loop(seconds: float, mode: String, f1: float, f2: float, smooth: float) -> AudioStreamWAV:
	var n := int(seconds * SR)
	var out := PackedFloat32Array()
	out.resize(n)
	# filters: one-pole LP/HP; bandpass = HP then LP
	var lp_a := 1.0 - exp(-TAU * minf(f2 if mode == "bandpass" else f1, SR * 0.45) / SR) if (mode == "lowpass" or mode == "bandpass") else 0.0
	var hp_a := 1.0 - exp(-TAU * f1 / SR) if (mode == "bandpass" or mode == "highpass") else 0.0
	var lp_y := 0.0
	var hp_y := 0.0
	var peak := 0.0
	for i in n:
		var x := randf_range(-1.0, 1.0)
		if mode == "bandpass" or mode == "highpass":
			hp_y += hp_a * (x - hp_y)
			x = x - hp_y
		if mode == "lowpass" or mode == "bandpass":
			lp_y += lp_a * (x - lp_y)
			x = lp_y
		out[i] = x
		peak = maxf(peak, absf(x))
	if peak > 0.0001:
		for i in n:
			out[i] = clampf(out[i] / peak * 0.7, -1.0, 1.0)
	# crossfade the ends so the loop seam is inaudible
	var fade := int(0.06 * SR)
	for i in fade:
		var w := float(i) / float(fade)
		out[i] = out[i] * w + out[n - fade + i] * (1.0 - w)
	var wav := _to_wav(out, true)
	wav.loop_end = n - fade # the tail is already blended into the start; playing it again made a tick
	return wav


func _gen_sfx(seconds: float, kind: String) -> AudioStreamWAV:
	var n := int(seconds * SR)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp1 := 0.0
	var lp2 := 0.0
	var lp_a1 := 1.0 - exp(-TAU * 450.0 / SR)
	var lp_a2 := 1.0 - exp(-TAU * 2400.0 / SR)
	for i in n:
		var t := float(i) / float(SR)
		var u := float(i) / float(n)
		var x := randf_range(-1.0, 1.0)
		var v := 0.0
		match kind:
			"land":
				lp1 += lp_a1 * (x - lp1)
				v = lp1 * 1.6 * exp(-t * 16.0) + sin(TAU * 72.0 * t) * 0.6 * exp(-t * 15.0)
			"jump":
				var a := 1.0 - exp(-TAU * (450.0 + 1300.0 * u) / SR)
				lp2 += a * (x - lp2)
				v = lp2 * 1.1 * sin(PI * u)
			"chime":
				v = sin(TAU * 880.0 * t) * 0.5 * exp(-t * 7.0) + sin(TAU * 1320.0 * t) * 0.35 * exp(-t * 9.0) + sin(TAU * 1760.0 * t) * 0.2 * exp(-t * 12.0)
			"beep":
				v = sin(TAU * 520.0 * t) * 0.5 * (1.0 - u) * (1.0 - u)
			"horn": # two reeds, a little rough
				for f in [392.0, 494.0]:
					v += (0.25 if fmod(f * t, 1.0) < 0.45 else -0.25)
				lp2 += lp_a2 * (v - lp2)
				v = lp2 * minf(1.0, minf(t * 60.0, (seconds - t) * 30.0)) * (0.0 if u > 0.36 and u < 0.48 else 1.0)
			"finish":
				var chord := [261.6, 329.6, 392.0, 523.3]
				v = 0.0
				for c in chord:
					v += sin(TAU * c * t) * 0.22 * exp(-t * 2.6)
				v += sin(TAU * 1046.5 * t) * 0.18 * exp(-t * 3.4)
			_:
				v = x * exp(-t * 10.0)
		out[i] = clampf(v * 0.8, -1.0, 1.0)
	return _to_wav(out, false)


func _build_sfx() -> void:
	# crash and scrape are recorded clips (see _load_crash_assets / crash / scrape)
	_sfx["land"] = _gen_sfx(0.24, "land")
	_sfx["jump"] = _gen_sfx(0.26, "jump")
	_sfx["nitro_burst"] = load(CRASH_DIR + "nitro_burst.wav")
	_sfx["nitro_gas"] = load(CRASH_DIR + "nitro_gas.wav")
	_sfx["nitro_end"] = load(CRASH_DIR + "nitro_end.wav")
	for i in 3:
		_sfx["splash_%d" % i] = load(CRASH_DIR + "splash_%d.wav" % (i + 1))
	_sfx["gear"] = load(CRASH_DIR + "gear_clunk.wav")
	_sfx["chime"] = _gen_sfx(0.5, "chime")
	_sfx["beep"] = _gen_sfx(0.25, "beep")
	_sfx["finish"] = _gen_sfx(1.4, "finish")
	_horn.stream = _gen_sfx(0.62, "horn")
	_horn.bus = "SFX"
	_horn.unit_size = 22.0
	_horn.max_distance = 260.0
	add_child(_horn)


# ============================================================ playback helpers

func _play_stream(st: AudioStream, db: float, pitch: float = 1.0, bus := "SFX") -> void:
	if st == null:
		return
	for p in _sfx_pool:
		if not p.playing:
			p.bus = bus
			p.stream = st
			p.volume_db = db
			p.pitch_scale = pitch
			p.play()
			return
	var p0 := _sfx_pool[0]
	p0.bus = bus
	p0.stream = st
	p0.volume_db = db
	p0.pitch_scale = pitch
	p0.play()


func _play_voice(clip: String, fallback: String, db: float) -> void:
	if _voice_streams.has(clip):
		_voice.stream = _voice_streams[clip]
		_voice.volume_db = db
		_voice.pitch_scale = 1.0
		_voice.play()
	elif _sfx.has(fallback):
		_play_stream(_sfx[fallback], db, 1.0)


func countdown(n: int) -> void:
	var clip := "three" if n >= 3 else ("two" if n == 2 else "one")
	_play_voice(clip, "beep", -3.0)


func go() -> void:
	_play_voice("go", "chime", -1.0)


func jump() -> void:
	_play_stream(_sfx["jump"], -8.0, randf_range(0.95, 1.05))
	_play_stream(_sfx["nitro_burst"], -7.0, randf_range(1.35, 1.45)) # thrusters: the nitro burst, lighter


func land(impact: float) -> void:
	var k := clampf(impact / 12.0, 0.3, 1.2)
	_play_stream(_sfx["land"], linear_to_db(clampf(0.35 + 0.55 * k, 0.05, 1.0)), randf_range(0.92, 1.05))


## The gear change is carried by the engine note itself (see update); this is only the quiet
## mechanical clunk of the gear going in.
func shift_engage(up: bool, _gear: int) -> void:
	_play_stream(_sfx["gear"], -11.0 if up else -13.0, randf_range(0.92, 1.0) if up else randf_range(1.02, 1.1))


## A wheel hits a puddle: k 0..1 from depth and speed.
func splash(k: float) -> void:
	if _t - _splash_t < 0.14:
		return
	_splash_t = _t
	_splash_i = (_splash_i + randi_range(1, 2)) % 3 # never the same clip twice in a row
	_play_stream(_sfx["splash_%d" % _splash_i], linear_to_db(clampf(0.25 + 0.65 * k, 0.05, 0.9)), randf_range(0.9, 1.1))


func crash(power: float) -> void:
	power = clampf(power, 0.0, 1.4)
	if _t - _crash_last_t < CRASH_MIN_GAP:
		return
	_crash_last_t = _t
	var cat := "light" if power < CRASH_LIGHT_MAX else ("medium" if power < CRASH_MEDIUM_MAX else "heavy")
	var clips: Array = _crash_clips[cat]
	if clips.is_empty():
		return
	var pick := int(floor(randf() * float(clips.size()))) % clips.size()
	var key := "%s:%d" % [cat, pick]
	var tries := 0
	while key == _crash_last_key and tries < 16:
		pick = (pick + 1) % clips.size()
		key = "%s:%d" % [cat, pick]
		tries += 1
	_crash_last_key = key
	last_crash_clip = key
	var player: AudioStreamPlayer = null
	for p in _crash_players:
		if not p.playing:
			player = p
			break
	if player == null:
		return
	var gain := clampf(0.22 + 0.62 * power, 0.18, 0.95)
	var db := linear_to_db(gain) + randf_range(-0.6, 0.6)
	player.stream = clips[pick]
	player.volume_db = db
	player.pitch_scale = randf_range(0.94, 1.06)
	player.play()


func scrape(speed: float) -> void:
	# one looping scrape player, updated in update() (fade in/out follows contact; pitch/gain speed)
	_scrape_last_call = _t
	_scrape_speed = maxf(speed, 0.0)
	if _scrape_player != null and _scrape_stream != null and not _scrape_player.playing:
		_scrape_player.stream = _scrape_stream
		_scrape_player.play()


func _update_scrape(delta: float) -> void:
	if _scrape_player == null:
		return
	var contact := (_t - _scrape_last_call) < SCRAPE_CONTACT_HOLD
	var target := 0.0
	var pitch_target := 1.0
	if contact:
		var sp := clampf(_scrape_speed / 16.0, 0.0, 1.3)
		target = clampf(0.16 + 0.52 * sp, 0.16, 0.72)
		pitch_target = clampf(0.85 + 0.36 * sp, 0.85, 1.35)
	var rate := 18.0 if target > _scrape_cur else 7.0
	_scrape_cur += (target - _scrape_cur) * (1.0 - exp(-rate * delta))
	_scrape_pitch += (pitch_target - _scrape_pitch) * (1.0 - exp(-10.0 * delta))
	if _scrape_cur < 0.002 and target <= 0.0:
		_scrape_cur = 0.0
		if _scrape_player.playing:
			_scrape_player.stop()
		_scrape_player.volume_db = -80.0
		return
	if not _scrape_player.playing and _scrape_stream != null:
		_scrape_player.stream = _scrape_stream
		_scrape_player.play()
	_scrape_player.volume_db = linear_to_db(clampf(_scrape_cur, 0.0005, 1.0))
	_scrape_player.pitch_scale = _scrape_pitch


func chime() -> void:
	_play_stream(_sfx["chime"], -9.0, 1.0)


func finish() -> void:
	_play_stream(_sfx["finish"], -5.0, 1.0)


## A car coming at us hoots from where it is; one voice is enough.
func horn(from: Node3D, big: bool) -> void:
	_horn.global_position = from.global_position
	_horn.pitch_scale = 0.62 if big else randf_range(0.94, 1.08)
	_horn.play()


func ped_hit(vol: float = 1.0, speed: float = 20.0) -> void:
	if _ped_stream != null:
		if _t - _ped_last_t < 0.1:
			return
		_ped_last_t = _t
		_play_stream(_ped_stream, linear_to_db(clampf((0.55 + 0.25 * clampf(speed / 28.0, 0.0, 1.0)) * vol, 0.05, 1.0)), randf_range(0.94, 1.06))
	else:
		_play_stream(_sfx["land"], -8.0, 1.3)


func toggle_mute() -> void:
	muted = not muted
	AudioServer.set_bus_mute(_master_idx, muted or _paused)


func set_paused(p: bool) -> void:
	_paused = p
	AudioServer.set_bus_mute(_master_idx, muted or _paused)
	if p:
		_scrape_cur = 0.0
		_scrape_last_call = -99.0
		if _scrape_player != null:
			_scrape_player.stop()
			_scrape_player.volume_db = -80.0


func _set_layer(key: String, gain: float, pitch: float = 1.0) -> void:
	var L: Dictionary = _layers[key]
	var cur: float = L.cur
	if absf(cur - gain) > 0.002:
		cur = cur + (gain - cur) * 0.18
		L.cur = cur
	var p: AudioStreamPlayer = L.player
	if cur > 0.004:
		p.volume_db = linear_to_db(clampf(cur, 0.0005, 1.5))
		p.pitch_scale = pitch
	elif p.volume_db > -70.0:
		p.volume_db = -80.0


# ============================================================ per-frame update

func update(dt: float, car: RigidBody3D, throttle: float, boosting: bool, rivals, race_state: String) -> void:
	_t += dt
	_update_scrape(dt)
	var kmh := absf(car.v_f) * 3.6
	# gear changes: the throttle eases off for an upshift and blips for a downshift, and the revs
	# glide to the next gear instead of jumping there
	var load_to: float = 1.0 if (throttle > 0.0 or boosting) else 0.25
	if car.shifting:
		load_to = 0.30 if car.shift_dir > 0 else 0.75
	_load_cur = lerpf(_load_cur, load_to, 1.0 - exp(-22.0 * dt))
	var load := _load_cur
	# the rev counter falls to idle on every upshift; a real engine only drops to the next gear's revs
	var gear := maxi(car.gear, 1)
	var rev: float = 0.95 * kmh / GEAR_TOPS[clampi(gear, 1, 6) - 1] + (0.12 if (kmh < 8.0 and load >= 0.99) else 0.0)
	rev = clampf(rev, 0.0, 1.05)
	_rev_cur = lerpf(_rev_cur, rev, 1.0 - exp(-13.0 * dt))
	# nitro: the engine itself pulls harder. The normal V8 fades into a deeper growl, which revs
	# higher and surges as it kicks in, with a quiet hiss of gas on top
	if boosting != _boosting:
		_boosting = boosting
		_play_stream(_sfx["nitro_gas" if boosting else "nitro_end"], -9.0 if boosting else -12.0, randf_range(0.97, 1.03))
		if boosting:
			_surge = 1.0
	_surge *= exp(-dt / 0.5)
	_set_layer("nitro", 0.35 if boosting else 0.0, 1.0)
	_boost_cur = lerpf(_boost_cur, 1.0 if boosting else 0.0, 1.0 - exp(-(9.0 if boosting else 4.0) * dt))
	_comp.gain = NITRO_LIFT_DB * _boost_cur
	var kick := _surge * _boost_cur
	var boost_rev := _rev_cur + 0.13 * _boost_cur + 0.07 * kick
	_drive_bank(_v8_loops, boost_rev, load, V8_GAIN * (1.0 - _boost_cur), true)
	_drive_bank(_growl_loops, boost_rev, load, GROWL_GAIN * _boost_cur * (1.0 + 0.35 * kick), true)
	# rival bank: nearest rival within ~38 m
	var rival_rev := 0.0
	var rival_load := 0.25
	var rival_gain := 0.0
	if rivals != null and rivals.active and race_state != "countdown":
		var best_d := 1.0e9
		for a in rivals.rivals:
			var ds: float = absf(a.s - car.road_s)
			if ds < best_d:
				best_d = ds
				var g := maxi(a.gear, 1)
				rival_rev = clampf(0.95 * a.speed * 3.6 / GEAR_TOPS[clampi(g, 1, 6) - 1], 0.0, 1.05)
				rival_load = clampf(a.load, 0.1, 1.0)
				rival_gain = V8_GAIN * V8_RIVAL_GAIN * pow(clampf(1.0 - best_d / 38.0, 0.0, 1.0), 1.4)
	if rival_gain > 0.002:
		_drive_bank(_rival_loops, rival_rev, rival_load, rival_gain, false)
	else:
		for lp in _rival_loops:
			if (lp.player as AudioStreamPlayer).volume_db > -70.0:
				(lp.player as AudioStreamPlayer).volume_db = -80.0
	# continuous layers
	var sp := clampf(kmh / 190.0, 0.0, 1.2)
	# tyres on wet asphalt, louder in standing water
	_set_layer("wet", (0.30 * pow(clampf(kmh / 150.0, 0.0, 1.1), 1.4) + 0.22 * wet_now) if car.grounded and not dry else 0.0, 0.88 + 0.22 * sp)
	_set_layer("road", 0.1 * minf(1.0, sp * 2.0), 1.0 + 0.3 * sp)
	var slip: float = absf(car.v_lat_left)
	var skid: float = 0.0
	if car.grounded:
		skid = clampf((slip - 2.0) / 8.0, 0.2, 1.0) if (car.in_handbrake and kmh > 10.0) or slip > 3.0 else 0.0
		if car.in_handbrake and kmh > 10.0 and slip <= 3.0:
			skid = 0.35
	_set_layer("skid", skid * 0.5, 0.9 + 0.25 * clampf(slip / 8.0, 0.0, 1.0))


func _drive_bank(loops: Array, rev: float, load: float, gain: float, _is_player: bool) -> void:
	var rpm := V8_IDLE + (V8_REDLINE - V8_IDLE) * rev
	var sum_gain: float = (0.45 + 0.55 * load) * (0.8 + 0.4 * rev) * gain
	var n := loops.size()
	for i in n:
		var lp: Dictionary = loops[i]
		var rec: float = lp.rpm
		var nb_rpm := 0.0
		if rpm < rec:
			if i > 0:
				nb_rpm = float(loops[i - 1].rpm)
		else:
			if i < n - 1:
				nb_rpm = float(loops[i + 1].rpm)
		var w := 1.0
		if nb_rpm > 0.0:
			w = clampf((log(rpm / nb_rpm) / log(rec / nb_rpm) - 0.3) / 0.4, 0.0, 1.0)
		var vol: float = sin(w * PI * 0.5) * sum_gain
		var p: AudioStreamPlayer = lp.player
		if p.stream == null:
			continue
		p.volume_db = linear_to_db(clampf(vol, 0.0005, 1.2)) if vol > 0.001 else -80.0
		p.pitch_scale = clampf(rpm / rec, 0.5, 2.2)
