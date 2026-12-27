/* =========================================================
   WORLD: route, road, Lahore-style streetscape at night (all procedural)
   ========================================================= */
const STEP = 1;
const ROAD_HALF = 11.0, SIDEWALK = 4.6, CURB_H = 0.2;
const RACE_LANES = [2.0, 5.6, 9.2];
// divided roads: a median, then the oncoming carriageway. RIGHT = distance from the route line to the right-hand kerb
const MED = MAP.divided ? 3 : 0, RIGHT = ROAD_HALF + MED;
const ONC_LANES = MAP.divided ? [-5, -8.6, -12.2] : [-2.2, -6.0, -9.4];
const edgeD = (side, out) => (side > 0 ? ROAD_HALF + out : -(RIGHT + out)); // `out` metres outside the kerb on that side
const within = (list, s, pad = 0) => !!list && list.some((r) => s > r[0] - pad && s < r[1] + pad);
const NCP = 8;

function buildRoute(curves, a = 0) {
  let x = 0, z = 0;
  const X = [], Z = [], A = [];
  for (const [len, deg] of curves) {
    const k = (deg * Math.PI / 180) / len;
    const n = Math.round(len / STEP);
    for (let t = 0; t < n; t++) {
      X.push(x); Z.push(z); A.push(a);
      const ah = a + k * 0.5 * STEP;
      x += Math.sin(ah) * STEP; z += Math.cos(ah) * STEP; a += k * STEP;
    }
  }
  X.push(x); Z.push(z); A.push(a);
  // long maps: keep the middle at the origin, where the physics floor is
  if (X.length > 5000) for (const V of [X, Z]) { const m = (Math.min(...V) + Math.max(...V)) / 2; V.forEach((v, i) => { V[i] = v - m; }); }
  const N = X.length, L = (N - 1) * STEP;
  const NX = new Float32Array(N), NZ = new Float32Array(N);
  const TX = new Float32Array(N), TZ = new Float32Array(N);
  for (let i = 0; i < N; i++) {
    TX[i] = Math.sin(A[i]); TZ[i] = Math.cos(A[i]);
    NX[i] = TZ[i]; NZ[i] = -TX[i];
  }
  return { X, Z, A, NX, NZ, TX, TZ, N, L };
}
const route = buildRoute(MAP.curves);

function roadAngle(s) {
  const i = clamp(Math.floor(s), 0, route.N - 2);
  const f = clamp(s - i, 0, 1);
  return route.A[i] + (route.A[i + 1] - route.A[i]) * f;
}
/* road height: flat, except for bridges and underpasses and their ramps. Cars drive on flat physics; everything on the road is drawn this much higher */
const SLOPES = [...(MAP.bridges || []), ...(MAP.under || [])];
function heightAt(s) {
  let y = 0;
  for (const [a, b, up, h] of SLOPES) if (s > a && s < b) y = h * THREE.MathUtils.smoothstep(Math.min(s - a - 10, b - 10 - s), 0, up);
  return y;
}
const gradeAt = (s) => (SLOPES.length ? heightAt(s + 0.5) - heightAt(s - 0.5) : 0);
/* stand something on the road at point t (from roadAt), nose pitched along the slope */
function placeOnRoad(group, t, yaw) {
  group.position.set(t.x, t.y, t.z);
  group.rotation.set(-Math.atan(t.g) * Math.cos(yaw - t.a), yaw, 0, 'YXZ');
}
/* roundabouts: we go round the left of the island, the oncoming carriageway round its right along `path`, from our way out back to our way in */
const RINGS = (MAP.rings || []).map(([s0, l1, l2, exits]) => {
  const { X, Z, A, NX, NZ } = route, i1 = s0 + l1, s1 = s0 + 2 * l1 + l2;
  const phi = A[i1] - A[s0], r = l2 / (A[i1] - A[i1 + l2]), rot = 2 * phi + A[s1] - A[s0], arc = r * rot, path = [];
  let x = X[s1] - NX[s1] * MED, z = Z[s1] - NZ[s1] * MED, a = A[s1] + Math.PI;
  const len = 2 * l1 + arc, h = 0.05;
  for (let u = 0, next = 0; u <= len + 1; u += h) {
    if (u >= next) { path.push([x, z, a]); next += 1; }
    const k = u < l1 || u > l1 + arc ? phi / l1 : -1 / r;
    x += Math.sin(a + k * h / 2) * h; z += Math.cos(a + k * h / 2) * h; a += k * h;
  }
  return { s0, s1, r, x: X[i1] - NX[i1] * r, z: Z[i1] - NZ[i1] * r, a: A[s0], path, len, exits };
});
const inRing = (s, pad = 0) => RINGS.some((r) => s > r.s0 - pad && s < r.s1 + pad);

/* closed-off side streets: straight corridors leaving the route. `back` lets a crossing road run through the median */
const ARMS = [];
function onArm(x, z, m = 0, crossing = false) {
  return ARMS.some((r) => {
    if (crossing && !r.cross) return false;
    const dx = x - r.x, dz = z - r.z, t = dx * r.tx + dz * r.tz;
    return t > (r.cross ? -16 : -2) && t < r.len && Math.abs(dx * r.tz - dz * r.tx) < r.w / 2 + m;
  });
}
/* fastest sensible speed at each metre: tight bends plus the braking zone before them */
const BEND_V = new Float32Array(route.N).fill(99);
if (MAP.divided) {
  for (let i = 5; i < route.N - 5; i++) { const k = Math.abs(route.A[i + 5] - route.A[i - 5]) / 10; if (k > 1 / 70) BEND_V[i] = Math.sqrt(9.4 / k); }
  for (let i = route.N - 2; i >= 0; i--) BEND_V[i] = Math.min(BEND_V[i], Math.sqrt(BEND_V[i + 1] ** 2 + 18));
}
const bendV = (s) => BEND_V[clamp(Math.round(s), 0, route.N - 1)];

function roadAt(s, d, out) {
  out = out || {};
  s = clamp(s, 0, route.L);
  let i = Math.floor(s); if (i > route.N - 2) i = route.N - 2;
  const f = s - i;
  const nx = route.NX[i] + (route.NX[i + 1] - route.NX[i]) * f;
  const nz = route.NZ[i] + (route.NZ[i + 1] - route.NZ[i]) * f;
  out.x = route.X[i] + (route.X[i + 1] - route.X[i]) * f + nx * d;
  out.z = route.Z[i] + (route.Z[i + 1] - route.Z[i]) * f + nz * d;
  out.a = route.A[i] + (route.A[i + 1] - route.A[i]) * f;
  out.nx = nx; out.nz = nz; out.y = heightAt(s); out.g = gradeAt(s);
  if (out.y < 0 && (d > ROAD_HALF + 0.01 || d < -RIGHT - 0.01)) out.y = out.g = 0; // beside an underpass the street stays where it is
  if (d <= -MED && RINGS.length) for (const r of RINGS) if (s > r.s0 && s < r.s1) { // oncoming side of a roundabout
    const u = (r.s1 - s) / (r.s1 - r.s0) * r.len, k = Math.min(Math.floor(u), r.path.length - 2), w = u - k, p = r.path[k], q = r.path[k + 1];
    out.a = p[2] + (q[2] - p[2]) * w - Math.PI; out.nx = Math.cos(out.a); out.nz = -Math.sin(out.a);
    out.x = p[0] + (q[0] - p[0]) * w + out.nx * (d + MED); out.z = p[1] + (q[1] - p[1]) * w + out.nz * (d + MED);
  }
  return out;
}
for (const [s, side, rel, w, name] of MAP.arms || []) {
  // roads that carry straight on where the route turns off start from the carriageway itself
  const under = within(SLOPES, s); // a road passing below the flyover or over an underpass
  const on = under || Math.abs(rel) < 60, p = roadAt(s, on ? (w > 20 ? -1.5 : 5.5) : side > 0 ? 5.5 : -8.5), a = p.a + rel * Math.PI / 180;
  ARMS.push({ s, side, w, name, x: p.x, z: p.z, a, tx: Math.sin(a), tz: Math.cos(a), len: w > 10 ? 150 : 105, cross: !under && (w > 20 || (on && side < 0)), under });
}
for (const r of RINGS) for (const [rel, w, name] of r.exits) {
  const a = r.a + rel * Math.PI / 180, tx = Math.sin(a), tz = Math.cos(a), t = r.r + ROAD_HALF - 1.5;
  ARMS.push({ s: (r.s0 + r.s1) / 2, side: Math.sign(rel), w, name: rel > 0 && name, x: r.x + tx * t, z: r.z + tz * t, a, tx, tz, len: 150, cross: false });
}
const _wr = { s: 0, d: 0, i: 0 };
function worldToRoad(px, pz, hint) {
  const N = route.N;
  let lo = Math.max(0, hint - 55), hi = Math.min(N - 1, hint + 55);
  let best = lo, bd = 1e18;
  for (let i = lo; i <= hi; i++) {
    const dx = px - route.X[i], dz = pz - route.Z[i];
    const dd = dx * dx + dz * dz;
    if (dd < bd) { bd = dd; best = i; }
  }
  // widen search if we drifted out of the window
  if ((best === lo && lo > 0) || (best === hi && hi < N - 1)) {
    for (let i = 0; i < N; i += 4) {
      const dx = px - route.X[i], dz = pz - route.Z[i];
      const dd = dx * dx + dz * dz;
      if (dd < bd) { bd = dd; best = i; }
    }
    const l2 = Math.max(0, best - 5), h2 = Math.min(N - 1, best + 5);
    for (let i = l2; i <= h2; i++) {
      const dx = px - route.X[i], dz = pz - route.Z[i];
      const dd = dx * dx + dz * dz;
      if (dd < bd) { bd = dd; best = i; }
    }
  }
  const i = Math.min(best, N - 2);
  const dx = px - route.X[i], dz = pz - route.Z[i];
  const along = dx * route.TX[i] + dz * route.TZ[i];
  const lat = dx * route.NX[i] + dz * route.NZ[i];
  _wr.i = i;
  _wr.s = i * STEP + clamp(along, -1.5, 2.5) + (along > 2.5 ? along - 2.5 : 0) * 0; // keep linear projection
  _wr.s = i * STEP + along;
  _wr.d = lat;
  return _wr;
}

/* ---------- geometry batch ---------- */
class Batch {
  constructor() { this.p = []; this.n = []; this.uv = []; this.idx = []; this.c = []; this.rgb = null; }
  /* vertex colour for everything added from here on (linear; `k` > 1 = HDR). Use on every shape of a batch or on none. */
  tint(color, k = 1) { const c = new THREE.Color(color); this.rgb = [c.r * k, c.g * k, c.b * k]; return this; }
  quad(a, b, c, d, uvs) {
    // normal from winding (a,b,c,d CCW seen from outside)
    const ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2];
    const vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2];
    let nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    const l = Math.hypot(nx, ny, nz) || 1; nx /= l; ny /= l; nz /= l;
    const base = this.p.length / 3;
    for (const v of [a, b, c, d]) { this.p.push(v[0], v[1], v[2]); this.n.push(nx, ny, nz); if (this.rgb) this.c.push(...this.rgb); }
    const U = uvs || [[0, 0], [1, 0], [1, 1], [0, 1]];
    for (const t of U) this.uv.push(t[0], t[1]);
    this.idx.push(base, base + 1, base + 2, base, base + 2, base + 3);
  }
  box(cx, cy, cz, sx, sy, sz, yaw, faceUV) {
    const ca = Math.cos(yaw), sa = Math.sin(yaw);
    const P = (lx, ly, lz) => [cx + ca * lx + sa * lz, cy + ly, cz - sa * lx + ca * lz];
    const hx = sx / 2, hy = sy / 2, hz = sz / 2;
    const faces = {
      px: { a: [hx, -hy, hz], b: [hx, -hy, -hz], c: [hx, hy, -hz], d: [hx, hy, hz], w: sz, h: sy },
      nx: { a: [-hx, -hy, -hz], b: [-hx, -hy, hz], c: [-hx, hy, hz], d: [-hx, hy, -hz], w: sz, h: sy },
      py: { a: [-hx, hy, hz], b: [hx, hy, hz], c: [hx, hy, -hz], d: [-hx, hy, -hz], w: sx, h: sz },
      ny: { a: [-hx, -hy, -hz], b: [hx, -hy, -hz], c: [hx, -hy, hz], d: [-hx, -hy, hz], w: sx, h: sz },
      pz: { a: [-hx, -hy, hz], b: [hx, -hy, hz], c: [hx, hy, hz], d: [-hx, hy, hz], w: sx, h: sy },
      nz: { a: [hx, -hy, -hz], b: [-hx, -hy, -hz], c: [-hx, hy, -hz], d: [hx, hy, -hz], w: sx, h: sy },
    };
    for (const k in faces) {
      const f = faces[k];
      let uvs = null;
      if (faceUV) {
        if (faceUV[k] === null) continue;
        if (typeof faceUV[k] === 'function') uvs = faceUV[k](f.w, f.h);
        else uvs = faceUV[k];
      }
      this.quad(P(...f.a), P(...f.b), P(...f.c), P(...f.d), uvs);
    }
  }
  /* six-sided block with different bottom / top rectangles, each [z0, z1, width, centreX = 0] */
  taper(y0, y1, b, t) {
    const ring = ([z0, z1, w, cx = 0], y) => [[cx - w / 2, y, z0], [cx + w / 2, y, z0], [cx + w / 2, y, z1], [cx - w / 2, y, z1]];
    const B = ring(b, y0), T = ring(t || b, y1);
    this.quad(B[3], B[2], T[2], T[3]); this.quad(B[1], B[0], T[0], T[1]);
    this.quad(B[2], B[1], T[1], T[2]); this.quad(B[0], B[3], T[3], T[0]);
    this.quad(T[3], T[2], T[1], T[0]); this.quad(B[0], B[1], B[2], B[3]);
    return this;
  }
  build(mat, name) {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(this.p, 3));
    g.setAttribute('normal', new THREE.Float32BufferAttribute(this.n, 3));
    g.setAttribute('uv', new THREE.Float32BufferAttribute(this.uv, 2));
    if (this.c.length) g.setAttribute('color', new THREE.Float32BufferAttribute(this.c, 3));
    g.setIndex(this.idx);
    g.computeBoundingSphere();
    const m = new THREE.Mesh(g, mat);
    m.name = name || '';
    m.matrixAutoUpdate = false;
    return m;
  }
}
function localPt(cx, cz, yaw, lx, ly, lz) {
  const ca = Math.cos(yaw), sa = Math.sin(yaw);
  return [cx + ca * lx + sa * lz, ly, cz - sa * lx + ca * lz];
}

/* ---------- procedural textures ---------- */
/* Procedural PBR set from a height drawing: drawHeight(g, W, H, rng) paints a tileable height field (white = high).
   Returns { normalMap (Sobel, OpenGL / three.js tangent space), ormMap (R cavity AO, G roughness, B metalness) }, both LinearEncoding + repeat.
   opts: drawRough(g, W, H, rng) paints a tileable roughness field (white = rough) instead of deriving it from height (valleys stay rougher);
   metal = 0..1 or (h) => 0..1; normalStrength, aoStrength (cavity darkening), aoRadius = 6 px; aniso = 8 */
