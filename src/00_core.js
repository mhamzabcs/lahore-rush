/* Interpret every hex colour as sRGB (same as our canvas textures) */
if (THREE.ColorManagement) THREE.ColorManagement.legacyMode = false;

/* ---------- core helpers ---------- */
const $ = (id) => document.getElementById(id);
/* phone / tablet detection: drives touch controls and the lighter mobile render path */
const IS_TOUCH = ((navigator.maxTouchPoints || 0) > 0) && (matchMedia('(pointer: coarse)').matches || 'ontouchstart' in window);
const IS_MOBILE = IS_TOUCH || /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent || '');
if (IS_MOBILE) document.body.classList.add('touch');
const clamp = (v, a, b) => (v < a ? a : v > b ? b : v);
const lerp = (a, b, t) => a + (b - a) * t;
const damp = (a, b, k, dt) => a + (b - a) * (1 - Math.exp(-k * dt));
const rand = (a = 1, b) => (b === undefined ? Math.random() * a : a + Math.random() * (b - a));
const randInt = (a, b) => Math.floor(a + Math.random() * (b - a + 1));
const pick = (arr) => arr[Math.floor(Math.random() * arr.length)];
const KMH = 3.6;
const TAU = Math.PI * 2;

function wrapAngle(a) {
  while (a > Math.PI) a -= TAU;
  while (a < -Math.PI) a += TAU;
  return a;
}
function dampAngle(a, b, k, dt) {
  return a + wrapAngle(b - a) * (1 - Math.exp(-k * dt));
}

/* deterministic RNG for world generation */
function mulberry32(seed) {
  let t = seed >>> 0;
  return function () {
    t += 0x6d2b79f5;
    let r = Math.imul(t ^ (t >>> 15), 1 | t);
    r ^= r + Math.imul(r ^ (r >>> 7), 61 | r);
    return ((r ^ (r >>> 14)) >>> 0) / 4294967296;
  };
}

