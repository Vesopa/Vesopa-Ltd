/**
 * Vesopa Play on a TV (vesopa_go/web/site/app/cast/google), in a browser,
 * against the real routes, the real till relay and real sockets:
 *   - each screen is drawn from the back office's own words, inside the page;
 *   - the bill a till rings up is on the TV well inside a second, and so is an
 *     order the kitchen gets, with no reload;
 *   - the same TV is given another screen; it reconnects after a dropped socket;
 *   - the buttons of the phone's live notification (src/go_live.js) change the
 *     screen and stop the TV, on a Chromecast and inside Vesopa Go on a TV.
 *
 * SHOTS=dir node test/play-tv-browser.test.js also saves pictures of each.
 */
'use strict';

const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');
const express = require('express');
const jwt = require('jsonwebtoken');
const { WebSocketServer, WebSocket } = require('ws');
const { createAlexa, alexaRoutes } = require('../src/play_alexa');
const { attachDisplayRelay } = require('../src/display_link');
const { launch, sleep } = require('./lib/chrome');

const OFFICE = 'venue@x.test';
const PAGE = path.join(__dirname, '..', '..', 'vesopa_go', 'web', 'site', 'app', 'cast', 'google', 'index.html');
let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

(async () => {
  console.log('Vesopa Play on a TV');
  const pool = { async query(sql) { return /venue_name/.test(sql) ? [[{ venue_name: 'The Vesopa Kitchen' }]] : [[]]; } };
  const minute = (n) => new Date(Date.now() - n * 60000);
  const ticket = (n, items, o = {}) => ({ id: `t${n}`, ticketNo: n, tableNumber: n - 8, placedAt: minute(3), lines: items.map((name) => ({ quantity: 1, name })), stations: [{ status: 'open' }], ...o });
  let board = [];
  let adverts = [];
  const play = { spotifyGet: { async player() { return { playing: true, progress_ms: 60000, item: { id: 's', name: 'Late Service', artists: ['The Night Kitchen'], duration_ms: 200000, image: null }, device: { name: 'Bar', volume: 40 } }; } } };
  const svc = createAlexa({ pool, play, kitchen: { async loadBoard() { return board; } }, skillId: 'x', verify: false, adverts: async () => adverts, log: { warn() {} }, tokenKey: 'S', cacheMs: 3000 });
  const app = express();
  app.use(express.json());
  app.use(alexaRoutes({ svc, secret: 'S', pool }));
  // The page as it is served, but for the one address it may talk to and
  // Google's script.
  const html = fs.readFileSync(PAGE, 'utf8');
  const here = html.replace(/<script src="https:\/\/www\.gstatic[^>]*><\/script>/, '').replace(/var API_OK = .*;/, 'var API_OK = /^http:\\/\\/127\\.0\\.0\\.1/;');
  assert.notStrictEqual(here, html);
  app.get('/tv', (req, res) => {
    res.type('html').send(here);
  });
  const server = http.createServer(app);
  const wss = new WebSocketServer({ server, path: '/ws' });
  const relay = attachDisplayRelay(wss, { pool, secret: 'S', wanted: (o) => svc.wantsBills(o), onBill: (o) => svc.touched(o, 'bill') });
  svc.useRelay(relay);
  svc.attachCast(wss, 'S');
  const live = require('../src/go_live').createGoLive({ pool, secret: 'S', tv: svc, kitchen: { async readModes() { return {}; } }, send: async () => 'ok', firebase: () => true, log: { warn() {} } });
  svc.useLive(live);
  await new Promise((go) => { server.listen(0, go); });
  const { port } = server.address();
  const local = `http://127.0.0.1:${port}`;

  const browser = await launch(`${local}/tv`, { width: 1280, height: 720 });
  if (!browser) { console.log('  skipped: no Chromium here'); process.exit(0); }
  const { cdp } = browser;
  try {
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 720, deviceScaleFactor: 1, mobile: false });
    let sockets = 0;
    wss.on('connection', (ws, req) => { if (/Mozilla/.test(req.headers['user-agent'] || '')) { sockets++; tv = ws; } });
    let tv = null;
    const shot = async (name) => { if (process.env.SHOTS) { fs.mkdirSync(process.env.SHOTS, { recursive: true }); await sleep(700); const { data } = await cdp.send('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(process.env.SHOTS, `tv-${name}.png`), Buffer.from(data, 'base64')); } };
    const show = (role) => cdp.eval(`window.vesopaShow(${JSON.stringify({ type: 'show', token: svc.castToken('S', OFFICE, role).token, api: local })});`);
    const until = async (what, js) => { if (!(await cdp.until(js, { tries: 200, every: 25 }))) throw new Error(`never on the TV: ${what}`); };
    const sees = (text) => until(text, `return document.body.innerText.includes(${JSON.stringify(text)});`);
    const count = (css) => cdp.eval(`return document.querySelectorAll(${JSON.stringify(css)}).length;`);
    /** Nothing a customer should read is cut off by the edge of the TV. */
    const fits = async (what) => {
      const over = await cdp.eval(`return [...document.querySelectorAll('main *')].filter((e) => { const r = e.getBoundingClientRect(); return r.width && !e.closest('.items, .cut') && (r.right > innerWidth + 1 || r.bottom > innerHeight + 1 || r.left < -1 || r.top < -1); }).map((e) => e.className || e.tagName);`);
      assert.deepStrictEqual(over, [], `${what} fits the screen`);
    };

    await sees('Ready for Vesopa Go');
    await shot('ready');

    await show('kitchen');
    await sees('No orders waiting');
    await sleep(300);
    let t = Date.now();
    board = [ticket(12, ['Beef burger', 'Fries', 'Onion rings'], { rushed: true, placedAt: minute(9) })];
    svc.touched(OFFICE);
    await sees('#12');
    const first = Date.now() - t;
    await shot('kitchen-1');
    board = [...board, ticket(13, ['Toastie', 'Flat white']), ticket(14, ['Soup of the day', 'Bread roll', 'Butter']), ticket(15, ['Fish and chips', 'Mushy peas', 'Tartare sauce'], { tableNumber: null, kind: 'takeaway' })];
    svc.touched(OFFICE);
    await sees('#15');
    assert.strictEqual(await count('.order.new'), 3, 'the new ones slide in, the old one stays');
    await fits('four orders');
    await shot('kitchen-4');
    board = Array.from({ length: 11 }, (_, i) => ticket(12 + i, ['Beef burger with bacon and cheese', 'Fries', 'Side salad']));
    svc.touched(OFFICE);
    await sees('more waiting');
    assert.match(await cdp.eval("return document.querySelector('.orders').innerText;"), /\+4/);
    await fits('eleven orders');
    await shot('kitchen-11');
    assert.ok(first < 1000, `an order took ${first} ms`);
    ok(`kitchen: an order is on the TV in ${first} ms, new ones slide in, the rest are counted`);

    // The same TV, another screen.
    board = [ticket(41, ['Soup'], { stations: [{ status: 'done', doneAt: new Date() }] }), ticket(42, ['Soup'], { stations: [{ status: 'done', doneAt: minute(1) }] }), ticket(43, ['Pie']), ticket(44, ['Pie']), ticket(45, ['Pie'])];
    svc.touched(OFFICE);
    await show('customer');
    await sees('Please collect');
    await fits('numbers');
    await shot('customer-numbers');

    const till = new WebSocket(`ws://127.0.0.1:${port}/ws`);
    const wants = new Promise((go) => { till.on('message', (m) => { const x = JSON.parse(m); if (x.type === 'display.paired_list' && x.list.length) go(); }); });
    await new Promise((go) => { till.on('open', go); });
    till.send(JSON.stringify({ type: 'display.hello', role: 'till', device: 't1', name: 'Bar till', token: jwt.sign({ scope: 'terminal', office: OFFICE }, 'S') }));
    await wants;
    const ring = (o) => till.send(JSON.stringify({ type: 'display.basket', data: { state: 'sale', paid_minor: 0, discount_minor: 0, ...o } }));
    t = Date.now();
    ring({ lines: [{ name: 'Flat white', quantity: 1, total_minor: 320 }], total_minor: 320 });
    await sees('£3.20');
    const quick = Date.now() - t;
    const lines = ['Flat white', 'Toastie', 'Beef burger', 'Large fries', 'Lemonade', 'Sticky toffee pudding with custard', 'Kids pizza', 'Apple juice', 'Side salad', 'Coffee'].map((name, i) => ({ name, quantity: i % 3 === 0 ? 2 : 1, total_minor: 320 + i * 95 }));
    lines.splice(1, 0, { name: 'Oat milk', quantity: 2, total_minor: 0, modifier: true });
    ring({ lines, total_minor: 7475, discount_minor: 500 });
    await sees('£74.75');
    await sees('Ready to collect');
    await fits('a long bill');
    await shot('customer-bill');
    ring({ state: 'paid', lines, total_minor: 7475, change_minor: 525 });
    await sees('Change £5.25');
    await fits('paid');
    await shot('customer-paid');
    assert.ok(quick < 1000, `the bill took ${quick} ms`);
    ok(`customer: numbers to collect; the bill is on the TV in ${quick} ms, then paid and change`);

    // Adverts between customers, under the numbers.
    adverts = [{ kind: 'image', url: 'https://backoffice.vesopaepos.com/play-assets/brand/og-play.png', seconds: 5 }];
    const orders = board;
    board = [];
    svc.touched(OFFICE);
    ring({ state: 'idle', lines: [], total_minor: 0 });
    await until('the advert', "return !!document.querySelector('body.advert #adverts img');");
    await fits('adverts');
    assert.strictEqual(await cdp.eval("return document.getElementById('adverts').offsetHeight === innerHeight;"), true, 'the whole screen');
    await shot('customer-advert');
    // The bar goes by itself, the advert does not, and an order brings it back.
    await sleep(7000);
    const quiet = "return document.body.classList.contains('quiet');";
    await until('the bar gone', quiet);
    assert.strictEqual(await count('#adverts img'), 1);
    board = [{ id: 'q', ticketNo: 77, placedAt: new Date(), lines: [{ quantity: 1, name: 'Tea' }], stations: [{ status: 'open' }] }];
    svc.touched(OFFICE);
    await until('the bar back for an order', "return !document.body.classList.contains('quiet') && document.body.innerText.includes('#77');");
    board = orders;
    ring({ lines: lines.slice(0, 2), total_minor: 640 });
    await sees('£6.40');
    assert.strictEqual(await count('#adverts *'), 0, 'a customer comes before the adverts');
    ok('adverts have the whole TV between customers, their bar comes and goes, and they stop for a bill');

    // The socket drops: the page finds its way back and is live again.
    const had = sockets;
    tv.terminate();
    for (let i = 0; i < 100 && sockets === had; i++) await sleep(100);
    assert.ok(sockets > had, 'it connected again');
    await sleep(400);
    t = Date.now();
    ring({ lines: lines.slice(0, 3), total_minor: 955 });
    await sees('£9.55');
    assert.ok(Date.now() - t < 1000);
    ok('a dropped connection comes back live by itself');

    await show('nowplaying');
    await sees('Late Service');
    await fits('the song');
    await shot('song');
    await cdp.send('Page.reload');
    await sleep(300);
    await sees('Late Service');
    ok('the song; the last screen comes back when the page opens again');

    // The live notification's buttons.
    const castNow = async (role) => {
      const { id } = live.begin(OFFICE, { role, tv: 'Counter TV', fcm: 'phone:'.padEnd(40, 'p'), platform: 'android' });
      await cdp.eval(`window.vesopaShow(${JSON.stringify({ type: 'show', token: svc.castToken('S', OFFICE, role, null, id).token, api: local })});`);
      for (let i = 0; i < 100 && !(live.casts.get(id) || {}).on; i++) await sleep(20);
      return id;
    };
    const press = (id, a) => live.act({ k: 'tv', o: OFFICE, i: id, a });
    adverts = [];
    board = orders;
    ring({ state: 'idle', lines: [], total_minor: 0 });
    svc.touched(OFFICE);
    const id = await castNow('kitchen');
    await until('the kitchen', "return document.querySelectorAll('.order').length > 0 && !document.body.innerText.includes('Please collect');");
    t = Date.now();
    assert.strictEqual(await press(id, 'customer'), true);
    await sees('Please collect');
    const changed = Date.now() - t;
    assert.ok(changed < 1000, `another screen took ${changed} ms`);
    assert.strictEqual(JSON.parse(Buffer.from((await cdp.eval("return JSON.parse(localStorage.getItem('vesopa.cast')).token;")).split('.')[0], 'base64url')).r, 'customer', 'and it is the one that comes back');
    const stopped = async (how) => {
      await sees('Ready for Vesopa Go');
      assert.strictEqual(await cdp.eval("return localStorage.getItem('vesopa.cast');"), null, how);
      await sleep(1500);
      assert.strictEqual(svc.tvOn(id), false, `${how}: it does not come back by itself`);
    };
    // On a Chromecast: Google's own way to close.
    await cdp.eval("window.cast = { framework: { CastReceiverContext: { getInstance: function () { return { stop: function () { window.closed_ = true; } }; } } } };");
    assert.strictEqual(await press(id, 'stop'), true);
    await stopped('Chromecast');
    assert.strictEqual(await cdp.eval('return window.closed_ === true;'), true);
    await shot('stopped');
    // It can be cast to again; and in Vesopa Go on a TV the page asks the app to close.
    const two = await castNow('kitchen');
    await sees('Orders');
    await cdp.eval('delete window.cast;');
    const asked = [];
    cdp.socket.on('message', (raw) => { const m = JSON.parse(raw); if (m.method === 'Page.frameRequestedNavigation') asked.push(m.params.url); });
    await cdp.send('Page.enable');
    assert.strictEqual(await press(two, 'stop'), true);
    await stopped('Vesopa Go on a TV');
    assert.deepStrictEqual(asked, ['vesopago://tv/stop']);
    assert.deepStrictEqual(cdp.thrown, []);
    ok(`the phone's buttons: another screen in ${changed} ms, and Stop, on both kinds of TV`);
    till.terminate();
  } finally {
    await browser.close();
    wss.close();
    server.close(); server.closeAllConnections();
  }
  console.log(`\n${passed} passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
