// Exports the web build's map data (src/05_maps.js) to godot/assets/data/maps.json, adding the
// derived checkpoint positions and route length so the Godot Route class only has to build the
// sampled centreline.   node godot/tools/export_map.mjs
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const src = fs.readFileSync(path.join(root, 'src/05_maps.js'), 'utf8');
const head = src.slice(0, src.indexOf('const MAP_ID'));
vm.runInThisContext(head + '\nglobalThis.__MAPS = MAPS;', { filename: '05_maps.js' });
const MAPS = globalThis.__MAPS;

const NCP = 8;
const within = (list, s, pad = 0) => !!list && list.some((r) => s > r[0] - pad && s < r[1] + pad);

function prep(id, m) {
  let len = 0;
  for (const [l] of m.curves) len += Math.round(l); // STEP = 1 m
  const N = len + 1;
  const L = len;
  const oneWay = (s) => within(m.oneWay, s, 0);
  const inRing = (s, pad = 0) => (m.rings || []).some((r) => s > r[0] - pad && s < r[0] + 2 * r[1] + r[2] + pad);
  const plain = (s) => !within(m.under, s, 12) && !within(m.bridges, s, 8) && !oneWay(s) && !inRing(s, 45) && !within(m.turns, s, 45);
  const finishS = L - 175;
  const checkpoints = [];
  for (let i = 1; i <= NCP; i++) checkpoints.push(Math.round((finishS * i / NCP) / 10) * 10);
  if (m.divided) {
    checkpoints.forEach((c, i) => {
      if (i >= NCP - 1) return;
      for (let k = 0; k < 200; k++) {
        const t = c + (k % 2 ? -1 : 1) * k * 2;
        if (plain(t)) { checkpoints[i] = t; break; }
      }
    });
  }
  return { id, ...m, L, N, finishS, checkpoints };
}

const out = { generatedFrom: 'src/05_maps.js', maps: {} };
for (const [id, m] of Object.entries(MAPS)) out.maps[id] = prep(id, m);
const outPath = path.join(root, 'godot/assets/data/maps.json');
fs.mkdirSync(path.dirname(outPath), { recursive: true });
fs.writeFileSync(outPath, JSON.stringify(out));
console.log(`wrote ${path.relative(root, outPath)} (${(fs.statSync(outPath).size / 1024).toFixed(1)} KB)`);
for (const [id, m] of Object.entries(out.maps)) {
  console.log(`  ${id}: ${m.name} L=${m.L} N=${m.N} checkpoints=[${m.checkpoints.join(', ')}] finish=${m.finishS}`);
}
