/* =========================================================
   VEHICLES: shared vehicle materials + low-poly traffic
   ========================================================= */
/* Scraped paint: `scuff` (0..1 per vertex, added by dentCar) wears the paint through to primer and bare metal in streaks.
   Undamaged geometry has no such attribute and WebGL then reads 0, so every car shares one shader.
   scWorn/scBare are left in scope for the material wrappers: the scrape rim is primer, its core bare metal. */
function scuffable(mat, extra = '') {
  mat.onBeforeCompile = (sh) => {
    sh.vertexShader = 'attribute float scuff; varying float vScuff; varying vec3 vScP;\n' + sh.vertexShader.replace('#include <begin_vertex>', '#include <begin_vertex>\n  vScuff = scuff; vScP = position;');
    sh.fragmentShader = `varying float vScuff; varying vec3 vScP;
      float scH(vec2 p){ return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
      float scN(vec2 p){ vec2 i = floor(p), f = fract(p); f *= f * (3.0 - 2.0 * f); return mix(mix(scH(i), scH(i + vec2(1.0, 0.0)), f.x), mix(scH(i + vec2(0.0, 1.0)), scH(i + 1.0), f.x), f.y); }
    ` + sh.fragmentShader.replace('#include <color_fragment>', `#include <color_fragment>
      float scWorn = 0.0, scBare = 0.0;
      if (vScuff > 0.01) {
        float n = scN(vec2((vScP.x + vScP.z) * 2.6, vScP.y * 46.0)) * 0.6 + scN(vec2((vScP.x - vScP.z) * 8.0, vScP.y * 12.0)) * 0.4;
        float edge = vScuff - n, worn = smoothstep(0.0, 0.12, edge);
        vec3 metal = mix(vec3(0.02), vec3(0.17, 0.17, 0.18), scN(vec2((vScP.x + vScP.z) * 3.0, vScP.y * 60.0)));
        diffuseColor.rgb = mix(diffuseColor.rgb, metal, worn);
        totalEmissiveRadiance *= 1.0 - 0.8 * worn;
        scWorn = worn; scBare = smoothstep(0.05, 0.11, edge);
      }` + extra);
  };
  return mat;
}
const _matCache = {};
/* Car paint: glossy metallic base + three procedural layers in model space (the GLB has no uvs), all pure ALU:
   per-car wear (dull blotches, road film low on the body), hairline scratches (long, diagonal, wash-swirl arcs) and bump from the
   scratch height. Paint colours, scratch colours and seeds are uniforms set per material, so every racer shares one program. */
