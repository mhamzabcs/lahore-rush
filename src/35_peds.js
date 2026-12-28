/* =========================================================
   PEDESTRIANS: people about 1.7 m tall in shalwar kameez, waistcoats, dupattas or shirt and trousers.
   Every body part is one InstancedMesh; elbows, knees and the kameez move with an animated walk cycle.
   Only people near the camera are written and drawn. Cartoonish arcade knock-over, no gore.
   ========================================================= */
const PED_SHIRTS = ['#8a4a42', '#4a6484', '#4f6b52', '#a3854a', '#cfc8b8', '#a06a80', '#4a7a7c', '#9a6238', '#64587e', '#a49e92', '#d8d6ce', '#3e5c50'];
const PED_PANTS = ['#27364d', '#1c1e22', '#5b5345', '#3d4a5a', '#6b6f75', '#d8d2c4'];
const PED_SKINS = ['#f1c27d', '#e0ac69', '#c68642', '#a36a3d', '#8d5524'];
const PED_HAIR = ['#17181a', '#2e2118', '#4a3524', '#d6d2c8'];
const PED_CAPS = ['#2f5540', '#d8d4c8', '#6e3029', '#8a7046', '#34495e'];
const PED_SHOES = ['#16171b', '#e4e1d8', '#6a4a2a', '#b08a5a', '#3a4a5a'];
const peds = [];
const _PPT = {};
let pedMeshes = null;

/* part geometries. Frame: facing +Z, +X = the person's left, feet at y = 0, metres. Limbs hang down from their joint.
   Vertex colours only shade (folds, hems, eyes); the instance colour gives cloth, skin or hair. */
