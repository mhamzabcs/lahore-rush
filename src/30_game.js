/* =========================================================
   GAME: renderer, entities, physics, AI, race flow
   ========================================================= */
const canvas = $('gl');
let renderScale = 1; // reduced automatically on slow phones (see frame() in 50_boot.js)
const DPR_CAP = IS_MOBILE ? 1.6 : 2;
const renderer = new THREE.WebGLRenderer({ canvas, antialias: !IS_MOBILE, powerPreference: 'high-performance' });
renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, DPR_CAP) * renderScale);
renderer.setSize(innerWidth, innerHeight, false);
renderer.outputEncoding = THREE.sRGBEncoding;
renderer.toneMapping = THREE.ACESFilmicToneMapping;
renderer.toneMappingExposure = 1.15;
// phones skip the real-time shadow pass completely (vehicle contact blobs still ground everything)
renderer.shadowMap.enabled = !IS_MOBILE;
renderer.shadowMap.type = IS_MOBILE ? THREE.BasicShadowMap : THREE.PCFSoftShadowMap;

const scene = new THREE.Scene();
const FOG_COLOR = 0x574a3e; // smog lit by street lamps, matched to the sky just above the horizon
scene.fog = new THREE.Fog(FOG_COLOR, 15, 520);
const camera = new THREE.PerspectiveCamera(62, innerWidth / innerHeight, 0.3, 4200);

/* =========================================================
   POST-FX: custom HDR bloom (bright-pass → 3 widening separable gaussian blurs at 1/4 res → composite with sRGB encode)
   ========================================================= */
const PostFX = (() => {
  let rtScene = null, rtA = null, rtB = null, rtRefl = null, rtReflB = null, rtVol = null, rtCone = null, rtComp = null, postScene = null, postCam = null, quad = null;
  let mBright = null, mBlur = null, mComp = null, mVol = null;
  let hdr = false, ok = false, bloomDiv = IS_MOBILE ? 6 : 4, volOK = false, gradeOK = false;
  const THRESHOLD = 0.92, STRENGTH = 0.95, CLIP_BIAS = 0.003, REFL_BLUR = 2.2;
  const VOL_DENSITY = 0.019, VOL_AMBIENT = 1.0, VOL_MAX_DIST = 130; // smog in-scattering gain / ground haze / scattering reach (m)
  // virtual camera for the wet road's mirror pass (reflected across the tangent road plane) and its scratch
  const vCam = new THREE.PerspectiveCamera(), _cp = new THREE.Vector3(), _cf = new THREE.Vector3(), _cu = new THREE.Vector3();
  const _rot = new THREE.Matrix4(), _plane = new THREE.Plane(), _clip = new THREE.Vector4(), _q = new THREE.Vector4(), _tm = new THREE.Matrix4(), _vis = [];
  const vert = `varying vec2 vUv; void main(){ vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }`;
  const brightFrag = `
    varying vec2 vUv; uniform sampler2D tSrc; uniform float threshold;
    void main(){
      vec3 c = texture2D(tSrc, vUv).rgb;
      float l = max(c.r, max(c.g, c.b));
      float m = smoothstep(threshold, threshold + 0.5, l);
      gl_FragColor = vec4(c * m, 1.0);
    }`;
  const blurFrag = `
    varying vec2 vUv; uniform sampler2D tSrc; uniform vec2 dir;
    void main(){
      vec3 s = texture2D(tSrc, vUv).rgb * 0.2270270270;
      s += texture2D(tSrc, vUv + dir * 1.3846153846).rgb * 0.3162162162;
      s += texture2D(tSrc, vUv - dir * 1.3846153846).rgb * 0.3162162162;
      s += texture2D(tSrc, vUv + dir * 3.2307692308).rgb * 0.0702702703;
      s += texture2D(tSrc, vUv - dir * 3.2307692308).rgb * 0.0702702703;
      gl_FragColor = vec4(s, 1.0);
    }`;
  const compFrag = `
    varying vec2 vUv; uniform sampler2D tScene, tBloom, tVol, tCone; uniform float strength, rush, burst, aspect, time, linearOut;
    vec3 toSRGB(vec3 c){ return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(0.4166667)) - 0.055, step(vec3(0.0031308), c)); }
    void main(){
      vec2 q = vUv - 0.5;
      vec3 c = texture2D(tScene, vUv).rgb;
      if (rush > 0.01) { // speed: the edges streak away from the vanishing point, the car and the road ahead stay sharp
        vec2 w = vUv - vec2(0.5, 0.52);
        float r = length(w) * (1.0 - 0.35 * smoothstep(0.0, 0.2, -w.y) * (1.0 - smoothstep(0.12, 0.3, abs(w.x)))); // the car sits below the vanishing point
        vec2 dv = w * smoothstep(0.2, 0.6, r) * rush * 0.17;
        float j = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453);
        vec3 a = vec3(0.0);
        for (int k = 0; k < ${IS_MOBILE ? 4 : 8}; k++) a += min(texture2D(tScene, vUv - dv * (float(k) + j) * ${IS_MOBILE ? '0.25' : '0.125'}).rgb, vec3(4.0));
        c = mix(c, a * ${IS_MOBILE ? '0.25' : '0.125'}, smoothstep(0.22, 0.32, r));
      }
      c += texture2D(tBloom, vUv).rgb * strength;
      c += texture2D(tVol, vUv).rgb + texture2D(tCone, vUv).rgb; // volumetric smog scattering + ray-integrated light volumes
      if (burst > 0.01) { // short anime-style burst: crisp cyan-white radial lines rush outward from the vanishing point on nitro engage / pull-out
        vec2 bw = (vUv - vec2(0.5, 0.52)) * vec2(aspect, 1.0);
        float br = length(bw);
        float ang = atan(bw.y, bw.x);
        float cells = 58.0;
        float ct = ang * cells / 6.28318530718;
        float ci = floor(ct);
        float h1 = fract(sin(ci * 127.1 + 3.17) * 43758.5453);
        float h2 = fract(sin(ci * 311.7 + 71.3) * 24634.6345);
        float cf = abs(fract(ct) - 0.5);
        float line = smoothstep(0.105, 0.02, cf) * step(0.6, h1);
        float flow = fract(br * (1.1 + h2 * 1.8) - time * (2.6 + h1 * 2.4) + h2 * 8.0);
        float dash = smoothstep(0.02, 0.14, flow) * (1.0 - smoothstep(0.52, 0.86, flow));
        float win = smoothstep(0.32, 0.56, br) * (1.0 - smoothstep(1.02, 1.3, br));
        c += vec3(0.62, 0.88, 1.0) * (line * dash * win * burst * (0.5 + 0.5 * h2) * 0.85);
      }
      c *= 1.0 - 0.55 * dot(q, q) * smoothstep(0.1, 0.5, dot(q, q)) * 2.0; // soft vignette
      if (linearOut > 0.5) {
        // graded path: hand the unclamped display-linear composite to the grading pass (ColorGrade encodes to sRGB once)
        gl_FragColor = vec4(max(c, vec3(0.0)), 1.0);
      } else {
        // Original (bypass): the untouched legacy look — slightly drained colour, cool shadows, warm lights, film grain, then sRGB encode
        float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
        c = mix(vec3(l), c, mix(0.86, 1.08, smoothstep(0.3, 0.9, l))) * mix(vec3(0.97, 1.0, 1.04), vec3(1.03, 1.0, 0.96), smoothstep(0.02, 0.45, l));
        c = clamp(c, vec3(0.0), vec3(1.0));
        gl_FragColor = vec4(toSRGB(c) + (fract(sin(dot(gl_FragCoord.xy, vec2(39.34, 11.135)) + time) * 43758.5453) - 0.5) * 0.028, 1.0);
      }
    }`;
  function makeTargets(w, h) {
    if (rtScene) { if (rtScene.depthTexture) rtScene.depthTexture.dispose(); rtScene.dispose(); rtA.dispose(); rtB.dispose(); }
    if (rtRefl) { rtRefl.dispose(); rtReflB.dispose(); rtRefl = rtReflB = null; }
    if (rtVol) { rtVol.dispose(); rtVol = null; }
    if (rtCone) { rtCone.dispose(); rtCone = null; }
    if (rtComp) { rtComp.dispose(); rtComp = null; }
    const bw = Math.max(64, Math.round(w / bloomDiv)), bh = Math.max(64, Math.round(h / bloomDiv));
    const base = { minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter, format: THREE.RGBAFormat, stencilBuffer: false };
    hdr = renderer.capabilities.isWebGL2 && (renderer.extensions.has('EXT_color_buffer_float') || renderer.extensions.has('EXT_color_buffer_half_float'));
    const type = hdr ? THREE.HalfFloatType : THREE.UnsignedByteType;
    const webgl2 = renderer.capabilities.isWebGL2;
    // phones skip the heavy smog-scattering + light-cone passes, the planar wet-road mirror and MSAA
    volOK = webgl2 && hdr && !IS_MOBILE; // depth texture + float targets: the volumetric passes need WebGL2
    const sceneOpts = Object.assign({}, base, { type, depthBuffer: true, samples: webgl2 && !IS_MOBILE ? 2 : 0 });
    if (volOK) { // scene depth for the smog scattering pass and the light volumes' occlusion clip
      const dt = new THREE.DepthTexture(w, h);
      dt.type = THREE.UnsignedIntType; dt.minFilter = dt.magFilter = THREE.NearestFilter;
      sceneOpts.depthTexture = dt;
    }
    rtScene = new THREE.WebGLRenderTarget(w, h, sceneOpts);
    rtA = new THREE.WebGLRenderTarget(bw, bh, Object.assign({}, base, { type, depthBuffer: false }));
    rtB = new THREE.WebGLRenderTarget(bw, bh, Object.assign({}, base, { type, depthBuffer: false }));
    // full-res linear composite target for the grading pass (half-float keeps dark-gradient precision and highlight headroom for the rolloff)
    rtComp = new THREE.WebGLRenderTarget(w, h, Object.assign({}, base, { type, depthBuffer: false, stencilBuffer: false }));
    if (volOK) {
      rtVol = new THREE.WebGLRenderTarget(Math.max(64, w >> 1), Math.max(64, h >> 1), Object.assign({}, base, { type, depthBuffer: false, stencilBuffer: false }));
      rtCone = new THREE.WebGLRenderTarget(w, h, Object.assign({}, base, { type, depthBuffer: false, stencilBuffer: false }));
    }
    // half-res mirror target for the wet road; needs WebGL2 + a float colour buffer, otherwise the road keeps the previous-frame bloom reflection
    let refl = null;
    if (renderer.capabilities.isWebGL2 && hdr && !IS_MOBILE) {
      try {
        const rw = Math.max(64, w >> 1), rh = Math.max(64, h >> 1);
        rtRefl = new THREE.WebGLRenderTarget(rw, rh, Object.assign({}, base, { type, depthBuffer: true }));
        rtReflB = new THREE.WebGLRenderTarget(rw, rh, Object.assign({}, base, { type, depthBuffer: false }));
        refl = rtRefl;
      } catch (err) {
        console.warn('Planar reflection target failed, wet road uses the bloom fallback', err);
        if (rtRefl) rtRefl.dispose(); if (rtReflB) rtReflB.dispose(); rtRefl = rtReflB = null;
      }
    }
    if (mBright) mBright.uniforms.threshold.value = hdr ? THRESHOLD : 0.6;
    world.wet.planar.value = refl ? 1 : 0;
  }
  function init() {
    try {
      postCam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
      postScene = new THREE.Scene();
      mBright = new THREE.ShaderMaterial({ uniforms: { tSrc: { value: null }, threshold: { value: THRESHOLD } }, vertexShader: vert, fragmentShader: brightFrag, depthTest: false, depthWrite: false });
      mBlur = new THREE.ShaderMaterial({ uniforms: { tSrc: { value: null }, dir: { value: new THREE.Vector2() } }, vertexShader: vert, fragmentShader: blurFrag, depthTest: false, depthWrite: false });
      mComp = new THREE.ShaderMaterial({ uniforms: { tScene: { value: null }, tBloom: { value: null }, tVol: { value: VOL.blackTex }, tCone: { value: VOL.blackTex }, strength: { value: STRENGTH }, rush: { value: 0 }, burst: { value: 0 }, aspect: { value: 1 }, time: { value: 0 }, linearOut: { value: 0 } }, vertexShader: vert, fragmentShader: compFrag, depthTest: false, depthWrite: false });
      // half-res smog scattering: analytic in-scattering of the nearby lamps / signs / billboards along each view ray
      mVol = new THREE.ShaderMaterial({
        uniforms: {
          tDepth: { value: null }, tFogNoise: { value: VOL.noiseTex }, uInvProj: { value: new THREE.Matrix4() }, uCamWorld: { value: new THREE.Matrix4() },
          uCamPos: { value: new THREE.Vector3() }, uNear: { value: 0.3 }, uFar: { value: 4200 }, uTime: { value: 0 },
          uDensity: { value: VOL_DENSITY }, uAmbient: { value: VOL_AMBIENT }, uMaxDist: { value: VOL_MAX_DIST },
          uLCount: { value: 0 }, uLPos: { value: VOL.lightPos }, uLCol: { value: VOL.lightCol }, uLRange: { value: VOL.lightRange },
        },
        vertexShader: vert, fragmentShader: VOL.volFrag, depthTest: false, depthWrite: false,
      });
      quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), mComp);
      quad.frustumCulled = false;
      postScene.add(quad);
      resize();
      try { ColorGrade.init(); gradeOK = !!ColorGrade.material; } catch (err) { console.warn('Color grade init failed, using the original composite', err); gradeOK = false; }
      if (GRADE_DEV) { try { ColorGrade.initDevPanel(); } catch (err) { console.warn('Grade dev panel failed', err); } }
      ok = true;
    } catch (err) { console.warn('PostFX init failed, falling back to direct rendering', err); ok = false; }
  }
  function resize() {
    if (!postCam) return;
    const size = renderer.getDrawingBufferSize(new THREE.Vector2());
    makeTargets(Math.max(2, size.x), Math.max(2, size.y));
  }
  /* mirror plane = tangent plane of the road under the player: height from heightAt(s), tilted by the grade along the heading.
     Following the player keeps the mirror exact on flat road, the flyover/bridge ramps and the underpass floor. */
  function syncPlane() {
    const wet = world.wet, s = clamp(P.s, 0, route.L), g = gradeAt(s), a = roadAngle(s);
    wet.planeP.value.set(P.x, heightAt(s), P.z);
    wet.planeN.value.set(-g * Math.sin(a), 1, -g * Math.cos(a)).normalize();
  }
  /* planar mirror for the wet road: render the city from the camera reflected across wet.planeP / wet.planeN into rtRefl,
     clip everything behind the mirror with an oblique near plane, blur it so the road reads soft smeared streaks, and hand
     the shader the texture matrix. Runs before the main scene render, with the shadow map updated once for both passes. */
  function mirrorPass() {
    const wet = world.wet, pn = wet.planeN.value, pp = wet.planeP.value;
    _cp.setFromMatrixPosition(camera.matrixWorld);
    _rot.extractRotation(camera.matrixWorld);
    _cf.set(0, 0, -1).applyMatrix4(_rot).add(_cp); // world point the camera looks at
    _cu.set(0, 1, 0).applyMatrix4(_rot);           // camera up
    _cu.addScaledVector(pn, -2 * _cu.dot(pn));     // reflect a direction across the plane
    _cp.addScaledVector(pn, -2 * ((_cp.x - pp.x) * pn.x + (_cp.y - pp.y) * pn.y + (_cp.z - pp.z) * pn.z));
    _cf.addScaledVector(pn, -2 * ((_cf.x - pp.x) * pn.x + (_cf.y - pp.y) * pn.y + (_cf.z - pp.z) * pn.z));
    vCam.position.copy(_cp);
    vCam.up.copy(_cu);
    vCam.lookAt(_cf);
    vCam.near = camera.near; vCam.far = camera.far; vCam.layers.mask = camera.layers.mask;
    vCam.updateMatrixWorld();
    vCam.projectionMatrix.copy(camera.projectionMatrix);
    _plane.setFromNormalAndCoplanarPoint(pn, pp).applyMatrix4(vCam.matrixWorldInverse);
    _clip.set(_plane.normal.x, _plane.normal.y, _plane.normal.z, _plane.constant);
    const e = vCam.projectionMatrix.elements;
    _q.set((Math.sign(_clip.x) + e[8]) / e[0], (Math.sign(_clip.y) + e[9]) / e[5], -1, (1 + e[10]) / e[14]);
    _clip.multiplyScalar(2 / _clip.dot(_q));
    e[2] = _clip.x; e[6] = _clip.y; e[10] = _clip.z + 1 - CLIP_BIAS; e[14] = _clip.w;
    vCam.projectionMatrixInverse.copy(vCam.projectionMatrix).invert();
    _tm.set(0.5, 0, 0, 0.5, 0, 0.5, 0, 0.5, 0, 0, 0.5, 0.5, 0, 0, 0, 1).multiply(vCam.projectionMatrix).multiply(vCam.matrixWorldInverse);
    wet.reflVP.value.copy(_tm);
    const skip = wet.skip;
    for (let i = 0; i < skip.length; i++) { _vis[i] = skip[i].visible; skip[i].visible = false; }
    try { renderer.setRenderTarget(rtRefl); renderer.render(scene, vCam); }
    finally { for (let i = 0; i < skip.length; i++) skip[i].visible = _vis[i]; }
    quad.material = mBlur;
    mBlur.uniforms.tSrc.value = rtRefl.texture; mBlur.uniforms.dir.value.set(REFL_BLUR / rtRefl.width, 0);
    renderer.setRenderTarget(rtReflB); renderer.render(postScene, postCam);
    mBlur.uniforms.tSrc.value = rtReflB.texture; mBlur.uniforms.dir.value.set(0, REFL_BLUR / rtRefl.height);
    renderer.setRenderTarget(rtRefl); renderer.render(postScene, postCam);
  }
  function render() {
    world.wet.time.value = performance.now() * 0.001; // drives rain ripples / shimmer on damp surfaces (see world.wet.setWeather)
    if (!ok) { renderer.setRenderTarget(null); renderer.render(scene, camera); return; }
    camera.updateMatrixWorld();
    const wet = world.wet, sm = renderer.shadowMap, auto = sm.autoUpdate;
    let planar = false;
    syncPlane();
    const pn = wet.planeN.value, pp = wet.planeP.value;
    const abovePlane = (camera.position.x - pp.x) * pn.x + (camera.position.y - pp.y) * pn.y + (camera.position.z - pp.z) * pn.z;
    if (rtRefl && wet.planar.value > 0.5 && abovePlane > 0.05) {
      sm.autoUpdate = false; sm.needsUpdate = true; // sun shadow map once per frame: the mirror pass builds it, the main pass reuses it
      try { mirrorPass(); planar = true; }
      catch (err) { console.warn('Planar reflection pass failed, wet road uses the bloom fallback', err); rtRefl.dispose(); if (rtReflB) rtReflB.dispose(); rtRefl = rtReflB = null; wet.planar.value = 0; sm.needsUpdate = true; }
    }
    wet.bloomVP.value.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse);
    wet.tBloom.value = rtA.texture; // previous frame's blurred glow, read by the fallback path (no planar target, camera behind the mirror plane, or when the pass fails)
    if (planar) { wet.uPlanar.value = 1; wet.tRefl.value = rtRefl.texture; }
    else { wet.uPlanar.value = 0; wet.tRefl.value = rtA.texture; wet.reflVP.value.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse); }
    try {
      renderer.setRenderTarget(rtScene);
      renderer.render(scene, camera);
    } finally { sm.autoUpdate = auto; }
    const vol = volOK && rtVol && rtCone;
    if (vol) {
      // 1) half-res smog scattering: analytic in-scattering from the nearest lamps / signs / billboards + drifting ground haze
      const vu = mVol.uniforms;
      vu.tDepth.value = rtScene.depthTexture;
      vu.uInvProj.value.copy(camera.projectionMatrixInverse);
      vu.uCamWorld.value.copy(camera.matrixWorld);
      vu.uCamPos.value.setFromMatrixPosition(camera.matrixWorld);
      vu.uNear.value = camera.near; vu.uFar.value = camera.far;
      vu.uTime.value = wet.time.value % 1000;
      vu.uLCount.value = VOL.collectLights(vu.uCamPos.value, world.fogLights, racerFogLights());
      quad.material = mVol;
      renderer.setRenderTarget(rtVol); renderer.render(postScene, postCam);
      // 2) additive light volumes (lamp shafts, headlight beams): layer 1 only, occluded analytically with the scene depth
      VOL.updateConeView(camera, rtScene.depthTexture, rtScene.width, rtScene.height, wet.time.value, true);
      sm.autoUpdate = false; sm.needsUpdate = false;
      try {
        renderer.setRenderTarget(rtCone);
        camera.layers.set(1);
        renderer.render(scene, camera);
      } finally { camera.layers.set(0); sm.autoUpdate = auto; }
    }
    mComp.uniforms.time.value = performance.now() * 0.001 % 10;
    mComp.uniforms.rush.value = race.state === 'TITLE' ? 0 : P.rush;
    mComp.uniforms.burst.value = race.state === 'TITLE' ? 0 : (P.lineBurst || 0);
    mComp.uniforms.aspect.value = rtScene.width / rtScene.height;
    quad.material = mBright; mBright.uniforms.tSrc.value = rtScene.texture;
    renderer.setRenderTarget(rtA); renderer.render(postScene, postCam);
    // three separable gaussian H/V passes, each wider than the last (tight core + wide soft halo); all at 1/4 resolution
    const blurPasses = IS_MOBILE ? 2 : 3, bw = rtA.width, bh = rtA.height;
    for (let i = 0; i < blurPasses; i++) {
      const step = 1 + i * (IS_MOBILE ? 1.25 : 0.85);
      quad.material = mBlur;
      mBlur.uniforms.tSrc.value = rtA.texture; mBlur.uniforms.dir.value.set(step / bw, 0);
      renderer.setRenderTarget(rtB); renderer.render(postScene, postCam);
      mBlur.uniforms.tSrc.value = rtB.texture; mBlur.uniforms.dir.value.set(0, step / bh);
      renderer.setRenderTarget(rtA); renderer.render(postScene, postCam);
    }
    quad.material = mComp;
    mComp.uniforms.tScene.value = rtScene.texture; mComp.uniforms.tBloom.value = rtA.texture;
    mComp.uniforms.tVol.value = vol ? rtVol.texture : VOL.blackTex;
    mComp.uniforms.tCone.value = vol ? rtCone.texture : VOL.blackTex;
    const graded = gradeOK && rtComp && ColorGrade.active();
    mComp.uniforms.linearOut.value = graded ? 1 : 0;
    if (graded) {
      // composite -> linear target, then the single grading pass encodes to sRGB once and writes the frame
      renderer.setRenderTarget(rtComp); renderer.render(postScene, postCam);
      quad.material = ColorGrade.material;
      ColorGrade.material.uniforms.tComp.value = rtComp.texture;
      ColorGrade.sync(mComp.uniforms.time.value);
      renderer.setRenderTarget(null); renderer.render(postScene, postCam);
    } else {
      renderer.setRenderTarget(null); renderer.render(postScene, postCam); // Original (bypass) or PostFX fallback
    }
  }
  return { init, resize, render, isHDR: () => hdr, isVolumetric: () => volOK, isGraded: () => gradeOK && ColorGrade.active(), compTarget: () => rtComp };
})();