let _paintSeq = 0;
const _PAINT_DUST = new THREE.Vector3(0.052, 0.043, 0.034), _PAINT_CHALK = new THREE.Vector3(0.33, 0.34, 0.36); // road film and pale scratch tint (linear)
function paintMat(color) {
  const key = 'p' + color;
  if (!_matCache[key]) {
    const c = new THREE.Color(color), l = c.r * 0.3 + c.g * 0.6 + c.b * 0.1; c.lerp(new THREE.Color(l, l, l), 0.06).multiplyScalar(0.55); // real paint is duller than the HUD colour
    const m = scuffable(new THREE.MeshStandardMaterial({ color: c, metalness: 0.45, roughness: 0.16, envMapIntensity: 1.6, emissive: c, emissiveIntensity: 0.03 }));
    const rnd = mulberry32(((color | 0) ^ 0x9e3779b9) + ++_paintSeq * 7919);
    const seed = { value: new THREE.Vector4(1 + rnd() * 37, 1 + rnd() * 37, 1 + rnd() * 37, 1 + rnd() * 37) }; // domain offsets so rivals differ
    const wear = { value: 0.28 + rnd() * 0.6 }; // how tired this paint is (dull area + scratch density)
    const dust = { value: _PAINT_DUST }, chalk = { value: _PAINT_CHALK }, base = m.onBeforeCompile;
    m.onBeforeCompile = (sh) => {
      base(sh);
      Object.assign(sh.uniforms, { uPaintSeed: seed, uPaintWear: wear, uPaintDust: dust, uPaintChalk: chalk });
      sh.vertexShader = 'varying vec3 vScV;\n' + sh.vertexShader.replace('vScP = position;', 'vScP = position; vScV = (modelViewMatrix * vec4(position, 1.0)).xyz;');
      sh.fragmentShader = `uniform vec4 uPaintSeed; uniform float uPaintWear; uniform vec3 uPaintDust, uPaintChalk; varying vec3 vScV;
        float cpH3(vec3 p){ p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
        float cpN3(vec3 p){ vec3 i = floor(p), f = fract(p); f *= f * (3.0 - 2.0 * f);
          return mix(mix(mix(cpH3(i), cpH3(i + vec3(1.0, 0.0, 0.0)), f.x), mix(cpH3(i + vec3(0.0, 1.0, 0.0)), cpH3(i + 1.0), f.x), f.y),
                     mix(mix(cpH3(i + vec3(0.0, 0.0, 1.0)), cpH3(i + vec3(1.0, 0.0, 1.0)), f.x), mix(cpH3(i + vec3(0.0, 1.0, 1.0)), cpH3(i + 1.0), f.x), f.y), f.z); }
      ` + sh.fragmentShader.replace('#include <color_fragment>', `#include <color_fragment>
      // ambient wear: two octaves of 3D noise in model space (x forward, y up, z sideways) shifted by the car's seed
      vec3 cpW = vScP * vec3(0.82, 1.15, 0.82) + uPaintSeed.xyz * 17.0;
      float cpBig = cpN3(cpW) * 0.62 + cpN3(cpW * 2.6 + 4.1) * 0.38;
      float cpDull = smoothstep(0.40, 0.70, cpBig + (uPaintWear - 0.55) * 0.45); // oxidised, dull patches
      float cpSill = smoothstep(0.62, 0.20, vScP.y) * smoothstep(0.25, 0.72, cpBig + 0.2); // road film climbing from the sills
      float cpGrime = clamp(cpDull * 0.7 + cpSill * 0.65, 0.0, 1.0);
      // panel coords: x along the car, y + z wraps from sills over the roof, so scratches stay continuous across panels.
      // cpPx = metres per pixel: ridges widen to ~1.6 px with fwidth so hairlines neither alias nor vanish with distance
      vec2 cpQ = vec2(vScP.x, vScP.y + vScP.z * 0.85) + uPaintSeed.xy * 9.0;
      float cpPx = length(fwidth(cpQ)), cpHalo = smoothstep(0.015, 0.45, vScuff), cpFar = 1.0 - smoothstep(0.03, 0.12, cpPx);
      float cpDens = 0.3 + 0.7 * cpDull + 2.0 * cpHalo, cpSwD = 0.55 + 0.35 * cpDull + 1.6 * cpHalo; // more on worn panels and around crash scrapes
      // long hairline scratches along the car: 0.5 level-sets of noise stretched ~40:1, bent by a slow domain warp, in patches
      vec2 cpWq = vec2(scN(cpQ * 1.7 + 1.3), scN(cpQ * 1.9 + 7.1)) - 0.5;
      float cpN1 = scN(vec2(cpQ.x * 0.5, cpQ.y * 21.0 + cpQ.x * 1.2) + cpWq * vec2(1.8, 3.6));
      float cpL1 = (1.0 - smoothstep(0.0, max(0.032, fwidth(cpN1) * 0.8), abs(cpN1 - 0.5))) * smoothstep(0.42, 0.68, scN(cpQ * 1.15 + 13.0));
      // shorter cross scratches, rotated ~34° across the panels
      vec2 cpWq2 = vec2(scN(cpQ * 2.3 + 31.7), scN(cpQ * 2.1 + 17.4)) - 0.5;
      vec2 cpR = vec2(cpQ.x * 0.83 + cpQ.y * 0.56, cpQ.y * 0.83 - cpQ.x * 0.56);
      float cpN2 = scN(vec2(cpR.x * 1.1, cpR.y * 26.0) + cpWq2 * vec2(1.5, 4.0));
      float cpL2 = (1.0 - smoothstep(0.0, max(0.032, fwidth(cpN2) * 0.8), abs(cpN2 - 0.5))) * smoothstep(0.54, 0.76, scN(cpQ * 1.45 + 41.0));
      // wash swirls: one short curved arc in roughly half the 32 cm cells, faded out before the cell edges so the hash grid never shows
      vec2 cpS = cpQ * 3.1 + uPaintSeed.zw * 5.0, cpCi = floor(cpS), cpCf = fract(cpS);
      float cpH1 = scH(cpCi), cpH2 = scH(cpCi + 19.7);
      vec2 cpDv = cpCf - (0.5 + (vec2(cpH1, cpH2) - 0.5) * 0.3);
      float cpRr = length(cpDv * vec2(1.0, 1.0 + (cpH1 - 0.5) * 0.5));
      float cpArc = (1.0 - smoothstep(0.0, max(0.05, fwidth(cpRr) * 1.2), abs(cpRr - (0.24 + cpH1 * 0.2)))) * smoothstep(0.1, 0.55, sin(atan(cpDv.y, cpDv.x) * 2.0 + cpH1 * 12.0) * 0.5 + 0.5);
      float cpL3 = cpArc * smoothstep(0.0, 0.16, min(min(cpCf.x, 1.0 - cpCf.x), min(cpCf.y, 1.0 - cpCf.y))) * step(0.52, cpH2) * smoothstep(0.35, 0.65, scN(cpQ * 0.9 + 57.0));
      float cpScr = clamp(((cpL1 * 0.85 + cpL2 * 0.6) * cpDens + cpL3 * cpSwD * 0.7) * cpFar, 0.0, 1.0);
      // colour: dull patches lose a little depth + pick up dust, sills take road film, scratches turn slightly pale/chalky; self-glow fades with grime
      diffuseColor.rgb = mix(diffuseColor.rgb, mix(vec3(dot(diffuseColor.rgb, vec3(0.3, 0.6, 0.1))), diffuseColor.rgb, 0.78) * 0.86 + uPaintDust * 0.12, cpDull * 0.55);
      diffuseColor.rgb = mix(diffuseColor.rgb, uPaintDust, cpSill * 0.3);
      diffuseColor.rgb = mix(diffuseColor.rgb, mix(diffuseColor.rgb, uPaintChalk, 0.45), cpScr * 0.5);
      totalEmissiveRadiance *= 1.0 - 0.5 * cpGrime;`).replace('#include <roughnessmap_fragment>', `#include <roughnessmap_fragment>
      roughnessFactor = mix(roughnessFactor, 0.42, cpGrime * 0.75); // dull panels and road film scatter light instead of mirroring the street
      roughnessFactor = clamp(roughnessFactor + cpScr * 0.26, 0.0, 1.0); // scratches blur the reflection inside the groove
      roughnessFactor = mix(roughnessFactor, mix(0.55, 0.30, scBare), scWorn); // primer rim is matte, bare metal duller than paint`).replace('#include <metalnessmap_fragment>', `#include <metalnessmap_fragment>
      metalnessFactor = mix(metalnessFactor, 0.28, cpGrime * 0.45);
      metalnessFactor = mix(metalnessFactor, mix(0.18, 0.9, scBare), scWorn);`).replace('#include <normal_fragment_maps>', `#include <normal_fragment_maps>
      { // scratch grooves bend the view-space normal: bump gradient from screen derivatives of cpScr, no uv or tangent needed (r147 keeps normal in view space)
        float cpH = -cpScr, cpHx = dFdx(cpH), cpHY = dFdy(cpH);
        vec3 cpDx = dFdx(vScV), cpDy = dFdy(vScV), cpR1 = cross(cpDy, normal), cpR2 = cross(normal, cpDx);
        float cpDet = dot(cpDx, cpR1), cpSg = cpDet < 0.0 ? -1.0 : 1.0;
        normal = normalize(abs(cpDet) * normal - (cpHx * cpR1 + cpHY * cpR2) * (cpSg * 0.00045) + normal * 1e-12); // 1e-12*normal: no NaN where derivatives degenerate
      }`);
    };
    m.customProgramCacheKey = () => 'carpaint'; // seed/wear/dust are uniforms, so every racer's paint shares this one compiled program
    _matCache[key] = m;
  }
  return _matCache[key];
}
function lambert(color, side) {
  const key = 'l' + color + (side || '');
  if (!_matCache[key]) _matCache[key] = new THREE.MeshLambertMaterial({ color, side: side || THREE.FrontSide });
  return _matCache[key];
}
function basicMat(color) {
  const key = 'b' + color;
  if (!_matCache[key]) _matCache[key] = new THREE.MeshBasicMaterial({ color });
  return _matCache[key];
}
const GLASS_MAT = new THREE.MeshPhongMaterial({ color: 0x1a2a38, specular: 0x8aa6bc, shininess: 80, side: THREE.DoubleSide });
const TIRE_MAT = new THREE.MeshLambertMaterial({ color: 0x141516 });
const HUB_MAT = new THREE.MeshPhongMaterial({ color: 0xb9bdc3, specular: 0xffffff, shininess: 50 });
let _blobTex = null, _smokeTex = null;

