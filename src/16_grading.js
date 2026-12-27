/* =========================================================
   COLOR GRADING
   One configuration file for the look: presets, parameter definitions, the
   grading shader pass and the dev-only tuning panel.

   Pipeline: the scene pass applies Three's ACES tone mapping once (per material).
   PostFX then composites scene + bloom + volumetric light in linear display
   space. When a grade is active the composite is rendered unclamped into rtComp
   and this pass runs once on the full frame:
     linear:   exposure, temperature
     encode:   linear -> sRGB ONCE
     display:  midtone brightness, contrast, saturation, split toning,
               highlight rolloff, intensity blend, film grain
   "Original" bypasses this pass completely (PostFX keeps its legacy composite
   path, including its old inline grade), so the original look is untouched.
   ========================================================= */

/* ---------- presets (edit here, then run `node build.mjs`) ---------- */
const GRADE_IDENTITY = {
  exposure: 0, contrast: 1, saturation: 1, temperature: 0,
  shadowTint: '#ffffff', highlightTint: '#ffffff',
  midtone: 0, highlightRolloff: 0, intensity: 1,
};
const GRADE_DEFAULT_PRESET = 'lahore-night';
const GRADE_PRESETS = {
  original: {
    label: 'Original',
    hint: 'Bypass grading — the look before this pass existed.',
    params: { ...GRADE_IDENTITY },
  },
  'lahore-night': {
    label: 'Lahore Night',
    hint: 'Cool slate shadows, warm highlights, controlled contrast.',
    params: {
      exposure: 0.05, contrast: 1.06, saturation: 1.10, temperature: -0.03,
      shadowTint: '#84a0df', highlightTint: '#ffeacd',
      midtone: 0.08, highlightRolloff: 0.8, intensity: 1,
    },
  },
  'neon-night': {
    label: 'Neon Night',
    hint: 'Richer neon colour, slightly cooler shadows.',
    params: {
      exposure: 0.03, contrast: 1.12, saturation: 1.28, temperature: -0.05,
      shadowTint: '#6f8de8', highlightTint: '#ffeedf',
      midtone: 0.06, highlightRolloff: 0.86, intensity: 1,
    },
  },
};

/* ---------- parameter definitions (panel controls, clamps, formatting) ---------- */
const GRADE_PARAMS = [
  { key: 'exposure', label: 'Exposure', kind: 'range', min: -1.5, max: 1.5, step: 0.01,
    fmt: (v) => `${v >= 0 ? '+' : ''}${v.toFixed(2)} EV` },
  { key: 'contrast', label: 'Contrast', kind: 'range', min: 0.7, max: 1.35, step: 0.005,
    fmt: (v) => v.toFixed(3) },
  { key: 'saturation', label: 'Saturation', kind: 'range', min: 0.6, max: 1.5, step: 0.005,
    fmt: (v) => v.toFixed(3) },
  { key: 'temperature', label: 'Temperature', kind: 'range', min: -1, max: 1, step: 0.01,
    fmt: (v) => `${v > 0.004 ? 'warm ' : v < -0.004 ? 'cool ' : 'neutral '}${v >= 0 ? '+' : ''}${v.toFixed(2)}` },
  { key: 'midtone', label: 'Midtone brightness', kind: 'range', min: -1, max: 1, step: 0.01,
    fmt: (v) => `${v >= 0 ? '+' : ''}${v.toFixed(2)}` },
  { key: 'highlightRolloff', label: 'Highlight rolloff', kind: 'range', min: 0, max: 1, step: 0.01,
    fmt: (v) => `${Math.round(v * 100)}%` },
  { key: 'shadowTint', label: 'Shadow tint', kind: 'color' },
  { key: 'highlightTint', label: 'Highlight tint', kind: 'color' },
  { key: 'intensity', label: 'Overall intensity', kind: 'range', min: 0, max: 1, step: 0.01,
    fmt: (v) => `${Math.round(v * 100)}%` },
];