addEventListener('resize', () => {
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, DPR_CAP) * renderScale);
  renderer.setSize(innerWidth, innerHeight, false);
  camera.aspect = innerWidth / innerHeight;
  camera.updateProjectionMatrix();
  PostFX.resize();
});
addEventListener('orientationchange', () => setTimeout(() => dispatchEvent(new Event('resize')), 250));

/* lights — night: pale moonlight key + grey smog fill; neon comes from emissive materials + bloom */
scene.add(new THREE.HemisphereLight(0x8b919c, 0x4a4038, 0.72));
const sun = new THREE.DirectionalLight(0xb9c4d6, 0.5);
sun.position.set(-95, 100, -65);
scene.add(sun);
scene.add(new THREE.AmbientLight(0x35343a, 0.3));
/* bounce lights: warm white & sodium fills from the city ahead — they only hit lit materials (car bodies, props), not the unlit facades.
   Phones skip the two bounce directionals and the two local point lights: every PBR pixel saves four light evaluations. */
const neonRimA = new THREE.DirectionalLight(0xffdcb0, 0.13); neonRimA.position.set(-70, 45, 90); if (!IS_MOBILE) scene.add(neonRimA);
const neonRimB = new THREE.DirectionalLight(0xff8a5c, 0.12); neonRimB.position.set(80, 30, 60); if (!IS_MOBILE) scene.add(neonRimB);
/* sun shadows: an orthographic shadow frustum that follows the player (snapped to a grid to stop shimmer) */
const SUN_DIR = new THREE.Vector3(-0.62, 0.66, -0.42).normalize(); // afternoon sun from the right-hand side, ~41° up
sun.castShadow = !IS_MOBILE;
sun.shadow.mapSize.set(IS_MOBILE ? 1024 : 2048, IS_MOBILE ? 1024 : 2048);
sun.shadow.camera.near = 30;
sun.shadow.camera.far = 380;
sun.shadow.camera.left = -88; sun.shadow.camera.right = 88;
sun.shadow.camera.top = 88; sun.shadow.camera.bottom = -88;
sun.shadow.camera.updateProjectionMatrix();
sun.shadow.bias = -0.0005;
sun.shadow.normalBias = 0.55;
scene.add(sun.target);
const _sunTarget = new THREE.Vector3();
function updateSun() {
  // shadow frustum follows the point on the road under the player (snapped to a 4 m grid)
  _sunTarget.set(Math.round(P.x / 4) * 4, P.gy, Math.round(P.z / 4) * 4);
  sun.target.position.copy(_sunTarget);
  sun.position.copy(_sunTarget).addScaledVector(SUN_DIR, 180);
  sun.target.updateMatrixWorld();
}

/* world */
const world = buildWorld(scene);
const L = world.L;
VOL.addShafts(scene, world.shafts); // volumetric lamp cones / underpass beams (drawn on layer 1 by PostFX)
// Static city geometry never moves: compute its world matrices once and skip it in every per-frame scene graph traversal.
scene.updateMatrixWorld(true);
for (const o of scene.children.slice()) {
  if (o === world.sky || o.isLight || o === sun.target) continue;
  o.matrixWorldAutoUpdate = false;
}

/* real headlights for the player: they light traffic, walls and barriers as you close in */
const headlight = new THREE.SpotLight(0xffe2b0, 0, 62, 0.5, 0.75, 1.1);
/* the street lamp and the shop sign nearest the car: their light sweeps over the paint as you pass */
const lampLight = new THREE.PointLight(0xffb070, 0, 26, 1.4), signLight = new THREE.PointLight(0xffffff, 0, 17, 1.4);
if (!IS_MOBILE) scene.add(lampLight, signLight);
function sweepLight(light, list, power) {
  let b = null, bd = 1e9, next = 1e9;
  for (const o of list) { if (Math.abs(o.s - P.s) > 30) continue; const d = Math.hypot(o.x - P.x, o.z - P.z); if (d < bd) { next = bd; bd = d; b = o; } else if (d < next) next = d; }
  light.intensity = b ? power * clamp((next - bd) / 8, 0, 1) : 0; // dark at the moment it hops to the next one
  if (b) { light.position.set(b.x, b.y, b.z); light.color.setRGB(...b.c); }
}
function updateCarLights() {
  if (IS_MOBILE) return;
  sweepLight(lampLight, world.lamps, 1.5);
  sweepLight(signLight, world.signs, 1.1);
}
/* racer headlamps as smog lights: the lamps' glow in the haze around every car whose beams are on */
const _fogV = new THREE.Vector3(), racerFog = [];
function racerFogLights() {
  racerFog.length = 0;
  for (const r of racers) {
    const beams = r.car.group.userData.beams;
    if (!beams || !beams[0].visible) continue;
    r.car.group.updateMatrixWorld();
    _fogV.set(0, 0.55, r.halfLen + 0.1).applyMatrix4(r.car.group.matrixWorld);
    racerFog.push({ x: _fogV.x, y: _fogV.y, z: _fogV.z, r: 1.0, g: 0.82, b: 0.58, power: r.isPlayer ? 0.55 : 0.35, soft: 0.8 });
  }
  return racerFog;
}

/* image-based lighting: build a PMREM environment map from a painted street at night so car paint, glass & rims reflect it */
(function setupEnvironment() {
  try {
    const envTex = makeEnvTex();
    envTex.mapping = THREE.EquirectangularReflectionMapping;
    const pmrem = new THREE.PMREMGenerator(renderer);
    const rt = pmrem.fromEquirectangular(envTex);
    scene.environment = rt.texture;
    pmrem.dispose();
  } catch (err) { console.warn('env map setup failed', err); }
})();

/* textures for particles */
_smokeTex = makeSmokeTex();

/* shared scratch objects */
const _T = {};
const _T2 = {};

/* ---------------------------------------------------------
   RACERS / PLAYER
   --------------------------------------------------------- */
// every rival drives the player's car: same motor, gearbox, nitro and top speed
const CAR_TOP = CarPhysics.topSpeed(false), CAR_TOP_BOOST = CarPhysics.topSpeed(true);
const AI_DEFS = [
  { name: 'TEJA', color: 0xf2c21c, plate: 'LEB 1412', glow: 0xffe23a },
  { name: 'GILANG', color: 0x2f7de0, plate: 'LHR 2251', glow: 0x3a8cff },
  { name: 'RIZKY', color: 0x2eaa5b, plate: 'LEA 3190', glow: 0x3aff8a },
  { name: 'BAGAS', color: 0xededed, plate: 'LEB 4726', glow: 0xf2f6ff },
  { name: 'DIMAS', color: 0x24282e, plate: 'LHR 5327', glow: 0xff3ad0 },
  { name: 'FARHAN', color: 0xe2731f, plate: 'LEA 6841', glow: 0xff8a2a },
  { name: 'YOGA', color: 0x8d55c8, plate: 'LEB 7520', glow: 0xb06aff },
];
const PLAYER_COLOR = 0x8e1420;

/* jump tuning: apex = JUMP_V² / (2 × 17 m/s² Rapier gravity) ≈ 1.9 m, air time ≈ 0.95 s — clears cars & AI, not trucks/buses */
const JUMP_V = 8.2;
const JUMP_KEYS = ['Space']; // SPACE = jump; handbrake/drift moved to C
/* raw-speed wind streamers (slipFx): start curling off the car at ~137 km/h, fully developed at ~216 km/h */
const WIND_V0 = 38, WIND_V1 = 60; // m/s
function speedWind(v) { const t = clamp((Math.abs(v) - WIND_V0) / (WIND_V1 - WIND_V0), 0, 1); return t * t * (3 - 2 * t); }

const P = {
  x: 0, z: 0, heading: 0, vx: 0, vz: 0, steer: 0, vF: 0, vL: 0, s: 0, d: 0, si: 0, hb: false,
  y: 0, vy: 0, grounded: true, jumpCool: 0, pitch: 0, airTime: 0, hops: 0, spinVel: 0,
  gear: 1, rpm: 0.18, shifting: false, shiftDir: 0, surge: 0, shiftKick: 0, shiftJerk: 0,
  condition: 100, fuel: 100, nitroActive: false, peds: 0,
  draft: 0, draftCool: 0, slipBurst: 0, lineBurst: 0, inTow: false, rush: 0, // slipstream 0..1, pull-out wind burst, radial speed-line burst, and how strongly the screen edges streak
  gy: 0, slope: 0, camGy: 0, // road height under the car, its pitch, and the height the camera last followed
  driftActive: false, driftPts: 0, driftTime: 0, driftsBanked: 0,
  combo: 0, comboT: 0, score: 0, nearMisses: 0, overtakes: 0, crashes: 0, topSpeed: 0,
  rank: 8, lastRank: 8, wrongWayT: 0, wrongWayShown: false,
  hitCool: 0, rubCool: 0, hitPow: 0, slowT: 0, engAcc: 0, camYaw: 0, camShake: 0, finishRank: 0, finishTime: null,
  smokeAcc: 0, halfLen: CAR_PROFILES.roadster.halfLen, halfWid: CAR_PROFILES.roadster.halfWid,
};

const playerCar = makeCar({ color: PLAYER_COLOR, plate: 'LEA 786', glow: 0x18e0ff, flames: true, jetFlame: true });
scene.add(playerCar.group);
const slipFx = makeSlipstreamFx();
playerCar.group.add(slipFx.mesh);
const _slipCam = new THREE.Vector3();
headlight.position.set(0, 0.9, 2.1); headlight.target.position.set(0, 0.35, 22);
playerCar.group.add(headlight, headlight.target);
// phones: the additive headlight beam quad still throws light on the road, but skip the real SpotLight — it costs
// a per-pixel light evaluation on every PBR surface (road, cars, props) across the frame
if (IS_MOBILE) headlight.visible = false;
// the player can jump, so the car pitches about its local X axis and the blob shadow stays on the road
playerCar.group.rotation.order = 'YXZ';
const playerBody = playerCar.bodyG;           // sprung body shell (visual lean / squat)
let playerLeanRoll = 0, playerLeanPitch = 0, playerShiftPitch = 0, playerPrevVF = 0;
const _pitchQ = new THREE.Quaternion(), _pitchAxis = new THREE.Vector3(1, 0, 0);
function resetPlayerLean() {
  playerLeanRoll = 0; playerLeanPitch = 0; playerShiftPitch = 0; playerPrevVF = 0;
  if (playerBody) { playerBody.rotation.x = 0; playerBody.rotation.z = 0; }
}
const playerShadow = playerCar.group.userData.shadow;
playerCar.group.remove(playerShadow);
playerShadow.rotation.order = 'YXZ';
playerShadow.rotation.set(-Math.PI / 2, 0, 0);
scene.add(playerShadow);

function syncPlayerShadow() {
  const sc = clamp(1 / (1 + P.y * 0.5), 0.5, 1);
  playerShadow.position.set(P.x, P.gy + 0.035, P.z);
  playerShadow.rotation.y = P.heading;
  playerShadow.rotation.x = -Math.PI / 2 + P.slope;
  playerShadow.scale.set(sc, sc, 1);
  playerShadow.material.opacity = 0.34 * (0.3 + 0.7 * sc);
}
// max height at which the car passes cleanly over a vehicle
function clearHeightOf(ent) {
  if (ent.isPlayer) return 1.18;
  const def = ent.kind ? TRAFFIC_DEFS[ent.kind] : null;
  return def ? def.h - 0.04 : 1.18; // roadster rivals ~1.18, traffic cars 1.42, rickshaws 1.82, trucks 3.01, buses 3.12
}

const aiRacers = AI_DEFS.map((def, i) => {
  const car = makeCar({ color: def.color, plate: def.plate, glow: def.glow, flames: true });
  scene.add(car.group);
  return {
    idx: i, name: def.name, color: def.color, isPlayer: false, car, group: car.group,
    halfLen: car.P.halfLen, halfWid: car.P.halfWid, wid: car.P.wid, len: car.P.len,
    vmax: CAR_TOP, gear: 1, shiftT: 0, load: 0, draft: 0,
    s: 0, d: 0, targetD: 0, speed: 0, finish: null, hitT: 0, thinkT: 0,
    home: RACE_LANES[i % 3] + (i % 3 - 1) * 0.3, path: null, open: 0, cap: 99, // the line it likes best; the plan, seconds it is clear for, its speed limit
    vLat: 0, fuel: 100, boostT: 0, boostCool: 0, // sideways speed, nitro
    vs: 0, vd: 0, yawOff: 0, yawRate: 0, knockT: 0, // collision dynamics (slide / spin / knock-back)
    relPrev: 0, nmCool: -9, prog: 0,
  };
});
const playerRacer = {
  idx: 7, name: 'YOU', color: PLAYER_COLOR, isPlayer: true, car: playerCar, group: playerCar.group,
  halfLen: P.halfLen, halfWid: P.halfWid, wid: CAR_PROFILES.roadster.wid, len: CAR_PROFILES.roadster.len,
  s: 0, d: 0, finish: null, relPrev: 0, nmCool: -9,
};
const racers = [...aiRacers, playerRacer];
const NUM_RACERS = racers.length;
/* who you race: the AI solo, the other humans online */
const rivals = () => (net.racing ? net.racers : aiRacers);
function totalRacers() { return (typeof net !== 'undefined' && net.racing && net.players.length) ? Math.max(2, net.players.length) : NUM_RACERS; }

/* ---------------------------------------------------------
   TRAFFIC
   --------------------------------------------------------- */
let traffic = [];
function trafficSeed() { return (Math.random() * 0x100000000) >>> 0; }
function pickKind(r) {
  // Lahore rush hour: cars, rickshaws, jingle trucks and Metro buses
  return r < 0.6 ? 'car' : r < 0.8 ? 'rickshaw' : r < 0.91 ? 'truck' : 'bus';
}
function spawnTraffic(seed = trafficSeed()) {
  for (const e of traffic) {
    scene.remove(e.group);
    const wi = wheeled.indexOf(e.group);
    if (wi >= 0) wheeled.splice(wi, 1);
  }
  traffic.length = 0;
  // seeded: online, the host and every guest get the same seed, so car i is the same vehicle on every client
  const rng = mulberry32(seed >>> 0), rand = (a, b) => a + rng() * (b - a);
  // laneSpeedMul: inner lanes flow a little faster than the kerb lane (and every car can change lanes)
  const thin = MAP.divided ? 1.35 : 1; // the long map gets a little more air between cars
  const addLanes = (lanes, dir, stepMin, stepMax, mul) => {
    lanes.forEach((laneD, laneIdx) => {
      let s = 62 + rand(0, 30);
      while (s < L - 34) {
        const kind = pickKind(rng());
        const def = TRAFFIC_DEFS[kind];
        const vi = Math.floor(rng() * def.variants.length);
        const spd = rand(def.speed[0], def.speed[1]) * mul[laneIdx];
        const e = {
          kind, vi, s, s0: s, d: laneD, laneD, dir,
          laneIdx, laneIdx0: laneIdx, lanes,
          speed: spd, baseSpeed: spd, // baseSpeed = free-flow speed; speed changes with traffic jams & bumps
          lcTimer: 0, lcCool: rand(1.5, 5),
          vs: 0, vd: 0, yawOff: 0, yawRate: 0, knockT: 0, // collision dynamics (slide / spin / knock-back)
          wallT: 0, wallBoostT: 0, wallBoostV: 0, wallBoostA: null, wallBoostB: null, // three-lane wall breaker
          len: def.l, wid: def.w, halfLen: def.l / 2, halfWid: def.w / 2,
          group: makeTrafficMesh(kind, vi), nmCool: -9, relPrev: 0,
        };
        const grp = e.group;
        grp.traverse((o) => { if (o !== grp) { o.updateMatrix(); o.matrixAutoUpdate = false; } }); // children keep static local poses; only the group moves
        scene.add(e.group);
        traffic.push(e);
        s += def.l + rand(stepMin, stepMax) * thin;
      }
    });
  };
  addLanes(RACE_LANES, 1, 68, 128, [1.08, 0.97, 0.86]);
  addLanes(ONC_LANES, -1, 85, 175, [1.06, 0.96, 0.86]);
}