function makePlateTex(text) {
  return canvasTex(160, 44, (g, W, H) => {
    g.fillStyle = '#f1efe7'; g.fillRect(0, 0, W, H);
    g.strokeStyle = '#17181a'; g.lineWidth = 4; g.strokeRect(3, 3, W - 6, H - 6);
    font(g, 30, '900', '"Arial Black","Arial Narrow",Arial,sans-serif');
    drawTextFit(g, text, W / 2, H / 2 + 2, W - 22, '#17181a');
  }, { aniso: 4 });
}

/* (the roadster race car lives in 25_roadster.js — traffic vehicles below) */

/* ---------------- traffic vehicles ---------------- */
const TRAFFIC_DEFS = {
  car: {
    w: 1.6, h: 1.46, l: 3.7, speed: [12.0, 18.0],
    variants: [{ color: '#d9dce0', vi: 0 }, { color: '#8e96a0', vi: 1 }, { color: '#1b1e24', vi: 2 }, { color: '#22345c', vi: 3 }, { color: '#5c1f24', vi: 4 }, { color: '#c9a22a', vi: 5 }, { color: '#3c4a46', vi: 6 }],
  },
  rickshaw: {
    w: 1.42, h: 1.86, l: 2.95, speed: [9.6, 13.2],
    variants: [{ color: '#1f8a4a', color2: '#141518', vi: 0 }, { color: '#d8a21e', color2: '#141518', vi: 1 }, { color: '#c0392b', color2: '#141518', vi: 2 }],
  },
  truck: {
    w: 2.3, h: 3.05, l: 6.9, speed: [8.5, 12.5],
    variants: [{ color: '#2a7f95', color2: '#e0a41e', label: 'LAHORE CARGO', vi: 0 }, { color: '#c94a2a', color2: '#1f8a6a', label: 'SHAHI FREIGHT', vi: 1 }, { color: '#3e9a56', color2: '#c8322a', label: 'PAK EXPRESS', vi: 2 }],
  },
  bus: {
    w: 2.52, h: 3.16, l: 11.2, speed: [9.5, 13.5],
    variants: [{ color: '#d95a1e', color2: '#f2efe8', label: 'LAHORE METRO', vi: 0 }, { color: '#2f7a4a', color2: '#f2efe8', label: 'PUNJAB ROADS', vi: 1 }],
  },
};
/* Low-poly traffic: two shared meshes per kind/variant —
   `body` (vertex coloured, lit) and `glow` (unlit: lamps, windows and painted panels from a small atlas).
   Model frame: +z = front, y = 0 road; everything stays inside the TRAFFIC_DEFS w/h/l box used for collisions. */
const ATLAS_SIZE = 512;
const ATLAS = {
  side: { x: 0, y: 0, w: 512, h: 160 },
  rear: { x: 0, y: 170, w: 256, h: 256 },
  board: { x: 264, y: 170, w: 248, h: 90 },
  plate: { x: 264, y: 270, w: 160, h: 44 },
  white: { x: 0, y: 440, w: 72, h: 72 }, // plain texels for the lamps
};
// one material for everything on a vehicle: `uv` holds roughness and metalness per part (TRAFFIC_MR). Road dirt climbs from the sills, rain streaks run
// down the sides, and a trace of self-light keeps vehicles from sinking into the night
function trafficMat() {
  const m = scuffable(new THREE.MeshStandardMaterial({ vertexColors: true, envMapIntensity: 1.3 }), `
      diffuseColor.rgb = mix(vec3(dot(diffuseColor.rgb, vec3(0.3, 0.6, 0.1))), diffuseColor.rgb, 0.78);
      float along = vScP.x + vScP.z, dirt = scN(vec2(along * 2.3, vScP.y * 3.0)) * 0.6 + scN(vec2(along * 11.0, vScP.y * 9.0)) * 0.4;
      dirt = smoothstep(0.95, 0.1, vScP.y + dirt * 0.55) * 0.7 + smoothstep(0.45, 1.0, scN(vec2(along * 16.0, vScP.y * 1.1))) * 0.3 * (1.0 - abs(normalize(cross(dFdx(vScP), dFdy(vScP))).y));
      dirt *= smoothstep(0.02, 0.3, vMR.x) * 0.8 + 0.2;
      diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.03, 0.025, 0.02), dirt);
      totalEmissiveRadiance += diffuseColor.rgb * 0.05;`), base = m.onBeforeCompile;
  m.onBeforeCompile = (sh) => {
    base(sh);
    sh.vertexShader = 'varying vec2 vMR;\n' + sh.vertexShader.replace('vScP = position;', 'vScP = position; vMR = uv;');
    sh.fragmentShader = 'varying vec2 vMR;\n' + sh.fragmentShader.replace('#include <roughnessmap_fragment>', 'float roughnessFactor = mix(vMR.x, 0.95, dirt);').replace('#include <metalnessmap_fragment>', 'float metalnessFactor = vMR.y * (1.0 - dirt);');
  };
  m.customProgramCacheKey = () => 'traffic';
  return m;
}
const TRAFFIC_BODY_MAT = trafficMat();

