// Copyright (C) 2026 Martin Hartenberger
// SPDX-License-Identifier: GPL-3.0-only

// Tests for the WattVibe page (wattvibe_page.html) and the log page (wattvibe_logs.html), each with
// wattvibe_log.js, and for the wait page of an upgrade, in Node with a fake DOM and a fake lamp:
//   node wattvibe/test/pages.js
// The lamp's /app/defaults answer comes from the Berry scripts (test/driver.be --defaults), so the
// native Berry must be built first: make -C lib/libesp32/berry
const fs = require('fs'), path = require('path'), vm = require('vm');
const { execFileSync } = require('child_process');

const dir = path.join(__dirname, '..');
const berry = path.join(dir, '..', 'lib', 'libesp32', 'berry', 'berry');
const out = execFileSync(berry, [path.join(__dirname, 'driver.be'), '--defaults', dir], { encoding: 'utf8' });
const DEFAULTS = JSON.parse(out.split('\n').filter(l => l.startsWith('{')).pop());

let checks = 0, fails = 0;
function check(name, ok) { checks++; if (!ok) { fails++; console.log('FAIL ' + name); } }
const tick = () => new Promise(r => setTimeout(r, 20));

// Loads a page's script with wattvibe_log.js. lamp.answer(path) gives the JSON for a request, or an
// Error for a lamp that does not answer. The page's globals are properties of the returned context.
function open(file, lamp) {
  lamp.calls = []; lamp.urls = []; lamp.intervals = 0; lamp.dots = null;
  const els = {};
  const el = id => els[id] || (els[id] = { id, value: '', textContent: '', innerHTML: '', disabled: false,
    style: {}, dataset: {}, firstChild: null, scrollHeight: 0, scrollTop: 0, clientHeight: 0,
    classList: { contains: () => false }, contains: () => false, getBoundingClientRect: () => ({}),
    removeChild() {}, appendChild() {} });
  const ctx = vm.createContext({
    document: { getElementById: el, addEventListener() {}, createElement: () => el('new' + Math.random()), activeElement: null },
    localStorage: { s: {}, getItem(k) { return this.s[k] || null; }, setItem(k, v) { this.s[k] = v; } },
    AbortController: class { constructor() { this.signal = {}; } abort() {} },
    setTimeout, clearTimeout,
    // 2000 ms: the status poll (counted); 500 ms: the animated dots (run by the tests)
    setInterval: (f, ms) => { if (ms === 500) lamp.dots = f; else lamp.intervals++; return 0; },
    fetch: u => {
      const p = u.split('?')[0], a = lamp.answer(p);
      lamp.calls.push(p); lamp.urls.push(u);
      if (a instanceof Error) return Promise.reject(a);
      return Promise.resolve({ ok: true, json: () => Promise.resolve(JSON.parse(JSON.stringify(a))) });
    },
  });
  ctx.window = ctx;
  ctx.window.addEventListener = () => {};
  const html = fs.readFileSync(path.join(dir, file), 'utf8');
  vm.runInContext(fs.readFileSync(path.join(dir, 'wattvibe_log.js'), 'utf8'), ctx);
  vm.runInContext(html.slice(html.lastIndexOf('<script>') + 8, html.lastIndexOf('</script>')), ctx);
  return { p: ctx, el };
}