/* ---------------------------------------------------------
   PARTICLES
   --------------------------------------------------------- */
const _sparkV = new THREE.Vector3(), _sparkQ = new THREE.Quaternion();
class ParticlePool {
  constructor(count, color, opacity, additive) {
    this.items = []; this.streak = additive; // glowing particles stretch along their flight
    for (let i = 0; i < count; i++) {
      const mat = new THREE.SpriteMaterial({
        map: _smokeTex, color, transparent: true, opacity: 0, depthWrite: false,
        blending: additive ? THREE.AdditiveBlending : THREE.NormalBlending, toneMapped: !additive, fog: !additive,
      });
      const sp = new THREE.Sprite(mat);
      sp.visible = false; sp.renderOrder = additive ? 4 : 3;
      scene.add(sp);
      this.items.push({ sp, life: 0, max: 1, vx: 0, vy: 0, vz: 0, s0: 1, s1: 1, op: 0, grav: 0, drag: 0 });
    }
    this.cursor = 0;
  }
  spawn(x, y, z, vx, vy, vz, life, s0, s1, opacity, grav = 0, drag = 0) {
    const it = this.items[this.cursor++ % this.items.length];
    it.g0 = P.gy; // particles all start near the player, on the same bit of road
    it.rise = (vx * route.TX[P.si] + vz * route.TZ[P.si]) * gradeAt(P.s); // and climb with it when they fly along a ramp
    it.sp.visible = true; it.sp.position.set(x, y + it.g0, z);
    it.life = it.max = life; it.vx = vx; it.vy = vy; it.vz = vz;
    it.s0 = s0; it.s1 = s1; it.op = opacity; it.grav = grav; it.drag = drag;
    it.sp.scale.set(s0, s0, 1); it.sp.material.opacity = opacity;
  }
  update(dt) {
    for (const it of this.items) {
      if (it.life <= 0) continue;
      it.life -= dt;
      if (it.life <= 0) { it.sp.visible = false; continue; }
      it.vy += it.grav * dt;
      const dg = Math.exp(-it.drag * dt); it.vx *= dg; it.vy *= dg; it.vz *= dg; it.rise *= dg;
      it.g0 += it.rise * dt;
      it.sp.position.x += it.vx * dt; it.sp.position.y += (it.vy + it.rise) * dt; it.sp.position.z += it.vz * dt;
      if (it.sp.position.y < it.g0 + 0.08) it.sp.position.y = it.g0 + 0.08;
      const t = 1 - it.life / it.max;
      const s = lerp(it.s0, it.s1, Math.pow(t, 0.6));
      it.sp.scale.set(s, s, 1);
      if (this.streak) { // line the sprite up with its velocity as the (moving) camera sees it
        _sparkV.set(it.vx - P.vx * 0.55, it.vy + it.rise, it.vz - P.vz * 0.55).applyQuaternion(_sparkQ.copy(camera.quaternion).invert());
        it.sp.material.rotation = Math.atan2(_sparkV.y, _sparkV.x);
        it.sp.scale.x = s + Math.hypot(_sparkV.x, _sparkV.y) * 0.1;
      }
      it.sp.material.opacity = it.op * Math.pow(1 - t, 1.3);
    }
  }
  clear() { for (const it of this.items) { it.life = 0; it.sp.visible = false; } }
}
const smokePool = new ParticlePool(230, 0xd9d4cb, 0.5, false);
const sparkPool = new ParticlePool(140, new THREE.Color(5, 1.3, 0.18), 1, true);
const enginePool = new ParticlePool(20, 0x8c8890, 0.5, false); // damaged engine

/* glass and broken trim: one instanced mesh, tumbling in road coordinates so the pieces land and lie on ramps too */
const debris = (() => {
  const N = 48, items = [], col = new THREE.Color(), m = new THREE.Matrix4(), q = new THREE.Quaternion(), e = new THREE.Euler(), v = new THREE.Vector3(), sc = new THREE.Vector3(), t = {};
  const mesh = new THREE.InstancedMesh(new THREE.BoxGeometry(1, 0.18, 0.6), new THREE.MeshLambertMaterial(), N);
  mesh.frustumCulled = false; mesh.visible = false; scene.add(mesh);
  for (let i = 0; i < N; i++) { items.push({ life: 0 }); mesh.setColorAt(i, col); }
  let n = 0;
  return {
    mesh,
    clear() { items.forEach((o) => { o.life = 0; }); mesh.visible = false; },
    /* `count` pieces at road point (s, d), carried along at (vs, vd) and thrown out harder the harder the hit */
    burst(s, d, vs, vd, hit, count, paint) {
      const f = 1.2 + hit * 0.22;
      for (let k = 0; k < count; k++) {
        const i = n++ % N, glass = k % 2 === 0;
        Object.assign(items[i], { s, d, h: rand(0.4, 0.9), vs: vs * rand(0.5, 0.95) + rand(-f, f), vd: vd * 0.6 + rand(-f, f), vh: rand(1, 2 + f * 0.6), a: rand(0, 6), b: rand(0, 6), w: rand(6, 16), size: glass ? rand(0.05, 0.1) : rand(0.1, 0.26), life: rand(5, 7) });
        if (glass) col.setRGB(1.5, 1.9, 2.2); else if (k % 4 === 1) col.set(paint).multiplyScalar(1.3); else col.setRGB(0.09, 0.09, 0.11);
        mesh.setColorAt(i, col);
      }
      mesh.instanceColor.needsUpdate = true; mesh.visible = true;
    },
    update(dt) {
      if (!mesh.visible) return;
      let alive = false;
      items.forEach((o, i) => {
        o.life -= dt;
        if (o.life > 0) {
          alive = true;
          o.vh -= 14 * dt; o.h += o.vh * dt;
          if (o.h < 0.04) { o.h = 0.04; o.vh = o.vh < -1.5 ? -o.vh * 0.35 : 0; const g = o.vh ? 0.6 : Math.exp(-5 * dt); o.vs *= g; o.vd *= g; o.w *= o.vh ? 0.6 : 0; }
          o.s += o.vs * dt; o.d = clamp(o.d + o.vd * dt, -RIGHT, ROAD_HALF); o.a += o.w * dt; o.b += o.w * 0.7 * dt;
        }
        roadAt(o.s || 0, o.d || 0, t);
        const flat = o.w ? o.a : 0;
        m.compose(v.set(t.x, t.y + (o.h || 0), t.z), q.setFromEuler(e.set(flat, o.b || 0, flat * 0.6)), sc.setScalar(o.life > 0 ? o.size * Math.min(1, o.life) : 0));
        mesh.setMatrixAt(i, m);
      });
      mesh.instanceMatrix.needsUpdate = true; mesh.visible = alive;
    },
  };
})();

/* tyre marks: a ring buffer of quads laid behind the rear wheels */
const skids = (() => {
  const N = 900, pos = new Float32Array(N * 12), idx = [], last = [null, null];
  for (let i = 0; i < N; i++) { const v = i * 4; idx.push(v, v + 1, v + 2, v + 2, v + 1, v + 3); }
  const geo = new THREE.BufferGeometry(), attr = new THREE.BufferAttribute(pos, 3).setUsage(THREE.DynamicDrawUsage);
  geo.setAttribute('position', attr); geo.setIndex(idx);
  const mesh = new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ color: 0x030304, transparent: true, opacity: 0.8, depthWrite: false, side: THREE.DoubleSide, polygonOffset: true, polygonOffsetFactor: -3, polygonOffsetUnits: -3 }));
  mesh.frustumCulled = false; mesh.renderOrder = 1; scene.add(mesh);
  let n = 0;
  return {
    mesh, count: () => n,
    clear() { pos.fill(0); attr.needsUpdate = true; last[0] = last[1] = null; n = 0; },
    lay(on) {
      const fx = Math.sin(P.heading), fz = Math.cos(P.heading), y = P.gy + 0.03 + Math.tan(P.slope) * 1.4;
      for (let k = 0; k < 2; k++) {
        if (!on) { last[k] = null; continue; }
        const o = k ? -0.91 : 0.91, x = P.x - fx * 1.4 + fz * o, z = P.z - fz * 1.4 - fx * o, l = last[k];
        if (l && Math.hypot(x - l[0], z - l[2]) < 0.4) continue;
        if (l) {
          const dx = x - l[0], dz = z - l[2], m = 0.13 / Math.hypot(dx, dz), q = (n++ % N) * 12;
          pos.set([l[0] + dz * m, l[1], l[2] - dx * m, l[0] - dz * m, l[1], l[2] + dx * m, x + dz * m, y, z - dx * m, x - dz * m, y, z + dx * m], q);
          attr.needsUpdate = true;
        }
        last[k] = [x, y, z];
      }
    },
  };
})();
// road-hugging decals stay out of the wet road's mirror pass (they are re-shown right after it)
world.wet.skip.push(playerShadow, skids.mesh);
for (const g of [playerCar.group, ...aiRacers.map((a) => a.car.group)]) world.wet.skip.push(g.userData.shadow, ...g.userData.beams);

/* ---------------------------------------------------------
   RACE STATE
   --------------------------------------------------------- */
const BEST_KEY = 'lahoreRushBest' + (MAP_ID === 'city' ? '' : '.' + MAP_ID + (MAP.best || '')); // one best time per map
function loadBest() {
  try { const v = parseFloat(localStorage.getItem(BEST_KEY) || ''); return isFinite(v) && v > 0 ? v : null; } catch (e) { return null; }
}
function saveBest(v) { try { localStorage.setItem(BEST_KEY, String(v)); } catch (e) { /* file:// storage may be blocked in some browsers */ } }
const race = {
  state: 'TITLE',
  time: 0, cp: 0, place: 0, cpTimes: [], countT: 0, goT: 0, finishT: 0, overtakenCallT: -9,
  best: loadBest(),
  newBest: false, lastCountNum: 4, hintT: 11, paused: false, camT: 0,
};

function gridSlot(i) {
  const row = Math.floor(i / 2), col = i % 2;
  return { s: 18 + row * 7.0, d: col === 0 ? 2.3 : 5.7 };
}
function placeCar(group, s, d) {
  roadAt(s, d, _T);
  placeOnRoad(group, _T, _T.a);
}

/* nitro afterburner: twin jets grow out of the exhaust pipes, flicker, and fade back when the boost lifts; without dt they switch at once (resets) */
function setFlames(car, on, dt) {
  const now = performance.now() * 0.001;
  car.flames.forEach((f, i) => {
    const u = f.userData;
    const k = u.k = dt ? damp(u.k || 0, on ? 1 : 0, on ? 8 : 6, dt) : +on;
    f.visible = k > 0.02;
    if (!f.visible) return;
    const flick = 1 + 0.055 * Math.sin(now * 43 + u.phase) + 0.04 * Math.sin(now * 79 + u.phase * 1.7 + i);
    const len = (2.05 + 0.95 * k) * k * flick;
    u.outer.scale.z = len;
    u.outer.material.opacity = k * (0.8 + 0.16 * flick);
    u.core.scale.z = len * (0.5 + 0.06 * Math.sin(now * 59 + i * 2.3));
    u.core.material.opacity = k * (0.85 + 0.1 * Math.sin(now * 67 + u.phase));
    const gs = (0.4 + 0.34 * k) * (1 + 0.08 * Math.sin(now * 53 + u.phase));
    u.glow.scale.set(gs, gs, 1);
    u.glow.material.opacity = k * 0.9;
  });
  if (car.flamePool) {
    const k = car.flames.length ? car.flames[0].userData.k || 0 : 0;
    car.flamePool.visible = k > 0.02;
    if (car.flamePool.visible) {
      car.flamePool.material.opacity = k * 0.85;
      car.flamePool.scale.set(3.0 + 0.5 * k, 1, 4.4 + 1.2 * k);
    }
  }
}

function resetRace(seed) {
  spawnTraffic(seed === undefined ? trafficSeed() : seed >>> 0); // fresh random traffic every run (same seed online)
  setupTrafficLights();
  race.time = 0; race.cp = 0; race.place = 0; race.cpTimes = []; race.overtakenCallT = -9; race.finishT = 0; race.goT = 0;
  race.newBest = false; race.hintT = 11; race.lastCountNum = 4;
  aiRacers.forEach((a, i) => {
    const g = gridSlot(7 - i); // the player last
    a.s = g.s; a.d = g.d; a.targetD = g.d; a.speed = 0; a.finish = null; a.hitT = 0; a.thinkT = 0;
    a.path = new Array(PLAN_N + 1).fill(g.d); a.open = 0; a.cap = 99; a.vLat = 0; a.fuel = 100; a.boostT = 0; a.boostCool = rand(1.5, 5); a.gear = 1; a.shiftT = 0; a.load = 0; a.draft = 0; setFlames(a.car, false);
    a.relPrev = 0; a.nmCool = -9; a.prog = g.s;
    a.vs = 0; a.vd = 0; a.yawOff = 0; a.yawRate = 0; a.knockT = 0; a.hazT = 0; repairCar(a.group);
    placeCar(a.group, a.s, a.d);
    a.car.wheels.forEach((w) => { w.pivot.rotation.y = 0; if (w.spin) w.spin.rotation.x = 0; });
  });
  const pg = gridSlot(0);
  roadAt(pg.s, pg.d, _T);
  P.x = _T.x; P.z = _T.z; P.heading = _T.a; P.vx = 0; P.vz = 0; P.steer = 0; P.vF = 0; P.vL = 0;
  P.s = pg.s; P.d = pg.d;
  const wr = worldToRoad(P.x, P.z, Math.round(pg.s)); P.si = wr.i;
  P.condition = 100; P.fuel = 100; P.nitroActive = false; P.peds = 0; P.spinVel = 0;
  P.driftActive = false; P.driftPts = 0; P.driftTime = 0; P.driftsBanked = 0;
  P.combo = 0; P.comboT = 0; P.score = 0; P.nearMisses = 0; P.overtakes = 0; P.crashes = 0; P.topSpeed = 0;
  P.rank = 8; P.lastRank = 8; P.wrongWayT = 0; P.wrongWayShown = false; P.hitCool = 0; P.slowT = 0; repairCar(playerCar.group);
  P.camYaw = _T.a; P.rubCool = 0; P.camShake = 0; P.finishRank = 0; P.finishTime = null; P.smokeAcc = 0; P.hb = false;
  P.draft = 0; P.draftCool = 0; P.slipBurst = 0; P.lineBurst = 0; P.inTow = false; P.rush = 0; slipFx.reset(); skids.clear();
  P.y = 0; P.gy = 0; P.slope = 0; P.camGy = 0; P.vy = 0; P.grounded = true; P.jumpCool = 0; P.pitch = 0; P.airTime = 0; P.hops = 0;
  P.gear = 1; P.rpm = 0.18; P.shifting = false; P.shiftDir = 0; P.surge = 0; P.shiftKick = 0; P.shiftJerk = 0;
  playerRacer.s = P.s; playerRacer.d = P.d; playerRacer.finish = null; playerRacer.relPrev = 0; playerRacer.nmCool = -9;
  if (CarPhysics.isReady()) CarPhysics.reset(P.x, P.z, P.heading);
  resetPlayerLean();
  playerCar.group.position.set(P.x, 0, P.z); playerCar.group.rotation.set(0, P.heading, 0);
  syncPlayerShadow();
  playerCar.wheels.forEach((w) => { w.pivot.position.y = CAR.wheelR; w.pivot.rotation.y = 0; if (w.spin) w.spin.rotation.x = 0; });
  setFlames(playerCar, false);
  traffic.forEach((e) => {
    e.net = null; e.hold = 0;
    e.laneIdx = e.laneIdx0; e.laneD = e.lanes[e.laneIdx];
    e.s = e.s0; e.d = e.laneD; e.speed = e.baseSpeed; e.lcTimer = 0; e.lcCool = 2 + rand(0, 3);
    e.vs = 0; e.vd = 0; e.yawOff = 0; e.yawRate = 0; e.knockT = 0; e.hazT = 0; e.pull = 0; repairCar(e.group);
    e.wallT = 0; e.wallBoostT = 0; e.wallBoostA = null; e.wallBoostB = null;
    e.relPrev = e.s - P.s; e.nmCool = -9;
  });
  smokePool.clear(); sparkPool.clear(); enginePool.clear(); debris.clear();
  // camera snap behind the car
  const fx = Math.sin(P.heading), fz = Math.cos(P.heading);
  camera.position.set(P.x - fx * 6.7, 2.3, P.z - fz * 6.7);
  camera.fov = 62; camera.updateProjectionMatrix();
  camera.lookAt(P.x + fx * 6, 1.85, P.z + fz * 6);
  clearCallouts();
  resetPeds();
  if (typeof resetHud === 'function') resetHud();
}

/* ---------------------------------------------------------
   PLAYER PHYSICS
   --------------------------------------------------------- */
