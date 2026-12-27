/* =========================================================
   ROADSTER (hero model, v3): low-poly wedge supercar modelled in Blender (tools/build_car.py → assets/car.glb),
   with the game's own lathe tyres, 5-spoke rims + brake discs, HDR lamps and a warm headlight throw
   ========================================================= */
const CAR_PROFILES = {
  roadster: { len: 4.28, wid: 2.08, halfLen: 2.14, halfWid: 1.04, wheelR: 0.31 },
};

/* ---------- small geometry helpers ---------- */
function mergeGeos(items) {
  // items: [{ geo, matrix? }] → one non-indexed BufferGeometry (position, normal, uv)
  const pos = [], nor = [], uv = [];
  for (const it of items) {
    let g = it.geo.index ? it.geo.toNonIndexed() : it.geo.clone();
    if (it.matrix) g.applyMatrix4(it.matrix);
    const p = g.attributes.position, n = g.attributes.normal, u = g.attributes.uv;
    for (let i = 0; i < p.count; i++) {
      pos.push(p.getX(i), p.getY(i), p.getZ(i));
      nor.push(n ? n.getX(i) : 0, n ? n.getY(i) : 1, n ? n.getZ(i) : 0);
      if (u) uv.push(u.getX(i), u.getY(i)); else uv.push(0, 0);
    }
    g.dispose();
  }
  const out = new THREE.BufferGeometry();
  out.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  out.setAttribute('normal', new THREE.Float32BufferAttribute(nor, 3));
  out.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
  out.computeBoundingSphere();
  return out;
}
/* rounded shading for non-indexed geometry: faces meeting at less than ~40° share a normal, sharper edges stay crisp.
   Corners are matched once, by where they were at first; dents move matching corners together, so later calls reuse that. */
function creaseNormals(g, cx, cy, cz, rr) {
  const p = g.attributes.position.array, count = p.length / 3;
  let at = g.userData.corners;
  if (!at) {
    at = g.userData.corners = new Array(count); const seen = new Map();
    for (let i = 0; i < count; i++) {
      const key = Math.round(p[i * 3] * 1e3) + ',' + Math.round(p[i * 3 + 1] * 1e3) + ',' + Math.round(p[i * 3 + 2] * 1e3);
      let l = seen.get(key); if (!l) seen.set(key, l = []);
      l.push(i / 3 | 0); at[i] = l;
    }
  }
  const f = new Float32Array(count), len = new Float32Array(count / 3); // f: area-weighted face normals
  const prevN = g.attributes.normal && g.attributes.normal.array;
  const n = (rr !== undefined && prevN && prevN.length === p.length) ? new Float32Array(prevN) : new Float32Array(p.length);
  const lim = rr !== undefined ? rr * rr : 0, lim3 = rr !== undefined ? Infinity : 0;
  for (let i = 0; i < p.length; i += 9) {
    if (rr !== undefined) {
      const ax = p[i] - cx, ay = p[i + 1] - cy, az = p[i + 2] - cz;
      const bx = p[i + 3] - cx, by = p[i + 4] - cy, bz = p[i + 5] - cz;
      const ex = p[i + 6] - cx, ey = p[i + 7] - cy, ez = p[i + 8] - cz;
      if (ax * ax + ay * ay + az * az > lim && bx * bx + by * by + bz * bz > lim && ex * ex + ey * ey + ez * ez > lim) continue;
    }
    const ux = p[i + 3] - p[i], uy = p[i + 4] - p[i + 1], uz = p[i + 5] - p[i + 2], vx = p[i + 6] - p[i], vy = p[i + 7] - p[i + 1], vz = p[i + 8] - p[i + 2], k = i / 3;
    f[k] = uy * vz - uz * vy; f[k + 1] = uz * vx - ux * vz; f[k + 2] = ux * vy - uy * vx; len[k / 3] = Math.hypot(f[k], f[k + 1], f[k + 2]);
  }
  for (let i = 0; i < count; i++) {
    // localized dent updates only touch corners near the impact; far corners keep their existing normals
    if (rr !== undefined) { const dx = p[i * 3] - cx, dy = p[i * 3 + 1] - cy, dz = p[i * 3 + 2] - cz; if (dx * dx + dy * dy + dz * dz > lim) continue; }
    const a = i / 3 | 0, k = a * 3; let x = 0, y = 0, z = 0;
    for (const b of at[i]) { const q = b * 3; if (b === a || f[k] * f[q] + f[k + 1] * f[q + 1] + f[k + 2] * f[q + 2] > 0.766 * len[a] * len[b]) { x += f[q]; y += f[q + 1]; z += f[q + 2]; } }
    const l = Math.hypot(x, y, z) || 1; n[i * 3] = x / l; n[i * 3 + 1] = y / l; n[i * 3 + 2] = z / l;
  }
  g.setAttribute('normal', new THREE.BufferAttribute(n, 3));
}
/* geometry per material name from a .glb, of the mesh called `name` or else the first one. ponytail: handles what tools/build_*.py export
   (positions + indices, no node transform); switch to THREE.GLTFLoader for models from anywhere else */