async function mainPage() {
  const status = { device_kind: 2, preview_active: false,
    zones: [[0.5, 0.6, 0.7, 0.8, 0.9], [0.7, 0.8, 0.9, 1, 1.05], [0.4, 0.5, 0.6, 0.7, 0.8]],
    zone_colors: [[10, 255], [11, 255], [12, 255], [13, 255], [14, 255], [15, 255]] };
  let defaultsDown = false;
  const lamp = { answer: p => p === '/app/defaults' ? (defaultsDown ? new Error('down') : DEFAULTS) : p === '/app/status' ? status : {} };
  const zt = el => [1, 2, 3, 4, 5].map(i => el('zt' + i).value).join(',');
  const pct = t => t.map(x => Math.round(x * 100)).join(',');

  // 1. Start: input limits from /app/defaults, then polling
  let { p, el } = open('wattvibe_page.html', lamp);
  await tick();
  check('input limits', Object.keys(DEFAULTS.limits).every(k => el(k).min === DEFAULTS.limits[k][0] && el(k).max === DEFAULTS.limits[k][1]));
  check('polling started once', lamp.intervals === 1);
  check('defaults, then status', lamp.calls[0] === '/app/defaults' && lamp.calls.includes('/app/status'));

  // 2. Zone editor: values and names per device kind; Reset fills the lamp's defaults
  lamp.calls = [];
  for (const k of [0, 1, 2]) {
    p.oz(k); await tick();
    check('zones ' + k + ': values', zt(el) === pct(status.zones[k]));
    check('zones ' + k + ': names', [1, 2, 3, 4, 5].every(i => el('zl' + i).textContent === DEFAULTS.zone_names[k][i - 1]));
    p.resetZones(); await tick();
    check('zones ' + k + ': Reset', zt(el) === pct(DEFAULTS.zones[k]));
  }

  // 3. Color editor: names of the device kind; Reset fills the lamp's default colors
  p.ozc(); await tick();
  check('colors: names', [0, 1, 2, 3, 4, 5].every(i => el('zcn' + i).textContent === DEFAULTS.zone_names[2][i]));
  check('colors: values', el('zci1').value === p.hsvToHex(11, 255));
  p.resetColors(); await tick();
  check('colors: Reset', [0, 1, 2, 3, 4, 5].every(i => el('zci' + i).value === p.hsvToHex(DEFAULTS.zone_colors[i][0], DEFAULTS.zone_colors[i][1])));
  check('defaults fetched once', !lamp.calls.includes('/app/defaults'));
  check('hue/sat to RGB', p.hsvToHex(210, 255) === '#0080ff' && p.hsvToHex(0, 0) === '#ffffff');
  const hsv = p.hexToHsv('#0080ff');
  check('RGB to hue/sat', hsv.h === 210 && hsv.s === 255);
  p.lastSt = {}; el('zc').style.display = 'none'; p.ozc(); await tick();
  check('colors: closed until the first status', el('zc').style.display === 'none');

  // 4. Preview button: off at once, until the lamp reports the preview done
  p.previewColors(); await tick();
  check('preview: button off at once', el('zc-prev').disabled === true);
  p.poll(); await tick();
  check('preview: off in the first 3 s', el('zc-prev').disabled === true);
  p.prevAt = Date.now() - 4000; p.poll(); await tick();
  check('preview: on again', el('zc-prev').disabled === false);
  status.preview_active = true; p.poll(); await tick();
  check('preview: follows preview_active', el('zc-prev').disabled === true);
  status.preview_active = false;

  // 5. Equal brightness button in the color editor: the lamp's setting when it opens; a click
  // changes only the editor; Preview shows it, Save sends it, Cancel drops it, Reset: the default
  const sent = k => lamp.urls.filter(u => u.startsWith('/app/cmd?' + k + '='));
  status.equalize = true; p.poll(); await tick();
  p.ozc(); await tick();
  check('equal brightness: lamp setting on open', el('eq').textContent === 'Equal brightness: on');
  lamp.urls = [];
  p.seq(); p.poll(); await tick();
  check('equal brightness: click changes the editor only', el('eq').textContent === 'Equal brightness: off' && sent('eq').length === 0);
  p.prevAt = 0; p.previewColors(); await tick();
  check('equal brightness: preview with it', sent('preview').length === 1 && sent('preview')[0].endsWith('&peq=0'));
  el('zc').style.display = 'none'; p.ozc(); await tick();
  check('equal brightness: Cancel drops it', el('eq').textContent === 'Equal brightness: on');
  p.resetColors(); await tick();
  check('equal brightness: Reset sets the default', el('eq').textContent === 'Equal brightness: ' + (DEFAULTS.equalize ? 'on' : 'off'));
  p.seq(); p.saveColors(); await tick();
  check('equal brightness: Save sends it', sent('eq').length === 1 && sent('eq')[0] === '/app/cmd?eq=' + (DEFAULTS.equalize ? 0 : 1) && sent('zcolors').length === 1);
  delete status.equalize; p.poll(); await tick(); p.ozc(); await tick();
  check('equal brightness: off without the status key', el('eq').textContent === 'Equal brightness: off');

  // 6. Status text: a trailing '...' is animated, and stands still while the lamp does not answer
  const frames = n => Array.from({ length: n }, () => { lamp.dots(); return el('st').textContent; });
  for (const s of ['scanning (about 10 s)', 'connecting', 'not connected, retrying']) {
    status.status = s + '...'; p.poll(); await tick();
    check('animated: ' + s, frames(6).sort().join('|') === ['.', '.', '..', '..', '...', '...'].map(x => s + x).join('|'));
  }
  p.off(true);
  check('animation stands still: lamp not reachable', frames(3).every(t => t === 'not connected, retrying...'));
  p.off(false);
  status.status = 'connected (bike)'; p.poll(); await tick();
  check('other status not animated', frames(3).every(t => t === 'connected (bike)'));
  delete status.status;

  // 2k pace: shown and entered as min:s, sent in seconds
  status.device_kind = 1; status.pace_2k = 105; p.poll(); await tick();
  const pace = el('pace2k');
  check('2k pace: shown as min:s', pace.value === '1:45');
  const enter = async t => { lamp.urls = []; pace.value = t; p.sp2k(pace); const shown = pace.value; await tick(); return shown + ' ' + sent('pace2k').map(u => u.split('=')[1]).join(); };
  check('2k pace: 2:10', await enter('2:10') === '2:10 130');
  check('2k pace: 2:05', await enter(' 2:05 ') === '2:05 125');
  check('2k pace: dot and comma', await enter('1.45') === '1:45 105' && await enter('1,45') === '1:45 105');
  for (const t of ['', '105', '1:5', '1:60', 'abc', '-1:45', '1:45:00'])
    check('2k pace: rejected "' + t + '"', await enter(t) === '1:45 ');
  const lim = DEFAULTS.limits.pace2k;
  check('2k pace: limits', await enter('0:10') === p.fmtPace(lim[0]) + ' ' + lim[0] && await enter('99:00') === p.fmtPace(lim[1]) + ' ' + lim[1]);
  status.device_kind = 2; p.poll(); await tick();

  // 7. Device list: 'Scanning…' only during a scan, also when it finds nothing
  const devs = el('devs'), opts = [];
  devs.appendChild = o => opts.push(o);
  devs.removeChild = () => opts.shift();
  Object.defineProperty(devs, 'firstChild', { get: () => opts[0] || null });
  const list = async (scan, devices) => {
    status.scan_active = scan; status.devices = devices; p.poll(); await tick();
    return opts.map(o => o.textContent).join('|');
  };
  const bike = { mac: 'AABBCCDDEEFF', name: 'Trainer', type: 0, rssi: -60, kind: 0 };
  check('device list: scanning', await list(true, []) === 'Scanning…');
  check('device list: scan ended, nothing found', await list(false, []) === '-- scan first --');
  await list(true, []);
  check('device list: device found', await list(true, [bike]) === '-- select device --|Trainer (Bike)');
  check('device list: kept after the scan', await list(false, [bike]) === '-- select device --|Trainer (Bike)');
  delete status.scan_active; delete status.devices;

  // 8. No answer to /app/defaults at start: polling anyway, limits with a later poll
  defaultsDown = true;
  ({ p, el } = open('wattvibe_page.html', lamp));
  await tick();
  check('no defaults: polling started', lamp.intervals === 1 && lamp.calls.includes('/app/status'));
  check('no defaults: no limits yet', p.LIM === null && el('ftp').min === undefined);
  defaultsDown = false; lamp.calls = [];
  p.poll(); await tick();
  check('later poll fetches the defaults', lamp.calls.includes('/app/defaults') && el('ct').min === DEFAULTS.limits.ct[0]);
  check('lamp shown as reachable', p.offline === false);
  p.oz(1); await tick();
  check('zone names after late defaults', el('zl1').textContent === DEFAULTS.zone_names[1][0]);
}