function updatePlayer(dt) {
  const st = race.state;
  const live = st === 'RACE';
  const thr = live && input.down('KeyW', 'ArrowUp') ? 1 : 0;
  const brk = st === 'FINISHED' || st === 'RESULT' ? (P.vF > 0.6 ? 0.8 : 0) : (live && input.down('KeyS', 'ArrowDown') ? 1 : 0);
  const steerIn = live ? ((input.down('KeyD', 'ArrowRight') ? 1 : 0) - (input.down('KeyA', 'ArrowLeft') ? 1 : 0)) : 0;
  const hb = st === 'COUNTDOWN' ? true : (live && input.down('KeyC'));
  const wantNitro = live && input.down('ShiftLeft', 'ShiftRight');
  P.hb = !!hb;

  P.steer = damp(P.steer, steerIn, 12, dt);
  P.hitCool = Math.max(0, P.hitCool - dt);
  P.rubCool = Math.max(0, P.rubCool - dt);
  P.jumpCool = Math.max(0, P.jumpCool - dt);

  // ---- jump: launch from the ground while racing; Rapier's gravity brings the chassis back down
  if (live && P.grounded && P.jumpCool <= 0 && input.hit(JUMP_KEYS[0])) {
    P.vy = JUMP_V; P.grounded = false; P.jumpCool = 0.32; P.airTime = 0;
    CarPhysics.jump(JUMP_V);
    audio.jump();
    // dust puff from the rear wheels on take-off
    const fxj = Math.sin(P.heading), fzj = Math.cos(P.heading), lxj = fzj, lzj = -fxj;
    for (let k = 0; k < 10; k++) {
      const side = k % 2 === 0 ? 0.8 : -0.8, back = 1.45 + rand(-0.2, 0.3);
      smokePool.spawn(
        P.x - fxj * back + lxj * side + rand(-0.2, 0.2), rand(0.2, 0.45), P.z - fzj * back + lzj * side + rand(-0.2, 0.2),
        -P.vx * 0.08 + rand(-1.4, 1.4), rand(0.4, 1.2), -P.vz * 0.08 + rand(-1.4, 1.4),
        rand(0.35, 0.6), rand(0.5, 0.8), rand(1.6, 2.4), rand(0.25, 0.42), 0.2, 2.2
      );
    }
  }

  // nitro / fuel decision uses last frame's forward speed (same rule as the old arcade model)
  const vF0 = P.vF;
  const boosting = wantNitro && P.fuel > 0.6 && vF0 > 4 && thr > 0;
  if (boosting && !P.nitroActive) { audio.nitroOn(); P.lineBurst = 1; } // nitro engage: crisp radial speed-line burst
  P.nitroActive = boosting;
  const condFactor = 0.64 + 0.36 * (P.condition / 100);

  // ---- slipstream: tucked in close behind another vehicle at speed, the air pulls you along
  let tow = 0;
  if (live && vF0 > 20) for (const list of [traffic, rivals()]) for (const e of list) {
    if (e.dir < 0 || !e.group.visible) continue;
    const ds = e.s - P.s - e.halfLen - P.halfLen;
    if (ds > 0 && ds < 22 && Math.abs(e.d - P.d) < e.halfWid + 0.5) tow = 1;
  }
  P.draft = damp(P.draft, tow, tow ? 1.6 : 2.5, dt);
  P.draftCool = Math.max(0, P.draftCool - dt);
  P.lineBurst = Math.max(0, P.lineBurst - dt * 2.3);
  P.slipBurst = Math.max(0, P.slipBurst - dt * 2.8);
  if (tow) P.inTow = true;
  else if (P.inTow) { // pulling out of the tow: one wind burst + radial speed-line flash
    P.inTow = false;
    if (P.draft > 0.36) { P.slipBurst = 1; P.lineBurst = Math.max(P.lineBurst, 0.72); }
  }
  if (P.draft > 0.75 && !P.draftCool) { P.draftCool = 8; P.lineBurst = Math.max(P.lineBurst, 0.5); callout('SLIPSTREAM!', 'PULL OUT AND PASS', 'good'); }
  // ---- hills: gravity along the road, exaggerated so a short ramp is felt
  const push = CarPhysics.CFG.G * Math.sin(P.slope) * 2.4 + P.draft * 3.2;

  // ---- Rapier: sprung chassis + ray-cast wheels (suspension, grip, engine, brakes, drift)
  const S = CarPhysics.step(dt, { throttle: thr, brake: brk, steer: P.steer, handbrake: hb, boosting, condFactor, push });
  P.x = S.x; P.z = S.z; P.heading = S.heading;
  P.vx = S.vx; P.vz = S.vz; P.vF = S.vF; P.vL = S.vL; P.spinVel = S.yawRate;
  // gearbox state + shift events (drive cut, then a jerk as the next gear bites)
  P.gear = S.gear; P.rpm = S.rpm; P.shifting = S.shifting; P.shiftDir = S.shiftDir; P.surge = S.surge;
  if (S.shiftStart && live) audio.shiftCut(S.shiftStart > 0);
  if (S.shiftEngage) {
    const up = S.shiftEngage > 0;
    const gi = clamp((S.gear - 2) / 4, 0, 1); // 0 in 2nd, 1 in 6th
    P.shiftKick = up ? 0.35 : 0.12;
    P.shiftJerk = up ? 0.35 + 0.5 * gi : -0.22;
    P.camShake = Math.max(P.camShake, up ? 0.02 + 0.004 * Math.min(6, S.gear) : 0.012);
    if (live) audio.shiftEngage(up, S.gear);
  }
  P.shiftKick = Math.max(0, P.shiftKick - dt * 3.0);
  P.shiftJerk = damp(P.shiftJerk, 0, 7, dt);
  const groundedNow = S.contacts > 0;

  // ---- vertical state: P.y is the height of the car above the road (jump / landing)
  if (!P.grounded) {
    P.airTime += dt;
    P.vy = S.vy;
    // a soft touchdown counts too: asking for a falling speed left the car "airborne" on the road, with jump dead
    if (groundedNow && (P.vy < -0.5 || (P.airTime > 0.15 && P.vy < 0.5))) {
      const impact = -P.vy;
      P.grounded = true; P.airTime = 0; P.vy = 0; P.y = 0;
      if (impact > 3.5) {
        audio.land(impact);
        P.camShake = Math.max(P.camShake, clamp(0.08 + impact * 0.014, 0, 0.3));
        // dust from all four wheels
        const fxl = Math.sin(P.heading), fzl = Math.cos(P.heading), lxl = fzl, lzl = -fxl;
        const n = Math.min(16, 6 + Math.round(impact));
        for (let k = 0; k < n; k++) {
          const fz2o = k % 2 === 0 ? 1.3 : -1.3, side = (k % 4 < 2 ? 0.82 : -0.82);
          smokePool.spawn(
            P.x + fxl * fz2o + lxl * side + rand(-0.25, 0.25), rand(0.15, 0.35), P.z + fzl * fz2o + lzl * side + rand(-0.25, 0.25),
            lxl * side * rand(1.2, 2.8) + rand(-0.6, 0.6), rand(0.3, 0.9), lzl * side * rand(1.2, 2.8) + rand(-0.6, 0.6),
            rand(0.4, 0.7), rand(0.5, 0.85), rand(1.8, 2.8), rand(0.24, 0.4), 0.15, 2.4
          );
        }
      }
    } else {
      P.y = Math.max(0, S.visualY);
    }
  } else {
    P.vy = 0;
    P.y = Math.max(0, S.visualY);
    if (!groundedNow) { P.grounded = false; P.vy = S.vy; P.airTime = 0; }
  }

  // road coordinates
  let wr = worldToRoad(P.x, P.z, P.si);
  P.si = wr.i; P.s = wr.s; P.d = wr.d;

  // curb / road edge: clamp lateral position and bounce the outward velocity, as before
  const inset = P.halfWid + 0.05, hiD = ROAD_HALF - inset, loD = (MAP.divided ? 0 : -ROAD_HALF) + inset;
  if (P.d > hiD || P.d < loD) {
    const sgn = P.d > hiD ? 1 : -1;
    const over = sgn > 0 ? P.d - hiD : loD - P.d;
    const i = P.si;
    P.x -= route.NX[i] * sgn * over; P.z -= route.NZ[i] * sgn * over;
    const vN = P.vx * route.NX[i] + P.vz * route.NZ[i];
    if (vN * sgn > 0) {
      // the kerb pushes whichever end is driving into it round to run along the road, so the car can't get pinned nose-on
      const end = P.vF < -0.2 ? -1 : 1, hs = Math.sin(P.heading), hc = Math.cos(P.heading);
      const into = end * sgn * (hs * route.NX[i] + hc * route.NZ[i]); // 0 = parallel, 1 = nose-on
      if (into > 0 && P.grounded) {
        // glancing: round to the nearer side. Nose-on: the way the player steers, else towards the race direction
        const way = into < 0.7 ? -end * sgn * Math.sign(hc * route.NX[i] - hs * route.NZ[i])
          : -end * (Math.abs(P.steer) > 0.2 ? Math.sign(P.steer) : sgn);
        const a = way * Math.min(1.6, into * 4) * dt;
        CarPhysics.turn(a); P.heading += a;
      }
      P.vx -= route.NX[i] * vN * 1.08; P.vz -= route.NZ[i] * vN * 1.08;
      if (Math.abs(vN) > 3.5 && live && P.grounded) {
        // condition off: P.condition = Math.max(0, P.condition - Math.min(3, Math.abs(vN) * 0.12) * LONG);
        P.camShake = Math.max(P.camShake, 0.18); P.combo = 0;
        roadAt(P.s, (sgn > 0 ? hiD : loD) + sgn * P.halfWid, _T);
        spawnCrashSparks(_T.x, 0.35, _T.z, 14);
        dentAt(playerCar.group, P.heading - roadAngle(P.s), 0, sgn, 0, -sgn, Math.abs(vN) * 0.7);
      }
    }
    // scrub speed
    const scrub = Math.exp(-0.9 * dt) * (1 - 0.5 * dt * Math.min(1, Math.abs(vN) * 0.2 + 0.3));
    P.vx *= scrub; P.vz *= scrub;
    P.d = sgn > 0 ? hiD : loD;
    CarPhysics.commit(P);
    wr = worldToRoad(P.x, P.z, P.si); P.si = wr.i; P.s = wr.s; P.d = wr.d;
    if (live && P.grounded) scrapeSparks(P.s + rand(-1, 1) * P.halfLen, P.d + sgn * P.halfWid, 0.25, Math.hypot(P.vx, P.vz));
    const fx2 = Math.sin(P.heading), fz2 = Math.cos(P.heading);
    P.vF = P.vx * fx2 + P.vz * fz2; P.vL = P.vx * fz2 - P.vz * fx2;
  }
  // never let the player leave the route behind the start line
  if (P.s < 4 && P.vF < 0) {
    const i = 0;
    const vt = P.vx * route.TX[i] + P.vz * route.TZ[i];
    P.vx -= route.TX[i] * vt; P.vz -= route.TZ[i] * vt;
    CarPhysics.commit(P);
    const fx2 = Math.sin(P.heading), fz2 = Math.cos(P.heading);
    P.vF = P.vx * fx2 + P.vz * fz2; P.vL = P.vx * fz2 - P.vz * fx2;
  }

  // fuel
  if (live) {
    const drain = 0.12 + thr * 0.26 + (boosting ? 5.2 : 0);
    P.fuel = Math.max(0, P.fuel - drain * LONG * dt);
  }
  P.topSpeed = Math.max(P.topSpeed, Math.abs(P.vF) * KMH);

  // ---- visual pose: chassis quaternion from Rapier + arcade jump pitch + sprung-body lean/squat
  const pitchT = P.grounded ? 0 : clamp(-P.vy * 0.026, -0.26, 0.32);
  P.pitch = damp(P.pitch, pitchT, 9, dt);
  P.gy = heightAt(P.s); P.slope = -Math.atan(gradeAt(P.s)) * Math.cos(P.heading - roadAngle(P.s));
  playerCar.group.position.set(P.x, P.gy + P.y, P.z);
  playerCar.group.quaternion.set(S.qx, S.qy, S.qz, S.qw);
  if (Math.abs(P.pitch + P.slope) > 0.0005) {
    _pitchQ.setFromAxisAngle(_pitchAxis, P.pitch + P.slope);
    playerCar.group.quaternion.multiply(_pitchQ);
  }
  // body shell leans out of corners (roll about forward Z) and squats / dives under power & braking (pitch about left-right X)
  const rollT = clamp(P.vF * S.yawRate * 0.0018, -0.08, 0.08);
  const aLong = dt > 0 ? (P.vF - playerPrevVF) / dt : 0;
  playerPrevVF = P.vF;
  const squatT = clamp(aLong * 0.0034, -0.05, 0.044);
  playerLeanRoll = damp(playerLeanRoll, rollT, 10, dt);
  playerLeanPitch = damp(playerLeanPitch, squatT, 9, dt);
  // group axes: +X = left, +Z = forward. rotation.z = roll (positive lifts left side), rotation.x = pitch (negative lifts nose).
  // the shift settle is smoothed and scaled by gear so early shifts stay gentle and realistic.
  playerShiftPitch = damp(playerShiftPitch, P.shiftJerk * 0.03, 16, dt);
  if (playerBody) { playerBody.rotation.x = -(playerLeanPitch + playerShiftPitch); playerBody.rotation.z = playerLeanRoll; }
  const RH = CarPhysics.CFG.REST_H, CY = CarPhysics.CFG.CONN_Y, RS = CarPhysics.REST_SUSP;
  playerCar.wheels.forEach((w, wi) => {
    // suspension travel is scaled a little so wheels stay tucked in the arches while still reading as sprung
    w.pivot.position.y = RH + CY - (RS + (S.susp[wi] - RS) * 0.65);
    if (w.front) w.pivot.rotation.y = S.steer[wi];
    if (w.spin) w.spin.rotation.x += (P.vF / CAR.wheelR) * dt;
  });
  syncPlayerShadow();
  playerCar.brake((brk > 0 && P.vF > 0.4) || (hb && live), dt);
  skids.lay(P.grounded && ((P.hb && Math.abs(P.vF) > 5) || Math.abs(P.vL) > 3 || (brk > 0 && P.vF > 11)));
  P.rush = damp(P.rush, clamp((P.vF - 26) / 30, 0, 0.75) + (P.nitroActive ? 0.45 : 0) + P.draft * 0.15, 4, dt);
  setFlames(playerCar, P.nitroActive, dt);
  const slipA = P.vF > 4 ? clamp(Math.atan2(P.vL, P.vF), -0.5, 0.5) : 0; // in a slide the trails follow the way the car moves
  playerCar.flames.forEach((f) => { f.rotation.y = slipA; });
  // slipstream wind lines around the player's car (camera in car-local space keeps the ribbons facing the view)
  playerCar.group.updateMatrixWorld();
  _slipCam.copy(camera.position); playerCar.group.worldToLocal(_slipCam);
  slipFx.update(dt, P.draft, speedWind(P.vF), P.slipBurst, _slipCam, live);
  playerRacer.s = P.s; playerRacer.d = P.d;
}

/* ---------------------------------------------------------
   TRAFFIC NIGHT LIGHTS (instanced): headlight beams on the road + lamp glow quads
   --------------------------------------------------------- */
const TRAF_LIGHT = {
  // lamp entries: [localX, localY, quadW, quadH]; fronts sit on the +Z face, rears on the -Z face
  car: { beamW: 4.5, beamL: 13.5, front: [[-0.505, 0.62, 0.8, 0.44], [0.505, 0.62, 0.8, 0.44]], rear: [[-0.6, 0.72, 0.5, 0.36], [0.6, 0.72, 0.5, 0.36]] },
  rickshaw: { beamW: 3.4, beamL: 9.5, front: [[-0.2, 0.8, 0.32, 0.32], [0.2, 0.8, 0.32, 0.32]], rear: [[-0.47, 0.67, 0.3, 0.26], [0.47, 0.67, 0.3, 0.26]] },
  truck: { beamW: 5.2, beamL: 13.5, front: [[-0.8, 0.99, 0.8, 0.52], [0.8, 0.99, 0.8, 0.52]], rear: [[-0.98, 0.84, 0.46, 0.34], [0.98, 0.84, 0.46, 0.34]] },
  bus: { beamW: 5.8, beamL: 15.5, front: [[-0.95, 0.88, 1.0, 0.55], [0.95, 0.88, 1.0, 0.55]], rear: [[-1.0, 0.9, 0.44, 0.6], [1.0, 0.9, 0.44, 0.6]] },
};
let trafficBeams = null, trafficLamps = null;
let _trafficBeamGeo = null, _trafficBeamMat = null, _trafficLampGeo = null, _trafficLampMat = null;
const _tlRed = new THREE.Color();
const _tlE = new THREE.Euler(0, 0, 0, 'YXZ'), _tlQ = new THREE.Quaternion(), _tlV = new THREE.Vector3(), _tlS = new THREE.Vector3(), _tlM = new THREE.Matrix4(), _tlP = {};
function setupTrafficLights() {
  if (trafficBeams) {
    scene.remove(trafficBeams, trafficLamps);
    const si = world.wet.skip.indexOf(trafficBeams);
    if (si >= 0) world.wet.skip.splice(si, 1);
    trafficBeams.dispose(); trafficLamps.dispose();
    trafficBeams = trafficLamps = null;
  }
  if (!_trafficBeamGeo) {
    _trafficBeamGeo = new THREE.PlaneGeometry(1, 1); _trafficBeamGeo.rotateX(Math.PI / 2); // v=1 (far) → +Z
    _trafficBeamMat = pooled(new THREE.MeshBasicMaterial({ map: makeBeamTex(), transparent: true, depthWrite: false, toneMapped: false, side: THREE.DoubleSide, color: new THREE.Color(0.1, 0.084, 0.05) }), 16);
    _trafficLampGeo = new THREE.PlaneGeometry(1, 1);
    _trafficLampMat = new THREE.MeshBasicMaterial({ map: makeGlowTex(), transparent: true, blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false, side: THREE.DoubleSide });
  }
  const N = traffic.length;
  if (N) {
    trafficBeams = new THREE.InstancedMesh(_trafficBeamGeo, _trafficBeamMat, N);
    trafficBeams.frustumCulled = false; trafficBeams.renderOrder = 3;
    trafficBeams.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
    world.wet.skip.push(trafficBeams);
    trafficLamps = new THREE.InstancedMesh(_trafficLampGeo, _trafficLampMat, N * 4);
    trafficLamps.frustumCulled = false; trafficLamps.renderOrder = 4;
    trafficLamps.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
    const cc = new THREE.Color();
    for (let i = 0; i < N; i++) {
      trafficLamps.setColorAt(i * 4 + 0, cc.setRGB(3.0, 2.8, 2.2));   // headlights
      trafficLamps.setColorAt(i * 4 + 1, cc.setRGB(3.0, 2.8, 2.2));
      trafficLamps.setColorAt(i * 4 + 2, cc.setRGB(3.2, 0.26, 0.16)); // tail lights
      trafficLamps.setColorAt(i * 4 + 3, cc.setRGB(3.2, 0.26, 0.16));
    }
    if (trafficLamps.instanceColor) trafficLamps.instanceColor.needsUpdate = true;
    scene.add(trafficBeams, trafficLamps);
  }
  setupTrafficWheels();
}
const hazardOn = (e) => (e.hazT > 0 || e.pull > 0) && performance.now() % 670 < 335; // hazard lights: 1.5 blinks a second
function updateTrafficLight(idx, e, yaw) {
  const broken = e.group.userData.lamps, lit = (e.brk ? 1 : 0) + (hazardOn(e) ? 2 : 0) + broken * 4;
  if (lit !== e.lit) { // tail lamps: dim while driving, bright under braking; all four blink amber as hazards; broken ones stay dark
    e.lit = lit;
    for (let k = 0; k < 4; k++) {
      if (broken & (1 << k)) _tlRed.setRGB(0, 0, 0);
      else if (lit & 2) _tlRed.setRGB(5.5, 2.1, 0.1);
      else if (k < 2) _tlRed.setRGB(3.0, 2.8, 2.2);
      else if (e.brk) _tlRed.setRGB(5.5, 0.4, 0.22); else _tlRed.setRGB(1.7, 0.13, 0.08);
      trafficLamps.setColorAt(idx * 4 + k, _tlRed);
    }
    trafficLamps.instanceColor.needsUpdate = true;
  }
  const L = TRAF_LIGHT[e.kind], half = e.len * 0.5, pos = e.group.position;
  const bs = e.s + e.dir * (half + L.beamL * 0.5 + 2.4);
  roadAt(bs, e.d, _tlP);
  const byaw = _tlP.a + (e.dir < 0 ? Math.PI : 0);
  const up = _tlP.g * e.dir * half; // slope: the nose sits this much higher than the middle
  _tlQ.setFromEuler(_tlE.set(-Math.atan(_tlP.g) * e.dir, byaw, 0));
  _tlV.set(_tlP.x, pos.y < -20 ? pos.y : _tlP.y + 0.07, _tlP.z); _tlS.set(L.beamW, 1, L.beamL);
  trafficBeams.setMatrixAt(idx, _tlM.compose(_tlV, _tlQ, _tlS));
  const ca = Math.cos(yaw), sa = Math.sin(yaw);
  _tlQ.setFromEuler(_tlE.set(0, yaw, 0));
  for (let k = 0; k < 2; k++) {
    const f = L.front[k], r = L.rear[k];
    _tlV.set(pos.x + ca * f[0] + sa * (half + 0.04), pos.y + up + f[1] + 0.03, pos.z - sa * f[0] + ca * (half + 0.04)); _tlS.set(f[2], f[3], 1);
    trafficLamps.setMatrixAt(idx * 4 + k, _tlM.compose(_tlV, _tlQ, _tlS));
    _tlV.set(pos.x + ca * r[0] + sa * (-half - 0.04), pos.y - up + r[1] + 0.03, pos.z - sa * r[0] + ca * (-half - 0.04)); _tlS.set(r[2], r[3], 1);
    trafficLamps.setMatrixAt(idx * 4 + 2 + k, _tlM.compose(_tlV, _tlQ, _tlS));
  }
}