function glbGeos(b64, name) {
  const buf = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)).buffer;
  const jsonLen = new DataView(buf).getUint32(12, true);
  const j = JSON.parse(new TextDecoder().decode(new Uint8Array(buf, 20, jsonLen)));
  const read = (i) => {
    const a = j.accessors[i], T = { 5123: Uint16Array, 5125: Uint32Array, 5126: Float32Array }[a.componentType];
    return new T(buf, 28 + jsonLen + (j.bufferViews[a.bufferView].byteOffset || 0) + (a.byteOffset || 0), a.count * (a.type === 'VEC3' ? 3 : 1));
  };
  const out = {};
  for (const p of (name ? j.meshes.find((m) => m.name === name) : j.meshes[0]).primitives) {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(read(p.attributes.POSITION), 3));
    g.setIndex(new THREE.BufferAttribute(read(p.indices), 1));
    const flat = g.toNonIndexed(); creaseNormals(flat);
    out[j.materials[p.material].name] = flat;
  }
  return out;
}

/* tyre texture: u = around the tyre, v = along the lathe profile (v 0.33..0.67 is the tread band).
   Tread lugs + sidewall lettering blocks + an amber marker ring give clear visual rotation cues. */
function makeTyreTex() {
  return canvasTex(256, 128, (g, W, H) => {
    g.fillStyle = '#17181c'; g.fillRect(0, 0, W, H);
    const yT = (1 - 0.66) * H, yB = (1 - 0.34) * H; // tread band rows (canvas top = v=1)
    const N = 40;
    for (let i = 0; i < N; i++) {
      const u0 = (i / N) * W, u1 = ((i + 0.5) / N) * W, u2 = ((i + 1) / N) * W;
      g.fillStyle = '#343943'; g.fillRect(u0, yT + 2, u1 - u0, yB - yT - 4);
      g.fillStyle = '#0b0c0f'; g.fillRect(u1, yT, u2 - u1 + 0.6, yB - yT);
      g.fillStyle = 'rgba(9,10,12,0.75)'; g.fillRect(u0 + 1, (yT + yB) / 2 - 1, u1 - u0 - 2, 2.2);
      g.fillStyle = 'rgba(255,255,255,0.10)'; g.fillRect(u0 + 1, yT + 4, u1 - u0 - 2, 2);
    }
    g.fillStyle = '#0d0e11'; g.fillRect(0, yT - 3, W, 3.2); g.fillRect(0, yB, W, 3.2);
    for (const cy of [yT - 24, yB + 20]) { // sidewalls: moulded ribs and faint lettering
      g.fillStyle = 'rgba(255,255,255,0.05)'; for (const d of [-9, 1, 13]) g.fillRect(0, cy + d, W, 1.5);
      g.fillStyle = 'rgba(210,214,220,0.2)'; for (let k = 0; k < 3; k++) for (let d = 0; d < 6; d++) g.fillRect((k * 0.33 + 0.07) * W + d * 7.5, cy + 5, 4.6, 5);
    }
  }, { aniso: 4 });
}

/* afterburner flame texture (v = 1 at the nozzle, fading to a tail):
   outer = broad wispy plume, core = tight hot streak. The material colour tints and pushes it into HDR bloom. */
function makeFlameTex(hot) {
  return canvasTex(64, 256, (g, W, H) => {
    const img = g.createImageData(W, H);
    for (let x = 0; x < W; x++) {
      const u = (x + 0.5) / W * 2 - 1;
      for (let y = 0; y < H; y++) {
        const t = y / (H - 1); // 0 at the nozzle → 1 at the tail
        const taper = Math.pow(1 - t, hot ? 1.15 : 1.5);
        const body = Math.pow(Math.max(0, 1 - u * u), hot ? 1.8 : 1.25);
        const wisp = hot ? 1 : 0.86 + 0.14 * Math.sin(u * 11 + 0.7) * Math.sin(u * 4.3 + t * 9);
        const a = clamp(body * wisp * taper, 0, 1);
        const i = (y * W + x) * 4;
        const b = hot ? 255 : Math.round(255 * (0.72 + 0.28 * Math.pow(1 - t, 0.7))); // outer plume dims slightly toward the tail
        img.data[i] = b; img.data[i + 1] = b; img.data[i + 2] = b; img.data[i + 3] = 255 * a;
      }
    }
    g.putImageData(img, 0, 0);
  }, { aniso: 1 });
}