function makePBRMaps(size, seed, drawHeight, opts = {}) {
  const [W, H] = Array.isArray(size) ? size : [size, size], N = W * H, wrap = (i, n) => ((i % n) + n) % n;
  // CPU-side canvases: they are read back once for the Sobel / packing pass, and a GPU-backed canvas stalls for ~1 s on that read under software GL
  const cpuCanvas = (w, h) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return [c, c.getContext('2d', { willReadFrequently: true })]; };
  const [hc, hg] = cpuCanvas(W, H); drawHeight(hg, W, H, mulberry32(seed));
  const hp = hg.getImageData(0, 0, W, H).data, h = new Float32Array(N);
  for (let i = 0; i < N; i++) h[i] = hp[i * 4] / 255;
  let rough = null;
  if (opts.drawRough) {
    const [rc, rg] = cpuCanvas(W, H); opts.drawRough(rg, W, H, mulberry32(seed ^ 0x51ed27));
    const rp = rg.getImageData(0, 0, W, H).data; rough = new Float32Array(N);
    for (let i = 0; i < N; i++) rough[i] = rp[i * 4] / 255;
  }
  // cavity AO: how far each texel sits below its neighbourhood, from a wrapped box blur of the height
  const rad = opts.aoRadius ?? 6, row = new Float32Array(N), avg = new Float32Array(N), aoK = (opts.aoStrength ?? 3) / (2 * rad + 1);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) { let s = 0; for (let k = -rad; k <= rad; k++) s += h[y * W + wrap(x + k, W)]; row[y * W + x] = s; }
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) { let s = 0; for (let k = -rad; k <= rad; k++) s += row[wrap(y + k, H) * W + x]; avg[y * W + x] = s * aoK; }
  const [nc, ng] = cpuCanvas(W, H), [oc, og] = cpuCanvas(W, H), nIm = ng.createImageData(W, H), oIm = og.createImageData(W, H), nd = nIm.data, od = oIm.data;
  const ns = (opts.normalStrength ?? 4) / 8, metal = typeof opts.metal === 'function' ? opts.metal : () => opts.metal ?? 0;
  const at = (x, y) => h[wrap(y, H) * W + wrap(x, W)];
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const i = y * W + x, k = i * 4, hv = h[i];
    // Sobel; canvas y runs down while v = 1 - y/H, so green (v up) is +d/dy
    const nx = -((at(x + 1, y - 1) + 2 * at(x + 1, y) + at(x + 1, y + 1)) - (at(x - 1, y - 1) + 2 * at(x - 1, y) + at(x - 1, y + 1))) * ns;
    const ny = ((at(x - 1, y + 1) + 2 * at(x, y + 1) + at(x + 1, y + 1)) - (at(x - 1, y - 1) + 2 * at(x, y - 1) + at(x + 1, y - 1))) * ns;
    const il = 1 / Math.sqrt(nx * nx + ny * ny + 1);
    nd[k] = (nx * il * 0.5 + 0.5) * 255; nd[k + 1] = (ny * il * 0.5 + 0.5) * 255; nd[k + 2] = (il * 0.5 + 0.5) * 255; nd[k + 3] = 255;
    od[k] = clamp(1 - Math.max(0, avg[i] - hv), 0.4, 1) * 255;
    od[k + 1] = clamp(rough ? rough[i] : 0.95 - 0.4 * hv, 0, 1) * 255;
    od[k + 2] = clamp(metal(hv), 0, 1) * 255; od[k + 3] = 255;
  }
  ng.putImageData(nIm, 0, 0); og.putImageData(oIm, 0, 0);
  const data = (c) => { const t = new THREE.CanvasTexture(c); t.encoding = THREE.LinearEncoding; t.wrapS = t.wrapT = THREE.RepeatWrapping; t.anisotropy = opts.aniso ?? 8; return t; };
  return { normalMap: data(nc), ormMap: data(oc) };
}
/* the road tile's feature layout (512 x 1024 logical px): rolled once so the albedo art and the relief / ORM maps stay registered */
function roadLayout() {
  const W = 512, H = 1024, R = mulberry32(777), xOf = (d) => (ROAD_HALF - d) / (2 * ROAD_HALF) * W;
  const L = { W, H, xOf, repairs: [], oil: [], cracks: [], manholes: [], chippings: [], wear: [] };
  for (let i = 0; i < 9; i++) {
    const w = 30 + R() * 60, h = 30 + R() * 150, x = R() * (W - w), y = R() * (H - h), dark = R() < 0.6, a = 0.35 + R() * 0.3;
    L.repairs.push({ w, h, x, y, dark, a });
  }
  for (const d of [...RACE_LANES, ...ONC_LANES]) for (let i = 0; i < 70; i++) {
    const a = 0.06 + R() * 0.16, x = xOf(d) + (R() - 0.5) * 16, y = R() * H, rx = 1 + R() * 4, ry = 2 + R() * 9;
    L.oil.push({ x, y, rx, ry, a });
  }
  for (let i = 0; i < 26; i++) {
    const sealed = i % 4 === 0; let x = R() * W, y = R() * H, a = R() * TAU; const path = [[x, y, 0]];
    for (let k = 0; k < 16; k++) {
      a += (R() - 0.5) * 1.1; x += Math.cos(a) * 7; y += Math.sin(a) * 7; path.push([x, y, 1]);
      if (!sealed && R() < 0.3) { const b = a + (R() < 0.5 ? 1 : -1); path.push([x, y, 0], [x + Math.cos(b) * 9, y + Math.sin(b) * 9, 1]); }
    }
    L.cracks.push({ sealed, path });
  }
  for (let i = 0; i < 3; i++) L.manholes.push({ x: 60 + R() * (W - 120), y: 60 + R() * (H - 120) });
  [[0, 1], [W, -1]].forEach(([x0, dir], s) => {
    for (let i = 0; i < 260; i++) { const d = R() * R() * 22, light = R() < 0.5, y = R() * H, w = 1 + R() * 2, h = 1 + R() * 2; L.chippings.push({ s, x: x0 + dir * d, light, y, w, h }); }
  });
  for (let i = 0; i < 240; i++) {
    const white = R() < 0.5, off = (R() - 0.5) * (white ? 6 : 8), y = R() * H, h = 2 + R() * 5;
    L.wear.push({ x: (white ? xOf(3.8) : xOf(0.2)) + off, y, h });
  }
  const lineW = 0.15 / (2 * ROAD_HALF) * W, yellow = [], white = [];
  for (const s of [0.2, -0.2]) yellow.push([xOf(s) - lineW / 2, 0, lineW, H]);
  for (const d of [3.8, 7.4, -4.0, -8.0]) { const xx = xOf(d) - lineW / 2, period = H / 3; for (let k = 0; k < 3; k++) white.push([xx, k * period + 28, lineW, 128]); }
  for (const d of [10.55, -10.55]) white.push([xOf(d) - lineW / 2, 0, lineW, H]);
  L.paint = { yellow, white };
  return L;
}
function makeRoadTex() {
  const L = roadLayout();
  return canvasTex(1024, 2048, (g) => {
    const { W, H, xOf } = L; g.scale(2, 2);
    g.fillStyle = '#2a2c30'; g.fillRect(0, 0, W, H);
    // repairs: rectangles of newer or older asphalt with a tar seam round them
    for (const p of L.repairs) {
      g.fillStyle = `rgba(${p.dark ? '17,18,20' : '54,54,55'},${p.a})`; g.fillRect(p.x, p.y, p.w, p.h);
      g.strokeStyle = 'rgba(9,9,10,0.75)'; g.lineWidth = 1.6; g.strokeRect(p.x, p.y, p.w, p.h);
    }
    // a long utility trench, filled in
    g.fillStyle = 'rgba(16,17,18,0.5)'; g.fillRect(W * 0.085, 0, 20, H); g.fillStyle = 'rgba(8,8,9,0.7)'; g.fillRect(W * 0.085, 0, 1.4, H); g.fillRect(W * 0.085 + 20, 0, 1.4, H);
    // tyre wear bands at lane centres
    for (const d of [...RACE_LANES, ...ONC_LANES]) for (const off of [-0.85, 0.85]) {
      const xx = xOf(d + off), gr = g.createLinearGradient(xx - 16, 0, xx + 16, 0);
      gr.addColorStop(0, 'rgba(0,0,0,0)'); gr.addColorStop(0.5, 'rgba(0,0,0,0.2)'); gr.addColorStop(1, 'rgba(0,0,0,0)');
      g.fillStyle = gr; g.fillRect(xx - 16, 0, 32, H);
    }
    // oil drips down the middle of each lane
    for (const o of L.oil) { g.fillStyle = `rgba(8,8,9,${o.a})`; g.beginPath(); g.ellipse(o.x, o.y, o.rx, o.ry, 0, 0, TAU); g.fill(); }
    // cracks: thin wandering lines with side branches, some sealed with a fat line of tar
    for (const c of L.cracks) {
      g.strokeStyle = c.sealed ? 'rgba(10,10,11,0.8)' : 'rgba(9,9,10,0.62)'; g.lineWidth = c.sealed ? 2.4 : 0.8; g.lineJoin = 'round'; g.beginPath();
      for (const p of c.path) p[2] ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1]);
      g.stroke();
    }
    // manholes: a cast lid with a grid of studs in a concrete collar
    for (const { x, y } of L.manholes) {
      g.fillStyle = '#38383a'; g.fillRect(x - 13, y - 13, 26, 26); g.strokeStyle = 'rgba(8,8,9,0.8)'; g.lineWidth = 1; g.strokeRect(x - 13, y - 13, 26, 26);
      g.fillStyle = '#191817'; g.beginPath(); g.arc(x, y, 9.5, 0, TAU); g.fill(); g.strokeStyle = '#070707'; g.lineWidth = 1.4; g.stroke();
      g.fillStyle = '#3a3734'; for (let u = -7; u <= 7; u += 2.8) for (let v = -7; v <= 7; v += 2.8) if (u * u + v * v < 58) g.fillRect(x + u - 0.7, y + v - 0.7, 1.5, 1.5);
    }
    // gutters: dust and leaves along the kerbs, and a drain
    for (let s = 0; s < 2; s++) {
      const [x0, dir] = [[0, 1], [W, -1]][s], gr = g.createLinearGradient(x0, 0, x0 + dir * 26, 0);
      gr.addColorStop(0, 'rgba(74,64,50,0.6)'); gr.addColorStop(1, 'rgba(74,64,50,0)'); g.fillStyle = gr; g.fillRect(Math.min(x0, x0 + dir * 26), 0, 26, H);
      for (const c of L.chippings) if (c.s === s) { g.fillStyle = c.light ? 'rgba(88,72,48,0.5)' : 'rgba(20,18,15,0.5)'; g.fillRect(c.x, c.y, c.w, c.h); }
      for (const y of [H * 0.2, H * 0.7]) { g.fillStyle = '#101010'; g.fillRect(x0 + (dir > 0 ? 1 : -11), y, 10, 20); g.fillStyle = '#3c3a37'; for (let k = 0; k < 6; k++) g.fillRect(x0 + (dir > 0 ? 1 : -11), y + 1 + k * 3.4, 10, 1.5); }
    }
    // ---- markings: double yellow centre, white lane dashes, edge lines
    g.fillStyle = '#d9ad22'; for (const r of L.paint.yellow) g.fillRect(...r);
    g.fillStyle = 'rgba(232,232,225,0.9)'; for (const r of L.paint.white) g.fillRect(...r);
    // wear on markings
    g.fillStyle = 'rgba(43,45,49,0.5)'; for (const p of L.wear) g.fillRect(p.x, p.y, 3, p.h);
    // aggregate speckle: faint soot and quartz flecks in the binder, wrapped at the tile edges
    const S = mulberry32(4321);
    for (let i = 0; i < 6000; i++) {
      const x = S() * W, y = S() * H, r = 0.4 + S() * 0.8, v = S() < 0.5 ? 0 : 255;
      g.fillStyle = `rgba(${v},${v},${v},${0.03 + S() * 0.07})`;
      for (const ox of x < 1.5 ? [0, W] : x > W - 1.5 ? [0, -W] : [0]) for (const oy of y < 1.5 ? [0, H] : y > H - 1.5 ? [0, -H] : [0]) g.fillRect(x + ox, y + oy, r * 2, r * 2);
    }
  }, { repeat: true, aniso: 8 });
}
/* relief + ORM for the road tile, registered to the albedo art through roadLayout() */
function makeRoadMaps() {
  const L = roadLayout(), { W, H, xOf } = L;
  const grey = (v, a = 1) => { const c = clamp(Math.round(v * 255), 0, 255); return `rgba(${c},${c},${c},${a})`; };
  const blend = (g, x, y, rx, ry, rot, fill) => {
    const m = Math.max(rx, ry); g.fillStyle = fill;
    for (const ox of x < m ? [0, W] : x > W - m ? [0, -W] : [0]) for (const oy of y < m ? [0, H] : y > H - m ? [0, -H] : [0]) { g.beginPath(); g.ellipse(x + ox, y + oy, rx, ry, rot, 0, TAU); g.fill(); }
  };
  return makePBRMaps([W, H], 777, (g, W, H, R) => {
    g.fillStyle = grey(0.5); g.fillRect(0, 0, W, H);
    // aggregate stones proud of the binder, wrapped so the Sobel pass sees no seam
    for (let i = 0; i < 11000; i++) { const x = R() * W, y = R() * H, r = 0.5 + R() * R() * 1.9, v = 0.32 + R() * 0.36, a = 0.35 + R() * 0.35; blend(g, x, y, r, r * 0.8, i, grey(v, a)); }
    // repairs sit a little proud (fresh dark mix barely, aged pale mix more), ringed by a tar seam cut into the surface
    for (const p of L.repairs) { g.fillStyle = grey(p.dark ? 0.535 : 0.585, 0.85); g.fillRect(p.x, p.y, p.w, p.h); g.strokeStyle = grey(0.24, 0.9); g.lineWidth = 1.6; g.strokeRect(p.x, p.y, p.w, p.h); }
    // utility trench: slumped fill between two cut seams
    g.fillStyle = grey(0.42, 0.85); g.fillRect(W * 0.085, 0, 20, H); g.fillStyle = grey(0.18, 0.95); g.fillRect(W * 0.085, 0, 1.4, H); g.fillRect(W * 0.085 + 20, 0, 1.4, H);
    // cracks: open ones are hairlines cut into the stone, sealed ones a tar bead sitting in the cut
    for (const c of L.cracks) { g.strokeStyle = grey(c.sealed ? 0.3 : 0.12, 0.92); g.lineWidth = c.sealed ? 2.4 : 0.9; g.lineJoin = 'round'; g.beginPath(); for (const p of c.path) p[2] ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1]); g.stroke(); }
    // manholes: concrete collar, cast lid, studs
    for (const { x, y } of L.manholes) {
      g.fillStyle = grey(0.6); g.fillRect(x - 13, y - 13, 26, 26); g.strokeStyle = grey(0.2, 0.95); g.lineWidth = 1.2; g.strokeRect(x - 13, y - 13, 26, 26);
      g.fillStyle = grey(0.68); g.beginPath(); g.arc(x, y, 9.5, 0, TAU); g.fill(); g.strokeStyle = grey(0.16, 0.95); g.lineWidth = 1.6; g.stroke();
      g.fillStyle = grey(0.84); for (let u = -7; u <= 7; u += 2.8) for (let v = -7; v <= 7; v += 2.8) if (u * u + v * v < 58) g.fillRect(x + u - 0.7, y + v - 0.7, 1.5, 1.5);
    }
    // gutters: chippings and leaves banked against the kerb, drain mouths sunk below it
    for (let s = 0; s < 2; s++) {
      const [x0, dir] = [[0, 1], [W, -1]][s];
      for (const c of L.chippings) if (c.s === s) { g.fillStyle = grey(c.light ? 0.68 : 0.56, 0.75); g.fillRect(c.x, c.y, c.w, c.h); }
      for (const y of [H * 0.2, H * 0.7]) { g.fillStyle = grey(0.2); g.fillRect(x0 + (dir > 0 ? 1 : -11), y, 10, 20); g.fillStyle = grey(0.58); for (let k = 0; k < 6; k++) g.fillRect(x0 + (dir > 0 ? 1 : -11), y + 1 + k * 3.4, 10, 1.5); }
    }
    // markings: a thin thermoplastic film (lifted barely, so its edges read soft), scrubbed back to the asphalt where the tyres wore it
    g.fillStyle = grey(0.57, 0.85); for (const r of [...L.paint.yellow, ...L.paint.white]) g.fillRect(...r);
    g.fillStyle = grey(0.5, 0.9); for (const p of L.wear) g.fillRect(p.x, p.y, 3, p.h);
  }, {
    normalStrength: 7, aoStrength: 6, aoRadius: 4, metal: 0,
    drawRough: (g, W, H, R) => {
      g.fillStyle = grey(0.86); g.fillRect(0, 0, W, H);
      // binder-rich (smooth) and stony (rough) patches, then the stones themselves
      for (let i = 0; i < 46; i++) blend(g, R() * W, R() * H, 20 + R() * 70, 14 + R() * 46, R() * 3, grey(R() < 0.5 ? 0.68 : 0.97, 0.06 + R() * 0.1));
      for (let i = 0; i < 9000; i++) { const x = R() * W, y = R() * H, r = 0.5 + R() * R() * 1.8, v = 0.66 + R() * 0.33; blend(g, x, y, r, r * 0.8, i, grey(v, 0.3 + R() * 0.3)); }
      // repairs: fresh dark mix is oily-smooth, aged pale mix is dry; the tar seam is smooth
      for (const p of L.repairs) { g.fillStyle = grey(p.dark ? 0.64 : 0.9, 0.65); g.fillRect(p.x, p.y, p.w, p.h); g.strokeStyle = grey(0.5, 0.85); g.lineWidth = 1.6; g.strokeRect(p.x, p.y, p.w, p.h); }
      // utility trench
      g.fillStyle = grey(0.9, 0.45); g.fillRect(W * 0.085, 0, 20, H); g.fillStyle = grey(0.5, 0.9); g.fillRect(W * 0.085, 0, 1.4, H); g.fillRect(W * 0.085 + 20, 0, 1.4, H);
      // polished wheel tracks at lane centres
      for (const d of [...RACE_LANES, ...ONC_LANES]) for (const off of [-0.85, 0.85]) {
        const xx = xOf(d + off), gr = g.createLinearGradient(xx - 16, 0, xx + 16, 0);
        gr.addColorStop(0, 'rgba(0,0,0,0)'); gr.addColorStop(0.5, 'rgba(0,0,0,0.2)'); gr.addColorStop(1, 'rgba(0,0,0,0)');
        g.fillStyle = gr; g.fillRect(xx - 16, 0, 32, H);
      }
      // oil drips: the glossiest thing on a dry road
      for (const o of L.oil) { g.fillStyle = grey(0.28, Math.min(0.85, o.a * 2.6)); g.beginPath(); g.ellipse(o.x, o.y, o.rx, o.ry, 0, 0, TAU); g.fill(); }
      // cracks: tar-sealed ones are smooth, open ones trap grit
      for (const c of L.cracks) { g.strokeStyle = grey(c.sealed ? 0.55 : 0.96, 0.85); g.lineWidth = c.sealed ? 2.4 : 0.9; g.lineJoin = 'round'; g.beginPath(); for (const p of c.path) p[2] ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1]); g.stroke(); }
      // manholes: concrete collar, polished cast-iron lid and studs
      for (const { x, y } of L.manholes) {
        g.fillStyle = grey(0.9); g.fillRect(x - 13, y - 13, 26, 26); g.strokeStyle = grey(0.5, 0.9); g.lineWidth = 1; g.strokeRect(x - 13, y - 13, 26, 26);
        g.fillStyle = grey(0.46); g.beginPath(); g.arc(x, y, 9.5, 0, TAU); g.fill(); g.strokeStyle = grey(0.7); g.lineWidth = 1.4; g.stroke();
        g.fillStyle = grey(0.34); for (let u = -7; u <= 7; u += 2.8) for (let v = -7; v <= 7; v += 2.8) if (u * u + v * v < 58) g.fillRect(x + u - 0.7, y + v - 0.7, 1.5, 1.5);
      }
      // gutters: dust and leaves are bone dry, drains are iron
      for (let s = 0; s < 2; s++) {
        const [x0, dir] = [[0, 1], [W, -1]][s], gr = g.createLinearGradient(x0, 0, x0 + dir * 26, 0);
        gr.addColorStop(0, grey(0.98, 0.8)); gr.addColorStop(1, grey(0.98, 0)); g.fillStyle = gr; g.fillRect(Math.min(x0, x0 + dir * 26), 0, 26, H);
        for (const c of L.chippings) if (c.s === s) { g.fillStyle = grey(c.light ? 0.98 : 0.7, 0.55); g.fillRect(c.x, c.y, c.w, c.h); }
        for (const y of [H * 0.2, H * 0.7]) { g.fillStyle = grey(0.48); g.fillRect(x0 + (dir > 0 ? 1 : -11), y, 10, 20); g.fillStyle = grey(0.62); for (let k = 0; k < 6; k++) g.fillRect(x0 + (dir > 0 ? 1 : -11), y + 1 + k * 3.4, 10, 1.5); }
      }
      // road paint is a smooth thermoplastic; scrubbed wear shows the dry asphalt again
      g.fillStyle = grey(0.56, 0.85); for (const r of [...L.paint.yellow, ...L.paint.white]) g.fillRect(...r);
      g.fillStyle = grey(0.86, 0.9); for (const p of L.wear) g.fillRect(p.x, p.y, 3, p.h);
    },
  });
}
function makeSidewalkTex() {
  return canvasTex(256, 256, (g, W, H) => {
    const R = mulberry32(31);
    g.fillStyle = '#98938a'; g.fillRect(0, 0, W, H);
    for (let y = 0; y < 4; y++) for (let x = 0; x < 2; x++) {
      const v = 140 + Math.floor(R() * 26);
      g.fillStyle = `rgb(${v},${v - 4},${v - 12})`;
      g.fillRect(x * 128 + 2, y * 64 + 2, 124, 60);
    }
    for (let i = 0; i < 700; i++) {
      const v = R() < 0.5 ? 60 : 220;
      g.fillStyle = `rgba(${v},${v},${v},${0.05 + R() * 0.1})`;
      g.fillRect(R() * W, R() * H, 1 + R() * 2, 1 + R() * 2);
    }
    g.strokeStyle = 'rgba(40,38,34,0.5)'; g.lineWidth = 3;
    for (let y = 0; y <= H; y += 64) { g.beginPath(); g.moveTo(0, y); g.lineTo(W, y); g.stroke(); }
    for (let x = 0; x <= W; x += 128) { g.beginPath(); g.moveTo(x, 0); g.lineTo(x, H); g.stroke(); }
    // stains
    for (let i = 0; i < 8; i++) {
      g.fillStyle = `rgba(30,28,24,${0.05 + R() * 0.08})`;
      g.beginPath(); g.ellipse(R() * W, R() * H, 10 + R() * 26, 8 + R() * 16, R() * 3, 0, TAU); g.fill();
    }
  }, { repeat: true });
}
function makeCurbTex() {
  return canvasTex(128, 32, (g, W, H) => {
    g.fillStyle = '#17181a'; g.fillRect(0, 0, 64, H);
    g.fillStyle = '#e6e3da'; g.fillRect(64, 0, 64, H);
    g.fillStyle = 'rgba(0,0,0,0.25)'; g.fillRect(0, H - 6, W, 6);
    g.fillStyle = 'rgba(255,255,255,0.12)'; g.fillRect(0, 0, W, 3);
    const R = mulberry32(5);
    for (let i = 0; i < 40; i++) { g.fillStyle = `rgba(60,58,52,${0.2 + R() * 0.3})`; g.fillRect(R() * W, R() * H, 2 + R() * 3, 2 + R() * 3); }
  }, { repeat: true });
}
/* blind side and back walls, 12 x 12 m: patchy plaster over brick, four storeys of four windows, pipes and stains */
function makeWallTex() {
  const t = canvasTex(1024, 1024, (g, W, H) => {
    const R = mulberry32(99), M = W / 12; // M = one metre
    g.fillStyle = '#6a6157'; g.fillRect(0, 0, W, H);
    for (let i = 0; i < 70; i++) { g.fillStyle = `rgba(${R() < 0.5 ? '40,36,32' : '140,128,112'},${0.04 + R() * 0.07})`; g.beginPath(); g.ellipse(R() * W, R() * H, 20 + R() * 110, 15 + R() * 80, R() * 3, 0, TAU); g.fill(); }
    for (let i = 0; i < 9; i++) { // plaster gone, brick showing
      const cx = 70 + R() * (W - 140), cy = 70 + R() * (H - 140), r = 24 + R() * 46;
      g.save(); g.beginPath(); for (let k = 0; k < 14; k++) { const a = k / 14 * TAU, q = r * (0.65 + R() * 0.6); g.lineTo(cx + Math.cos(a) * q * 1.4, cy + Math.sin(a) * q); } g.closePath();
      g.strokeStyle = 'rgba(22,18,15,0.7)'; g.lineWidth = 4; g.stroke(); g.clip(); g.fillStyle = '#3b332d'; g.fillRect(cx - 120, cy - 120, 240, 240);
      for (let y = -90, n = 0; y < 90; y += 7, n++) for (let x = -110 + (n % 2) * 9; x < 110; x += 18) { const v = 70 + R() * 45; g.fillStyle = `rgb(${v * 1.02 | 0},${v * 0.76 | 0},${v * 0.64 | 0})`; g.fillRect(cx + x, cy + y, 16.5, 5.6); }
      g.restore();
    }
    for (let f = 0; f < 4; f++) {
      const y0 = f * 3 * M;
      g.fillStyle = 'rgba(150,140,126,0.35)'; g.fillRect(0, y0, W, 0.28 * M); g.fillStyle = 'rgba(12,10,9,0.6)'; g.fillRect(0, y0 + 0.28 * M, W, 4); // floor slab
      for (let c = 0; c < 4; c++) {
        const w = 1.15 * M, h = 1.35 * M, x = (c * 3 + 0.95) * M, y = y0 + 0.8 * M, k = R();
        if (k > 0.86) continue; // bricked up
        const st = g.createLinearGradient(0, y + h, 0, y + h + 1.1 * M); st.addColorStop(0, 'rgba(16,14,12,0.5)'); st.addColorStop(1, 'rgba(16,14,12,0)'); g.fillStyle = st; g.fillRect(x + 4, y + h, w - 8, 1.1 * M);
        g.fillStyle = '#25211d'; g.fillRect(x - 8, y - 8, w + 16, h + 16);
        if (k < 0.34) {
          const gr = g.createLinearGradient(0, y, 0, y + h), l = R() < 0.75 ? ['#e8b872', '#7a4f26'] : ['#c3d0d2', '#566266']; gr.addColorStop(0, l[0]); gr.addColorStop(1, l[1]); g.fillStyle = gr; g.fillRect(x, y, w, h);
          g.fillStyle = 'rgba(60,34,20,0.5)'; for (let q = 0; q < w * 0.34; q += 6) g.fillRect(x + q, y, 3, h); // curtain
        } else { const gr = g.createLinearGradient(x, y, x + w, y + h); gr.addColorStop(0, '#20262c'); gr.addColorStop(0.5, '#0f1215'); gr.addColorStop(1, '#171b1f'); g.fillStyle = gr; g.fillRect(x, y, w, h); }
        g.fillStyle = '#1b1815'; g.fillRect(x + w / 2 - 3, y, 6, h); g.fillRect(x, y + h * 0.32, w, 5);
        if (R() < 0.45) { g.fillStyle = 'rgba(20,18,16,0.85)'; for (let q = 8; q < w; q += 12) g.fillRect(x + q, y, 2, h); } // grille
        g.fillStyle = '#8d8375'; g.fillRect(x - 14, y + h + 6, w + 28, 9); g.fillStyle = 'rgba(8,7,6,0.6)'; g.fillRect(x - 14, y + h + 15, w + 28, 5); // sill
        g.fillStyle = '#7d7468'; g.fillRect(x - 20, y - 22, w + 40, 12); g.fillStyle = 'rgba(8,7,6,0.55)'; g.fillRect(x - 20, y - 10, w + 40, 10); // hood and its shadow
        if (R() < 0.22) { g.fillStyle = '#9a9a94'; g.fillRect(x + w + 26, y + h * 0.5, 62, 44); g.fillStyle = '#23231f'; g.beginPath(); g.arc(x + w + 48, y + h * 0.5 + 22, 17, 0, TAU); g.fill(); }
      }
    }
    for (const x of [0.35, 3.3, 9.4]) { g.fillStyle = 'rgba(10,9,8,0.5)'; g.fillRect(x * M + 9, 0, 6, H); g.fillStyle = '#5b5751'; g.fillRect(x * M, 0, 9, H); g.fillStyle = '#8a857c'; g.fillRect(x * M + 2, 0, 2, H); for (let y = 40; y < H; y += 128) { g.fillStyle = '#3a3733'; g.fillRect(x * M - 3, y, 15, 6); } }
    for (let i = 0; i < 46; i++) { const x = R() * W, y = R() * H * 0.8, l = 60 + R() * 220, gr = g.createLinearGradient(0, y, 0, y + l); gr.addColorStop(0, `rgba(14,12,10,${0.1 + R() * 0.2})`); gr.addColorStop(1, 'rgba(14,12,10,0)'); g.fillStyle = gr; g.fillRect(x, y, 3 + R() * 16, l); }
  }, { repeat: true, aniso: 8 });
  t.repeat.set(0.5, 0.5); return t; // the walls' uvs count in 6 m
}
/* tower blocks, 32 x 32 m: ten floors, lights on in runs of neighbouring rooms */
function makeTowerTex() {
  const t = canvasTex(512, 512, (g, W, H) => {
    const R = mulberry32(404), fh = H / 10, cw = W / 12;
    g.fillStyle = '#1b1a19'; g.fillRect(0, 0, W, H);
    for (let f = 0; f < 10; f++) {
      let on = false, col = '';
      for (let c = 0; c < 12; c++) {
        if (R() < 0.42) { on = R() < 0.3; col = R() < 0.72 ? '#c99a5e' : '#a9b4b6'; }
        g.globalAlpha = on ? 0.45 + R() * 0.5 : 1; g.fillStyle = on ? col : R() < 0.5 ? '#111417' : '#0d0f11';
        g.fillRect(c * cw + 6, f * fh + 13, cw - 12, fh - 22); g.globalAlpha = 1;
        g.fillStyle = '#1b1a19'; g.fillRect(c * cw + cw / 2 - 1, f * fh + 13, 2.5, fh - 22);
      }
      g.fillStyle = '#2d2a27'; g.fillRect(0, f * fh, W, 6);
    }
    g.fillStyle = '#272421'; for (let x = 0; x < W; x += cw * 3) g.fillRect(x - 3, 0, 7, H);
  }, { repeat: true, aniso: 8 });
  t.repeat.set(0.25, 0.25); return t; // the towers' uvs count in 8 m
}
/* underpass wall, 14 m along x 7 m up from the road: precast panels, a tiled band, hazard paint on the plinth, soot and seepage */
function makeUnderpassTex() {
  return canvasTex(2048, 1024, (g, W, H) => {
    const R = mulberry32(1947), M = W / 14, Y = (m) => H - m * H / 7, pw = W / 6;
    g.fillStyle = '#77716a'; g.fillRect(0, 0, W, H);
    for (let i = 0; i < 6; i++) for (const [y0, y1] of [[0.95, 2.75], [3.45, 5.2], [5.2, 7]]) {
      const v = R(); g.fillStyle = v < 0.5 ? `rgba(40,36,32,${v * 0.35})` : `rgba(168,158,144,${(v - 0.5) * 0.35})`; g.fillRect(i * pw, Y(y1), pw, Y(y0) - Y(y1));
      for (const u of [0.2, 0.8]) for (const w of [0.25, 0.75]) { const x = (i + u) * pw, y = Y(y0 + (y1 - y0) * w); g.fillStyle = '#2b2825'; g.beginPath(); g.arc(x, y, 5, 0, TAU); g.fill(); const l = 40 + R() * 90, d = g.createLinearGradient(0, y, 0, y + l); d.addColorStop(0, 'rgba(70,46,28,0.4)'); d.addColorStop(1, 'rgba(70,46,28,0)'); g.fillStyle = d; g.fillRect(x - 3, y, 6, l); }
    }
    for (let i = 0; i < 260; i++) { g.fillStyle = `rgba(${R() < 0.5 ? '44,40,36' : '150,142,130'},${0.03 + R() * 0.06})`; g.beginPath(); g.ellipse(R() * W, R() * H, 10 + R() * 70, 8 + R() * 40, R() * 3, 0, TAU); g.fill(); }
    // tiles: eight-pointed stars in faded blue and cream, some missing
    const ty = Y(3.4), ts = W / 48;
    g.fillStyle = '#a89c86'; g.fillRect(0, ty, W, ts * 2);
    for (let c = 0; c < 48; c++) for (let r = 0; r < 2; r++) {
      const x = c * ts, y = ty + r * ts, m = ts / 2;
      if (R() < 0.05) { g.fillStyle = '#5a544c'; g.fillRect(x, y, ts, ts); continue; }
      g.fillStyle = (c + r) % 2 ? '#2f5d6b' : '#3a4f72'; g.fillRect(x + 1, y + 1, ts - 2, ts - 2);
      g.save(); g.translate(x + m, y + m); g.fillStyle = '#b9ac92'; for (const a of [0, Math.PI / 4]) { g.rotate(a); g.fillRect(-m * 0.5, -m * 0.5, m, m); } g.fillStyle = '#8a4a34'; g.beginPath(); g.arc(0, 0, m * 0.26, 0, TAU); g.fill(); g.restore();
      g.fillStyle = `rgba(30,26,22,${R() * 0.4})`; g.fillRect(x, y, ts, ts);
    }
    // joints: a dark gap with a lit edge
    const joint = (x, y, w, h) => { g.fillStyle = '#23201d'; g.fillRect(x, y, w, h); g.fillStyle = 'rgba(190,180,165,0.35)'; g.fillRect(x + (w < h ? w : 0), y + (w < h ? 0 : h), w < h ? 2 : w, w < h ? h : 2); };
    for (let i = 0; i < 6; i++) joint(i * pw, 0, 6, Y(0.95)); for (const m of [0.98, 2.72, 3.47, 5.2]) joint(0, Y(m), W, 5);
    // hazard stripes on the plinth, mostly scraped off
    g.save(); g.beginPath(); g.rect(0, Y(0.9), W, Y(0) - Y(0.9)); g.clip(); for (let x = -200, k = 0; x < W + 200; x += W / 28, k++) { g.fillStyle = k % 2 ? '#a07a22' : '#1c1b1a'; g.beginPath(); g.moveTo(x, H); g.lineTo(x + W / 28, H); g.lineTo(x + W / 28 + 90, Y(0.9)); g.lineTo(x + 90, Y(0.9)); g.fill(); }
    for (let i = 0; i < 420; i++) { g.fillStyle = `rgba(${R() < 0.6 ? '92,86,79' : '34,31,28'},${0.3 + R() * 0.5})`; g.fillRect(R() * W, Y(R() * 0.9), 10 + R() * 90, 1 + R() * 4); } g.restore();
    // seepage from the top and the joints, lime trails, soot rising from the traffic
    for (let i = 0; i < 90; i++) { const x = R() < 0.4 ? Math.floor(R() * 6) * pw + R() * 14 : R() * W, y = [0, 0, Y(5.2), Y(2.72)][Math.floor(R() * 4)], l = 60 + R() * 360, w = 4 + R() * 26, lime = R() < 0.22, d = g.createLinearGradient(0, y, 0, y + l); d.addColorStop(0, lime ? 'rgba(196,190,178,0.32)' : `rgba(24,21,18,${0.2 + R() * 0.32})`); d.addColorStop(1, 'rgba(24,21,18,0)'); g.fillStyle = d; g.beginPath(); g.moveTo(x - w / 2, y); g.lineTo(x + w / 2, y); g.lineTo(x + w * 0.15, y + l); g.lineTo(x - w * 0.15, y + l); g.fill(); }
    const soot = g.createLinearGradient(0, Y(0), 0, Y(2.6)); soot.addColorStop(0, 'rgba(14,12,11,0.62)'); soot.addColorStop(1, 'rgba(14,12,11,0)'); g.fillStyle = soot; g.fillRect(0, Y(2.6), W, H);
    // bills pasted up, half torn off
    for (let i = 0; i < 9; i++) { const x = R() * W, y = Y(1.5 + R() * 0.9), w = 0.45 * M, h = 0.6 * M; g.save(); g.translate(x, y); g.rotate((R() - 0.5) * 0.08); g.fillStyle = ['#b7ad98', '#9c8f5a', '#8f6a5c'][i % 3]; g.fillRect(0, 0, w, h * (0.5 + R() * 0.5)); g.fillStyle = 'rgba(40,30,28,0.6)'; for (let k = 0; k < 4; k++) g.fillRect(6, 8 + k * 11, w * (0.4 + R() * 0.45), 5); g.restore(); }
  }, { repeat: true, aniso: 8 });
}
function makeSkyTex() {
  // equirectangular: the horizon sits at H / 2 and the chase camera only sees ~0.36–0.5 H, so the city's glow on the smog is packed there
  return canvasTex(2048, 1024, (g) => {
    const W = 1024, H = 512; g.scale(2, 2);
    const R = mulberry32(888);
    const gr = g.createLinearGradient(0, 0, 0, H);
    gr.addColorStop(0.0, '#07090d');
    gr.addColorStop(0.24, '#12161d');
    gr.addColorStop(0.36, '#212328');
    gr.addColorStop(0.44, '#38322e');
    gr.addColorStop(0.48, '#51443a');
    gr.addColorStop(0.5, '#5c4b3c');
    gr.addColorStop(0.53, '#35302b');
    gr.addColorStop(1.0, '#0e0e10');
    g.fillStyle = gr; g.fillRect(0, 0, W, H);
    const smudge = (cx0, cy, rw, rh, col) => { for (const cx of [cx0 - W, cx0, cx0 + W]) { // three copies, so it wraps round without a seam
      const cg = g.createRadialGradient(cx, cy, 0, cx, cy, rw);
      cg.addColorStop(0, col); cg.addColorStop(1, 'rgba(0,0,0,0)');
      g.save(); g.translate(cx, cy); g.scale(1, rh / rw); g.translate(-cx, -cy); g.fillStyle = cg; g.beginPath(); g.arc(cx, cy, rw, 0, TAU); g.fill(); g.restore();
    } };
    // city glow along the horizon
    for (let i = 0; i < 26; i++) smudge(R() * W, 0.485 * H + R() * 10, 46 + R() * 110, 8 + R() * 16, R() < 0.6 ? 'rgba(214,150,92,0.14)' : 'rgba(150,146,140,0.12)');
    // stars
    for (let i = 0; i < 90; i++) {
      const y = Math.pow(R(), 1.2) * 0.44 * H, x = R() * W, sz = R();
      g.fillStyle = `rgba(${215 + Math.floor(R() * 40)},${222 + Math.floor(R() * 33)},255,${(0.12 + sz * 0.4) * (1 - y / (0.46 * H))})`;
      g.beginPath(); g.arc(x, y, sz > 0.94 ? 1.1 : sz > 0.8 ? 0.7 : 0.45, 0, TAU); g.fill();
    }
    // crescent moon ahead of the start line (+Z = W / 4), low enough to stay in frame
    {
      const mx = 238, my = 200;
      const halo = g.createRadialGradient(mx, my, 2, mx, my, 34);
      halo.addColorStop(0, 'rgba(226,220,206,0.4)'); halo.addColorStop(0.25, 'rgba(190,180,164,0.12)'); halo.addColorStop(1, 'rgba(150,140,128,0)');
      g.fillStyle = halo; g.fillRect(mx - 90, my - 90, 180, 180);
      // crescent = outer disc edge + the edge of an offset disc cut out of it
      const r0 = 3.2, r1 = 2.8, d = 1.6, dir = -0.5;
      const a0 = Math.acos((d * d + r0 * r0 - r1 * r1) / (2 * d * r0)), a1 = Math.acos((r0 * r0 - r1 * r1 - d * d) / (2 * d * r1));
      g.fillStyle = '#efe6d2'; g.beginPath();
      g.arc(mx, my, r0, dir + a0, dir - a0 + TAU);
      g.arc(mx + Math.cos(dir) * d, my + Math.sin(dir) * d, r1, dir - a1, dir + a1, true);
      g.fill();
    }
    // thin clouds catching the city light
    for (let i = 0; i < 34; i++) { const cy = (0.36 + R() * 0.12) * H; smudge(R() * W, cy, 50 + R() * 120, 2.5 + R() * 6, cy > 0.44 * H ? 'rgba(120,102,84,0.2)' : 'rgba(70,72,78,0.2)'); }
  }, { aniso: 1 });
}
/* what paint, glass and wet asphalt reflect: a dark street with lit shopfronts at the horizon and rows of lamps overhead */
function makeEnvTex() {
  return canvasTex(1024, 512, (g, W, H) => {
    const R = mulberry32(61), sky = g.createLinearGradient(0, 0, 0, H);
    sky.addColorStop(0, '#14161a'); sky.addColorStop(0.3, '#2a2b2d'); sky.addColorStop(0.48, '#6a5a48'); sky.addColorStop(0.5, '#2c2824'); sky.addColorStop(0.6, '#1a1918'); sky.addColorStop(1, '#0c0c0c');
    g.fillStyle = sky; g.fillRect(0, 0, W, H);
    for (let x = 0; x < W;) { // buildings, taller to the left and right of the road than ahead and behind
      const w = 14 + R() * 34, across = Math.abs(Math.sin((x + w / 2) / W * TAU - Math.PI / 2)), h = 14 + (1 - across) * 20 + across * 70 * (0.5 + R() * 0.5);
      g.fillStyle = '#121212'; g.fillRect(x, H / 2 - h, w + 1, h);
      for (let y = H / 2 - h + 5; y < H / 2 - 14; y += 9) for (let u = x + 3; u < x + w - 5; u += 8) if (R() < 0.3) { g.fillStyle = R() < 0.75 ? '#c79a5c' : '#b9c4c8'; g.fillRect(u, y, 4, 5); }
      g.fillStyle = ['#ffd9a0', '#ffe9cc', '#e8efe8', '#d9925a'][Math.floor(R() * 4)]; g.fillRect(x + 1, H / 2 - 11, w - 3, 9);
      x += w;
    }
    g.shadowColor = '#ffc890'; g.shadowBlur = 14; g.fillStyle = '#fff2dc';
    for (const cx of [W * 0.12, W * 0.38, W * 0.62, W * 0.88]) for (const y of [0.2, 0.31, 0.38]) g.fillRect(cx - 13, y * H, 26, 7);
  }, { aniso: 1 });
}
/* a spray of leaves on a transparent card */
function makeLeafTex() {
  return canvasTex(256, 256, (g, W, H) => {
    const R = mulberry32(412);
    for (let i = 0; i < 230; i++) {
      const a = R() * TAU, r = Math.sqrt(R()) * 106, v = 95 + R() * 120, l = 9 + R() * 9;
      g.save(); g.translate(W / 2 + Math.cos(a) * r, H / 2 + Math.sin(a) * r); g.rotate(R() * TAU);
      g.fillStyle = `rgb(${v * 0.94 | 0},${v | 0},${v * 0.7 | 0})`;
      g.beginPath(); g.moveTo(-l, 0); g.quadraticCurveTo(0, -l * 0.62, l, 0); g.quadraticCurveTo(0, l * 0.62, -l, 0); g.fill(); g.restore();
    }
  }, { aniso: 4 });
}
/* a leafy ball of radius 1: cards scattered through it, all shaded as if they were its surface */
function foliageGeo(cards, size, seed) {
  const R = mulberry32(seed), p = [], n = [], uv = [], idx = [], d = new THREE.Vector3(), v = new THREE.Vector3(), q = new THREE.Quaternion(), e = new THREE.Euler();
  for (let i = 0; i < cards; i++) {
    const y = 1 - 2 * (i + 0.5) / cards, r = Math.sqrt(1 - y * y), a = i * 2.39996;
    d.set(Math.cos(a) * r, y, Math.sin(a) * r).multiplyScalar(0.5 + R() * 0.4);
    q.setFromEuler(e.set(R() * TAU, R() * TAU, R() * TAU));
    [[-1, -1], [1, -1], [1, 1], [-1, 1]].forEach(([x, z]) => {
      v.set(x * size, z * size, 0).applyQuaternion(q).add(d); p.push(v.x, v.y, v.z); uv.push((x + 1) / 2, (z + 1) / 2);
      v.normalize(); n.push(v.x, v.y, v.z);
    });
    idx.push(i * 4, i * 4 + 1, i * 4 + 2, i * 4, i * 4 + 2, i * 4 + 3);
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(p, 3)); g.setAttribute('normal', new THREE.Float32BufferAttribute(n, 3)); g.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
  g.setIndex(idx); return g;
}
const LEAF_MAT = new THREE.MeshLambertMaterial({ map: makeLeafTex(), alphaTest: 0.4, side: THREE.DoubleSide });
// both sides of a card use the ball's normal; three.js would flip it on the back
LEAF_MAT.onBeforeCompile = (sh) => { sh.fragmentShader = sh.fragmentShader.replace('#include <normal_fragment_begin>', 'vec3 normal = normalize(vNormal), geometryNormal = normal;'); };

