/* Regression check for the AI rivals. Run `node server.js 8099`, open the game, paste this file into the console, then
   `await checkAI()` (one line per race + PASS/FAIL). A simple bot drives the player's car: `nitro: false` keeps it off the boost.
   Rivals must use nitro, rarely touch traffic, never overlap each other, and give that bot a real race. */
window.checkAI = async ({ seeds = [1, 2, 3], nitro = true, quiet = false } = {}) => {
  const { P, race, traffic, aiRacers, input, step, startRace, roadAngle, world } = window.__JR;
  const raf = window.requestAnimationFrame, rnd = Math.random, best = race.best;
  let held = null; window.requestAnimationFrame = (f) => { held = f; return 0; }; // hold the game loop
  const lanes = [2, 5.6, 9.2], out = [], wrap = (a) => Math.atan2(Math.sin(a), Math.cos(a));
  const cornerV = (s, v) => { // the speed that lets the bot make every bend it could still brake for
    let m = 99;
    for (let x = 0; x < 110; x += 5) { const k = Math.abs(wrap(roadAngle(s + x + 5) - roadAngle(s + x - 5))) / 10; m = Math.min(m, Math.sqrt(15 / Math.max(k, 1e-3) + 2 * 16 * x)); }
    return m;
  };
  try {
    for (const seed of seeds) {
      let q = seed * 7919; Math.random = () => { q = (q * 1664525 + 1013904223) >>> 0; return q / 4294967296; };
      input.keys = {}; startRace(); race.countT = 0; race.best = 0.001; // never saved as a best time
      const st = aiRacers.map(() => ({ hits: 0, cool: 0, h: 0, boost: 0, top: 0, moves: 0, dir: 0, d: 0, slow: 0 }));
      let lane = 1, overlap = 0, ranks = [0, 0, 0], t = 0;
      while (race.state !== 'FINISHED' && t < 600 * 60) {
        if (t % 10 === 0) {
          const free = lanes.map((l, i) => {
            let f = 90;
            for (const e of [...traffic, ...aiRacers]) { const g = e.s - P.s; if (Math.abs(e.d - l) < 2.1 && g > -6 && g < f) f = e.speed > P.vF ? f : g; }
            return f - Math.abs(l - P.d) * 3 + (i === lane ? 6 : 0);
          });
          lane = free.indexOf(Math.max(...free));
        }
        let gap = 90, vo = 0;
        for (const e of [...traffic, ...aiRacers]) { const g = e.s - P.s - e.halfLen - 2; if (Math.abs(e.d - P.d) < 1.9 && g > -2 && g < gap) { gap = g; vo = Math.max(0, e.speed); } }
        const v = Math.min(cornerV(P.s, P.vF), Math.sqrt(vo * vo + 2 * 14 * Math.max(0, gap - 2)));
        const err = wrap(P.heading - roadAngle(P.s + 3 + P.vF * 0.22)) - Math.max(-0.35, Math.min(0.35, (lanes[lane] - P.d) * (P.vF < 15 ? 0.15 : 0.07)));
        input.keys = { KeyW: P.vF < v, KeyS: P.vF > v + 1.5, KeyD: err > 0.02, KeyA: err < -0.02, ShiftLeft: nitro && gap > 40 && v > 48 };
        step(1 / 60); t++;
        ranks[P.s < world.finishS / 3 ? 0 : P.s < world.finishS * 2 / 3 ? 1 : 2] = P.rank;
        aiRacers.forEach((a, i) => {
          const o = st[i]; o.cool -= 1 / 60;
          if (a.hitT > o.h && o.cool <= 0) { o.hits++; o.cool = 1; }
          o.h = a.hitT; if (t > 600 && a.speed < 5 && a.finish == null) o.slow += 1 / 60; o.top = Math.max(o.top, a.speed); if (a.boostT > 0) o.boost += 1 / 60;
          const dir = Math.abs(a.d - o.d) > 0.02 ? Math.sign(a.d - o.d) : 0; if (dir && dir !== o.dir) o.moves++; if (dir) o.dir = dir; o.d = a.d;
          for (let j = i + 1; j < 7; j++) { const b = aiRacers[j]; if (a.knockT <= 0 && b.knockT <= 0 && Math.abs(a.s - b.s) < a.len * 0.85 && Math.abs(a.d - b.d) < a.wid * 0.85) overlap++; }
        });
        if (t % 600 === 0) await new Promise((r) => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0); }); // unlike a timeout, not slowed down in a background tab
      }
      const r = {
        seed, player: +race.time.toFixed(1), rank: P.rank, thirds: ranks.join('>'), crashes: P.crashes, fuel: Math.round(P.fuel),
        rivals: aiRacers.map((a) => +a.finish.toFixed(1)).join(' '), hits: st.map((o) => o.hits).join(' '), boost: st.map((o) => Math.round(o.boost)).join(' '),
        top: Math.round(Math.max(...st.map((o) => o.top)) * 3.6), moves: st.map((o) => o.moves).join(' '), slowS: st.map((o) => Math.round(o.slow)).join(' '), overlapS: +(overlap / 60).toFixed(1),
        hitsPerKm: +(st.reduce((n, o) => n + o.hits, 0) / 7 / (world.finishS / 1000)).toFixed(2), boosted: st.every((o) => o.boost > 1),
      };
      out.push(r); if (!quiet) console.log(JSON.stringify(r));
    }
  } finally { input.keys = {}; Math.random = rnd; race.best = best; window.requestAnimationFrame = raf; if (held) raf(held); }
  // before the rivals learned to dodge and boost: no nitro, 1.2-1.9 hits per km, 7-18 s inside each other
  const mean = (k) => out.reduce((n, r) => n + r[k], 0) / out.length;
  const ok = out.every((r) => r.boosted && Math.min(...r.rivals.split(' ')) < r.player * 1.1) && out.every((r) => Math.max(...r.slowS.split(' ')) < 30) && mean('hitsPerKm') < 1 && mean('overlapS') < 3;
  console[ok ? 'log' : 'error'](ok ? 'PASS' : 'FAIL');
  return { ok, out };
};
