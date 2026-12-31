#!/usr/bin/env node
/* =========================================================
   Lahore Rush — tiny zero-dependency multiplayer relay + static server.
   Run:   node server.js [port]        (default 8080)
   Then everyone opens the printed http://<address>:<port> link, one player
   clicks "Create Room" and shares the 4-letter code, the others "Join".
   ========================================================= */
const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const zlib = require('zlib');

try { process.loadEnvFile(path.join(__dirname, '.env')); } catch (e) { /* no .env: fine */ }
const PORT = Number(process.argv[2] || process.env.PORT || 8080);
const INDEX = path.join(__dirname, 'index.html');

/* ---------- static server ---------- */
/* the single-file game is ~6.4 MB uncompressed but only ~2.4 MB gzipped / ~1.9 MB brotli;
   compressing once at startup makes phone/tunnel loads several times faster */
let indexRaw = null, indexGzip = null, indexBr = null;
function loadIndex() {
  const buf = fs.readFileSync(INDEX);
  indexRaw = buf;
  indexGzip = zlib.gzipSync(buf, { level: 9 });
  indexBr = zlib.brotliCompressSync(buf);
}

/* the Godot web build, at /play/ (export it first: see godot/README.md, Exports) */
const WEB = path.join(__dirname, 'builds', 'web');
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.wasm': 'application/wasm', '.png': 'image/png' };
const webCache = new Map(); // file name -> { etag, gz: Promise<Buffer> }
function serveWeb(name, req, res) {
  const file = path.join(WEB, name);
  fs.stat(file, (err, st) => {
    if (err) { res.writeHead(404, { 'Content-Type': 'text/plain' }); res.end('Not found. Export the Godot web build first (godot/README.md, Exports).'); return; }
    const etag = `"${st.size}-${Math.round(st.mtimeMs)}"`;
    const headers = { 'Content-Type': TYPES[path.extname(name)] || 'application/octet-stream', 'Cache-Control': 'no-cache', ETag: etag, Vary: 'Accept-Encoding' };
    if (String(req.headers['if-none-match'] || '').replace(/^W\//, '') === etag) { res.writeHead(304, headers); res.end(); return; }
    if (!String(req.headers['accept-encoding'] || '').includes('gzip')) {
      res.writeHead(200, { ...headers, 'Content-Length': st.size });
      fs.createReadStream(file).on('error', () => res.destroy()).pipe(res);
      return;
    }
    let e = webCache.get(name);
    if (!e || e.etag !== etag) {
      e = { etag, gz: fs.promises.readFile(file).then((b) => new Promise((ok, no) => zlib.gzip(b, (er, z) => (er ? no(er) : ok(z))))) };
      webCache.set(name, e);
    }
    e.gz.then((z) => { res.writeHead(200, { ...headers, 'Content-Encoding': 'gzip', 'Content-Length': z.length }); res.end(z); },
      () => { webCache.delete(name); res.writeHead(500); res.end('could not be read'); });
  });
}

const server = http.createServer((req, res) => {
  const url = (req.url || '/').split('?')[0];
  // the plain link opens the Godot game, so nobody lands in the old one by accident; that one is at /old/
  if (url === '/play' || ((url === '/' || url === '/index.html') && fs.existsSync(path.join(WEB, 'index.html')))) {
    res.writeHead(302, { Location: '/play/' }); res.end();
  } else if (url === '/' || url === '/index.html' || url === '/old' || url === '/old/') {
    fs.stat(INDEX, (err, st) => {
      if (err) { res.writeHead(500); res.end('index.html not found next to server.js'); return; }
      try {
        if (!indexRaw || st.mtimeMs !== loadIndex.mtime) { loadIndex(); loadIndex.mtime = st.mtimeMs; }
      } catch (e) { res.writeHead(500); res.end('index.html could not be read'); return; }
      const ae = String(req.headers['accept-encoding'] || '');
      const headers = { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-cache', 'Vary': 'Accept-Encoding' };
      let body = indexRaw;
      if (ae.includes('br')) { headers['Content-Encoding'] = 'br'; body = indexBr; }
      else if (ae.includes('gzip')) { headers['Content-Encoding'] = 'gzip'; body = indexGzip; }
      headers['Content-Length'] = body.length;
      res.writeHead(200, headers);
      res.end(body);
    });
  } else if (/^\/play\/(index[\w.]*)?$/.test(url)) serveWeb(url.slice(6) || 'index.html', req, res);
  else if (url === '/health') { res.writeHead(200); res.end('ok'); }
  else if (url === '/favicon.ico') { res.writeHead(204); res.end(); }
  else { res.writeHead(404); res.end('not found'); }
});

/* ---------- relay for browsers whose networks block direct links (Cloudflare TURN) ----------
   Needs TURN_KEY_ID and TURN_KEY_API_TOKEN, in .env or the environment. Players only ever get the
   short-lived passwords made here, never the key. */
let ice = null;
async function refreshIce() {
  const { TURN_KEY_ID: id, TURN_KEY_API_TOKEN: token, TURN_API = 'https://rtc.live.cloudflare.com' } = process.env;
  if (!id || !token) return;
  let next = 12 * 3600e3;
  try {
    const r = await fetch(`${TURN_API}/v1/turn/keys/${encodeURIComponent(id)}/credentials/generate-ice-servers`, {
      method: 'POST', headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' }, body: JSON.stringify({ ttl: 172800 }), signal: AbortSignal.timeout(10000),
    });
    if (!r.ok) throw new Error('HTTP ' + r.status + (r.status === 401 || r.status === 403 || r.status === 404 ? ': check TURN_KEY_ID and TURN_KEY_API_TOKEN' : ''));
    const list = (await r.json()).iceServers;
    if (!Array.isArray(list)) throw new Error('unexpected answer');
    if (!ice) console.log('  Relay for blocked networks: ready');
    ice = list;
  } catch (e) { console.log('  Relay for blocked networks: failed,', e.message); next = 60e3; }
  setTimeout(refreshIce, next).unref();
}
refreshIce();

/* ---------- rooms ---------- */
const rooms = new Map();               // code -> { code, hostId, started, players: Map(id -> client) }
const clients = new Set();
let nextId = 1;
const MAX_PLAYERS = 8;
function newId() { return 'p' + (nextId++); }
function newCode() {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  let c;
  do { c = ''; for (let i = 0; i < 4; i++) c += chars[Math.floor(Math.random() * chars.length)]; } while (rooms.has(c));
  return c;
}

/* ---------- minimal RFC6455 websocket (text frames only) ---------- */
function sendFrame(sock, op, data) {
  if (!sock || sock.destroyed) return;
  const len = data.length;
  let head;
  if (len < 126) { head = Buffer.alloc(2); head[1] = len; }
  else if (len < 65536) { head = Buffer.alloc(4); head[1] = 126; head.writeUInt16BE(len, 2); }
  else { head = Buffer.alloc(10); head[1] = 127; head.writeBigUInt64BE(BigInt(len), 2); }
  head[0] = 0x80 | op;
  try { sock.write(Buffer.concat([head, data])); } catch (e) { /* socket closing */ }
}
function sendJSON(client, obj) {
  if (client && client.socket && !client.socket.destroyed) sendFrame(client.socket, 0x1, Buffer.from(JSON.stringify(obj)));
}
function onData(client, chunk) {
  client.buf = Buffer.concat([client.buf, chunk]);
  for (;;) {
    const b = client.buf;
    if (b.length < 2) return;
    const op = b[0] & 0x0f, masked = b[1] & 0x80, len0 = b[1] & 0x7f;
    let off = 2, len = len0;
    if (len0 === 126) { if (b.length < 4) return; len = b.readUInt16BE(2); off = 4; }
    else if (len0 === 127) { if (b.length < 10) return; len = Number(b.readBigUInt64BE(2)); off = 10; }
    if (len > 65536) { client.socket.destroy(); return; }    // the biggest real message (all the traffic) is ~10 KB
    let mask = null;
    if (masked) { if (b.length < off + 4) return; mask = b.subarray(off, off + 4); off += 4; }
    if (b.length < off + len) return;
    const payload = Buffer.from(b.subarray(off, off + len));
    if (mask) for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
    client.buf = b.subarray(off + len);
    if (op === 1) { try { handleMessage(client, JSON.parse(payload.toString('utf8'))); } catch (e) { /* ignore bad json */ } }
    else if (op === 8) { try { client.socket.end(); } catch (e) { } return; }
    else if (op === 9) sendFrame(client.socket, 0xA, payload);   // ping → pong
  }
}
server.on('upgrade', (req, socket) => {
  const key = req.headers['sec-websocket-key'];
  if (!key) { socket.destroy(); return; }
  const accept = crypto.createHash('sha1').update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + '\r\n\r\n');
  socket.setNoDelay(true);
  const client = { socket, buf: Buffer.alloc(0), id: newId(), name: 'PLAYER', room: null };
  clients.add(client);
  socket.on('data', (c) => onData(client, c));
  socket.on('close', () => dropClient(client));
  socket.on('error', () => { });
});
function dropClient(client) {
  clients.delete(client);
  leaveRoom(client);
}
function leaveRoom(client) {
  const room = client.room;
  if (!room) return;
  client.room = null;
  if (!room.players.has(client.id)) return;
  room.players.delete(client.id);
  if (room.players.size === 0) { // keep the code for a while: a reload or a dropped connection can come back to it
    clearTimeout(room.wait); room.wait = null;
    room.empty = setTimeout(() => rooms.delete(room.code), 600e3).unref();
    return;
  }
  if (room.hostId === client.id) room.hostId = room.players.keys().next().value;
  room.started = false;
  if (room.wait && everyoneReady(room)) startRoom(room); else broadcastRoom(room);
}
function sanitizeName(n) { return String(n || '').toUpperCase().replace(/[^A-Z0-9 _-]/g, '').trim().slice(0, 10) || 'PLAYER'; }
function roomMsg(room, forClient) {
  return {
    t: 'room', code: room.code, you: forClient ? forClient.id : null, host: room.hostId, map: room.map, started: room.started, starting: !!room.wait, ice: ice || undefined,
    players: [...room.players.values()].map((c) => ({ id: c.id, name: c.name, slot: c.slot, racing: !!c.racing, ready: isReady(room, c) })),
  };
}
function broadcastRoom(room) {
  for (const c of room.players.values()) sendJSON(c, roomMsg(room, c));
}

const mapName = (m) => (typeof m === 'string' && /^[a-z]{1,16}$/.test(m) ? m : null);
const isReady = (room, c) => room.v === 0 || c.map === room.map; // has the room's map loaded (the old game never says)
const everyoneReady = (room) => [...room.players.values()].every((c) => isReady(room, c));
function startRoom(room) {
  clearTimeout(room.wait); room.wait = null;
  room.started = true; room.startedAt = Date.now();
  for (const c of room.players.values()) c.racing = true;
  broadcastRoom(room);
  const players = [...room.players.values()].map((c) => ({ id: c.id, name: c.name, slot: c.slot }));
  const seed = crypto.randomBytes(4).readUInt32BE(0); // same fresh traffic layout for the host and every guest
  for (const c of room.players.values()) sendJSON(c, { t: 'start', players, seed, at: room.startedAt / 1000 });
  console.log(`[room ${room.code}] race started with ${players.length} player(s)`);
}

/* ---------- how each player's links and frame rate are doing, one line every few seconds ---------- */
const LOG = process.env.LR_LOG || path.join(__dirname, 'builds', 'net.log');
const LOG_MAX = 5e6; // bytes; full = no more lines until the file is deleted
function logLinks(client, m) {
  const room = client.room, now = Date.now();
  if (!room || now - (client.diagAt || 0) < 3000 || !Array.isArray(m.links)) return;
  client.diagAt = now;
  const text = (x, max) => String(x).replace(/[^\w /.-]/g, '').slice(0, max);
  const n = (x) => (Number.isFinite(x) ? Math.round(x) : '?');
  const links = m.links.slice(0, MAX_PLAYERS).map((l) => {
    const other = room.players.get(l && l.id);
    return other && ` | ${other.name} ${other.id}: ${l.live ? 'live' : 'SERVER'} now ${n(l.ms)} best ${n(l.best)} ms by ${text(l.route, 20)}, browser: ${text(l.web, 60)}, all: ${text(l.routes, 120)}`;
  });
  const line = `${new Date(now).toLocaleTimeString('en-GB')} ${room.code} ${client.name} ${client.id} ${m.racing ? 'race' : 'lobby'} ${n(m.fps)} fps, worst frame ${n(m.worst)} ms, server ${n(m.server)} ms${links.filter(Boolean).join('')}\n`;
  fs.stat(LOG, (err, st) => { if (err || st.size < LOG_MAX) fs.appendFile(LOG, line, () => { }); });
}

/* ---------- protocol ---------- */
function handleMessage(client, m) {
  if (!m || typeof m !== 'object') return;
  // v: the game's PROTO (godot/scripts/net.gd). The old game and tabs from before it send none, so they count as 0.
  const v = Number.isInteger(m.v) ? m.v : 0;
  if (m.t === 'create') {
    leaveRoom(client);
    client.name = sanitizeName(m.name);
    const room = { code: newCode(), hostId: client.id, map: mapName(m.map), v, started: false, players: new Map() };
    rooms.set(room.code, room);
    client.room = room; client.map = mapName(m.has); client.racing = false; client.slot = 0;
    room.players.set(client.id, client);
    broadcastRoom(room);
    console.log(`[room ${room.code}] created by ${client.name}`);
  } else if (m.t === 'join') {
    const code = String(m.code || '').toUpperCase().trim();
    const room = rooms.get(code);
    if (!room) { sendJSON(client, { t: 'error', msg: 'Room ' + code + ' not found — check the code.' }); return; }
    if (v !== room.v) { // other maps, physics or messages: their cars would drive sideways through ours
      sendJSON(client, { t: 'error', msg: v < room.v ? `Room ${code} needs the new version of the game. Close this tab and open the link again.` : `Room ${code} was made in an older version of the game. Its host should close the tab, open the link again and make a new room.` });
      console.log(`[room ${code}] refused ${sanitizeName(m.name)}: game version ${v}, room has ${room.v}`);
      return;
    }
    if (room.players.size >= MAX_PLAYERS) { sendJSON(client, { t: 'error', msg: 'Room is full (8 players max).' }); return; }
    leaveRoom(client);
    client.name = sanitizeName(m.name);
    client.room = room; client.map = mapName(m.has); client.racing = false;
    if (room.players.size === 0) { clearTimeout(room.empty); room.hostId = client.id; }
    const taken = [...room.players.values()].map((c) => c.slot); // a colour of their own, for as long as they stay
    for (client.slot = 0; taken.includes(client.slot);) client.slot++;
    room.players.set(client.id, client);
    broadcastRoom(room);
    console.log(`[room ${room.code}] ${client.name} joined (${room.players.size} players)`);
  } else if (m.t === 'start') {
    const room = client.room;
    if (!room || room.hostId !== client.id || room.wait || Date.now() - (room.startedAt || 0) < 3000) return;
    if (everyoneReady(room)) { startRoom(room); return; }
    room.wait = setTimeout(() => startRoom(room), 20e3); // the big map takes 8 s or more; a page in the background never loads: do not wait for ever
    broadcastRoom(room);
  } else if (m.t === 'map') { // the host picks where the room races next
    const room = client.room, map = mapName(m.map);
    if (!room || room.hostId !== client.id || !map || map === room.map) return;
    room.map = map;
    broadcastRoom(room);
  } else if (m.t === 'here') { // in the lobby or in the race, with this map loaded
    const room = client.room;
    if (!room) return;
    client.map = mapName(m.map); client.racing = !!m.racing;
    if (room.wait && everyoneReady(room)) startRoom(room); else broadcastRoom(room);
  } else if (m.t === 's') {
    const room = client.room;
    if (!room) return;
    for (const c of room.players.values()) if (c !== client) sendJSON(c, { t: 's', id: client.id, at: Number.isFinite(m.at) ? m.at : undefined, lag: +m.lag || 0, s: +m.s, d: +m.d, y: +m.y, yaw: +m.yaw, vs: +m.vs, vd: +m.vd, fin: m.fin != null ? +m.fin : null, n: m.n ? 1 : 0 });
  } else if (m.t === 'bump' || m.t === 'th' || m.t === 'tr' || (m.t === 'rtc' && m.to)) { // rtc: browsers setting up a direct link
    const room = client.room;
    if (!room || (m.t === 'tr' && room.hostId !== client.id)) return; // only the host drives the traffic
    const out = { ...m, id: client.id };
    for (const c of room.players.values()) if (c !== client && (!m.to || c.id === m.to)) sendJSON(c, out);
  } else if (m.t === 'diag') {
    logLinks(client, m);
  } else if (m.t === 'ping') {
    sendJSON(client, { t: 'pong', a: m.a, at: Date.now() / 1000 });
  }
}

// hosting proxies drop silent sockets, and a lobby waiting for friends is silent
setInterval(() => { for (const c of clients) sendFrame(c.socket, 0x9, Buffer.alloc(0)); }, 20000).unref();

/* ---------- listen ---------- */
server.listen(PORT, () => {
  console.log('');
  console.log('  LAHORE RUSH — multiplayer relay running');
  console.log('  Local:    http://localhost:' + PORT);
  console.log('  Old version of the game: add /old/ to any of these addresses');
  const nets = os.networkInterfaces();
  for (const name of Object.keys(nets)) for (const ni of nets[name] || []) {
    if (ni.family === 'IPv4' && !ni.internal) console.log('  Network:  http://' + ni.address + ':' + PORT + '   (friends on the same Wi-Fi open this)');
  }
  console.log('  Remote friends: deploy this folder to any free Node host (Railway / Render / Fly),');
  console.log('                  or run a quick tunnel:  npx cloudflared tunnel --url http://localhost:' + PORT + '  (or ngrok http ' + PORT + ')');
  console.log('  Then: one player clicks ONLINE RACE → Create Room, shares the 4-letter code.');
  console.log('');
});
