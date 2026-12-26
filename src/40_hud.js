/* =========================================================
   HUD: callouts, speed cluster, minimap, results
   ========================================================= */
const overlayMsgEl = $('overlay-msg');
let msgTimer = 0;
function showMsg(html, dur = 1) {
  clearTimeout(msgTimer);
  if (!html) { overlayMsgEl.innerHTML = ''; return; }
  overlayMsgEl.innerHTML = html;
  if (dur > 0) {
    msgTimer = setTimeout(() => { if (overlayMsgEl.innerHTML === html) overlayMsgEl.innerHTML = ''; }, dur * 1000);
  }
}

const calloutBox = $('callouts');
const _calloutLast = {};
function clearCallouts() {
  calloutBox.innerHTML = '';
  for (const k in _calloutLast) delete _calloutLast[k];
  $('drift-live').textContent = '';
}
function callout(text, sub, kind = '', big = false) {
  const now = performance.now();
  if (_calloutLast[text] && now - _calloutLast[text] < 1100) return;
  _calloutLast[text] = now;
  const el = document.createElement('div');
  el.className = 'callout ' + kind + (big ? ' big' : '');
  el.innerHTML = `<i></i><div><b>${text}</b>${sub ? `<small>${sub}</small>` : ''}</div>`;
  calloutBox.appendChild(el);
  while (calloutBox.children.length > 3) calloutBox.removeChild(calloutBox.firstChild);
  setTimeout(() => {
    el.classList.add('out');
    setTimeout(() => el.remove(), 320);
  }, 1900);
}

/* gear model — driven by the Rapier gearbox state (see 27_rapier_car.js) */
function gearInfo(kmh, vF) {
  const g = CarPhysics.state;
  return {
    gear: g.gear <= 0 ? 'R' : g.gear,
    rpm: g.rpm,
    shifting: !!g.shifting,
    shiftDir: g.shiftDir,
    shiftJerk: P.shiftJerk || 0,
  };
}

