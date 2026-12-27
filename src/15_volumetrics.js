/* =========================================================
   VOLUMETRIC LIGHTING: drifting smog + ray-integrated light volumes
   - VOL.noiseTex: tileable drifting-smog noise shared by the PostFX scattering pass and the light-volume shader
   - VOL.volFrag / VOL.coneMat: smog scattering + light-volume shaders used by PostFX (30_game.js)
   - lamp shafts / underpass beams: one InstancedBufferGeometry of additive light cones drawn on layer 1
   - racer headlight beams: a 2-instance cone geometry parented to each car, on layer 1
   Each cone is integrated analytically along the view ray (exact path length through the cone, clipped at the scene
   depth) so beams glow in the haze, have soft silhouettes and are properly occluded by cars, walls and the road.
   ========================================================= */
function makeFogNoiseTex() {
  // tileable value noise: each channel is a different pair of octaves, so a single sample has some structure
  const N = 128, R = mulberry32(0xf06), data = new Uint8Array(N * N * 4);
  const layer = (cells) => {
    const g = new Float32Array(cells * cells);
    for (let i = 0; i < g.length; i++) g[i] = R();
    const out = new Float32Array(N * N), at = (i, j) => g[(((j % cells) + cells) % cells) * cells + (((i % cells) + cells) % cells)];
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
      const fx = x / N * cells, fy = y / N * cells, x0 = Math.floor(fx), y0 = Math.floor(fy), tx = fx - x0, ty = fy - y0;
      const sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty);
      const a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * sx, b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * sx;
      out[y * N + x] = a + (b - a) * sy;
    }
    return out;
  };
  const a = layer(4), b = layer(8), c = layer(16), d = layer(32);
  for (let i = 0; i < N * N; i++) {
    data[i * 4] = Math.round(255 * clamp(a[i] * 0.62 + b[i] * 0.38, 0, 1));
    data[i * 4 + 1] = Math.round(255 * clamp(b[i] * 0.6 + c[i] * 0.4, 0, 1));
    data[i * 4 + 2] = Math.round(255 * clamp(c[i] * 0.55 + d[i] * 0.45, 0, 1));
    data[i * 4 + 3] = 255;
  }
  const t = new THREE.DataTexture(data, N, N, THREE.RGBAFormat);
  t.wrapS = t.wrapT = THREE.RepeatWrapping; t.minFilter = t.magFilter = THREE.LinearFilter;
  t.encoding = THREE.LinearEncoding; t.needsUpdate = true;
  return t;
}