/* ---------------------------------------------------------
   AI RACERS
   --------------------------------------------------------- */
const AI_BRAKE = 18, AI_GRIP = 36, AI_BOOST = CAR_TOP_BOOST / CAR_TOP; // m/s², m/s² (the car's tyres hold about 54), nitro top speed as a multiple of vmax
/* how far right a rival may go: over the oncoming side too, where there is no median */
const AI_LO = MAP.divided ? 1.5 : 1.25 - ROAD_HALF;
/* fastest a rival can be at each metre and still make every bend ahead */
const AI_V = new Float32Array(route.N).fill(99);
for (let i = 5; i < route.N - 5; i++) AI_V[i] = Math.min(99, Math.sqrt(AI_GRIP / Math.max(1e-4, Math.abs(route.A[i + 5] - route.A[i - 5]) / 10)));
for (let i = route.N - 2; i >= 0; i--) AI_V[i] = Math.min(AI_V[i], Math.sqrt(AI_V[i + 1] ** 2 + 1.6 * AI_BRAKE));
const aiBendV = (s) => AI_V[clamp(Math.round(s), 0, route.N - 1)];
/* everything a racer has to drive round, as fn(obstacle, metres ahead of it, clearance needed side to side) */
function aiEachObstacle(a, look, fn) {
  for (const list of [traffic, racers]) for (const o of list) {
    if (o === a || (MAP.divided && o.dir < 0 && o.d < 0)) continue; // beyond a median, oncoming traffic only counts when knocked onto our side
    const ds = o.s - a.s;
    if (ds > -25 && ds < look) fn(o, ds, (a.wid + o.wid) * 0.5 + 0.12);
  }
}
const aiObsSpeed = (o) => (o.dir < 0 ? -1 : 1) * obsSpeedForTraffic(o); // negative: coming at us
/* where a vehicle is heading sideways: a lane change in progress already takes up the new lane */
const headingD = (o) => (o.laneD !== undefined ? o.laneD : o.targetD !== undefined ? o.targetD : o.d);

/* plan a way through the traffic: a grid of sideways positions by moments in time, everyone else carrying on as they are.
   Holds `hold` m/s for the first `wait` moments, then full throttle. Returns the way that gets furthest: { path: where to be at each moment, open: seconds it is clear, gain: metres }.
   Once blocked it counts on following slow traffic on its own side, and on being stuck on the wrong one. */
const PLAN_DT = 0.3, PLAN_N = 14, PLAN_W = 0.4, PLAN_C = Math.floor((ROAD_HALF - 1.3 - AI_LO - 0.1) / PLAN_W) + 1;
const planD = (c) => AI_LO + 0.1 + c * PLAN_W;
const planBusy = new Uint8Array(PLAN_N * PLAN_C), planCost = new Float32Array((PLAN_N + 1) * PLAN_C), planFrom = new Int8Array((PLAN_N + 1) * PLAN_C);
function aiPlan(a, hold, wait) {
  const run = [0]; // metres covered by each moment
  for (let k = 0, v = wait ? hold : a.speed; k < PLAN_N; k++) { run.push(run[k] + v * PLAN_DT); if (k >= wait) v = Math.max(v, Math.min(a.vmax, v + 9 * PLAN_DT)); }
  planBusy.fill(0); planCost.fill(1e9);
  aiEachObstacle(a, 40 + run[PLAN_N] * (MAP.divided ? 1 : 1.5), (o, ds, need) => {
    const v = aiObsSpeed(o), sum = (a.len + o.len) * 0.5, half = Math.min(sum + 0.5, Math.max(sum * 0.9, Math.abs(ds) - 0.05)), lo = Math.min(o.d, headingD(o)) - need, hi = Math.max(o.d, headingD(o)) + need;
    const c0 = Math.max(0, Math.ceil((lo - planD(0)) / PLAN_W)), c1 = Math.min(PLAN_C - 1, Math.floor((hi - planD(0)) / PLAN_W));
    for (let k = 0; k < PLAN_N; k++) {
      const x = ds + v * k * PLAN_DT - run[k], y = ds + v * (k + 1) * PLAN_DT - run[k + 1];
      if (Math.min(x, y) < half && Math.max(x, y) > -half) for (let c = c0; c <= c1; c++) planBusy[k * PLAN_C + c] = 1;
    }
  });
  const start = clamp(Math.round((a.d - planD(0)) / PLAN_W), 0, PLAN_C - 1), reach = Math.max(1, Math.floor(Math.min(6.5, 1.2 + a.speed * 0.2) * PLAN_DT * 0.9 / PLAN_W));
  planCost[start] = 0;
  let end = 0, c = start, gain = -1e9;
  for (let k = 0; k < PLAN_N; k++) {
    let alive = false;
    for (let c = 0; c < PLAN_C; c++) {
      const was = planCost[k * PLAN_C + c];
      if (was > 1e8 || (k > 0 && planBusy[k * PLAN_C + c])) continue;
      for (let n = Math.max(0, c - reach); n <= Math.min(PLAN_C - 1, c + reach); n++) {
        if (planBusy[k * PLAN_C + n]) continue;
        const to = (k + 1) * PLAN_C + n, d = planD(n), cost = was + Math.abs(n - c) * (0.2 + 0.02 * k) + (d < 0 ? 0.2 : 0) + Math.abs(d - a.home) * 0.02; // no needless swerving, but rather now than later; drift back to its own line
        if (cost < planCost[to]) { planCost[to] = cost; planFrom[to] = c; alive = true; }
      }
    }
    if (!alive) break;
    for (let n = 0; n < PLAN_C; n++) {
      const cost = planCost[(k + 1) * PLAN_C + n], left = (PLAN_N - 1 - k) * PLAN_DT;
      if (cost > 1e8) continue;
      const g = run[k + 1] - cost + (planD(n) > 1 || MAP.divided ? left * 10 : left ? -25 : 0);
      if (g > gain) { gain = g; end = k + 1; c = n; }
    }
  }
  const path = new Array(PLAN_N + 1).fill(planD(c));
  for (let k = end; k > 0; k--) { path[k] = planD(c); c = planFrom[k * PLAN_C + c]; }
  path[0] = a.d;
  return { path, open: end * PLAN_DT, gain, cap: wait ? Math.max(hold, 1) : 99 };
}
function aiThink(a) {
  let plan = aiPlan(a, 0, 0);
  if (plan.open < 4) for (const [k, wait] of a.speed < 5 ? [[0, 4], [0, 8]] : [[1, 3], [1, 6], [0.7, 4], [0.4, 6]]) { // boxed in: would waiting for a gap get further?
    const p = aiPlan(a, Math.min(a.speed, Math.max(a.speed * k, k && 8)), wait); if (p.gain > plan.gain + 1) plan = p;
  }
  a.path = plan.path; a.open = plan.open; a.cap = plan.cap; a.targetD = a.path[1];
  // nitro: on a clear straight, saved so that it lasts to the line, but thrown in early to catch or hold off the player
  const left = 1 - a.s / world.finishS, near = Math.abs(P.s - a.s) < 60;
  const straight = Math.min(aiBendV(a.s + 40), aiBendV(a.s + 90)) > a.vmax * AI_BOOST * 0.9;
  if (a.boostT <= 0 && a.boostCool <= 0 && a.hitT <= 0 && a.speed > 12 && straight && a.open > 2.6 && a.fuel > Math.max(8, left * 100 - (near ? 30 : 8))) a.boostT = rand(1.8, 3.4);
  else if (a.boostT > 0 && (a.open < 1 || !straight)) a.boostT = 0;
}
/* fastest speed that can still brake behind whatever is in the way, unless the plan is past its side before we reach it */
function aiClearSpeed(a) {
  let v = a.cap;
  aiEachObstacle(a, 30 + a.speed * 2, (o, ds, need) => {
    if (ds <= 0) return;
    const vo = aiObsSpeed(o), gap = Math.max(0, ds - (a.len + o.len) * 0.5 - 1.2);
    const k = Math.min(PLAN_N, Math.floor(gap / Math.max(a.speed - vo, 0.1) / PLAN_DT));
    if (Math.abs(o.d - (k ? a.path[k] : a.d)) >= need) return; // dodging it
    if (gap < 1 && ds > (a.len + o.len) * 0.5 + 0.3) { v = Math.min(v, Math.max(vo, 2.5)); return; } // bumper to bumper: creep out from behind it
    v = Math.min(v, Math.sqrt(Math.max(0, vo) ** 2 + 2 * AI_BRAKE * 0.7 * gap * (vo < 0 ? 0.5 : 1))); // an oncoming one closes the other half
  });
  return v;
}
function updateAI(dt) {
  for (const a of aiRacers) {
    if (!a.group.visible) continue; // parked during online races (humans are the grid)
    if (a.hazT > 0) a.hazT -= dt;
    // knocked by a collision: slide, spin out, scrub speed, then rejoin the race
    if (a.knockT > 0) {
      a.knockT -= dt; a.boostT = 0; a.load = 0; setFlames(a.car, false, dt); a.car.brake(true, dt, hazardOn(a));
      a.s += (a.speed + a.vs) * dt;
      a.d += a.vd * dt;
      a.vs *= Math.exp(-1.75 * dt);
      a.vd *= Math.exp(-2.3 * dt);
      a.speed = Math.max(0, a.speed - (5.5 + Math.abs(a.yawOff) * 7) * dt);
      a.yawOff += a.yawRate * dt;
      a.yawRate += (-a.yawOff * 2.7 - a.yawRate * 1.45) * dt;
      const dLim = ROAD_HALF - 1.2;
      const dLow = MAP.divided ? 1.2 : -dLim;
      if (a.d > dLim) { a.d = dLim; if (a.vd > 0) a.vd *= -0.3; a.vs *= 0.75; }
      else if (a.d < dLow) { a.d = dLow; if (a.vd < 0) a.vd *= -0.3; a.vs *= 0.75; }
      if (a.knockT <= 0) {
        a.speed = Math.max(0, a.speed + a.vs); // keep the speed it is sliding at; the nose straightens as it drives off
        a.vs = 0; a.vd = 0; a.yawRate = 0; a.thinkT = 0; a.vLat = 0; a.boostT = 0;
        a.targetD = clamp(a.d, AI_LO + 0.1, ROAD_HALF - 1.3); a.path.fill(a.targetD);
      }
      if (a.finish == null && a.s >= world.finishS) a.finish = race.time;
      roadAt(a.s, a.d, _T);
      placeOnRoad(a.group, _T, _T.a + a.yawOff);
      a.car.wheels.forEach((w) => { if (w.front) w.pivot.rotation.y = 0; if (w.spin) w.spin.rotation.x += (a.speed / CAR.wheelR) * dt; });
      a.prog = a.s;
      continue;
    }
    a.thinkT -= dt;
    const ang0 = roadAngle(a.s);
    const angA = roadAngle(Math.min(a.s + 20, L));
    const racing = race.state === 'RACE';
    a.boostCool -= dt;
    if (racing) a.fuel = Math.max(0, a.fuel - (0.38 + (a.boostT > 0 ? 5.2 : 0)) * LONG * dt); // burns like the player's
    if (a.boostT > 0) { a.boostT -= dt; if (a.boostT <= 0 || a.fuel <= 0 || !racing) { a.boostT = 0; a.boostCool = rand(1.5, 4); } }
    const boosting = a.boostT > 0;
    setFlames(a.car, boosting, dt);
    let vTarget = Math.min(a.vmax * 1.5, aiBendV(a.s)); // the motor sets its own top speed
    if (a.hitT > 0) { a.hitT -= dt; vTarget *= 0.9; }
    if (race.state === 'COUNTDOWN' || race.state === 'TITLE') vTarget = 0;
    if (race.state === 'FINISHED' || race.state === 'RESULT') vTarget = Math.min(vTarget, 16);
    if (a.thinkT <= 0 && racing) { aiThink(a); a.thinkT = 0.08 + rand(0, 0.04); }
    vTarget = Math.min(vTarget, aiClearSpeed(a));
    a.car.brake(a.speed > vTarget + 0.6 || race.state === 'COUNTDOWN', dt, hazardOn(a));
    // the player's gearbox and motor: drive is cut for each shift, and hills push as hard (see updatePlayer)
    const T = CarPhysics.CFG, kmh = a.speed * KMH;
    a.shiftT = Math.max(0, a.shiftT - dt);
    if (a.gear < 6 && kmh >= T.GEAR_TOPS[a.gear - 1] - 0.3) { a.gear++; a.shiftT = T.SHIFT_UP_T * (0.82 + 0.18 * (a.gear - 2) / 4); }
    else if (a.gear > 1 && kmh <= T.GEAR_TOPS[a.gear - 2] * T.GEAR_DOWN) a.gear--;
    a.load = a.shiftT > 0 || a.speed > vTarget + 0.3 || !racing ? 0 : 1;
    // the player's slipstream and close calls: a tow from behind, nitro for shaving past
    let tow = 0;
    if (racing) aiEachObstacle(a, 40, (o, ds) => {
      const side = Math.abs(o.d - a.d), gap = side - a.halfWid - o.halfWid - 0.25, m = ds - o.halfLen - a.halfLen;
      if (!(o.dir < 0) && a.speed > 20 && m > 0 && m < 22 && side < o.halfWid + 0.5) tow = 1;
      if (a.speed > 12 && ds <= 0 && ds + (a.speed - aiObsSpeed(o)) * dt > 0 && gap > -0.05 && gap < 1.15) a.fuel = Math.min(100, a.fuel + 2 * LONG);
    });
    a.draft = damp(a.draft, tow, tow ? 1.6 : 2.5, dt);
    if (a.speed < vTarget) {
      const acc = (a.shiftT > 0 ? -T.SHIFT_DRAG - CarPhysics.drag(a.speed) : CarPhysics.motor(a.speed, boosting, a.gear)) - T.G * gradeAt(a.s) * 2.4 + a.draft * 3.2;
      a.speed = clamp(a.speed + acc * dt, 0, vTarget);
    } else a.speed = Math.max(vTarget, a.speed - AI_BRAKE * dt);
    // steer laterally
    const mLat = Math.min(6.5, 1.2 + a.speed * 0.2);
    a.vLat = damp(a.vLat, clamp((a.targetD - a.d) * 3.2, -mLat, mLat), 11, dt);
    a.d += a.vLat * dt;
    a.d = clamp(a.d, AI_LO, ROAD_HALF - 1.25);
    if (a.speed > 0.01) a.s += a.speed * dt;
    if (a.finish == null && a.s >= world.finishS) a.finish = race.time;
    roadAt(a.s, a.d, _T);
    // nose follows the lane change, body leans out of it and out of bends
    const slide = a.vLat, body = a.car.bodyG.rotation;
    a.yawV = damp(a.yawV || 0, a.speed > 4 ? Math.atan2(slide, a.speed + 6) : 0, 6, dt);
    a.yawOff = damp(a.yawOff, 0, 3, dt);
    placeOnRoad(a.group, _T, _T.a + a.yawV + a.yawOff);
    const bend = wrapAngle(angA - ang0) / 20 * a.speed;
    body.z = damp(body.z, clamp(a.speed * bend * 0.0024 + slide * 0.014, -0.08, 0.08), 7, dt);
    body.x = damp(body.x, clamp((a.speed - (a.prevV === undefined ? a.speed : a.prevV)) / dt * -0.0034, -0.04, 0.05), 7, dt); a.prevV = a.speed;
    a.car.wheels.forEach((w) => { if (w.front) w.pivot.rotation.y = clamp(slide * 0.09 + bend * 0.25, -0.3, 0.3); if (w.spin) w.spin.rotation.x += (a.speed / CAR.wheelR) * dt; });
    a.prog = a.s;
  }
}

/* ---------------------------------------------------------
   TRAFFIC
   --------------------------------------------------------- */
/* nearest vehicle ahead of traffic car `e` in its lane (drives car-following).
   Uses the per-frame s-sorted traffic list and active-crosser list (set in updateTraffic) so it only visits nearby cars
   instead of scanning the whole fleet and every pedestrian for every vehicle. */