/* speed cluster, bottom right (2D canvas, drawn in 600 × 388 units) */
const HUD_CYAN = '#5fe3f0', HUD_RED = '#ff3b2e', HUD_AMBER = '#ffb03a', HUD_CREAM = '#f1ecd2', HUD_DIM = 'rgba(170,215,225,0.2)';
const HUD_FONT = '"DIN Condensed","Arial Narrow",Impact,sans-serif';
const sctx = $('speedo').getContext('2d');
const ICON = { // 24 × 24
  nitro: new Path2D('M9 1h6v3h-1v2c2 1 3 2.500 3 5v10a2 2 0 0 1-2 2H9a2 2 0 0 1-2-2V11c0-2.500 1-4 3-5V4H9zM13 9l-4 6h2.500l-1 5 4.500-7h-2.500z'),
  car: new Path2D('M6 5h12l3 7v8h-4v-2H7v2H3v-8zM7.500 7l-1.800 4.500h12.600L16.500 7zM5 13.500v2h3v-2zM16 13.500v2h3v-2z'),
  flame: new Path2D('M12.500 1c1 5 6.500 7 6.500 13.500a7 7 0 0 1-14 0C5 11 7.500 9.500 7.500 6c1.700 1 2.500 2.300 2.500 4 1.700-2 2.500-5 2.500-9zM12 13c-.5 2-2.500 2.800-2.500 5a2.500 2.500 0 0 0 5 0c0-2.200-2-3-2.500-5z'),
};
function hudIcon(g, path, x, y, size, color) {
  g.save(); g.translate(x - size / 2, y - size / 2); g.scale(size / 24, size / 24);
  g.fillStyle = color; g.fill(path, 'evenodd'); g.restore();
}
/* seven-segment digit; bits a..g = top, upper right, lower right, bottom, lower left, upper left, middle */
const SEG7 = [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f];
const SEG_AT = [[0, 0, 1, 0], [1, 0, 1, 1], [1, 1, 1, 2], [0, 2, 1, 2], [0, 1, 0, 2], [0, 0, 0, 1], [0, 1, 1, 1]];
function seg7(g, x, y, w, h, bits) {
  g.beginPath();
  SEG_AT.forEach(([x0, y0, x1, y1], i) => {
    if (!(bits >> i & 1)) return;
    const ex = x0 === x1 ? 0 : 3, ey = ex ? 0 : 3; // small gap where segments meet
    g.moveTo(x + x0 * w + ex, y + y0 * h / 2 + ey); g.lineTo(x + x1 * w - ex, y + y1 * h / 2 - ey);
  });
  g.stroke();
}
function hudBar(g, y, frac, color, icon) {
  g.strokeStyle = color; g.lineWidth = 3; g.strokeRect(70, y - 13, 284, 26);
  g.fillStyle = 'rgba(6,16,22,0.5)'; g.fillRect(74, y - 9, 276, 18);
  g.fillStyle = color; g.fillRect(74, y - 9, 276 * clamp(frac, 0, 1), 18);
  hudIcon(g, icon, 392, y, 54, color);
}
function drawSpeedo(kmh, gi) {
  const g = sctx;
  g.setTransform(2, 0, 0, 2, 0, 0); g.clearRect(0, 0, 600, 388);
  g.textAlign = 'center'; g.textBaseline = 'middle'; g.lineCap = 'butt';

  hudBar(g, 48, P.fuel / 100, P.fuel < 20 ? HUD_RED : HUD_CYAN, ICON.nitro);
  // hudBar(g, 128, P.condition / 100, P.condition < 30 ? HUD_RED : P.condition < 60 ? HUD_AMBER : HUD_CYAN, ICON.car);

  // rev counter: a band curving up the right edge, 0 at the bottom, 10 at the top
  const cx = 250, cy = 60, rad = (d) => d * Math.PI / 180, at = (v) => rad(75 - 7 * clamp(v, 0, 10)), rpm = gi.rpm * 10;
  const band = (from, to, color) => { if (to > from) { g.strokeStyle = color; g.beginPath(); g.arc(cx, cy, 250, at(from), at(to), true); g.stroke(); } };
  g.lineWidth = 28;
  band(0, 8, HUD_DIM); band(8, 10, 'rgba(255,59,46,0.32)');
  band(0, Math.min(rpm, 8), HUD_CREAM); band(8, rpm, HUD_RED);
  g.font = `700 34px ${HUD_FONT}`;
  for (let v = 2; v <= 10; v += 2) {
    const a = at(v);
    g.strokeStyle = 'rgba(5,12,16,0.9)'; g.lineWidth = 3;
    g.beginPath(); g.moveTo(cx + Math.cos(a) * 236, cy + Math.sin(a) * 236); g.lineTo(cx + Math.cos(a) * 264, cy + Math.sin(a) * 264); g.stroke();
    g.fillStyle = v >= 8 ? '#ff8a78' : HUD_CYAN; g.fillText(v, cx + Math.cos(a) * 294, cy + Math.sin(a) * 294);
  }
  // shift chevrons
  const shiftUp = gi.gear !== 'R' && (gi.shifting ? gi.shiftDir > 0 : rpm > 9);
  g.strokeStyle = shiftUp ? HUD_RED : HUD_DIM; g.lineWidth = 6; g.lineJoin = 'miter';
  for (const y of [22, 38]) { g.beginPath(); g.moveTo(486, y + 12); g.lineTo(502, y); g.lineTo(518, y + 12); g.stroke(); }

  // gear + cog: amber while the drive is cut, then a white pulse as the next gear bites
  const pulse = Math.min(1, Math.abs(gi.shiftJerk || 0)), gearCol = gi.shifting ? HUD_AMBER : pulse > 0.1 ? '#ffffff' : HUD_CYAN;
  g.fillStyle = gearCol; g.font = `700 ${Math.round(56 * (1 + pulse * 0.15))}px ${HUD_FONT}`; g.fillText(gi.gear, 26, 250);
  g.strokeStyle = gearCol; g.lineWidth = 7; g.beginPath(); g.arc(64, 246, 9, 0, TAU); g.stroke();
  g.lineWidth = 6; g.setLineDash([5.5, 5.5]); g.beginPath(); g.arc(64, 246, 14, 0, TAU); g.stroke(); g.setLineDash([]);

  // speed: slanted seven-segment digits over their unlit segments
  g.save(); g.transform(1, 0, -0.1, 1, 0, 0);
  const txt = String(Math.min(999, Math.round(kmh))).padStart(3);
  for (let i = 0; i < 3; i++) {
    const x = 126 + i * 60;
    g.lineWidth = 12;
    g.strokeStyle = 'rgba(200,235,240,0.13)'; seg7(g, x, 208, 38, 82, 0x7f);
    g.strokeStyle = '#f4fbfc'; if (txt[i] !== ' ') seg7(g, x, 208, 38, 82, SEG7[txt[i]]);
  }
  g.restore();
  g.font = `700 34px ${HUD_FONT}`; g.fillStyle = HUD_CYAN; g.fillText('KM/H', 190, 334);
}

