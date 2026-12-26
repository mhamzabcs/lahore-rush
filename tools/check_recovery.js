/* Regression check for crashed traffic. Run `node server.js 8099`, open the game, paste this file into the console.
   Rams one car at full throttle and keeps steering into it. It must be knocked once or twice, not every frame, and be
   driving straight again within 5 s. (It used to be re-knocked every frame and pushed down the road for ever.) */
(() => {
  const { P, traffic, aiRacers, input, step, startRace, race, roadAngle, debugTeleport, CarPhysics } = window.__JR;
  const raf = window.requestAnimationFrame; window.requestAnimationFrame = () => 0; // hold the game loop
  startRace(); race.countT = 0; step(1 / 60);
  const e = traffic.find((t) => t.kind === 'car' && t.dir > 0);
  const vmax = aiRacers.map((a) => a.vmax); aiRacers.forEach((a) => { a.s = 40; a.vmax = 0; });
  traffic.forEach((t) => { if (t !== e) t.s = t.dir > 0 ? 1300 : 20; });
  debugTeleport(300, 5.5); Object.assign(e, { s: 345, d: 5.6, laneIdx: 1, laneD: 5.6, speed: 8 });
  const h = P.heading; CarPhysics.body().setLinvel({ x: Math.sin(h) * 25, y: 0, z: Math.cos(h) * 25 }, true);
  let knocks = 0, first = 0, straight = 0;
  for (let i = 1; i < 900; i++) {
    const err = P.heading - roadAngle(P.s + 12) - (e.d - P.d) * 0.09, k = e.knockT;
    input.keys = { KeyW: true, KeyD: err > 0.03, KeyA: err < -0.03 };
    step(1 / 60);
    if (e.knockT > k) { knocks++; first = first || i; }
    if (first && !straight && e.knockT <= 0 && Math.abs(e.yawOff) < 0.1) straight = i;
  }
  aiRacers.forEach((a, i) => { a.vmax = vmax[i]; });
  input.keys = {}; window.requestAnimationFrame = raf;
  const secs = (straight - first) / 60, ok = first > 0 && straight > 0 && knocks <= 3 && secs < 5;
  console[ok ? 'log' : 'error'](`${ok ? 'PASS' : 'FAIL'}: ${knocks} knock(s), driving straight after ${secs.toFixed(1)} s`);
  return ok;
})();