let _trafficSorted = [], _crossers = [], _trafficMaxLen = Math.max(...Object.values(TRAFFIC_DEFS).map((d) => d.l));
function _lowerBoundS(arr, s) {
  let lo = 0, hi = arr.length;
  while (lo < hi) { const mid = (lo + hi) >> 1; if (arr[mid].s < s) lo = mid + 1; else hi = mid; }
  return lo;
}
function trafficObstacleAhead(e, maxLook) {
  let best = null, bestGap = maxLook;
  const eDir = e.dir, arr = _trafficSorted, N = arr.length;
  const reach = maxLook + (e.len + _trafficMaxLen) * 0.5;
  if (eDir > 0) {
    let i = _lowerBoundS(arr, e.s);
    while (i < N && arr[i].s <= e.s) i++;
    for (; i < N; i++) {
      const o = arr[i], ds = o.s - e.s;
      if (ds > reach) break;
      if (o === e || o.dir !== 1) continue;
      if (ds - (e.len + o.len) * 0.5 > bestGap) continue;
      if (Math.abs(o.d - e.d) > 2.3) continue;
      const gap = ds - (e.len + o.len) * 0.5;
      if (gap < bestGap) { bestGap = gap; best = o; }
    }
  } else {
    let i = _lowerBoundS(arr, e.s) - 1;
    while (i >= 0 && arr[i].s >= e.s) i--;
    for (; i >= 0; i--) {
      const o = arr[i], ds = e.s - o.s;
      if (ds > reach) break;
      if (o === e || o.dir !== -1) continue;
      if (ds - (e.len + o.len) * 0.5 > bestGap) continue;
      if (Math.abs(o.d - e.d) > 2.3) continue;
      const gap = ds - (e.len + o.len) * 0.5;
      if (gap < bestGap) { bestGap = gap; best = o; }
    }
  }
  // yielding to jaywalkers on the carriageway
  for (const pd of _crossers) {
    const ds = (pd.s - e.s) * eDir;
    if (ds <= 0 || ds - e.len * 0.5 > bestGap) continue;
    if (Math.abs(pd.d - e.d) > 1.9) continue;
    const gap = ds - e.len * 0.5 - 0.35;
    if (gap < bestGap) { bestGap = gap; best = pd; }
  }
  if (eDir > 0) {
    // AI racers travel in +s; the player too
    for (const a of rivals()) {
      const ds = a.s - e.s;
      if (ds <= 0 || ds - (e.len + a.len) * 0.5 > bestGap) continue;
      if (Math.abs(a.d - e.d) > 2.15) continue;
      const gap = ds - (e.len + a.len) * 0.5;
      if (gap < bestGap) { bestGap = gap; best = a; }
    }
    const ds = P.s - e.s;
    if (ds > 0 && Math.abs(P.d - e.d) < 2.15) {
      const gap = ds - (e.len + 4.0) * 0.5;
      if (gap < bestGap) { bestGap = gap; best = playerRacer; }
    }
  } else {
    // oncoming traffic only yields to racers (wrongly) in its lane ahead of it
    for (const a of rivals()) {
      const ds = (a.s - e.s) * eDir, gap = ds - (e.len + a.len) * 0.5;
      if (ds > 0 && gap < bestGap && Math.abs(a.d - e.d) < 2.2) { bestGap = gap; best = a; }
    }
    const ds = (P.s - e.s) * eDir;
    if (ds > 0 && Math.abs(P.d - e.d) < 2.2) {
      const gap = ds - (e.len + 4.0) * 0.5;
      if (gap < bestGap) { bestGap = gap; best = playerRacer; }
    }
  }
  return best ? { o: best, gap: Math.max(0.25, bestGap) } : null;
}
/* three abreast across the race lanes closes the whole carriageway and leaves an AI behind no gap to thread.
   When a middle-lane car has a vehicle alongside on each side for a moment, pick whichever of the three has the
   clearest road ahead and let it pull out in front: that staggers the wall into a passable formation. */
const WALL_HOLD = 0.45, WALL_CLEAR_AHEAD = 32, WALL_BOOST_MAX = 28;
function trafficBreakWall(e, dt) {
  if (e.dir !== 1 || e.laneIdx !== 1 || e.knockT > 0 || e.pull > 0) { e.wallT = 0; return; }
  const arr = _trafficSorted, n = arr.length, span = (e.len + _trafficMaxLen) * 0.5 + 5;
  let inner = null, outer = null;
  for (let i = _lowerBoundS(arr, e.s - span); i < n && arr[i].s <= e.s + span; i++) {
    const o = arr[i];
    if (o === e || o.dir !== 1 || o.knockT > 0 || o.pull > 0 || o.wallBoostT > 0) continue;
    if (Math.abs(o.s - e.s) > (e.len + o.len) * 0.5 + 3.5) continue;
    if (o.d < e.d - 2.0) inner = o; else if (o.d > e.d + 2.0) outer = o;
  }
  // a boosted car is already pulling ahead; let it finish before starting another
  if (!inner || !outer) { e.wallT = Math.max(0, e.wallT - dt * 2); return; }
  e.wallT += dt;
  if (e.wallT < WALL_HOLD) return;
  e.wallT = 0;
  let pick = null, best = -1e9, maxV = Math.max(e.speed, inner.speed, outer.speed);
  for (const c of [e, inner, outer]) {
    if (c.wallBoostT > 0) return;
    const ob = trafficObstacleAhead(c, 140);
    const gap = ob ? ob.gap : 140;
    const score = gap + c.baseSpeed * 1.5 + (c.speed - maxV) * 2; // open road first, then the quicker car
    if (score > best) { best = score; pick = c; }
  }
  if (!pick) return;
  pick.wallBoostT = 8; // capped by the distance check in updateTraffic
  pick.wallBoostV = Math.min(WALL_BOOST_MAX, Math.max(pick.baseSpeed + 8, maxV + 6, 20));
  const others = [e, inner, outer].filter((c) => c !== pick);
  pick.wallBoostA = others[0]; pick.wallBoostB = others[1];
}
function obsSpeedForTraffic(o) {
  if (o.isPlayer) return Math.max(0, P.vF);
  if (o.isPed) return 0.4;
  return Math.max(0, o.speed + (o.dir || 1) * (o.vs || 0)); // vs: sliding after a knock
}

/* traffic ↔ traffic and traffic ↔ AI racer physical collisions (so nothing phases through anything) */
function collideTrafficPair(e, o) {
  if (Math.abs(o.s - e.s) > 19 || Math.abs(o.d - e.d) > 2.9) return;
  const ds = o.s - e.s, dd = o.d - e.d;
  const oS = (e.len + o.len) * 0.5 * 0.9 - Math.abs(ds);
  const oD = (e.wid + o.wid) * 0.5 * 0.9 - Math.abs(dd);
  if (oS <= 0 || oD <= 0) return;
  if (oS < oD * 1.3) {
    if (e.dir === o.dir) {
      const oAhead = ds * e.dir > 0;
      const rear = oAhead ? e : o, front = oAhead ? o : e;
      rear.s -= rear.dir * oS * 0.5; front.s += front.dir * oS * 0.5;
      // rear matches the slower car in front, front gets a little shove
      if (rear.speed > front.speed) rear.speed = front.speed;
      front.speed = Math.min(front.baseSpeed + 2.5, front.speed + 0.5);
    } else {
      // opposite directions (rare, after a big shove): both recoil & lose speed
      e.s += (ds >= 0 ? -1 : 1) * oS * 0.5; o.s -= (ds >= 0 ? -1 : 1) * oS * 0.5;
      e.speed *= 0.6; o.speed *= 0.6;
    }
  } else {
    const sgn = Math.sign(dd) || 1;
    e.d -= sgn * oD * 0.5; o.d += sgn * oD * 0.5;
    e.speed *= 0.97; o.speed *= 0.97;
  }
}
function collideTrafficRacer(e, a) {
  if (Math.abs(a.s - e.s) > 15 || Math.abs(a.d - e.d) > 2.8) return;
  const ds = a.s - e.s, dd = a.d - e.d;
  const oS = (e.len + a.len) * 0.5 * 0.9 - Math.abs(ds);
  const oD = (e.wid + a.wid) * 0.5 * 0.9 - Math.abs(dd);
  if (oS <= 0 || oD <= 0) return;
  if (oS < oD * 1.3) {
    const sgn = Math.sign(ds) || 1;
    a.s += sgn * oS * 0.6; e.s -= sgn * oS * 0.5;
    if (e.dir > 0) {
      if (ds > 0) {
        // AI racer is ahead: traffic rammed it → traffic backs off, racer gets a small shove
        e.speed = Math.min(e.speed, Math.max(0, a.speed * 0.88));
        a.speed = Math.min(a.vmax * 1.03, a.speed + Math.max(0, e.speed * 0.2));
      } else {
        // racer rear-ended traffic → racer slows a lot, traffic is shunted a bit
        a.speed = Math.min(a.speed, Math.max(e.speed * 0.95, a.speed * 0.72));
        e.speed = Math.min(e.baseSpeed + 3.5, Math.max(e.speed, a.speed * 0.98 + 0.5));
      }
    } else {
      // head-on with oncoming traffic: both nearly stop
      a.speed *= 0.5; e.speed *= 0.5;
    }
  } else {
    const sgn = Math.sign(dd) || 1;
    a.d += sgn * oD * 0.6; e.d -= sgn * oD * 0.45;
    if (a.hitT <= 0) { a.speed *= 0.95; e.speed *= 0.96; } // once per contact: every frame ground both to a halt
  }
  a.d = clamp(a.d, AI_LO, ROAD_HALF - 1.2);
  a.thinkT = 0; a.hitT = Math.max(a.hitT, 0.5);
}
function resolveTrafficWorldCollisions() {
  // sweep the s-sorted fleet: only neighbours within 19 m can overlap (was an all-pairs loop of ~50k checks/frame)
  const T = traffic.slice().sort((a, b) => a.s - b.s), N = T.length;
  for (let i = 0; i < N; i++) {
    const e = T[i];
    for (const a of aiRacers) {
      if (Math.abs(a.s - e.s) <= 15 && Math.abs(a.d - e.d) <= 2.8) collideTrafficRacer(e, a);
    }
    for (let j = i + 1; j < N; j++) {
      const o = T[j];
      if (o.s - e.s > 19) break;
      if (Math.abs(o.d - e.d) > 2.9) continue;
      collideTrafficPair(e, o);
    }
  }
}

/* free to move into lane index `li` of e.lanes? (no traffic in the gap we'd move into) */
function laneClearFor(e, li) {
  const targetD = e.lanes[li];
  for (const o of traffic) {
    if (o === e || o.dir !== e.dir) continue;
    if (Math.abs(o.d - targetD) > 2.35) continue;
    const ds = (o.s - e.s) * e.dir;
    const ahead = (e.len + o.len) * 0.5 + 11 + e.speed * 0.55;
    const behind = (e.len + o.len) * 0.5 + 7 + e.speed * 0.3;
    if (ds > -behind && ds < ahead) return false;
  }
  return true;
}

const LONG = Math.min(1, 3400 / L); // a tank and a car body last one race, however long the route is
/* kerb to kerb, or this vehicle's own carriageway on a divided road */
function trafficEdges(e) {
  if (!MAP.divided) return [-ROAD_HALF + 0.95, ROAD_HALF - 0.95];
  return e.dir > 0 ? [0.95, ROAD_HALF - 0.95] : [-RIGHT + 0.95, -MED - 0.95];
}

/* off the driving line, against the kerb: where a badly hit vehicle stops */
const kerbD = (e) => e.dir * ((e.dir > 0 ? ROAD_HALF : RIGHT) - e.halfWid - 0.15);

/* online guest: car `e` goes where the host says it is, carried on at its speed between snapshots */
function followHost(e, dt) {
  const n = e.net; // [s, d, ds/dt, yawOff, laneD, age]
  e.pull = 0; // pulling over is the host's business: nothing here would count it down
  if (!n) { e.s += e.dir * e.speed * dt; return; } // just hit it: our own guess until the host has heard
  const v = (n[5] += dt) < 1.5 ? n[2] : 0, k = 1 - Math.exp(-11 * dt);
  n[0] += v * dt; e.s += v * dt;
  const err = n[0] - e.s;
  if (Math.abs(err) > 200) repairCar(e.group); // wrapped round to the other end
  e.s += Math.abs(err) > 15 ? err : err * k;
  e.d += (n[1] - e.d) * k;
  e.speed = Math.max(0, e.dir * n[2]); e.vs = 0; e.yawOff = n[3]; e.laneD = n[4];
  e.brk = e.speed < 0.3;
}

function updateTraffic(dt) {
  const guest = net.guest();
  // spatial snapshots for this frame: s-sorted fleet + pedestrians actually crossing the carriageway
  _trafficSorted = traffic.slice().sort((a, b) => a.s - b.s);
  _crossers = [];
  for (const pd of peds) if (pd.kind === 'crosser' && pd.state === 'walk' && pedIsOnRoad(pd)) _crossers.push(pd);
  // 1) car-following (IDM) + simple lane changes when stuck behind a slow vehicle
  for (const e of traffic) {
    if (e.hazT > 0) e.hazT -= dt;
    if (e.hold > 0) e.hold -= dt;
    if (e.wallBoostT > 0) {
      e.wallBoostT -= dt;
      const a = e.wallBoostA, b = e.wallBoostB;
      if (e.wallBoostT <= 0 || !a || !b || (e.s > a.s + WALL_CLEAR_AHEAD && e.s > b.s + WALL_CLEAR_AHEAD)) {
        e.wallBoostT = 0; e.wallBoostA = e.wallBoostB = null;
      }
    }
    if (guest && !(e.knockT > 0)) { followHost(e, dt); continue; }
    // knocked by a collision: slide sideways / spin / brake out of shape, then merge into the nearest lane
    if (e.knockT > 0) {
      e.knockT -= dt; e.brk = true;
      e.s += (e.dir * e.speed + e.vs) * dt;
      e.d += e.vd * dt;
      e.vs *= Math.exp(-1.75 * dt);
      e.vd *= Math.exp(-2.3 * dt);
      e.speed = Math.max(0, e.speed - (6 + Math.abs(e.yawOff) * 7) * dt);
      e.yawOff += e.yawRate * dt;
      e.yawRate += (-e.yawOff * 2.6 - e.yawRate * 1.45) * dt;
      const [dLow, dLim] = trafficEdges(e);
      if (e.d > dLim) { e.d = dLim; if (e.vd > 0) e.vd *= -0.25; e.vs *= 0.7; }
      else if (e.d < dLow) { e.d = dLow; if (e.vd < 0) e.vd *= -0.25; e.vs *= 0.7; }
      if (e.knockT <= 0) {
        // keep the speed it is sliding at: stopping dead here would make the car behind hit it all over again
        e.speed = Math.max(0, e.speed + e.dir * e.vs);
        e.vs = 0; e.vd = 0; e.yawRate = 0; e.lcTimer = 0; e.lcCool = 2; // yawOff eases out below as it drives off
        // nearest lane, but out of the player's way if they are right behind
        const pushed = e.dir > 0 && e.s > P.s && e.s - P.s < 15;
        let bi = 0, bd = 1e9;
        e.lanes.forEach((l, li) => { const d2 = Math.abs(l - e.d) + (pushed && Math.abs(l - P.d) < 2 ? 4 : 0); if (d2 < bd) { bd = d2; bi = li; } });
        e.laneIdx = bi; e.laneD = e.lanes[bi];
        if (e.pull > 0) { e.laneIdx = 2; e.laneD = kerbD(e); }
      }
      continue;
    }
    e.yawOff = damp(e.yawOff, 0, 3, dt);
    trafficBreakWall(e, dt);
    let v0 = Math.min(e.baseSpeed, bendV(e.s) * 0.8);
    if (Math.abs(e.yawOff) > 0.2) v0 = Math.min(v0, 5); // straighten up first
    if (e.pull > 0) { // badly hit: roll to the kerb, stand there with the hazards on, then carry on (also when someone is in the way of the kerb)
      const parked = Math.abs(e.d - e.laneD) < 0.3;
      v0 = parked ? 0.01 : 5;
      if ((parked || e.speed < 1.5) && (e.pull -= dt) <= 0) e.laneD = e.lanes[e.laneIdx];
    }
    if (e.wallBoostT > 0) v0 = Math.max(v0, e.wallBoostV); // pulling ahead to break a three-lane wall
    const obs = trafficObstacleAhead(e, 30 + e.speed * 2.4);
    let acc;
    if (obs) {
      const vObs = obsSpeedForTraffic(obs.o);
      const dv = e.speed - vObs;
      const sStar = 2.6 + Math.max(0, e.speed * 1.1 + (e.speed * dv) / (2 * Math.sqrt(1.5 * 2.6)));
      const g = Math.max(0.3, obs.gap);
      acc = 1.5 * (1 - Math.pow(e.speed / v0, 4) - (sStar / g) * (sStar / g));
    } else {
      acc = 1.5 * (1 - Math.pow(e.speed / v0, 4));
    }
    acc = clamp(acc, !obs && (e.pull > 0 || e.yawOff > 0.2 || e.yawOff < -0.2) ? -4 : -10, 1.8);
    if (e.wallBoostT > 0 && !obs) acc = Math.min(4.5, acc + 2.6); // clear road: get past the other two promptly
    e.brk = acc < -1.3 || e.speed < 0.3;
    e.speed = clamp(e.speed + acc * dt, 0, Math.max(v0 + 3.5, e.speed));
    e.s += e.dir * e.speed * dt;

    // blocked for a while → try to change into a free adjacent lane (like real traffic overtaking a slow bus)
    e.lcCool -= dt;
    const blocked = obs && obs.gap < 10 && e.speed < v0 * 0.75;
    // a crashed or parked vehicle in the lane we are heading for: go round it early
    const wreck = obs && !(e.pull > 0) && obs.gap < 50 && (obs.o.knockT > 0 || obs.o.pull > 0) && Math.abs(obs.o.d - e.laneD) < 2.3;
    if (wreck) { e.lcTimer = 2; e.lcCool = 0; }
    if (blocked) e.lcTimer += dt; else e.lcTimer = Math.max(0, e.lcTimer - dt * 2);
    if (e.lcTimer > 1.0 && e.lcCool <= 0 && !(e.pull > 0)) {
      const order = wreck || Math.random() < 0.5 ? [-1, 1] : [1, -1]; // pass a wreck on the inside: it is heading for the kerb
      let moved = false;
      for (const off of order) {
        const li = e.laneIdx + off;
        if (li < 0 || li >= e.lanes.length) continue;
        if (!laneClearFor(e, li)) continue;
        e.laneIdx = li; e.laneD = e.lanes[li]; e.lcCool = 5 + rand(0, 5); moved = true;
        break;
      }
      e.lcTimer = 0;
      if (!moved) e.lcCool = 0.35 + rand(0, 0.4);
    }
  }
  // 2) physical collisions between traffic cars and with AI racers
  if (!guest) resolveTrafficWorldCollisions();
  // 3) wrap around + sync visuals (+ instanced headlight beams & lamp glows)
  for (let ti = 0; ti < traffic.length; ti++) {
    const e = traffic[ti];
    if (!guest && e.dir > 0 && e.s > L + 55) { e.s = -28 - rand(0, 22); e.relPrev = 0; e.hazT = 0; e.pull = 0; repairCar(e.group); }
    else if (!guest && e.dir < 0 && e.s < -45) { e.s = L + 50 + rand(0, 22); e.relPrev = 0; e.hazT = 0; e.pull = 0; repairCar(e.group); }
    const lost = e.d * e.dir < 0 || e.pull > 0, tMax = e.d * e.dir < 0 ? 0.7 : 0.2; // knocked onto the wrong side, or heading for the kerb: get out of the way
    const turn = e.knockT > 0 ? 0 : e.dir * clamp((e.laneD - e.d) * 1.15 / Math.max(e.speed, 6), -tMax, tMax); // nose into the lane change
    // sideways only as fast as it can steer there: a car pulling away does not slide across the road
    if (!guest && e.knockT <= 0) { const m = ((lost ? 2 : 0.4) + e.speed * 0.32) * dt; e.d += clamp(damp(e.d, e.laneD, 1.15, dt) - e.d, -m, m); }
    const [dLo, dHi] = trafficEdges(e); e.d = clamp(e.d, dLo, dHi); // a rival's shove can't put it in the median
    roadAt(e.s, e.d, _T);
    placeOnRoad(e.group, _T, _T.a + (e.dir < 0 ? Math.PI : 0) + e.yawOff + turn);
    // where the oncoming carriageway runs somewhere else (the U-turn's legs) its traffic is out of sight
    const gone = e.dir < 0 && within(MAP.oneWay, e.s, 6);
    e.group.visible = !gone && (!MAP.divided || Math.hypot(e.group.position.x - P.x, e.group.position.z - P.z) < 640); // fog hides everything past 620 m
    if (gone) e.group.position.y = -60;
    e.group.userData.roll += (e.speed + e.dir * e.vs) * dt; // wheels turn with the road speed, slides included
    if (trafficBeams) updateTrafficLight(ti, e, e.group.rotation.y);
  }
  if (trafficBeams) { updateTrafficWheels(); trafficBeams.instanceMatrix.needsUpdate = true; trafficLamps.instanceMatrix.needsUpdate = true; }
}