const PED_J = { hip: 0.88, hipX: 0.088, knee: 0.42, shin: 0.40, sh: 1.40, shX: 0.185, elbow: 0.27, fore: 0.25, neck: 1.44, head: 1.585 };
const PED_GEO = (() => {
  /* tube through rings [y, half width, half depth, z offset]; `f(angle, ring)` may return [scale, shade]; angle 0 = left, 90° = front */
  const loft = (rings, n, f = () => [1, 1], open = 0) => {
    const p = [], c = [], put = (r, k) => {
      const a = open + (TAU - 2 * open) * k / n + Math.PI / 2, [y, rx, rz, oz = 0] = rings[r], [s, l] = f(((a % TAU) + TAU) % TAU, r, y);
      const cx = Math.cos(a), cz = Math.sin(a), e = 0.86; // squarer than an ellipse, like a ribcage
      p.push(Math.sign(cx) * Math.abs(cx) ** e * rx * s, y, Math.sign(cz) * Math.abs(cz) ** e * rz * s + oz); c.push(l, l, l);
    };
    if (rings[0][0] > rings[rings.length - 1][0]) rings = rings.slice().reverse(); // always upwards, so faces look outwards
    for (let r = 0; r + 1 < rings.length; r++) for (let k = 0; k < n; k++) { put(r, k); put(r + 1, k); put(r, k + 1); put(r, k + 1); put(r + 1, k); put(r + 1, k + 1); }
    return finish(p, c);
  };
  const finish = (p, c) => {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(p, 3)); g.setAttribute('color', new THREE.Float32BufferAttribute(c, 3)); creaseNormals(g); return g;
  };
  const join = (...gs) => finish(gs.flatMap((g) => Array.from(g.attributes.position.array)), gs.flatMap((g) => Array.from(g.attributes.color.array)));
  /* sphere pushed into shape; `f(x, y, z)` on the unit sphere returns [x, y, z, shade] or null to leave a hole */
  const ball = (w, h, f) => {
    const s = new THREE.SphereGeometry(1, w, h).toNonIndexed().attributes.position.array, p = [], c = [];
    for (let i = 0; i < s.length; i += 9) {
      const t = [0, 3, 6].map((o) => f(s[i + o], s[i + o + 1], s[i + o + 2]));
      if (t.every(Boolean)) for (const v of t) { p.push(v[0], v[1], v[2]); const l = v[3] === undefined ? 1 : v[3]; c.push(l, l, l); }
    }
    return finish(p, c);
  };
  const at = (x, y, z, rx, ry, rz, l = 1, w = 8, h = 6) => ball(w, h, (a, b, c) => [x + a * rx, y + b * ry, z + c * rz, l]);
  const bump = (d2, w) => Math.exp(-d2 / (w * w));
  /* skull: narrower jaw, flat face, brow, sockets, nose, lips */
  const skull = (x, y, z, grow = 0) => {
    const jaw = y < 0 ? 1 + y * 0.34 : 1, front = Math.max(0, z);
    let X = x * (0.074 + grow) * jaw, Y = y * (0.112 + grow), Z = z * (0.094 + grow) * (y < 0 ? 1 + y * 0.12 : 1) - 0.004;
    if (grow) return [X, Y, Z];
    Z -= front ** 6 * 0.008;
    const eye = bump((Math.abs(X) - 0.031) ** 2 + (Y - 0.012) ** 2, 0.017), nose = bump((X / 0.011) ** 2 + ((Y + 0.016) / 0.026) ** 2, 1), lips = bump((X / 0.024) ** 2 + ((Y + 0.058) / 0.010) ** 2, 1);
    if (z > 0.2) Z += -0.009 * eye + 0.022 * nose + 0.005 * lips + 0.006 * bump((Y - 0.036) ** 2 + (X * 0.3) ** 2, 0.012) + 0.006 * bump(X * X + (Y + 0.095) ** 2, 0.02);
    return [X, Y, Z, z > 0.2 ? 1 - 0.28 * eye - 0.32 * lips : 1 - 0.12 * Math.max(0, -y)];
  };
  const eyes = [1, -1].flatMap((s) => [at(s * 0.031, 0.012, 0.074, 0.0125, 0.0065, 0.008, 1.5), at(s * 0.030, 0.012, 0.080, 0.006, 0.0062, 0.004, 0.04, 6, 4), at(s * 0.032, 0.033, 0.079, 0.019, 0.0042, 0.007, 0.07), at(s * 0.075, -0.004, -0.004, 0.009, 0.028, 0.017, 0.85)]);
  const neck = loft([[-0.19, 0.058, 0.056, -0.018], [-0.14, 0.05, 0.05, -0.014], [-0.06, 0.05, 0.052, -0.01]], 10, () => [1, 0.72]);
  const head = join(ball(22, 18, skull), neck, ...eyes);
  /* hair: a thicker shell with the face left open */
  const hair = ball(20, 14, (x, y, z) => (y < 0.42 - 0.9 * Math.max(0, 0.45 - z) || (z > 0.3 && y < 0.5) ? null : (([X, Y, Z]) => [X, Y + 0.004, Z - 0.004, 0.8 + 0.4 * Math.abs(Math.sin(x * 23 + z * 9))])(skull(x, y, z, 0.011 + 0.003 * Math.sin(x * 19 + z * 13)))));
  const beard = ball(20, 16, (x, y, z) => (y > -0.12 - 0.35 * Math.max(0, z) + (Math.abs(x) > 0.75 ? 0.25 : 0) || z < 0.05 ? null : (([X, Y, Z]) => [X, Y - 0.006, Z, 0.9])(skull(x, y, z, 0.007))));
  const cap = loft([[0.056, 0.084, 0.103, -0.008], [0.108, 0.081, 0.099, -0.008], [0.122, 0.062, 0.077, -0.008], [0.126, 0.001, 0.001, -0.008]], 20, (a, r) => [1, r ? 1 : 0.75]);
  /* cloth folds: soft vertical waves, darker in the valleys */
  const folds = (n, amp) => (a, r, y) => { const w = Math.sin(a * n + y * 9) * 0.6 + Math.sin(a * (n * 2 + 1) - y * 17) * 0.4; return [1 + amp * w, 0.9 + 0.16 * w]; };
  const placket = (a, r, y) => { const [s, l] = folds(5, 0.014)(a, r, y), mid = Math.abs(a - Math.PI / 2); return [s, l * (mid < 0.13 && y > 1.12 ? 0.62 : 1) * (y > 1.43 ? 1.25 : 1)]; };
  const torso = loft([[0.83, 0.184, 0.142], [0.86, 0.183, 0.140], [0.94, 0.168, 0.126], [1.02, 0.152, 0.112], [1.12, 0.158, 0.114, 0.004], [1.24, 0.176, 0.122, 0.006], [1.33, 0.188, 0.116], [1.385, 0.182, 0.098, -0.006], [1.42, 0.135, 0.078, -0.012], [1.44, 0.074, 0.066, -0.014], [1.47, 0.064, 0.062, -0.012], [1.468, 0.054, 0.052, -0.012]], 28, placket);
  /* front half of the kameez below the waist, hinged at the hip (the back is the same, turned round) */
  const flap = (() => {
    const g = loft([[0.06, 0.172, 0.124], [-0.06, 0.178, 0.130], [-0.2, 0.19, 0.138], [-0.34, 0.202, 0.146], [-0.40, 0.206, 0.148], [-0.402, 0.196, 0.138]], 32, (a, r, y) => { const [s, l] = folds(7, 0.03)(a, r, y); return [y < 0 ? s : 1, l * (y < -0.36 ? 0.8 : 1)]; });
    const p = g.attributes.position.array, c = g.attributes.color.array, P2 = [], C2 = [];
    for (let i = 0; i < p.length; i += 9) if (p[i + 2] + p[i + 5] + p[i + 8] > -0.02) { P2.push(...p.subarray(i, i + 9)); C2.push(...c.subarray(i, i + 9)); }
    return finish(P2, C2);
  })();
  const vest = loft([[0.86, 0.180, 0.136], [0.95, 0.176, 0.133], [1.1, 0.171, 0.126, 0.004], [1.24, 0.187, 0.133, 0.006], [1.33, 0.192, 0.126], [1.395, 0.168, 0.106, -0.006], [1.445, 0.082, 0.076, -0.014]], 26, (a, r, y) => [1, Math.abs(Math.abs(a - Math.PI / 2) - 0.34) < 0.12 ? 0.6 : 0.95], 0.3);
  /* dupatta: over the hair, round the neck and across the shoulders */
  const shawl = join(
    ball(22, 16, (x, y, z) => (z > 0.42 && y < 0.66 ? null : (([X, Y, Z]) => [X, Y, Z - 0.006, 0.86 + 0.2 * Math.abs(Math.sin(y * 9 + z * 6))])(skull(x, y, z, 0.021 + 0.003 * Math.sin(y * 14 + z * 9))))),
    loft([[-0.055, 0.088, 0.098, -0.014], [-0.11, 0.094, 0.098, -0.008], [-0.15, 0.135, 0.112, -0.006], [-0.2, 0.198, 0.132], [-0.27, 0.212, 0.146, 0.002], [-0.36, 0.206, 0.150, 0.006], [-0.42, 0.200, 0.148, 0.008]], 28, folds(6, 0.03)));
  const limb = (rings, n = 14, amp = 0.03) => loft(rings, n, folds(3, amp));
  const thigh = limb([[0.05, 0.05, 0.06], [0.02, 0.084, 0.092], [-0.1, 0.085, 0.09], [-0.25, 0.071, 0.075], [-0.4, 0.06, 0.064], [-0.45, 0.054, 0.058], [-0.48, 0.02, 0.02]]);
  const shin = limb([[0.045, 0.03, 0.03], [0.02, 0.058, 0.06, 0.002], [-0.1, 0.060, 0.066, -0.008], [-0.24, 0.054, 0.058, -0.006], [-0.36, 0.052, 0.058], [-0.375, 0.055, 0.062], [-0.376, 0.02, 0.02]]);
  const uarm = limb([[0.045, 0.02, 0.02], [0.025, 0.048, 0.05], [-0.04, 0.056, 0.058], [-0.16, 0.047, 0.05], [-0.28, 0.041, 0.043], [-0.31, 0.02, 0.02]], 12);
  const farm = limb([[0.03, 0.02, 0.02], [0.01, 0.041, 0.042], [-0.1, 0.040, 0.042], [-0.2, 0.034, 0.037], [-0.225, 0.037, 0.04], [-0.226, 0.02, 0.02]], 12);
  /* hand: palm, curled fingers, thumb (towards the front) */
  const hand = join(at(0, -0.05, 0.002, 0.016, 0.045, 0.034), ...[-0.024, -0.008, 0.008, 0.024].flatMap((z) => [at(0, -0.1, z, 0.0095, 0.024, 0.0085, 0.95, 6, 5), at(-0.004, -0.128, z + 0.004, 0.009, 0.018, 0.008, 0.85, 6, 5)]), at(-0.004, -0.062, 0.036, 0.01, 0.028, 0.011, 1, 6, 5));
  const shoe = join(ball(14, 10, (x, y, z) => [x * (z > 0 ? 0.044 : 0.036), Math.max(-0.028, y * (z > 0.2 ? 0.036 : 0.052)) - 0.03, z * (z > 0 ? 0.165 : 0.085), 1]),
    loft([[-0.074, 0.046, 0.128, 0.042], [-0.052, 0.046, 0.128, 0.042]], 16, () => [1, 0.35]));
  return { torso, flap, vest, head, hair, beard, cap, shawl, thigh, shin, uarm, farm, hand, shoe };
})();