/* grit seen from close by, tileable: red / green = slope, blue = brightness. Stones for asphalt, sand for plaster and concrete */
const DETAIL = { value: (() => {
  const N = 512, R = mulberry32(2024), t = canvasTex(N, N, (g) => {
    g.fillStyle = '#5a5a5a'; g.fillRect(0, 0, N, N);
    for (let i = 0; i < 15000; i++) {
      const x = R() * N, y = R() * N, r = 0.9 + R() * R() * 4.2, v = 40 + R() * 175 | 0; g.fillStyle = `rgba(${v},${v},${v},0.8)`;
      for (const ox of x < 6 ? [0, N] : x > N - 6 ? [0, -N] : [0]) for (const oy of y < 6 ? [0, N] : y > N - 6 ? [0, -N] : [0]) { g.beginPath(); g.ellipse(x + ox, y + oy, r, r * 0.75, i, 0, TAU); g.fill(); }
    }
    const im = g.getImageData(0, 0, N, N), d = im.data, h = new Float32Array(N * N), at = (x, y) => h[((y + N) % N) * N + (x + N) % N];
    for (let i = 0; i < h.length; i++) h[i] = d[i * 4];
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) { const k = (y * N + x) * 4; d[k] = 128 + (at(x - 1, y) - at(x + 1, y)) * 0.5; d[k + 1] = 128 + (at(x, y - 1) - at(x, y + 1)) * 0.5; d[k + 2] = h[y * N + x]; }
    g.putImageData(im, 0, 0);
  }, { repeat: true, aniso: 8 });
  t.encoding = THREE.LinearEncoding; return t;
})() };
/* light lying on a surface: multiplies what is under it instead of covering it, so texture shows through */
function pooled(mat, k) {
  mat.blending = THREE.CustomBlending; mat.blendSrc = THREE.DstColorFactor; mat.blendDst = THREE.OneFactor; mat.premultipliedAlpha = true; mat.color.multiplyScalar(k);
  return mat;
}

/* dirt: blotches everywhere and rain streaks down the walls, from the position in the world, so big surfaces never look freshly painted;
   grit from DETAIL. `lamp` = how much light the street throws on the lower floors, for walls that three.js does not light */
function grimy(mat, k = 1, lamp = 0) {
  mat.onBeforeCompile = (sh) => {
    sh.uniforms.tDetail = DETAIL;
    sh.vertexShader = 'varying vec3 vGr;\n' + sh.vertexShader.replace('#include <project_vertex>', '#include <project_vertex>\n vGr = (modelMatrix * vec4(transformed, 1.0)).xyz;');
    sh.fragmentShader = `varying vec3 vGr; uniform sampler2D tDetail;
      float gH(vec3 p){ p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
      float gN(vec3 p){ vec3 i = floor(p), f = fract(p); f *= f * (3.0 - 2.0 * f); vec2 o = vec2(0.0, 1.0);
        return mix(mix(mix(gH(i), gH(i + o.yxx), f.x), mix(gH(i + o.xyx), gH(i + o.yyx), f.x), f.y), mix(mix(gH(i + o.xxy), gH(i + o.yxy), f.x), mix(gH(i + o.xyy), gH(i + 1.0), f.x), f.y), f.z); }
      ` + sh.fragmentShader.replace('#include <color_fragment>', `#include <color_fragment>
      { vec3 gw = abs(cross(dFdx(vGr), dFdy(vGr))); gw = pow(gw / max(max(gw.x, gw.y), max(gw.z, 1e-9)), vec3(4.0)); gw /= gw.x + gw.y + gw.z;
        float grit = texture2D(tDetail, vGr.zy * 0.6).b * gw.x + texture2D(tDetail, vGr.xz * 0.6).b * gw.y + texture2D(tDetail, vGr.xy * 0.6).b * gw.z;
        float streak = mix(0.5, gN(vGr * vec3(3.7, 0.3, 3.7)) * 0.6 + gN(vGr * vec3(9.0, 0.55, 9.0)) * 0.4, 1.0 - gw.y);
        float g = gN(vGr * 0.45) * 0.45 + gN(vGr * 1.9) * 0.3 + streak * 0.25;
        float keep = 1.0 - ${lamp ? 'smoothstep(0.1, 0.4, max(diffuseColor.r, max(diffuseColor.g, diffuseColor.b)))' : '0.0'}; // lit windows and signs stay clean
        diffuseColor.rgb *= mix(1.0, (0.46 + 0.95 * smoothstep(0.2, 0.78, g)) * (0.45 + 1.35 * grit), ${k.toFixed(2)} * keep);
        diffuseColor.rgb *= 1.0 + ${lamp.toFixed(2)} * keep * vec3(1.25, 1.0, 0.74) * exp(-max(vGr.y, 0.0) / 7.0); }`);
  };
  mat.customProgramCacheKey = () => 'grimy' + k + '|' + lamp;
  return mat;
}
/* Selective emissive bloom for unlit texture materials: bright texels (painted neon, lit windows, lamp heads) are pushed above the
   bloom threshold into HDR while walls and dark texels keep their display colour. The result still renders in the normal scene pass,
   so the existing bright-pass picks it up (and the wet road's mirror pass reflects it) with no extra geometry or draw calls.
   Wraps whatever onBeforeCompile the material already has (e.g. grimy). */
function bloomMat(mat, { gain = 2.5, lo = 0.26, hi = 0.5, maxIn = 0, key = '', weight = '' } = {}) {
  const prev = mat.onBeforeCompile, prevKey = mat.customProgramCacheKey();
  mat.toneMapped = false;
  mat.onBeforeCompile = (sh) => {
    if (prev) prev(sh);
    const cap = maxIn > 0 ? ` * (1.0 - smoothstep(${(maxIn).toFixed(3)}, ${(maxIn + 0.35).toFixed(3)}, bM))` : '';
    const w = weight || gain.toFixed(2);
    sh.fragmentShader = sh.fragmentShader.replace('#include <output_fragment>', `
      { float bM = max(outgoingLight.r, max(outgoingLight.g, outgoingLight.b));
        float bMin = min(outgoingLight.r, min(outgoingLight.g, outgoingLight.b));
        float bSat = (bM - bMin) / max(bM, 1e-4);
        float bK = smoothstep(${lo.toFixed(3)}, ${hi.toFixed(3)}, bM)${cap};
        outgoingLight *= 1.0 + (${w}) * bK; }
      #include <output_fragment>`);
  };
  mat.customProgramCacheKey = () => prevKey + '|bloom:' + gain + ',' + lo + ',' + hi + ',' + maxIn + ',' + key + (weight || '');
  return mat;
}
/* facade texture regions (v from the bottom): shop interior + hanging bulbs, the sign band, then the upper floors with lit windows and the
   vertical banner. Signs glow hardest, interiors keep their colour with only a gentle lift, near-white bulbs get extra, windows softly */
const FACADE_BLOOM_WEIGHT = `(
  (smoothstep(0.266, 0.292, vUv.y) * (1.0 - smoothstep(0.404, 0.416, vUv.y))) * 2.15
+ smoothstep(0.408, 0.44, vUv.y) * 0.85
+ (1.0 - smoothstep(0.255, 0.285, vUv.y)) * (0.65 + 1.5 * (1.0 - smoothstep(0.25, 0.55, bSat)) * smoothstep(0.55, 0.62, bM))
)`;
function facadeBloom(mat) {
  return bloomMat(mat, { gain: 2.15, lo: 0.2, hi: 0.46, key: 'facade', weight: FACADE_BLOOM_WEIGHT });
}
function makeSmokeTex() {
  return canvasTex(128, 128, (g, W, H) => {
    const gr = g.createRadialGradient(64, 64, 2, 64, 64, 62);
    gr.addColorStop(0, 'rgba(255,255,255,0.95)'); gr.addColorStop(0.45, 'rgba(255,255,255,0.5)');
    gr.addColorStop(1, 'rgba(255,255,255,0)');
    g.fillStyle = gr; g.fillRect(0, 0, W, H);
  }, { aniso: 1 });
}
function makeBlobTex() {
  return canvasTex(128, 64, (g, W, H) => {
    const gr = g.createRadialGradient(64, 32, 2, 64, 32, 62);
    gr.addColorStop(0, 'rgba(0,0,0,0.85)'); gr.addColorStop(0.6, 'rgba(0,0,0,0.5)'); gr.addColorStop(1, 'rgba(0,0,0,0)');
    g.save(); g.translate(64, 32); g.scale(1, 0.5); g.translate(-64, -32);
    g.fillStyle = gr; g.beginPath(); g.arc(64, 32, 62, 0, TAU); g.fill(); g.restore();
  }, { aniso: 1 });
}
function makeGlowTex() {
  return canvasTex(128, 128, (g, W, H) => {
    const gr = g.createRadialGradient(64, 64, 2, 64, 64, 62);
    gr.addColorStop(0, 'rgba(255,255,255,0.95)'); gr.addColorStop(0.2, 'rgba(255,255,255,0.62)'); gr.addColorStop(0.5, 'rgba(255,255,255,0.22)'); gr.addColorStop(1, 'rgba(255,255,255,0)');
    g.fillStyle = gr; g.fillRect(0, 0, W, H);
  }, { aniso: 1 });
}
function makeBeamTex() {
  // headlight throw on the road: bright narrow near the lamp (v=0, canvas bottom) → wide dim far end (v=1, canvas top)
  return canvasTex(128, 256, (g, W, H) => {
    g.clearRect(0, 0, W, H);
    for (let y = 0; y < H; y++) {
      const t = 1 - y / (H - 1);                 // 0 near → 1 far
      const half = 0.14 + 0.36 * Math.pow(t, 0.75);
      const a = (Math.pow(1 - t, 1.3) * 0.42 + 0.01) * Math.min(1, t * 7); // eased in so the near edge is soft
      if (a <= 0.01) continue;
      const x0 = (0.5 - half) * W, x1 = (0.5 + half) * W;
      const gr = g.createLinearGradient(x0, 0, x1, 0);
      const aa = Math.min(1, a).toFixed(3), ab = (a * 0.45).toFixed(3);
      gr.addColorStop(0, 'rgba(255,255,255,0)');
      gr.addColorStop(0.22, `rgba(255,255,255,${ab})`);
      gr.addColorStop(0.5, `rgba(255,255,255,${aa})`);
      gr.addColorStop(0.78, `rgba(255,255,255,${ab})`);
      gr.addColorStop(1, 'rgba(255,255,255,0)');
      g.fillStyle = gr; g.fillRect(x0, y, x1 - x0, 2);
    }
  }, { aniso: 2 });
}
function makeConeTex() {
  // volumetric headlight shaft: dense near the lamp (v=0, canvas bottom) → fades out at the far end (v=1, canvas top)
  return canvasTex(16, 128, (g, W, H) => {
    g.clearRect(0, 0, W, H);
    for (let y = 0; y < H; y++) {
      const t = 1 - y / (H - 1);
      const a = Math.pow(1 - t, 2.6) * 0.1 + 0.004;
      g.fillStyle = `rgba(255,255,255,${Math.min(1, a).toFixed(3)})`; g.fillRect(0, y, W, 1.6);
    }
  }, { aniso: 1 });
}
function makeBannerTex(main, sub, accent, finish) {
  return canvasTex(1024, 112, (g, W, H) => {
    const gr = g.createLinearGradient(0, 0, W, 0);
    gr.addColorStop(0, '#070b1c'); gr.addColorStop(0.5, '#101a3a'); gr.addColorStop(1, '#070b1c');
    g.fillStyle = gr; g.fillRect(0, 0, W, H);
    if (finish) {
      for (let i = 0; i < 8; i++) for (let r = 0; r < 2; r++) {
        g.fillStyle = (i + r) % 2 ? '#f4f4f2' : '#0c0c10';
        g.fillRect(i * 22, r * 28, 22, 28); g.fillRect(W - 176 + i * 22, r * 28, 22, 28);
      }
      for (let i = 0; i < 8; i++) { g.fillStyle = (i) % 2 ? '#f4f4f2' : '#0c0c10'; g.fillRect(i * 22, 56, 22, 28); g.fillRect(W - 176 + i * 22, 56, 22, 28); g.fillStyle = (i + 1) % 2 ? '#f4f4f2' : '#0c0c10'; g.fillRect(i * 22, 84, 22, 28); g.fillRect(W - 176 + i * 22, 84, 22, 28); }
    } else {
      g.fillStyle = accent;
      for (let i = 0; i < 4; i++) {
        g.beginPath(); g.moveTo(8 + i * 26, 0); g.lineTo(24 + i * 26, 0); g.lineTo(40 + i * 26, H); g.lineTo(24 + i * 26, H); g.closePath(); g.fill();
        g.save(); g.translate(W, 0); g.scale(-1, 1);
        g.beginPath(); g.moveTo(8 + i * 26, 0); g.lineTo(24 + i * 26, 0); g.lineTo(40 + i * 26, H); g.lineTo(24 + i * 26, H); g.closePath(); g.fill();
        g.restore();
      }
    }
    g.fillStyle = accent; g.fillRect(0, 0, W, 4); g.fillRect(0, H - 4, W, 4);
    g.save();
    g.shadowColor = 'rgba(180,210,255,0.9)'; g.shadowBlur = 12;
    font(g, 66, '900', '"DIN Condensed","Arial Narrow",Impact,sans-serif', 'italic');
    drawTextFit(g, main, W / 2, H / 2 - 9, W - 280, '#ffffff');
    g.restore();
    font(g, 18, '700', '"Arial Narrow",Arial,sans-serif');
    g.fillStyle = '#ffd83a'; g.textAlign = 'center'; g.textBaseline = 'middle';
    g.fillText(sub, W / 2, H - 20);
  }, { aniso: 4 });
}
function makeBillboardTex(def) {
  return canvasTex(512, 192, (g, W, H) => {
    const gr = g.createLinearGradient(0, 0, W, H);
    gr.addColorStop(0, def.bg1); gr.addColorStop(1, def.bg2);
    g.fillStyle = gr; g.fillRect(0, 0, W, H);
    // neon frame
    g.save();
    g.strokeStyle = def.accent; g.lineWidth = 7; g.shadowColor = def.accent; g.shadowBlur = 18;
    rr(g, 9, 9, W - 18, H - 18, 14); g.stroke();
    g.restore();
    // accent shapes
    g.fillStyle = def.accent; g.beginPath(); g.moveTo(W * 0.76, 0); g.lineTo(W, 0); g.lineTo(W, H * 0.52); g.closePath(); g.fill();
    g.globalAlpha = 0.25; g.beginPath(); g.arc(W * 0.86, H * 0.74, 72, 0, TAU); g.fill(); g.globalAlpha = 1;
    // glowing type
    g.save();
    g.shadowColor = def.glow || '#ffffff'; g.shadowBlur = 18;
    font(g, 54, '900', '"Arial Black","Arial Narrow",Impact,sans-serif', 'italic');
    drawTextFit(g, def.t1, W * 0.45, H * 0.38, W * 0.7, '#ffffff');
    font(g, 35, '900', '"Arial Narrow",Impact,sans-serif');
    drawTextFit(g, def.t2, W * 0.45, H * 0.67, W * 0.7, def.fg2);
    g.restore();
    font(g, 13, '700', '"Arial Narrow",Arial,sans-serif');
    g.fillStyle = 'rgba(255,255,255,0.8)'; g.textAlign = 'left'; g.textBaseline = 'middle';
    g.fillText('LAHORE RUSH · SPONSORED', 20, H - 17);
  }, { aniso: 4 });
}
function makeCheckerTex() {
  return canvasTex(512, 64, (g, W, H) => {
    const cols = 14, rows = 2, cw = W / cols, ch = H / rows;
    for (let r = 0; r < rows; r++) for (let c = 0; c < cols; c++) {
      g.fillStyle = (r + c) % 2 ? '#101114' : '#e9e8e1';
      g.fillRect(c * cw, r * ch, cw, ch);
    }
    // tyre wear / scuffs so it sits in the asphalt
    const R = mulberry32(42);
    for (let i = 0; i < 320; i++) {
      g.fillStyle = `rgba(44,46,50,${0.08 + R() * 0.2})`;
      g.fillRect(R() * W, R() * H, 2 + R() * 6, 1 + R() * 2.5);
    }
    g.fillStyle = 'rgba(0,0,0,0.18)'; g.fillRect(0, 0, W, 2); g.fillRect(0, H - 2, W, 2);
  }, { aniso: 8 });
}
function makeTrafficLightTex(redLit) {
  return canvasTex(96, 256, (g, W, H) => {
    g.fillStyle = '#0c0d0f'; g.fillRect(0, 0, W, H);
    rr(g, 2, 2, W - 4, H - 4, 16); g.fillStyle = '#17191c'; g.fill(); g.strokeStyle = '#2c3036'; g.lineWidth = 4; g.stroke();
    const lamp = (cy, on, onCol, offCol) => {
      g.beginPath(); g.arc(W / 2, cy, 30, 0, TAU);
      if (on) { const gr = g.createRadialGradient(W / 2, cy, 2, W / 2, cy, 30); gr.addColorStop(0, '#ffffff'); gr.addColorStop(0.35, onCol); gr.addColorStop(1, onCol); g.fillStyle = gr; }
      else g.fillStyle = offCol;
      g.fill();
    };
    lamp(46, redLit, '#ff3a24', '#3a1512');
    lamp(128, false, '#ffb03a', '#3a2c12');
    lamp(210, !redLit, '#3ee06e', '#123a1e');
  }, { aniso: 2 });
}
function makeRoadSignTex(l1, l2, turn) {
  return canvasTex(512, 256, (g, W, H) => {
    g.fillStyle = '#0f6b3a'; g.fillRect(0, 0, W, H);
    g.strokeStyle = '#f2f2ee'; g.lineWidth = 8; rr(g, 8, 8, W - 16, H - 16, 18); g.stroke();
    font(g, 62, '900', '"Arial Narrow",Arial,sans-serif');
    drawTextFit(g, l1, 190, 86, 310, '#ffffff');
    drawTextFit(g, l2, 190, 176, 310, '#ffffff');
    // arrows
    g.fillStyle = g.strokeStyle = '#fff';
    if (turn) {
      g.lineWidth = 18; g.lineJoin = 'round'; g.beginPath();
      if (turn === 'S') { g.moveTo(440, 206); g.lineTo(440, 96); g.stroke(); g.beginPath(); g.moveTo(404, 104); g.lineTo(476, 104); g.lineTo(440, 50); g.fill(); return; }
      if (turn === 'O') { g.arc(440, 126, 40, 1.9, 7.2); g.stroke(); g.beginPath(); g.moveTo(438, 142); g.lineTo(486, 148); g.lineTo(452, 186); g.fill(); return; }
      if (turn === 'U') { g.moveTo(405, 200); g.lineTo(405, 110); g.arc(437, 110, 32, Math.PI, 0); g.lineTo(469, 150); g.stroke(); g.beginPath(); g.moveTo(445, 146); g.lineTo(493, 146); g.lineTo(469, 192); g.fill(); return; }
      g.moveTo(466, 200); g.lineTo(466, 104); g.lineTo(424, 104); g.stroke(); g.beginPath(); g.moveTo(430, 78); g.lineTo(430, 130); g.lineTo(386, 104); g.fill(); return;
    }
    g.beginPath(); g.moveTo(440, 40); g.lineTo(470, 86); g.lineTo(450, 86); g.lineTo(450, 130); g.lineTo(430, 130); g.lineTo(430, 86); g.lineTo(410, 86); g.closePath(); g.fill();
    g.beginPath(); g.moveTo(404, 160); g.lineTo(440, 176); g.lineTo(404, 192); g.closePath(); g.fill();
    g.fillRect(410, 170, 70, 12);
  }, { aniso: 4 });
}