/* minimap, bottom left (402 × 360 units): heading up, with the combo and its timer round the outside */
const mapCtx = $('minimap').getContext('2d');
function drawMinimap() {
  const g = mapCtx, cx = 237, cy = 171, R = 150, K = 0.6; // K: units per metre, so the rim is 250 m away
  g.setTransform(2, 0, 0, 2, 0, 0); g.clearRect(0, 0, 402, 360);
  g.lineCap = g.lineJoin = 'round';
  // world → map: turned so that the car points up. +X is left when facing +Z, hence the signs
  const c = Math.cos(P.heading) * K, s = Math.sin(P.heading) * K;
  const pt = (x, z) => { const dx = x - P.x, dz = z - P.z; return [cx - dx * c + dz * s, cy - dx * s - dz * c]; };

  g.save();
  g.beginPath(); g.arc(cx, cy, R, 0, TAU); g.fillStyle = 'rgba(6,16,22,0.42)'; g.fill(); g.clip();
  g.strokeStyle = 'rgba(190,215,222,0.45)'; // side streets
  for (const a of ARMS) {
    if (Math.hypot(a.x - P.x, a.z - P.z) > 420) continue;
    g.lineWidth = a.w > 20 ? 10 : 6;
    g.beginPath(); g.moveTo(...pt(a.x, a.z)); g.lineTo(...pt(a.x + a.tx * a.len, a.z + a.tz * a.len)); g.stroke();
  }
  g.beginPath();
  for (let i = Math.max(0, P.si - 700), e = Math.min(route.N - 1, P.si + 700); i <= e; i += 6) g.lineTo(...pt(route.X[i], route.Z[i]));
  g.strokeStyle = 'rgba(8,20,26,0.8)'; g.lineWidth = 21; g.stroke();
  g.strokeStyle = '#eef6f7'; g.lineWidth = 14; g.stroke();
  const rivals = net.racing
    ? net.racers.filter((r) => r.group).map((r, i) => ({ p: r.group.position, color: NET_COLORS[(r.slot != null ? r.slot : i) % NET_COLORS.length] }))
    : aiRacers.map((a) => ({ p: a.group.position, color: a.color }));
  for (const r of rivals) {
    g.beginPath(); g.arc(...pt(r.p.x, r.p.z), 7, 0, TAU);
    g.fillStyle = '#' + r.color.toString(16).padStart(6, '0'); g.fill(); g.lineWidth = 2.5; g.strokeStyle = '#0a1418'; g.stroke();
  }
  g.restore();

  // rim
  g.strokeStyle = 'rgba(225,240,243,0.75)'; g.lineWidth = 3; g.beginPath(); g.arc(cx, cy, R, 0, TAU); g.stroke();
  g.lineCap = 'butt'; g.lineWidth = 6; g.setLineDash([2, 10]); g.beginPath(); g.arc(cx, cy, R - 6, 0, TAU); g.stroke(); g.setLineDash([]);

  // checkpoints still to come: the next one waits on the rim until it is in range
  for (let i = race.cp; i < NCP; i++) {
    const j = Math.min(route.N - 1, Math.round(world.checkpoints[i]));
    let [x, y] = pt(route.X[j], route.Z[j]); const d = Math.hypot(x - cx, y - cy);
    if (d > R) { if (i > race.cp) continue; x = cx + (x - cx) * R / d; y = cy + (y - cy) * R / d; }
    g.beginPath();
    for (let k = 0; k < 10; k++) { const a = k * Math.PI / 5, q = k % 2 ? 7 : 16; g.lineTo(x + Math.sin(a) * q, y - Math.cos(a) * q); }
    g.closePath(); g.fillStyle = '#ffd62e'; g.fill(); g.lineWidth = 2.5; g.strokeStyle = '#3a2c00'; g.stroke();
  }
  // you
  g.beginPath(); g.moveTo(cx, cy - 18); g.lineTo(cx + 13, cy + 14); g.lineTo(cx, cy + 7); g.lineTo(cx - 13, cy + 14); g.closePath();
  g.fillStyle = HUD_CYAN; g.fill(); g.lineWidth = 3; g.strokeStyle = '#06262c'; g.stroke();

  // combo
  const on = P.combo > 0, arc = (f, col) => { g.strokeStyle = col; g.beginPath(); g.arc(cx, cy, 178, Math.PI * (0.62 + 0.36 * (1 - f)), Math.PI * 0.98); g.stroke(); };
  g.lineWidth = 15; arc(1, HUD_DIM); if (on) arc(clamp(P.comboT / 6, 0, 1), HUD_CYAN);
  g.textAlign = 'center'; g.textBaseline = 'middle'; g.font = `700 40px ${HUD_FONT}`;
  g.fillStyle = on ? HUD_CYAN : 'rgba(170,215,225,0.5)'; g.fillText('x' + P.combo, 44, 76);
  hudIcon(g, ICON.flame, 44, 126, 50, on ? HUD_CYAN : 'rgba(170,215,225,0.5)');
}