/* ---------- shared roadster geometries & materials (built once) ---------- */
const CAR_TYRE_TEX = makeTyreTex();
const CAR = {
  track: 0.91, frontAxle: 1.28, rearAxle: -1.22, wheelR: 0.31, // Countach v2 wheelbase (art lives at these axles)
  mats: {
    // mostly lit by reflections of the street (see makeEnvTex); only a trace of self-light, so nothing goes fully black
    glass: new THREE.MeshStandardMaterial({ color: 0x3a4046, metalness: 0.9, roughness: 0.05, envMapIntensity: 1.0 }),
    tyre: new THREE.MeshStandardMaterial({ map: CAR_TYRE_TEX, color: 0xb0b0b0, metalness: 0.0, roughness: 0.9 }),
    rim: new THREE.MeshStandardMaterial({ color: 0xb4b7bd, metalness: 0.7, roughness: 0.4, envMapIntensity: 1.4 }),
    chrome: new THREE.MeshStandardMaterial({ color: 0xc4c6c8, metalness: 1, roughness: 0.18, envMapIntensity: 1.6 }),
    caliper: new THREE.MeshStandardMaterial({ color: 0x8a6420, metalness: 0.45, roughness: 0.5 }),
    beam: pooled(new THREE.MeshBasicMaterial({ map: makeBeamTex(), color: new THREE.Color(0.22, 0.168, 0.085), transparent: true, depthWrite: false, toneMapped: false, side: THREE.DoubleSide }), 8),
    dark: new THREE.MeshStandardMaterial({ color: 0x0b0c0e, metalness: 0, roughness: 0.6, envMapIntensity: 0.6, emissive: 0x0c0d0f, emissiveIntensity: 0.4 }),
    ledFront: new THREE.MeshBasicMaterial({ color: new THREE.Color(2.6, 2.95, 3.4), toneMapped: false }),
    ledRear: new THREE.MeshBasicMaterial({ color: new THREE.Color(3.4, 0.14, 0.08), toneMapped: false }),
    amber: new THREE.MeshBasicMaterial({ color: new THREE.Color(3.2, 0.55, 0.04), toneMapped: false }), // Countach indicators + inner tail lamps
    // nitro afterburner: outer plume, hot core, nozzle glow and a soft pool spilling onto the road (colours are set per car)
    flameOuter: new THREE.MeshBasicMaterial({ map: makeFlameTex(false), color: new THREE.Color(1.8, 1.8, 1.8), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, fog: false, side: THREE.DoubleSide }),
    flameCore: new THREE.MeshBasicMaterial({ map: makeFlameTex(true), color: new THREE.Color(2.6, 2.6, 2.6), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, fog: false, side: THREE.DoubleSide }),
    flameGlow: new THREE.SpriteMaterial({ map: makeGlowTex(), color: new THREE.Color(2.0, 2.0, 2.0), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, fog: false }),
    flamePool: new THREE.MeshBasicMaterial({ map: makeGlowTex(), color: new THREE.Color(0.08, 0.08, 0.08), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, fog: false, side: THREE.DoubleSide }),
    halo: new THREE.MeshBasicMaterial({ map: makeGlowTex(), color: new THREE.Color(1.7, 1.62, 1.42), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, side: THREE.FrontSide }),
    tailPool: new THREE.MeshBasicMaterial({ map: makeGlowTex(), color: new THREE.Color(0.15, 0.015, 0.01), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, side: THREE.DoubleSide }),
  },
};
(function buildCarGeos() {
  const G = CAR.geos = {};
  // shell, windows, trims and lamps come from the model; wheel geometry stays here because it spins and steers
  const model = glbGeos(CAR_GLB);
  G.body = model.paint; G.canopy = model.glass; G.dark = model.dark; G.chrome = model.chrome; G.ledF = model.ledF; G.ledR = model.ledR;
  G.amber = model.amber || null;
  const WSCALE = CAR.wheelR / 0.365, WWID = 0.10 / 0.138; // tyres proportional to the body

  // tyre: rounded lathe profile; v of each point keeps the tread in the 0.33..0.67 band of makeTyreTex. Axis along X, 0.62 m across, 0.20 m wide
  const prof = [[0.248, -0.118, 0], [0.285, -0.134, 0.1], [0.335, -0.135, 0.2], [0.356, -0.124, 0.3], [0.3645, -0.1, 0.36], [0.366, 0, 0.5], [0.3645, 0.1, 0.64], [0.356, 0.124, 0.7], [0.335, 0.135, 0.8], [0.285, 0.134, 0.9], [0.248, 0.118, 1]];
  const lathe = new THREE.LatheGeometry(prof.map((p) => new THREE.Vector2(p[0], p[1])), 32), luv = lathe.attributes.uv;
  for (let i = 0; i < luv.count; i++) luv.setY(i, prof[i % prof.length][2]);
  G.tyre = mergeGeos([{ geo: lathe, matrix: new THREE.Matrix4().makeRotationZ(-Math.PI / 2) }]);
  G.tyre.scale(WWID, WSCALE, WSCALE);
  // Countach "telephone dial" wheel: deep barrel, flat silver face with five dark holes, polished lip, chrome centre cap
  const rimParts = [
    { geo: new THREE.CylinderGeometry(0.205, 0.205, 0.070, 24), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(-0.050, 0, 0) },
    { geo: new THREE.CylinderGeometry(0.208, 0.208, 0.022, 28), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(0.018, 0, 0) },
    { geo: new THREE.CylinderGeometry(0.220, 0.220, 0.032, 28), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(0.018, 0, 0) },
    { geo: new THREE.CylinderGeometry(0.054, 0.054, 0.042, 16), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(0.030, 0, 0) },
    { geo: new THREE.CylinderGeometry(0.160, 0.160, 0.018, 22), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(-0.025, 0, 0) },
  ];
  const holeParts = [];
  for (let k = 0; k < 5; k++) {
    const a = (k / 5) * TAU + 0.25;
    holeParts.push({ geo: new THREE.CylinderGeometry(0.046, 0.046, 0.014, 14), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(0.036, 0.106 * Math.cos(a), 0.106 * Math.sin(a)) });
  }
  G.rim = mergeGeos(rimParts);
  G.rimHoles = mergeGeos(holeParts);
  G.rimCap = mergeGeos([{ geo: new THREE.CylinderGeometry(0.026, 0.026, 0.022, 16), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(0.054, 0, 0) }]);

  G.caliper = new THREE.BoxGeometry(0.04, 0.105, 0.165);
  // flame plumes: crossed flat + upright strips, 1 m long from the nozzle (z = 0) backwards; outer is wider than the core
  const strip = (w) => new THREE.PlaneGeometry(w, 1).translate(0, -0.5, 0).rotateX(Math.PI / 2);
  G.plume = mergeGeos([{ geo: strip(0.3), matrix: new THREE.Matrix4() }, { geo: strip(0.17), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2) }]);
  G.plumeCore = mergeGeos([{ geo: strip(0.15), matrix: new THREE.Matrix4() }, { geo: strip(0.085), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2) }]);
  G.halo = new THREE.PlaneGeometry(0.5, 0.34);
  G.tailPool = new THREE.PlaneGeometry(1, 1); G.tailPool.rotateX(Math.PI / 2);
  G.beam = new THREE.PlaneGeometry(1, 1); G.beam.rotateX(Math.PI / 2); // local +Y (v=1 far end) → +Z forward
  G.volBeam = VOL.headlightBeamGeometry(CAR_PROFILES.roadster.halfLen); // two volumetric headlight cones (ray-integrated in PostFX)
})();