/* scratch objects for the per-frame matrix build */
const _rootM = new THREE.Matrix4(), _hipM = new THREE.Matrix4(), _limbM = new THREE.Matrix4(), _tmpM = new THREE.Matrix4(), _outM = new THREE.Matrix4();
const _pedQ = new THREE.Quaternion(), _pedE = new THREE.Euler(), _pedV = new THREE.Vector3(), _pedS = new THREE.Vector3(), _pedC = new THREE.Color();
const PED_FAR = 150; // m; nobody is drawn beyond this

function createPeds() {
  const R = mulberry32(777001);
  const tmp = {};
  const addPed = (kind, s, d, o) => {
    if (MAP.divided && !(kind === 'crosser' ? [1, -1] : [Math.sign(d)]).every((sd) => world.pavement(s, sd))) return; // side street, underpass or bridge
    if (kind === 'crosser') while (world.carts.some((c) => Math.abs(c.s - s) < 1.6) || world.propBlockers.some((b) => Math.abs(b.s - s) < b.halfS + 0.7)) s += 0.5; // not through a cart or street prop
    const side = o.side || 1;
    // strollers turn round where their pavement ends: side streets, ramps, roundabouts
    if (MAP.divided && o.sMin !== undefined) {
      let lo = s, hi = s;
      while (lo > o.sMin && world.pavement(lo - 1, side)) lo--;
      while (hi < o.sMax && world.pavement(hi + 1, side)) hi++;
      o.sMin = lo; o.sMax = hi;
    }
    const id = peds.length, r2 = mulberry32(id * 7919 + 5), woman = r2() < 0.34, desi = woman || r2() < 0.62; // own sequence: R() also places people
    const hasCap = R() < 0.35;
    peds.push({
      id, kind, state: 'walk', isPed: true,
      s, d, dirS: o.dirS || 1, dDir: o.dDir || 1, side,
      homeOut: o.out, out: undefined, // strollers: lateral offset from the kerb, and their current offset while stepping round props
      sMin: o.sMin !== undefined ? o.sMin : s, sMax: o.sMax !== undefined ? o.sMax : s, s0: s, d0: d, dDir0: o.dDir || 1,
      speed: o.speed || 1.3, pauseT: o.pauseT || 0,
      px: 0, py: 0, pz: 0, yaw: 0, rotX: 0, rotZ: 0, groundY: 0,
      vx: 0, vy: 0, vz: 0, spinX: 0, spinY: 0, spinZ: 0, downT: 0, hitCool: 0,
      phase: R() * 6.28, moveAmt: 0, flail: 0, scale: 0.93 + R() * 0.14,
      woman, desi, vest: desi && !woman && r2() < 0.4, cap: hasCap && !woman, beard: !woman && r2() < 0.5, build: (woman ? 0.9 : 0.96) + r2() * 0.14,
      colors: {
        shirt: PED_SHIRTS[Math.floor(R() * PED_SHIRTS.length)],
        pants: PED_PANTS[Math.floor(R() * PED_PANTS.length)],
        skin: PED_SKINS[Math.floor(R() * PED_SKINS.length)],
        hair: PED_HAIR[Math.floor(R() * PED_HAIR.length)],
        shoe: PED_SHOES[Math.floor(R() * PED_SHOES.length)],
        cap: PED_CAPS[id % PED_CAPS.length], vest: ['#2a2622', '#3a3128', '#23303a'][id % 3], shawl: PED_SHIRTS[(id * 5 + 3) % PED_SHIRTS.length],
      },
    });
  };
  // 1) people strolling on the pavements (decor, out of reach of the car, behind the trees and fruit carts at the kerb)
  for (let s = 34; s < L - 24; s += 62 + R() * 48) {
    const side = R() < 0.5 ? 1 : -1;
    const strip = 12 + R() * 24;
    const out = 2.8 + R() * 1.25;
    addPed('walker', s + R() * 24, edgeD(side, out), { side, out, dirS: R() < 0.5 ? 1 : -1, sMin: s - strip, sMax: s + strip, speed: 1.0 + R() * 0.55 });
  }
  // 2) people who walk along the kerb lane (just inside the road edge — hittable if you hug the kerb)
  for (let s = 80 + R() * 30; s < L - 60; s += 120 + R() * 70) {
    const side = R() < 0.5 ? 1 : -1;
    const strip = 20 + R() * 26;
    const d = edgeD(side, -0.78 - R() * 0.28);
    addPed('edge', s, d, { side, dirS: R() < 0.5 ? 1 : -1, sMin: s - strip, sMax: s + strip, speed: 1.05 + R() * 0.35, pauseT: R() * 2 });
  }
  // 3) jaywalkers crossing the road (the main event)
  for (let s = 75; s < L - 110; s += 120 + R() * 55) {
    const side = R() < 0.5 ? 1 : -1;
    const d = edgeD(side, SIDEWALK - 1.0);
    addPed('crosser', s + R() * 30, d, { side, dDir: -side, speed: 1.15 + R() * 0.45, pauseT: 1 + R() * 7 });
  }

  // one instanced mesh per part; paired limbs share theirs
  pedMeshes = {};
  for (const k in PED_GEO) {
    const per = /thigh|shin|uarm|farm|hand|shoe|flap/.test(k) ? 2 : 1, cloth = /flap|vest|shawl/.test(k);
    const im = pedMeshes[k] = new THREE.InstancedMesh(PED_GEO[k], new THREE.MeshLambertMaterial({ vertexColors: true, side: cloth ? THREE.DoubleSide : THREE.FrontSide }), peds.length * per);
    im.name = 'ped_' + k; im.instanceMatrix.setUsage(THREE.DynamicDrawUsage); im.setColorAt(0, _pedC); im.instanceColor.setUsage(THREE.DynamicDrawUsage);
    im.frustumCulled = false; im.castShadow = !/hand|beard|hair/.test(k); scene.add(im);
  }
  const dust = new THREE.Color(0x4a443c); // washed-out fabric
  for (const pd of peds) {
    const c = pd.colors; if (pd.desi) c.pants = pd.id % 3 ? c.shirt : '#cfc8b8';
    for (const k in c) { c[k] = new THREE.Color(c[k]); if (k !== 'skin' && k !== 'hair') c[k].lerp(dust, 0.25); }
    c.skin.multiplyScalar(0.8);
  }
  updatePeds(0.0001);
}