async function logPage() {
  let st = { log_seq: 3, up: 10000, heap_free: 50, heap_min: 40 };
  let tail = { seq: 3, up: 10000, first: 1, keep: 50, lines: [[1, 100, 'a'], [2, 200, 'b'], [3, 300, 'c']] };
  let down = false;
  const lamp = { answer: path => down ? new Error('down') : path === '/app/status' ? st : tail };
  const { p, el } = open('wattvibe_logs.html', lamp);
  check('log: info before the first answer', el('info').textContent === '0 lines kept in this browser (up to ' + p.wvl.MAX + ').');
  await tick();
  check('log: memory', el('mem').textContent.startsWith('Free memory: 50 kB'));
  check('log: lines', el('log').textContent.split('\n').length === 3);
  check('log: info with the lamp\'s size', el('info').textContent === '3 lines kept in this browser (up to ' + p.wvl.MAX + '). The lamp keeps its last 50.');
  st = { log_seq: 100, up: 20000, heap_free: 50, heap_min: 40 };
  tail = { seq: 100, up: 20000, first: 41, keep: 50, lines: [[41, 15000, 'x']] };
  p.poll(); await tick();
  check('log: missing lines', el('log').textContent.includes('--- 37 lines missing (the lamp keeps only its last 50) ---'));
  down = true; p.poll(); await tick();
  check('log: lamp not reachable', el('mem').textContent === 'Lamp not reachable, retrying…');
}