/* canvas helpers */
function makeCanvas(w, h) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  return [c, c.getContext('2d')];
}
function canvasTex(w, h, draw, opts = {}) {
  const [c, g] = makeCanvas(w, h);
  draw(g, w, h);
  const t = new THREE.CanvasTexture(c);
  t.encoding = THREE.sRGBEncoding;
  t.anisotropy = opts.aniso !== undefined ? opts.aniso : 4;
  if (opts.repeat) { t.wrapS = THREE.RepeatWrapping; t.wrapT = THREE.RepeatWrapping; }
  return t;
}
function rr(g, x, y, w, h, r) {
  r = Math.max(0, Math.min(r, w / 2, h / 2));
  g.beginPath();
  g.moveTo(x + r, y);
  g.arcTo(x + w, y, x + w, y + h, r);
  g.arcTo(x + w, y + h, x, y + h, r);
  g.arcTo(x, y + h, x, y, r);
  g.arcTo(x, y, x + w, y, r);
  g.closePath();
}
function font(g, px, weight = '900', family = '"Arial Narrow", "Arial", Impact, sans-serif', style = '') {
  g.font = `${style} ${weight} ${px}px ${family}`;
}
function drawTextFit(g, text, x, y, maxW, fill, align = 'center', base = 'middle', stroke = null) {
  g.save();
  const w = g.measureText(text).width || 1;
  const sc = w > maxW ? maxW / w : 1;
  g.translate(x, y);
  g.scale(sc, 1);
  g.textAlign = align; g.textBaseline = base;
  if (stroke) { g.lineWidth = stroke.w; g.strokeStyle = stroke.c; g.lineJoin = 'round'; g.strokeText(text, 0, 0); }
  g.fillStyle = fill;
  g.fillText(text, 0, 0);
  g.restore();
}
function fmtTime(t) {
  if (t == null || !isFinite(t)) return '--:--.--';
  const m = Math.floor(t / 60);
  const s = Math.floor(t % 60);
  const c = Math.floor((t * 100) % 100);
  return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}.${String(c).padStart(2, '0')}`;
}
function ordinal(n) {
  const s = ['th', 'st', 'nd', 'rd'], v = n % 100;
  return n + (s[(v - 20) % 10] || s[v] || s[0]);
}

/* ---------- input ---------- */
const input = {
  keys: Object.create(null),
  hits: Object.create(null),
  init() {
    addEventListener('keydown', (e) => {
      const c = e.code;
      if (['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Space', 'Tab'].includes(c)) e.preventDefault();
      this.press(c);
    });
    addEventListener('keyup', (e) => { this.release(e.code); });
    addEventListener('blur', () => { this.releaseAll(); });
    document.addEventListener('visibilitychange', () => { if (document.hidden) this.releaseAll(); });
  },
  press(code) { if (!this.keys[code]) this.hits[code] = true; this.keys[code] = true; },
  release(code) { this.keys[code] = false; },
  releaseAll() { this.keys = Object.create(null); },
  down(...codes) { for (const c of codes) if (this.keys[c]) return true; return false; },
  hit(code) { if (this.hits[code]) { this.hits[code] = false; return true; } return false; },
  clearHits() { this.hits = Object.create(null); },
};

/* =========================================================
   AUDIO v2 — layered WebAudio synthesis plus recordings: the racers' V8 (assets/engine) and the
   female countdown voice (assets/voice): master bus (compressor → gain) + generated street reverb,
   physics-driven engine / road / wind / skid / nitro layers, 3D-ish surround traffic voices,
   distant truck horns, and noise/bell-based SFX instead of single-oscillator blips.
   ========================================================= */
// the racers' engine: Mustang V8 loops cut by tools/build_engine.py. [clip, revs it was recorded at, loop seconds]
const ENGINE_LOOPS = [['idle', 715, 4.70488], ['low', 1546, 2.51866], ['mid', 2735, 4.99563], ['high', 5355, 1.34516], ['top', 6475, 1.41494]];
const V8 = { idle: 740, redline: 6400, grit: 0.45, gain: 0.48, rival: 1.3 }; // grit = overtones for small speakers; rival = a rival's level right beside you
// countdown 3-2-1 and the GO! that starts the race: a recorded female voice cut by tools/build_voice.py
const VOICE_CLIPS = { 3: 'three', 2: 'two', 1: 'one', go: 'go' };

const audio = {
  ctx: null, master: null, comp: null, dry: null, revIn: null, noiseBuf: null,
  muted: false, started: false,
  voice: null, voiceReady: null, voiceFailed: false, voiceSeq: 0,
  sfx: null, sfxReady: null, sfxFailed: false, pedCryT: -9,
  eng: null, v8: null, road: null, tyre: null, wind: null, skid: null, boost: null, amb: null,
  voices: [], hornT: 5,

  init() {
    if (this.ctx) return;
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    try {
      const ctx = this.ctx = new AC();
      // ---- master chain: everything → compressor → master gain → speakers
      const comp = this.comp = ctx.createDynamicsCompressor();
      comp.threshold.value = -16; comp.knee.value = 22; comp.ratio.value = 4.5; comp.attack.value = 0.005; comp.release.value = 0.22;
      const master = this.master = ctx.createGain(); master.gain.value = this.muted ? 0 : 0.85;
      comp.connect(master); master.connect(ctx.destination);
      // ---- "street canyon" convolution reverb from a generated noise-decay impulse response
      const rev = ctx.createConvolver();
      const irLen = Math.floor(ctx.sampleRate * 1.9), ir = ctx.createBuffer(2, irLen, ctx.sampleRate);
      for (let ch = 0; ch < 2; ch++) {
        const d = ir.getChannelData(ch); let lp = 0;
        for (let k = 0; k < irLen; k++) {
          const tt = k / irLen;
          lp += ((Math.random() * 2 - 1) - lp) * (0.42 - 0.3 * tt); // darker as it decays
          d[k] = lp * Math.pow(1 - tt, 2.4) * (1 - 0.4 * tt);
        }
      }
      rev.buffer = ir;
      const revOut = ctx.createGain(); revOut.gain.value = 0.9;
      rev.connect(revOut); revOut.connect(comp);
      this.revIn = rev;
      this.dry = ctx.createGain(); this.dry.gain.value = 1; this.dry.connect(comp);
      // ---- shared noise buffer (2 s white noise)
      const nb = ctx.createBuffer(1, ctx.sampleRate * 2, ctx.sampleRate);
      const nd = nb.getChannelData(0);
      for (let k = 0; k < nd.length; k++) nd[k] = Math.random() * 2 - 1;
      this.noiseBuf = nb;
      // ---- continuous player layers + surround voices
      this.buildPlayerLayers();
      for (let vi = 0; vi < 4; vi++) this.voices.push(this.makeVoice());
      this.started = true;
      this.loadV8().catch((err) => console.warn('engine clips failed to load, keeping the synth motor', err));
      this.voiceReady = this.loadVoice().catch((err) => { this.voiceFailed = true; console.warn('countdown voice clips failed to load, keeping the synth countdown', err); });
      this.sfxReady = this.loadSfx().catch((err) => { this.sfxFailed = true; console.warn('sfx clips failed to load, keeping the synth pedestrian thud', err); });
    } catch (err) { console.warn('audio init failed', err); this.started = false; }
  },

  /* ---------- the recorded V8: one for the player, one per surround voice for rivals ---------- */
  async loadV8() {
    const ctx = this.ctx;
    const bufs = await Promise.all(ENGINE_LOOPS.map(([n]) => ctx.decodeAudioData(Uint8Array.from(atob(ENGINE_MP3[n]), (c) => c.charCodeAt(0)).buffer)));
    this.v8 = this.makeV8(bufs, this.dry);
    for (const vc of this.voices) vc.v8 = this.makeV8(bufs, vc.vg);
  },
  /* ---------- the recorded race voice: 3, 2, 1 and GO!, decoded once ---------- */
  async loadVoice() {
    const ctx = this.ctx, keys = Object.keys(VOICE_CLIPS).filter((n) => VOICE_MP3[VOICE_CLIPS[n]]); // skip clips not in assets/voice yet, e.g. go
    const bufs = await Promise.all(keys.map((n) => ctx.decodeAudioData(Uint8Array.from(atob(VOICE_MP3[VOICE_CLIPS[n]]), (c) => c.charCodeAt(0)).buffer)));
    this.voice = {};
    keys.forEach((n, i) => { this.voice[n] = bufs[i]; });
  },
  /* ---------- recorded sound effects (assets/sfx): the infantry scream for run-over pedestrians, decoded once ---------- */
  async loadSfx() {
    const ctx = this.ctx, keys = Object.keys(SFX_MP3);
    const bufs = await Promise.all(keys.map((n) => ctx.decodeAudioData(Uint8Array.from(atob(SFX_MP3[n]), (c) => c.charCodeAt(0)).buffer)));
    this.sfx = {};
    keys.forEach((n, i) => { this.sfx[n] = bufs[i]; });
  },
  makeV8(bufs, to) {
    const ctx = this.ctx, sum = ctx.createGain(); sum.gain.value = 0;
    const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.Q.value = 0.5; lp.frequency.value = 500;
    const g = ctx.createGain(); g.gain.value = 0;
    // grit: a lopsided soft clip of the engine itself, without its bass, mixed back in
    const pre = ctx.createGain(); pre.gain.value = 4 / 3;
    const clip = ctx.createWaveShaper(); clip.oversample = '2x';
    clip.curve = Float32Array.from({ length: 2049 }, (_, i) => Math.tanh((i - 1024) / 1024 * 3 + 0.25) - Math.tanh(0.25));
    const hp = ctx.createBiquadFilter(); hp.type = 'highpass'; hp.frequency.value = 110;
    const grit = ctx.createGain(); grit.gain.value = 0;
    sum.connect(lp); sum.connect(pre); pre.connect(clip); clip.connect(hp); hp.connect(grit); grit.connect(lp); lp.connect(g); g.connect(to);
    const loops = ENGINE_LOOPS.map(([, rpm, len], i) => {
      const src = ctx.createBufferSource(), lg = ctx.createGain(); lg.gain.value = 0;
      src.buffer = bufs[i]; src.loop = true; src.loopStart = 0.1; src.loopEnd = 0.1 + len;
      src.connect(lg); lg.connect(sum); src.start(0, 0.1 + Math.random() * len);
      return { rate: src.playbackRate, g: lg.gain, rpm };
    });
    return { loops, sum, lp, grit, g };
  },
  /* rev, load: 0..1 */
  updateV8(v8, rev, load, gain) {
    const t = this.ctx.currentTime, set = (p, v) => p.setTargetAtTime(v, t, 0.08), { loops, sum, lp, grit, g } = v8;
    const rpm = V8.idle + (V8.redline - V8.idle) * rev;
    loops.forEach((l, i) => { // each clip plays alone near its own revs and fades to its neighbour over the middle of the gap
      const nb = rpm < l.rpm ? loops[i - 1] : loops[i + 1];
      const w = nb ? clamp((Math.log(rpm / nb.rpm) / Math.log(l.rpm / nb.rpm) - 0.3) / 0.4, 0, 1) : 1;
      set(l.g, Math.sin(w * Math.PI / 2)); set(l.rate, rpm / l.rpm);
    });
    set(lp.frequency, 500 + load * 4500 + rev * 1200);
    set(sum.gain, (0.45 + 0.55 * load) * (0.8 + 0.4 * rev));
    set(grit.gain, V8.grit * (0.12 + 0.2 * load));
    set(g.gain, gain);
  },

  /* ---------- routing helpers ---------- */
  out(node, wet) {
    node.connect(this.dry);
    if (wet > 0) { const g = this.ctx.createGain(); g.gain.value = wet; node.connect(g); g.connect(this.revIn); }
  },
  _panNode(pan) {
    const ctx = this.ctx;
    if (!ctx.createStereoPanner) return null;
    const p = ctx.createStereoPanner(); p.pan.value = clamp(pan || 0, -1, 1); return p;
  },
  _route(node, wet, pan) {
    const p = this._panNode(pan);
    if (p) { node.connect(p); this.out(p, wet); } else this.out(node, wet);
  },
  loopNoise() { const s = this.ctx.createBufferSource(); s.buffer = this.noiseBuf; s.loop = true; s.start(0, Math.random() * 2); return s; },

  /* ---------- continuous player layers ---------- */
  buildPlayerLayers() {
    const ctx = this.ctx, t0 = ctx.currentTime;
    // synth motor, only heard if the V8 can't load: detuned saw + harmonic triangle + sub "inverter" hum through a tracking lowpass
    {
      const g = ctx.createGain(); g.gain.value = 0;
      const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 400; lp.Q.value = 1.6;
      const o1 = ctx.createOscillator(); o1.type = 'sawtooth'; o1.frequency.value = 80;
      const o2 = ctx.createOscillator(); o2.type = 'triangle'; o2.frequency.value = 160;
      const o3 = ctx.createOscillator(); o3.type = 'sine'; o3.frequency.value = 40;
      const g1 = ctx.createGain(); g1.gain.value = 0.3;
      const g2 = ctx.createGain(); g2.gain.value = 0.22;
      const g3 = ctx.createGain(); g3.gain.value = 0.5;
      o1.connect(g1); g1.connect(lp); o2.connect(g2); g2.connect(lp); o3.connect(g3); g3.connect(lp);
      lp.connect(g); this.out(g, 0);
      o1.start(t0); o2.start(t0); o3.start(t0);
      this.eng = { o1, o2, o3, lp, g };
    }
    // road rumble (low noise)
    {
      const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 150; lp.Q.value = 0.7;
      const g = ctx.createGain(); g.gain.value = 0;
      this.loopNoise().connect(lp); lp.connect(g); this.out(g, 0);
      this.road = { lp, g };
    }
    // tyre hiss (mid noise tracking speed)
    {
      const bp = ctx.createBiquadFilter(); bp.type = 'bandpass'; bp.frequency.value = 750; bp.Q.value = 0.75;
      const g = ctx.createGain(); g.gain.value = 0;
      this.loopNoise().connect(bp); bp.connect(g); this.out(g, 0);
      this.tyre = { bp, g };
    }
    // wind
    {
      const bp = ctx.createBiquadFilter(); bp.type = 'bandpass'; bp.frequency.value = 500; bp.Q.value = 0.45;
      const g = ctx.createGain(); g.gain.value = 0;
      this.loopNoise().connect(bp); bp.connect(g); this.out(g, 0);
      this.wind = { bp, g };
    }
    // tyre squeal / scrub: two resonant bandpass formants
    {
      const g = ctx.createGain(); g.gain.value = 0;
      const b1 = ctx.createBiquadFilter(); b1.type = 'bandpass'; b1.frequency.value = 1150; b1.Q.value = 7;
      const b2 = ctx.createBiquadFilter(); b2.type = 'bandpass'; b2.frequency.value = 2350; b2.Q.value = 9;
      const mix = ctx.createGain(); mix.gain.value = 0.6;
      this.loopNoise().connect(b1); this.loopNoise().connect(b2);
      b1.connect(g); b2.connect(mix); mix.connect(g);
      this.out(g, 0.05);
      this.skid = { b1, b2, g };
    }
    // nitro jet
    {
      const bp = ctx.createBiquadFilter(); bp.type = 'bandpass'; bp.frequency.value = 2600; bp.Q.value = 0.6;
      const g = ctx.createGain(); g.gain.value = 0;
      this.loopNoise().connect(bp); bp.connect(g); this.out(g, 0);
      this.boost = { bp, g };
    }
    // city air bed
    {
      const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 240;
      const g = ctx.createGain(); g.gain.value = 0;
      this.loopNoise().connect(lp); lp.connect(g); this.out(g, 0);
      this.amb = { g };
    }
  },
  makeVoice() {
    const ctx = this.ctx;
    const osc = ctx.createOscillator(); osc.type = 'sawtooth'; osc.frequency.value = 60;
    const og = ctx.createGain(); og.gain.value = 0;
    const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 500; lp.Q.value = 1.2;
    const ng = ctx.createGain(); ng.gain.value = 0;
    const nb = ctx.createBiquadFilter(); nb.type = 'bandpass'; nb.frequency.value = 420; nb.Q.value = 0.6;
    const vg = ctx.createGain(); vg.gain.value = 0;
    const pan = this._panNode(0);
    osc.connect(og); og.connect(lp); lp.connect(vg);
    this.loopNoise().connect(nb); nb.connect(ng); ng.connect(vg);
    if (pan) { vg.connect(pan); pan.connect(this.comp); } else vg.connect(this.comp);
    osc.start(0);
    return { osc, og, lp, ng, nb, vg, pan, ent: null, v8: null };
  },

  /* st = { speed: 0..1.2, load: 0..1, skid: 0..1, boosting, slip } or falsy to fade out */
  updateEngine(st) {
    if (!this.started) return;
    const t = this.ctx.currentTime, S = 0.06;
    const set = (param, v) => param.setTargetAtTime(v, t, S);
    if (!st || !st.active) { this.silence(); return; }
    const v = clamp(st.speed, 0, 1.25), load = clamp(st.load, 0, 1), boosting = !!st.boosting;
    const rev = clamp(st.rpm != null ? st.rpm : v, 0, 1.15);
    const gearN = st.gear != null ? clamp(st.gear, 0, 6) : 3;
    if (this.v8) this.updateV8(this.v8, clamp(st.rev || 0, 0, 1), clamp((load - 0.25) / 0.75, 0, 1), V8.gain); // the game coasts at load 0.25
    // gear-driven synth motor: pitch climbs through each gear, drops on every upshift, and is cut while shifting
    const f0 = 62 + rev * 430 + v * 120 + (boosting ? 26 : 0) + gearN * 6;
    set(this.eng.o1.frequency, f0);
    set(this.eng.o2.frequency, f0 * 2.005 + 2);
    set(this.eng.o3.frequency, f0 * 0.5);
    set(this.eng.lp.frequency, 220 + rev * 1250 + v * 250 + load * 380 + (boosting ? 300 : 0) + (st.shifting ? -140 : 0));
    set(this.eng.g.gain, this.v8 ? 0 : 0.045 + 0.05 * load + 0.035 * Math.max(0, 1 - rev * 1.6));
    // road & tyre noise
    set(this.road.lp.frequency, 110 + 170 * v);
    set(this.road.g.gain, 0.05 + 0.15 * Math.min(1, v));
    set(this.tyre.bp.frequency, 520 + 980 * Math.min(1.1, v));
    set(this.tyre.g.gain, 0.015 + 0.095 * v * v + 0.03 * Math.min(1, Math.abs(st.slip || 0) * 0.2));
    // wind takes over at speed
    set(this.wind.bp.frequency, 420 + 880 * Math.min(1, v));
    set(this.wind.g.gain, 0.16 * Math.pow(v, 2.1));
    // skid / scrub
    const sk = clamp(st.skid || 0, 0, 1);
    set(this.skid.b1.frequency, 1080 + sk * 520);
    set(this.skid.b2.frequency, 2250 + sk * 900);
    set(this.skid.g.gain, 0.2 * Math.pow(sk, 1.15));
    // nitro jet
    set(this.boost.bp.frequency, boosting ? 3100 : 1800);
    set(this.boost.g.gain, boosting ? 0.12 : 0);
    // city air bed
    set(this.amb.g.gain, 0.055);
  },
  silence() {
    if (!this.started) return;
    const t = this.ctx.currentTime;
    if (this.v8) this.v8.g.gain.setTargetAtTime(0, t, 0.08);
    for (const L of [this.eng, this.road, this.tyre, this.wind, this.skid, this.boost, this.amb]) L.g.gain.setTargetAtTime(0, t, 0.08);
    for (const vc of this.voices) vc.vg.gain.setTargetAtTime(0, t, 0.1);
  },

  /* list: [{ ent, dist, pan (-1..1), speed (0..1), kind: 'ai'|'car'|'rickshaw'|'truck'|'bus', rev, load }], at most one per voice.
     A voice stays with its vehicle while that is in the list, so engines don't jump about when the order changes. */
  updateSurround(list) {
    if (!this.started) return;
    const t = this.ctx.currentTime, S = 0.09;
    for (let i = 0; i < this.voices.length; i++) {
      const vc = this.voices[i];
      let it = list.find((o) => o.ent === vc.ent);
      if (!it) { it = list.find((o) => !this.voices.some((w) => w.ent === o.ent)); vc.ent = it ? it.ent : null; }
      if (!it) { vc.vg.gain.setTargetAtTime(0, t, 0.14); continue; }
      const vol = clamp(1 / (1 + Math.pow(it.dist / 7.5, 2)), 0, 0.8) * 0.4;
      const v = clamp(it.speed, 0, 1.2);
      if (vc.v8 && it.kind !== 'ai') vc.v8.g.gain.setTargetAtTime(0, t, S);
      if (vc.v8 && it.kind === 'ai') {  // rivals drive your car
        this.updateV8(vc.v8, clamp(it.rev, 0, 1), it.load, V8.rival);
        vc.og.gain.setTargetAtTime(0, t, S); vc.ng.gain.setTargetAtTime(0, t, S);
      } else if (it.kind === 'ai') {    // synth motor, if the V8 can't load
        vc.osc.type = 'triangle';
        vc.osc.frequency.setTargetAtTime(210 + v * 520, t, S);
        vc.og.gain.setTargetAtTime(0.5, t, S);
        vc.lp.frequency.setTargetAtTime(900 + v * 550, t, S);
        vc.ng.gain.setTargetAtTime(0.14, t, S); vc.nb.frequency.setTargetAtTime(700, t, S);
      } else if (it.kind === 'rickshaw') { // two-stroke putter
        vc.osc.type = 'square';
        vc.osc.frequency.setTargetAtTime(112 + v * 42, t, S);
        vc.og.gain.setTargetAtTime(0.26, t, S);
        vc.lp.frequency.setTargetAtTime(480, t, S);
        vc.ng.gain.setTargetAtTime(0.5, t, S); vc.nb.frequency.setTargetAtTime(330, t, S);
      } else {                          // cars / trucks / buses: diesel-ish growl
        const base = it.kind === 'bus' ? 30 : it.kind === 'truck' ? 36 : 50;
        vc.osc.type = 'sawtooth';
        vc.osc.frequency.setTargetAtTime(base + v * 26, t, S);
        vc.og.gain.setTargetAtTime(0.46, t, S);
        vc.lp.frequency.setTargetAtTime(230 + v * 260, t, S);
        vc.ng.gain.setTargetAtTime(0.55, t, S); vc.nb.frequency.setTargetAtTime(250, t, S);
      }
      vc.vg.gain.setTargetAtTime(vol, t, S);
      if (vc.pan) vc.pan.pan.setTargetAtTime(clamp(it.pan, -1, 1), t, S);
    }
  },

  updateAmbient(dt) {
    if (!this.started) return;
    this.hornT -= dt;
    if (this.hornT <= 0) { this.hornT = 6 + Math.random() * 9; this.horn(0.55 + Math.random() * 0.45, (Math.random() * 2 - 1) * 0.8); }
  },
  /* distant Pakistani truck horn: root + major-third pair of saws, two short blasts */
  horn(vol = 0.7, pan = 0) {
    if (!this.started) return;
    const ctx = this.ctx, t = ctx.currentTime;
    const f = 290 + Math.random() * 120;
    const g = ctx.createGain(); g.gain.value = 0;
    const bp = ctx.createBiquadFilter(); bp.type = 'bandpass'; bp.frequency.value = f * 2.3; bp.Q.value = 1.1;
    const o1 = ctx.createOscillator(); o1.type = 'sawtooth'; o1.frequency.value = f;
    const o2 = ctx.createOscillator(); o2.type = 'sawtooth'; o2.frequency.value = f * 1.26;
    o1.connect(bp); o2.connect(bp); bp.connect(g);
    const p = this._panNode(pan);
    if (p) { g.connect(p); this.out(p, 0.55); } else this.out(g, 0.55);
    const pk = 0.026 * vol;
    g.gain.setValueAtTime(0, t);
    g.gain.linearRampToValueAtTime(pk, t + 0.03); g.gain.setValueAtTime(pk, t + 0.15); g.gain.linearRampToValueAtTime(0, t + 0.21);
    g.gain.setValueAtTime(0, t + 0.27); g.gain.linearRampToValueAtTime(pk * 0.9, t + 0.3); g.gain.setValueAtTime(pk * 0.9, t + 0.52); g.gain.linearRampToValueAtTime(0, t + 0.62);
    o1.start(t); o2.start(t); o1.stop(t + 0.68); o2.stop(t + 0.68);
  },

  /* ---------- synth primitives ---------- */
  _tone(o) {
    const ctx = this.ctx, t = ctx.currentTime + (o.t || 0), dur = o.dur || 0.2;
    const osc = ctx.createOscillator(); osc.type = o.type || 'sine';
    osc.frequency.setValueAtTime(Math.max(1, o.f0), t);
    if (o.f1) osc.frequency.exponentialRampToValueAtTime(Math.max(1, o.f1), t + dur);
    const g = ctx.createGain();
    const peak = Math.max(0.0002, o.gain || 0.1);
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(peak, t + (o.attack || 0.008));
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    if (o.lp) {
      const f = ctx.createBiquadFilter(); f.type = 'lowpass';
      f.frequency.setValueAtTime(o.lp, t);
      if (o.lp1) f.frequency.exponentialRampToValueAtTime(o.lp1, t + dur);
      f.Q.value = o.q || 0.8;
      osc.connect(f); f.connect(g);
    } else osc.connect(g);
    this._route(g, o.wet || 0, o.pan || 0);
    osc.start(t); osc.stop(t + dur + 0.05);
  },
  _noise(o) {
    const ctx = this.ctx, t = ctx.currentTime + (o.t || 0), dur = o.dur || 0.2;
    const src = ctx.createBufferSource(); src.buffer = this.noiseBuf; src.loop = true;
    const f = ctx.createBiquadFilter(); f.type = o.type || 'bandpass';
    f.frequency.setValueAtTime(Math.max(10, o.f0 || 1000), t);
    if (o.f1) f.frequency.exponentialRampToValueAtTime(Math.max(10, o.f1), t + dur);
    f.Q.value = o.q || 0.9;
    const g = ctx.createGain();
    const peak = Math.max(0.0002, o.gain || 0.2);
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(peak, t + (o.attack || 0.012));
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    src.connect(f); f.connect(g);
    this._route(g, o.wet || 0, o.pan || 0);
    src.start(t, Math.random() * 1.5); src.stop(t + dur + 0.05);
  },
  _bell(freq, delay, decay, gain, wet = 0.5, pan = 0) {
    const ratios = [1, 2.0, 2.76, 5.4], amps = [1, 0.5, 0.3, 0.12], decs = [1, 0.75, 0.5, 0.32];
    for (let k = 0; k < ratios.length; k++) this._tone({ type: 'sine', f0: freq * ratios[k], t: delay, dur: decay * decs[k], gain: gain * amps[k], attack: 0.004, wet, pan });
  },
  _pluck(freq, delay, dur, gain, wet = 0.25, pan = 0, type = 'triangle') {
    this._tone({ type, f0: freq, t: delay, dur, gain, attack: 0.006, lp: freq * 6, lp1: freq * 1.6, q: 1.2, wet, pan });
  },

  /* ---------- sound effects ---------- */
  resume() { if (this.ctx && this.ctx.state === 'suspended') this.ctx.resume(); },
  toggleMute() { this.muted = !this.muted; if (this.master) this.master.gain.setTargetAtTime(this.muted ? 0 : 0.85, this.ctx.currentTime, 0.03); },
  countdown(n) {
    if (!this.started) return;
    const buf = this.voice && this.voice[n];
    if (buf) { this._voice(buf, 0.95); return; }
    if (!this.voiceFailed && this.voiceReady) { // still decoding: say the word as soon as the clip is ready
      const seq = this.voiceSeq = (this.voiceSeq + 1) | 0, asked = performance.now();
      this.voiceReady.then(() => {
        if (seq === this.voiceSeq && this.voice && this.voice[n] && performance.now() - asked < 500) this._voice(this.voice[n], 0.95);
      });
      return;
    }
    // synth fallback, only if the recordings can't load
    const note = n === 3 ? 392 : n === 2 ? 523.25 : 659.25;
    this._tone({ type: 'sine', f0: 140, f1: 60, dur: 0.2, gain: 0.4, attack: 0.004, wet: 0.05 });
    this._pluck(note, 0.005, 0.28, 0.18, 0.32);
    this._noise({ type: 'highpass', f0: 3500, dur: 0.03, gain: 0.05, q: 0.7 });
  },
  go() {
    if (!this.started) return;
    if (this.voice && this.voice.go) { this._voice(this.voice.go, 1.0); return; }
    // synth fallback, only if the recordings can't load
    this._tone({ type: 'triangle', f0: 784, t: 0, dur: 0.5, gain: 0.16, lp: 3000, wet: 0.35 });
    this._tone({ type: 'triangle', f0: 1175, t: 0.02, dur: 0.55, gain: 0.12, lp: 3600, wet: 0.35 });
    this._tone({ type: 'sine', f0: 1568, t: 0.04, dur: 0.6, gain: 0.08, wet: 0.4 });
    this._noise({ type: 'bandpass', f0: 500, f1: 3200, dur: 0.45, gain: 0.15, q: 0.8, wet: 0.3 });
    this._tone({ type: 'sine', f0: 150, f1: 62, dur: 0.24, gain: 0.4, attack: 0.004 });
  },
  _voice(buf, gain = 0.95, wet = 0.16) {
    const src = this.ctx.createBufferSource();
    src.buffer = buf;
    const g = this.ctx.createGain(); g.gain.value = gain;
    src.connect(g);
    this._route(g, wet, 0);   // a touch of the street reverb, centred
    src.start();
  },
  chime() {
    if (!this.started) return;
    this._bell(880, 0, 0.95, 0.2, 0.55);
    this._bell(1318.5, 0.09, 0.85, 0.15, 0.55);
    this._tone({ type: 'sine', f0: 1760, t: 0.02, dur: 0.3, gain: 0.05, wet: 0.5 });
  },
  overtake() {
    if (!this.started) return;
    this._noise({ type: 'bandpass', f0: 700, f1: 2200, dur: 0.2, gain: 0.12, q: 1.2, wet: 0.25 });
    this._pluck(659.25, 0.01, 0.2, 0.15, 0.3);
    this._pluck(987.77, 0.11, 0.3, 0.15, 0.35);
  },
  overtaken() {
    if (!this.started) return;
    this._tone({ type: 'sine', f0: 320, f1: 120, t: 0.02, dur: 0.32, gain: 0.2, wet: 0.1 });
    this._pluck(329.6, 0.02, 0.2, 0.1, 0.2, 0.2, 'sine');
    this._pluck(246.9, 0.14, 0.3, 0.1, 0.2, -0.2, 'sine');
  },
  nearMiss(pan = 0, power = 1) {
    if (!this.started) return;
    this._noise({ type: 'bandpass', f0: 320, f1: 2400, dur: 0.22, gain: 0.4 * power, q: 1.1, attack: 0.05, wet: 0.18, pan: pan * 0.8 });
    this._noise({ type: 'bandpass', f0: 2400, f1: 380, t: 0.05, dur: 0.34, gain: 0.34 * power, q: 1.3, attack: 0.02, wet: 0.22, pan: pan * 0.8 });
    this._noise({ type: 'highpass', f0: 2200, t: 0.02, dur: 0.3, gain: 0.07 * power, q: 0.6, wet: 0.1, pan: pan * 0.9 });
  },
  drift() {
    if (!this.started) return;
    this._noise({ type: 'bandpass', f0: 1250, f1: 2100, dur: 0.3, gain: 0.26, q: 5.5, attack: 0.04, wet: 0.12, pan: -0.15 });
    this._bell(1318.5, 0.06, 0.5, 0.07, 0.5, 0.15);
  },
  nitroOn() {
    if (!this.started) return;
    this._noise({ type: 'bandpass', f0: 400, f1: 3200, dur: 0.55, gain: 0.3, q: 0.7, attack: 0.06, wet: 0.2 });
    this._tone({ type: 'sine', f0: 130, f1: 58, dur: 0.3, gain: 0.32, attack: 0.01, wet: 0.05 });
  },
  jump() {
    if (!this.started) return;
    this._noise({ type: 'bandpass', f0: 220, f1: 1050, dur: 0.24, gain: 0.2, q: 1.4, attack: 0.03, wet: 0.1 });
    this._tone({ type: 'sine', f0: 85, f1: 150, dur: 0.16, gain: 0.14, attack: 0.01 });
  },
  land(impact = 6) {
    if (!this.started) return;
    const k = clamp(impact / 8, 0.4, 1.3);
    this._tone({ type: 'sine', f0: 96, f1: 40, dur: 0.26, gain: 0.42 * k, attack: 0.005, wet: 0.06 });
    this._noise({ type: 'lowpass', f0: 420, f1: 140, dur: 0.16, gain: 0.28 * k, q: 0.8, wet: 0.08 });
    this._noise({ type: 'bandpass', f0: 1900, t: 0.01, dur: 0.06, gain: 0.05 * k, q: 2.5, wet: 0.1 });
  },
  shiftCut(up = true) {
    if (!this.started) return;
    // clutch/gear throw: mechanical tick + airy whoosh as the drive disconnects
    this._noise({ type: 'bandpass', f0: up ? 700 : 520, f1: up ? 1500 : 900, dur: 0.13, gain: 0.075, q: 1.6, attack: 0.01, wet: 0.14, pan: 0.12 });
    this._tone({ type: 'triangle', f0: up ? 190 : 150, f1: up ? 120 : 100, dur: 0.07, gain: 0.06, attack: 0.003, wet: 0.08, pan: 0.1 });
  },
  shiftEngage(up = true, gear = 2) {
    if (!this.started) return;
    const g = clamp((gear || 2) / 6, 0.2, 1);
    // drivetrain thunk (sub) + metallic dog-box clack
    this._tone({ type: 'sine', f0: up ? 128 : 108, f1: up ? 46 : 54, dur: up ? 0.2 : 0.14, gain: up ? 0.19 : 0.13, attack: 0.006, wet: 0.06 });
    this._noise({ type: 'bandpass', f0: 1900 + 500 * g, dur: 0.05, gain: 0.10, q: 2.8, attack: 0.003, wet: 0.2, pan: -0.14 });
    this._tone({ type: 'triangle', f0: 420 + 140 * g, f1: 300 + 90 * g, dur: 0.09, gain: 0.04, attack: 0.004, wet: 0.2, pan: 0.16 });
    if (this.v8) return; // the rest is the synth motor's own whine
    if (up) {
      // surge: rising electric whine + intake whoosh as the next gear bites
      this._tone({ type: 'sawtooth', f0: 150 + 50 * g, f1: 280 + 70 * g, dur: 0.26, gain: 0.05, attack: 0.03, lp: 900, lp1: 2400, q: 1.2, wet: 0.16 });
      this._noise({ type: 'bandpass', f0: 360, f1: 2600, dur: 0.26, gain: 0.08, q: 0.8, attack: 0.05, wet: 0.18 });
    } else {
      // downshift rev-match blip
      this._tone({ type: 'sawtooth', f0: 260, f1: 170, dur: 0.15, gain: 0.045, attack: 0.015, lp: 1500, lp1: 800, q: 1.1, wet: 0.12 });
    }
  },
  /* pedestrian run over: the recorded scream (assets/sfx/infantry_dying), pitched a little differently per victim so a
     spree doesn't sound like one loop; pan -1..1, vol 0..1, speed in m/s. Falls back to the synth thud without the clip. */
  pedHit(pan = 0, vol = 1, speed = 20) {
    if (!this.started) return;
    const ctx = this.ctx, buf = this.sfx && this.sfx.infantry_dying;
    if (buf) {
      const t = ctx.currentTime;
      if (vol < 1 && t - this.pedCryT < 0.1) return; // rivals: at most one scream at a time
      this.pedCryT = t;
      const src = ctx.createBufferSource(); src.buffer = buf;
      src.playbackRate.value = 0.94 + Math.random() * 0.12;
      const g = ctx.createGain(); g.gain.value = (0.62 + 0.22 * clamp(speed / 28, 0, 1)) * clamp(vol, 0, 1);
      src.connect(g);
      this._route(g, 0.12, pan);
      src.start();
      return;
    }
    this.bonk();
  },
  bonk() {
    if (!this.started) return;
    this._tone({ type: 'sine', f0: 150, f1: 60, dur: 0.13, gain: 0.34, attack: 0.004, wet: 0.05 });
    this._noise({ type: 'bandpass', f0: 1400, dur: 0.05, gain: 0.12, q: 1.4, wet: 0.1 });
    this._tone({ type: 'sine', f0: 300, f1: 170, t: 0.03, dur: 0.26, gain: 0.08, wet: 0.2 });
  },
  crash(intensity = 1) {
    if (!this.started) return;
    const i = clamp(intensity, 0.3, 1.3);
    // sub thump
    this._tone({ type: 'sine', f0: 90, f1: 36, dur: 0.32, gain: 0.48 * i, attack: 0.004, wet: 0.05 });
    // crunching noise burst with falling lowpass
    this._noise({ type: 'lowpass', f0: 2600, f1: 130, dur: 0.34, gain: 0.4 * i, q: 1.2, wet: 0.25, attack: 0.004 });
    // metallic clang partials
    const base = 380 + Math.random() * 160;
    for (const r of [1, 1.47, 2.09, 2.83]) this._tone({ type: 'triangle', f0: base * r, dur: 0.14 + Math.random() * 0.22, gain: 0.045 * i * (0.6 + Math.random() * 0.5), attack: 0.003, wet: 0.4, pan: (Math.random() - 0.5) * 0.6, lp: 4200 });
    // debris / glass tinkle
    this._noise({ type: 'highpass', f0: 4200, t: 0.05, dur: 0.3, gain: 0.06 * i, q: 0.8, wet: 0.3, attack: 0.01, pan: (Math.random() - 0.5) * 0.5 });
    this._noise({ type: 'bandpass', f0: 5200, f1: 3400, t: 0.1, dur: 0.22, gain: 0.035 * i, q: 3, wet: 0.3 });
  },
  finish() {
    if (!this.started) return;
    const ctx = this.ctx, t = ctx.currentTime;
    // warm synth-brass chord swell (detuned saws through a rising lowpass)
    for (const f of [261.63, 329.63, 392.0, 523.25]) for (const det of [-5, 5]) {
      const osc = ctx.createOscillator(); osc.type = 'sawtooth'; osc.frequency.value = f; osc.detune.value = det;
      const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.setValueAtTime(500, t); lp.frequency.linearRampToValueAtTime(2300, t + 0.5); lp.Q.value = 0.9;
      const g = ctx.createGain(); g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.05, t + 0.12); g.gain.setValueAtTime(0.05, t + 1.0); g.gain.exponentialRampToValueAtTime(0.0001, t + 2.4);
      osc.connect(lp); lp.connect(g); this.out(g, 0.5); osc.start(t); osc.stop(t + 2.5);
    }
    // sparkle arpeggio + bell + soft "shimmer"
    [523.25, 659.25, 784.0, 1046.5].forEach((f, k) => this._pluck(f, 0.08 + k * 0.11, 0.5, 0.12, 0.45));
    this._bell(1046.5, 0.55, 1.4, 0.13, 0.6);
    this._noise({ type: 'highpass', f0: 5000, dur: 1.0, gain: 0.055, q: 0.7, wet: 0.4, attack: 0.02 });
  },
};