function resetPeds() {
  for (const pd of peds) {
    pd.state = 'walk'; pd.hitCool = 0; pd.downT = 0;
    pd.rotX = 0; pd.rotZ = 0; pd.flail = 0; pd.moveAmt = 0;
    if (pd.kind === 'crosser') {
      pd.d = pd.d0; pd.dDir = pd.dDir0; pd.pauseT = 1 + (pd.id % 5) * 1.1;
    } else {
      pd.s = pd.s0; pd.dirS = 1; pd.pauseT = 0;
      if (pd.homeOut !== undefined) { pd.out = undefined; pd.d = edgeD(pd.side, pd.homeOut); }
    }
  }
}
function pedIsOnRoad(pd) { return pd.d < ROAD_HALF - 0.15 && pd.d > -RIGHT + 0.15 && !(pd.d < 0 && pd.d > -MED); }

function putPart(k, m, color) { const im = pedMeshes[k], n = im.count++; im.setMatrixAt(n, m); im.setColorAt(n, color); }
function updatePeds(dt) {
  if (!pedMeshes) return;
  const n = peds.length, eye = camera.position;
  for (const k in pedMeshes) pedMeshes[k].count = 0;
  for (let i = 0; i < n; i++) {
    const pd = peds[i];
    if (pd.hitCool > 0) pd.hitCool -= dt;
    let moving = 0;
    if (pd.state === 'walk') {
      if (pd.kind === 'crosser') {
        if (pd.pauseT > 0) pd.pauseT -= dt;
        else {
          pd.d += pd.dDir * pd.speed * dt; moving = 1;
          const lim = Math.abs(edgeD(pd.dDir, SIDEWALK - 0.9));
          if (pd.d * pd.dDir > lim) { pd.d = pd.dDir * lim; pd.pauseT = 0.8 + (pd.id % 4) * 0.5; pd.dDir = -pd.dDir; moving = 0; }
        }
        roadAt(pd.s, pd.d, _PPT);
        pd.px = _PPT.x; pd.pz = _PPT.z;
        pd.yaw = _PPT.a + pd.dDir * Math.PI / 2;
        pd.groundY = pedIsOnRoad(pd) ? 0 : CURB_H;
      } else {
        if (pd.pauseT > 0) { pd.pauseT -= dt; }
        else {
          pd.s += pd.dirS * pd.speed * dt; moving = 1;
          if (pd.s >= pd.sMax) { pd.s = pd.sMax; pd.dirS = -1; if (pd.kind === 'edge') { pd.pauseT = 0.8 + (pd.id % 3) * 0.5; moving = 0; } }
          else if (pd.s <= pd.sMin) { pd.s = pd.sMin; pd.dirS = 1; if (pd.kind === 'edge') { pd.pauseT = 0.8 + (pd.id % 3) * 0.5; moving = 0; } }
        }
        if (pd.homeOut !== undefined) { // strollers: step round street props on the shop side of the pavement
          let want = pd.homeOut;
          for (const b of world.propBlockers) {
            if (b.side !== pd.side || Math.abs(pd.s - b.s) > b.halfS + 0.6) continue;
            const pass = b.out - b.rOut - 0.36; // kerb side of the prop, with shoulder room
            if (want > pass) want = pass;
          }
          pd.out = pd.out === undefined ? want : damp(pd.out, want, 9, dt);
          pd.d = edgeD(pd.side, pd.out);
        }
        roadAt(pd.s, pd.d, _PPT);
        pd.px = _PPT.x; pd.pz = _PPT.z;
        pd.yaw = _PPT.a + (pd.dirS > 0 ? 0 : Math.PI);
        pd.groundY = pedIsOnRoad(pd) ? 0 : CURB_H;
      }
      pd.moveAmt = damp(pd.moveAmt, moving, 10, dt);
      pd.phase += pd.speed * dt * 4.6;
      pd.flail = damp(pd.flail, 0, 12, dt);
      pd.rotX = damp(pd.rotX, 0.06 * pd.moveAmt, 9, dt);
      pd.rotZ = damp(pd.rotZ, 0, 9, dt);
      pd.py = pd.groundY - 0.066 * Math.sin(pd.phase) ** 2 * pd.moveAmt; // hips drop as the legs spread
    } else if (pd.state === 'fly') {
      pd.vy -= 22 * dt;
      pd.px += pd.vx * dt; pd.py += pd.vy * dt; pd.pz += pd.vz * dt;
      pd.rotX += pd.spinX * dt; pd.yaw += pd.spinY * dt; pd.rotZ += pd.spinZ * dt;
      pd.flail = damp(pd.flail, 1, 10, dt);
      pd.moveAmt = damp(pd.moveAmt, 0, 10, dt);
      if (pd.py <= 0.24 && pd.vy < 0) {
        pd.py = 0.24; pd.state = 'down'; pd.downT = 1.6 + Math.random() * 0.6;
        pd.rotX = Math.random() < 0.5 ? Math.PI / 2 : -Math.PI / 2;
        pd.rotZ = rand(-0.25, 0.25);
        smokePool.spawn(pd.px, 0.25, pd.pz, rand(-1.2, 1.2), 0.7, rand(-1.2, 1.2), 0.45, 0.45, 1.4, 0.3, 0.1, 2.2);
      }
    } else if (pd.state === 'down') {
      pd.downT -= dt;
      pd.flail = damp(pd.flail, 0.18, 6, dt);
      pd.rotZ = damp(pd.rotZ, 0, 5, dt);
      if (pd.downT <= 0) {
        // dust off and trot back to their spot
        pd.state = 'walk'; pd.rotX = 0; pd.rotZ = 0; pd.hitCool = 0.6;
        if (pd.kind === 'crosser') {
          const sgn = Math.sign(pd.d || pd.side) || pd.side;
          pd.d = edgeD(sgn, SIDEWALK - 1.0); pd.dDir = -sgn; pd.pauseT = 1.2;
        } else {
          pd.s = clamp(pd.s, pd.sMin, pd.sMax);
          pd.pauseT = 0.6;
        }
      }
    }

    if (Math.abs(pd.px - eye.x) > PED_FAR || Math.abs(pd.pz - eye.z) > PED_FAR) continue;
    /* ---- write this person's parts ---- */
    const c = pd.colors, J = PED_J, mv = pd.moveAmt, fl = pd.flail, b = pd.build, loose = pd.desi ? 1.22 : 1;
    _pedQ.setFromEuler(_pedE.set(pd.rotX, pd.yaw, pd.rotZ, 'YXZ'));
    _rootM.compose(_pedV.set(pd.px, pd.py, pd.pz), _pedQ, _pedS.set(pd.scale * b, pd.scale, pd.scale * b));
    putPart('torso', _rootM, c.shirt); if (pd.vest) putPart('vest', _rootM, c.vest);
    _tmpM.makeRotationY(Math.sin(pd.phase * 0.5 + pd.id) * 0.12).scale(_pedS.set(1 / b, 1, 1 / b)).setPosition(0, J.head, 0.012); _outM.multiplyMatrices(_rootM, _tmpM);
    putPart('head', _outM, c.skin);
    if (pd.woman) putPart('shawl', _outM, c.shawl); else putPart('hair', _outM, c.hair);
    if (pd.cap) putPart('cap', _outM, c.cap); if (pd.beard) putPart('beard', _outM, c.hair);
    let fwd = 0, back = 0;
    for (const sd of [1, -1]) {
      const ph = pd.phase + (sd > 0 ? 0 : Math.PI), swing = Math.sin(ph);
      // legs: + angle = backwards. The knee folds while the leg comes forward
      const hip = lerp(-0.42 * swing * mv, sd > 0 ? 0.7 : -0.9, fl), knee = lerp(0.05 + 0.95 * Math.max(0, Math.cos(ph + 0.35)) ** 1.5 * mv, 0.8, fl);
      fwd = Math.min(fwd, hip); back = Math.max(back, hip);
      _limbM.makeRotationX(hip).setPosition(sd * J.hipX, J.hip, 0); _hipM.multiplyMatrices(_rootM, _limbM);
      putPart('thigh', _tmpM.copy(_hipM).scale(_pedS.set(loose, 1, loose)), c.pants);
      _limbM.makeRotationX(knee).setPosition(0, -J.knee, 0); _hipM.multiply(_limbM);
      putPart('shin', _tmpM.copy(_hipM).scale(_pedS.set(loose, 1, loose)), c.pants);
      _limbM.makeRotationX(-(hip + knee) * 0.75 * (1 - fl)).setPosition(0, -J.shin, 0.012); putPart('shoe', _outM.multiplyMatrices(_hipM, _limbM), c.shoe);
      // arms swing against the legs, elbows a little bent; both fly up when airborne
      _limbM.makeRotationFromEuler(_pedE.set(lerp(0.36 * swing * mv, sd > 0 ? 2.5 : -2.7, fl), 0, sd * 0.1, 'XYZ')).setPosition(sd * J.shX, J.sh - 0.035, -0.006); _hipM.multiplyMatrices(_rootM, _limbM);
      putPart('uarm', _hipM, c.shirt);
      _limbM.makeRotationX(-0.22 - 0.3 * Math.max(0, -swing) * mv).setPosition(0, -J.elbow, 0); _hipM.multiply(_limbM); putPart('farm', _hipM, c.shirt);
      _limbM.makeScale(sd, 1, 1).setPosition(0, -J.fore + 0.03, 0); putPart('hand', _outM.multiplyMatrices(_hipM, _limbM), c.skin);
    }
    if (pd.desi) { // kameez: each half is pushed out by the leg behind it
      putPart('flap', _outM.multiplyMatrices(_rootM, _limbM.makeRotationX(fwd * 0.8).setPosition(0, J.hip, 0)), c.shirt);
      putPart('flap', _outM.multiplyMatrices(_rootM, _limbM.makeRotationFromEuler(_pedE.set(back * 0.8, Math.PI, 0, 'XYZ')).setPosition(0, J.hip, 0)), c.shirt);
    }
  }
  for (const k in pedMeshes) pedMeshes[k].instanceMatrix.needsUpdate = pedMeshes[k].instanceColor.needsUpdate = true;
}