/* ---------- facades (night-time Lahore shopfronts, drawn emissive: these textures are shown unlit) ---------- */
const FACADE_DEFS = [
  { name: 'LAHORE NIHARI', sub: 'SINCE 1962', wall: '#4a3228', accent: '#7a5a3a', sign: '#5c1410', signText: '#ffe7a0', neon: '#ff8a3a', glow: '#ffc46a', glow2: '#8a4418', floors: 2, cols: 3, kind: 'open' },
  { name: 'CHAI KHANA', sub: 'OPEN LATE', wall: '#26383c', accent: '#46707a', sign: '#0c3c3a', signText: '#a8fff0', neon: '#35e8d0', glow: '#ffd489', glow2: '#8a5628', floors: 2, cols: 2, kind: 'open' },
  { name: 'BIRYANI INN', sub: 'TAKE AWAY', wall: '#3c2a44', accent: '#6a4a7a', sign: '#3c1650', signText: '#ffd1f4', neon: '#ff5ac8', glow: '#ffcf86', glow2: '#8a4a24', floors: 3, cols: 4, kind: 'open' },
  { name: 'KARAHI HOUSE', sub: 'FAMILY RESTAURANT', wall: '#3f3026', accent: '#7a5c42', sign: '#5c240e', signText: '#ffd27a', neon: '#ffa03e', glow: '#ffcb7a', glow2: '#8a4a20', floors: 2, cols: 3, kind: 'open' },
  { name: 'CHAAT CORNER', sub: 'HOT & FRESH', wall: '#2c3a2c', accent: '#4e6a4a', sign: '#0f4022', signText: '#c6ff9c', neon: '#7dff62', glow: '#ffd88a', glow2: '#8a5a28', floors: 2, cols: 3, kind: 'open' },
  { name: 'SAMOSA KING', sub: 'EST. 1974', wall: '#44301e', accent: '#7a5a30', sign: '#5a300c', signText: '#ffe27a', neon: '#ffc23a', glow: '#ffd48a', glow2: '#8a5522', floors: 2, cols: 2, kind: 'open' },
  { name: 'LASSI BAR', sub: 'COLD DRINKS', wall: '#22364a', accent: '#44688a', sign: '#0d3558', signText: '#a6e4ff', neon: '#4ccbff', glow: '#cfeaff', glow2: '#4a7aa8', floors: 2, cols: 3, kind: 'open' },
  { name: 'PARATHA POINT', sub: 'PURE DESI', wall: '#3c2c26', accent: '#70503a', sign: '#52240e', signText: '#ffd88a', neon: '#ffab52', glow: '#ffd08a', glow2: '#8a5024', floors: 2, cols: 2, kind: 'open' },
  { name: 'FALOODA HOUSE', sub: 'DESSERT BAR', wall: '#392842', accent: '#64487a', sign: '#43165c', signText: '#ffc9f0', neon: '#ff6fd8', glow: '#ffd6e2', glow2: '#8a4a6a', floors: 3, cols: 3, kind: 'open' },
  { name: 'LAHORE BAKERY', sub: 'FRESH DAILY', wall: '#423226', accent: '#7a5a40', sign: '#5a2420', signText: '#ffe6b0', neon: '#ffbd70', glow: '#ffd896', glow2: '#8a5a2a', floors: 2, cols: 3, kind: 'open' },
  { name: 'CITY PHARMACY', sub: '24/7', wall: '#213a32', accent: '#3e6a5a', sign: '#0a4a30', signText: '#b8ffe0', neon: '#34f09a', glow: '#d6fff0', glow2: '#4a8a70', floors: 2, cols: 3, kind: 'open' },
  { name: 'SHALWAR KAMEEZ', sub: 'TAILORS', wall: '#3c2a3a', accent: '#6a4a68', sign: '#561a42', signText: '#ffd0e8', neon: '#ff60b2', glow: '#ffd8ec', glow2: '#8a4a6a', floors: 2, cols: 3, kind: 'open' },
  { name: 'HOTEL SHAHI', sub: 'ROOMS AVAILABLE', wall: '#40362a', accent: '#7a6440', sign: '#4a300e', signText: '#ffe27a', neon: '#ffc83e', glow: '#ffd88a', glow2: '#8a5a28', floors: 4, cols: 4, kind: 'open', arches: true, banner: '#ff7a3a' },
  { name: 'ELECTRONICS', sub: 'REPAIR · SALES', wall: '#243248', accent: '#46628a', sign: '#0c1c4a', signText: '#8fd4ff', neon: '#45aaff', glow: '#d2ecff', glow2: '#3e6a9a', floors: 3, cols: 4, kind: 'open' },
  { name: 'MOBILE POINT', sub: 'EASYLOAD', wall: '#342f42', accent: '#5a5278', sign: '#22144a', signText: '#cbbaff', neon: '#8f7dff', glow: '#e2d8ff', glow2: '#56508a', floors: 2, cols: 3, kind: 'open' },
  { name: 'BOOK STORE', sub: 'URDU · ENGLISH', wall: '#2c3a36', accent: '#4a6a5c', sign: '#0c3c34', signText: '#c9ffe8', neon: '#4fe0c4', glow: '#e0fff2', glow2: '#4a7a6a', floors: 3, cols: 3, kind: 'open' },
  { name: 'TEA HOUSE', sub: 'DOODH PATTI', wall: '#3c3028', accent: '#6e5a40', sign: '#4c3214', signText: '#ffe0a0', neon: '#ffc267', glow: '#ffdca0', glow2: '#8a5a2a', floors: 2, cols: 2, kind: 'open', arches: true },
  { name: 'ANARKALI ARCADE', sub: 'BAZAAR', wall: '#4c2a26', accent: '#8a4a3a', sign: '#54140e', signText: '#ffe27a', neon: '#ff7c4e', glow: '#ffcf86', glow2: '#8a4a24', floors: 3, cols: 4, kind: 'open', arches: true, banner: '#ffd23a' },
  { name: 'SEEKH KEBAB', sub: 'CHARCOAL GRILL', wall: '#38262a', accent: '#6a4448', sign: '#4c1014', signText: '#ffcf9a', neon: '#ff6e3e', glow: '#ffb96e', glow2: '#7a3214', floors: 2, cols: 2, kind: 'open' },
  { name: 'FRESH SABZI MARKET', sub: 'VEGETABLES · FRUITS', wall: '#263a30', accent: '#466e52', sign: '#0f4c24', signText: '#d6ff9a', neon: '#a6ff52', glow: '#e8f2d0', glow2: '#4a6a4a', floors: 2, cols: 4, kind: 'open' },
];
for (const f of FACADE_DEFS) for (const k of ['wall', 'accent']) { // sooty plaster: keep only a hint of each shop's own colour
  f[k] = '#' + new THREE.Color(f[k]).lerp(new THREE.Color(k === 'wall' ? 0x3a342e : 0x6a6056), 0.65).getHexString();
}
const AWN_COLORS = { red: 0x74302a, green: 0x35553f, blue: 0x34486a, yellow: 0x8a7038 };
const SIGN_TOP = 0.415; // facade height fraction where the shop sign ends and the upper floors begin (painted floors + 3D ledges share it)
function drawFacade(g, W, H, f) {
  const R = mulberry32((f.name.length * 977 + f.name.charCodeAt(0) * 131 + f.cols * 17) | 0);
  // base wall + brick courses
  g.fillStyle = f.wall; g.fillRect(0, 0, W, H);
  for (let y = 0; y < H; y += 14) {
    g.fillStyle = 'rgba(0,0,0,0.16)'; g.fillRect(0, y, W, 1.5);
    for (let x = (y / 14) % 2 ? 0 : -14; x < W; x += 28) {
      const v = R();
      g.fillStyle = v < 0.4 ? 'rgba(255,255,255,0.035)' : v < 0.6 ? 'rgba(0,0,0,0.12)' : 'rgba(0,0,0,0)';
      g.fillRect(x + 1, y + 1.5, 26, 11);
    }
  }
  // corner pilasters
  g.fillStyle = 'rgba(255,255,255,0.07)'; g.fillRect(0, 0, 10, H); g.fillRect(W - 10, 0, 10, H);
  g.fillStyle = 'rgba(0,0,0,0.3)'; g.fillRect(10, 0, 4, H); g.fillRect(W - 14, 0, 4, H);
  // vertical shading (darker top, deep night tint)
  const grd = g.createLinearGradient(0, 0, 0, H);
  grd.addColorStop(0, 'rgba(4,6,20,0.42)'); grd.addColorStop(0.3, 'rgba(4,6,20,0.1)'); grd.addColorStop(0.72, 'rgba(4,6,20,0)'); grd.addColorStop(1, 'rgba(4,6,20,0.26)');
  g.fillStyle = grd; g.fillRect(0, 0, W, H);

  const groundH = 0.30 * H, gy = H - groundH;
  // ---------- ground floor
  g.fillStyle = '#06070e'; g.fillRect(W * 0.03, gy + 22, W * 0.94, groundH - 28);
  f.bays = Array(Math.max(3, f.cols)).fill('shutter'); // piece in front of each bay, left to right
  if (f.kind === 'shutter') {
    const sg = g.createLinearGradient(0, gy + 22, 0, H - 6);
    sg.addColorStop(0, '#2a3352'); sg.addColorStop(1, '#12182c');
    g.fillStyle = sg; g.fillRect(W * 0.03, gy + 22, W * 0.94, groundH - 28);
    g.strokeStyle = 'rgba(0,0,0,0.4)'; g.lineWidth = 2;
    for (let y = gy + 30; y < H - 8; y += 9) { g.beginPath(); g.moveTo(W * 0.03, y); g.lineTo(W * 0.97, y); g.stroke(); }
    g.fillStyle = f.neon; g.globalAlpha = 0.12; g.fillRect(W * 0.16, gy + 26, W * 0.4, groundH - 40); g.globalAlpha = 1;
  } else {
    const x0 = W * 0.03, x1 = W * 0.97, top = gy + 22, bot = H - 6;
    const ig = g.createLinearGradient(0, top, 0, bot);
    ig.addColorStop(0, f.glow); ig.addColorStop(0.55, f.glow2); ig.addColorStop(1, '#1c0e0c');
    g.fillStyle = ig; g.fillRect(x0, top, x1 - x0, bot - top);
    // back wall: shelves stacked with goods
    const goods = ['#8a4a38', '#a8864a', '#5a7a5c', '#b8b0a0', '#50687c', '#7a6a58'];
    for (let r = 0; r < 3; r++) {
      const sy0 = top + 44 + r * 22;
      for (let gx = x0 + 10; gx < x1 - 12;) {
        const gw = 5 + R() * 9, gh = 7 + R() * 9;
        if (R() < 0.82) { g.globalAlpha = 0.75 - r * 0.1; g.fillStyle = goods[Math.floor(R() * goods.length)]; g.fillRect(gx, sy0 - gh, gw, gh); }
        gx += gw + 2;
      }
      g.globalAlpha = 1; g.fillStyle = 'rgba(24,12,10,0.75)'; g.fillRect(x0, sy0, x1 - x0, 4);
    }
    // counter with produce on top
    g.fillStyle = '#3a2018'; g.fillRect(x0, bot - 34, x1 - x0, 34);
    g.fillStyle = f.accent; g.fillRect(x0, bot - 38, x1 - x0, 6);
    for (let gx = x0 + 8; gx < x1 - 10; gx += 11) if (R() < 0.7) { g.fillStyle = goods[Math.floor(R() * goods.length)]; g.beginPath(); g.arc(gx, bot - 41, 4 + R() * 2.5, 0, TAU); g.fill(); }
    // customers
    for (let k = 0; k < 2 + (f.cols % 3); k++) {
      const px = x0 + 40 + R() * (x1 - x0 - 80), ht = 74 + R() * 14;
      g.fillStyle = 'rgba(27,17,16,0.62)'; g.beginPath(); g.arc(px, bot - ht, 7, 0, TAU); g.fill(); rr(g, px - 11, bot - ht + 8, 22, ht - 8, 8); g.fill();
    }
    // bays: a doorway, sometimes a rolled-down shutter, glazing bars between them
    const bays = Math.max(3, f.cols), bw = (x1 - x0) / bays, door = Math.floor(R() * bays);
    f.door = (x0 + (door + 0.5) * bw) / W; // 0..1 across the front, so that nothing gets parked in front of it
    for (let k = 0; k < bays; k++) {
      const bx = x0 + k * bw;
      f.bays[k] = 'glass';
      if (k === door) {
        f.bays[k] = 'door';
        g.fillStyle = '#120a0e'; g.fillRect(bx + bw * 0.2, top + 24, bw * 0.6, bot - top - 24);
        const dg = g.createLinearGradient(0, top, 0, bot); dg.addColorStop(0, f.glow); dg.addColorStop(1, f.glow2);
        g.fillStyle = dg; g.fillRect(bx + bw * 0.25, top + 30, bw * 0.5, (bot - top) * 0.42);
        g.fillStyle = f.neon; g.fillRect(bx + bw * 0.68, bot - 44, 4, 14);
      } else if (R() < 0.2) {
        f.bays[k] = 'shutter';
        g.fillStyle = '#39404f'; g.fillRect(bx, top, bw, bot - top);
        for (let y = top; y < bot; y += 8) { g.fillStyle = 'rgba(0,0,0,0.35)'; g.fillRect(bx, y, bw, 3); }
      }
      g.fillStyle = '#0a0b12'; g.fillRect(bx - 3, top, 6, bot - top);
    }
    // hanging bulbs (bright → they catch bloom)
    for (let k = 0; k < 6; k++) {
      const bx = W * 0.1 + k * W * 0.16, by = top + 12 + (k % 2) * 8;
      g.fillStyle = 'rgba(0,0,0,0.5)'; g.fillRect(bx - 1, top, 2, by - top);
      g.fillStyle = '#fff8e2'; g.shadowColor = '#ffe0a0'; g.shadowBlur = 24; g.beginPath(); g.arc(bx, by, 5, 0, TAU); g.fill(); g.shadowBlur = 0;
    }
    g.fillStyle = '#0a0b12'; g.fillRect(x0, top, x1 - x0, 5); g.fillRect(x1 - 5, top, 5, bot - top);
  }
  // ---------- glowing sign board
  const sy = gy - 54, sh = 58;
  g.fillStyle = '#05060f'; g.fillRect(W * 0.02, sy, W * 0.96, sh);
  const sg2 = g.createLinearGradient(0, sy, 0, sy + sh);
  sg2.addColorStop(0, f.sign); sg2.addColorStop(1, '#080a16');
  g.globalAlpha = 0.9; g.fillStyle = sg2; g.fillRect(W * 0.02, sy, W * 0.96, sh); g.globalAlpha = 1;
  g.save();
  g.strokeStyle = f.neon; g.lineWidth = 4; g.shadowColor = f.neon; g.shadowBlur = 32;
  rr(g, W * 0.02 + 6, sy + 6, W * 0.96 - 12, sh - 12, 10); g.stroke();
  font(g, 42, '900', '"Arial Narrow","Arial",Impact,sans-serif');
  g.shadowColor = f.neon; g.shadowBlur = 28;
  drawTextFit(g, f.name, W / 2, sy + sh / 2 + 1, W * 0.84, f.signText);
  g.restore();
  if (f.sub) { font(g, 14, '700', 'Arial, sans-serif'); g.fillStyle = f.neon; g.globalAlpha = 0.85; g.textAlign = 'right'; g.textBaseline = 'middle'; g.fillText(f.sub, W * 0.955, sy + sh + 15); g.globalAlpha = 1; }
  // shadow line + glow spill on the wall above the shop
  g.fillStyle = 'rgba(0,0,0,0.5)'; g.fillRect(0, gy, W, 5);
  {
    const spill = g.createLinearGradient(0, gy - 86, 0, gy);
    spill.addColorStop(0, 'rgba(0,0,0,0)'); spill.addColorStop(1, f.neon);
    g.globalAlpha = 0.07; g.fillStyle = spill; g.fillRect(0, gy - 86, W, 86); g.globalAlpha = 1;
  }

  // ---------- upper floors
  const floors = f.floors, base = H * (1 - SIGN_TOP), fh = base / floors; // floors start above the sign board
  f.acs = []; // middle of each air conditioner, fractions of the front from bottom left
  for (let fl = 0; fl < floors; fl++) {
    const y0 = base - (fl + 1) * fh;
    const cols = f.cols, cw = W / cols;
    for (let c = 0; c < cols; c++) {
      const wx = c * cw + cw * 0.2, ww = cw * 0.6, wy = y0 + fh * 0.22, wh = fh * 0.52;
      const litRoll = R();
      g.fillStyle = 'rgba(0,0,0,0.5)'; g.fillRect(wx - 6, wy - 6, ww + 12, wh + 12);
      g.fillStyle = f.accent; g.fillRect(wx - 4, wy - 4, ww + 8, wh + 8);
      if (litRoll < 0.46) {
        const gx = g.createLinearGradient(0, wy, 0, wy + wh); gx.addColorStop(0, f.glow); gx.addColorStop(1, f.glow2); g.fillStyle = gx;
      } else {
        g.fillStyle = '#11151a';
      }
      if (f.arches) {
        const r = ww / 2;
        g.beginPath();
        g.moveTo(wx, wy + wh); g.lineTo(wx, wy + r); g.quadraticCurveTo(wx, wy - 2, wx + r, wy - 8); g.quadraticCurveTo(wx + ww, wy - 2, wx + ww, wy + r); g.lineTo(wx + ww, wy + wh); g.closePath(); g.fill();
        g.strokeStyle = f.accent; g.lineWidth = 3; g.stroke();
        g.fillStyle = 'rgba(6,8,16,0.72)'; g.fillRect(wx + ww / 2 - 1.5, wy + 2, 3, wh - 2); g.fillRect(wx, wy + wh * 0.56, ww, 3);
      } else {
        g.fillRect(wx, wy, ww, wh);
        if (litRoll >= 0.46) { g.fillStyle = 'rgba(130,170,255,0.1)'; g.beginPath(); g.moveTo(wx, wy + wh); g.lineTo(wx + ww * 0.55, wy); g.lineTo(wx + ww * 0.85, wy); g.lineTo(wx + ww * 0.3, wy + wh); g.closePath(); g.fill(); }
        g.fillStyle = 'rgba(8,8,14,0.8)'; g.fillRect(wx + ww / 2 - 1.5, wy, 3, wh); g.fillRect(wx, wy + wh * 0.44, ww, 3);
      }
      if (litRoll < 0.46) {
        g.fillStyle = 'rgba(24,12,8,0.42)';
        if (litRoll < 0.2) { g.beginPath(); g.arc(wx + ww * 0.34, wy + wh * 0.56, ww * 0.11, 0, TAU); g.fill(); g.fillRect(wx + ww * 0.23, wy + wh * 0.64, ww * 0.22, wh * 0.4); }
        else if (litRoll < 0.32) { g.fillRect(wx + ww * 0.58, wy + wh * 0.22, ww * 0.32, wh * 0.78); g.fillRect(wx + ww * 0.08, wy + wh * 0.34, ww * 0.26, wh * 0.66); }
      }
      if (R() < 0.36 && fl > 0) f.acs.push([(wx + ww * 0.68) / W, 1 - (wy + wh * 1.12 + 10) / H]);
    }
    g.fillStyle = 'rgba(0,0,0,0.42)'; g.fillRect(0, y0 + fh - 5, W, 5);
    g.fillStyle = 'rgba(255,255,255,0.08)'; g.fillRect(0, y0 + fh - 2, W, 2);
  }
  // glowing vertical neon sign
  if (f.banner) {
    const bx = W - 60, bw = 34, by = gy * 0.16, bh = gy * 0.6;
    g.fillStyle = '#05070f'; rr(g, bx - 5, by - 5, bw + 10, bh + 10, 8); g.fill();
    g.save();
    g.strokeStyle = f.banner; g.lineWidth = 3; g.shadowColor = f.banner; g.shadowBlur = 28; rr(g, bx, by, bw, bh, 6); g.stroke();
    g.translate(bx + bw / 2, by + bh / 2); g.rotate(Math.PI / 2);
    font(g, 30, '900', '"Arial Narrow",Arial,sans-serif'); g.shadowColor = f.banner; g.shadowBlur = 20;
    drawTextFit(g, f.name, 0, 0, bh - 26, '#ffffff');
    g.restore();
  }
  // parapet + stains
  g.fillStyle = 'rgba(2,3,10,0.62)'; g.fillRect(0, 0, W, 12);
  g.fillStyle = 'rgba(255,255,255,0.08)'; g.fillRect(0, 12, W, 3);
  for (let i = 0; i < 14; i++) { g.fillStyle = `rgba(4,4,10,${0.05 + R() * 0.09})`; g.fillRect(R() * W, R() * H * 0.7, 4 + R() * 10, 30 + R() * 90); }
}

/* vertical shop signs that hang out over the pavement: one 10 × 2 atlas, a cell per facade */
const BLADE_COLS = 10, BLADE_ROWS = 2;
function makeBladeTex() {
  return canvasTex(1280, 640, (g, W, H) => {
    g.fillStyle = '#070812'; g.fillRect(0, 0, W, H);
    FACADE_DEFS.forEach((f, i) => {
      const cw = W / BLADE_COLS, ch = H / BLADE_ROWS, x = (i % BLADE_COLS) * cw, y = Math.floor(i / BLADE_COLS) * ch;
      g.save(); g.translate(x, y);
      g.fillStyle = f.sign; rr(g, 8, 8, cw - 16, ch - 16, 18); g.fill();
      g.strokeStyle = f.neon; g.lineWidth = 7; g.shadowColor = f.neon; g.shadowBlur = 14; g.stroke();
      g.translate(cw / 2, ch / 2); g.rotate(Math.PI / 2);
      font(g, 64, '900'); drawTextFit(g, f.name, 0, 3, ch - 64, f.signText);
      g.restore();
    });
  }, { aniso: 8 });
}