const VOL = (() => {
  const MAX_LIGHTS = 16;
  const noiseTex = makeFogNoiseTex();
  const blackTex = new THREE.DataTexture(new Uint8Array([0, 0, 0, 255]), 1, 1);
  blackTex.needsUpdate = true;

  /* ---------- screen-space smog scattering (half-res, analytic in-scattering of every fog light along the view ray) ---------- */
  const volFrag = `
    varying vec2 vUv;
    uniform sampler2D tDepth, tFogNoise;
    uniform mat4 uInvProj, uCamWorld;
    uniform vec3 uCamPos;
    uniform float uNear, uFar, uTime, uDensity, uMaxDist, uAmbient;
    uniform int uLCount;
    uniform vec3 uLCol[${MAX_LIGHTS}];
    uniform vec4 uLPos[${MAX_LIGHTS}];
    uniform float uLRange[${MAX_LIGHTS}];

    float linDepth(float d) { float z = d * 2.0 - 1.0; return (2.0 * uNear * uFar) / (uFar + uNear - z * (uFar - uNear)); }

    void main() {
      float d = texture2D(tDepth, vUv).x;
      vec4 vp = uInvProj * vec4(vUv * 2.0 - 1.0, 1.0, 1.0);
      vec3 dv = normalize(vp.xyz / vp.w);
      vec3 rd = normalize((uCamWorld * vec4(dv, 0.0)).xyz);
      float dist = linDepth(d) / max(-dv.z, 1e-4);
      float T = min(dist, uMaxDist); // smog only scatters between the camera and the first solid surface

      // ambient smog: thick near the street, lit from below by the city, drifting slowly
      vec3 pm = uCamPos + rd * (T * 0.5);
      float hgt = exp(-max(pm.y, 0.0) / 14.0);
      float na = texture2D(tFogNoise, pm.xz * 0.021 + vec2(uTime * 0.0055, uTime * 0.004) + pm.y * vec2(0.011, -0.007)).r;
      float nb = texture2D(tFogNoise, pm.xz * 0.057 + vec2(-uTime * 0.008, uTime * 0.006) + pm.y * 0.02).g;
      vec3 amb = vec3(0.0088, 0.0066, 0.0046) * uAmbient * (0.45 + 0.72 * na + 0.36 * nb) * hgt * (1.0 - exp(-T * 0.016));

      // in-scattering from every street lamp / neon sign / billboard near the car:
      // integral of 1/(|o + t*d - L|^2 + soft) dt over [0, T], closed form
      vec3 lit = vec3(0.0);
      for (int i = 0; i < ${MAX_LIGHTS}; i++) {
        if (i >= uLCount) break;
        vec3 lp = uLPos[i].xyz;
        float soft = uLPos[i].w;
        vec3 w = uCamPos - lp;
        float b = dot(w, rd);
        float c = dot(w, w);
        float h = sqrt(max(c - b * b, 0.0) + soft);
        float I = (atan((T + b) / h) - atan(b / h)) / h;
        // wispy density at the point of the ray closest to the light
        vec3 pc = uCamPos + rd * clamp(-b, 0.0, T);
        float n = texture2D(tFogNoise, pc.xz * 0.043 + pc.y * vec2(0.028, -0.019) + vec2(uTime * 0.012, uTime * 0.0075)).r;
        n += 0.5 * texture2D(tFogNoise, pc.zx * 0.11 + pc.y * 0.05 + vec2(-uTime * 0.019, uTime * 0.013)).g;
        float range = uLRange[i], dl = sqrt(max(c, 0.0));
        float win = 1.0 - smoothstep(range * 0.45, range, dl); // art-directed reach: keeps the halos near the lights instead of veiling the whole city
        lit += uLCol[i] * (I * (0.55 + 0.9 * n) * win);
      }
      gl_FragColor = vec4(amb + lit * uDensity, 1.0);
    }`;

  /* ---------- light volumes: exact ray-cone path length, clipped at the scene depth ---------- */
  const coneVert = `
    attribute vec3 iApex;
    attribute vec3 iAxis;
    attribute vec3 iColor;
    attribute vec4 iParams; // x = length, y = tan(half angle), z = density, w = fade exponent
    varying vec3 vWorld, vApex, vAxis, vColor;
    varying vec4 vParams;
    void main() {
      float t = position.z, L = iParams.x, tanA = iParams.y;
      vec3 ax = normalize(iAxis);
      vec3 up = abs(ax.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
      vec3 tx = normalize(cross(up, ax));
      vec3 ty = cross(ax, tx);
      // proxy cone (unit cone along +Z) grown to the real light volume, slightly inflated so the silhouette never clips
      vec3 local = iApex + ax * (t * L) + (tx * position.x + ty * position.y) * (L * tanA * 1.035);
      vec3 wp = (modelMatrix * vec4(local, 1.0)).xyz;
      vec3 wax = normalize((modelMatrix * vec4(ax, 0.0)).xyz);
      vWorld = wp; vApex = (modelMatrix * vec4(iApex, 1.0)).xyz; vAxis = wax; vColor = iColor; vParams = iParams;
      gl_Position = projectionMatrix * viewMatrix * vec4(wp, 1.0);
    }`;
  const coneFrag = `
    varying vec3 vWorld, vApex, vAxis, vColor;
    varying vec4 vParams;
    uniform sampler2D tDepth, tFogNoise;
    uniform vec2 uRes;
    uniform float uNear, uFar, uTime, uDepthOn, uConeGain;
    uniform vec3 uCamFwd;

    void main() {
      vec3 ro = cameraPosition;
      vec3 rd = normalize(vWorld - ro);
      float T = 1e5;
      if (uDepthOn > 0.5) { // stop the ray at the first solid surface (soft occlusion by cars, walls and the road)
        float d = texture2D(tDepth, gl_FragCoord.xy / uRes).x;
        if (d < 0.99999) {
          float z = d * 2.0 - 1.0;
          T = ((2.0 * uNear * uFar) / (uFar + uNear - z * (uFar - uNear))) / max(dot(rd, uCamFwd), 1e-4);
        }
      }
      vec3 ax = vAxis, apex = vApex;
      float L = vParams.x, tanA = vParams.y, dens = vParams.z, fade = vParams.w;
      float sec2 = 1.0 + tanA * tanA;
      vec3 w = ro - apex;
      float b = dot(rd, ax), wd = dot(w, ax), wv = dot(w, rd), w2 = dot(w, w);
      // axial slab t in [0, L]
      float lo = 0.0, hi = T;
      if (abs(b) > 1e-5) { float s1 = -wd / b, s2 = (L - wd) / b; lo = max(lo, min(s1, s2)); hi = min(hi, max(s1, s2)); }
      else if (wd < 0.0 || wd > L) discard;
      if (hi <= lo) discard;
      // |w + s*rd|^2 - sec2*(wd + s*b)^2 = A s^2 + B s + C <= 0
      float A = 1.0 - sec2 * b * b, B = 2.0 * (wv - sec2 * wd * b), C = w2 - sec2 * wd * wd;
      float total = 0.0, mid = 0.0;
      if (abs(A) < 1e-5) {
        float sCut = -C / (abs(B) > 1e-6 ? B : 1e-6);
        float a0 = lo, a1 = hi;
        if (B > 0.0) a1 = min(a1, sCut); else a0 = max(a0, sCut);
        if (a1 > a0) { total = a1 - a0; mid = 0.5 * (a0 + a1); }
      } else {
        float disc = B * B - 4.0 * A * C;
        if (A > 0.0) {
          if (disc > 0.0) {
            float sq = sqrt(disc), r0 = (-B - sq) / (2.0 * A), r1 = (-B + sq) / (2.0 * A);
            float a0 = max(lo, r0), a1 = min(hi, r1);
            if (a1 > a0) { total = a1 - a0; mid = 0.5 * (a0 + a1); }
          }
        } else if (disc <= 0.0) { // ray runs inside the cone's opening
          total = hi - lo; mid = 0.5 * (lo + hi);
        } else {
          float sq = sqrt(disc), rA = (-B + sq) / (2.0 * A), rB = (-B - sq) / (2.0 * A); // rA <= rB, inside is outside [rA, rB]
          float a0 = lo, a1 = min(hi, rA);
          if (a1 > a0) { total += a1 - a0; mid += 0.5 * (a0 + a1) * (a1 - a0); }
          float c0 = max(lo, rB), c1 = hi;
          if (c1 > c0) { total += c1 - c0; mid += 0.5 * (c0 + c1) * (c1 - c0); }
          if (total > 0.0) mid /= total;
        }
      }
      if (total <= 0.001) discard;
      float tMid = clamp(dot(ro + rd * mid - apex, ax) / L, 0.0, 1.0);
      float axial = pow(1.0 - tMid, fade) * smoothstep(0.0, 0.08, tMid);
      vec3 pm = ro + rd * mid;
      float n1 = texture2D(tFogNoise, pm.xz * 0.07 + pm.y * vec2(0.04, -0.03) + vec2(uTime * 0.016, uTime * 0.011)).r;
      float n2 = texture2D(tFogNoise, pm.zx * 0.17 + pm.y * vec2(-0.03, 0.05) + vec2(-uTime * 0.024, uTime * 0.018)).g;
      float smoke = 0.42 + 0.85 * n1 + 0.45 * n2;
      float opacity = 1.0 - exp(-dens * total * axial * smoke);
      gl_FragColor = vec4(vColor * uConeGain, opacity); // additive: src.rgb * src.a
    }`;

  /* ---------- light-volume geometry: unit cone along +Z (apex at z=0, base radius 1 at z=1) with per-instance data ---------- */
  const unitCone = new THREE.ConeGeometry(1, 1, 22, 1, true).rotateX(-Math.PI / 2).translate(0, 0, 0.5);
  function coneGeometry(items) {
    // items: { x, y, z, dx, dy, dz, len, tanA, r, g, b, density, fade } (apex / axis in the mesh's local space)
    const n = items.length, g = new THREE.InstancedBufferGeometry();
    g.setAttribute('position', unitCone.attributes.position);
    g.setIndex(unitCone.index);
    const apex = new Float32Array(n * 3), axis = new Float32Array(n * 3), color = new Float32Array(n * 3), params = new Float32Array(n * 4);
    items.forEach((it, i) => {
      apex[i * 3] = it.x; apex[i * 3 + 1] = it.y; apex[i * 3 + 2] = it.z;
      const l = Math.hypot(it.dx, it.dy, it.dz) || 1; axis[i * 3] = it.dx / l; axis[i * 3 + 1] = it.dy / l; axis[i * 3 + 2] = it.dz / l;
      color[i * 3] = it.r; color[i * 3 + 1] = it.g; color[i * 3 + 2] = it.b;
      params[i * 4] = it.len; params[i * 4 + 1] = it.tanA; params[i * 4 + 2] = it.density; params[i * 4 + 3] = it.fade;
    });
    g.setAttribute('iApex', new THREE.InstancedBufferAttribute(apex, 3));
    g.setAttribute('iAxis', new THREE.InstancedBufferAttribute(axis, 3));
    g.setAttribute('iColor', new THREE.InstancedBufferAttribute(color, 3));
    g.setAttribute('iParams', new THREE.InstancedBufferAttribute(params, 4));
    g.instanceCount = n;
    return g;
  }

  const coneMat = new THREE.ShaderMaterial({
    uniforms: {
      tDepth: { value: null }, tFogNoise: { value: noiseTex }, uRes: { value: new THREE.Vector2(1, 1) },
      uNear: { value: 0.3 }, uFar: { value: 4200 }, uTime: { value: 0 }, uDepthOn: { value: 0 }, uConeGain: { value: 1 },
      uCamFwd: { value: new THREE.Vector3(0, 0, -1) },
    },
    vertexShader: coneVert, fragmentShader: coneFrag,
    transparent: true, blending: THREE.AdditiveBlending, depthTest: false, depthWrite: false, side: THREE.FrontSide, toneMapped: false,
  });

  /* ---------- racer headlight beams: two narrow cones (one per headlamp) in the car's local frame ---------- */
  function headlightBeamGeometry(halfLen) {
    const z = halfLen + 0.02, L = 21;
    const beam = { y: 0.44, dx: 0, dy: -0.035, dz: 1, len: L, tanA: 0.15, r: 1.0, g: 0.84, b: 0.62, density: 0.03, fade: 1.0 };
    return coneGeometry([{ ...beam, x: 0.72, z }, { ...beam, x: -0.72, z }]);
  }

  /* ---------- lamp / underpass / flyover shafts: one instanced mesh in the world, drawn on layer 1 only ---------- */
  let shaftMesh = null, shaftCount = 0;
  function addShafts(scene, shafts) {
    if (shaftMesh) { scene.remove(shaftMesh); shaftMesh.geometry.dispose(); shaftMesh = null; }
    shaftCount = shafts.length;
    if (!shaftCount) return null;
    shaftMesh = new THREE.Mesh(coneGeometry(shafts), coneMat);
    shaftMesh.frustumCulled = false; shaftMesh.matrixAutoUpdate = false; shaftMesh.layers.set(1); shaftMesh.renderOrder = 3;
    shaftMesh.name = 'volumetricShafts';
    scene.add(shaftMesh);
    return shaftMesh;
  }

  /* ---------- fog-light selection: the most important lamps / signs / billboards around the camera every frame ---------- */
  const lightPos = new Float32Array(MAX_LIGHTS * 4), lightCol = new Float32Array(MAX_LIGHTS * 3), lightRange = new Float32Array(MAX_LIGHTS);
  const _cand = [];
  function collectLights(cam, list, extra) {
    _cand.length = 0;
    const scan = (arr) => {
      if (!arr) return;
      for (let i = 0; i < arr.length; i++) {
        const l = arr[i], dx = l.x - cam.x, dy = l.y - cam.y, dz = l.z - cam.z, d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > 160 * 160) continue;
        _cand.push({ l, score: l.power / (d2 + 16) });
      }
    };
    scan(list); scan(extra);
    _cand.sort((a, b) => b.score - a.score);
    const n = Math.min(MAX_LIGHTS, _cand.length);
    for (let i = 0; i < n; i++) {
      const l = _cand[i].l, soft = l.soft || 0.5;
      lightPos[i * 4] = l.x; lightPos[i * 4 + 1] = l.y; lightPos[i * 4 + 2] = l.z; lightPos[i * 4 + 3] = soft * soft;
      lightCol[i * 3] = l.r * l.power; lightCol[i * 3 + 1] = l.g * l.power; lightCol[i * 3 + 2] = l.b * l.power;
      lightRange[i] = l.range || (46 + soft * 10);
    }
    return n;
  }

  /* ---------- per-frame view uniforms for the light-volume pass ---------- */
  const _fwd = new THREE.Vector3();
  function updateConeView(camera, depthTex, w, h, time, depthOn) {
    const u = coneMat.uniforms;
    u.tDepth.value = depthTex; u.tFogNoise.value = noiseTex; u.uRes.value.set(w, h);
    u.uNear.value = camera.near; u.uFar.value = camera.far; u.uTime.value = time % 1000;
    u.uDepthOn.value = depthOn ? 1 : 0; u.uConeGain.value = 1;
    camera.getWorldDirection(_fwd); u.uCamFwd.value.copy(_fwd);
  }

  return { MAX_LIGHTS, noiseTex, blackTex, volFrag, coneMat, headlightBeamGeometry, addShafts, collectLights, lightPos, lightCol, lightRange, updateConeView, getShaftCount: () => shaftCount };
})();