/* title screen: map picker, each with its real outline (north up) */
(function mapPicker() {
  const bar = $('map-bar');
  for (const id in MAPS) {
    const m = MAPS[id], r = buildRoute(m.curves, m.north * Math.PI / 180), b = document.createElement('button');
    b.type = 'button'; b.setAttribute('aria-pressed', id === MAP_ID);
    b.innerHTML = `<canvas width="168" height="168"></canvas><span>${m.name}<small>${m.info}</small></span>`;
    b.addEventListener('click', () => { b.blur(); pickMap(id); });
    const c = b.firstChild.getContext('2d');
    const x0 = Math.min(...r.X), z0 = Math.min(...r.Z), w = Math.max(...r.X) - x0, h = Math.max(...r.Z) - z0, k = 132 / Math.max(w, h);
    const pt = (i) => [84 + (r.X[i] - x0 - w / 2) * k, 84 + (r.Z[i] - z0 - h / 2) * k];
    c.lineWidth = 9; c.lineCap = c.lineJoin = 'round'; c.strokeStyle = id === MAP_ID ? '#ffd83a' : '#8f98a6';
    c.beginPath(); for (let i = 0; i < r.N; i += 10) c.lineTo(...pt(i)); c.stroke();
    [[0, '#ffffff'], [r.N - 1, '#ff4a4a']].forEach(([i, col]) => { c.beginPath(); c.arc(...pt(i), 11, 0, TAU); c.fillStyle = col; c.fill(); });
    bar.appendChild(b);
  }
  if (MAP.credit) { const p = document.createElement('p'); p.className = 'credit'; p.textContent = MAP.credit; bar.appendChild(p); }
})();

/* HUD DOM */
const HUD = {
  rank: $('pos-rank'), gapA: $('gap-ahead'), gapB: $('gap-behind'), nameA: $('name-ahead'), nameB: $('name-behind'),
  cpDist: $('cp-dist'), cpLabel: $('cp-label'), cpArrow: $('cp-arrow'),
  time: $('time-val'), cpFrac: $('cp-frac'),
  driftLive: $('drift-live'),
};
let hudT = 0;
const _hudCache = {};
function setText(el, key, txt) { if (_hudCache[key] !== txt) { _hudCache[key] = txt; el.textContent = txt; } }
function setHTML(el, key, html) { if (_hudCache[key] !== html) { _hudCache[key] = html; el.innerHTML = html; } }

function resetHud() {
  hudT = 0;
  for (const k in _hudCache) delete _hudCache[k];
}

function updateHud(dt, gi) {
  // per-frame canvases
  HUD.time.textContent = fmtTime(race.time);
  drawSpeedo(Math.abs(P.vF) * KMH, gi);
  drawMinimap();

  hudT -= dt;
  if (hudT > 0) return;
  hudT = 0.08;

  setHTML(HUD.rank, 'rank', `${P.rank}<span>/${totalRacers()}</span>`);
  const ahead = race.ahead, behind = race.behind;
  setText(HUD.gapA, 'gapA', ahead ? (ahead.fin != null ? 'FIN' : `${Math.min(999, Math.max(0, Math.round(ahead.s - P.s)))} m`) : '— m');
  setText(HUD.nameA, 'nameA', ahead ? ahead.name : 'LEADER');
  setText(HUD.gapB, 'gapB', behind ? (behind.fin != null ? 'FIN' : `${Math.min(999, Math.max(0, Math.round(P.s - behind.s)))} m`) : '— m');
  setText(HUD.nameB, 'nameB', behind ? behind.name : 'LAST');

  const nextIdx = Math.min(race.cp, NCP - 1);
  const cpS = world.checkpoints[nextIdx];
  const turn = (MAP.turns || []).find((t) => P.s < t[1] && t[0] - P.s < 230); // sat-nav: the next real corner beats the next checkpoint
  const dist = Math.max(0, (turn ? turn[0] : cpS) - P.s);
  setText(HUD.cpDist, 'cpDist', `${Math.round(dist)} m`);
  setText(HUD.cpLabel, 'cpLabel', turn ? `${{ U: 'U-TURN', O: 'ROUNDABOUT' }[turn[2]] || 'TURN LEFT'} · ${turn[3]}` : race.cp >= NCP - 1 ? 'FINISH LINE' : `NEXT CHECKPOINT ${race.cp + 1}/${NCP}`);
  const bend = wrapAngle(roadAngle(Math.min(P.s + 10, L)) - roadAngle(Math.max(P.s - 4, 0)));
  const deg = clamp((bend * 180) / Math.PI * 1.5, -80, 80);
  const degR = Math.round(deg / 4) * 4;
  if (turn) { _hudCache.arrow = 'turn'; HUD.cpArrow.style.transform = 'none'; const g = { U: '↷', O: '↻' }[turn[2]] || '↰'; if (HUD.cpArrow.textContent !== g) HUD.cpArrow.textContent = g; }
  else if (_hudCache.arrow !== degR) { _hudCache.arrow = degR; HUD.cpArrow.style.transform = `rotate(${degR}deg)`; }
  if (turn) { /* arrow already set */ } else if (race.cp >= NCP - 1) { if (_hudCache.arrow !== 'fin') { _hudCache.arrow = 'fin'; HUD.cpArrow.style.transform = 'none'; HUD.cpArrow.textContent = '🏁'; } }
  else if (HUD.cpArrow.textContent !== '↑') HUD.cpArrow.textContent = '↑';

  setHTML(HUD.cpFrac, 'cpFrac', `CHECKPOINT <b>${race.cp}</b>/${NCP}`);

  let driftTxt = '';
  if (P.driftActive && P.driftPts > 12) driftTxt = `DRIFT  +${Math.round(P.driftPts)}`;
  setText(HUD.driftLive, 'driftLive', driftTxt);
}