/* ---- atlas art ---- */
const BOLD = '"Arial Black","Arial Narrow",Arial,sans-serif';
function rosette(g, x, y, r, c1, c2) {
  const petals = (n, rad, len, wid, col, off = 0) => { for (let k = 0; k < n; k++) { g.save(); g.translate(x, y); g.rotate((k + off) * TAU / n); g.fillStyle = col; g.beginPath(); g.ellipse(rad, 0, len, wid, 0, 0, TAU); g.fill(); g.strokeStyle = 'rgba(20,10,14,0.55)'; g.lineWidth = 1; g.stroke(); g.restore(); } };
  petals(8, r * 0.78, r * 0.3, r * 0.17, '#2c7a4e', 0.5); petals(8, r * 0.62, r * 0.36, r * 0.24, c1); petals(8, r * 0.46, r * 0.22, r * 0.1, '#f3e3bd');
  g.fillStyle = c2; g.beginPath(); g.arc(x, y, r * 0.36, 0, TAU); g.fill(); petals(6, r * 0.18, r * 0.12, r * 0.08, '#f0b030');
}
/* years on the road: plank joints, faded and chipped paint, rain streaks, dust along the bottom */
function wear(g, { x, y, w, h }, planks) {
  const rnd = mulberry32(x * 7 + w * 3 + h), px = (a) => x + rnd() * w * a;
  g.save(); g.beginPath(); g.rect(x, y, w, h); g.clip();
  for (let k = 1; k < planks; k++) { g.fillStyle = 'rgba(8,5,5,0.6)'; g.fillRect(x, y + h * k / planks, w, 1.4); g.fillStyle = 'rgba(255,240,210,0.13)'; g.fillRect(x, y + h * k / planks + 1.4, w, 0.8); }
  for (let k = 0; k < w * h / 420; k++) { g.fillStyle = `rgba(${rnd() < 0.7 ? '30,20,16' : '190,175,150'},${0.1 + rnd() * 0.35})`; g.fillRect(px(1), y + rnd() * h, 0.6 + rnd() * 4, 0.5 + rnd() * 1.6); }
  for (let k = 0; k < w / 7; k++) { const sx = px(1), l = h * (0.15 + rnd() * 0.6), gr = g.createLinearGradient(0, y, 0, y + l); gr.addColorStop(0, `rgba(15,10,8,${0.15 + rnd() * 0.3})`); gr.addColorStop(1, 'rgba(15,10,8,0)'); g.fillStyle = gr; g.fillRect(sx, y, 1 + rnd() * 4, l); }
  const gr = g.createLinearGradient(0, y, 0, y + h); gr.addColorStop(0, 'rgba(20,14,10,0.25)'); gr.addColorStop(0.2, 'rgba(20,14,10,0.05)'); gr.addColorStop(0.6, 'rgba(60,48,34,0.1)'); gr.addColorStop(1, 'rgba(48,38,28,0.7)');
  g.fillStyle = gr; g.fillRect(x, y, w, h); g.restore();
}
/* Pakistani truck-art panel: striped border, scallops, rosettes, name cartouche */
function jinglePanel(g, { x, y, w, h }, spec, lines) {
  g.save(); g.beginPath(); g.rect(x, y, w, h); g.clip(); g.translate(x, y);
  g.fillStyle = spec.color; g.fillRect(0, 0, w, h);
  const b = 9, pal = ['#d8a52c', '#a83226', '#d9cfb4', '#1f7568'];
  for (let i = 0; i * b < 2 * (w + h); i++) {
    g.fillStyle = pal[i % 4];
    if (i * b < w) { g.fillRect(i * b, 0, b, b); g.fillRect(i * b, h - b, b, b); }
    if (i * b < h) { g.fillRect(0, i * b, b, b); g.fillRect(w - b, i * b, b, b); }
  }
  for (const [r, col] of [[9, '#d9cfb4'], [7.6, spec.color2], [4, '#d8a52c']]) { g.fillStyle = col; for (let sx = b + 9; sx < w - b; sx += 18) { g.beginPath(); g.arc(sx, h - b, r, Math.PI, 0); g.fill(); g.beginPath(); g.arc(sx, b, r, 0, Math.PI); g.fill(); } }
  const r = Math.min(w, h) * 0.17;
  for (const sx of [b + r + 12, w - b - r - 12]) for (const sy of [h * 0.32, h * 0.68]) rosette(g, sx, sy, r, sy < h / 2 ? '#c9402f' : '#d8902c', '#7a1f2a');
  // vines between the flowers and the name
  g.strokeStyle = '#d9cfb4'; g.lineWidth = 1.6;
  for (const m of [-1, 1]) for (const n of [-1, 1]) { g.beginPath(); g.moveTo(w / 2 + m * w * 0.3, h / 2 + n * h * 0.27); g.bezierCurveTo(w / 2 + m * w * 0.2, h / 2 + n * h * 0.42, w / 2 + m * w * 0.12, h / 2 + n * h * 0.2, w / 2 + m * 4, h / 2 + n * h * 0.31); g.stroke(); for (let k = 1; k < 5; k++) { g.fillStyle = k % 2 ? '#2c7a4e' : '#d8a52c'; g.beginPath(); g.ellipse(w / 2 + m * w * (0.3 - k * 0.055), h / 2 + n * h * (0.31 + 0.03 * (k % 2)), 4.5, 2, m * n * 0.7, 0, TAU); g.fill(); } }
  const cw = w * 0.52, ch = h * 0.4;
  g.fillStyle = '#1a1220'; rr(g, (w - cw) / 2, (h - ch) / 2, cw, ch, 14); g.fill();
  g.strokeStyle = '#d8a52c'; g.lineWidth = 3; g.stroke(); g.strokeStyle = '#a83226'; g.lineWidth = 1.2; rr(g, (w - cw) / 2 + 5, (h - ch) / 2 + 5, cw - 10, ch - 10, 10); g.stroke();
  font(g, Math.round(ch * 0.42), '900', BOLD); drawTextFit(g, lines[0], w / 2, h / 2 - ch * 0.14, cw - 24, '#efe2b4');
  font(g, Math.round(ch * 0.22), '700', 'Arial, sans-serif'); drawTextFit(g, lines[1], w / 2, h / 2 + ch * 0.26, cw - 30, '#d8a52c');
  g.restore(); wear(g, { x, y, w, h }, h > 100 ? 7 : 1);
}
function makeTrafficAtlas(kind, spec) {
  const res = kind === 'car' ? 1 : 2; // a car only uses its plate
  return canvasTex(ATLAS_SIZE * res, ATLAS_SIZE * res, (g) => {
    const W = ATLAS_SIZE, H = ATLAS_SIZE; g.scale(res, res);
    g.fillStyle = spec.color; g.fillRect(0, 0, W, H);
    g.fillStyle = '#fff'; g.fillRect(ATLAS.white.x, ATLAS.white.y, ATLAS.white.w, ATLAS.white.h);
    const { side: S, rear: R, board: B, plate: N } = ATLAS;
    g.fillStyle = '#f1efe7'; g.fillRect(N.x, N.y, N.w, N.h);
    font(g, 30, '900', BOLD); drawTextFit(g, `LEA ${1204 + spec.vi * 737}`, N.x + N.w / 2, N.y + N.h / 2 + 2, N.w - 16, '#17181a');
    g.fillStyle = '#0b0d16'; g.fillRect(B.x, B.y, B.w, B.h);
    if (kind === 'truck') {
      jinglePanel(g, S, spec, [spec.label, 'LAHORE · MULTAN · KARACHI']);
      jinglePanel(g, R, spec, [spec.label, 'KEEP DISTANCE']);
      jinglePanel(g, B, { color: spec.color2, color2: spec.color }, [spec.label.split(' ')[0], '★ ★ ★']);
    } else if (kind === 'bus') {
      // lit saloon: ceiling with a light strip, far windows, seat backs, grab rail and passengers. The strip is squashed to a third along the bus, so everything is drawn tall
      const n = 9, cw = S.w / n, rnd = mulberry32(50 + spec.vi), pick = (a) => a[Math.floor(rnd() * a.length)], ell = (x, y, rx, ry, c) => { g.fillStyle = c; g.beginPath(); g.ellipse(x, y, rx, ry, 0, 0, TAU); g.fill(); };
      const Y = S.y, kx = cw / 1.05, ky = S.h / 0.88; // pixels per metre
      g.save(); g.beginPath(); g.rect(S.x, S.y, S.w, S.h); g.clip();
      const gr = g.createLinearGradient(0, Y, 0, Y + S.h); gr.addColorStop(0, '#d9cda8'); gr.addColorStop(0.25, '#a89468'); gr.addColorStop(1, '#4a3a26'); g.fillStyle = gr; g.fillRect(S.x, Y, S.w, S.h);
      g.fillStyle = '#fff4d4'; g.fillRect(S.x, Y + 8, S.w, 7);
      for (let i = 0; i < n; i++) {
        const X = S.x + i * cw;
        g.fillStyle = '#1b2027'; g.fillRect(X + 9, Y + 38, cw - 18, 78); g.fillStyle = 'rgba(120,140,170,0.16)'; g.fillRect(X + 9, Y + 38, cw - 18, 20);
        for (const u of [0.27, 0.75]) {
          const cx = X + u * cw;
          g.fillStyle = spec.vi ? '#1f4a35' : '#5a2a1c'; rr(g, cx - 0.2 * kx, Y + 0.5 * ky, 0.4 * kx, S.h, 8); g.fill(); g.fillStyle = 'rgba(255,240,200,0.16)'; g.fillRect(cx - 0.18 * kx, Y + 0.51 * ky, 0.36 * kx, 3);
          if (rnd() < 0.6) {
            const px = cx + (rnd() - 0.5) * 4, hy = Y + (0.36 + rnd() * 0.08) * ky, skin = pick(['#7a5236', '#8f6242', '#5f3f2a']), cloth = pick(['#38465a', '#6b3a34', '#7a7468', '#3f5a48', '#4a3d58']);
            g.fillStyle = cloth; rr(g, px - 0.2 * kx, hy + 0.19 * ky, 0.4 * kx, S.h, 11); g.fill(); ell(px, hy + 0.15 * ky, 0.05 * kx, 0.09 * ky, skin); ell(px, hy, 0.085 * kx, 0.13 * ky, skin); ell(px + 1, hy - 0.05 * ky, 0.095 * kx, 0.1 * ky, '#17120f');
          }
        }
        g.strokeStyle = '#c9b26a'; g.lineWidth = 1.5; g.beginPath(); g.moveTo(X + cw * 0.5, Y); g.lineTo(X + cw * 0.5, Y + S.h); g.stroke();
        g.fillStyle = 'rgba(215,230,255,0.10)'; g.beginPath(); g.moveTo(X + cw * 0.2, Y + S.h); g.lineTo(X + cw * 0.55, Y); g.lineTo(X + cw * 0.8, Y); g.lineTo(X + cw * 0.45, Y + S.h); g.fill(); // street light on the pane
        g.fillStyle = '#0c0d10'; g.fillRect(X - 2.5, Y, 5, S.h);
      }
      g.fillStyle = 'rgba(20,22,26,0.7)'; g.fillRect(S.x, Y + 28, S.w, 2.5); g.restore(); wear(g, S, 1); // the sliding vent's rail
      font(g, 46, '900', BOLD); drawTextFit(g, spec.label, B.x + B.w / 2, B.y + B.h / 2, B.w - 20, '#ffc53a');
      g.fillStyle = '#0c1526'; g.fillRect(R.x, R.y, R.w, R.h);
      g.fillStyle = 'rgba(150,190,255,0.16)'; g.beginPath(); g.moveTo(R.x + 30, R.y + R.h); g.lineTo(R.x + 130, R.y); g.lineTo(R.x + 190, R.y); g.lineTo(R.x + 90, R.y + R.h); g.fill();
    } else if (kind === 'rickshaw') {
      jinglePanel(g, S, { color: spec.color, color2: '#e8402e' }, ['LAHORE', '★ ★ ★']);
    }
  }, { aniso: 4 });
}

