// Reference feel-parity metrics from the WEB build's Rapier car controller (src/27_rapier_car.js),
// run in Node with the bundled rapier.min.js. Mirrors godot/tests/physics_probe.gd exactly so the
// Godot port can be compared number-for-number.
//   node godot/tools/web_physics_reference.mjs
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
globalThis.window = globalThis;
globalThis.IS_MOBILE = false;
globalThis.clamp = (v, a, b) => (v < a ? a : v > b ? b : v);
vm.runInThisContext(fs.readFileSync(path.join(root, 'rapier.min.js'), 'utf8'), { filename: 'rapier.min.js' });
await RAPIER.init();
vm.runInThisContext(fs.readFileSync(path.join(root, 'src/27_rapier_car.js'), 'utf8') + '\nglobalThis.CarPhysics = CarPhysics;', { filename: '27_rapier_car.js' });
const C = globalThis.CarPhysics;
C.init();

const DT = 1 / 120;
const base = { throttle: 0, brake: 0, steer: 0, handbrake: false, boosting: false, condFactor: 1, push: 0 };
let steer = 0;
const r3 = (v) => +v.toFixed(3);

function drive(sec, { thr = 0, brk = 0, steerCmd = 0, hb = false, boost = false } = {}) {
  const n = Math.round(sec / DT);
  for (let i = 0; i < n; i++) {
    steer += (steerCmd - steer) * (1 - Math.exp(-12 * DT));
    C.step(DT, { ...base, throttle: thr, brake: brk, steer, handbrake: hb, boosting: boost && C.state.vF > 4 });
  }
  return { ...C.state, susp: [...C.state.susp] };
}
function reset() { C.reset(0, 0, 0); steer = 0; drive(0.5); }
const S = () => C.state;

console.log('=== WEB CAR REFERENCE (Rapier, 120 Hz steps) ===');

reset(); drive(3.0);
console.log(`rest: y=${S().y.toFixed(3)} susp=${JSON.stringify(S().susp.map(r3))} contacts=${S().contacts}`);

reset();
let t = 0, t100 = -1, t160 = -1, nextLog = 0.2, trace = [];
while (t < 30.0) {
  drive(DT, { thr: 1 }); t += DT;
  const kmh = S().vF * 3.6;
  if (t100 < 0 && kmh >= 100) t100 = t;
  if (t160 < 0 && kmh >= 160) t160 = t;
  if (t <= 3.2 && t >= nextLog) { trace.push(`[${t.toFixed(1)},${kmh.toFixed(1)},${S().gear},${S().shifting ? 1 : 0}]`); nextLog += 0.2; }
}
console.log(`flat out: 0-100=${t100.toFixed(2)}s 0-160=${t160.toFixed(2)}s speed@30s=${(S().vF * 3.6).toFixed(1)} km/h gear=${S().gear}`);
console.log('launch [t,kmh,gear,shifting]: ' + trace.join(''));

reset(); drive(25.0, { thr: 1, boost: true });
console.log(`boost 25s: speed=${(S().vF * 3.6).toFixed(1)} km/h gear=${S().gear}`);

reset(); t = 0;
while (S().vF * 3.6 < 160 && t < 30) { drive(DT, { thr: 1 }); t += DT; }
let v0 = S().vF, z0 = S().z, v01 = v0; t = 0;
while (S().vF > 0.2 && t < 10) { drive(DT, { brk: 1 }); t += DT; if (t > 0.1 && v01 === v0) v01 = S().vF; }
console.log(`brake ${(v0 * 3.6).toFixed(0)} km/h -> 0: ${t.toFixed(2)}s ${Math.abs(S().z - z0).toFixed(1)}m (0.1s decel ${((v0 - v01) / 0.1).toFixed(1)} m/s2)`);

reset();
while (S().vF * 3.6 < 100) drive(DT, { thr: 1 });
v0 = S().vF; drive(0.1, { brk: 1 });
console.log(`brake @100: decel=${((v0 - S().vF) / 0.1).toFixed(1)} m/s2`);

reset();
while (S().vF * 3.6 < 100) drive(DT, { thr: 1 });
v0 = S().vF; drive(2.0);
console.log(`coast 2s: ${(v0 * 3.6).toFixed(1)} -> ${(S().vF * 3.6).toFixed(1)} km/h`);

reset();
while (S().vF * 3.6 < 100) drive(DT, { thr: 1 });
v0 = S().vF; drive(1.0, { hb: true });
console.log(`handbrake straight 1s: ${(v0 * 3.6).toFixed(1)} -> ${(S().vF * 3.6).toFixed(1)} km/h`);

reset(); drive(4.0, { brk: 1 });
console.log(`reverse 4s: ${(S().vF * 3.6).toFixed(1)} km/h gear=${S().gear}`);

for (const target of [30, 60, 100, 160]) {
  reset();
  while (S().vF * 3.6 < target) drive(DT, { thr: 1 });
  const h0 = S().heading; let yawSum = 0, n = 0, maxVL = 0; t = 0;
  while (t < 2.0) {
    const thr = S().vF * 3.6 < target ? 1 : 0;
    drive(DT, { thr, steerCmd: 1 });
    yawSum += S().yawRate; n++; maxVL = Math.max(maxVL, Math.abs(S().vL)); t += DT;
  }
  console.log(`steer @${target}: avg yaw=${(yawSum / n).toFixed(2)} rad/s heading change=${(S().heading - h0).toFixed(2)} rad in 2s max|vL|=${maxVL.toFixed(2)}`);
}

reset();
while (S().vF * 3.6 < 100) drive(DT, { thr: 1 });
let yawSum2 = 0, n2 = 0, maxSlip = 0, hbLog = [], nextHb = 0; t = 0;
while (t < 1.5) {
  drive(DT, { steerCmd: 1, hb: true });
  yawSum2 += S().yawRate; n2++; maxSlip = Math.max(maxSlip, Math.abs(Math.atan2(S().vL, Math.max(1, S().vF))));
  if (t >= nextHb) { hbLog.push(`{t:${t.toFixed(2)} kmh:${(S().vF * 3.6).toFixed(0)} yaw:${S().yawRate.toFixed(2)} vL:${S().vL.toFixed(1)}}`); nextHb += 0.25; }
  t += DT;
}
console.log(`handbrake @100 1.5s: avg yaw=${(yawSum2 / n2).toFixed(2)} max slip=${(maxSlip * 180 / Math.PI).toFixed(1)} deg ${hbLog.join(' ')}`);

reset();
C.jump(8.2);
let maxY = 0, air = 0; t = 0;
while (t < 2.0) { drive(DT); maxY = Math.max(maxY, S().y - 0.5115); if (S().contacts === 0) air += DT; t += DT; }
console.log(`jump: max body y=${maxY.toFixed(2)} air time=${air.toFixed(2)}s`);
