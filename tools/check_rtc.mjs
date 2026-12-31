// Two real Chromes race each other: the constant streams must go straight between them, and fall back to the
// relay when the link dies or cannot be made. Needs a fresh web export.   node tools/check_rtc.mjs
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const ROOT = path.join(import.meta.dirname, '..'), PORT = 18093;
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const REPORT = / race \d+ fps.*live now \d+ best \d+ ms by [\w -]+, browser: [\w/]+ to \w+ \d+ ms/;
const kids = [], dirs = [];
let failed = false;
const check = (ok, what) => { if (!ok) failed = true; console.log(ok ? '  ok  ' : '  FAIL', what); };

const HOOK = `(() => {
  const S = window.__s = { ws: {}, dc: {}, dcIn: {}, opts: null, pcs: [], code: null, start: 0 };
  const block = location.hash === '#block';
  const type = (d) => { const t = typeof d === 'string' ? d : new TextDecoder().decode(d); return (t.match(/"t":"(\\w+)"/) || [])[1]; };
  const send = WebSocket.prototype.send;
  WebSocket.prototype.send = function (d) { const t = type(d); if (block && t === 'rtc') return; S.ws[t] = (S.ws[t] || 0) + 1; return send.call(this, d); };
  const WS = window.WebSocket;
  window.WebSocket = class extends WS { constructor(...a) { super(...a); this.addEventListener('message', (e) => { if (typeof e.data !== 'string') return; const m = JSON.parse(e.data); if (m.t === 'room') { S.code = m.code; S.map = m.map; S.n = m.players.length; } if (m.t === 'start') S.start++; }); } };
  const PC = window.RTCPeerConnection;
  window.RTCPeerConnection = class extends PC { constructor(c) { super(location.hash === '#relay' ? { ...c, iceTransportPolicy: 'relay' } : c); S.ice = c.iceServers; S.pcs.push(this); } createDataChannel(l, o) { S.opts = { ordered: o.ordered, maxRetransmits: o.maxRetransmits, negotiated: o.negotiated }; const c = super.createDataChannel(l, o); c.addEventListener('message', async (e) => { const t = type(e.data instanceof Blob ? await e.data.arrayBuffer() : e.data); S.dcIn[t] = (S.dcIn[t] || 0) + 1; }); return c; } };
  const ds = RTCDataChannel.prototype.send;
  RTCDataChannel.prototype.send = function (d) { const t = type(d); S.dc[t] = (S.dc[t] || 0) + 1; return ds.call(this, d); };
})()`;

async function browser(i) {
  const dir = mkdtempSync(path.join(tmpdir(), 'lr-rtc-')); dirs.push(dir);
  const p = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${dir}`, '--window-size=640,400', '--mute-audio', '--no-first-run',
    '--disable-features=WebRtcHideLocalIpsWithMdns', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
  kids.push(p);
  const port = await new Promise((ok, no) => { let t = ''; p.stderr.on('data', (d) => { t += d; const m = t.match(/127\.0\.0\.1:(\d+)/); if (m) ok(m[1]); }); setTimeout(() => no(new Error('Chrome did not start')), 15000); });
  const page = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find((t) => t.type === 'page');
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => { ws.onopen = r; });
  let n = 0; const waiting = new Map();
  ws.onmessage = (e) => { const m = JSON.parse(e.data); if (waiting.has(m.id)) { waiting.get(m.id)(m.result); waiting.delete(m.id); } else if (m.method === 'Runtime.consoleAPICalled' && m.params.type === 'error') console.log(`  [browser ${i}]`, m.params.args.map((a) => a.value).join(' ').slice(0, 300)); };
  const cmd = (method, params = {}) => new Promise((r) => { waiting.set(++n, r); ws.send(JSON.stringify({ id: n, method, params })); });
  await cmd('Page.enable'); await cmd('Runtime.enable');
  await cmd('Page.addScriptToEvaluateOnNewDocument', { source: HOOK });
  const js = async (x) => (await cmd('Runtime.evaluate', { expression: x, returnByValue: true, awaitPromise: true })).result?.value;
  const key = async (code, kc, k = code) => { const o = { code, key: k, windowsVirtualKeyCode: kc }; await cmd('Input.dispatchKeyEvent', { type: 'keyDown', ...o, ...(k.length === 1 ? { text: k } : {}) }); await wait(90); await cmd('Input.dispatchKeyEvent', { type: 'keyUp', ...o }); await wait(90); };
  const until = async (x, ms = 15000) => { const end = Date.now() + ms; while (Date.now() < end) { if (await js(x)) return true; await wait(150); } return false; };
  return { cmd, js, key, until,
    open: async (hash) => { await cmd('Page.navigate', { url: 'about:blank' }); await cmd('Page.navigate', { url: `http://localhost:${PORT}/play/${hash}` }); await until(`document.querySelector('#status') && getComputedStyle(document.querySelector('#status')).visibility === 'hidden' || !document.querySelector('#status')`, 30000); await wait(2500); },
    shot: async (f) => { const { writeFileSync } = await import('node:fs'); writeFileSync(f, Buffer.from((await cmd('Page.captureScreenshot', { format: 'png' })).data, 'base64')); } };
}

