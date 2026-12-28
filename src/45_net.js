/* =========================================================
   ONLINE — easiest multiplayer: a tiny room-code relay (server.js).
   Each human broadcasts their car's road position (s, d, height), velocity and
   finish time 15×/s through the relay (AI rivals are parked). The other cars are
   carried on at that velocity between packets, and are solid. Each client moves
   its own car in a collision and tells the other one ('bump'). The host simulates
   the traffic and sends it 10×/s ('tr'); a guest who hits a car reports it ('th').
   Pedestrians and the city are local.
   ========================================================= */
const NET_COLORS = [0xffd23a, 0x3a8cff, 0x3aff8a, 0xff8a2a, 0xb06aff, 0xff4fd0, 0x9fe8ff, 0xf2f6ff];

const net = {
  ws: null, connected: false, uiOpen: false, inLobby: false, racing: false,
  code: null, you: null, host: null, players: [], started: false,
  racers: [], sendT: 0, trafficT: 0, trafficN: 0, lag: 0, pings: [], pingT: 0, pingAt: 0, pendingAction: null, resultT: 0, leaveMsg: '',

  el(id) { return document.getElementById(id); },
  wsUrl() {
    if (location.protocol === 'file:') return 'ws://localhost:8080';
    return (location.protocol === 'https:' ? 'wss://' : 'ws://') + location.host;
  },
  status(txt) { const e = this.el('net-status'); if (e) e.innerHTML = txt; },
  nameVal() {
    const v = (this.el('net-name').value || '').trim().toUpperCase().replace(/[^A-Z0-9 _-]/g, '').slice(0, 10);
    return v || 'PLAYER';
  },
  showForm() {
    this.el('online-form').classList.remove('hidden');
    this.el('online-lobby').classList.add('hidden');
  },
  showLobby() {
    this.el('online-form').classList.add('hidden');
    this.el('online-lobby').classList.remove('hidden');
    this.el('lobby-code').textContent = this.code || '----';
    const ul = this.el('lobby-players'); ul.innerHTML = '';
    this.players.forEach((p, i) => {
      const li = document.createElement('li');
      if (p.id === this.you) li.className = 'me';
      const col = '#' + ('000000' + NET_COLORS[i % NET_COLORS.length].toString(16)).slice(-6);
      li.innerHTML = `<i style="background:${col}"></i>${p.name}${p.id === this.host ? ' ★' : ''}${p.id === this.you ? ' (YOU)' : ''}`;
      ul.appendChild(li);
    });
    const isHost = this.you === this.host;
    this.el('net-start').classList.toggle('hidden', !isHost);
    this.el('lobby-hint').innerHTML = isHost
      ? `Press <b>ENTER</b> (or Start Race) when everyone has joined — code <b>${this.code}</b> · max 8 players`
      : 'Waiting for the host to start the race…';
  },
  closeSocket() {
    if (this.ws) { try { this.ws.onclose = null; this.ws.close(); } catch (e) { /* ignore */ } }
    this.ws = null; this.connected = false; this.inLobby = false; this.code = null; this.you = null; this.host = null; this.players = []; this.started = false;
  },
  connect(then) {
    this.closeSocket();
    this.status('Connecting…');
    let ws;
    try { ws = new WebSocket(this.wsUrl()); } catch (e) { this.status('Could not connect to ' + this.wsUrl()); return; }
    this.ws = ws; this.pendingAction = then;
    ws.onopen = () => {
      if (this.ws !== ws) return;
      this.connected = true;
      if (this.pendingAction) { this.pendingAction(); this.pendingAction = null; }
    };
    ws.onmessage = (ev) => { if (this.ws !== ws) return; try { this.onMsg(JSON.parse(ev.data)); } catch (e) { console.warn('net msg', e); } };
    ws.onclose = () => {
      if (this.ws !== ws) return;
      this.connected = false; this.inLobby = false; this.uiOpen = true;
      if (race.state === 'TITLE') {
        this.el('online-panel').classList.remove('hidden');
        this.showForm();
        this.status('Disconnected. Start the server with <code>node server.js</code> and open <code>http://localhost:8080</code>.');
      }
    };
    ws.onerror = () => {
      if (race.state === 'TITLE') this.status('Connection failed — is <code>server.js</code> running? (<code>node server.js</code> → open <code>http://localhost:8080</code>)');
    };
  },
  createRoom() { this.connect(() => this.send({ t: 'create', name: this.nameVal(), map: MAP_ID })); },
  joinRoom() {
    const code = (this.el('net-code').value || '').trim().toUpperCase();
    if (code.length !== 4) { this.status('Enter the 4-letter room code.'); return; }
    this.connect(() => this.send({ t: 'join', code, name: this.nameVal() }));
  },
  send(o) { if (this.ws && this.ws.readyState === 1) this.ws.send(JSON.stringify(o)); },

  onMsg(m) {
    if (m.t === 'room') {
      // everyone must be driving the same city: positions are sent as distances along the route
      if (m.map && m.map !== MAP_ID && Object.hasOwn(MAPS, m.map)) {
        this.closeSocket(); this.showForm();
        this.status(`Room ${m.code} races on <b>${MAPS[m.map].name}</b>. Pick that map on the title screen, then join again.`);
        return;
      }
      this.code = m.code; this.you = m.you; this.host = m.host; this.players = m.players || []; this.started = !!m.started;
      // if someone left mid-race, remove their ghost
      if (this.racing) {
        this.racers = this.racers.filter((r) => {
          if (this.players.some((p) => p.id === r.id)) return true;
          if (r.group) scene.remove(r.group);
          return false;
        });
      }
      const iAmIn = this.players.some((p) => p.id === this.you);
      if (iAmIn && race.state === 'TITLE' && !this.racing) {
        this.inLobby = true; this.uiOpen = true;
        this.el('online-panel').classList.remove('hidden');
        this.showLobby();
      }
    } else if (m.t === 'error') {
      this.status(m.msg || 'Something went wrong.');
    } else if (m.t === 'start') {
      if (!this.players.some((p) => p.id === this.you)) return;
      this.startOnlineRace(m.seed != null ? m.seed >>> 0 : 786);
    } else if (m.t === 'pong') {
      // one way to the relay, seconds; the best of the last few, as a busy frame only ever adds to it
      this.pings = [...this.pings.slice(-4), (performance.now() - this.pingAt) / 2000];
      this.lag = Math.min(...this.pings);
    } else if (m.t === 's') {
      const r = this.racers.find((x) => x.id === m.id);
      if (!r) return;
      r.tS = +m.s; r.tD = +m.d; r.tYaw = +m.yaw; r.vS = +m.vs; r.vd = +m.vd; r.y = +m.y; r.age = 0; r.seen = 1;
      const late = this.delay(m); r.tS += r.vS * late; r.tD += r.vd * late;
      if (m.fin != null) r.fin = +m.fin;
    } else if (m.t === 'bump') {
      const r = this.racers.find((x) => x.id === m.id);
      if (!r || r.bumpT > 0 || race.state !== 'RACE') return; // we saw this hit ourselves
      r.bumpT = 0.3;
      P.vx += +m.x; P.vz += +m.z;
      CarPhysics.commit(P);
      P.camShake = Math.max(P.camShake, 0.3); audio.crash(clamp(Math.hypot(m.x, m.z) / 12, 0.3, 1));
    } else if (m.t === 'tr') {
      if (!this.guest()) return;
      const late = this.delay(m);
      for (const [i, s, d, v, yaw, laneD] of m.c) {
        const e = traffic[i];
        if (e && !(e.hold > 0)) e.net = [s + v * late, d, v, yaw, laneD, 0];
      }
    } else if (m.t === 'th') {
      const e = traffic[m.i];
      if (!e || !m.e || !this.racing || this.guest()) return;
      for (const k of ['s', 'd', 'speed', 'vs', 'vd', 'yawRate', 'knockT', 'pull']) if (Number.isFinite(m.e[k])) e[k] = m.e[k];
    }
  },

  delay(m) { return Math.min(0.3, this.lag + (+m.lag || 0)); },
  guest() { return this.racing && this.you !== this.host; },
  bump(r, x, z) { r.bumpT = 0.3; this.send({ t: 'bump', to: r.id, x: +x.toFixed(2), z: +z.toFixed(2) }); },
  trafficHit(e) {
    if (!this.guest()) return;
    e.hold = 0.4; e.net = null;
    const { s, d, speed, vs, vd, yawRate, knockT, pull } = e;
    this.send({ t: 'th', to: this.host, i: traffic.indexOf(e), e: { s, d, speed, vs, vd, yawRate, knockT, pull: pull > 0 ? pull : undefined } });
  },
  sendState() {
    const i = P.si, along = P.vx * route.TX[i] + P.vz * route.TZ[i], across = P.vx * route.NX[i] + P.vz * route.NZ[i];
    this.send({ t: 's', lag: +this.lag.toFixed(3), s: +P.s.toFixed(2), d: +P.d.toFixed(2), y: +P.y.toFixed(2), yaw: +P.heading.toFixed(3), vs: +along.toFixed(2), vd: +across.toFixed(2), fin: P.finishTime != null ? +P.finishTime.toFixed(2) : null });
  },

  ensureRacerMesh(r) {
    if (r.car) return;
    const slot = Math.max(0, this.players.findIndex((p) => p.id === r.id));
    r.name = (this.players.find((p) => p.id === r.id) || {}).name || r.name || 'RIVAL';
    r.slot = slot;
    const car = makeCar({ color: NET_COLORS[slot % NET_COLORS.length], plate: (r.name.slice(0, 3).padEnd(3, 'X') + ' ' + (10 + slot)) });
    r.car = car; r.group = car.group; r.wheels = car.wheels;
    scene.add(r.group);
  },

  startOnlineRace(seed) {
    if (this.racing && (race.state === 'COUNTDOWN' || race.state === 'RACE')) return; // ignore duplicate starts mid-race
    this.inLobby = false; this.uiOpen = false;
    this.el('online-panel').classList.add('hidden');
    startRace(seed);                              // audio, reset (same traffic seed for everyone), 3-2-1 countdown, hides title, shows HUD
    this.racing = true; this.sendT = 0; this.trafficT = 0; this.resultT = 0;
    // park + hide the 7 AI rivals: in online races the humans ARE the grid
    aiRacers.forEach((a, i) => {
      a.group.visible = false; a.s = -900 - i * 40; a.speed = 0; a.knockT = 0; a.finish = null;
      a.vs = 0; a.vd = 0; a.yawOff = 0; a.yawRate = 0;
      a.car.group.userData.beams.forEach((b) => { b.visible = false; });
    });
    // ghosts for the other humans
    this.racers.forEach((r) => { if (r.group) scene.remove(r.group); });
    this.racers = this.players.filter((p) => p.id !== this.you).map((p) => ({
      id: p.id, name: p.name, tS: 0, tD: 0, tYaw: 0, fin: null, dS: 0, dD: 0, dYaw: 0, seen: 0, age: 0, vS: 0,
      // the same shape as an AI rival, for collisions, slipstream and traffic
      s: 0, d: 0, y: 0, speed: 0, vs: 0, vd: 0, yawOff: 0, knockT: 0, bumpT: 0, relPrev: 0, nmCool: -9,
      len: CAR_PROFILES.roadster.len, wid: CAR_PROFILES.roadster.wid, halfLen: P.halfLen, halfWid: P.halfWid, vmax: CAR_TOP_BOOST,
    }));
    this.racers.forEach((r) => this.ensureRacerMesh(r));
    // grid slot = order in the room's player list (host first)
    const mySlot = Math.max(0, this.players.findIndex((p) => p.id === this.you));
    P.rank = mySlot + 1; P.lastRank = mySlot + 1; race.ahead = null; race.behind = null;
    const pg = gridSlot(Math.min(mySlot, 7));
    roadAt(pg.s, pg.d, _T);
    P.x = _T.x; P.z = _T.z; P.heading = _T.a; P.vx = 0; P.vz = 0; P.steer = 0; P.vF = 0; P.vL = 0; P.spinVel = 0;
    P.s = pg.s; P.d = pg.d; P.camYaw = _T.a;
    P.y = 0; P.gy = 0; P.slope = 0; P.camGy = 0; P.vy = 0; P.grounded = true; P.pitch = 0; P.airTime = 0;
    P.gear = 1; P.rpm = 0.18; P.shifting = false; P.shiftDir = 0; P.surge = 0; P.shiftKick = 0; P.shiftJerk = 0;
    const wr = worldToRoad(P.x, P.z, Math.round(pg.s)); P.si = wr.i;
    if (CarPhysics.isReady()) CarPhysics.reset(P.x, P.z, P.heading);
    resetPlayerLean();
    playerCar.group.position.set(P.x, 0, P.z); playerCar.group.rotation.set(0, P.heading, 0);
    playerCar.wheels.forEach((w) => { w.pivot.position.y = CAR.wheelR; w.pivot.rotation.y = 0; if (w.spin) w.spin.rotation.x = 0; });
    syncPlayerShadow();
    const fx = Math.sin(P.heading), fz = Math.cos(P.heading);
    camera.position.set(P.x - fx * 6.7, 2.3, P.z - fz * 6.7);
    camera.lookAt(P.x + fx * 6, 1.85, P.z + fz * 6);
    // ghosts onto their grid slots
    this.racers.forEach((r) => {
      const slot = Math.max(0, this.players.findIndex((p) => p.id === r.id));
      const g = gridSlot(Math.min(slot, 7));
      r.tS = g.s; r.tD = g.d; r.tYaw = roadAngle(g.s); r.dS = r.s = g.s; r.dD = r.d = g.d; r.dYaw = r.tYaw;
      this.placeGhost(r);
    });
  },
  placeGhost(r) {
    if (!r.group) return;
    roadAt(r.dS, r.dD, _T);
    placeOnRoad(r.group, _T, r.dYaw);
  },
  /* per-frame: interpolate ghosts + broadcast own state at 15 Hz + live-refresh online results */
  update(dt) {
    if (!this.racing) return;
    const k = 1 - Math.exp(-11 * dt);
    for (const r of this.racers) {
      r.bumpT = Math.max(0, r.bumpT - dt);
      r.age += dt;
      if (r.seen) {
        // carry on at the last known velocity, so the car is where it is now, not where it was
        if (r.age < 0.4) { r.tS += r.vS * dt; r.tD += r.vd * dt; r.dS += r.vS * dt; r.dD += r.vd * dt; }
        r.dS += (r.tS - r.dS) * (Math.abs(r.tS - r.dS) > 15 ? 1 : k); r.dD += (r.tD - r.dD) * k; r.dYaw = dampAngle(r.dYaw, r.tYaw, 11, dt);
      }
      r.s = r.dS; r.d = r.dD; r.speed = r.vS; r.vs = 0; r.yawOff = 0; r.knockT = 0; // collideWith writes to these
      if (r.group) {
        roadAt(r.dS, r.dD, _T);
        placeOnRoad(r.group, _T, r.dYaw);
        r.group.position.y += r.y;
        if (r.wheels) r.wheels.forEach((w) => { if (w.spin) w.spin.rotation.x += (r.vS / CAR.wheelR) * dt; });
      }
    }
    this.sendT -= dt;
    if (this.sendT <= 0) {
      this.sendT = 1 / 15;
      if (race.state !== 'TITLE') this.sendState();
    }
    this.pingT -= dt;
    if (this.pingT <= 0) { this.pingT = 2; this.pingAt = performance.now(); this.send({ t: 'ping' }); }
    this.trafficT -= dt;
    if (this.trafficT <= 0 && !this.guest()) {
      this.trafficT = 0.1;
      const f = (x) => Math.round(x * 100) / 100;
      // what someone can see, and once a second the whole route (all of it every time is too much for a home upload)
      const all = this.trafficN++ % 10 === 0;
      const at = [P.s, ...this.racers.map((r) => r.s)], c = [];
      traffic.forEach((e, i) => { if (all || at.some((s) => Math.abs(e.s - s) < 700)) c.push([i, f(e.s), f(e.d), f(e.dir * e.speed + e.vs), f(e.yawOff), f(e.laneD)]); });
      this.send({ t: 'tr', lag: +this.lag.toFixed(3), c });
    }
    // live-update the online results table while it is on screen (other humans may still be finishing)
    if (race.state === 'RESULT') {
      this.resultT -= dt;
      if (this.resultT <= 0) { this.resultT = 0.35; refreshOnlineResults(); }
    }
  },
  sortedStandings() {
    const list = [];
    const mySlot = Math.max(0, this.players.findIndex((p) => p.id === this.you));
    list.push({ id: this.you, name: 'YOU', me: true, fin: P.finishTime, s: P.s, slot: mySlot });
    for (const r of this.racers) list.push({ id: r.id, name: r.name, me: false, fin: r.fin, s: r.dS, slot: r.slot != null ? r.slot : Math.max(0, this.players.findIndex((p) => p.id === r.id)) });
    list.sort((a, b) => {
      const af = a.fin != null, bf = b.fin != null;
      if (af && bf) return a.fin - b.fin;
      if (af) return -1;
      if (bf) return 1;
      return b.s - a.s;
    });
    return list;
  },
  finishRank(myTime) {
    let rank = 1;
    for (const r of this.racers) if (r.fin != null && r.fin <= myTime + 0.0001) rank++;
    return rank;
  },
  leave() {
    const wasRacing = this.racing;
    this.racing = false; this.inLobby = false; this.uiOpen = false;
    this.closeSocket();
    this.racers.forEach((r) => { if (r.group) scene.remove(r.group); });
    this.racers = [];
    aiRacers.forEach((a) => { a.group.visible = true; });
    this.el('online-panel').classList.add('hidden');
    this.el('overlay-result').classList.add('hidden');
    this.el('overlay-pause').classList.add('hidden');
    this.el('hud').classList.add('hidden');
    race.paused = false; race.msgLock = false;
    if (this.el('overlay-msg')) this.el('overlay-msg').innerHTML = '';
    race.state = 'TITLE';
    resetRace();
    this.el('overlay-title').classList.remove('hidden');
    this.showForm();
  },
  openPanel(open) {
    const want = open === undefined ? !this.uiOpen : open;
    if (!want) {
      if (this.racing) return;            // don't close the panel mid-race
      this.closeSocket(); this.showForm();
    }
    this.uiOpen = want;
    this.el('online-panel').classList.toggle('hidden', !want);
  },
  init() {
    const bind = (id, fn) => {
      const e = this.el(id);
      if (e) e.addEventListener('click', (ev) => { ev.preventDefault(); ev.stopPropagation(); fn(); });
    };
    bind('btn-online', () => { if (race.state === 'TITLE' && !this.racing) this.openPanel(true); });
    bind('net-create', () => this.createRoom());
    bind('net-join', () => this.joinRoom());
    bind('net-close', () => this.openPanel(false));
    bind('net-leave', () => this.leave());
    bind('net-start', () => { if (this.inLobby && this.you === this.host) this.send({ t: 'start' }); });
    addEventListener('keydown', (e) => {
      const typing = document.activeElement && document.activeElement.tagName === 'INPUT';
      if (e.code === 'KeyO' && race.state === 'TITLE' && !typing && !this.racing) { e.preventDefault(); this.openPanel(); }
      else if (e.code === 'Escape' && (this.uiOpen || this.racing)) { e.preventDefault(); this.leave(); }
      else if (e.code === 'Enter' && this.inLobby && this.you === this.host && !typing) { e.preventDefault(); this.send({ t: 'start' }); }
    });
    // typing Enter in the code/name inputs shouldn't start a solo race: submit the form instead
    const joinOnEnter = (id) => { const el = this.el(id); if (el) el.addEventListener('keydown', (e) => { if (e.code === 'Enter') { e.preventDefault(); e.stopPropagation(); if (this.el('online-form').classList.contains('hidden') === false) { const codeEl = this.el('net-code'); if (codeEl.value && codeEl.value.trim().length === 4) this.joinRoom(); } } }); };
    joinOnEnter('net-code'); joinOnEnter('net-name');
  },
};
net.init();