/* ---------- build the whole world ---------- */
function buildWorld(scene) {
  const rng = mulberry32(20261216);
  const R = (a = 0, b = 1) => a + rng() * (b - a);
  const rng2 = mulberry32(4711), R2 = (a, b) => a + rng2() * (b - a); // street dressing; separate so it never reshuffles the city
  const L = route.L;
  const tmp = {};

  // --- sky dome
  const sky = new THREE.Mesh(
    new THREE.SphereGeometry(1900, 32, 18),
    new THREE.MeshBasicMaterial({ map: makeSkyTex(), side: THREE.BackSide, fog: false, depthWrite: false })
  );
  sky.renderOrder = -10;
  scene.add(sky);

  // --- ground
  const mid = MAP.divided ? { x: 0, z: 0 } : roadAt(L * 0.5, 0, {});
  const ground = new THREE.Mesh(new THREE.PlaneGeometry(...(MAP.divided ? [9000, 9000] : [5200, 5200])), grimy(new THREE.MeshLambertMaterial({ color: 0x5e5a52 })));
  if (MAP.under) { // cut the underpasses out of it
    const G = 4500, shape = new THREE.Shape([[-G, -G], [G, -G], [G, G], [-G, G]].map((p) => new THREE.Vector2(...p)));
    for (const [a, b] of MAP.under) {
      const l = [], m = [], q = {};
      for (let s = a + 10; s <= b - 10; s += 3) if (heightAt(s) < -0.05) { roadAt(s, ROAD_HALF + 0.3, q); l.push(new THREE.Vector2(q.x - mid.x, mid.z - q.z)); roadAt(s, -RIGHT - 0.3, q); m.push(new THREE.Vector2(q.x - mid.x, mid.z - q.z)); }
      shape.holes.push(new THREE.Path([...l, ...m.reverse()]));
    }
    ground.geometry = new THREE.ShapeGeometry(shape);
  }
  ground.rotation.x = -Math.PI / 2; ground.position.set(mid.x, -0.08, mid.z);
  ground.receiveShadow = true;
  scene.add(ground);

  // --- strips along the route
  const _sa = {}, _sb = {};
  function strip(dA, yA, uA, dB, yB, uB, vScale, mat, keep) {
    const p = [], uv = [], idx = [];
    const N = route.N;
    for (let i = 0; i < N; i++) {
      const v = i * STEP * vScale, A = roadAt(i, dA, _sa), B = roadAt(i, dB, _sb);
      p.push(A.x, A.y + yA, A.z, B.x, B.y + yB, B.z);
      uv.push(uA, v, uB, v);
      if (i < N - 1 && (!keep || keep(i))) { const a = i * 2; idx.push(a, a + 1, a + 2, a + 1, a + 3, a + 2); }
    }
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(p, 3));
    g.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
    g.setAttribute('uv2', new THREE.Float32BufferAttribute(uv.slice(), 2)); // aoMap samples uv2
    g.setIndex(idx);
    g.computeVertexNormals();
    const mesh = new THREE.Mesh(g, mat);
    mesh.matrixAutoUpdate = false;
    mesh.receiveShadow = true;
    return mesh;
  }
  /* damp asphalt: bright things (neon, lamps, headlights) mirror in the road. Each road pixel follows its reflected ray and
     picks up the mirror image where it lands. PostFX renders the city from a camera mirrored across a plane tangent to the
     road under the player (planeP / planeN: flat road, flyover/bridge ramps, underpass), so the mirror is right at every
     height; wet.reflVP is that pass's projective texture matrix. A fragment far from that plane (another deck, the street
     below the flyover, the crossing above the underpass) fades to the previous-frame blurred bloom (tBloom, seen from
     bloomVP) instead. planar = pass available, uPlanar = pass ran this frame; skip = meshes the mirror pass must not draw
     (the road itself, ground, glow pools); game.js adds its road decals. */
  const wet = {
    tRefl: { value: null }, reflVP: { value: new THREE.Matrix4() }, time: { value: 0 }, wetness: { value: 0.75 }, rain: { value: 0 },
    planar: { value: 0 }, uPlanar: { value: 0 }, tBloom: { value: null }, bloomVP: { value: new THREE.Matrix4() },
    planeP: { value: new THREE.Vector3() }, planeN: { value: new THREE.Vector3(0, 1, 0) }, skip: [],
    /* weather API (both optional, 0..1): wetness = damp sheen -> standing water; rain = drops: drifting shimmer + expanding rings in the puddles.
       defaults (0.75, 0) are the baseline night look; `time` (seconds) is set every frame by PostFX.render */
    setWeather({ wetness, rain } = {}) { if (wetness !== undefined) wet.wetness.value = clamp(wetness, 0, 1); if (rain !== undefined) wet.rain.value = clamp(rain, 0, 1); return wet; },
  };
  const damp_ = (mat) => {
    mat.userData.wet = 1;
    mat.onBeforeCompile = (sh) => {
      Object.assign(sh.uniforms, { tRefl: wet.tRefl, reflVP: wet.reflVP, wetness: wet.wetness, rain: wet.rain, time: wet.time, uPlanar: wet.uPlanar, tBloom: wet.tBloom, bloomVP: wet.bloomVP, planeP: wet.planeP, planeN: wet.planeN }, { tDetail: DETAIL });
      sh.vertexShader = 'varying vec3 vWet;\n' + sh.vertexShader.replace('#include <project_vertex>', '#include <project_vertex>\n vWet = (modelMatrix * vec4(transformed, 1.0)).xyz;');
      sh.fragmentShader = `varying vec3 vWet; uniform sampler2D tRefl, tDetail, tBloom; uniform mat4 reflVP, bloomVP; uniform float wetness, rain, time, uPlanar; uniform vec3 planeP, planeN;
        float wh(vec2 p){ return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
        float wn(vec2 p){ vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f); return mix(mix(wh(i), wh(i + vec2(1, 0)), f.x), mix(wh(i + vec2(0, 1)), wh(i + vec2(1, 1)), f.x), f.y); }
        /* one hashed raindrop per cell: a ring that expands as the drop ages and dies before it reaches the cell border */
        vec2 wDrop(vec2 p, float t) {
          vec2 c = floor(p), f = fract(p) - 0.5;
          float h = wh(c), h2 = wh(c + 17.3);
          float age = fract(t * (0.9 + h * 0.8) + h2 * 9.0);
          vec2 d = f - (vec2(h2, h) - 0.5) * 0.34;
          float r = length(d), rad = age * 0.5;
          float ring = sin((r - rad) * 30.0) * exp(-age * 4.0) * smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(0.26, 0.46, r));
          return d / (r + 1e-3) * ring;
        }
        vec2 wRipple(vec2 p, float t) {
          return wDrop(p * 3.1, t) + 0.7 * wDrop(mat2(0.8, -0.6, 0.6, 0.8) * p * 4.7 + 5.3, t * 1.17);
        }
        ` + sh.fragmentShader.replace('#include <map_fragment>', `#include <map_fragment>
        vec4 rA = texture2D(tDetail, vWet.xz * 0.42), rB = texture2D(tDetail, mat2(0.8, 0.6, -0.6, 0.8) * vWet.xz * 0.13); // the same grit at two sizes, so its repeat does not show
        float rGrit = rA.b * 0.62 + rB.b * 0.38, rBig = wn(vWet.xz * 0.35) * 0.6 + wn(vWet.xz * 1.7) * 0.4;
        float puddle = smoothstep(0.3, 0.75, wn(vWet.xz * 0.16) * 0.7 + wn(vWet.xz * 0.9) * 0.3);
        float rNear = 1.0 - smoothstep(25.0, 80.0, distance(cameraPosition, vWet)); // rings only read up close; fade them out before they alias
        vec2 wRipp = rain * puddle * rNear * wRipple(vWet.xz, time); // drop rings live in the puddles only
        vec2 wWav = rain * (vec2(wn(vWet.xz * 2.3 + vec2(time * 0.7, 0.0)), wn(vWet.xz * 2.3 + vec2(31.0, -time * 0.6))) - 0.5); // slow drift of the water film
        { float paintl = smoothstep(0.1, 0.35, max(diffuseColor.r, diffuseColor.g));
          diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.03), paintl * (0.2 + 0.75 * smoothstep(0.44, 0.6, (1.0 - rGrit) * 0.6 + rBig * 0.4)));
          diffuseColor.rgb *= (0.45 + 2.0 * rGrit) * (0.7 + 0.6 * rBig); }`)
          .replace('#include <normal_fragment_maps>', `#include <normal_fragment_maps>
          { vec2 b = (rA.rg - 0.5) * 1.5 + (rB.rg - 0.5) * 0.9 + wWav * 0.05 + wRipp * 0.5;
            normal = normalize(normal + (viewMatrix * vec4(b.x, 0.0, b.y, 0.0)).xyz); }`)
          .replace('#include <roughnessmap_fragment>', `#include <roughnessmap_fragment>
          { // keep the map's dry roughness (aggregate, paint, oil, patches); the damp film and the puddles smooth it out
            float dry = roughnessFactor;
            float film = mix(dry, dry * 0.55 + 0.08, wetness);
            float water = mix(0.06, 0.24, smoothstep(0.45, 0.95, dry)) + rain * 0.03;
            roughnessFactor = clamp(mix(film + (rGrit - 0.45) * 0.2 * (1.0 - puddle), water, puddle * wetness), 0.03, 1.0); }`)
          .replace('#include <output_fragment>', `
        { vec3 V = normalize(vWet - cameraPosition);
          vec2 rip = (vec2(wn(vWet.xz * 3.1), wn(vWet.zx * 3.1 + 9.0)) - 0.5) * 0.02 + (rB.rg - 0.5) * 0.06 + (rA.rg - 0.5) * 0.05 + wWav * 0.03 + wRipp * 0.16;
          vec3 R = normalize(reflect(V, planeN) + vec3(rip.x, 0.0, rip.y));
          float jit = fract(rA.b * 7.0 + rB.b * 5.0); // the grit scatters where each ray looks, so reflections smear instead of repeating
          float fres = 0.12 + 0.88 * pow(1.0 - abs(dot(V, planeN)), 4.0), refl = 0.4 * fres * wetness * (0.35 + 0.9 * puddle);
          vec3 acc = vec3(0.0);
          /* the mirror pass is exact only in the tangent plane under the player: planar on the ramp/deck/underpass floor near
             it, crossfading to the previous frame's bloom for road at other heights (the other carriageway, another deck) */
          float hOff = abs(dot(vWet - planeP, planeN));
          float nearM = 1.0 - smoothstep(1.0, 3.0, hOff);
          if (uPlanar > 0.5 && nearM > 0.001) {
            vec3 a = vec3(0.0); float t = 1.3 + 1.7 * jit, w = 1.0; // taps further along the ray fade: the streak stays anchored to the true mirror image
            for (int k = 0; k < 9; k++) {
              vec4 q = reflVP * vec4(vWet + R * t, 1.0); vec2 u = q.xy / q.w;
              vec2 e = smoothstep(vec2(0.0), vec2(0.05), u) * smoothstep(vec2(0.0), vec2(0.05), 1.0 - u);
              a += min(texture2D(tRefl, u).rgb, vec3(3.0)) * (e.x * e.y * w * step(0.0, q.w)); t *= 1.5; w *= 0.86;
            }
            acc += a * (0.15 * nearM);
          }
          if (uPlanar < 0.5 || nearM < 0.999) {
            vec3 b = vec3(0.0); float t = 1.6 + 2.2 * jit; // previous frame's blurred bloom, for road away from the mirror plane and as fallback
            for (int k = 0; k < ${IS_MOBILE ? 3 : 7}; k++) {
              vec4 q = bloomVP * vec4(vWet + R * t, 1.0); vec2 u = q.xy / q.w * 0.5 + 0.5;
              vec2 e = smoothstep(vec2(0.0), vec2(0.08), u) * smoothstep(vec2(0.0), vec2(0.08), 1.0 - u);
              b += min(texture2D(tBloom, u).rgb, vec3(3.0)) * e.x * e.y * step(0.0, q.w); t *= 1.8;
            }
            acc += b * (uPlanar > 0.5 ? 1.0 - nearM : 1.0);
          }
          outgoingLight = outgoingLight * mix(1.0, 0.86, puddle * wetness) + acc * refl; }
        #include <output_fragment>`);
    };
    mat.customProgramCacheKey = () => 'damp' + (IS_MOBILE ? '_m' : '');
    return mat;
  };
  const roadPBR = makeRoadMaps();
  const roadMat = damp_(new THREE.MeshStandardMaterial({
    map: makeRoadTex(), normalMap: roadPBR.normalMap, normalScale: new THREE.Vector2(1.1, 1.1),
    roughnessMap: roadPBR.ormMap, aoMap: roadPBR.ormMap, roughness: 1, metalness: 0, envMapIntensity: 0.7,
  }));
  const EPS = MAP.divided ? 0.02 : 0;
  const walkMat = grimy(new THREE.MeshLambertMaterial({ map: makeSidewalkTex() }));
  const curbMat = grimy(new THREE.MeshLambertMaterial({ map: makeCurbTex(), side: THREE.DoubleSide }));
  // is there a kerb at road position (s, d)? No where a side street opens, on bridges and beside the U-turn's inner side
  const kerbAt = (s, d) => { if (!MAP.divided) return true; if (within(MAP.bridges, s)) return false; const p = roadAt(s, d, _kp); return !onArm(p.x, p.z); };
  const _kp = {}, oneWay = (s) => within(MAP.oneWay, s);
  const medianAt = (s) => { for (const r of RINGS) if (s > r.s0 && s < r.s1) { const q = roadAt(s, 0, _kp); return Math.hypot(q.x - r.x, q.z - r.z) > r.r + ROAD_HALF + 0.4; } const p = roadAt(s, -MED / 2, _kp); return !onArm(p.x, p.z, 0, true); };
  const keepL = (i) => kerbAt(i + 0.5, ROAD_HALF + 1), keepR = (i) => !oneWay(i) && kerbAt(i + 0.5, -(RIGHT + 1));
  if (MAP.divided) {
    // the road texture's left half is one carriageway, its yellow line running along the median; mirrored for the other one
    scene.add(strip(ROAD_HALF, 0, 0, 0, 0, 0.5, 1 / 24, roadMat));
    scene.add(strip(0, 0, 0.49, -MED, 0, 0.45, 1 / 24, roadMat, (i) => !inRing(i)));
    scene.add(strip(-MED, 0, 0.5, -RIGHT, 0, 0, 1 / 24, roadMat, (i) => !oneWay(i)));
  } else scene.add(strip(ROAD_HALF, 0, 0, -ROAD_HALF, 0, 1, 1 / 24, roadMat));
  // make road unlit-ish bright: add subtle emissive via second light handled globally
  scene.add(strip(ROAD_HALF + SIDEWALK, CURB_H, 0, ROAD_HALF + EPS, CURB_H, SIDEWALK / 3.2, 1 / 3.2, walkMat, keepL));
  scene.add(strip(-RIGHT - EPS, CURB_H, 0, -(RIGHT + SIDEWALK), CURB_H, SIDEWALK / 3.2, 1 / 3.2, walkMat, keepR));
  scene.add(strip(ROAD_HALF, 0, 0, ROAD_HALF, CURB_H, 1, 1 / 2, curbMat, keepL));
  scene.add(strip(-RIGHT, 0, 0, -RIGHT, CURB_H, 1, 1 / 2, curbMat, keepR));

  // --- shared batches
  const facadeTexs = FACADE_DEFS.map((f) => canvasTex(1024, 1024, (g) => { g.scale(2, 2); drawFacade(g, 512, 512, f); }, { aniso: 8 }));
  const facadeBatches = facadeTexs.map(() => new Batch());
  const wallTex = makeWallTex();
  const wallBatch = new Batch();
  const bladeBatch = new Batch();
  const concreteBatch = new Batch();
  const lampBatch = new Batch();
  const awnKeys = ['red', 'green', 'blue', 'yellow'];
  const towerBatch = new Batch();
  const trimBatch = new Batch();       // concrete trims: cornices, parapets, ledges, street pieces, bench seats
  const shops = [], trees = [];        // shops on the route and street trees, for whatever is put on the pavement later
  const lightPools = [];               // additive night glow pools on the road (lamps, neon wash)
  const shafts = [], fogLights = [];    // volumetric light cones (lamps, underpass beams...) and the lights that scatter in the smog
  const addShaft = (x, y, z, dx, dy, dz, len, tanA, rgb, density, fade) => shafts.push({ x, y, z, dx, dy, dz, len, tanA, r: rgb[0], g: rgb[1], b: rgb[2], density, fade });
  const addFogLight = (x, y, z, rgb, power, soft) => fogLights.push({ x, y, z, r: rgb[0], g: rgb[1], b: rgb[2], power, soft });
  const hex3 = (h) => { const c = new THREE.Color(h); return [c.r, c.g, c.b]; };
  const addLBox = (batch, cx, cz, yaw, lx, ly, lz, sx, sy, sz) => {
    const p = localPt(cx, cz, yaw, lx, ly, lz);
    batch.box(p[0], p[1], p[2], sx, sy, sz, yaw, null);
  };

  // checkpoints (the last one is the finish line; keep some city beyond it)
  const finishS = L - 175;
  const checkpoints = [];
  for (let i = 1; i <= NCP; i++) checkpoints.push(Math.round((finishS * i / NCP) / 10) * 10);
  // checkpoints keep off junctions, bends and underpasses so their gantries stand on plain road
  const plain = (s) => !within(MAP.under, s, 12) && !within(MAP.bridges, s, 8) && !oneWay(s) && !inRing(s, 45) && !within(MAP.turns, s, 45) && [-9, 0, 9].every((k) => keepL(s + k) && keepR(s + k) && medianAt(s + k));
  if (MAP.divided) checkpoints.forEach((c, i) => { if (i < NCP - 1) for (let k = 0; k < 200; k++) { const t = c + (k % 2 ? -1 : 1) * k * 2; if (plain(t)) { checkpoints[i] = t; break; } } });
  const placeAt = (s) => MAP.places.filter((p) => p[0] <= s).pop();

  // --- buildings (two rows)
  const bD0 = ROAD_HALF + SIDEWALK + 0.8;
  // tight bends: street frontage per metre of centreline shrinks on the inside and stretches on the outside
  const frontage = (s, side) => {
    if (side < 0 && inRing(s)) { const D = edgeD(side, bD0 - ROAD_HALF), a = roadAt(s - 1, D, {}), b = roadAt(s + 1, D, {}); return Math.hypot(a.x - b.x, a.z - b.z) / 2; }
    const f = 1 - (roadAngle(s + 12) - roadAngle(s - 12)) / 24 * edgeD(side, bD0 - ROAD_HALF);
    return Math.abs(f - 1) > 0.2 ? f : 1;
  };
  // suburb plot: garden wall with a lit gate, two-storey flat-roofed villa behind it. Returns the plot width
  const windowBatch = new Batch();
  const VILLA = [0xc9a878, 0xb8a888, 0xa8764e, 0xb07a62, 0x86949a];
  function villa(s, side, w = R(16, 23), pos) {
    const len = pos ? w : w / frontage(s + w / 2, side), sC = s + len / 2, f = -side; // f: local X towards the road
    if (pos) Object.assign(tmp, pos); else roadAt(sC, edgeD(side, bD0 - ROAD_HALF), tmp);
    const x = tmp.x, z = tmp.z, yaw = tmp.a, at = (batch, out, y, along, sx, sy, sz) => addLBox(batch, x, z, yaw, -f * out, y, along, sx, sy, sz);
    const col = VILLA[Math.floor(rng() * VILLA.length)], dep = R(8, 10.5), hw = w * R(0.6, 0.74), back = R(4.5, 6.5), h1 = 3.5, h2 = h1 + 3.2;
    const flip = rng() < 0.5 ? 1 : -1, gz = flip * (w / 2 - 3.4), up = hw * R(0.6, 0.8), upZ = -flip * (hw - up) / 2;
    // garden wall, gate and gate lamps
    trimBatch.tint(col, 0.5);
    const g0 = gz - 2.1, g1 = gz + 2.1, wall = (a, b) => { if (b - a > 0.3) { at(trimBatch, 0.15, 0.95, (a + b) / 2, 0.26, 1.9, b - a); at(trimBatch, 0.15, 1.95, (a + b) / 2, 0.42, 0.14, b - a); } };
    wall(-w / 2, g0); wall(g1, w / 2);
    trimBatch.tint(0x2a2f3a, 1); at(trimBatch, 0.2, 1.05, gz, 0.1, 1.8, 4.1);
    for (const p of [g0, g1]) { trimBatch.tint(col, 1); at(trimBatch, 0.15, 1.2, p, 0.5, 2.4, 0.5); at(lampBatch, 0.15, 2.52, p, 0.24, 0.24, 0.24); }
    if (!pos) lightPools.push({ s: sC + gz * len / w, d: edgeD(side, 3), y: 0.23, w: 6, l: 8, color: [0.4, 0.27, 0.13] });
    // house: ground floor, narrower upper floor, overhanging slabs, parapet, porch
    const mid = back + dep / 2;
    trimBatch.tint(col, 0.6); at(trimBatch, mid, h1 / 2, 0, dep, h1, hw); at(trimBatch, mid + 0.6, (h1 + h2) / 2, upZ, dep - 1.2, h2 - h1, up);
    trimBatch.tint(0xe8d8bc, 0.5); at(trimBatch, mid - 0.4, h1 + 0.1, 0, dep + 1.4, 0.24, hw + 0.7); at(trimBatch, mid + 0.4, h2 + 0.1, upZ, dep, 0.26, up + 0.8);
    at(trimBatch, back + 1.25, h2 + 0.6, upZ, 0.16, 0.8, up);
    for (const p of [-1.6, 1.6]) at(trimBatch, back - 0.85, h1 / 2, gz * 0.5 + p, 0.3, h1, 0.3);
    // windows: mostly lit
    // lit windows are HDR (1.4-1.85x) so they feed the bloom; dark glass stays at a fraction (same rng calls, same city layout)
    const row = (y, half, cz, out) => { for (let q = -half + 1.5; q < half - 0.8; q += 2.7) { const on = rng() < 0.68, col = on ? [0xffc873, 0xffdca0, 0xffb45a][Math.floor(rng() * 3)] : 0x1c2740, k = rng() < 0.5 ? 1.85 : 1.4; windowBatch.tint(col, on ? k : 0.75); at(windowBatch, out, y, cz + q, 0.08, 1.35, 1.5); } };
    row(1.75, hw / 2, 0, back - 0.03); row(h1 + 1.65, up / 2, upZ, back + 1.17);
    if (!pos) lightPools.push({ s: sC, d: edgeD(side, bD0 - ROAD_HALF + back - 2), y: 0.05, w: 7, l: w * 0.9, color: [0.3, 0.2, 0.09] });
    return len;
  }
  // room for a w x dep plot whose front middle is at road position (s, d)? Clear of every side street and every stretch of road, bends included
  const built = [], _fp = {}, _nr = {};
  const clearPlot = (x, z, yaw, side, w, dep) => {
    const mx = x + Math.cos(yaw) * side * dep / 2, mz = z - Math.sin(yaw) * side * dep / 2;
    for (const k of [-0.5, 0, 0.5]) for (const q of [0, 0.5, 1]) {
      const px = x + Math.sin(yaw) * w * k + Math.cos(yaw) * side * dep * q, pz = z + Math.cos(yaw) * w * k - Math.sin(yaw) * side * dep * q;
      if (onArm(px, pz, 3.2) || nearRoad(px, pz)) return false;
    }
    if (built.some((b) => Math.hypot(b[0] - mx, b[1] - mz) < (b[2] + Math.min(w, dep)) * 0.5)) return false;
    built.push([mx, mz, Math.min(w, dep)]);
    return true;
  };
  function nearRoad(x, z, m = 0) {
    for (const r of RINGS) if (Math.hypot(x - r.x, z - r.z) < 90) for (let s = r.s0; s <= r.s1; s += 2) {
      const q = roadAt(s, -(MED + 5.5), _nr); if (Math.hypot(x - q.x, z - q.z) < 5.5 + SIDEWALK + m) return true;
    }
    for (let i = 0; i < route.N; i += 3) {
      const dx = x - route.X[i], dz = z - route.Z[i];
      if (dx * dx + dz * dz > 2500) continue;
      const lat = dx * route.NX[i] + dz * route.NZ[i];
      if (Math.abs(dx * route.TX[i] + dz * route.TZ[i]) < 3.2 && lat < ROAD_HALF + SIDEWALK + m && lat > -((oneWay(i) || inRing(i) ? 5 : RIGHT + SIDEWALK) + m)) return true;
    }
    return false;
  }
  /* street pieces (tools/build_street.py). Awnings and tanks go into the trims mesh; the finer ones into a batch per 200 m block, without shadows and
     switched off in the distance. x = metres along the front from its middle, seen from
     the street left to right, z = out from the wall; `paint` = colours of this one's own materials; a negative width mirrors the piece */
  const PIECE = { frame: [0x1c1d22], stone: [0xa89a88, 1.2], iron: [0x4a505e], slat: [0x59606e, 0.8], slat2: [0x343945, 0.7], shell: [0xc4c9cc, 1.1], stripe: [0xdccda6] }, pieceGeos = {}, blocks = {};
  function piece(cx, cz, yaw, side, depth, name, x, y, z, paint, sx = 1, sy = 1, sz = 1) {
    if (!pieceGeos[name]) { // one vertex per corner of each flat face, not per triangle
      const geos = pieceGeos[name] = glbGeos(STREET_GLB, name);
      for (const m in geos) {
        const p = geos[m].attributes.position.array, n = geos[m].attributes.normal.array, seen = {}, v = [], idx = [];
        for (let i = 0; i < p.length; i += 3) {
          const c = [p[i], p[i + 1], p[i + 2], n[i], n[i + 1], n[i + 2]], key = c.map((q) => q.toFixed(3)).join();
          idx.push(seen[key] ??= v.push(c) - 1);
        }
        geos[m] = { v, idx };
      }
    }
    const key = Math.floor(cx / 200) + ',' + Math.floor(cz / 200);
    const geos = pieceGeos[name], b = name === 'awning' || name === 'tank' ? trimBatch : (blocks[key] ??= new Batch());
    for (const m in geos) {
      const { v, idx } = geos[m], base = b.p.length / 3;
      b.tint(...((paint && paint[m]) || PIECE[m]));
      for (const c of v) {
        const nx = c[3] / sx, ny = c[4] / sy, nz = c[5] / sz, l = Math.hypot(nx, ny, nz);
        b.p.push(...localPt(cx, cz, yaw, -side * (depth / 2 + z + c[2] * sz), y + c[1] * sy, side * (x + c[0] * sx)));
        b.n.push(...localPt(0, 0, yaw, -side * nz / l, ny / l, side * nx / l)); b.uv.push(0, 0); b.c.push(...b.rgb);
      }
      for (let i = 0; i < idx.length; i += 3) b.idx.push(base + idx[i], base + idx[i + (sx < 0 ? 2 : 1)], base + idx[i + (sx < 0 ? 1 : 2)]);
    }
  }
  /* one shop building centred at (cx, cz); `side` says which way its shopfront looks (1 = towards local -X) */
  function shop(cx, cz, yaw, side, w, h, depth, tall, sC) {
    // choose facade: tall buildings prefer >2 floor defs
    let fi = Math.floor(rng() * facadeTexs.length);
    if (tall && FACADE_DEFS[fi].floors < 3) fi = [2, 13, 15, 12][Math.floor(rng() * 4)];
    const facadeFace = side > 0 ? 'nx' : 'px';
    const fUV = { px: null, nx: null, py: null, ny: null, pz: null, nz: null }, wUV = { py: [[0, 0], [0, 0], [0, 0], [0, 0]], ny: null };
    fUV[facadeFace] = [[0, 0], [1, 0], [1, 1], [0, 1]];
    for (const k of ['px', 'nx', 'pz', 'nz']) wUV[k] = k === facadeFace ? null : (fw, fh) => [[0, 0], [fw / 6, 0], [fw / 6, fh / 6], [0, fh / 6]];
    // building batch: box uses local X = across (depth), local Z = along road (width)
    facadeBatches[fi].box(cx, h / 2 - 0.05, cz, depth, h, w, yaw, fUV);
    wallBatch.tint(new THREE.Color(FACADE_DEFS[fi].accent).lerp(new THREE.Color(0x6a6258), 0.4), 3).box(cx, h / 2 - 0.05, cz, depth, h, w, yaw, wUV);
    trimBatch.tint(new THREE.Color(FACADE_DEFS[fi].accent).lerp(new THREE.Color(0x8a7a6c), 0.65), 1.2);

    // ---- 3D facade trims: cornice slab, roof parapet ring, floor-line ledges
    const def = FACADE_DEFS[fi];
    const fdx = side > 0 ? -1 : 1; // local X direction toward the road
    const topY = h - 0.05;
    addLBox(trimBatch, cx, cz, yaw, 0, topY + 0.1, 0, depth + 0.52, 0.42, w + 0.52);
    addLBox(trimBatch, cx, cz, yaw, depth / 2 - 0.14, topY + 0.52, 0, 0.28, 0.72, w);
    addLBox(trimBatch, cx, cz, yaw, -(depth / 2 - 0.14), topY + 0.52, 0, 0.28, 0.72, w);
    addLBox(trimBatch, cx, cz, yaw, 0, topY + 0.52, w / 2 - 0.14, depth, 0.72, 0.28);
    addLBox(trimBatch, cx, cz, yaw, 0, topY + 0.52, -(w / 2 - 0.14), depth, 0.72, 0.28);
    const floors = def.floors, fh = ((1 - SIGN_TOP) * h) / floors;
    for (let fl = 0; fl < floors; fl++) {
      const y = fl ? -0.1 + SIGN_TOP * h + fl * fh : -0.1 + 0.30 * h;
      addLBox(trimBatch, cx, cz, yaw, fdx * (depth / 2 + 0.05), y, 0, 0.22, 0.17, w + 0.14);
    }
    const put = (...a) => piece(cx, cz, yaw, side, depth, ...a), balconies = [];
    if (rng() < 0.34) {
      for (let fl = 1; fl < floors; fl++) {
        const by = -0.1 + SIGN_TOP * h + fl * fh - 0.18, bw = w * R(0.36, 0.5), x0 = side * R(-w * 0.22, w * 0.22) - bw / 2, n = Math.max(1, Math.round(bw / 2));
        for (let k = 0; k < n; k++) put('balcony', x0 + k * bw / n, by, 0, null, bw / n);
        put('balconyEnd', x0, by, 0); put('balconyEnd', x0 + bw, by, 0, null, -1);
        balconies.push([x0, x0 + bw, by]);
      }
    }
    { // the painted upper windows get real sills, hoods, jambs and bars; a rain pipe runs down one end
      const b = (blocks[Math.floor(cx / 200) + ',' + Math.floor(cz / 200)] ??= new Batch()), O = [[0, 0], [0, 0], [0, 0], [0, 0]], back = fdx > 0 ? 'nx' : 'px';
      const bar = (x, y, z, sx, sy, sz, skip = '') => { // x along the front, z = out from the wall
        const uv = { px: O, nx: O, py: O, ny: O, pz: O, nz: O }; uv[back] = null; if (skip.includes('e')) uv.pz = uv.nz = null; if (skip.includes('v')) uv.py = uv.ny = null;
        const q = localPt(cx, cz, yaw, fdx * (depth / 2 + z + sz / 2), y, side * x); b.box(q[0], q[1], q[2], sz, sy, sx, yaw, uv);
      };
      const stone = new THREE.Color(def.accent).lerp(new THREE.Color(0x8a8074), 0.6), cw = w / def.cols, ww = cw * 0.6, wh = fh * 0.52;
      for (let fl = 0; fl < floors; fl++) for (let c = 0; c < def.cols; c++) {
        const x = (c + 0.5) * cw - w / 2, y1 = SIGN_TOP * h + fl * fh + fh * 0.78 - 0.05, y0 = y1 - wh;
        b.tint(stone, 1.1); bar(x, y0 - 0.1, 0, ww + 0.34, 0.12, 0.2); if (!def.arches) bar(x, y1 + 0.12, 0, ww + 0.5, 0.1, 0.42);
        for (const e of [-1, 1]) bar(x + e * (ww / 2 + 0.07), (y0 + y1) / 2, 0, 0.12, wh + 0.1, 0.13, 'v');
        b.tint(0x1a1815); bar(x, (y0 + y1) / 2, 0, 0.055, wh, 0.05, 'v'); if (!def.arches) bar(x, y0 + wh * 0.56, 0, ww, 0.05, 0.05, 'e');
      }
      b.tint(0x55504a); bar(side * (w / 2 - 0.16), (h + 0.31 * h) / 2, 0.03, 0.11, 0.69 * h, 0.11, 'v');
      b.tint(0x2c2a27); for (let y = 0.4 * h; y < h; y += 1.8) bar(side * (w / 2 - 0.16), y, 0, 0.2, 0.06, 0.17);
    }
    for (const [u, v] of def.acs) {
      const x = (u - 0.5) * w, k = Math.min(1, fh / 2.4), y = v * h - 0.05 - 0.32 * k;
      if ((def.banner && u > 0.8) || (x * side < 2.2 - w / 2 && y < 0.3 * h + 3.6)) continue; // never over a hanging or painted neon sign
      if (!balconies.some((b) => x > b[0] - 0.6 && x < b[1] + 0.6 && y > b[2] - 1.2 && y < b[2] + 1.3)) put('ac', x, y, 0, null, k, k, k);
    }
    // ---- shopfront: a window, door or shutter in front of each painted bay (the painted ground floor ends at 0.257 of the height)
    if (sC !== undefined) def.bays.forEach((kind, k) => {
      const bw = 0.94 * w / def.bays.length;
      put(kind, k * bw - 0.47 * w, 0.2, 0, { wall: [new THREE.Color(def.accent).lerp(new THREE.Color(0x6a5c50), 0.55), 0.8] }, bw, 0.257 * h - 0.25);
    });
    // ---- rooftop clutter: AC units and the odd water tank
    if (rng() < 0.72) {
      const lx = R(-depth * 0.28, depth * 0.28), lz = R(-w * 0.3, w * 0.3), sc = R(1.1, 1.7);
      rng(); rng(); rng(); // keeps the rest of the city where it was
      put('ac', side * lz, topY + 0.38, -side * lx - depth / 2, null, sc, sc, sc);
    }
    if (rng() < 0.42) {
      const lx = R(-depth * 0.24, depth * 0.24), lz = R(-w * 0.26, w * 0.26), sc = R(0.85, 1.2);
      put('tank', side * lz, topY + 0.4, -side * lx - depth / 2, { tank: [[0xd97a2b, 0x3e7fc1, 0xb8402e, 0xb9bdc2][Math.floor(rng() * 4)]] }, sc, sc, sc);
    }
    // awning, just under the sign band
    if (def.kind === 'open' && rng() < 0.8) {
      const cloth = [AWN_COLORS[awnKeys[Math.floor(rng() * 4)]], 1.2], n = Math.max(2, Math.round(w * 0.88 / 2.4)), aw = w * 0.88 / n;
      for (let k = 0; k < n; k++) put('awning', k * aw - w * 0.44, h * 0.30 - 0.9, 0, { cloth, under: [def.glow, 0.55] }, aw);
    }
    // ---- street dressing: hanging neon sign, its colour spilling on the pavement and wet road, produce crates by the door
    if (rng2() < 0.75) {
      const cu = fi % BLADE_COLS, cv = BLADE_ROWS - 1 - Math.floor(fi / BLADE_COLS);
      const u = (k) => (cu + k) / BLADE_COLS, v = (k) => (cv + k) / BLADE_ROWS, edge = Array(4).fill([u(0.01), v(0.01)]);
      const face = [[u(0), v(0)], [u(1), v(0)], [u(1), v(1)], [u(0), v(1)]];
      const p = localPt(cx, cz, yaw, fdx * (depth / 2 + 0.8), 0.3 * h + 2.0, -(w / 2 - R2(0.7, 1.6)));
      bladeBatch.box(p[0], p[1], p[2], 1.0, 2.5, 0.16, yaw, { px: edge, nx: edge, py: edge, ny: edge, pz: face, nz: face });
    }
    if (sC !== undefined) shops.push({ s: sC, side, w, door: (def.door - 0.5) * w * side }); // door: metres along the road from the middle
    const neon = hex3(def.neon);
    if (sC !== undefined) { // shop sign glowing into the smog in front of the facade
      const np = localPt(cx, cz, yaw, fdx * (depth / 2 + 1.3), 0.34 * h + 0.2, 0);
      addFogLight(np[0], np[1], np[2], neon, 0.4, 1.4);
    }
    if (sC !== undefined) lightPools.push({ s: sC, d: edgeD(side, 2.6), y: 0.23, w: 7, l: w * 1.15, color: neon.map((c) => c * 0.2) });
    if (sC !== undefined && !within(MAP.under, sC)) lightPools.push({ s: sC, d: edgeD(side, -2.4), w: 7.5, l: w * 0.9, color: neon.map((c) => c * 0.075) });
    if (rng2() < 0.6) {
      const z0 = R2(-w * 0.34, w * 0.1);
      for (let k = 0, n = 2 + Math.floor(rng2() * 3); k < n; k++) {
        const lx = fdx * (depth / 2 + 0.55), lz = z0 + k * 0.95;
        trimBatch.tint(0x7a5030, 1.3); addLBox(trimBatch, cx, cz, yaw, lx, 0.42, lz, 0.75, 0.85, 0.85);
        trimBatch.tint([0xf08a24, 0x5fae3c, 0xd8392c, 0xf2c431, 0x8a3f7a][Math.floor(rng2() * 5)], 1.6); addLBox(trimBatch, cx, cz, yaw, lx, 0.92, lz, 0.6, 0.2, 0.7);
      }
    }
  }
  /* side streets: asphalt, pavements, shops down both sides, a building closing the view, and cars queuing at the barricade */
  function buildArms() {
    const road = new Batch(), walk = new Batch();
    for (const r of ARMS) {
      const at = (t, d) => [r.x + r.tx * t + r.tz * d, r.z + r.tz * t - r.tx * d];
      const lane = (d0, d1, u0, u1) => { for (let t = 0; t < r.len; t += 24) { const A = at(t, d0), B = at(t, d1), C = at(t + 24, d1), D = at(t + 24, d0); road.quad([A[0], -0.02, A[1]], [B[0], -0.02, B[1]], [C[0], -0.02, C[1]], [D[0], -0.02, D[1]], [[u0, 0], [u1, 0], [u1, 1], [u0, 1]]); } };
      const h = r.w / 2;
      if (r.w > 20) { lane(h, 1.5, 0, 0.5); lane(-1.5, -h, 0.5, 0); lane(1.5, -1.5, 0.49, 0.45); } else if (r.w > 10) lane(h, -h, 0, 0.5); else { lane(h, 0, 0.18, 0.31); lane(0, -h, 0.31, 0.18); }
      const sub = r.s > MAP.suburb;
      for (const sd of [1, -1]) {
        for (let t = 6; t < r.len; t += 3) {
          const m = at(t + 1.5, sd * (h + 1.5));
          if (nearRoad(m[0], m[1], r.under && within(MAP.bridges, r.s) ? 9 : 0) || onArm(m[0], m[1])) continue;
          const A = at(t, sd * (h + 3)), B = at(t, sd * h), C = at(t + 3, sd * h), D = at(t + 3, sd * (h + 3)), q = [A, B, C, D].map((p) => [p[0], CURB_H, p[1]]);
          if (sd < 0) q.reverse();
          walk.quad(...q, [[0, t / 3], [1, t / 3], [1, t / 3 + 1], [0, t / 3 + 1]]);
        }
        for (let t = 20; t < r.len - 8;) {
          const w = sub ? R(16, 20) : R(10, 16), p = at(t + w / 2, sd * (h + 3.7));
          if (!clearPlot(p[0], p[1], r.a, sd, w, sub ? 17 : 11)) { t += 4; continue; }
          if (sub) villa(0, sd, w, { x: p[0], z: p[1], a: r.a });
          else { const c = at(t + w / 2, sd * (h + 9.2)), tall = rng() < 0.25; shop(c[0], c[1], r.a, sd, w, tall ? R(15, 24) : R(7, 13), 11, tall); }
          t += w + R(0.3, 2);
        }
        for (let t = 34 + (sd > 0 ? 0 : 16); t < r.len; t += 32) {
          const p = at(t, sd * (h + 0.9)), q = at(t, sd * (h - 1.6)), g = at(t, sd * (h - 3));
          if (nearRoad(p[0], p[1]) || onArm(p[0], p[1])) continue;
          concreteBatch.box(p[0], 3.6, p[1], 0.2, 7.2, 0.2, r.a, null); concreteBatch.box((p[0] + q[0]) / 2, 7.1, (p[1] + q[1]) / 2, 2.6, 0.14, 0.18, r.a, null);
          lampBatch.box(q[0], 6.98, q[1], 0.7, 0.06, 0.26, r.a, null);
          lightPools.push({ x: g[0], z: g[1], a: r.a, w: 9, l: 14, color: [0.42, 0.26, 0.11] });
        }
      }
      // end of the street: buildings facing back down it
      const yaw = Math.atan2(-r.tz, r.tx);
      for (const d of r.w > 20 ? [-16, 0, 16] : [0]) {
        const f = at(r.len + 2, d), c = at(r.len + 8, d);
        if (clearPlot(f[0], f[1], yaw, 1, 15.5, 11)) shop(c[0], c[1], yaw, 1, 15.5, sub ? R(7, 10) : R(12, 22), 11, !sub);
      }
      if (r.w > 10) {
        let t = 0; const d = -r.w / 4;
        for (let p; t < 60 && (p = at(t, d), nearRoad(p[0], p[1], -SIDEWALK) || onArm(p[0], p[1], 0) && ARMS.some((o) => o !== r && Math.hypot(o.x - p[0], o.z - p[1]) < 12)); t += 1);
        for (let k = 0; k < 2; k++) {
          const p = at(t + 5.5 + k * 7.5, d), g = makeTrafficMesh(['car', 'rickshaw', 'car'][Math.floor(rng2() * 3)], 0);
          if (nearRoad(p[0], p[1], -SIDEWALK + 5)) continue;
          g.position.set(p[0], 0, p[1]); g.rotation.y = r.a + Math.PI; scene.add(g);
          if (!k) { const b = at(t + 1, d); lightPools.push({ x: b[0], z: b[1], a: r.a, w: 5, l: 9, color: [0.4, 0.36, 0.26] }); }
        }
      }
    }
    // beside a flyover: slip roads at street level, shops along them
    for (const [a, b, , h] of MAP.bridges || []) {
      if (h < 5) continue;
      const g = (s, d, y) => { const p = roadAt(s, d); return [p.x, y, p.z]; };
      for (const side of [1, -1]) {
        const e = (out) => edgeD(side, out);
        for (let s = a + 2; s < b - 2; s += 4) {
          const lane = (o0, o1, y, u0, u1, k, batch) => { const L0 = side > 0 ? o1 : o0, R0 = side > 0 ? o0 : o1; batch.quad(g(s, e(L0), y), g(s, e(R0), y), g(s + 4, e(R0), y), g(s + 4, e(L0), y), [[u0, s / k], [u1, s / k], [u1, (s + 4) / k], [u0, (s + 4) / k]]); };
          lane(0, 4.6, -0.045, 0.18, 0.31, 24, road); lane(4.6, 9.2, -0.045, 0.31, 0.18, 24, road);
          const m = g(s + 2, e(10.7), 0); if (!onArm(m[0], m[2], 1)) lane(9.2, 12.2, CURB_H, 0, 1, 3, walk);
        }
        for (let s = a + 4; s < b - 16;) {
          const w = R(10, 16), p = roadAt(s + w / 2, e(12.9), {});
          if (!clearPlot(p.x, p.z, p.a, side, w, 11)) { s += 4; continue; }
          const c = roadAt(s + w / 2, e(18.4), {}), tall = rng() < 0.3; shop(c.x, c.z, c.a, side, w, tall ? R(15, 24) : R(7, 13), 11, tall);
          s += w + R(0.3, 2);
        }
        for (let s = a + 20; s < b - 10; s += 30) { const p = roadAt(s, e(5), {}); if (!onArm(p.x, p.z)) lightPools.push({ x: p.x, z: p.z, a: p.a, y: 0.04, w: 10, l: 18, color: [0.4, 0.25, 0.11] }); }
      }
    }
    for (const [b, m] of [[road, roadMat], [walk, walkMat]]) { const mesh = b.build(m, 'arms'); mesh.receiveShadow = true; scene.add(mesh); }
  }

  /* the Shaukat Ali Road flyover between the two legs of the U-turn: [x, z, yaw, deck height] every 12 m */
  function deckPath() {
    if (!MAP.deck) return [];
    const [a, b] = MAP.deck, out = [], p = {};
    for (let s = a; s <= b; s += 12) { roadAt(s, -19.7, p); out.push([p.x, p.z, p.a, 0.4 + 7.8 * THREE.MathUtils.smoothstep(s - a, 0, 120)]); }
    const e = out[out.length - 1];
    for (let k = 12; k <= 264; k += 12) out.push([e[0] + Math.sin(e[2]) * k, e[1] + Math.cos(e[2]) * k, e[2], 8.2]);
    return out;
  }

  /* everything that makes a divided road and its junctions: median, barricades, underpasses, bridges, roundabouts, flyover, street names */
  function buildJunctions() {
    const paint = new Batch(), glow = new Batch(), chev = new Batch(), p = {}, q = {};
    const grass = grimy(new THREE.MeshLambertMaterial({ color: 0x4a4c34 })), hedges = [];
    const under = (s, pad = 0) => within(MAP.under, s, pad);
    // median: kerbs, grass, hedge, double street lamps
    const med = (i) => medianAt(i + 0.5);
    scene.add(strip(0, CURB_H, 0, -MED, CURB_H, 1, 1, grass, med));
    scene.add(strip(0, 0, 0, 0, CURB_H, 1, 1 / 2, curbMat, med));
    scene.add(strip(-MED, 0, 0, -MED, CURB_H, 1, 1 / 2, curbMat, (i) => med(i) && !oneWay(i)));
    scene.add(strip(-MED, 0.12, 0, -16, 0.12, 1, 1, grass, (i) => oneWay(i) && kerbAt(i, -8) && med(i)));
    for (let s = 6; s < L - 8; s += 6) {
      if (!medianAt(s - 4) || !medianAt(s + 4) || within(MAP.turns, s, 6)) continue;
      if (within(SLOPES, s, 4)) continue; // concrete barrier instead, see below
      roadAt(s, -MED / 2, p);
      paint.tint(0x10150d); paint.box(p.x, 0.42, p.z, 0.7, 0.6, 4.6, p.a, null); // dark inside of the hedge, leaves around it
      for (const z of [-1.7, 0, 1.7]) hedges.push([...localPt(p.x, p.z, p.a, 0, 0.55, z), p.a]);
    }
    { // a mesh per 300 m, so that what is behind the camera is skipped
      const geo = foliageGeo(26, 0.42, 8), tiles = {}, o = new THREE.Object3D(), c = new THREE.Color(), hr = mulberry32(90);
      for (const h of hedges) (tiles[Math.floor(h[0] / 300) + ',' + Math.floor(h[2] / 300)] ??= []).push(h);
      for (const list of Object.values(tiles)) {
        const m = new THREE.InstancedMesh(geo.clone(), LEAF_MAT, list.length), box = new THREE.Box3();
        list.forEach(([x, y, z, a], i) => {
          o.position.set(x, y, z); o.rotation.set(0, a, 0); o.scale.set(0.78 + hr() * 0.2, 0.5 + hr() * 0.22, 1.25 + hr() * 0.2); o.updateMatrix(); m.setMatrixAt(i, o.matrix); box.expandByPoint(o.position);
          m.setColorAt(i, c.setHSL(0.22 + hr() * 0.05, 0.3, 0.2 + hr() * 0.08));
        });
        m.geometry.boundingSphere = box.getBoundingSphere(new THREE.Sphere()); m.geometry.boundingSphere.radius += 3; // instances are placed in world space
        m.name = 'hedges'; m.receiveShadow = true; scene.add(m);
      }
    }
    for (let s = 30; s < L - 20; s += 36) {
      let t = s; while ((!medianAt(t) || within(MAP.turns, t, 3)) && t < s + 30) t += 2;
      if (under(t, 8) || !medianAt(t)) continue;
      roadAt(t, -MED / 2, p);
      concreteBatch.box(p.x, p.y + 4.4, p.z, 0.26, 8.8, 0.26, p.a, null);
      for (const side of oneWay(t) ? [1] : [1, -1]) {
        addLBox(concreteBatch, p.x, p.z, p.a, side * 1.9, p.y + 8.6, 0, 3.8, 0.16, 0.2);
        addLBox(lampBatch, p.x, p.z, p.a, side * 3.6, p.y + 8.46, 0, 0.9, 0.08, 0.3);
        const hp = localPt(p.x, p.z, p.a, side * 3.6, p.y + 8.42, 0);
        addShaft(hp[0], hp[1], hp[2], 0, -1, 0, 8.35, 0.36, [1.0, 0.58, 0.27], 0.05, 0.85);
        addFogLight(hp[0], hp[1], hp[2], [1.0, 0.58, 0.27], 2.0, 0.55);
        const d = side > 0 ? 4 : -MED - 4;
        lightPools.push({ s: t, d, w: 12, l: 18, color: [0.5, 0.3, 0.13] }, { s: t, d, w: 2, l: 24, color: [0.26, 0.16, 0.07] });
      }
    }
    // barricades: along the kerb line wherever a side street opens, and neon arrows round the outside of every real corner
    const LEN = 2.4;
    for (const side of [1, -1]) for (let s = 4, k = 0; s < L - 6; s += LEN, k++) {
      const d = side > 0 ? ROAD_HALF + 0.35 : -0.35;
      const turn = MAP.turns.find((t) => s > t[0] - 8 && s < t[1] + 8), ringIn = RINGS.find((r) => s > r.s0 && s < r.s1);
      const outside = turn && (turn[2] === 'O' ? ringIn && side < 0 && s > ringIn.s0 + MAP.rings[RINGS.indexOf(ringIn)][1] + 2 && s < ringIn.s0 + MAP.rings[RINGS.indexOf(ringIn)][1] + 20 : side === (turn[2] === 'L' ? -1 : 1));
      roadAt(s, side > 0 ? d : -MED / 2, p);
      const rq = ringIn && side < 0 && roadAt(s, d, q), rd = rq ? Math.hypot(rq.x - ringIn.x, rq.z - ringIn.z) - ringIn.r : 0;
      const slip = side > 0 && (MAP.bridges || []).some(([a, b, , h]) => h > 5 && ((s > a - 1 && s < a + 10) || (s > b - 10 && s < b + 1)));
      const open = slip || (rd > 0.3 && rd < ROAD_HALF + 0.4) || (!under(s) && !within(MAP.bridges, s) && onArm(p.x, p.z, 0.6, side < 0));
      if (!open && !outside) continue;
      roadAt(s, d, p);
      const f = 1 - (roadAngle(s + 2) - roadAngle(s - 2)) / 4 * d, len = LEN * f; // actual kerb length of this piece
      paint.tint(k % 2 ? 0xe8e4da : 0xc8281e, 0.85); paint.box(p.x, 0.4, p.z, 0.44, 0.8, len, p.a, null);
      if (outside) {
        paint.tint(0x14161c); paint.box(p.x, 1.6, p.z, 0.1, 1.35, len * 0.96, p.a, null);
        const e = len * 0.46, out = -side * 0.07, c = (y, z) => localPt(p.x, p.z, p.a, out, y, z);
        if (side > 0) chev.quad(c(1.0, -e), c(1.0, e), c(2.2, e), c(2.2, -e)); else chev.quad(c(1.0, e), c(1.0, -e), c(2.2, -e), c(2.2, e), [[1, 0], [0, 0], [0, 1], [1, 1]]);
      } else {
        paint.tint(k % 2 ? 0xc8281e : 0xe8e4da, 0.85); paint.box(p.x, 1.15, p.z, 0.08, 0.3, len, p.a, null);
        if (k % 2) { glow.tint(0xff8a1e, 3); glow.box(p.x, 1.42, p.z, 0.2, 0.2, 0.2, p.a, null); lightPools.push({ x: p.x, z: p.z, a: p.a, w: 4, l: 4, color: [0.3, 0.13, 0.02] }); }
      }
    }
    // street names on the near corner of each junction
    const named = ARMS.filter((r) => r.name), cols = 2, rows = Math.ceil(named.length / cols), plates = new Batch();
    const plateTex = canvasTex(1024, rows * 64, (g, W, H) => named.forEach((r, i) => {
      const x = (i % cols) * W / cols, y = Math.floor(i / cols) * 64;
      g.fillStyle = '#0d4a9a'; g.fillRect(x, y, W / cols, 64); g.strokeStyle = '#ffffff'; g.lineWidth = 4; g.strokeRect(x + 5, y + 5, W / cols - 10, 54);
      font(g, 40, '900', '"Arial Narrow",Arial,sans-serif'); drawTextFit(g, r.name, x + W / cols / 2, y + 34, W / cols - 40, '#ffffff');
    }), { aniso: 8 });
    named.forEach((r, i) => {
      let s = Math.max(4, r.s - 45); const out = 0.9, d = edgeD(r.side, out);
      for (; s < r.s + 70; s++) { roadAt(s, d, p); if (onArm(p.x, p.z, 0.5)) break; }
      roadAt(s - 1.5, d, p);
      concreteBatch.box(p.x, 1.9, p.z, 0.14, 3.8, 0.14, p.a, null);
      const c = (x, y) => localPt(p.x, p.z, p.a, x, y, -0.1), u = (i % cols) / cols, v = 1 - (Math.floor(i / cols) + 1) / rows, X = r.side * 1.6; // over the pavement
      plates.quad(c(X + 2.3, 3.1), c(X - 2.3, 3.1), c(X - 2.3, 3.75), c(X + 2.3, 3.75), [[u, v], [u + 1 / cols, v], [u + 1 / cols, v + 1 / rows], [u, v + 1 / rows]]);
    });
    // bridges you drive over: solid ramps, then a deck on pillars. `sweep` drags a cross-section [d, height above the road] along the slope
    const sweep = (batch, s, e, sec) => { for (let n = 0; n + 1 < sec.length; n++) {
      const at = (ss, [d, y, street]) => { const o = roadAt(ss, d, q); return [o.x, y === null ? -0.1 : street ? y : o.y + y, o.z]; }; // null = down to the ground; street = measured from street level
      batch.quad(at(s, sec[n]), at(s, sec[n + 1]), at(e, sec[n + 1]), at(e, sec[n]));
    } };
    for (const [a, b, , h] of MAP.bridges) {
      const l = ROAD_HALF, r = -RIGHT, isOpen = (s) => heightAt(s) > 3.4 && heightAt(s + 3) > 3.4;
      for (let s = a + 10; s < b - 10; s += 3) {
        const e = Math.min(s + 3, b - 10), o = isOpen(s), low = o ? -1.2 : null;
        sweep(concreteBatch, s, e, [[l + 0.7, low], [l + 0.7, 1.05], [l, 1.05], [l, 0]]);
        sweep(concreteBatch, s, e, [[r, 0], [r, 1.05], [r - 0.7, 1.05], [r - 0.7, low]]);
        sweep(concreteBatch, s, e, [[-1.05, 0], [-1.35, 1.1], [-1.65, 1.1], [-1.95, 0]]);
        if (o) sweep(concreteBatch, s, e, [[r - 0.7, -1.2], [l + 0.7, -1.2]]);
        if (o !== isOpen(s - 3)) { const t = o ? s : s - 0.01; roadAt(t, -MED / 2, p); concreteBatch.box(p.x, p.y / 2 - 0.1, p.z, l - r + 1.4, p.y - 0.2, 0.6, p.a, null); }
        if (Math.round((s - a - 10) / 3) % 3 === 0) for (const side of [1, -1]) { glow.tint(0x4aa8ff, 1.6); for (const out of [0.35, 0.74]) { roadAt(s, edgeD(side, out), p); glow.box(p.x, p.y + (out < 0.5 ? 1.1 : 0.2), p.z, 0.1, 0.1, 1.6, p.a, null); } }
      }
      for (let s = a + 10; s < b - 10; s += 3) if (isOpen(s) && isOpen(s - 6) && Math.round((s - a) / 3) % 7 === 0) { // pillars, clear of the road underneath
        const y = heightAt(s) - 1.2, cols = [4.5, -7.5].map((d) => roadAt(s, d, {}));
        if (cols.some((c) => onArm(c.x, c.z, 1.6))) continue;
        for (const c of cols) concreteBatch.box(c.x, y / 2, c.z, 1.7, y, 1.7, c.a, null);
        roadAt(s, -MED / 2, p); concreteBatch.box(p.x, y - 0.45, p.z, 22, 0.9, 2.1, p.a, null);
      }
      for (const u of ARMS) if (u.under && u.s > a && u.s < b) for (const t of [-6, 0, 6, 12]) { // lights under the deck
        const x = u.x + u.tx * t, z = u.z + u.tz * t; lampBatch.box(x, h - 1.27, z, 2.4, 0.08, 0.4, u.a, null); lightPools.push({ x, z, a: u.a, y: 0.04, w: 16, l: 14, color: [0.4, 0.3, 0.18] });
        addShaft(x, h - 1.3, z, 0, -1, 0, Math.max(1, h - 1.4), 0.42, [1.0, 0.66, 0.36], 0.04, 0.9);
        addFogLight(x, h - 1.3, z, [1.0, 0.66, 0.36], 1.6, 0.6);
      }
    }
    // underpasses: retaining walls with a parapet at street level, and the crossing road on a slab over the top
    const uwall = new Batch(), wglow = new Batch();
    /* like sweep, for the walls: [d, y] with y above the road, or street level when it has a third item; textured in metres */
    const wall = (batch, s, e, sec, uv) => { for (let n = 0; n + 1 < sec.length; n++) {
      const at = (ss, [d, y, street]) => { const o = roadAt(ss, d, q); return [o.x, street ? y : heightAt(ss) + y, o.z]; }, up = (ss, c) => c[2] ? c[1] - heightAt(ss) : c[1];
      const A = sec[n], B = sec[n + 1]; batch.quad(at(s, A), at(s, B), at(e, B), at(e, A), uv ? uv(n) : [[s / 14, up(s, A) / 7], [s / 14, up(s, B) / 7], [e / 14, up(e, B) / 7], [e / 14, up(e, A) / 7]]);
    } };
    for (const [a, b, , h] of MAP.under) {
      const l = ROAD_HALF - 0.03, r = -RIGHT + 0.03, over = ARMS.filter((u) => u.under && u.side > 0 && u.s > a && u.s < b);
      for (let s = a + 10; s < b - 10; s += 3) {
        const e = Math.min(s + 3, b - 10), y = heightAt(s + 1.5), top = over.some((u) => Math.abs(s + 1.5 - u.s) < u.w / 2 + 1.5) ? -0.1 : Math.min(1, -y * 2);
        const lip = Math.min(top - 0.28, -0.15), deep = lip - Math.max(heightAt(s), heightAt(e)), tall = deep > 1.5; // the parapet hides the edge of the pavement slab; below it, room for a recessed panel over a plinth?
        for (const [d, o] of [[l, 1], [r, -1]]) { // o = outwards. Sections run from the back of the wall over the top to the road, or the other way round
          const put = (batch, sec) => wall(batch, s, e, o > 0 ? sec : sec.slice().reverse()), I = d + o * 0.2, Bk = d + o * 0.6;
          put(concreteBatch, tall ? [[Bk, -0.1, 1], [Bk, top, 1], [d, top, 1], [d, lip, 1], [I, lip, 1]] : [[Bk, -0.1, 1], [Bk, top, 1], [d, top, 1]]);
          put(uwall, tall ? [[I, lip, 1], [I, 0.95], [d, 0.88], [d, 0]] : [[d, top, 1], [d, 0]]);
          if (deep > 4.9) put(concreteBatch, [[I, 4.62], [d + o * 0.08, 4.62], [d + o * 0.08, 4.48], [I, 4.48]]); // cable tray
          if (tall && Math.round((s - a - 10) / 3) % 4 === 2) { // pier
            roadAt(s, d + o * 0.13, p); const y0 = heightAt(s) + 0.88, y1 = lip + 0.05; concreteBatch.box(p.x, (y0 + y1) / 2, p.z, 0.2, y1 - y0, 0.7, p.a, null);
          }
        }
        sweep(concreteBatch, s, e, [[-1.05, 0], [-1.35, 1.1], [-1.65, 1.1], [-1.95, 0]]);
        if (y < -3.6 && Math.round((s - a - 10) / 3) % 4 === 0) for (const side of [1, -1]) { // wall lights
          const d = side > 0 ? l : r, I = d + side * 0.17, y3 = heightAt(s) + 3.75; roadAt(s, d + side * 0.1, p);
          concreteBatch.box(p.x, y3 + 0.12, p.z, 0.24, 0.07, 1.9, p.a, null); lampBatch.box(p.x, y3, p.z, 0.1, 0.12, 1.7, p.a, null);
          addShaft(p.x - side * Math.cos(p.a) * 0.2, y3, p.z + side * Math.sin(p.a) * 0.2, -side * Math.cos(p.a), -0.07, side * Math.sin(p.a), 6.2, 0.32, [1.0, 0.68, 0.4], 0.05, 1.15);
          addFogLight(p.x - side * Math.cos(p.a) * 0.25, y3, p.z + side * Math.sin(p.a) * 0.25, [1.0, 0.68, 0.4], 1.5, 0.45);
          for (const k of [-2, -1, 0, 1]) wall(wglow, s + k * 2.6, s + (k + 1) * 2.6, side > 0 ? [[I, 6.4], [I, 0.96]] : [[I, 0.96], [I, 6.4]], () => { const u0 = (k + 2) / 4, u1 = (k + 3) / 4, v0 = side > 0 ? 1 : 0; return [[u0, v0], [u0, 1 - v0], [u1, 1 - v0], [u1, v0]]; });
          lightPools.push({ s, d: edgeD(side, -2.5), w: 8, l: 12, color: [0.42, 0.27, 0.13] });
        }
      }
      for (const u of over) {
        roadAt(u.s, -MED / 2, p);
        const big = u.w > 20, W = u.w + 3, wide = l - r + 1.2, box = (lx, y, lz, sx, sy, sz) => addLBox(concreteBatch, p.x, p.z, p.a, lx, y, lz, sx, sy, sz);
        box(0, -0.56, 0, wide, 1, W);
        for (const lz of [-W / 2 + 0.2, W / 2 - 0.2]) { box(0, 0.45, lz, wide, 1.1, 0.4); for (let x = -12; x <= 12; x += 4) { glow.tint(0xffc070, 2); const c = localPt(p.x, p.z, p.a, x, 1.08, lz); glow.box(c[0], c[1], c[2], 0.3, 0.14, 0.14, p.a, null); } }
        for (let lz = -W / 2 + 1.5; lz < W / 2; lz += 5) { box(0, (h - 1) / 2, lz, 0.9, -h - 1, 0.9); for (const lx of [7, -7]) { addLBox(lampBatch, p.x, p.z, p.a, lx, -1.12, lz, 1.6, 0.08, 0.3); lightPools.push({ s: u.s + lz, d: lx - MED / 2, w: 9, l: 9, color: [0.36, 0.26, 0.15] }); } }
        if (!big) continue;
        // Kalma Chowk: Ferozepur Road's flyover above the junction, and the Metrobus viaduct with a bus on it above that
        const span = 296;
        box(0, 6.4, 0, span, 1.3, 14); box(0, 13, 0, span, 1.2, 9);
        for (const lz of [-7, 7]) { box(0, 7.4, lz, span, 0.9, 0.35); for (let x = -60; x <= 60; x += 5) { glow.tint(0xffc070, 2); const c = localPt(p.x, p.z, p.a, x, 7.95, lz); glow.box(c[0], c[1], c[2], 0.3, 0.14, 0.14, p.a, null); } }
        for (const lz of [-4.4, 4.4]) box(0, 14, lz, span, 0.9, 0.25);
        for (const lx of [-126, -92, -58, -24, 24, 58, 92, 126]) box(lx, 6.4, 0, 2, 12.8, 2);
        const c = localPt(p.x, p.z, p.a, 9, 15.3, -1.8); paint.tint(0xc8201c, 1.2); paint.box(c[0], c[1], c[2], 18, 2.8, 2.5, p.a, null); glow.tint(0xffe2a8, 0.55); for (let k = -3; k <= 3; k++) { const w = localPt(c[0], c[2], p.a, k * 2.4, c[1] + 0.35, 0); glow.box(w[0], w[1], w[2], 1.9, 0.9, 2.56, p.a, null); }
      }
    }
    if (uwall.p.length) {
      const map = makeUnderpassTex(), um = uwall.build(grimy(new THREE.MeshLambertMaterial({ map, bumpMap: map, bumpScale: 0.025 }), 0.8), 'underpass'); um.receiveShadow = true;
      const gm = wglow.build(pooled(new THREE.MeshBasicMaterial({ map: makeGlowTex(), color: 0xffd9b0, transparent: true, depthWrite: false, toneMapped: false }), 2.6), 'underpassGlow'); gm.renderOrder = 2;
      scene.add(um, gm);
    }
    // roundabouts: the ring road, a planted island with a floodlit monument, lamps round the edge
    for (const r of RINGS) {
      const flat = (geo, y, mat) => { const m = new THREE.Mesh(geo, mat); m.position.set(r.x, y, r.z); m.receiveShadow = true; scene.add(m); return m; };
      flat(new THREE.RingGeometry(r.r - 0.5, r.r + ROAD_HALF + 0.2, 96), -0.012, damp_(new THREE.MeshStandardMaterial({ color: 0x24262a, roughness: 0.65 }))).rotation.x = -Math.PI / 2;
      flat(new THREE.CylinderGeometry(r.r - 0.5, r.r - 0.5, 0.6, 72), 0, grass);
      flat(new THREE.CylinderGeometry(r.r - 0.02, r.r - 0.02, CURB_H * 2, 72, 1, true), 0, curbMat);
      const stone = (y, w, h) => { paint.tint(0xcdb896, 0.95); paint.box(r.x, y, r.z, w, h, w, r.a, null); };
      stone(0.7, 13, 1); stone(1.6, 9, 0.9); stone(2.5, 5.5, 1); stone(8, 2.4, 10); stone(13.4, 3.4, 0.8); glow.tint(0xffd27a, 2.6); glow.box(r.x, 14.6, r.z, 1.5, 1.6, 1.5, r.a + 0.78, null);
      lightPools.push({ x: r.x, z: r.z, a: 0, y: 0.36, w: 34, l: 34, color: [0.5, 0.36, 0.18] });
      for (let k = 0; k < 10; k++) { const a = k * TAU / 10; paint.tint(0x3f6b34, 0.9); paint.box(r.x + Math.sin(a) * 16, 0.9, r.z + Math.cos(a) * 16, 3, 1.3, 2, a, null); }
      for (let k = 0; k < 8; k++) {
        const a = k * TAU / 8 + 0.2, at = (d) => [r.x + Math.sin(a) * d, r.z + Math.cos(a) * d], c = at(r.r - 1.6), m = at(r.r + 0.4), l = at(r.r + 2.2), g = at(r.r + 5);
        concreteBatch.box(c[0], 4.4, c[1], 0.26, 8.8, 0.26, a, null); concreteBatch.box(m[0], 8.6, m[1], 0.2, 0.16, 4, a, null); lampBatch.box(l[0], 8.46, l[1], 0.3, 0.08, 0.9, a, null);
        addShaft(l[0], 8.42, l[1], 0, -1, 0, 8.35, 0.36, [1.0, 0.58, 0.27], 0.05, 0.85);
        addFogLight(l[0], 8.42, l[1], [1.0, 0.58, 0.27], 1.9, 0.55);
        lightPools.push({ x: g[0], z: g[1], a, w: 14, l: 14, color: [0.5, 0.3, 0.13] });
      }
      addFogLight(r.x, 14.6, r.z, [1.0, 0.72, 0.36], 3.0, 2.6); // floodlit island monument
    }
    // flyover between the legs of the U-turn
    const path = deckPath();
    for (let i = 0; i + 1 < path.length; i++) {
      const [x0, z0, a0, h0] = path[i], [x1, z1, a1, h1] = path[i + 1], A = (d, y) => localPt(x0, z0, a0, d, h0 + y, 0), B = (d, y) => localPt(x1, z1, a1, d, h1 + y, 0);
      concreteBatch.quad(A(7.5, 0), A(-7.5, 0), B(-7.5, 0), B(7.5, 0)); concreteBatch.quad(A(-7.5, -1.2), A(7.5, -1.2), B(7.5, -1.2), B(-7.5, -1.2));
      for (const e of [7.5, -7.5]) { const f = [A(e, -1.2), A(e, 1), B(e, 1), B(e, -1.2)]; concreteBatch.quad(...f); concreteBatch.quad(...f.slice().reverse()); }
      glow.tint(0xffb45a, 2); for (const e of [7.56, -7.56]) { const m = A(e, 0.6); glow.box(m[0], m[1], m[2], 0.1, 0.12, 2.2, a0, null); }
      if (i % 2 && h0 > 3.5 && !nearRoad(x0, z0, 2.5 - SIDEWALK)) { // no pier on the U-turn itself
        concreteBatch.box(x0, (h0 - 1.2) / 2, z0, 3.2, h0 - 1.2, 1.7, a0, null); concreteBatch.box(x0, h0 - 1.6, z0, 9, 0.9, 1.9, a0, null); }
      if (i % 3 === 0) { const m = A(0, 0); concreteBatch.box(m[0], h0 + 4, m[2], 0.2, 8, 0.2, a0, null); for (const e of [2.4, -2.4]) { const l = A(e, 7.9); lampBatch.box(l[0], l[1], l[2], 1, 0.08, 0.3, a0, null); addShaft(l[0], l[1] - 0.05, l[2], 0, -1, 0, 7.8, 0.4, [1.0, 0.6, 0.28], 0.04, 0.9); addFogLight(l[0], l[1] - 0.05, l[2], [1.0, 0.6, 0.28], 1.8, 0.6); } lightPools.push({ x: x0, z: z0, a: a0, y: 0.16, w: 14, l: 16, color: [0.26, 0.17, 0.08] }); }
    }
    const chevTex = canvasTex(256, 128, (g, W, H) => { g.fillStyle = '#120a02'; g.fillRect(0, 0, W, H); g.fillStyle = '#ffb21e'; for (const x of [34, 134]) { g.beginPath(); g.moveTo(x, 14); g.lineTo(x + 36, 14); g.lineTo(x + 86, 64); g.lineTo(x + 36, 114); g.lineTo(x, 114); g.lineTo(x + 50, 64); g.closePath(); g.fill(); } }, { aniso: 8 });
    const lit = (map, k) => new THREE.MeshBasicMaterial({ map, toneMapped: false, color: new THREE.Color(k, k, k) });
    const pm = paint.build(grimy(new THREE.MeshLambertMaterial({ vertexColors: true })), 'junctions'); pm.castShadow = pm.receiveShadow = true;
    scene.add(pm, glow.build(new THREE.MeshBasicMaterial({ vertexColors: true, toneMapped: false }), 'junctionLights'), chev.build(lit(chevTex, 2.2), 'arrows'), plates.build(lit(plateTex, 1.4), 'streetNames'));
  }

  /* draw a mesh with world coordinates only while the camera is within `dist` of its middle (three.js switches it) */
  function nearOnly(m, dist) {
    const lod = new THREE.LOD(), c = m.geometry.boundingSphere.center;
    lod.position.copy(c); m.position.copy(c).negate(); m.matrixAutoUpdate = true;
    lod.addLevel(m, 0); lod.addLevel(new THREE.Object3D(), dist);
    return lod;
  }
  /* the merged meshes span the whole map, so none of them is ever off screen: cut the big ones into 400 m tiles that share the same vertices */
  function splitMeshes() {
    for (const m of scene.children.filter((o) => o.isMesh && !o.isInstancedMesh && o.geometry.index && o.geometry.index.count > 6000)) {
      const { index, attributes } = m.geometry, pos = attributes.position, tiles = new Map(), v = new THREE.Vector3();
      for (let i = 0; i < index.count; i += 3) {
        const a = index.getX(i), key = Math.floor(pos.getX(a) / 400) + ',' + Math.floor(pos.getZ(a) / 400);
        if (!tiles.has(key)) tiles.set(key, []);
        tiles.get(key).push(a, index.getX(i + 1), index.getX(i + 2));
      }
      if (tiles.size < 2) continue;
      for (const list of tiles.values()) {
        const g = new THREE.BufferGeometry(), box = new THREE.Box3();
        for (const k in attributes) g.setAttribute(k, attributes[k]);
        g.setIndex(list);
        for (const i of list) box.expandByPoint(v.fromBufferAttribute(pos, i));
        g.boundingBox = box; g.boundingSphere = box.getBoundingSphere(new THREE.Sphere());
        const t = new THREE.Mesh(g, m.material);
        t.name = m.name; t.castShadow = m.castShadow; t.receiveShadow = m.receiveShadow; t.renderOrder = m.renderOrder; t.frustumCulled = true;
        scene.add(/^(trims|blades|lamps)$/.test(m.name) ? nearOnly(t, 640 + g.boundingSphere.radius) : t); // small things: past 620 m they are plain fog colour
      }
      scene.remove(m);
    }
  }

  if (MAP.divided) deckPath().forEach((p) => built.push([p[0], p[1], 24]));
  for (const r of RINGS) built.push([r.x, r.z, 2 * (r.r + ROAD_HALF)]);
  for (const side of [1, -1]) {
    let s = 12 + R(0, 4);
    while (s < L - 18) {
      const home = s > MAP.suburb && (!MAP.divided || rng() < 0.8);
      const w = home ? R(16, 23) : R(9.5, 18);
      if (MAP.divided) {
        roadAt(s + w / 2, edgeD(side, 5.4), _fp);
        if ((side < 0 && oneWay(s)) || within(MAP.bridges, s, 14) || frontage(s + w / 2, side) < 0.5 || !clearPlot(_fp.x, _fp.z, _fp.a, side, w, home ? 17 : 12)) { s += 3; continue; }
      }
      if (home) { s += villa(s, side, w) + 0.3; continue; }
      const len = w / frontage(s + w / 2, side);
      const sC = s + len / 2;
      if (sC > L - 14) break;
      const tall = rng() < 0.28;
      const h = tall ? R(17, 30) : R(6.8, 13.5);
      const depth = R(9, 13);
      roadAt(sC, edgeD(side, bD0 - ROAD_HALF + depth / 2), tmp);
      shop(tmp.x, tmp.z, tmp.a, side, w, h, depth, tall, sC);
      s += len + R(0.15, 0.9);
    }
  }
  if (MAP.divided) buildArms();
  facadeBatches.forEach((b, i) => {
    if (!b.p.length) return;
    // signs, neon borders, shop interiors, hanging bulbs and lit upper windows are painted into the facade texture: bloomMat pushes
    // those bright texels into HDR so only they glow, while the plaster, brickwork and closed shutters stay put
    const m = b.build(facadeBloom(grimy(new THREE.MeshBasicMaterial({ map: facadeTexs[i], color: 0xd0c8c0 }), 0.75, 2.6)), 'facade' + i);
    scene.add(m);
  });
  scene.add(bladeBatch.build(new THREE.MeshBasicMaterial({ map: makeBladeTex(), toneMapped: false, color: new THREE.Color(1.75, 1.75, 1.75) }), 'blades'));
  scene.add(wallBatch.build(grimy(new THREE.MeshBasicMaterial({ map: wallTex, vertexColors: true }), 0.9, 1.1), 'walls'));
  if (windowBatch.p.length) scene.add(windowBatch.build(new THREE.MeshBasicMaterial({ vertexColors: true, toneMapped: false }), 'windows'));
  // trims (cornices, parapets, ledges) and street pieces
  {
    const tm = trimBatch.build(grimy(new THREE.MeshLambertMaterial({ vertexColors: true })), 'trims');
    tm.castShadow = true; tm.receiveShadow = true;
    const small = (m) => { // the biggest meshes of the map: normals in 4 bytes, no uvs
      const g = m.geometry, n = g.attributes.normal.array, n8 = new Int8Array(n.length / 3 * 4);
      for (let i = 0; i < n.length; i++) n8[(i / 3 | 0) * 4 + i % 3] = Math.round(n[i] * 127);
      g.deleteAttribute('uv'); g.setAttribute('normal', new THREE.BufferAttribute(n8, 4, true));
      return m;
    };
    small(tm);
    for (const k in blocks) {
      const m = small(blocks[k].build(tm.material, 'streetPieces'));
      m.receiveShadow = true; scene.add(nearOnly(m, 320));
    }
    scene.add(tm);
  }

  // --- skyline towers
  const towerTex = makeTowerTex();
  const towerWallFn = (fw, fh) => [[0, 0], [fw / 8, 0], [fw / 8, fh / 8], [0, fh / 8]];
  for (let s = 60; s < L - 40; s += R(45, 85)) {
    const side = rng() < 0.5 ? 1 : -1;
    const d = edgeD(side, bD0 - ROAD_HALF + R(26, 130));
    roadAt(s, d, tmp);
    const w = R(16, 27), dep = R(16, 27), h = R(28, 92);
    if (s > MAP.suburb || (MAP.divided && (nearRoad(tmp.x, tmp.z, 24) || onArm(tmp.x, tmp.z, 20) || built.some((b) => Math.hypot(b[0] - tmp.x, b[1] - tmp.z) < 24))) || route.X.some((x, i) => i % 6 === 0 && Math.hypot(x - tmp.x, route.Z[i] - tmp.z) < bD0 + 20)) continue; // houses only / would stand on another stretch of road
    towerBatch.box(tmp.x, h / 2 - 0.1, tmp.z, dep, h, w, tmp.a, { px: towerWallFn, nx: towerWallFn, pz: towerWallFn, nz: towerWallFn, py: (fw) => [[0, 0], [fw / 8, 0], [fw / 8, fw / 8], [0, fw / 8]] });
    // rooftop crown
    towerBatch.box(tmp.x, h + 1.6, tmp.z, dep * 0.5, 3.2, w * 0.5, tmp.a, { px: towerWallFn, nx: towerWallFn, pz: towerWallFn, nz: towerWallFn, py: (fw) => [[0, 0], [fw / 8, 0], [fw / 8, fw / 8], [0, fw / 8]] });
  }
  { const tw = towerBatch.build(bloomMat(new THREE.MeshBasicMaterial({ map: towerTex }), { gain: 1.25, lo: 0.22, hi: 0.46, key: 'tower' }), 'towers'); scene.add(tw); }

  // --- billboards
  const BILLBOARDS = [
    { t1: 'DOODH PATTI', t2: 'CHAI · 2 CUPS FOR 50', bg1: '#1c0f2e', bg2: '#3a1a4a', accent: '#ffb03a', fg2: '#ffe9b0', glow: '#ffb03a' },
    { t1: 'FASTEST 5G', t2: 'STREAM WITHOUT BUFFERING', bg1: '#08163a', bg2: '#122a6e', accent: '#37d6ff', fg2: '#bfe0ff', glow: '#37d6ff' },
    { t1: 'MEGA SALE 50%', t2: 'ANARKALI BAZAAR · THIS WEEK', bg1: '#3a0a18', bg2: '#6e1230', accent: '#ffd23a', fg2: '#fff3c4', glow: '#ffd23a' },
    { t1: 'LAHORE NIGHTS', t2: 'FOOD STREET · EVERY FRIDAY', bg1: '#06261f', bg2: '#0d4a3c', accent: '#35f0b0', fg2: '#c9f2e2', glow: '#35f0b0' },
    { t1: 'NIGHT RUN 2026', t2: 'REGISTER AT IQBAL PARK', bg1: '#170f35', bg2: '#3a1f8c', accent: '#ff4fb0', fg2: '#ffd0ec', glow: '#ff4fb0' },
    { t1: 'STREAMING NOW', t2: 'NEW SERIES EVERY FRIDAY', bg1: '#0c0e1c', bg2: '#1c2440', accent: '#9f8bff', fg2: '#cfd6ff', glow: '#9f8bff' },
    { t1: 'TOUR LAHORE FORT', t2: 'GUIDED WALKS EVERY HOUR', bg1: '#08283c', bg2: '#0f4e6e', accent: '#ffc23a', fg2: '#c9ecff', glow: '#ffc23a' },
    { t1: 'HOTEL SHAHI', t2: 'ROOMS FROM 5,500 / NIGHT', bg1: '#2c1c0c', bg2: '#5a3a18', accent: '#f0c060', fg2: '#fff0cc', glow: '#ffcf70' },
  ];
  for (const k in MAP.ads) [BILLBOARDS[k].t1, BILLBOARDS[k].t2] = MAP.ads[k];
  const bbTexs = BILLBOARDS.map(makeBillboardTex);
  const bbGeo = new THREE.PlaneGeometry(9.2, 3.45);
  const bbBackMat = new THREE.MeshLambertMaterial({ color: 0x3c4046 });
  const bbBacks = [];
  let bbIdx = 0;
  for (let s = 150; s < L - 120; s += MAP.divided ? 330 : 250) {
    const side = (bbIdx % 2 === 0) ? -1 : 1;
    let ss = s + (bbIdx % 3) * 24;
    if (MAP.gate && [...checkpoints, MAP.gate.s].some((c) => Math.abs(c - ss) < 24)) ss += 48;
    if (MAP.divided) while (!plain(ss) || within([...MAP.signs, ...MAP.halts.map((h) => ({ s: h }))].map((q) => [q.s, q.s]), ss, 14)) ss += 6;
    roadAt(ss, edgeD(side, 2.6), tmp);
    const yaw = tmp.a;
    // two poles
    concreteBatch.box(tmp.x, 4.4, tmp.z, 0.34, 8.8, 0.34, yaw, null);
    for (const lz of [-3.2, 3.2]) {
      const pp = localPt(tmp.x, tmp.z, yaw, 0, 4.4, lz);
      concreteBatch.box(pp[0], pp[1], pp[2], 0.32, 8.8, 0.32, yaw, null);
    }
    const bbDef = BILLBOARDS[bbIdx % BILLBOARDS.length];
    const bc = hex3(bbDef.accent), bm = Math.max(...bc) || 1;
    addFogLight(tmp.x, 9.6, tmp.z, bc.map((v) => v / bm), 2.0, 3.0); // the lit billboard face glowing into the smog
    const face = new THREE.Mesh(bbGeo, new THREE.MeshBasicMaterial({ map: bbTexs[bbIdx % bbTexs.length], toneMapped: false, color: new THREE.Color(1.9, 1.9, 1.9) }));
    lightPools.push({ s: ss + 7, d: edgeD(side, -4.4), w: 6, l: 13, color: hex3(bbDef.accent).map((v) => v * 0.24) });
    face.position.set(tmp.x, 9.6, tmp.z); face.rotation.y = yaw + Math.PI;
    scene.add(face);
    bbBacks.push({ x: tmp.x - Math.sin(yaw) * 0.05, y: 9.6, z: tmp.z - Math.cos(yaw) * 0.05, yaw });
    bbIdx++;
  }
  instanceField(scene, 'billboardBacks', bbGeo, bbBackMat, bbBacks, { tile: 1e5 });

  // --- overhead flyovers (decor, high above the road)
  for (const fs of MAP.flyovers) {
    roadAt(fs, 0, tmp);
    const yaw = tmp.a;
    const span = 2 * (ROAD_HALF + SIDEWALK + 22);
    concreteBatch.box(tmp.x, 8.6, tmp.z, span, 1.5, 9, yaw, null);
    // parapets
    for (const lz of [-4.3, 4.3]) {
      const p = localPt(tmp.x, tmp.z, yaw, 0, 9.8, lz);
      concreteBatch.box(p[0], p[1], p[2], span, 0.9, 0.35, yaw, null);
    }
    // pillars on the sidewalks
    for (const lx of [-(ROAD_HALF + 2.3), ROAD_HALF + 2.3]) {
      const p = localPt(tmp.x, tmp.z, yaw, lx, 0, 0);
      concreteBatch.box(p[0], 3.95, p[2], 1.7, 7.9, 1.7, yaw, null);
      concreteBatch.box(p[0], 7.95, p[2], 2.6, 0.5, 2.6, yaw, null);
    }
  }

  // --- Minar-e-Pakistan–style landmark (fluted tapering tower, balcony, dome crown, golden crescent) in Iqbal Park
  if (MAP.minar) {
    roadAt(MAP.minar, 66, tmp);
    const grp = new THREE.Group();
    grp.position.set(tmp.x, 0, tmp.z); grp.rotation.y = tmp.a; grp.scale.setScalar(1.95);
    // floodlit at night → self-lit warm stone materials
    const sand = new THREE.MeshBasicMaterial({ color: 0x9c8a72 });
    const sandDark = new THREE.MeshBasicMaterial({ color: 0x6c5c4c });
    const gold = new THREE.MeshBasicMaterial({ color: new THREE.Color(4.2, 2.8, 0.9), toneMapped: false }); // HDR gold: a small bright crescent, so it needs the headroom to halo in the bloom
    const add = (geo, mat, y) => { const m = new THREE.Mesh(geo, mat); m.position.y = y; grp.add(m); return m; };
    add(new THREE.CylinderGeometry(19, 21, 2.2, 8), sand, 1.1);            // plinth
    add(new THREE.CylinderGeometry(12.5, 14, 2.6, 8), sand, 3.5);          // terrace
    add(new THREE.CylinderGeometry(7.5, 9.2, 6.5, 20), sand, 8.05);        // flared base
    add(new THREE.CylinderGeometry(3.9, 6.4, 27, 20), sand, 24.8);         // tapering shaft
    add(new THREE.CylinderGeometry(5.0, 4.6, 1.1, 24), sandDark, 39.0);    // balcony
    add(new THREE.CylinderGeometry(3.3, 3.7, 9, 20), sand, 44.0);          // upper shaft
    add(new THREE.SphereGeometry(3.3, 18, 12), sandDark, 49.2).scale.set(1, 0.72, 1); // dome
    add(new THREE.ConeGeometry(0.6, 3.4, 10), gold, 52.6);                 // finial
    const cres = new THREE.Mesh(new THREE.TorusGeometry(1.25, 0.22, 8, 22, Math.PI * 1.35), gold);
    cres.position.y = 54.6; cres.rotation.z = -0.62; grp.add(cres);
    // soft warm aura behind the crescent (billboard, occluded by the tower and buildings): the thin gold arc is too small on screen to halo on its own
    const aura = new THREE.Sprite(new THREE.SpriteMaterial({ map: makeGlowTex(), color: new THREE.Color(1.25, 0.82, 0.3), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false }));
    aura.position.set(0, 54.9, -0.3); aura.scale.set(6.5, 6.5, 1); grp.add(aura);
    scene.add(grp);
    addFogLight(tmp.x, 28, tmp.z, [1.0, 0.68, 0.36], 4.0, 5.5); // warm floodlit haze around the Minar
    // warm floodlight glow at the base
    lightPools.push({ s: MAP.minar, d: 66, w: 74, l: 74, color: [0.62, 0.42, 0.2] });
  }

  // --- trees (instanced)
  {
    const spots = trees;
    for (const side of [1, -1]) {
      let s = 22 + R(0, 10);
      while (s < L - 16) {
        if (rng() < 0.2 || (MAP.divided && (!(side > 0 ? keepL : keepR)(Math.round(s))))) { s += R(8, 16); continue; }
        spots.push({ s, side, sc: R(0.8, 1.25), hue: R(0, 1) });
        s += R(16, 34);
      }
    }
    const n = spots.length;
    const trunkGeo = new THREE.CylinderGeometry(0.11, 0.24, 4.6, 9); trunkGeo.translate(0, 0.6, 0);
    const trunkMat = new THREE.MeshLambertMaterial({ color: 0x40382e });
    const trunks = new THREE.InstancedMesh(trunkGeo, trunkMat, n);
    const canGeo = foliageGeo(46, 0.42, 5); canGeo.scale(1.9, 1.9, 1.9);
    const cans = new THREE.InstancedMesh(canGeo, LEAF_MAT, n * 3);
    const dummy = new THREE.Object3D(); const col = new THREE.Color();
    spots.forEach((t, i) => {
      roadAt(t.s, edgeD(t.side, 1.5), tmp);
      dummy.position.set(tmp.x, 1.7 * t.sc, tmp.z);
      dummy.rotation.set(0, rng() * 6, 0); dummy.scale.set(t.sc, t.sc, t.sc);
      dummy.updateMatrix(); trunks.setMatrixAt(i, dummy.matrix);
      // main canopy
      dummy.position.set(tmp.x, 4.15 * t.sc, tmp.z);
      dummy.scale.set(t.sc * R(0.86, 1.06), t.sc * R(0.72, 0.95), t.sc * R(0.86, 1.06));
      dummy.rotation.set(R(0, 3), R(0, 3), R(0, 3));
      dummy.updateMatrix(); cans.setMatrixAt(i * 3, dummy.matrix);
      col.setHSL(0.2 + t.hue * 0.06, 0.3, 0.17 + t.hue * 0.06); cans.setColorAt(i * 3, col);
      // secondary blob
      dummy.position.set(tmp.x + R(-0.8, 0.8), (4.0 + R(-0.2, 0.4)) * t.sc, tmp.z + R(-0.8, 0.8));
      dummy.scale.set(t.sc * R(0.55, 0.78), t.sc * R(0.5, 0.72), t.sc * R(0.55, 0.78));
      dummy.updateMatrix(); cans.setMatrixAt(i * 3 + 1, dummy.matrix);
      col.setHSL(0.2 + t.hue * 0.06, 0.3, 0.2 + t.hue * 0.06); cans.setColorAt(i * 3 + 1, col);
      // lighter top cluster
      dummy.position.set(tmp.x + R(-0.5, 0.5), (5.05 + R(-0.1, 0.3)) * t.sc, tmp.z + R(-0.5, 0.5));
      dummy.scale.set(t.sc * R(0.5, 0.68), t.sc * R(0.46, 0.62), t.sc * R(0.5, 0.68));
      dummy.updateMatrix(); cans.setMatrixAt(i * 3 + 2, dummy.matrix);
      col.setHSL(0.2 + t.hue * 0.06, 0.32, 0.24 + t.hue * 0.07); cans.setColorAt(i * 3 + 2, col);
    });
    trunks.castShadow = true; trunks.receiveShadow = true; cans.castShadow = true; cans.receiveShadow = true;
    trunks.instanceMatrix.needsUpdate = true; cans.instanceMatrix.needsUpdate = true;
    if (cans.instanceColor) cans.instanceColor.needsUpdate = true;
    scene.add(trunks); scene.add(cans);
  }

  // --- street lamp poles + green direction signs
  {
    let side = 1;
    if (!MAP.divided) for (let s = 30; s < L - 20; s += 36) {
      roadAt(s, side * (ROAD_HALF + 0.85), tmp);
      const yaw = tmp.a;
      concreteBatch.box(tmp.x, 4.3, tmp.z, 0.24, 8.6, 0.24, yaw, null);
      const dirX = -side; // toward the road
      const arm = localPt(tmp.x, tmp.z, yaw, dirX * 1.9, 8.45, 0);
      concreteBatch.box(arm[0], arm[1], arm[2], 3.8, 0.16, 0.2, yaw, null);
      const head = localPt(tmp.x, tmp.z, yaw, dirX * 3.6, 8.32, 0);
      concreteBatch.box(head[0], head[1], head[2], 1.0, 0.14, 0.36, yaw, null);
      lampBatch.box(head[0], head[1] - 0.1, head[2], 0.7, 0.06, 0.26, yaw, null);
      addShaft(head[0], head[1] - 0.12, head[2], 0, -1, 0, head[1] - 0.2, 0.37, [1.0, 0.58, 0.27], 0.052, 0.85);
      addFogLight(head[0], head[1] - 0.12, head[2], [1.0, 0.58, 0.27], 2.0, 0.55);
      // sodium pool on the carriageway + a long wet-look streak along the road
      lightPools.push({ s, d: side * (ROAD_HALF - 2.75), w: 10, l: 16, color: [0.5, 0.3, 0.13] });
      lightPools.push({ s, d: side * (ROAD_HALF - 2.75), w: 2.0, l: 22, color: [0.26, 0.16, 0.07] });
      side = -side;
    }
  }

  // --- utility poles along the left pavement + sagging overhead cables
  {
    const poleS = [], poleAt = (s) => !MAP.divided || (!within(MAP.under, s, 5) && keepL(Math.round(s)) && !within(MAP.turns, s, 12));
    for (let s = 46; s < L - 30; s += 44) { let t = s; while (!poleAt(t) && t < s + 40) t += 2; if (poleAt(t)) poleS.push(t); }
    poleS.forEach((s, pi) => {
      roadAt(s, ROAD_HALF + 3.85, tmp);
      const yaw = tmp.a;
      concreteBatch.box(tmp.x, 5.6, tmp.z, 0.27, 11.2, 0.27, yaw, null);
      concreteBatch.box(tmp.x, 9.9, tmp.z, 2.5, 0.15, 0.15, yaw, null);
      concreteBatch.box(tmp.x, 9.22, tmp.z, 2.0, 0.13, 0.13, yaw, null);
      if (pi % 2 === 0) { const p = localPt(tmp.x, tmp.z, yaw, 0.42, 8.35, 0); concreteBatch.box(p[0], p[1], p[2], 0.5, 0.8, 0.62, yaw, null); }
    });
    const wirePos = [];
    const _pb = {};
    const cableDefs = [{ o: -1.05, y: 9.88, sag: 0.5 }, { o: -0.35, y: 9.88, sag: 0.55 }, { o: 0.35, y: 9.88, sag: 0.52 }, { o: 1.05, y: 9.88, sag: 0.58 }, { o: 0.5, y: 9.2, sag: 1.05 }, { o: -0.2, y: 9.2, sag: 1.15 }];
    for (let i = 0; i < poleS.length - 1; i++) {
      if (poleS[i + 1] - poleS[i] > 90 || within(MAP.turns, poleS[i], 45)) continue;
      roadAt(poleS[i], ROAD_HALF + 3.85, tmp);
      const a = { x: tmp.x, z: tmp.z, yaw: tmp.a };
      roadAt(poleS[i + 1], ROAD_HALF + 3.85, _pb);
      const b = { x: _pb.x, z: _pb.z, yaw: _pb.a };
      for (const cd of cableDefs) {
        const A = localPt(a.x, a.z, a.yaw, cd.o, cd.y, 0), B = localPt(b.x, b.z, b.yaw, cd.o, cd.y, 0);
        for (let k = 0; k < 8; k++) {
          const t0 = k / 8, t1 = (k + 1) / 8;
          wirePos.push(A[0] + (B[0] - A[0]) * t0, A[1] + (B[1] - A[1]) * t0 - cd.sag * Math.sin(Math.PI * t0), A[2] + (B[2] - A[2]) * t0);
          wirePos.push(A[0] + (B[0] - A[0]) * t1, A[1] + (B[1] - A[1]) * t1 - cd.sag * Math.sin(Math.PI * t1), A[2] + (B[2] - A[2]) * t1);
        }
      }
    }
    const wg = new THREE.BufferGeometry();
    wg.setAttribute('position', new THREE.Float32BufferAttribute(wirePos, 3));
    scene.add(new THREE.LineSegments(wg, new THREE.LineBasicMaterial({ color: 0x1b1c20, transparent: true, opacity: 0.8 })));
  }

  // --- bazaar stretches: zig-zag strings of coloured bulbs across the street (clear of billboards, road signs and flyovers; they pass above the gantries)
  {
    const bulbs = new Batch(), wire = [], b = {}, N = 26, D = SIDEWALK + 0.6;
    const COL = [0xffc46a, 0xff5a8a, 0x5ad8ff, 0xffc46a, 0x9dff7a];
    for (const s0 of MAP.bulbs) for (let k = 0; k < 5; k++) {
      const flip = k % 2 ? -1 : 1;
      roadAt(s0 + k * 9, edgeD(-flip, D), tmp); roadAt(s0 + (k + 1) * 9, edgeD(flip, D), b);
      let prev = null;
      for (let i = 0; i <= N; i++) {
        const t = i / N, q = [lerp(tmp.x, b.x, t), 9.3 - 1.5 * Math.sin(Math.PI * t), lerp(tmp.z, b.z, t)];
        if (prev) wire.push(...prev, ...q);
        prev = q;
        bulbs.tint(COL[(i + k) % COL.length], 2.8).box(q[0], q[1] - 0.12, q[2], 0.16, 0.21, 0.16, 0.6, null);
      }
      if (k % 2 === 0) addFogLight((tmp.x + b.x) / 2, 8.6, (tmp.z + b.z) / 2, [1.0, 0.78, 0.52], 0.6, 2.2); // warm string-light haze across the bazaar
    }
    scene.add(bulbs.build(new THREE.MeshBasicMaterial({ vertexColors: true, toneMapped: false }), 'bulbs'));
    const wg = new THREE.BufferGeometry(); wg.setAttribute('position', new THREE.Float32BufferAttribute(wire, 3));
    scene.add(new THREE.LineSegments(wg, new THREE.LineBasicMaterial({ color: 0x1b1c20 })));
  }

  // --- traffic lights (mast arm reaching over the race lanes) at a few junctions
  {
    const tlTexR = makeTrafficLightTex(true), tlTexG = makeTrafficLightTex(false);
    const headMat = new THREE.MeshLambertMaterial({ color: 0x1d2024 });
    const heads = [], facesR = [], facesG = [];
    MAP.lights.forEach((s, idx) => {
      roadAt(s, 0, tmp); const yaw = tmp.a;
      const poleD = MAP.divided ? -MED / 2 : -(ROAD_HALF + 1.15);
      const pp = localPt(tmp.x, tmp.z, yaw, poleD, 0, 0);
      concreteBatch.box(pp[0], 3.6, pp[2], 0.3, 7.2, 0.3, yaw, null);
      const arm = localPt(tmp.x, tmp.z, yaw, poleD + 3.4, 6.95, 0);
      concreteBatch.box(arm[0], arm[1], arm[2], 6.8, 0.2, 0.22, yaw, null);
      const hd = localPt(tmp.x, tmp.z, yaw, poleD + 5.6, 6.15, 0);
      heads.push({ x: hd[0], y: hd[1], z: hd[2], yaw });
      const fp = localPt(tmp.x, tmp.z, yaw, poleD + 5.6, 6.15, -0.185);
      (idx % 2 === 0 ? facesR : facesG).push({ x: fp[0], y: fp[1], z: fp[2], yaw: yaw + Math.PI });
    });
    const faceGeo = new THREE.PlaneGeometry(0.42, 1.2);
    instanceField(scene, 'trafficLightHeads', new THREE.BoxGeometry(0.46, 1.3, 0.34), headMat, heads, { tile: 1e5, cast: true });
    // HDR multiplier: the lit lens (and only the lit lens; the housing is near-black) feeds the bloom
    const tlK = new THREE.Color(2.3, 2.3, 2.3);
    instanceField(scene, 'trafficLightRed', faceGeo, new THREE.MeshBasicMaterial({ map: tlTexR, toneMapped: false, color: tlK }), facesR, { tile: 1e5 });
    instanceField(scene, 'trafficLightGreen', faceGeo, new THREE.MeshBasicMaterial({ map: tlTexG, toneMapped: false, color: tlK }), facesG, { tile: 1e5 });
  }

  // --- bus shelters ("HALTE") on the left pavement
  {
    const shelterGlass = new THREE.MeshLambertMaterial({ color: 0x9fc4d6, transparent: true, opacity: 0.3, side: THREE.DoubleSide, depthWrite: false });
    const halteTex = canvasTex(512, 112, (g, W, H) => {
      g.fillStyle = '#123d7a'; g.fillRect(0, 0, W, H);
      g.fillStyle = '#ffd83a'; g.fillRect(0, H - 12, W, 12); g.fillRect(0, 0, W, 7);
      font(g, 56, '900', '"Arial Narrow",Arial,sans-serif'); drawTextFit(g, 'BUS STOP · LAHORE', W / 2, 48, W - 60, '#ffffff');
      font(g, 19, '700', '"Arial Narrow",Arial,sans-serif'); g.fillStyle = '#cfe0ff'; g.textAlign = 'center'; g.fillText('LAHORE METRO · CITY LINE', W / 2, 88);
    });
    const signMat = new THREE.MeshBasicMaterial({ map: halteTex, toneMapped: false, color: new THREE.Color(1.65, 1.65, 1.65) });
    const glassItems = [], signItems = [];
    for (const s of MAP.halts) {
      roadAt(s, 0, tmp); const yaw = tmp.a;
      // lateral offsets (local X from the road centreline): pavement spans ROAD_HALF .. ROAD_HALF+SIDEWALK
      const SB = ROAD_HALF + 0.9; // 11.9 → posts at 11.95 & 13.75, roof 11.5..14.2, glass back at 13.8
      for (const lz of [-2.9, 2.9]) for (const lx of [SB + 0.05, SB + 1.85]) addLBox(concreteBatch, tmp.x, tmp.z, yaw, lx, 1.6, lz, 0.16, 3.2, 0.16);
      addLBox(concreteBatch, tmp.x, tmp.z, yaw, SB + 0.95, 3.24, 0, 2.7, 0.14, 6.7);
      addLBox(concreteBatch, tmp.x, tmp.z, yaw, SB + 0.95, 3.64, -3.28, 2.5, 0.82, 0.1);
      addLBox(concreteBatch, tmp.x, tmp.z, yaw, SB + 1.5, 0.6, 0.2, 0.55, 0.1, 3.6);
      addLBox(concreteBatch, tmp.x, tmp.z, yaw, SB + 1.8, 0.3, -1.2, 0.1, 0.6, 0.14);
      addLBox(concreteBatch, tmp.x, tmp.z, yaw, SB + 1.8, 0.3, 1.6, 0.1, 0.6, 0.14);
      const gp = localPt(tmp.x, tmp.z, yaw, SB + 1.9, 1.64, 0);
      glassItems.push({ x: gp[0], y: gp[1], z: gp[2], yaw: yaw - Math.PI / 2 });
      const sp = localPt(tmp.x, tmp.z, yaw, SB + 0.95, 3.64, -3.345);
      signItems.push({ x: sp[0], y: sp[1], z: sp[2], yaw: yaw + Math.PI });
      // warm strip light under the shelter roof so the stop reads at night
      addLBox(lampBatch, tmp.x, tmp.z, yaw, SB + 0.95, 3.15, 0, 0.25, 0.05, 4.6);
      { const bl = localPt(tmp.x, tmp.z, yaw, SB + 0.95, 3.05, 0);
        addShaft(bl[0], bl[1], bl[2], 0, -1, 0, 2.9, 0.32, [1.0, 0.9, 0.74], 0.03, 0.9);
        addFogLight(bl[0], bl[1], bl[2], [1.0, 0.9, 0.74], 1.3, 0.7); }
      lightPools.push({ s, d: ROAD_HALF + 2.85, w: 5.5, l: 8.5, color: [0.4, 0.34, 0.26] });
    }
    instanceField(scene, 'haltGlass', new THREE.PlaneGeometry(5.7, 2.7), shelterGlass, glassItems, { tile: 1e5 });
    instanceField(scene, 'haltSigns', new THREE.PlaneGeometry(2.42, 0.76), signMat, signItems, { tile: 1e5 });
  }

  // --- zebra crossings (painted, slightly worn) at regular intervals
  {
    const zpos = [], zidx = [];
    for (const s0 of MAP.zebra) {
      for (let d = -RIGHT + 0.8; d < ROAD_HALF - 0.8; d += 0.96) {
        if (MAP.divided && d < 0.3 && d > -MED - 0.8) continue;
        const dA = d, dB = d + 0.5;
        roadAt(s0 - 1.9, dA, tmp); const p0 = [tmp.x, tmp.z];
        roadAt(s0 - 1.9, dB, tmp); const p1 = [tmp.x, tmp.z];
        roadAt(s0 + 1.9, dB, tmp); const p2 = [tmp.x, tmp.z];
        roadAt(s0 + 1.9, dA, tmp); const p3 = [tmp.x, tmp.z];
        const base = zpos.length / 3;
        for (const q of [p0, p1, p2, p3]) zpos.push(q[0], 0.022, q[1]);
        zidx.push(base, base + 1, base + 2, base, base + 2, base + 3);
      }
    }
    const zg = new THREE.BufferGeometry();
    zg.setAttribute('position', new THREE.Float32BufferAttribute(zpos, 3));
    zg.setIndex(zidx); zg.computeVertexNormals();
    const zm = new THREE.Mesh(zg, new THREE.MeshLambertMaterial({ color: 0xe2e2da, transparent: true, opacity: 0.78, side: THREE.DoubleSide, polygonOffset: true, polygonOffsetFactor: -1, polygonOffsetUnits: -1, depthWrite: false }));
    zm.receiveShadow = true;
    scene.add(zm);
  }

  // --- green direction signs
  const turnSigns = (MAP.turns || []).filter((t) => t[0] > 200 && t[0] - 95 > (MAP.turns[MAP.turns.indexOf(t) - 1] || [0, 0])[1]).map((t) => ({ s: t[0] - 95, l1: { U: 'U-TURN', O: 'ROUNDABOUT' }[t[2]] || t[3], l2: { U: 'JOHAR TOWN', O: t[3] }[t[2]] || 'TURN LEFT', turn: t[2] }));
  const signGeo = new THREE.PlaneGeometry(5.6, 2.8), signBacks = [];
  for (const sd of [...MAP.signs, ...turnSigns]) {
    roadAt(sd.s, 0, tmp); const yaw = tmp.a;
    const sideX = MAP.divided ? -MED / 2 : -(ROAD_HALF + 1.2);
    const post = localPt(tmp.x, tmp.z, yaw, sideX, 0, 0);
    concreteBatch.box(post[0], 4.8, post[2], 0.34, 9.6, 0.34, yaw, null);
    const arm = localPt(tmp.x, tmp.z, yaw, sideX + 3.0, 9.1, 0);
    concreteBatch.box(arm[0], arm[1], arm[2], 6.0, 0.22, 0.22, yaw, null);
    const panel = new THREE.Mesh(signGeo, new THREE.MeshBasicMaterial({ map: makeRoadSignTex(sd.l1, sd.l2, sd.turn || (MAP.divided && 'S')), toneMapped: false, color: new THREE.Color(1.75, 1.75, 1.75) }));
    const pc = localPt(tmp.x, tmp.z, yaw, sideX + 3.6, 7.3, -0.2);
    panel.position.set(pc[0], pc[1], pc[2]); panel.rotation.y = yaw + Math.PI;
    scene.add(panel);
    signBacks.push({ x: pc[0] + Math.sin(yaw) * 0.06, y: pc[1], z: pc[2] + Math.cos(yaw) * 0.06, yaw });
  }
  instanceField(scene, 'roadSignBacks', signGeo, new THREE.MeshLambertMaterial({ color: 0x2c3a34 }), signBacks, { tile: 1e5 });

  // --- checkpoint gantries

  const gantryBacks = [], gantryBackGeo = new THREE.PlaneGeometry(2 * ROAD_HALF - 1.6, 1.2);
  function addGantry(s, main, sub, accent, finish) {
    roadAt(s, 0, tmp); const yaw = tmp.a;
    for (const lx of [-(RIGHT + 1.0), ROAD_HALF + 1.0]) {
      const pp = localPt(tmp.x, tmp.z, yaw, lx, 0, 0);
      concreteBatch.box(pp[0], 3.75, pp[2], 0.6, 7.5, 0.6, yaw, null);
      concreteBatch.box(pp[0], 0.3, pp[2], 1.0, 0.6, 1.0, yaw, null);
    }
    addLBox(concreteBatch, tmp.x, tmp.z, yaw, -MED / 2, 7.5, 0, ROAD_HALF + RIGHT + 2.6, 0.28, 0.34);
    const tex = makeBannerTex(main, sub, accent, finish);
    const ban = new THREE.Mesh(new THREE.PlaneGeometry(2 * ROAD_HALF - 1.6, 1.2), new THREE.MeshBasicMaterial({ map: tex, toneMapped: false, color: new THREE.Color(1.75, 1.75, 1.75) }));
    const bp = localPt(tmp.x, tmp.z, yaw, -MED / 2, 6.72, -0.22);
    ban.position.set(bp[0], bp[1], bp[2]); ban.rotation.y = yaw + Math.PI;
    scene.add(ban);
    const bb = localPt(tmp.x, tmp.z, yaw, -MED / 2, 6.72, -0.14);
    gantryBacks.push({ x: bb[0], y: bb[1], z: bb[2], yaw });
  }
  checkpoints.forEach((cs, i) => {
    if (i === NCP - 1) addGantry(finishS, 'FINISH', 'LAHORE RUSH · ONE NIGHT IN LAHORE', '#ffd83a', true);
    else addGantry(cs, `CHECKPOINT ${i + 1} / ${NCP}`, `${placeAt(cs) ? placeAt(cs)[1] : 'LAHORE RUSH'} · KEEP LEFT · WATCH THE TRAFFIC`, '#ffd83a', false);
  });
  // housing-society entrance: a gantry between two heavy stone pillars
  if (MAP.gate) {
    addGantry(MAP.gate.s, MAP.gate.main, MAP.gate.sub, '#8affc8', false);
    roadAt(MAP.gate.s, 0, tmp);
    for (const lx of [-(RIGHT + 2.4), ROAD_HALF + 2.4]) { addLBox(concreteBatch, tmp.x, tmp.z, tmp.a, lx, 4.6, 0, 2.2, 9.2, 2.2); addLBox(concreteBatch, tmp.x, tmp.z, tmp.a, lx, 9.4, 0, 2.8, 0.4, 2.8); addLBox(lampBatch, tmp.x, tmp.z, tmp.a, lx, 9.8, 0, 0.7, 0.5, 0.7); }
  }
  instanceField(scene, 'gantryBacks', gantryBackGeo, new THREE.MeshLambertMaterial({ color: 0x141a24 }), gantryBacks, { tile: 1e5 });

  // --- checkered finish line painted across the road right under the FINISH gantry
  {
    roadAt(finishS, MAP.divided ? ROAD_HALF / 2 : 0, tmp);
    const lineMat = new THREE.MeshLambertMaterial({ map: makeCheckerTex(), polygonOffset: true, polygonOffsetFactor: -2, polygonOffsetUnits: -2 });
    const line = new THREE.Mesh(new THREE.PlaneGeometry(MAP.divided ? ROAD_HALF : 2 * ROAD_HALF, 3.0), lineMat);
    line.rotation.order = 'YXZ';
    line.rotation.set(-Math.PI / 2, tmp.a, 0);
    line.position.set(tmp.x, 0.03, tmp.z);
    line.renderOrder = 0; line.receiveShadow = true;
    scene.add(line);
  }

  if (MAP.divided) buildJunctions();

  // --- fruit carts at the kerb in front of shops (instanced; model: tools/build_cart.py)
  const carts = [];
  {
    const rng3 = mulberry32(90125), low = [], cp = concreteBatch.p, crossings = [...MAP.zebra, ...MAP.halts].map((s) => [s, s]);
    for (let i = 0; i < cp.length; i += 3) if (cp[i + 1] < 2.5) low.push([cp[i], cp[i + 2]]); // feet of poles, shelters, gantries, piers
    for (const q of shops) {
      const roll = rng3(), tint = rng3(), out = 1.9, dz = -(Math.sign(q.door) || 1) * q.w * 0.28, s = q.s + dz; // the half of the shopfront without the door; `out`: a car nose-on at the kerb reaches 1.23 m over it
      if (roll > 0.4 || Math.abs(dz - q.door) < 2.6 || !plain(s) || within(crossings, s, 5)) continue;
      if (trees.some((t) => t.side === q.side && Math.abs(t.s - s) < 3.6) || carts.some((c) => c.side === q.side && Math.abs(c.s - s) < 30)) continue;
      const p = roadAt(s, edgeD(q.side, out), {});
      if (low.some((v) => Math.hypot(v[0] - p.x, v[1] - p.z) < 1.9) || nearRoad(p.x, p.z, 0.6 - SIDEWALK)) continue;
      carts.push({ s, side: q.side, x: p.x, y: p.y + CURB_H, z: p.z, yaw: p.a - q.side * Math.PI / 2, tint });
      lightPools.push({ s, d: edgeD(q.side, out - 0.3), y: 0.23, w: 3.6, l: 4.6, color: [0.42, 0.27, 0.12] });
    }
    // one body mesh with the bulb's light baked into its vertex colours, one cloth mesh tinted per cart, one glowing bulb mesh
    const geos = glbGeos(CART_GLB), COL = { wood: 0x7a4a2a, plank: 0xb07a48, iron: 0x2c2d33, orange: 0xf56a08, banana: 0xffd02e, stem: 0x4a5a22, trim: 0xf2e6c4, cloth: 0xffffff };
    const merge = (names) => {
      const b = new Batch(), c = new THREE.Color();
      for (const k of names) {
        const P = geos[k].attributes.position.array, N = geos[k].attributes.normal.array; c.set(COL[k]);
        for (let i = 0; i < P.length; i += 3) {
          const x = -P[i], y = 1.76 - P[i + 1], z = -P[i + 2], d = Math.hypot(x, y, z), f = (x * N[i] + y * N[i + 1] + z * N[i + 2]) / d;
          const lit = 1.05 * (k === 'cloth' ? Math.abs(f) : Math.max(f, 0.12)) / (0.35 + d * d);
          b.p.push(P[i], P[i + 1], P[i + 2]); b.n.push(N[i], N[i + 1], N[i + 2]); b.uv.push(0, 0); b.idx.push(b.idx.length);
          b.c.push(c.r * (0.55 + lit), c.g * (0.55 + lit * 0.82), c.b * (0.55 + lit * 0.55));
        }
      }
      return b.build().geometry;
    };
    const selfLit = () => { // one each: r147 ignores instance colours if a mesh without them used the material first
      const m = new THREE.MeshLambertMaterial({ vertexColors: true, side: THREE.DoubleSide });
      m.onBeforeCompile = (sh) => { sh.fragmentShader = sh.fragmentShader.replace('#include <emissivemap_fragment>', 'totalEmissiveRadiance += diffuseColor.rgb * 0.45;'); };
      return m;
    };
    const bulbMat = new THREE.MeshBasicMaterial({ color: new THREE.Color(4.2, 3.1, 1.7), toneMapped: false });
    const CLOTH = [0xc8322a, 0x1f8a5a, 0x2a62b8, 0xe0a020, 0x8a3a9a, 0xe06a1c].map((c) => new THREE.Color(c)), dm = new THREE.Object3D();
    for (const [name, geo, m] of [['cartBody', merge(['wood', 'plank', 'iron', 'orange', 'banana', 'stem', 'trim']), selfLit()], ['cartCloth', merge(['cloth']), selfLit()], ['cartBulb', geos.bulb, bulbMat]]) {
      const im = new THREE.InstancedMesh(geo, m, carts.length);
      carts.forEach((c, i) => {
        dm.position.set(c.x, c.y, c.z); dm.rotation.set(0, c.yaw + (c.tint - 0.5) * 0.14, 0); dm.updateMatrix(); im.setMatrixAt(i, dm.matrix);
        if (name === 'cartCloth') im.setColorAt(i, CLOTH[Math.floor(c.tint * CLOTH.length)]);
      });
      im.name = name; im.frustumCulled = false; im.castShadow = im.receiveShadow = m !== bulbMat;
      scene.add(im);
    }
  }

  // --- procedural street props (instanced): chai tables & chairs, crates, parked bicycles, potted plants
  const propBlockers = []; // also tells strolling pedestrians where to step round; returned on world
  {
    const prefabs = makeStreetPropPrefabs();
    const rngP = mulberry32(0x51eef7); // own stream: adding props never reshuffles the city
    const RP = (a = 0, b = 1) => a + rngP() * (b - a);
    // low feet of concreteBatch (poles, shelters, billboard posts, gantry legs), bucketed on an 8 m grid
    const CELL = 8, low = new Map(), cp = concreteBatch.p, _c = {};
    for (let i = 0; i < cp.length; i += 3) if (cp[i + 1] < 2.5) {
      const k = Math.floor(cp[i] / CELL) + ',' + Math.floor(cp[i + 2] / CELL);
      let l = low.get(k); if (!l) low.set(k, l = []); l.push(cp[i], cp[i + 2]);
    }
    const lowAt = (x, z, r) => {
      const ix = Math.floor(x / CELL), iz = Math.floor(z / CELL);
      for (let a = -1; a <= 1; a++) for (let b = -1; b <= 1; b++) {
        const l = low.get((ix + a) + ',' + (iz + b)); if (!l) continue;
        for (let i = 0; i < l.length; i += 2) { const dx = l[i] - x, dz = l[i + 1] - z; if (dx * dx + dz * dz < r * r) return true; }
      }
      return false;
    };
    const crossings = [...MAP.zebra, ...MAP.halts];
    const clearAt = (s, side, out, r, halfS = 0.4) => {
      if (!plain(s) || within(crossings, s, halfS + 2.2)) return false;
      if (trees.some((t) => t.side === side && Math.abs(t.s - s) < 1.1)) return false;
      if (carts.some((c) => c.side === side && Math.abs(c.s - s) < 2.8)) return false;
      const p = roadAt(s, edgeD(side, out), _c);
      return !lowAt(p.x, p.z, r);
    };
    const canPlace = (side, s, halfS) => propBlockers.every((b) => b.side !== side || Math.abs(b.s - s) > b.halfS + halfS + 0.1);
    const items = { chair: [], table: [], crate: [], pot: [], leaves: [], bike: [] };
    const CHAIR_COLS = [0xd8d2c2, 0xd8d2c2, 0xb8362c, 0x2e5e9c, 0x2f7a4f, 0xc59a2c, 0x8b3f7a];
    const CRATE_COLS = [0xb8372d, 0x2d5f9f, 0x2f7f4d, 0xcf9a2a, 0xd7d4cb, 0xb8372d, 0x2d5f9f];
    const BIKE_COLS = [0xd0402f, 0x3b73b8, 0x3b9a62, 0x454b55, 0x9a3a52, 0x3a9292, 0xb39652];
    const PLANT_COLS = [0x6fbf73, 0x5cae6e, 0x8bcf7c, 0x4fa27a].map((h) => new THREE.Color(h));

    const addTableSet = (q, s) => {
      const out = 3.5, halfS = 1.3, rOut = 1.05;
      if (!canPlace(q.side, s, halfS) || !clearAt(s, q.side, out, 1.32, halfS)) return false;
      const p = roadAt(s, edgeD(q.side, out), {});
      items.table.push({ x: p.x, y: p.y + CURB_H, z: p.z, yaw: p.a + RP(0, TAU), s: RP(0.94, 1.06) });
      const chairs = 2 + (rngP() < 0.55 ? 1 : 0) + (rngP() < 0.18 ? 1 : 0), a0 = rngP() * TAU;
      for (let i = 0; i < chairs; i++) {
        const ang = a0 + i * TAU / chairs + RP(-0.2, 0.2), r = RP(0.74, 0.86), lx = Math.cos(ang) * r, lz = Math.sin(ang) * r, c = localPt(p.x, p.z, p.a, lx, 0, lz);
        items.chair.push({ x: c[0], y: p.y + CURB_H, z: c[2], yaw: p.a + Math.atan2(-lx, -lz) + RP(-0.16, 0.16), roll: RP(-0.025, 0.025), s: RP(0.93, 1.05), tint: CHAIR_COLS[Math.floor(rngP() * CHAIR_COLS.length)] });
      }
      lightPools.push({ x: p.x, z: p.z, y: p.y + CURB_H + 0.025, a: p.a, w: 3.6, l: 4.4, color: [0.3, 0.19, 0.085] });
      propBlockers.push({ side: q.side, s, out, halfS, rOut });
      return true;
    };
    const addCrates = (q, s) => {
      let made = 0;
      const stacks = rngP() < 0.32 ? 2 : 1;
      for (let k = 0; k < stacks; k++) {
        const ss = s + (k - (stacks - 1) / 2) * RP(0.66, 0.76) + RP(-0.04, 0.04);
        if (!canPlace(q.side, ss, 0.3) || !clearAt(ss, q.side, 4.25, 0.48, 0.3)) continue;
        const p = roadAt(ss, edgeD(q.side, 4.25), {});
        const levels = 1 + (rngP() < 0.55 ? 1 : 0) + (rngP() < 0.22 ? 1 : 0), col = CRATE_COLS[Math.floor(rngP() * CRATE_COLS.length)], yaw0 = p.a + RP(-0.2, 0.2);
        for (let l = 0; l < levels; l++) {
          const o = localPt(p.x, p.z, p.a, RP(-0.012, 0.012), 0, RP(-0.02, 0.02));
          items.crate.push({ x: o[0], y: p.y + CURB_H + l * 0.32, z: o[2], yaw: yaw0 + (l ? RP(-0.16, 0.16) : 0), s: RP(0.95, 1.03), tint: l === 0 || rngP() < 0.7 ? col : CRATE_COLS[Math.floor(rngP() * CRATE_COLS.length)] });
        }
        propBlockers.push({ side: q.side, s: ss, out: 4.25, halfS: 0.3, rOut: 0.28 });
        made++;
      }
      return made > 0;
    };
    const addBikes = (q, s) => {
      let made = 0;
      const n = rngP() < 0.35 ? 2 : 1, gap = RP(1.85, 2.05);
      for (let i = 0; i < n; i++) {
        const ss = s + (i - (n - 1) / 2) * gap + RP(-0.06, 0.06);
        if (!canPlace(q.side, ss, 0.92) || !clearAt(ss, q.side, 4.18, 0.9, 0.92)) continue;
        const p = roadAt(ss, edgeD(q.side, 4.18), {}), dir = rngP() < 0.5 ? 1 : -1;
        items.bike.push({
          x: p.x, y: p.y + CURB_H, z: p.z,
          yaw: p.a + (dir < 0 ? Math.PI : 0) + RP(-0.07, 0.07),
          roll: -q.side * dir * RP(0.1, 0.16), // lean towards the shop wall
          s: RP(0.93, 1.02), tint: BIKE_COLS[Math.floor(rngP() * BIKE_COLS.length)],
        });
        propBlockers.push({ side: q.side, s: ss, out: 4.18, halfS: 0.92, rOut: 0.36 });
        made++;
      }
      return made > 0;
    };
    const addPlants = (q) => {
      const n = rngP() < 0.42 ? 2 : 1, doorS = q.s + q.door;
      for (let i = 0; i < n; i++) {
        const pick = n === 1 ? (rngP() < 0.5 ? -1 : 1) : (i === 0 ? -1 : 1);
        const s = q.s + pick * RP(0.33, 0.45) * q.w;
        if (Math.abs(s - doorS) < 1.1 || !canPlace(q.side, s, 0.36) || !clearAt(s, q.side, 4.25, 0.62, 0.36)) continue;
        const p = roadAt(s, edgeD(q.side, 4.25), {}), sc = RP(0.84, 1.12);
        items.pot.push({ x: p.x, y: p.y + CURB_H, z: p.z, yaw: p.a + RP(0, TAU), s: sc });
        items.leaves.push({ x: p.x, y: p.y + CURB_H, z: p.z, yaw: p.a + RP(0, TAU), s: sc * RP(0.9, 1.06), tint: PLANT_COLS[Math.floor(rngP() * PLANT_COLS.length)] });
        propBlockers.push({ side: q.side, s, out: 4.25, halfS: 0.36, rOut: 0.34 });
      }
    };

    for (const q of shops) {
      const sMain = q.s - (Math.sign(q.door) || 1) * q.w * RP(0.18, 0.27), pick = rngP();
      if (pick < 0.15) addTableSet(q, sMain);
      else if (pick < 0.32) addCrates(q, sMain);
      else if (pick < 0.45) addBikes(q, sMain);
      if (rngP() < 0.44) addPlants(q);
    }

    // materials of their own: all these fields are instanced, and the tinted ones use instanceColor
    const propMat = new THREE.MeshLambertMaterial({ vertexColors: true }), tintMat = new THREE.MeshLambertMaterial({ vertexColors: true });
    for (const [name, geo, mat, list, colors] of [
      ['street_tables', prefabs.table, propMat, items.table, false],
      ['street_chairs', prefabs.chair, tintMat, items.chair, true],
      ['street_crates', prefabs.crate, tintMat, items.crate, true],
      ['street_pots', prefabs.pot, propMat, items.pot, false],
      ['street_plants', prefabs.leaves, LEAF_MAT, items.leaves, true],
      ['street_bikes', prefabs.bike, tintMat, items.bike, true],
    ]) instanceField(scene, name, geo, mat, list, { tile: 500, colors, cast: true });
  }

  // build the batches that accumulated props (concrete: gantry posts, poles, flyovers, billboard poles)
  {
    const cm = concreteBatch.build(grimy(new THREE.MeshLambertMaterial({ color: 0x66655f })), 'concrete');
    cm.castShadow = true; cm.receiveShadow = true;
    scene.add(cm);
  }
  scene.add(lampBatch.build(new THREE.MeshBasicMaterial({ color: new THREE.Color(3.6, 2.4, 1.2), toneMapped: false }), 'lamps'));

  // --- additive glow pools on the road: sodium lamp pools, wet-look streaks, neon colour washes
  let glowPools;
  {
    const glowTex = makeGlowTex();
    const geo = new THREE.PlaneGeometry(1, 1);
    const mat = pooled(new THREE.MeshBasicMaterial({ map: glowTex, transparent: true, depthWrite: false, toneMapped: false }), 10);
    const inst = new THREE.InstancedMesh(geo, mat, lightPools.length);
    glowPools = inst;
    inst.frustumCulled = false; inst.renderOrder = 2;
    const dm = new THREE.Object3D(), cc = new THREE.Color();
    lightPools.forEach((p, i) => {
      if (p.x === undefined) roadAt(p.s, p.d, tmp); else { tmp.x = p.x; tmp.z = p.z; tmp.a = p.a; tmp.y = tmp.g = 0; }
      dm.position.set(tmp.x, tmp.y + (p.y || 0.06), tmp.z);
      dm.rotation.order = 'YXZ'; dm.rotation.set(-Math.PI / 2 - Math.atan(tmp.g), tmp.a, 0);
      dm.scale.set(p.w, p.l, 1); dm.updateMatrix();
      inst.setMatrixAt(i, dm.matrix);
      inst.setColorAt(i, cc.setRGB(p.color[0], p.color[1], p.color[2]).multiplyScalar(p.w < 3 ? 0.25 : 1)); // the narrow streaks lie on top of a wide pool and multiply with it
    });
    if (inst.instanceColor) inst.instanceColor.needsUpdate = true;
    scene.add(inst);
  }

  // where the lamps and shop signs over our carriageway hang, for the light that sweeps across the car
  const lamps = [], signs = [];
  for (const p of lightPools) {
    if (p.x !== undefined || p.d < -2 || p.w < 7) continue;
    const m = Math.max(...p.color), o = roadAt(p.s, p.d, {});
    if (p.d < ROAD_HALF && m >= 0.36) lamps.push({ s: p.s, x: o.x, y: o.y + (o.y < -1 ? 3 : 6.5), z: o.z, c: p.color.map((v) => v / m) });
    else if (p.d > ROAD_HALF && m > 0.05) signs.push({ s: p.s, x: o.x, y: 3, z: o.z, c: p.color.map((v) => v / m) });
  }
  if (MAP.divided) splitMeshes();
  // things that lie on / make up the road surface: the mirror pass hides them or the road would hide its own reflection (after splitMeshes, which swaps tiled meshes in)
  wet.skip.push(ground, glowPools);
  scene.traverse((o) => { if (o.isMesh && o.material && o.material.userData.wet) wet.skip.push(o); });
  return { L, wet, lamps, signs, fogLights, shafts, carts, propBlockers, checkpoints, finishS, sky, pavement: (s, side) => (side > 0 ? keepL : keepR)(Math.round(clamp(s, 0, L - 1))) && !within(MAP.under, s, 4) && !inRing(s, 4) };
}