// The wait page of an upgrade by OTA url (HTTP_SCRIPT_UPGRADE_WAIT in xdrv_01_9_webserver.ino), with a
// fake clock: answers = [seconds after the start, HTTP status (0: no answer), lamp uptime in ms]
function upgradePage() {
  const ino = fs.readFileSync(path.join(dir, '..', 'tasmota', 'tasmota_xdrv_driver', 'xdrv_01_9_webserver.ino'), 'utf8');
  const def = ino.match(/HTTP_SCRIPT_UPGRADE_WAIT\[\] PROGMEM =\n([\s\S]*?";)[^\n]*\n(?=const|#)/)[1];
  const js = def.split('\n').map(l => l.match(/^\s*"(.*?)"/)[1]).join('');
  const msg = ino.match(/HTTP_MSG_UPGRADE_WAIT\[\] PROGMEM =\n([\s\S]*?";)\n/)[1];
  check('upgrade: no percent sign (printf)', !js.includes('%') && !msg.includes('%'));
  const run = (answers, seconds) => {
    let now = 1e12, timers = [];
    const r = { opened: null, at: 0, uf: { style: { display: 'none' } }, urls: [], shown: null };
    const start = now, s = () => (now - start) / 1000;
    vm.runInNewContext(js, {
      Date: { now: () => now }, JSON,
      history: { replaceState: (a, b, u) => { r.shown = u; } },
      location: { replace: u => { r.opened = u; r.at = s(); } },
      eb: () => r.uf,
      setTimeout: (f, ms) => timers.push([now + ms, f]),
      XMLHttpRequest: class {
        open(m, u) { r.urls.push(u); }
        send() {
          const a = answers.filter(x => x[0] <= s()).pop();
          this.status = a[1];
          this.responseText = a[1] === 200 ? JSON.stringify({ up: a[2] + (s() - a[0]) * 1000 }) : a[1] ? 'File Not Found' : '';
          this.onloadend();
        }
      },
    });
    while (timers.length && !r.opened && s() < seconds) { const t = timers.shift(); now = t[0]; t[1](); }
    return r;
  };
  // old firmware, restart, safeboot (404), download (no answer), new firmware without and with its scripts
  let r = run([[0, 200, 5000], [12, 0], [20, 404], [28, 0], [70, 404], [85, 200, 4000]], 600);
  check('upgrade: opens WattVibe when finished', r.opened !== null && r.opened.startsWith('/app?') && r.at >= 85 && r.at < 90);
  check('upgrade: no hint before 3 minutes', r.uf.style.display === 'none');
  check('upgrade: refresh does not start it again', r.shown === '/up');
  check('upgrade: only asks for the status', r.urls.every(u => u.startsWith('/app/status?')));
  r = run([[0, 200, 5000]], 175);
  check('upgrade: not restarted, keeps waiting', r.opened === null && r.uf.style.display === 'none');
  r = run([[0, 200, 5000], [12, 0], [20, 404]], 190);
  check('upgrade: stuck in safeboot, link after 3 minutes', r.opened === null && r.uf.style.display === 'block');
  r = run([[0, 200, 5000], [12, 0], [240, 200, 4000]], 600);
  check('upgrade: slow, still opens WattVibe after the link', r.opened !== null && r.at < 250 && r.uf.style.display === 'block');
}

(async () => {
  await mainPage();
  await logPage();
  upgradePage();
  console.log(checks + ' checks, ' + fails + ' failed');
  process.exit(fails ? 1 : 0);
})();