/* ---------------------------------------------------------
   COLLISIONS / NEAR MISSES
   --------------------------------------------------------- */
function sparkAt(x, y, z) {
  sparkPool.spawn(x, y, z, P.vx * 0.55 + rand(-3.5, 3.5), rand(1.5, 4.5), P.vz * 0.55 + rand(-3.5, 3.5), rand(0.3, 0.65), rand(0.07, 0.13), 0.03, 1, -14, 0.6);
}
function spawnCrashSparks(x, y, z, count) {
  for (let i = 0; i < count; i++) sparkAt(x, y, z);
}
/* metal rubbing along something at road point (s, d): a steady shower, thicker the faster it slides */
function scrapeSparks(s, d, y, speed) {
  if (speed < 3 || P.rubCool > 0) return;
  P.rubCool = 0.03;
  roadAt(s, d, _T);
  spawnCrashSparks(_T.x, y, _T.z, Math.round(clamp(speed * 0.35, 2, 8)));
}
/* ---------- impact physics: vehicle masses (kg) + a momentum-based impulse model ---------- */
/* CAR_MASS (1400 kg) now lives in 27_rapier_car.js, next to the Rapier chassis */
const TRAFFIC_MASS = { car: 1350, rickshaw: 420, truck: 5200, bus: 9500 };
const KNOCK_TIME = 2.2; // seconds a struck vehicle slides / spins before regaining grip
const SLOW_TIME = 0.35; // real seconds of slow motion after a big hit

/* dent `group` at road offset (ds, dd) from its centre, pushed along (is, id); `r` = its heading relative to the road */
function dentAt(group, r, ds, dd, is, id, hit) {
  const c = Math.cos(r), s = Math.sin(r);
  dentCar(group, dd * c - ds * s, ds * c + dd * s, id * c - is * s, is * c + id * s, hit);
  if (group === playerCar.group) headlight.intensity = [2.4, 1.4, 1.4, 0.6][group.userData.lamps & 3];
}

function collideWith(ent) {
  // airborne high enough → cleanly fly over low vehicles (cars, AI racers)
  if (Math.abs(P.y - (ent.y || 0)) > clearHeightOf(ent)) return;
  const ds = ent.s - P.s, dd = ent.d - P.d;
  const oS = (P.halfLen + ent.halfLen) * 0.94 - Math.abs(ds);
  const oD = (P.halfWid + ent.halfWid) * 0.92 - Math.abs(dd);
  if (oS <= 0 || oD <= 0) return;
  const isTraffic = ent.dir !== undefined;
  const isRacer = !isTraffic; // AI racer wrapper
  const i = P.si;
  const TX = route.TX[i], TZ = route.TZ[i], NX = route.NX[i], NZ = route.NZ[i];
  // contact normal on the player (world), pointing away from the other vehicle
  let pushS = 0, pushD = 0;
  // the shallower overlap is the side that touched, but at speed one frame already drives the nose a metre in:
  // then it is the axis that would have made contact last
  const cS = Math.abs(P.vx * TX + P.vz * TZ - (isTraffic ? ent.dir : 1) * ent.speed - (ent.vs || 0)), cD = Math.abs(P.vx * NX + P.vz * NZ - (ent.vd || 0));
  if (oS < oD || (oD > 0.35 && oS / Math.max(cS, 1) < oD / Math.max(cD, 1))) pushS = -(ds >= 0 ? 1 : -1) * (oS + 0.03);
  else pushD = -(dd >= 0 ? 1 : -1) * (oD + 0.03);
  const wpx = TX * pushS + NX * pushD, wpz = TZ * pushS + NZ * pushD;
  const pl = Math.hypot(wpx, wpz) || 1;
  const nx = wpx / pl, nz = wpz / pl;
  // split the positional correction between both bodies (both get moved apart)
  P.x += wpx * 0.55; P.z += wpz * 0.55;
  ent.s -= pushS * 0.55;
  const [dLo, dHi] = isTraffic ? trafficEdges(ent) : [Math.min(0.8, AI_LO), ROAD_HALF - 1.0];
  ent.d = clamp(ent.d - pushD * 0.55, dLo, dHi);
  // masses + velocities (including any existing knock dynamics)
  const mP = CAR_MASS;
  const mE = isRacer ? CAR_MASS : (TRAFFIC_MASS[ent.kind] || 1400);
  const ang = roadAngle(ent.s);
  const eTX = Math.sin(ang), eTZ = Math.cos(ang), eNX = eTZ, eNZ = -eTX;
  const entVs = ent.vs || 0, entVd = ent.vd || 0;
  const evs = isTraffic ? (ent.dir * ent.speed + entVs) : (ent.speed + entVs);
  const evx = eTX * evs + eNX * entVd, evz = eTZ * evs + eNZ * entVd;
  // closing speed along the contact normal (negative = approaching)
  const vn = (P.vx - evx) * nx + (P.vz - evz) * nz;
  const hit = Math.max(0, -vn), rub = Math.abs((P.vx - evx) * -nz + (P.vz - evz) * nx); // how hard into it, how fast along it
  if (vn < 0 && !(ent.bumpT > 0)) {
    const eRest = 0.08, mEff = 1 / (1 / mP + 1 / mE);
    let j = -(1 + eRest) * vn * mEff;             // normal impulse (kg·m/s)
    // equal & opposite linear impulse: player ...
    P.vx += nx * (j / mP); P.vz += nz * (j / mP);
    // ... and the other vehicle (pushed away from us)
    let dvx = -nx * (j / mE), dvz = -nz * (j / mE);
    // cap how hard the player can be thrown straight BACK along the normal;
    // the momentum we don't take goes into punting the other vehicle instead
    const vnAfter = P.vx * nx + P.vz * nz;
    const maxAway = 0.8 + Math.min(2.2, Math.abs(vn) * 0.12);
    if (vnAfter > maxAway) {
      const excessV = vnAfter - maxAway;
      P.vx -= nx * excessV; P.vz -= nz * excessV;
      const extraJ = excessV * mP;
      dvx -= nx * (extraJ / mE); dvz -= nz * (extraJ / mE);
      j += extraJ;
    }
    // tangential friction: rubbing along the contact scrubs a little speed and slides both bodies
    const tx = -nz, tz = nx;
    const vt = (P.vx - evx) * tx + (P.vz - evz) * tz;
    const jt = clamp(vt * mEff, -0.18 * j, 0.18 * j);
    P.vx -= tx * (jt / mP); P.vz -= tz * (jt / mP);
    dvx += tx * (jt / mE); dvz += tz * (jt / mE);
    // yaw whips from offset hits (which corner got hit decides which way each car rotates)
    const eSideSign = Math.sign(dd || 1);              // other vehicle on our left (+) / right (-)
    const entAhead = ds > 0 ? 1 : -1;
    const yawKick = -eSideSign * entAhead * (j / mP) * 0.055;
    P.spinVel = clamp(P.spinVel + yawKick, -2.2, 2.2);
    CarPhysics.addYawKick(yawKick);                    // yaw whip on the Rapier chassis (decays ~0.7 s)
    const pSideOfE = Math.sign(P.d - ent.d || 1);       // we are on its left (+) / right (-)
    const pAheadOfE = ((P.s - ent.s) * (isTraffic ? ent.dir : 1)) > 0 ? 1 : -1;
    const yawKickE = clamp(pSideOfE * pAheadOfE * (j / mE) * 0.085, -3.4, 3.4);
    // hand the impulse to the other vehicle in road coordinates: vs = extra ds/dt along +s, vd = lateral (left +)
    const dvF = dvx * eTX + dvz * eTZ;
    const dvL = dvx * eNX + dvz * eNZ;
    // Only a real blow knocks it out of shape, and only a harder one restarts the clock on a car that is sliding or still recovering:
    // leaning on it used to restart knockT every frame, so it never got its grip back.
    const shaken = ent.knockT > 0 || ent.pull > 0 || Math.abs(ent.yawOff) > 0.1;
    if (hit > (shaken ? 6 : 3)) ent.knockT = Math.max(ent.knockT || 0, KNOCK_TIME * (0.82 + Math.min(0.45, Math.abs(dvF) * 0.014)));
    if (ent.knockT > 0) {
      ent.vs = clamp(entVs + dvF, -32, 28);
      ent.vd = clamp(entVd + dvL, -13, 13);
      ent.yawRate = clamp((ent.yawRate || 0) + yawKickE, -5.2, 5.2);
    } else { // a nudge: it stays under control (vs, vd are only used while knocked) and can't be pushed past its own pace, or at all while pulling over
      ent.speed = clamp(ent.speed + (isTraffic ? ent.dir : 1) * dvF, 0, Math.max(ent.speed, ent.pull > 0 ? 0 : isTraffic ? ent.baseSpeed : ent.vmax));
    }
    if (ent.id) net.bump(ent, dvx, dvz);
    if (isRacer) { ent.hitT = 0.9; ent.thinkT = 0; }
    else if (hit > 9) ent.pull = rand(3, 6);
  }
  // contact point: the middle of the overlap, in road coordinates
  const cs = (Math.max(P.s - P.halfLen, ent.s - ent.halfLen) + Math.min(P.s + P.halfLen, ent.s + ent.halfLen)) / 2;
  const cd = (Math.max(P.d - P.halfWid, ent.d - ent.halfWid) + Math.min(P.d + P.halfWid, ent.d + ent.halfWid)) / 2;
  if (race.state === 'RACE') scrapeSparks(cs, cd, P.y + 0.6, hit + rub);
  // damage, sparks, glass, shake, sound: all follow how hard the hit was, so a scrape at any speed stays a scrape.
  // Throttled per impact, unless a much harder one follows (a brush, then the crash).
  const pow = hit + Math.min(2.5, rub * 0.1);
  if (vn < 0 && pow > 1.8 && (P.hitCool <= 0 || pow > P.hitPow + 4) && race.state !== 'COUNTDOWN') {
    const crash = pow > 4.5, big = hit > 11;
    // condition off (stays at 100, so no slowdown or engine smoke either):
    // const dmg = clamp(pow * 0.34 - 0.4, 0.3, 14);
    // P.condition = Math.max(0, P.condition - dmg * LONG);
    P.hitCool = 0.45; P.hitPow = pow; P.combo = 0; P.comboT = 0;
    P.camShake = Math.max(P.camShake, clamp(pow * 0.055 - 0.05, 0.04, 1.5));
    audio.crash(clamp(pow / 18, 0.3, 1.3));
    const is = Math.sign(pushS), id = Math.sign(pushD);
    dentAt(playerCar.group, P.heading - ang, cs - P.s, cd - P.d, is, id, hit);
    dentAt(ent.group, ent.yawOff + (ent.dir < 0 ? Math.PI : 0), cs - ent.s, cd - ent.d, -is, -id, hit);
    roadAt(cs, cd, _T);
    spawnCrashSparks(_T.x, P.y + 0.8, _T.z, Math.round(clamp(pow * 1.8, 3, 40)));
    if (hit > 6) debris.burst(cs, cd, P.vx * TX + P.vz * TZ, P.vx * NX + P.vz * NZ, hit, Math.round(clamp(hit * 1.2, 8, 30)), PLAYER_COLOR);
    if (hit > 8) ent.hazT = 6;
    if (big && !net.racing) P.slowT = SLOW_TIME; // online the others' clocks keep running
    if (crash) { P.crashes++; callout('CRASH!', '' /* `-${Math.max(1, Math.round(dmg * LONG))}% CONDITION` */, 'bad'); }
    if (P.driftActive) { P.driftActive = false; P.driftPts = 0; }
  }
  if (isTraffic && vn < 0) net.trafficHit(ent);
  const wr = worldToRoad(P.x, P.z, P.si);
  P.si = wr.i; P.s = wr.s; P.d = wr.d;
  // hand the positional correction + impulse to the Rapier rigid body (the other vehicle was updated above)
  CarPhysics.commit(P);
}

function checkNearMiss(ent) {
  const rel = ent.s - P.s;
  const was = ent.relPrev;
  ent.relPrev = rel;
  if (was > 0 && rel <= 0 && race.time - ent.nmCool > 1.5 && P.vF > 12) {
    const gap = Math.abs(P.d - ent.d) - (P.halfWid + ent.halfWid + 0.25);
    if (gap <= 0.25 && P.y - (ent.y || 0) > clearHeightOf(ent)) {
      // hopped clean over the vehicle
      ent.nmCool = race.time;
      P.combo = Math.min(20, P.combo + 1); P.comboT = 6;
      const pts = 150 + 25 * (P.combo - 1);
      P.score += pts; P.hops++;
      callout('HOPPED IT!', `OVER TRAFFIC · +${pts}`, 'good');
      audio.nearMiss(clamp(-(ent.d - P.d) * 0.45, -1, 1), 0.7);
      P.camShake = Math.max(P.camShake, 0.06);
    } else if (gap > -0.05 && gap < 1.15) {
      ent.nmCool = race.time;
      const cm = Math.round(gap * 100);
      const oncoming = ent.dir < 0;
      P.combo = Math.min(20, P.combo + 1); P.comboT = 6;
      const pts = Math.round((80 + 20 * (P.combo - 1)) * (oncoming ? 1.5 : 1));
      P.score += pts; P.nearMisses++;
      P.fuel = Math.min(100, P.fuel + 2 * LONG); // risk pays for nitro
      callout(oncoming ? 'ONCOMING DODGE!' : 'CLOSE CALL!', `${cm} cm · +${pts} · +FUEL`, 'good');
      // audio.nearMiss(clamp(-(ent.d - P.d) * 0.45, -1, 1), oncoming ? 1.15 : 1);
      P.camShake = Math.max(P.camShake, 0.1);
    }
  }
}

/* ---------------------------------------------------------
   RACE LOGIC (checkpoints, rank, drift, combo)
   --------------------------------------------------------- */
function updateRaceLogic(dt) {
  // collisions + near misses
  for (const e of traffic) {
    if (Math.abs(e.s - P.s) < 40) {
      collideWith(e);
      checkNearMiss(e);
    } else if (Math.abs(e.s - P.s) > 12 && e.relPrev !== 0) {
      e.relPrev = e.s - P.s;
    }
  }
  for (const a of rivals()) {
    if (Math.abs(a.s - P.s) < 30) {
      collideWith(a);
      checkNearMiss(a);
    } else if (Math.abs(a.s - P.s) > 12 && a.relPrev !== 0) {
      a.relPrev = a.s - P.s;
    }
  }

  // announce each road as the player reaches it
  const place = MAP.places[race.place];
  if (place && P.s >= place[0]) { race.place++; callout(place[1], place[2]); }

  // checkpoints
  while (race.cp < NCP && P.s >= world.checkpoints[race.cp]) {
    race.cp++;
    race.cpTimes.push(race.time);
    if (race.cp < NCP) {
      callout(`CHECKPOINT ${race.cp}/${NCP}`, `${fmtTime(race.time)} · +100`, '', true);
      P.score += 100;
      // audio.chime();
    }
  }
  if (race.cp >= NCP) { finishRace(); return; }

  // ranking (solo: against the 7 AI rivals · online: against the humans in the room)
  let rank = 1, ahead = null, behind = null;
  if (net.racing) {
    for (const r of net.racers) {
      if (r.fin != null) {
        rank++;
        if (!ahead || ahead.fin == null || r.fin < ahead.fin) ahead = { name: r.name, s: 0, fin: r.fin };
      } else if (r.dS > P.s) {
        rank++;
        if (!ahead || (ahead.fin == null && r.dS < ahead.s)) ahead = { name: r.name, s: r.dS, fin: null };
      } else if (!behind || (behind.fin == null && r.dS > behind.s)) {
        behind = { name: r.name, s: r.dS, fin: null };
      }
    }
  } else {
    for (const a of aiRacers) {
      if (a.s > P.s) { rank++; if (!ahead || a.s < ahead.s) ahead = a; }
      else { if (!behind || a.s > behind.s) behind = a; }
    }
  }
  P.rank = rank;
  if (rank !== P.lastRank) {
    if (rank < P.lastRank) {
      callout('OVERTAKE!', `POSITION ${rank} OF ${totalRacers()}`, 'good');
      audio.overtake(); P.overtakes++;
    } else if (race.time - race.overtakenCallT > 3.0 && race.time > 3) {
      callout('OVERTAKEN!', `POSITION ${rank} OF ${totalRacers()}`, 'bad');
      audio.overtaken(); race.overtakenCallT = race.time;
    }
    P.lastRank = rank;
  }
  race.ahead = ahead; race.behind = behind;

  // combo decay
  if (P.comboT > 0) { P.comboT -= dt; if (P.comboT <= 0) P.combo = 0; }

  // drift
  const slip = Math.abs(P.vL), spd = Math.abs(P.vF);
  const drifting = spd > 12 && slip > 3.0 && (P.hb || slip > 4.6);
  if (drifting) {
    if (!P.driftActive) { P.driftActive = true; P.driftPts = 0; P.driftTime = 0; }
    P.driftPts += slip * 9 * dt * (P.hb ? 1.2 : 1);
    P.driftTime += dt;
  } else if (P.driftActive) {
    P.driftActive = false;
    if (P.driftPts > 30) {
      const pts = Math.round(P.driftPts);
      P.score += pts; P.driftsBanked++; P.combo = Math.min(20, P.combo + 1); P.comboT = 6;
      const refuel = Math.min(8, Math.ceil(pts / 60)); P.fuel = Math.min(100, P.fuel + refuel * LONG);
      callout('DRIFT!', `+${pts} · +FUEL`, 'drift');
      audio.drift();
    }
    P.driftPts = 0;
  }

  // tyre smoke + sparks
  const fxd = Math.sin(P.heading), fzd = Math.cos(P.heading);
  const smokeWanted = P.grounded && (P.driftActive || (P.hb && spd > 7) || (slip > 3 && spd > 7));
  if (smokeWanted) {
    P.smokeAcc += dt * (40 + Math.min(80, Math.hypot(slip, spd) * 3.2)); // by speed, so the trail has no gaps
    while (P.smokeAcc >= 1) {
      P.smokeAcc -= 1;
      const side = Math.random() < 0.5 ? 0.91 : -0.91; // the rear wheels, where skids.lay draws
      const back = 1.4, ago = Math.random() * dt; // spread along the bit of road covered this frame
      const wx = P.x - fxd * back + fzd * side - P.vx * ago, wz = P.z - fzd * back - fxd * side - P.vz * ago;
      smokePool.spawn(
        wx + rand(-0.2, 0.2), rand(0.18, 0.4), wz + rand(-0.2, 0.2),
        -P.vx * 0.1 + rand(-0.9, 0.9), rand(0.5, 1.5), -P.vz * 0.1 + rand(-0.9, 0.9),
        rand(1.1, 1.9), rand(0.45, 0.7), rand(2.2, 3.6), rand(0.22, 0.38), 0.35, 1.5
      );
    }
  } else P.smokeAcc = 0;

  // engine smoke below 65% condition, thicker as it gets worse
  if (P.condition < 65) {
    P.engAcc += dt * lerp(16, 4, P.condition / 65);
    while (P.engAcc >= 1) {
      P.engAcc -= 1;
      enginePool.spawn(P.x - fxd * 1.3 + rand(-0.3, 0.3), P.y + 0.95, P.z - fzd * 1.3 + rand(-0.3, 0.3),
        P.vx * 0.85, rand(1.8, 3), P.vz * 0.85, rand(0.8, 1.2), 0.4, lerp(2.2, 1.2, P.condition / 65), lerp(1, 0.4, P.condition / 65), 0.2, 0.4);
    }
  }

  // wrong way
  const i = P.si;
  const dot = Math.sin(P.heading) * route.TX[i] + Math.cos(P.heading) * route.TZ[i];
  const wrong = dot < -0.3 && P.vF > 5;
  P.wrongWayT = wrong ? P.wrongWayT + dt : Math.max(0, P.wrongWayT - dt * 2);
  const showWrong = P.wrongWayT > 0.6;
  if (showWrong !== P.wrongWayShown) {
    P.wrongWayShown = showWrong;
    if (showWrong) showMsg('<span class="warn">WRONG WAY!</span>', 0); else if (!race.msgLock) showMsg('', 0);
  }
}