/* results */
function renderOnlineResultTable() {
  if (!net.racing) return;
  const rows = net.sortedStandings();
  $('res-table').innerHTML = rows.map((r, i) => {
    const col = '#' + ('000000' + NET_COLORS[r.slot % NET_COLORS.length].toString(16)).slice(-6);
    return `<div class="row${r.me ? ' me' : ''}"><span class="p">${i + 1}</span><span class="dot" style="background:${col}"></span><span class="nm">${r.me ? 'YOU' : r.name}</span><span class="tm">${r.fin != null ? fmtTime(r.fin) : 'ON TRACK…'}</span></div>`;
  }).join('');
  $('res-online-hint').textContent = (net.you === net.host ? 'ENTER — RACE AGAIN' : 'WAITING FOR HOST') + '  ·  ESC — LEAVE ROOM';
}
function refreshOnlineResults() { if (net.racing && race.state === 'RESULT') renderOnlineResultTable(); }

function showResults() {
  const suf = ordinal(P.finishRank).replace(String(P.finishRank), '');
  $('res-pos').innerHTML = `${P.finishRank}<sup>${suf}</sup><span>/${totalRacers()}</span>`;
  $('res-time').textContent = fmtTime(P.finishTime);
  $('res-best').textContent = net.racing ? '—' : fmtTime(race.best) + (race.newBest ? ' ★' : '');
  $('res-score').textContent = P.score.toLocaleString('en-US');
  $('res-stats').innerHTML =
    `<span><i>◆</i>CLOSE CALLS <b>${P.nearMisses}</b></span>` +
    `<span><i>◆</i>HOPS <b>${P.hops}</b></span>` +
    `<span><i>◆</i>PEDESTRIANS <b>${P.peds}</b></span>` +
    `<span><i>◆</i>OVERTAKES <b>${P.overtakes}</b></span>` +
    `<span><i>◆</i>DRIFTS <b>${P.driftsBanked}</b></span>` +
    `<span><i>◆</i>TOP SPEED <b>${Math.round(P.topSpeed)} KM/H</b></span>` +
    `<span><i>◆</i>CRASHES <b>${P.crashes}</b></span>`;
  if (net.racing) {
    $('res-start').classList.add('hidden');
    renderOnlineResultTable();
  } else {
    $('res-start').classList.remove('hidden');
    $('res-online-hint').textContent = '';
    const rows = racers.map((r) => ({
      name: r.name, color: '#' + r.color.toString(16).padStart(6, '0'),
      time: r.isPlayer ? P.finishTime : r.finish, me: r.isPlayer,
    }));
    rows.sort((a, b) => a.time - b.time);
    $('res-table').innerHTML = rows.map((r, i) =>
      `<div class="row${r.me ? ' me' : ''}"><span class="p">${i + 1}</span><span class="dot" style="background:${r.color}"></span><span class="nm">${r.name}</span><span class="tm">${fmtTime(r.time)}</span></div>`
    ).join('');
  }
  $('overlay-result').classList.remove('hidden');
}