function makeCar(opts) {
  const P = CAR_PROFILES.roadster;
  const G = CAR.geos, M = CAR.mats;
  const group = new THREE.Group();
  // sprung-body pivot at roll-centre height: visual lean (about forward Z) and squat/dive (about left-right X)
  // rotate the shell around here while the wheels stay on the road
  const bodyPivot = new THREE.Group();
  bodyPivot.position.set(0, 0.42, 0);
  bodyPivot.rotation.order = 'YXZ';
  const bodyG = new THREE.Group();
  bodyG.position.y = -0.42;
  bodyG.rotation.y = -Math.PI / 2; // model frame: +x = forward → group +z = forward
  bodyPivot.add(bodyG);
  group.add(bodyPivot);

  // painted shell, windows, dark trims, lamps: geometry is shared by every racer
  bodyG.add(new THREE.Mesh(G.body, paintMat(opts.color)));
  bodyG.add(new THREE.Mesh(G.canopy, M.glass));
  const ledF = new THREE.Mesh(G.ledF, M.ledFront);
  bodyG.add(new THREE.Mesh(G.dark, M.dark), new THREE.Mesh(G.chrome, M.chrome), ledF);
  if (G.amber) bodyG.add(new THREE.Mesh(G.amber, M.amber));
  const ledR = new THREE.Mesh(G.ledR, M.ledRear.clone()); // own material: brake lights
  bodyG.add(ledR);
  const skin = bodyG.children.slice(); // everything that crumples in a crash

  // rear plate (Lahore style) — Countach tail panel
  const plateMat = new THREE.MeshBasicMaterial({ map: makePlateTex(opts.plate || 'LEA 786'), color: new THREE.Color(1.15, 1.15, 1.15), toneMapped: false });
  const pr = new THREE.Mesh(new THREE.PlaneGeometry(0.44, 0.115), plateMat);
  pr.position.set(-2.104, 0.396, 0); pr.rotation.y = -Math.PI / 2;
  bodyG.add(pr);

  // wheels: steering pivot → spin group → lathe tyre + Countach telephone-dial rim (group frame: +Z forward, +X left)
  const wheels = [];
  for (const fz of [CAR.frontAxle, CAR.rearAxle]) {
    for (const fx of [CAR.track, -CAR.track]) {
      const pivot = new THREE.Group();
      pivot.position.set(fx, CAR.wheelR, fz);
      const spin = new THREE.Group();
      const tyre = new THREE.Mesh(G.tyre, M.tyre);
      spin.add(tyre);
      for (const part of [[G.rim, M.rim], [G.rimHoles, M.dark], [G.rimCap, M.chrome]]) {
        const m = new THREE.Mesh(part[0], part[1]);
        m.position.x = fx > 0 ? 0.042 : -0.042;
        if (fx < 0) m.rotation.y = Math.PI; // face outwards on both sides
        m.updateMatrix(); m.matrixAutoUpdate = false; // local pose is static; only the spin/steer pivots move
        spin.add(m);
      }
      pivot.add(spin);
      const cal = new THREE.Mesh(G.caliper, M.caliper);
      cal.position.set(fx > 0 ? 0.052 : -0.052, 0.098, -0.072);
      cal.updateMatrix(); cal.matrixAutoUpdate = false;
      pivot.add(cal);
      group.add(pivot);
      wheels.push({ pivot, spin, front: fz > 0 });
    }
  }

  // contact shadow blob (subtle, the moon casts real shadows)
  if (!_blobTex) _blobTex = makeBlobTex();
  const shadow = new THREE.Mesh(
    new THREE.PlaneGeometry(1.05 * P.wid + 0.4, P.len + 0.4),
    new THREE.MeshBasicMaterial({ map: _blobTex, transparent: true, opacity: 0.3, depthWrite: false, color: 0x000000 })
  );
  shadow.rotation.x = -Math.PI / 2; shadow.position.y = 0.035; shadow.renderOrder = 1;
  group.add(shadow); // (no glowing pad under the racers — they use real headlights & body lighting instead)

  // nitro afterburner: two jet flames at the paired exhaust pipes (model x = ±0.42, y = 0.315, z = -2.345).
  // player = blue-white jet with a cyan outer plume; rivals = warm amber exhaust so the two read apart at a glance.
  let flames = null, flamePool = null;
  if (opts.flames) {
    const jet = !!opts.jetFlame;
    const outerC = jet ? [0.36, 1.65, 2.75] : [2.9, 1.0, 0.26];
    const coreC = jet ? [2.7, 3.0, 3.3] : [3.1, 2.25, 1.35];
    const glowC = jet ? [1.35, 2.25, 3.1] : [3.0, 1.6, 0.65];
    const poolC = jet ? [0.018, 0.11, 0.19] : [0.16, 0.045, 0.012];
    const om = M.flameOuter.clone(), cm = M.flameCore.clone(), gm = M.flameGlow.clone();
    om.color.setRGB(outerC[0], outerC[1], outerC[2]);
    cm.color.setRGB(coreC[0], coreC[1], coreC[2]);
    gm.color.setRGB(glowC[0], glowC[1], glowC[2]);
    flames = [0.42, -0.42].map((fx, i) => {
      const fg = new THREE.Group();
      fg.position.set(fx, 0.272, -2.13); // Countach quad exhaust tips
      const outer = new THREE.Mesh(G.plume, om); outer.renderOrder = 5; fg.add(outer);
      const core = new THREE.Mesh(G.plumeCore, cm); core.renderOrder = 6; fg.add(core);
      const glow = new THREE.Sprite(gm); glow.scale.set(0.34, 0.34, 1); glow.renderOrder = 6; fg.add(glow);
      fg.visible = false;
      fg.userData = { outer, core, glow, phase: i * 2.1, k: 0 };
      group.add(fg);
      return fg;
    });
    const pm = M.flamePool.clone();
    pm.color.setRGB(poolC[0], poolC[1], poolC[2]);
    flamePool = new THREE.Mesh(G.tailPool, pm);
    flamePool.position.set(0, 0.085, -3.75); flamePool.scale.set(3.2, 1, 4.8);
    flamePool.renderOrder = 3; flamePool.visible = false;
    group.add(flamePool);
  }

  // moon shadows: only the parts that shape the silhouette cast
  group.traverse((o) => { if (o.isMesh) o.castShadow = o.geometry === G.body || o.geometry === G.canopy || o.geometry === G.tyre; });

  // ---- night headlights: warm road beam thrown ahead on the asphalt (bloom picks up nearby surfaces)
  const beam = new THREE.Mesh(G.beam, M.beam);
  beam.scale.set(6.2, 1, 13.5);
  beam.position.set(0, 0.09, 4.3 + 6.75);
  beam.renderOrder = 3;
  group.add(beam);
  // volumetric headlight shafts in the smog: two additive light cones, drawn on layer 1 by PostFX's light-volume pass
  const volBeam = new THREE.Mesh(G.volBeam, VOL.coneMat);
  volBeam.frustumCulled = false; volBeam.layers.set(1);
  group.add(volBeam);
  // headlight halos at the nose (HDR → bloom; visible from the front)
  const halos = [];
  for (const sx of [0.72, -0.72]) {
    const halo = new THREE.Mesh(G.halo, M.halo);
    halo.position.set(sx, 0.648, 1.945); // Countach round headlights on the fender tops
    halo.scale.set(0.72, 0.72, 1);
    halo.renderOrder = 4;
    group.add(halo); halos.push(halo);
  }
  // faint red tail-light wash on the road just behind the car
  const tailPool = new THREE.Mesh(G.tailPool, M.tailPool.clone());
  tailPool.scale.set(2.2, 1, 3.2);
  tailPool.position.set(0, 0.085, -(P.halfLen + 0.9));
  tailPool.renderOrder = 3;
  group.add(tailPool);

  // static local transforms never need recomposing each frame (body meshes, beams, halos, pools; pivots still animate)
  const freeze = (o) => { o.updateMatrix(); o.matrixAutoUpdate = false; };
  for (const m of bodyG.children) freeze(m);
  freeze(bodyG);
  for (const w of wheels) for (const m of w.spin.children) freeze(m);
  for (const m of [shadow, beam, volBeam, ...halos, tailPool]) freeze(m);
  if (flamePool) freeze(flamePool);

  group.userData = { wheels, flames, flamePool, profile: P, shadow, beams: [beam, volBeam], bodyG: bodyPivot, skin, turned: true, ledF, ledR, halos, lamps: 0, halfLen: P.halfLen, halfWid: P.halfWid };
  let glow = 1;
  /* tail lamps: dim while driving, flaring when the driver brakes, amber on a hazard blink */
  const brake = (on, dt, hazard) => {
    if (hazard) { ledR.material.color.setRGB(5, 1.7, 0.08); tailPool.material.color.setRGB(0.3, 0.1, 0.005); return; }
    glow = damp(glow, on ? 1.7 : 0.5, on ? 30 : 9, dt);
    ledR.material.color.copy(M.ledRear.color).multiplyScalar(glow);
    tailPool.material.color.copy(M.tailPool.color).multiplyScalar(glow * glow);
  };
  return { group, P, wheels, flames, flamePool, bodyG: bodyPivot, brake };
}