/* ---- modelling helpers (on top of Batch) ---- */
const LAMP_W = [0xfff0d0, 2.6], LAMP_R = [0xff2a18, 3.0], LAMP_A = [0xffa52a, 2.0];
const DARK = 0x15171d;
function lampBox(g, [col, k], x, y, z0, z1, w, h) {
  for (const cx of x ? [x, -x] : [0]) { g.tint(col, k).taper(y - h / 2, y + h / 2, [z0, z1, w, cx]); g.uv.fill(0.07, g.uv.length - 48); }
}
/* textured panel on one face; `at` = distance of that face from the centre, a0..a1 = extent along z (sides) or half-width (front / rear) */
function decal(g, face, at, y0, y1, a0, a1, reg, k = 0.8) {
  const u0 = reg.x / ATLAS_SIZE, u1 = (reg.x + reg.w) / ATLAS_SIZE, v1 = 1 - reg.y / ATLAS_SIZE, v0 = 1 - (reg.y + reg.h) / ATLAS_SIZE;
  const uv = [[u0, v0], [u1, v0], [u1, v1], [u0, v1]];
  g.tint(0xffffff, k);
  if (face === 'sides') {
    g.quad([at, y0, a1], [at, y0, a0], [at, y1, a0], [at, y1, a1], uv);
    g.quad([-at, y0, a0], [-at, y0, a1], [-at, y1, a1], [-at, y1, a0], uv);
  } else if (face === 'front') g.quad([-a1, y0, at], [a1, y0, at], [a1, y1, at], [-a1, y1, at], uv);
  else g.quad([a1, y0, -at], [-a1, y0, -at], [-a1, y1, -at], [a1, y1, -at], uv);
}