/* knock a pedestrian flying */
function knockPed(pd, vx, vz) {
  pd.state = 'fly';
  pd.vx = vx * 0.88 + rand(-2.4, 2.4);
  pd.vz = vz * 0.88 + rand(-2.4, 2.4);
  pd.vy = rand(5.4, 7.4);
  pd.spinX = rand(-9, 9); pd.spinY = rand(-5, 5); pd.spinZ = rand(-8, 8);
  pd.hitCool = 2.2;
  smokePool.spawn(pd.px, 0.55, pd.pz, 0, 0.8, 0, 0.35, 0.5, 1.5, 0.3, 0.2, 2);
}

function checkPedHitsPlayer(allowScore) {
  for (const pd of peds) {
    if (pd.state !== 'walk' || pd.hitCool > 0) continue;
    const ds = pd.s - P.s, dd = pd.d - P.d;
    if (Math.abs(ds) < P.halfLen + 0.3 && Math.abs(dd) < P.halfWid + 0.28 && P.y < 1.05) {
      knockPed(pd, P.vx, P.vz);
      audio.pedHit(0, 1, Math.abs(P.vF));
      if (allowScore) {
        P.peds++; P.score += 50;
        P.camShake = Math.max(P.camShake, 0.15);
        callout('OOPS!', 'PEDESTRIAN · +50', '');
      }
    }
  }
}
function checkPedHitsAI() {
  for (const a of aiRacers) {
    if (a.speed < 4) continue;
    for (const pd of peds) {
      if (pd.state !== 'walk' || pd.hitCool > 0) continue;
      const ds = pd.s - a.s, dd = pd.d - a.d;
      if (Math.abs(ds) < a.halfLen + 0.3 && Math.abs(dd) < a.halfWid + 0.28) {
        const ang = roadAngle(a.s);
        knockPed(pd, Math.sin(ang) * a.speed, Math.cos(ang) * a.speed);
        // a rival's victim screams too when the knock is close enough to hear, panned to where they were hit
        const hx = Math.sin(P.heading), hz = Math.cos(P.heading);
        const dx = pd.px - P.x, dz = pd.pz - P.z, dist = Math.hypot(dx, dz);
        if (dist < 44) {
          const lat = dx * hz - dz * hx; // + = on our left
          audio.pedHit(clamp(-lat / (dist + 2.5), -1, 1), Math.pow(1 - dist / 44, 1.4), a.speed);
        }
        a.speed *= 0.97;
      }
    }
  }
}

createPeds();