async function race(a, b, hash) {
  await Promise.all([a.open(hash), b.open(hash)]);
  await a.key('KeyO', 79, 'o'); for (let i = 0; i < 3; i++) await a.key('Tab', 9); await a.key('Enter', 13);
  if (!await a.until('__s.code')) return false;
  const code = await a.js('__s.code');
  await b.key('KeyO', 79, 'o'); await b.key('Tab', 9);
  for (const c of code) await b.key('Key' + c, c.charCodeAt(0), c);
  await b.key('Tab', 9); await b.key('Enter', 13);
  return a.until('__s.n === 2');
}
const counts = async (p, ms) => { const x = JSON.parse(await p.js('JSON.stringify(__s)')); await wait(ms); const y = JSON.parse(await p.js('JSON.stringify(__s)')); const d = (k, t) => (y[k][t] || 0) - (x[k][t] || 0); return { wsS: d('ws', 's'), wsTr: d('ws', 'tr'), dcS: d('dc', 's'), dcTr: d('dc', 'tr'), inS: d('dcIn', 's'), inTr: d('dcIn', 'tr') }; };

try {
  // with a real key in .env, also race through the real relay; without one, a stand-in hands out the passwords
  try { process.loadEnvFile(path.join(ROOT, '.env')); } catch { /* none */ }
  const real = process.env.TURN_KEY_ID && process.env.TURN_KEY_API_TOKEN, logDir = mkdtempSync(path.join(tmpdir(), 'lr-rtc-')), env = { ...process.env, LR_LOG: path.join(logDir, 'net.log') };
  dirs.push(logDir);
  if (!real) {
    const api = createServer((q, r) => { const ok = q.url.includes('/keys/test-id/') && q.headers.authorization === 'Bearer test-token'; r.writeHead(ok ? 201 : 401); r.end(JSON.stringify({ iceServers: [{ urls: ['stun:stun.cloudflare.com:3478'] }, { urls: ['turn:127.0.0.1:9?transport=udp'], username: 'u', credential: 'c' }] })); });
    await new Promise((ok) => api.listen(0, ok));
    Object.assign(env, { TURN_KEY_ID: 'test-id', TURN_KEY_API_TOKEN: 'test-token', TURN_API: `http://127.0.0.1:${api.address().port}` });
  }
  kids.push(spawn('node', ['server.js', String(PORT)], { cwd: ROOT, env, stdio: 'ignore' }));
  const [a, b] = await Promise.all([browser(1), browser(2)]);
  check(await race(a, b, ''), 'two browsers in one room');
  check(await a.until('__s.dcIn.dq > 2') && await b.until('__s.dcIn.dq > 2'), 'direct link up in the lobby, both ways');
  console.log('       channel', await a.js('JSON.stringify(__s.opts)'));
  check(await a.js("__s.ice.some((x) => x.credential && String(x.urls).includes('turn:'))"), 'browser got the relay and its password from our server');
  if (process.env.SHOTS) await a.shot(process.env.SHOTS + '/lobby.png');
  const t0 = Date.now(), links = await b.js('__s.pcs.length');
  await a.key('ArrowRight', 39);
  await a.until("__s.map !== 'rahbar'"); await a.key('Enter', 13); // at once: the start waits for whoever is still loading
  check(await b.until('__s.start', 25000) && await a.until('__s.start'), `host changes the map, both load it, race starts (${Date.now() - t0} ms)`);
  check(await b.js('__s.pcs.length') === links && await b.js('__s.map') === 'city', 'same room, same links');
  await wait(5000);
  if (process.env.SHOTS) await a.shot(process.env.SHOTS + '/race.png');
  let [x, y] = await Promise.all([counts(a, 4000), counts(b, 4000)]);
  console.log('       4 s, host ', JSON.stringify(x), '\n       4 s, guest', JSON.stringify(y));
  check(x.dcS > 40 && y.dcS > 40 && x.inS > 40 && y.inS > 40 && y.inTr > 20, 'cars and traffic go directly');
  check(x.wsS + x.wsTr + y.wsS === 0, 'and not through the relay as well');
  for (let i = 0; i < 30 && !REPORT.test(readFileSync(env.LR_LOG, 'utf8')); i++) await wait(300); // the browser's part comes with the second one
  await b.js('__s.pcs.forEach((p) => p.close())'); await wait(2800);
  [x, y] = await Promise.all([counts(a, 2500), counts(b, 2500)]);
  check(x.wsS > 25 && y.wsS > 25 && x.wsTr > 10, `link cut mid-race: back on the relay (host ${x.wsS}, guest ${y.wsS} states in 2.5 s)`);
  check(await race(a, b, '#block'), 'again, with direct links made impossible');
  await a.key('Enter', 13); await b.until('__s.start'); await wait(4000);
  [x, y] = await Promise.all([counts(a, 2500), counts(b, 2500)]);
  check(x.wsS > 25 && y.wsS > 25 && x.dcS === 0, `race runs on the relay (host ${x.wsS}, guest ${y.wsS} states in 2.5 s)`);
  if (real) {
    check(await race(a, b, '#relay'), 'again, allowed to use only the Cloudflare relay');
    check(await a.until('__s.dcIn.dq > 4', 20000), 'link up through the Cloudflare relay');
    await wait(11000);
  } else console.log('  --   no TURN key in .env: the real relay was not tried');
  const log = readFileSync(env.LR_LOG, 'utf8').trim().split('\n');
  check(log.some((l) => REPORT.test(l)), 'both players report their link and frame rate');
  if (real) check(log.some((l) => /all: direct \d+ . relay of p-low \d+ . relay of p-high \d+ . both relays \d+/.test(l)), 'all four routes come up and are timed');
  check(!/\d+\.\d+\.\d+\.\d+/.test(log.join()), 'no addresses in the log');
  console.log('       ' + [log[2], log.at(-1)].join('\n       '));
} catch (e) { failed = true; console.log('  FAIL', e); }
for (const k of kids) k.kill();
await wait(500);
for (const d of dirs) rmSync(d, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
console.log('RTC CHECK:', failed ? 'FAILED' : 'PASSED');
process.exit(failed ? 1 : 0);