/* add a model's geometry in the current tint; its uvs sit on the plain white texel, which is also how breakLamp knows a lamp */
function stamp(batch, geo, mr = [0.07, 0.07]) {
  const p = geo.attributes.position.array, n = geo.attributes.normal.array, base = batch.p.length / 3;
  for (let i = 0; i < p.length; i += 3) { batch.p.push(p[i], p[i + 1], p[i + 2]); batch.n.push(n[i], n[i + 1], n[i + 2]); batch.c.push(...batch.rgb); batch.uv.push(...mr); batch.idx.push(base + i / 3); }
}
/* a vehicle from tools/build_traffic.py: one geometry per material, coloured here. Lamps go to the unlit `glow` mesh */
const TRAFFIC_GLB = { car: HATCH_GLB, rickshaw: RICKSHAW_GLB, truck: TRUCK_GLB, bus: BUS_GLB };
const TRAFFIC_COLOR = { dark: DARK, chrome: 0x686e76, amber: 0xc8640f, glass: 0x4c5a68, gold: 0xa67a1e, red: 0xc42a20, seat: 0x7a1f1f, shirt: 0x3a5a80, cloth: 0x857d6e, skin: 0xa36a3d };
const TRAFFIC_MR = { paint: [0.32, 0.3], paint2: [0.36, 0.25], canvas: [0.92, 0], glass: [0.05, 1], dark: [0.66, 0], chrome: [0.2, 0.95], amber: [0.12, 0], gold: [0.4, 0.35], red: [0.7, 0], seat: [0.5, 0], shirt: [0.95, 0], cloth: [0.95, 0], skin: [0.7, 0], tyre: [0.88, 0], rim: [0.42, 0.75] };
const _trafficGeos = {};
function stampVehicle(b, g, kind, spec) {
  const geos = _trafficGeos[kind] || (_trafficGeos[kind] = glbGeos(TRAFFIC_GLB[kind])), lamps = { lampF: LAMP_W, lampR: LAMP_R, lampA: LAMP_A };
  for (const m in geos) {
    if (lamps[m]) { stamp(g.tint(...lamps[m]), geos[m]); continue; }
    const c0 = b.c.length;
    stamp(b.tint(m === 'paint' ? spec.color : m === 'paint2' ? spec.color2 : TRAFFIC_COLOR[m]), geos[m], TRAFFIC_MR[m === 'paint2' && kind === 'rickshaw' ? 'canvas' : m]);
    if (m === 'glass') { // sky in the top of the windows
      geos[m].computeBoundingBox(); const { min, max } = geos[m].boundingBox;
      for (let i = c0; i < b.c.length; i++) b.c[i] *= 0.7 + 1.6 * ((b.p[i - i % 3 + 1] - min.y) / (max.y - min.y)) ** 2;
    } else if (m === 'paint' || m === 'paint2') for (let i = c0; i < b.c.length; i++) b.c[i] *= 0.52 + 0.34 * Math.max(0, b.n[i - i % 3 + 1]); // panels facing the sky catch more light
  }
}

/* ---- painted panels, plates and signs on top of the models ---- */
const TRAFFIC_MODELS = {
  car(g, spec) {
    decal(g, 'rear', 1.79, 0.62, 0.73, 0, 0.23, ATLAS.plate, 0.5); decal(g, 'front', 1.852, 0.35, 0.46, 0, 0.23, ATLAS.plate, 0.5);
    if (spec.vi === 5) lampBox(g, LAMP_A, 0, 1.44, -0.5, -0.3, 0.5, 0.05);      // taxi roof light
  },
  rickshaw(g) {
    decal(g, 'sides', 0.708, 0.64, 0.92, -1.35, -0.56, ATLAS.side, 0.4); decal(g, 'rear', 1.432, 1.02, 1.44, 0, 0.5, ATLAS.side, 0.4); decal(g, 'rear', 1.434, 0.46, 0.58, 0, 0.23, ATLAS.plate, 0.5);
  },
  truck(g) {
    decal(g, 'sides', 1.1, 1.11, 2.68, -3.33, 1.09, ATLAS.side, 0.36); decal(g, 'rear', 3.37, 1.11, 2.68, 0, 1.04, ATLAS.rear, 0.36);
    // crown art follows the crown's forward slope
    decal(g, 'front', 3.345, 2.5, 2.86, 0, 0.86, ATLAS.board, 0.4);
    for (const vi of [0, 1]) g.p[g.p.length - 12 + vi * 3 + 2] = 3.176;
    decal(g, 'rear', 3.45, 0.59, 0.71, 0, 0.23, ATLAS.plate, 0.5);
  },
  bus(g) {
    decal(g, 'sides', 1.236, 1.5, 2.38, -5.3, 4.16, ATLAS.side, 0.82);
    decal(g, 'rear', 5.555, 1.5, 2.38, 0, 1.0, ATLAS.rear, 0.9);
    decal(g, 'rear', 5.56, 0.98, 1.26, 0, 0.74, ATLAS.board, 1.1); decal(g, 'front', 5.52, 2.51, 2.8, 0, 0.94, ATLAS.board, 1.3);
    decal(g, 'rear', 5.595, 0.45, 0.59, 0, 0.26, ATLAS.plate, 0.5); decal(g, 'front', 5.596, 0.45, 0.59, 0, 0.26, ATLAS.plate, 0.5);
  },
};