/* slipstream + high-speed wind wisps: very light white-cyan air streaks (dynamic vertices + colours every frame, one additive mesh).
   Slipstream adds streamers that sweep along the flanks and roof plus fine vortices off the rear wing tips while drafting.
   Raw speed adds low wake ribbons peeling off the rear bumper corners and rear wheel arches — they start on the car body and trail back. */
function makeWindTex() {
  return canvasTex(64, 256, (g, W, H) => {
    const img = g.createImageData(W, H);
    for (let x = 0; x < W; x++) {
      const u = (x + 0.5) / W * 2 - 1;
      const core = Math.pow(Math.max(0, 1 - u * u), 1.85);
      for (let y = 0; y < H; y++) {
        const v = y / (H - 1);
        const wisp = 0.84 + 0.16 * Math.sin(u * 8 + v * 9) * Math.sin(v * 15 + 1.7);
        const i = (y * W + x) * 4;
        img.data[i] = img.data[i + 1] = img.data[i + 2] = 255;
        img.data[i + 3] = 255 * clamp(core * wisp, 0, 1);
      }
    }
    g.putImageData(img, 0, 0);
  }, { aniso: 1 });
}
function makeSlipstreamFx() {
  const SIDE = 8, ROOF = 4, WING = 2, FAST_BUMPER = 4, FAST_SIDE = 6, N = SIDE + ROOF + WING + FAST_BUMPER + FAST_SIDE, SEG = 8, PTS = SEG + 1;
  const FAST0 = SIDE + ROOF + WING, ss = (a, b, x) => { const t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
  const ribbons = [];
  let seed = 23;
  const rnd = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646; };
  for (let i = 0; i < N; i++) {
    const kind = i < SIDE ? 0 : i < SIDE + ROOF ? 1 : i < FAST0 ? 2 : i < FAST0 + FAST_BUMPER ? 3 : 4;
    const side = i % 2 === 0 ? 1 : -1;
    const fast = kind >= 3; // wake ribbons for raw speed, shown above WIND_V0 even without a tow
    const j = kind === 3 ? (i - FAST0) >> 1 : kind === 4 ? (i - FAST0 - FAST_BUMPER) >> 1 : 0; // pair index on this side
    let r;
    if (kind === 0) r = { y: 0.24 + rnd() * 0.68, speed: 9.5 + rnd() * 5.5, len: 2.4 + rnd() * 1.0, w: 0.055 + rnd() * 0.04, lum: 0.7 + rnd() * 0.3 };
    else if (kind === 1) r = { y: 0, speed: 9.5 + rnd() * 5.5, len: 2.0 + rnd() * 0.6, w: 0.045 + rnd() * 0.025, lum: 0.55 + rnd() * 0.2 };
    else if (kind === 2) r = { y: 0, speed: 0, len: 2.3 + rnd() * 0.7, w: 0.034 + rnd() * 0.016, lum: 0.7 + rnd() * 0.3 };
    else if (kind === 3) r = { x0: 0.55 + j * 0.28, y: 0.2 + rnd() * 0.1, z0: -2.2, speed: 15 + rnd() * 5, len: 2.2 + rnd() * 0.9, w: 0.038 + rnd() * 0.02, amp: 0.018 + rnd() * 0.022, lum: 0.6 + rnd() * 0.18 };
    else r = { x0: 1.0 + rnd() * 0.03, y: 0.26 + rnd() * 0.32, z0: -1.35 - rnd() * 0.5, speed: 15 + rnd() * 5, len: 1.9 + rnd() * 0.8, w: 0.034 + rnd() * 0.018, amp: 0.018 + rnd() * 0.02, lum: 0.55 + rnd() * 0.18 };
    ribbons.push(Object.assign({ kind, side, fast, ph: rnd() * TAU, off: rnd(), amp: 0.035 + rnd() * 0.045 }, r));
  }
  const nV = N * PTS * 2;
  const pos = new Float32Array(nV * 3), col = new Float32Array(nV * 3), uv = new Float32Array(nV * 2), idx = [];
  for (let i = 0; i < N; i++) {
    const b = i * PTS * 2;
    for (let s = 0; s < PTS; s++) {
      const v = s / SEG, k = (b + s * 2) * 2;
      uv[k] = 0; uv[k + 1] = v; uv[k + 2] = 1; uv[k + 3] = v;
    }
    for (let s = 0; s < SEG; s++) {
      const a = b + s * 2, c = a + 2;
      idx.push(a, a + 1, c, a + 1, c + 1, c);
    }
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(pos, 3).setUsage(THREE.DynamicDrawUsage));
  geo.setAttribute('color', new THREE.BufferAttribute(col, 3).setUsage(THREE.DynamicDrawUsage));
  geo.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
  geo.setIndex(idx);
  const mat = new THREE.MeshBasicMaterial({ map: makeWindTex(), vertexColors: true, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, side: THREE.DoubleSide, fog: false });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.frustumCulled = false; mesh.renderOrder = 6; mesh.visible = false;
  const _p = new THREE.Vector3(), _q = new THREE.Vector3(), _tan = new THREE.Vector3(), _view = new THREE.Vector3(), _sv = new THREE.Vector3();
  let flow = 0;
  function point(r, u, zHead, time, out) {
    // u: 0 at the front/head → 1 at the tail
    if (r.kind === 0) { // slipstream wisps hugging the flanks, bulging gently around the cabin
      const z = zHead - u * r.len;
      const arch = Math.sin(clamp((z + 1.2) / 3.8, 0, 1) * Math.PI);
      out.set(r.side * (1.07 + 0.04 * u + 0.035 * arch + r.amp * Math.sin(z * 0.85 + r.ph + time * 1.9)), r.y + 0.07 * u + 0.03 * Math.sin(z * 1.2 + r.ph), z);
    } else if (r.kind === 1) { // faint slipstream arcs over the roof edges
      const z = zHead - u * r.len;
      out.set(r.side * (0.6 + 0.04 * u + r.amp * 0.6 * Math.sin(z * 1.0 + r.ph + time * 2.0)), 1.015 + 0.045 * u + 0.035 * Math.sin(z * 1.15 + r.ph * 1.4 + time * 1.6), z);
    } else if (r.kind === 2) { // thin vortices trailing off the rear wing tips
      const z = -2.2 - u * r.len;
      const wav = Math.sin(u * 4.6 - time * 7.0 + r.ph);
      out.set(r.side * (0.9 + 0.03 * u + 0.055 * wav * u), 0.92 + 0.075 * Math.sin(u * 3.8 + r.ph + time * 5.5) * (0.25 + 0.75 * u) + 0.05 * u, z);
    } else if (r.kind === 3) { // low wake peeling off the rear bumper corners, trailing straight back
      const z = r.z0 - u * r.len;
      out.set(r.side * (r.x0 + 0.11 * u + r.amp * Math.sin(u * 3.2 - time * 6.5 + r.ph) * u), r.y + 0.04 * u + 0.02 * Math.sin(u * 3.8 + r.ph + time * 5.0) * (0.3 + 0.7 * u), z);
    } else { // low wake sliding off the rear wheel arches
      const z = r.z0 - u * r.len;
      out.set(r.side * (r.x0 + 0.1 * u + r.amp * Math.sin(u * 3.0 - time * 6.0 + r.ph) * u), r.y - 0.02 * u + 0.028 * Math.sin(u * 3.4 + r.ph + time * 4.5) * (0.25 + 0.75 * u), z);
    }
  }
  function update(dt, draft, wind, burst, camLocal, live) {
    const slipAmp = clamp(draft * 0.72 + burst * 0.85, 0, 1.45);
    const fastAmp = clamp(wind * 1.0 + burst * 0.08, 0, 1.0);
    if (!live || Math.max(slipAmp, fastAmp) < 0.025) { mesh.visible = false; return; }
    mesh.visible = true;
    const time = performance.now() * 0.001;
    flow += dt * (1 + burst * 0.8);
    for (let i = 0; i < N; i++) {
      const r = ribbons[i];
      const amp = r.fast ? fastAmp : slipAmp;
      let zHead = 0, headIn = 1, headOut = 1;
      if (r.kind < 2) { // moving slipstream streamers sweep nose → tail
        const z0 = 3.4, span = 8.2;
        const prog = (flow * r.speed + r.off * span) % span;
        zHead = z0 - prog;
        headIn = ss(z0, z0 - 0.45, zHead);                       // fade in over the nose
        headOut = ss(z0 - span + 0.3, z0 - span + 1.6, zHead);   // fade out at the tail
      }
      const anchored = r.kind >= 2;
      const boost = r.kind === 2 ? 0.8 + 0.55 * burst : 1;
      const b = i * PTS * 2;
      for (let s = 0; s < PTS; s++) {
        const u = s / SEG;
        point(r, u, zHead, time, _p);
        if (s < SEG) { point(r, (s + 1) / SEG, zHead, time, _q); _tan.subVectors(_q, _p).normalize(); }
        else { point(r, (s - 0.001) / SEG, zHead, time, _q); _tan.subVectors(_p, _q).normalize(); }
        _view.subVectors(camLocal, _p).normalize();
        _sv.crossVectors(_tan, _view).normalize();
        // streaming ribbons taper at both ends; anchored wake ribbons start pointed on the car and fade toward the tail
        const taper = Math.pow(Math.sin(Math.PI * clamp(u, 0.001, 0.999)), 0.9);
        const fadeEnd = Math.pow(1 - u, 1.2) * Math.min(1, 0.4 + u * 8);
        const fade = anchored ? fadeEnd : taper;
        const wt = anchored ? Math.pow(1 - u, 0.75) * Math.min(1, 0.5 + u * 10) : taper;
        const w = r.w * wt * (0.72 + 0.25 * Math.min(1.6, amp));
        // a gentle brightness pulse travels down each high-speed wake ribbon so the speed reads even at low opacity
        const pulse = r.fast ? 0.78 + 0.22 * Math.sin(u * 6.0 - time * (9.0 + r.speed * 0.4) + r.ph) : 1;
        const a = fade * headIn * headOut * r.lum * boost * pulse * Math.min(1.6, amp);
        const bv = (b + s * 2) * 3;
        pos[bv] = _p.x + _sv.x * w; pos[bv + 1] = _p.y + _sv.y * w; pos[bv + 2] = _p.z + _sv.z * w;
        pos[bv + 3] = _p.x - _sv.x * w; pos[bv + 4] = _p.y - _sv.y * w; pos[bv + 5] = _p.z - _sv.z * w;
        // very light white-cyan: stays well under the bloom threshold, just a soft glow caught by the headlights and neon
        const tr = r.fast ? 0.72 : 0.62, tg = r.fast ? 0.9 : 0.88, cmul = r.fast ? 1.5 : 1.15;
        const cr = tr * cmul * a, cg = tg * cmul * a, cb = 1.0 * cmul * a;
        col[bv] = cr; col[bv + 1] = cg; col[bv + 2] = cb;
        col[bv + 3] = cr; col[bv + 4] = cg; col[bv + 5] = cb;
      }
    }
    geo.attributes.position.needsUpdate = true;
    geo.attributes.color.needsUpdate = true;
  }
  return { mesh, update, reset() { mesh.visible = false; flow = 0; } };
}
