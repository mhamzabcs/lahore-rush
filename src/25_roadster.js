/* =========================================================
   ROADSTER (hero model, v3): low-poly wedge supercar modelled in Blender (tools/build_car.py → assets/car.glb),
   with the game's own lathe tyres, 5-spoke rims + brake discs, HDR lamps and a warm headlight throw
   ========================================================= */
const CAR_PROFILES = {
  roadster: { len: 4.64, wid: 2.12, halfLen: 2.32, halfWid: 1.04, wheelR: 0.31 },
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
function creaseNormals(g) {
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
  const f = new Float32Array(count), len = new Float32Array(count / 3), n = new Float32Array(p.length); // f: area-weighted face normals
  for (let i = 0; i < p.length; i += 9) {
    const ux = p[i + 3] - p[i], uy = p[i + 4] - p[i + 1], uz = p[i + 5] - p[i + 2], vx = p[i + 6] - p[i], vy = p[i + 7] - p[i + 1], vz = p[i + 8] - p[i + 2], k = i / 3;
    f[k] = uy * vz - uz * vy; f[k + 1] = uz * vx - ux * vz; f[k + 2] = ux * vy - uy * vx; len[k / 3] = Math.hypot(f[k], f[k + 1], f[k + 2]);
  }
  for (let i = 0; i < count; i++) {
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

/* nitro light trail: v = 1 at the lamp, fading to nothing at v = 0; fine streaks along its length */
function makeTrailTex() {
  return canvasTex(64, 128, (g, W, H) => {
    const img = g.createImageData(W, H);
    for (let x = 0; x < W; x++) {
      const u = (x + 0.5) / W * 2 - 1, streak = 0.88 + 0.12 * Math.sin(x * 0.9) * Math.sin(x * 0.37 + 1), reach = 1 - 0.25 * u * u;
      for (let y = 0; y < H; y++) {
        const a = Math.pow(1 - u * u, 1.2) * streak * Math.pow(Math.max(0, 1 - y / (H - 1) / reach), 2), i = (y * W + x) * 4;
        img.data[i] = img.data[i + 1] = img.data[i + 2] = 255; img.data[i + 3] = 255 * a;
      }
    }
    g.putImageData(img, 0, 0);
  }, { aniso: 4 });
}

/* ---------- shared roadster geometries & materials (built once) ---------- */
const CAR_TYRE_TEX = makeTyreTex();
const CAR = {
  track: 0.91, frontAxle: 1.42, rearAxle: -1.40, wheelR: 0.31,
  mats: {
    // mostly lit by reflections of the street (see makeEnvTex); only a trace of self-light, so nothing goes fully black
    glass: new THREE.MeshStandardMaterial({ color: 0x3a4046, metalness: 0.9, roughness: 0.05, envMapIntensity: 1.0 }),
    tyre: new THREE.MeshStandardMaterial({ map: CAR_TYRE_TEX, color: 0xb0b0b0, metalness: 0.0, roughness: 0.9 }),
    rim: new THREE.MeshStandardMaterial({ color: 0xa8abae, metalness: 0.95, roughness: 0.3, envMapIntensity: 1.5 }),
    chrome: new THREE.MeshStandardMaterial({ color: 0xc4c6c8, metalness: 1, roughness: 0.18, envMapIntensity: 1.6 }),
    caliper: new THREE.MeshStandardMaterial({ color: 0x8a6420, metalness: 0.45, roughness: 0.5 }),
    beam: pooled(new THREE.MeshBasicMaterial({ map: makeBeamTex(), color: new THREE.Color(0.22, 0.168, 0.085), transparent: true, depthWrite: false, toneMapped: false, side: THREE.DoubleSide }), 8),
    dark: new THREE.MeshStandardMaterial({ color: 0x0b0c0e, metalness: 0, roughness: 0.6, envMapIntensity: 0.6, emissive: 0x0c0d0f, emissiveIntensity: 0.4 }),
    ledFront: new THREE.MeshBasicMaterial({ color: new THREE.Color(2.6, 2.95, 3.4), toneMapped: false }),
    ledRear: new THREE.MeshBasicMaterial({ color: new THREE.Color(3.4, 0.14, 0.08), toneMapped: false }),
    trail: new THREE.MeshBasicMaterial({ map: makeTrailTex(), color: new THREE.Color(2.6, 0.2, 0.12), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, fog: false, side: THREE.DoubleSide }),
    halo: new THREE.MeshBasicMaterial({ map: makeGlowTex(), color: new THREE.Color(1.7, 1.62, 1.42), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, side: THREE.FrontSide }),
    tailPool: new THREE.MeshBasicMaterial({ map: makeGlowTex(), color: new THREE.Color(0.15, 0.015, 0.01), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, side: THREE.DoubleSide }),
  },
};
(function buildCarGeos() {
  const G = CAR.geos = {};
  // shell, windows, trims and lamps come from the model; wheel geometry stays here because it spins and steers
  const model = glbGeos(CAR_GLB);
  G.body = model.paint; G.canopy = model.glass; G.dark = model.dark; G.chrome = model.chrome; G.ledF = model.ledF; G.ledR = model.ledR;
  const WSCALE = CAR.wheelR / 0.365, WWID = 0.10 / 0.138; // wheels proportional to the body

  // tyre: rounded lathe profile; v of each point keeps the tread in the 0.33..0.67 band of makeTyreTex. Axis along X, 0.62 m across, 0.20 m wide
  const prof = [[0.248, -0.118, 0], [0.285, -0.134, 0.1], [0.335, -0.135, 0.2], [0.356, -0.124, 0.3], [0.3645, -0.1, 0.36], [0.366, 0, 0.5], [0.3645, 0.1, 0.64], [0.356, 0.124, 0.7], [0.335, 0.135, 0.8], [0.285, 0.134, 0.9], [0.248, 0.118, 1]];
  const lathe = new THREE.LatheGeometry(prof.map((p) => new THREE.Vector2(p[0], p[1])), 32), luv = lathe.attributes.uv;
  for (let i = 0; i < luv.count; i++) luv.setY(i, prof[i % prof.length][2]);
  G.tyre = mergeGeos([{ geo: lathe, matrix: new THREE.Matrix4().makeRotationZ(-Math.PI / 2) }]);
  G.tyre.scale(WWID, WSCALE, WSCALE);
  // rim: dished barrel with a lip, five pairs of tapered spokes, hub with nuts, ventilated brake disc behind
  const rimParts = [
    { geo: new THREE.LatheGeometry([[0.225, -0.1], [0.232, 0.03], [0.243, 0.055], [0.258, 0.06], [0.258, 0.045]].map((p) => new THREE.Vector2(...p)), 32), matrix: new THREE.Matrix4().makeRotationZ(-Math.PI / 2) },
    { geo: new THREE.CylinderGeometry(0.036, 0.052, 0.075, 14), matrix: new THREE.Matrix4().makeRotationZ(-Math.PI / 2) },
    { geo: new THREE.CylinderGeometry(0.195, 0.195, 0.02, 28), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(-0.07, 0, 0) },
    { geo: new THREE.CylinderGeometry(0.09, 0.09, 0.04, 16), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2).setPosition(-0.05, 0, 0) },
  ];
  for (let k = 0; k < 5; k++) {
    const a = (k / 5) * TAU + 0.31, turn = (b) => new THREE.Matrix4().makeRotationX(b);
    for (const d of [-0.17, 0.17]) {
      const sp = new THREE.CylinderGeometry(0.013, 0.021, 0.2, 4, 1); sp.rotateY(Math.PI / 4); sp.scale(1.5, 1, 1);
      rimParts.push({ geo: sp, matrix: turn(a + d).multiply(new THREE.Matrix4().makeTranslation(0.022, 0.142, 0)).multiply(new THREE.Matrix4().makeRotationZ(-0.1)) });
    }
    rimParts.push({ geo: new THREE.CylinderGeometry(0.008, 0.008, 0.02, 6), matrix: turn(a).multiply(new THREE.Matrix4().makeTranslation(0.03, 0.062, 0)).multiply(new THREE.Matrix4().makeRotationZ(Math.PI / 2)) });
  }
  G.rim = mergeGeos(rimParts);
  G.rim.scale(WWID, WSCALE, WSCALE);

  G.caliper = new THREE.BoxGeometry(0.04, 0.105, 0.165);
  // trail: a flat and an upright strip crossed, 1 m long from the lamp (z = 0) backwards
  const strip = (w) => new THREE.PlaneGeometry(w, 1).translate(0, -0.5, 0).rotateX(Math.PI / 2);
  G.trail = mergeGeos([{ geo: strip(0.42), matrix: new THREE.Matrix4() }, { geo: strip(0.2), matrix: new THREE.Matrix4().makeRotationZ(Math.PI / 2) }]);
  G.halo = new THREE.PlaneGeometry(0.5, 0.34);
  G.tailPool = new THREE.PlaneGeometry(1, 1); G.tailPool.rotateX(Math.PI / 2);
  G.beam = new THREE.PlaneGeometry(1, 1); G.beam.rotateX(Math.PI / 2); // local +Y (v=1 far end) → +Z forward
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
  const ledR = new THREE.Mesh(G.ledR, M.ledRear.clone()); // own material: brake lights
  bodyG.add(ledR);
  const skin = bodyG.children.slice(); // everything that crumples in a crash

  // rear plate (Lahore style)
  const plateMat = new THREE.MeshBasicMaterial({ map: makePlateTex(opts.plate || 'LEA 786'), color: new THREE.Color(1.15, 1.15, 1.15), toneMapped: false });
  const pr = new THREE.Mesh(new THREE.PlaneGeometry(0.44, 0.115), plateMat);
  pr.position.set(-2.275, 0.475, 0); pr.rotation.y = -Math.PI / 2;
  bodyG.add(pr);

  // wheels: steering pivot → spin group → lathe tyre + spoked rim (group frame: +Z forward, +X left)
  const wheels = [];
  for (const fz of [CAR.frontAxle, CAR.rearAxle]) {
    for (const fx of [CAR.track, -CAR.track]) {
      const pivot = new THREE.Group();
      pivot.position.set(fx, CAR.wheelR, fz);
      const spin = new THREE.Group();
      const tyre = new THREE.Mesh(G.tyre, M.tyre);
      const rim = new THREE.Mesh(G.rim, M.rim);
      rim.position.x = fx > 0 ? 0.064 : -0.064;
      if (fx < 0) rim.rotation.y = Math.PI; // spokes face outwards, brake disc inwards
      spin.add(tyre, rim);
      pivot.add(spin);
      const cal = new THREE.Mesh(G.caliper, M.caliper);
      cal.position.set(fx > 0 ? 0.052 : -0.052, 0.098, -0.072);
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

  // nitro: red light trails streaming back from the tail lamps (HDR); setFlames stretches them
  let flames = null;
  if (opts.flames) {
    const fm = M.trail.clone(); // own opacity
    flames = [0.58, -0.58].map((fx) => {
      const fl = new THREE.Mesh(G.trail, fm);
      fl.position.set(fx, 0.645, -2.3);
      fl.renderOrder = 5; fl.visible = false;
      group.add(fl);
      return fl;
    });
  }

  // moon shadows: only the parts that shape the silhouette cast
  group.traverse((o) => { if (o.isMesh) o.castShadow = o.geometry === G.body || o.geometry === G.canopy || o.geometry === G.tyre; });

  // ---- night headlights: warm road beam thrown ahead on the asphalt (bloom picks up nearby surfaces)
  const beam = new THREE.Mesh(G.beam, M.beam);
  beam.scale.set(6.2, 1, 13.5);
  beam.position.set(0, 0.09, 4.3 + 6.75);
  beam.renderOrder = 3;
  group.add(beam);
  // headlight halos at the nose (HDR → bloom; visible from the front)
  const halos = [];
  for (const sx of [0.72, -0.72]) {
    const halo = new THREE.Mesh(G.halo, M.halo);
    halo.position.set(sx, 0.44, P.halfLen + 0.03);
    halo.renderOrder = 4;
    group.add(halo); halos.push(halo);
  }
  // faint red tail-light wash on the road just behind the car
  const tailPool = new THREE.Mesh(G.tailPool, M.tailPool.clone());
  tailPool.scale.set(2.2, 1, 3.2);
  tailPool.position.set(0, 0.085, -(P.halfLen + 0.9));
  tailPool.renderOrder = 3;
  group.add(tailPool);

  group.userData = { wheels, flames, profile: P, shadow, beams: [beam], bodyG: bodyPivot, skin, turned: true, ledF, ledR, halos, lamps: 0, halfLen: P.halfLen, halfWid: P.halfWid };
  let glow = 1;
  /* tail lamps: dim while driving, flaring when the driver brakes, amber on a hazard blink */
  const brake = (on, dt, hazard) => {
    if (hazard) { ledR.material.color.setRGB(5, 1.7, 0.08); tailPool.material.color.setRGB(0.3, 0.1, 0.005); return; }
    glow = damp(glow, on ? 1.7 : 0.5, on ? 30 : 9, dt);
    ledR.material.color.copy(M.ledRear.color).multiplyScalar(glow);
    tailPool.material.color.copy(M.tailPool.color).multiplyScalar(glow * glow);
  };
  return { group, P, wheels, flames, bodyG: bodyPivot, brake };
}