const _trafficCache = {};
function getTrafficAsset(kind, variantIdx) {
  const key = kind + '|' + variantIdx;
  if (_trafficCache[key]) return _trafficCache[key];
  const spec = TRAFFIC_DEFS[kind].variants[variantIdx];
  const b = new Batch(), g = new Batch();
  stampVehicle(b, g, kind, spec); TRAFFIC_MODELS[kind](g, spec);
  // baked ground occlusion: paint darkens towards the road
  for (let i = 0; i < b.c.length; i++) b.c[i] *= 0.45 + 0.55 * clamp(b.p[i - i % 3 + 1] / 0.9, 0, 1);
  // atlas texels below HDR (bus saloon strip lights, lit windows, sign boards) get a gentle bloom lift; the lamp vertex colours are
  // already > 1 and are excluded by maxIn so they keep their own brightness
  const glowMat = bloomMat(new THREE.MeshBasicMaterial({ map: makeTrafficAtlas(kind, spec), vertexColors: true, toneMapped: false }), { gain: 1.3, lo: 0.3, hi: 0.6, maxIn: 1.0, key: 'trafficGlow' });
  _trafficCache[key] = { body: b.build(TRAFFIC_BODY_MAT, kind), glow: g.build(glowMat, kind + 'Glow') };
  return _trafficCache[key];
}
/* wheels that spin: one model, scaled, in one instanced draw call for everything on the map.
   r = radius, w = width, axles = [half the track, z], same as in tools/build_traffic.py (a rickshaw's front wheel is two halves) */
const TRAFFIC_WHEELS = {
  car: { r: 0.275, w: 0.17, axles: [[0.69, 1.19], [0.69, -1.16]] },
  rickshaw: { r: 0.25, w: 0.13, axles: [[0.035, 1.1], [0.6, -0.95]] },
  truck: { r: 0.46, w: 0.28, axles: [[0.98, 2.25], [0.98, -1.55], [0.98, -2.6]] },
  bus: { r: 0.48, w: 0.28, axles: [[1.08, 3.45], [1.08, -3.25]] },
};
const wheeled = []; // every traffic vehicle group, parked ones in side streets too
let trafficWheels = null, _trafficWheelGeo = null, _trafficWheelMat = null;
function setupTrafficWheels() {
  if (trafficWheels) { scene.remove(trafficWheels); trafficWheels.dispose(); trafficWheels = null; }
  if (!_trafficWheelGeo) {
    const parts = glbGeos(HATCH_GLB, 'wheel'), b = new Batch();
    stamp(b.tint(0x121318), parts.tyre, TRAFFIC_MR.tyre); stamp(b.tint(0x0c0d11), parts.dark, TRAFFIC_MR.dark); stamp(b.tint(0x343a42), parts.rim, TRAFFIC_MR.rim); stamp(b.tint(0x5a616b), parts.chrome, TRAFFIC_MR.chrome);
    _trafficWheelGeo = b.build().geometry; _trafficWheelMat = trafficMat(); // one material of its own: r147 rebuilds one shared with plain meshes over and over
  }
  const total = wheeled.reduce((n, g) => n + TRAFFIC_WHEELS[g.userData.kind].axles.length * 2, 0);
  if (!total) return;
  trafficWheels = new THREE.InstancedMesh(_trafficWheelGeo, _trafficWheelMat, total);
  trafficWheels.name = 'trafficWheels'; trafficWheels.frustumCulled = false; trafficWheels.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
  scene.add(trafficWheels);
}
const _whM = new THREE.Matrix4(), _whL = new THREE.Matrix4(), _whE = new THREE.Euler(), _whS = new THREE.Vector3();
function updateTrafficWheels() {
  if (!trafficWheels) return;
  let n = 0;
  for (const g of wheeled) {
    if (!g.visible || Math.abs(g.position.x - P.x) > 260 || Math.abs(g.position.z - P.z) > 260) continue; // a few pixels beyond that
    const W = TRAFFIC_WHEELS[g.userData.kind];
    g.updateMatrix(); _whS.set(W.w / 0.17, W.r / 0.275, W.r / 0.275);
    for (const [x, z] of W.axles) for (const s of [1, -1]) {
      _whL.makeRotationFromEuler(_whE.set(s * g.userData.roll / W.r, s > 0 ? 0 : Math.PI, 0, 'YXZ')).scale(_whS).setPosition(s * x, W.r, z);
      trafficWheels.setMatrixAt(n++, _whM.multiplyMatrices(g.matrix, _whL));
    }
  }
  trafficWheels.count = n; trafficWheels.instanceMatrix.needsUpdate = true;
}
const _trafficShadowGeo = {}, _trafficShadowMat = new THREE.MeshBasicMaterial({ map: _blobTex || (_blobTex = makeBlobTex()), transparent: true, opacity: 0.5, depthWrite: false, color: 0x000000 });
function makeTrafficMesh(kind, variantIdx) {
  const def = TRAFFIC_DEFS[kind];
  const a = getTrafficAsset(kind, variantIdx);
  const group = new THREE.Group();
  const body = a.body.clone(), glow = a.glow.clone();
  body.castShadow = true;
  group.add(body, glow);
  const sk = def.w + 'x' + def.l;
  const sh = new THREE.Mesh(_trafficShadowGeo[sk] || (_trafficShadowGeo[sk] = new THREE.PlaneGeometry(def.w + 0.7, def.l + 0.7)), _trafficShadowMat);
  sh.rotation.x = -Math.PI / 2; sh.position.y = 0.04; sh.renderOrder = 1;
  group.add(sh);
  group.userData = { kind, skin: [body, glow], halfLen: def.l / 2, halfWid: def.w / 2, lamps: 0, roll: 0 }; // roll = metres rolled
  wheeled.push(group);
  return group;
}

/* ---------------- crash damage (every racer and traffic vehicle) ----------------
   group.userData: skin = meshes that crumple, turned = roadster model frame (+x forward), lamps = broken lamps,
   one bit each: 1 front right, 2 front left, 4 rear right, 8 rear left.
   Vehicles share geometry, so a mesh gets its own copy on its first dent and repairCar gives the shared one back. */
const DENT_MAX = 0.42; // m, deepest a panel can be pushed in, however many hits it takes
/* flat panels have vertices only at their corners: split every edge longer than maxE. Edges split at their midpoint in both
   triangles that share them, so no cracks open. Cached on the shared geometry. */