/* dev-only gate: open index.html?dev (or ?dev=1, #dev, or set window.__GRADE_DEV__ = true before the game loads) */
const GRADE_DEV = (() => {
  try {
    const q = new URLSearchParams(location.search);
    const flag = q.get('dev') !== null ? q.get('dev') : q.get('grade');
    if (flag !== null && flag !== '0' && flag !== 'false') return true;
    if (/(^|[#&])dev([=&]|$)/i.test(location.hash)) return true;
  } catch (e) { /* ignore */ }
  return typeof window !== 'undefined' && !!window.__GRADE_DEV__;
})();

const ColorGrade = (() => {
  const LUMA = { r: 0.2126, g: 0.7152, b: 0.0722 };
  const GRAIN = 0.028; // same grain amount as the legacy composite
  const api = {
    material: null, presets: GRADE_PRESETS, params: GRADE_PARAMS, defaultPreset: GRADE_DEFAULT_PRESET,
  };
  let material = null;
  let dirty = true;
  const state = {
    preset: GRADE_DEFAULT_PRESET,
    bypass: false,
    params: cloneParams(GRADE_PRESETS[GRADE_DEFAULT_PRESET].params),
  };
  const listeners = [];

  function cloneParams(p) {
    const out = {};
    for (const def of GRADE_PARAMS) out[def.key] = p[def.key];
    return out;
  }
  /* hex sRGB tint -> channel gain vector normalised to unit Rec.709 luma (white = neutral) */
  function tintGain(hex) {
    const n = parseInt(String(hex).slice(1), 16);
    const r = ((n >> 16) & 255) / 255, g = ((n >> 8) & 255) / 255, b = (n & 255) / 255;
    const l = Math.max(LUMA.r * r + LUMA.g * g + LUMA.b * b, 1e-4);
    return [r / l, g / l, b / l];
  }
  function isHex(v) { return typeof v === 'string' && /^#[0-9a-f]{6}$/i.test(v); }
  function paramDef(key) { return GRADE_PARAMS.find((d) => d.key === key); }
  function round(v, n = 4) { const k = Math.pow(10, n); return Math.round(v * k) / k; }
  function notify() { for (const fn of listeners) { try { fn(api); } catch (err) { console.warn('ColorGrade listener failed', err); } } }

  const vert = `varying vec2 vUv; void main(){ vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }`;
  const frag = `
    varying vec2 vUv;
    uniform sampler2D tComp;
    uniform float uExposure, uContrast, uSaturation, uTemperature, uMidtone, uRolloff, uIntensity, uGrain, uTime;
    uniform vec3 uShadowTint, uHighlightTint;
    const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
    vec3 linToSRGB(vec3 c){ return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(0.4166667)) - 0.055, step(vec3(0.0031308), c)); }
    void main(){
      vec3 lin = max(texture2D(tComp, vUv).rgb, vec3(0.0));
      vec3 base = linToSRGB(clamp(lin, 0.0, 1.0)); // ungraded reference for the intensity blend

      // --- linear light: exposure (stops) + temperature (luma-preserving channel gains; + = warmer, - = cooler) ---
      vec3 wb = vec3(1.0 + 0.28 * uTemperature, 1.0 + 0.02 * uTemperature, 1.0 - 0.31 * uTemperature);
      wb /= max(dot(wb, LUMA), 1e-4);
      vec3 l = lin * exp2(uExposure) * wb;

      // --- the single linear -> sRGB conversion of the graded path (ACES tone mapping happened once in the scene pass) ---
      vec3 c = linToSRGB(max(l, vec3(0.0)));

      // midtone brightness: luma gamma (keeps channel ratios, 0 -> 0, white -> white)
      float lum0 = max(dot(c, LUMA), 1e-5);
      c *= pow(lum0, 1.0 / (1.0 + 0.55 * uMidtone) - 1.0);

      // contrast around a mid-grey pivot in display space
      c = max((c - 0.42) * uContrast + 0.42, vec3(0.0));

      // saturation around luma
      float lum1 = dot(c, LUMA);
      c = max(mix(vec3(lum1), c, uSaturation), vec3(0.0));

      // split toning: luma-weighted multiplicative tints. Neutral surfaces (sky, walls, asphalt) take the full tint;
      // saturated pixels (neon, lamps, red paint) are mostly protected so their hue stays pure.
      float lum2 = clamp(dot(c, LUMA), 0.0, 1.0);
      float cmax = max(c.r, max(c.g, c.b)), cmin = min(c.r, min(c.g, c.b));
      float sat2 = (cmax - cmin) / max(cmax, 1e-4);
      float neutral = 1.0 - smoothstep(0.40, 0.80, sat2);
      float ws = 1.0 - smoothstep(0.25, 0.68, lum2);
      float wh = smoothstep(0.55, 0.95, lum2);
      c *= mix(vec3(1.0), uShadowTint, ws * (0.22 + 0.78 * neutral));
      c *= mix(vec3(1.0), uHighlightTint, wh * (0.18 + 0.82 * neutral));

      // soft highlight shoulder on the max channel: rolls off the brightest signs while keeping neon hues pure
      float m = max(c.r, max(c.g, c.b));
      const float KNEE = 0.80;
      float shoulder = KNEE + (1.0 - KNEE) * (1.0 - exp(-max(m - KNEE, 0.0) / (1.0 - KNEE)));
      c *= mix(m, shoulder, uRolloff * step(KNEE, m)) / max(m, 1e-5);
      c = clamp(c, 0.0, 1.0);

      // overall intensity: blend back to the ungraded composite
      c = mix(base, c, clamp(uIntensity, 0.0, 1.0));

      // film grain (display space, same character as the legacy composite)
      float n = fract(sin(dot(gl_FragCoord.xy, vec2(39.34, 11.135)) + uTime) * 43758.5453) - 0.5;
      gl_FragColor = vec4(c + n * uGrain, 1.0);
    }`;

  function init() {
    if (material) return material;
    material = new THREE.ShaderMaterial({
      uniforms: {
        tComp: { value: null },
        uExposure: { value: 0 }, uContrast: { value: 1 }, uSaturation: { value: 1 }, uTemperature: { value: 0 },
        uMidtone: { value: 0 }, uRolloff: { value: 0 }, uIntensity: { value: 1 },
        uShadowTint: { value: new THREE.Vector3(1, 1, 1) }, uHighlightTint: { value: new THREE.Vector3(1, 1, 1) },
        uGrain: { value: GRAIN }, uTime: { value: 0 },
      },
      vertexShader: vert, fragmentShader: frag, depthTest: false, depthWrite: false,
    });
    dirty = true;
    api.material = material;
    return material;
  }
  /* upload params (when changed) and the per-frame grain time */
  function sync(time) {
    if (!material) return;
    if (dirty) {
      const p = state.params, u = material.uniforms;
      u.uExposure.value = p.exposure; u.uContrast.value = p.contrast; u.uSaturation.value = p.saturation;
      u.uTemperature.value = p.temperature; u.uMidtone.value = p.midtone; u.uRolloff.value = p.highlightRolloff;
      u.uIntensity.value = p.intensity;
      const st = tintGain(isHex(p.shadowTint) ? p.shadowTint : '#ffffff');
      const ht = tintGain(isHex(p.highlightTint) ? p.highlightTint : '#ffffff');
      u.uShadowTint.value.set(st[0], st[1], st[2]);
      u.uHighlightTint.value.set(ht[0], ht[1], ht[2]);
      dirty = false;
    }
    material.uniforms.uTime.value = time;
  }

  /* ---------- state ---------- */
  api.active = () => !state.bypass;
  api.isBypassed = () => state.bypass;
  api.presetId = () => state.preset;
  api.getParams = () => cloneParams(state.params);
  api.onChange = (fn) => { listeners.push(fn); return () => { const i = listeners.indexOf(fn); if (i >= 0) listeners.splice(i, 1); }; };

  api.setPreset = (id) => {
    const def = GRADE_PRESETS[id];
    if (!def) return false;
    state.preset = id;
    state.bypass = id === 'original';
    state.params = cloneParams(def.params);
    dirty = true; notify(); syncPanel();
    return true;
  };
  api.setBypass = (on) => {
    on = !!on;
    if (on === state.bypass) return;
    if (!on && state.preset === 'original') { // leaving Original via the toggle starts from the default look
      state.preset = GRADE_DEFAULT_PRESET;
      state.params = cloneParams(GRADE_PRESETS[GRADE_DEFAULT_PRESET].params);
      dirty = true;
    }
    state.bypass = on;
    notify(); syncPanel();
  };
  api.setParam = (key, value) => {
    const def = paramDef(key);
    if (!def) return false;
    let v;
    if (def.kind === 'color') {
      if (!isHex(value)) return false;
      v = String(value).toLowerCase();
    } else {
      v = Number(value);
      if (!isFinite(v)) return false;
      v = clamp(v, def.min, def.max);
      v = round(v, 4);
    }
    if (state.params[key] === v) return true;
    state.params[key] = v;
    dirty = true; notify(); syncPanel();
    return true;
  };
  api.resetPreset = () => {
    const def = GRADE_PRESETS[state.preset] || GRADE_PRESETS[GRADE_DEFAULT_PRESET];
    state.params = cloneParams(def.params);
    state.bypass = state.preset === 'original';
    dirty = true; notify(); syncPanel();
  };
  api.toJSON = () => {
    const params = {};
    for (const def of GRADE_PARAMS) {
      const v = state.params[def.key];
      params[def.key] = typeof v === 'number' ? round(v, 4) : v;
    }
    return { preset: state.preset, bypass: state.bypass, params };
  };
  api.toJSONString = () => JSON.stringify(api.toJSON(), null, 2);

  /* ---------- dev-only tuning panel ---------- */
  let panelEl = null, tabEl = null, jsonEl = null, statusEl = null, modeEl = null, hintEl = null;
  const controls = {};
  function el(tag, attrs, text) {
    const e = document.createElement(tag);
    if (attrs) for (const k in attrs) { if (k === 'class') e.className = attrs[k]; else e.setAttribute(k, attrs[k]); }
    if (text !== undefined) e.textContent = text;
    return e;
  }
  function syncPanel() {
    if (!panelEl) return;
    panelEl.querySelectorAll('[data-preset]').forEach((b) => {
      const on = b.getAttribute('data-preset') === state.preset;
      b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false');
    });
    const def = GRADE_PRESETS[state.preset];
    if (hintEl) hintEl.textContent = def ? def.hint : '';
    if (controls.graded) controls.graded.checked = !state.bypass;
    if (modeEl) modeEl.textContent = state.bypass ? 'Original — grading bypassed' : `Graded — ${def ? def.label : state.preset}`;
    for (const pdef of GRADE_PARAMS) {
      const c = controls[pdef.key];
      if (!c) continue;
      const v = state.params[pdef.key];
      if (document.activeElement !== c.input) c.input.value = pdef.kind === 'color' ? String(v).toLowerCase() : String(v);
      c.out.textContent = pdef.kind === 'color' ? String(v).toLowerCase() : pdef.fmt(v);
    }
  }
  function setPanelOpen(open) {
    if (!panelEl) return;
    panelEl.hidden = !open; tabEl.hidden = open;
    tabEl.setAttribute('aria-expanded', open ? 'true' : 'false');
    if (open) syncPanel();
  }
  async function copyJson() {
    if (!jsonEl) return;
    const txt = api.toJSONString();
    jsonEl.hidden = false; jsonEl.value = txt;
    let ok = false;
    try { if (navigator.clipboard && navigator.clipboard.writeText) { await navigator.clipboard.writeText(txt); ok = true; } } catch (e) { /* fall through */ }
    if (!ok) { try { jsonEl.focus(); jsonEl.select(); ok = document.execCommand('copy'); } catch (e) { ok = false; } }
    statusEl.textContent = ok ? 'Copied settings JSON to clipboard.' : 'Clipboard blocked — select the JSON above and copy it manually.';
    if (ok) setTimeout(() => { if (statusEl) statusEl.textContent = 'Ready.'; }, 2400);
  }
  function initDevPanel() {
    if (panelEl || !GRADE_DEV || typeof document === 'undefined') return;
    tabEl = el('button', { id: 'grade-tab', type: 'button', 'aria-controls': 'grade-panel', 'aria-expanded': 'false', title: 'Open grading panel (`)' }, 'GRADE · DEV');
    panelEl = el('aside', { id: 'grade-panel', 'aria-label': 'Color grading tuning panel (development only)' });
    panelEl.hidden = true;
    const head = el('div', { class: 'gp-head' });
    head.appendChild(el('b', null, 'COLOR GRADE'));
    head.appendChild(el('span', { class: 'gp-tag' }, 'DEV'));
    const close = el('button', { id: 'gp-close', type: 'button', 'aria-label': 'Close grading panel', title: 'Close (`)' }, '×');
    head.appendChild(close);
    panelEl.appendChild(head);

    const presets = el('div', { class: 'gp-presets', role: 'group', 'aria-label': 'Preset' });
    for (const id of Object.keys(GRADE_PRESETS)) {
      const b = el('button', { type: 'button', 'data-preset': id, 'aria-pressed': 'false' }, GRADE_PRESETS[id].label);
      b.addEventListener('click', () => api.setPreset(id));
      presets.appendChild(b);
    }
    panelEl.appendChild(presets);
    hintEl = el('div', { class: 'gp-hint' });
    panelEl.appendChild(hintEl);

    const toggle = el('label', { class: 'gp-toggle' });
    const graded = el('input', { id: 'gp-graded', type: 'checkbox' });
    controls.graded = graded;
    graded.addEventListener('change', () => api.setBypass(!graded.checked));
    modeEl = el('em', { id: 'gp-mode' }, '');
    toggle.appendChild(graded);
    toggle.appendChild(el('span', null, 'Graded'));
    toggle.appendChild(modeEl);
    panelEl.appendChild(toggle);

    const list = el('div', { class: 'gp-list' });
    for (const pdef of GRADE_PARAMS) {
      const row = el('label', { class: 'gp-row' + (pdef.kind === 'color' ? ' gp-color' : '') });
      row.appendChild(el('span', { class: 'gp-name' }, pdef.label));
      const input = el('input', { type: pdef.kind === 'color' ? 'color' : 'range', 'aria-label': pdef.label });
      if (pdef.kind === 'range') { input.min = String(pdef.min); input.max = String(pdef.max); input.step = String(pdef.step); }
      const out = el('output', null, '');
      input.addEventListener('input', () => {
        const val = input.value;
        if (!api.active()) api.setBypass(false); // dragging while bypassed switches the pass on so the change is visible
        api.setParam(pdef.key, val);
      });
      controls[pdef.key] = { input, out };
      row.appendChild(input);
      row.appendChild(out);
      list.appendChild(row);
    }
    panelEl.appendChild(list);

    const actions = el('div', { class: 'gp-actions' });
    const reset = el('button', { id: 'gp-reset', type: 'button' }, 'Reset preset');
    reset.addEventListener('click', () => api.resetPreset());
    const copy = el('button', { id: 'gp-copy', type: 'button' }, 'Copy JSON');
    copy.addEventListener('click', copyJson);
    actions.appendChild(reset); actions.appendChild(copy);
    panelEl.appendChild(actions);
    jsonEl = el('textarea', { id: 'gp-json', readonly: '', spellcheck: 'false', rows: '8', 'aria-label': 'Grade settings JSON' });
    jsonEl.hidden = true;
    panelEl.appendChild(jsonEl);
    statusEl = el('div', { id: 'gp-status', role: 'status' }, 'Ready.');
    panelEl.appendChild(statusEl);

    close.addEventListener('click', () => setPanelOpen(false));
    tabEl.addEventListener('click', () => setPanelOpen(true));
    // keep panel typing / arrow keys away from the game's global input listener
    for (const e of [panelEl, tabEl]) {
      for (const t of ['keydown', 'keyup', 'keypress']) e.addEventListener(t, (ev) => ev.stopPropagation());
    }
    window.addEventListener('keydown', (ev) => {
      if (ev.code === 'Backquote' && !ev.ctrlKey && !ev.metaKey && !ev.altKey) {
        ev.preventDefault();
        setPanelOpen(panelEl.hidden);
      }
    });
    document.body.appendChild(tabEl);
    document.body.appendChild(panelEl);
    syncPanel();
  }
  api.init = init;
  api.sync = sync;
  api.initDevPanel = initDevPanel;
  api.setPanelOpen = setPanelOpen;
  api.isDev = () => GRADE_DEV;

  return api;
})();
