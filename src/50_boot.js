/* =========================================================
   BOOT
   ========================================================= */
function debugTeleport(s, d) {
  roadAt(s, d, _T);
  P.x = _T.x; P.z = _T.z; P.heading = _T.a; P.vx = 0; P.vz = 0; P.vF = 0; P.vL = 0;
  P.y = 0; P.gy = P.camGy = heightAt(s); P.slope = -Math.atan(gradeAt(s)); P.vy = 0; P.grounded = true; P.jumpCool = 0; P.pitch = 0; P.airTime = 0; P.spinVel = 0;
  P.gear = 1; P.rpm = 0.18; P.shifting = false; P.shiftDir = 0; P.surge = 0; P.shiftKick = 0; P.shiftJerk = 0;
  if (CarPhysics.isReady()) CarPhysics.reset(P.x, P.z, P.heading);
  resetPlayerLean();
  playerCar.group.position.set(P.x, P.gy, P.z); playerCar.group.rotation.set(0, P.heading, 0);
  playerCar.wheels.forEach((w) => { w.pivot.position.y = CAR.wheelR; w.pivot.rotation.y = 0; if (w.spin) w.spin.rotation.x = 0; });
  syncPlayerShadow();
  P.s = s; P.d = d; P.camYaw = _T.a;
  const wr = worldToRoad(P.x, P.z, Math.round(clamp(s, 0, L))); P.si = wr.i;
  for (const e of traffic) e.relPrev = e.s - P.s;
  for (const a of aiRacers) a.relPrev = a.s - P.s;
  const fx = Math.sin(P.heading), fz = Math.cos(P.heading);
  camera.position.set(P.x - fx * 6.7, P.gy + 2.3, P.z - fz * 6.7);
}

let _lastT = performance.now(), _scaleAcc = 0, _scaleN = 0, _scaleT = 0;
function frame(now) {
  requestAnimationFrame(frame);
  const rawDt = (now - _lastT) / 1000;
  let dt = rawDt;
  _lastT = now;
  // phones: if frames run long, quietly drop the internal render resolution to keep the race playable
    const factor = IS_MOBILE ? (renderScale > 0.75 ? 38 : 52) : 0;
    if (factor && dt > 0 && dt < 0.25 && !document.hidden) {
      _scaleAcc += dt; _scaleN++;
      if (_scaleN >= factor && now - _scaleT > 1200) {
        if (_scaleAcc / _scaleN > 0.032 && renderScale > 0.75) {
          renderScale = Math.max(0.75, renderScale - 0.12);
          renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, DPR_CAP) * renderScale);
          renderer.setSize(innerWidth, innerHeight, false);
          PostFX.resize();
          _scaleT = now;
        }
        _scaleAcc = 0; _scaleN = 0;
      }
    }
    if (dt > 0.06) dt = 0.06;
    if (dt <= 0) dt = 0.0001;
    step(dt);
    // keep the sky dome centred on the camera: the route is longer than the dome radius,
    // so a world-fixed sphere leaves the camera outside it near the end of the course (black sky)
    world.sky.position.copy(camera.position);
    if (!race.paused) PostFX.render(); // keep the last frame on screen behind the pause overlay
  }

async function boot() {
  input.init(); // listen immediately so an early Enter press is buffered until the first frame
  initTouchControls();
  const bestEl = $('title-best');
  if (bestEl) bestEl.textContent = 'LOADING PHYSICS…';
  // Rapier is inlined as an embedded-WASM bundle (rapier.min.js, bundled by build.mjs) so physics also works offline from file://
  try {
    if (!window.RAPIER) throw new Error('Rapier bundle missing');
    await window.RAPIER.init();
    CarPhysics.init();
  } catch (err) {
    console.error('Rapier physics failed to start', err);
    if (bestEl) bestEl.textContent = 'PHYSICS ENGINE FAILED TO LOAD — SEE CONSOLE';
    return;
  }
  setupTrafficLights();
  resetRace();
  race.state = 'TITLE';
  $('hud').classList.add('hidden');
  $('title-best').textContent = race.best ? `BEST TIME  ${fmtTime(race.best)}` : '';
  camera.position.set(P.x + 6, 2.4, P.z - 7);
  /* debug / automated-test hooks */
  window.__JR = {
    P, race, aiRacers, traffic, peds, world, camera, renderer, scene, route, input, PostFX, ColorGrade, VOL, audio, net, CarPhysics, playerCar,
    skids, smokePool, sparkPool, debris, dentCar, headlight, lampLight, signLight, heightAt, RAPIER: window.RAPIER, startRace, resetRace, step, roadAt, roadAngle, worldToRoad, debugTeleport,
    getTrafficCount: () => traffic.length, getPedCount: () => peds.length,
  };
  _lastT = performance.now();
  PostFX.init();
  // get the first crash's one-off work done now, so it doesn't drop a frame: the split panels and the debris shader
  for (const g of [playerCar.group, ...traffic.map((e) => e.group)]) g.userData.skin.forEach((m) => dentGeo(m, g.userData));
  debris.mesh.visible = true; PostFX.render(); debris.mesh.visible = false;
  requestAnimationFrame(frame);
}
boot();