function fineGeo(geo, maxE) {
  if (geo.userData.fine) return geo.userData.fine;
  const src = geo.index ? geo.toNonIndexed() : geo, names = ['position', 'uv', 'color'].filter((n) => src.attributes[n]);
  const out = names.map(() => []), get = (i) => names.map((n) => { const a = src.attributes[n], k = a.itemSize; return Array.from(a.array.subarray(i * k, i * k + k)); });
  const len = (a, b) => Math.hypot(a[0][0] - b[0][0], a[0][1] - b[0][1], a[0][2] - b[0][2]);
  const split = (a, b, c) => {
    const ab = len(a, b), bc = len(b, c), ca = len(c, a), m = Math.max(ab, bc, ca);
    if (m <= maxE) { for (const v of [a, b, c]) v.forEach((x, k) => out[k].push(...x)); return; }
    if (m !== ab) { if (m === bc) split(b, c, a); else split(c, a, b); return; }
    const mid = a.map((x, k) => x.map((q, j) => (q + b[k][j]) / 2));
    split(a, mid, c); split(mid, b, c);
  };
  for (let i = 0; i < src.attributes.position.count; i += 3) split(get(i), get(i + 1), get(i + 2));
  const g = new THREE.BufferGeometry();
  names.forEach((n, k) => g.setAttribute(n, new THREE.Float32BufferAttribute(out[k], src.attributes[n].itemSize)));
  g.setAttribute('scuff', new THREE.Float32BufferAttribute(new Float32Array(out[0].length / 3), 1));
  creaseNormals(g); g.computeBoundingSphere();
  return (geo.userData.fine = g);
}
const dentGeo = (mesh, u) => fineGeo(mesh.geometry, u.turned ? 0.3 : u.halfLen / 5);
function ownGeo(mesh, u) {
  if (!mesh.userData.base) { const g = dentGeo(mesh, u).clone(); mesh.userData.base = mesh.geometry; mesh.geometry = g; }
  return mesh.geometry;
}
/* dent a vehicle at (x, z) in its own frame (+x left, +z forward), pushed along (ix, iz); `hit` = closing speed, m/s */
function dentCar(group, x, z, ix, iz, hit) {
  const u = group.userData;
  const end = Math.abs(iz) > Math.abs(ix);
  if (end) z = -Math.sign(iz) * u.halfLen; else x = -Math.sign(ix) * u.halfWid;
  const depth = clamp((hit - 2.5) * 0.026, 0, DENT_MAX), wear = clamp(0.35 + hit * 0.03, 0, 0.8), grow = 0.75 + Math.min(hit, 22) * 0.03;
  const rx = end ? grow : 0.9, rz = end ? 1.1 : grow * 1.25, y0 = u.halfLen > 3 ? 1.0 : 0.62, ry = u.halfLen > 3 ? 1.1 : 0.7;
  // centre of the impact in raw geometry coordinates + radius for the localized normal rebuild
  const cx = u.turned ? z : x, cz = u.turned ? -x : z, cr = Math.max(rx, rz, ry) * 1.15 + 0.28;
  for (const mesh of u.skin) {
    const g = ownGeo(mesh, u), p = g.attributes.position.array, b = mesh.userData.base.userData.fine.attributes.position.array, sc = g.attributes.scuff.array;
    let moved = false;
    for (let i = 0; i < p.length; i += 3) {
      const bx = b[i], by = b[i + 1], bz = b[i + 2], gx = u.turned ? -bz : bx, gz = u.turned ? bx : bz;
      const q = ((gx - x) / rx) ** 2 + ((gz - z) / rz) ** 2 + ((by - y0) / ry) ** 2;
      if (q > 1.5) continue;
      const ws = 1 - q / 1.5; sc[i / 3] = Math.min(0.85, sc[i / 3] + ws * wear);
      if (q >= 1 || !depth) continue;
      // crumple: folds from the position alone, so corners shared by neighbouring triangles move together
      const r = 0.5 + 0.3 * Math.sin(bx * 13.1 + by * 9.3 + bz * 5.7) + 0.2 * Math.sin(bx * -21.7 + by * 17.9 + bz * 29.3), w = (1 - q) * depth * (0.55 + 0.9 * r);
      let ox = p[i] - bx + (u.turned ? iz : ix) * w, oz = p[i + 2] - bz + (u.turned ? -ix : iz) * w;
      const k = Math.min(1, DENT_MAX / (Math.hypot(ox, oz) || 1)); ox *= k; oz *= k;
      p[i] = bx + ox; p[i + 2] = bz + oz;
      p[i + 1] = by + clamp(p[i + 1] - by + (r - 0.4) * w * 0.5, -0.12, 0.12);
      moved = true;
    }
    g.attributes.position.needsUpdate = g.attributes.scuff.needsUpdate = true;
    if (moved) creaseNormals(g, cx, y0, cz, cr); // only rebuild normals around the crumpled patch (was the whole mesh on every hit)
  }
  if (hit > 7 && Math.abs(z) > u.halfLen * 0.6) breakLamp(group, (x > 0 ? 1 : 0) + (z > 0 ? 0 : 2));
}
/* k: 0 front right, 1 front left, 2 rear right, 3 rear left */
function breakLamp(group, k) {
  const u = group.userData, left = k & 1 ? 1 : -1, front = k < 2;
  if (u.lamps & (1 << k)) return;
  u.lamps |= 1 << k;
  if (u.turned) {
    const g = ownGeo(front ? u.ledF : u.ledR, u), p = g.attributes.position.array;
    for (let i = 0; i < p.length; i += 9) if (-(p[i + 2] + p[i + 5] + p[i + 8]) * left > 0) p.fill(0, i, i + 9); // that side's lens is gone
    g.attributes.position.needsUpdate = true;
    if (front) { u.halos[left > 0 ? 0 : 1].visible = false; u.beams[0].scale.x = 3.6; u.beams[0].position.x = -left * 0.8; }
  } else {
    const g = ownGeo(u.skin[1], u), b = u.skin[1].userData.base.userData.fine.attributes.position.array, uv = g.attributes.uv.array, c = g.attributes.color.array;
    for (let i = 0; i < c.length; i += 3) { // lamps are the plain white atlas texels at the ends, below the windows
      const z = b[i + 2] * (front ? 1 : -1);
      if (uv[i / 3 * 2] < 0.075 && uv[i / 3 * 2 + 1] < 0.15 && z > u.halfLen - 0.45 && b[i + 1] < 1.2 && b[i] * left > 0) c.fill(0.015, i, i + 3);
    }
    g.attributes.color.needsUpdate = true;
  }
}
function repairCar(group) {
  const u = group.userData;
  for (const mesh of u.skin) if (mesh.userData.base) { mesh.geometry.dispose(); mesh.geometry = mesh.userData.base; mesh.userData.base = null; }
  u.lamps = 0;
  if (u.turned) { u.halos.forEach((h) => { h.visible = true; }); u.beams[0].scale.x = 6.2; u.beams[0].position.x = 0; }
}