function finishRace() {
  race.state = 'FINISHED';
  race.time = race.time;
  P.finishTime = race.time;
  if (net.racing) {
    P.rank = net.finishRank(race.time);
    P.finishRank = P.rank;
    race.newBest = false;
    // push our finish time right away so rivals see it immediately
    net.sendState();
  } else {
    P.rank = 1 + aiRacers.filter((a) => a.s > P.s).length;
    P.finishRank = P.rank;
    // estimate finish times for AI still on course
    for (const a of aiRacers) {
      if (a.finish == null) a.finish = race.time + Math.max(0, world.finishS - a.s) / Math.max(a.speed, 9);
    }
    race.newBest = !race.best || race.time < race.best;
    if (race.newBest) { race.best = race.time; saveBest(race.time); }
  }
  race.finishT = 0;
  P.combo = 0; P.nitroActive = false;
  if (P.driftActive) { P.driftActive = false; P.driftPts = 0; }
  audio.finish();
  race.msgLock = true;
  showMsg(`<span class="${P.rank <= 3 ? 'go' : ''}">${ordinal(P.rank).toUpperCase()} PLACE</span>`, 1.9);
  P.wrongWayShown = false;
}

/* ---------------------------------------------------------
   GAME FLOW
   --------------------------------------------------------- */
function setRacerBeams(on) {
  headlight.intensity = on ? 2.4 : 0;
  playerCar.group.userData.beams.forEach((b) => { b.visible = on; });
  aiRacers.forEach((a) => a.car.group.userData.beams.forEach((b) => { b.visible = on; }));
}
function startRace(seed) {
  audio.init(); audio.resume();
  setRacerBeams(true);
  resetRace(seed);
  race.state = 'COUNTDOWN'; race.countT = 3.0; race.lastCountNum = 4;
  $('overlay-title').classList.add('hidden');
  $('overlay-result').classList.add('hidden');
  $('overlay-pause').classList.add('hidden');
  $('hud').classList.remove('hidden');
  $('hint').classList.remove('fade');
  race.msgLock = false;
  $('overlay-msg').innerHTML = '';
}
function restartToCountdown() {
  setRacerBeams(true);
  resetRace();
  race.state = 'COUNTDOWN'; race.countT = 3.0; race.lastCountNum = 4; race.msgLock = false;
  $('overlay-result').classList.add('hidden');
  $('overlay-pause').classList.add('hidden');
  $('overlay-msg').innerHTML = '';
  $('hint').classList.remove('fade');
}
function setPaused(on) {
  if (on) {
    race.paused = true;
    $('overlay-pause').classList.remove('hidden');
  } else {
    race.paused = false;
    $('overlay-pause').classList.add('hidden');
  }
  const pb = document.querySelector('#touch-ui [data-act="pause"]');
  if (pb) pb.textContent = on ? '▶' : 'II';
}

/* ---------------------------------------------------------
   MOBILE / TOUCH CONTROLS
   --------------------------------------------------------- */
function requestMobileFullscreen() {
  if (!IS_TOUCH) return;
  try {
    const el = document.documentElement;
    if (!document.fullscreenElement && el.requestFullscreen) {
      const p = el.requestFullscreen({ navigationUI: 'hide' });
      if (p && p.catch) p.catch(() => {});
    }
  } catch (e) { /* fullscreen not available */ }
  try {
    if (screen.orientation && screen.orientation.lock) {
      const p = screen.orientation.lock('landscape');
      if (p && p.catch) p.catch(() => {});
    }
  } catch (e) { /* orientation lock not available */ }
}

function initTouchControls() {
  if (IS_MOBILE) {
    const bs0 = $('btn-start'), rs0 = $('res-start'), br0 = $('btn-resume');
    if (bs0) bs0.textContent = 'TAP TO START';
    if (rs0) rs0.textContent = 'TAP TO RACE AGAIN';
    if (br0) br0.textContent = 'TAP TO RESUME';
    const tip = document.querySelector('#overlay-pause .tips');
    if (tip) tip.textContent = 'Use ↻ to restart the race.';
  }
  const bs = $('btn-start');
  if (bs) bs.addEventListener('click', (e) => {
    e.preventDefault();
    if (race.state === 'TITLE' && !net.uiOpen) { requestMobileFullscreen(); startRace(); }
  });
  const rs = $('res-start');
  if (rs) rs.addEventListener('click', (e) => {
    e.preventDefault();
    if (race.state === 'RESULT' && !net.racing) { requestMobileFullscreen(); restartToCountdown(); }
  });
  const br = $('btn-resume');
  if (br) br.addEventListener('click', (e) => { e.preventDefault(); setPaused(false); });
  const pauseOv = $('overlay-pause');
  if (pauseOv) pauseOv.addEventListener('click', (e) => { if (race.paused && e.target === pauseOv) setPaused(false); });

  const touchUi = $('touch-ui');
  if (!touchUi) return;
  touchUi.addEventListener('contextmenu', (e) => e.preventDefault());
  // held driving buttons: pointer capture keeps multi-touch steering + throttle + nitro + jump working independently.
  // The NITRO button carries data-gas: holding it presses both ShiftLeft and KeyW, so nitro alone accelerates + boosts.
  const activePointers = new Map();
  const touchHeld = Object.create(null);
  const acquire = (code) => {
    touchHeld[code] = (touchHeld[code] || 0) + 1;
    input.press(code);
  };
  const drop = (code) => {
    touchHeld[code] = Math.max(0, (touchHeld[code] || 0) - 1);
    if (!touchHeld[code]) input.release(code);
  };
  const releasePointer = (pointerId) => {
    const rec = activePointers.get(pointerId);
    if (!rec) return;
    activePointers.delete(pointerId);
    rec.btn.classList.remove('down');
    rec.codes.forEach(drop);
  };
  touchUi.querySelectorAll('[data-key]').forEach((btn) => {
    const codes = [btn.getAttribute('data-key')];
    if (btn.hasAttribute('data-gas')) codes.push('KeyW');
    btn.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      releasePointer(e.pointerId);
      try { btn.setPointerCapture(e.pointerId); } catch (err) {}
      btn.classList.add('down');
      activePointers.set(e.pointerId, { btn, codes });
      codes.forEach(acquire);
      try { if (navigator.vibrate) navigator.vibrate(5); } catch (err) { /* no haptics */ }
    });
    btn.addEventListener('lostpointercapture', (e) => releasePointer(e.pointerId));
    btn.addEventListener('dragstart', (e) => e.preventDefault());
  });
  const globalUp = (e) => releasePointer(e.pointerId);
  addEventListener('pointerup', globalUp, true);
  addEventListener('pointercancel', globalUp, true);
  addEventListener('blur', () => { for (const pid of [...activePointers.keys()]) releasePointer(pid); });
  // small action buttons: pause / restart / mute
  touchUi.addEventListener('pointerdown', (e) => {
    const btn = e.target.closest('[data-act]');
    if (!btn) return;
    e.preventDefault();
    btn.classList.add('down');
    const act = btn.getAttribute('data-act');
    if (act === 'pause') {
      if (!net.racing && (race.state === 'RACE' || race.state === 'COUNTDOWN' || race.state === 'FINISHED' || race.paused)) setPaused(!race.paused);
    } else if (act === 'restart') {
      if (!net.racing && race.state !== 'TITLE') { if (race.paused) setPaused(false); restartToCountdown(); }
    } else if (act === 'mute') {
      audio.toggleMute();
      btn.textContent = audio.muted ? '✕' : '♪';
    }
    try { if (navigator.vibrate) navigator.vibrate(7); } catch (err) { /* no haptics */ }
  });
  const clearAct = (e) => { const btn = e.target.closest && e.target.closest('[data-act]'); if (btn) btn.classList.remove('down'); };
  addEventListener('pointerup', clearAct, true);
  addEventListener('pointercancel', clearAct, true);
  // rotate hint on portrait phones
  const rh = $('rotate-hint');
  if (rh) {
    rh.addEventListener('pointerdown', (e) => { e.preventDefault(); rh.classList.add('hidden'); });
    setTimeout(() => rh.classList.add('hidden'), 10000);
  }
  if (audio.muted) { const mb = touchUi.querySelector('[data-act="mute"]'); if (mb) mb.textContent = '✕'; }
}

/* ---------------------------------------------------------
   CAMERA
   --------------------------------------------------------- */
function updateCamera(dt) {
  if (race.state === 'TITLE') {
    race.camT += dt;
    const fx = Math.sin(P.heading), fz = Math.cos(P.heading);
    const ang = P.heading + Math.PI + 0.5 + Math.sin(race.camT * 0.22) * 0.45;
    const rad = 8.6 + Math.sin(race.camT * 0.13) * 1.0;
    const tx = P.x + Math.sin(ang) * rad, tz = P.z + Math.cos(ang) * rad;
    camera.position.x = damp(camera.position.x, tx, 2.5, dt);
    camera.position.z = damp(camera.position.z, tz, 2.5, dt);
    camera.position.y = damp(camera.position.y, 2.0 + Math.sin(race.camT * 0.1) * 0.25, 2.5, dt);
    camera.fov = damp(camera.fov, 50, 3, dt); camera.updateProjectionMatrix();
    camera.lookAt(P.x + fx * 0.6, 0.95, P.z + fz * 0.6);
    return;
  }
  const speed = Math.abs(P.vF);
  P.camYaw = dampAngle(P.camYaw, P.heading, 5.5 + clamp(speed * 0.07, 0, 2.5), dt);
  const cfx = Math.sin(P.camYaw), cfz = Math.cos(P.camYaw);
  const dist = 7.0 - P.vF * 0.055 + (P.shiftKick || 0) * 0.32, h = 2.4 + P.y * 0.8; // the smoothing below trails by about speed / 16 metres, taken off here so the car keeps its size
  // (camera roll is applied with rotateZ after lookAt so it never fights the Euler frame)
  const tx = P.x - cfx * dist, tz = P.z - cfz * dist;
  camera.position.y += P.gy - P.camGy; P.camGy = P.gy; // ride up and down with the road
  camera.position.x = damp(camera.position.x, tx, 14, dt);
  camera.position.z = damp(camera.position.z, tz, 14, dt);
  camera.position.y = damp(camera.position.y, P.gy + h, 8, dt);
  let sx = 0, sy = 0;
  if (P.camShake > 0.001) {
    const a = P.camShake * 0.45;
    sx = (Math.random() - 0.5) * a; sy = (Math.random() - 0.5) * a;
    P.camShake = damp(P.camShake, 0, 5, dt);
  }
  camera.position.x += sx * 0.3; camera.position.y += sy * 0.3;
  const hx = Math.sin(P.heading), hz = Math.cos(P.heading);
  const lookA = 6.2 + speed * 0.06;
  camera.lookAt(P.x + hx * lookA + sx * 2.2, P.gy - Math.tan(P.slope) * lookA * 0.7 + 1.95 + sy * 1.5 + P.y * 0.8, P.z + hz * lookA);
  camera.rotateZ(clamp(-P.vL * 0.0045, -0.05, 0.05));
  const fovT = 60 + clamp(speed * KMH, 0, 210) * 0.055 + (P.nitroActive ? 5 : 0) + (P.shiftKick || 0) * 0.55;
  camera.fov = damp(camera.fov, fovT, 3.5, dt);
  camera.updateProjectionMatrix();
}

/* ---------------------------------------------------------
   MAIN STEP
   --------------------------------------------------------- */
function step(dt) {
  // --- global hotkeys
  if (input.hit('KeyM')) audio.toggleMute();
  updateSun(); updateCarLights();

  if (race.state === 'TITLE') {
    if (!net.uiOpen && (input.hit('Enter') || input.hit('NumpadEnter'))) { startRace(); }
    // parked cars on the grid keep their headlight beams off for the title diorama
    if (playerCar.group.userData.beams[0].visible) {
      playerCar.group.userData.beams.forEach((b) => { b.visible = false; });
      aiRacers.forEach((a) => a.car.group.userData.beams.forEach((b) => { b.visible = false; }));
    }
    updateTraffic(dt);
    updatePeds(dt);
    updateCamera(dt);
    smokePool.update(dt); sparkPool.update(dt); enginePool.update(dt); debris.update(dt);
    input.clearHits();
    return;
  }

  if (input.hit('KeyP') && !net.racing && (race.state === 'RACE' || race.state === 'COUNTDOWN' || race.state === 'FINISHED')) {
    setPaused(!race.paused);
  }
  if (race.paused) { audio.silence(); input.clearHits(); return; }
  if (P.slowT > 0) { P.slowT -= dt; dt *= 1 - 0.75 * clamp(P.slowT / SLOW_TIME * 2, 0, 1); } // big hit: a beat of slow motion

  if (input.hit('KeyR') && !net.racing) { restartToCountdown(); }

  if (race.state === 'RESULT') {
    if (input.hit('Enter') || input.hit('NumpadEnter')) {
      if (net.racing) { if (net.you === net.host) net.send({ t: 'start' }); }
      else restartToCountdown();
    }
  }

  if (race.state === 'COUNTDOWN') {
    race.countT -= dt;
    const num = Math.ceil(race.countT);
    if (num !== race.lastCountNum && num >= 1 && num <= 3) {
      race.lastCountNum = num;
      showMsg(`<span>${num}</span>`, 0.95);
      audio.countdown(num);
    }
    if (race.countT <= 0) {
      race.state = 'RACE'; race.time = 0; race.goT = 0.9;
      showMsg('<span class="go">GO!</span>', 0.9);
      audio.go();
    }
  } else if (race.state === 'RACE') {
    race.time += dt;
    if (race.goT > 0) race.goT -= dt;
    if (race.hintT > 0) {
      race.hintT -= dt;
      if (race.hintT <= 0) $('hint').classList.add('fade');
    }
  } else if (race.state === 'FINISHED' || race.state === 'RESULT') {
    race.finishT += dt;
    if (race.state === 'FINISHED' && race.finishT > 1.9) {
      race.state = 'RESULT';
      showResults();
    }
  }

  if (net.racing) net.update(dt);   // online: move the other cars, broadcast our state
  updatePlayer(dt);
  updateAI(dt);
  updateTraffic(dt);
  updatePeds(dt);
  if (race.state === 'RACE') {
    updateRaceLogic(dt);
    if (race.state === 'RACE') { checkPedHitsPlayer(true); checkPedHitsAI(); }
  } else if (race.state !== 'COUNTDOWN') {
    // near-miss bookkeeping off-race
    for (const e of traffic) e.relPrev = e.s - P.s;
    for (const a of aiRacers) a.relPrev = a.s - P.s;
    if (race.state !== 'TITLE') { checkPedHitsPlayer(false); checkPedHitsAI(); }
  }

  smokePool.update(dt); sparkPool.update(dt); enginePool.update(dt); debris.update(dt);
  updateCamera(dt);

  // ---- audio: physics-driven player layers + surround voices + ambient city horns
  const kmh = Math.abs(P.vF) * KMH;
  const gi = gearInfo(kmh, P.vF);
  const load = P.shifting ? 0.06 : (((race.state === 'RACE' && input.down('KeyW', 'ArrowUp')) || P.nitroActive) ? 1 : 0.25);
  const skid = P.driftActive ? clamp((Math.abs(P.vL) - 2) / 8, 0.2, 1) : (P.hb && kmh > 10 ? 0.5 : 0);
  // the rev counter falls to idle on every upshift; a real engine only drops to the next gear's revs, so the V8 follows speed over gear
  const engineRev = (v, gear, ld) => 0.95 * v / CarPhysics.CFG.GEAR_TOPS[Math.max(gear, 1) - 1] + (v < 8 && ld === 1 ? 0.12 : 0);
  audio.updateEngine({ speed: clamp(kmh / 190, 0, 1.2), rpm: P.rpm, rev: engineRev(kmh, P.gear, load), gear: P.gear, shifting: P.shifting, load, skid, boosting: P.nitroActive, slip: Math.abs(P.vL), active: true });
  {
    const hx = Math.sin(P.heading), hz = Math.cos(P.heading);
    const near = [];
    const addVeh = (ent, v, kind) => {
      const dx = ent.group.position.x - P.x, dz = ent.group.position.z - P.z, d2 = dx * dx + dz * dz;
      if (d2 > 42 * 42) return;
      const d = Math.sqrt(d2);
      const lat = dx * hz - dz * hx;           // + = vehicle is on our left
      near.push({ ent, d, pan: -lat / (d + 2.5), v, kind });
    };
    if (!net.racing) for (const a of aiRacers) addVeh(a, clamp(a.speed / 46, 0, 1.2), 'ai');
    for (const e of traffic) addVeh(e, clamp(e.speed / 30, 0, 1.2), e.kind);
    near.sort((p, q) => p.d - q.d);
    audio.updateSurround(near.slice(0, 4).map((o) => ({ ent: o.ent, dist: o.d, pan: o.pan, speed: o.v, kind: o.kind, rev: o.kind === 'ai' ? engineRev(o.ent.speed * KMH, o.ent.gear, o.ent.load) : 0, load: o.ent.load })));
    audio.updateAmbient(dt);
  }

  updateHud(dt, gi);
  input.clearHits();
}

/* boot sequence lives in 50_boot.js */
