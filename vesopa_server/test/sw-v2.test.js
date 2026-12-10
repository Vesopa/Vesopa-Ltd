/**
 * The new back office's service worker (public/sw-v2.js), without a browser.
 *
 * 2026-12-10: the first version answered /v2/ page loads from its saved copy,
 * so a phone kept running the release before last. Now:
 *   - a page load always goes to the server first, and the saved copy is used
 *     only when the server cannot be reached;
 *   - versioned files come from the device first (a release changes their address);
 *   - /api/ is never touched;
 *   - a new worker deletes the older workers' caches.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

function load({ online = true, status = 200 } = {}) {
  const listeners = {};
  const stores = new Map([['vesopa-v2-2026-12-10.1', new Map([['/v2/__shell', 'OLD PAGE']])]]);
  const fetched = [];
  const cacheApi = {
    async keys() { return [...stores.keys()]; },
    async delete(k) { return stores.delete(k); },
    async open(k) {
      if (!stores.has(k)) stores.set(k, new Map());
      const m = stores.get(k);
      const key = (r) => (typeof r === 'string' ? r : new URL(r.url).pathname + new URL(r.url).search);
      return { async match(r) { return m.get(key(r)); }, async put(r, res) { m.set(key(r), res.body); } };
    },
  };
  const self = {
    location: { origin: 'https://bo.test' },
    addEventListener: (t, f) => { listeners[t] = f; },
    skipWaiting() {},
    clients: { async claim() {} },
  };
  const sandbox = {
    self, caches: cacheApi, URL, Promise, setTimeout, console,
    fetch: async (req) => {
      fetched.push(new URL(req.url).pathname);
      if (!online) throw new TypeError('offline');
      if (status >= 500) return { ok: false, status, type: 'basic', headers: { get: () => 'text/html' }, body: 'SERVER ERROR PAGE', clone() { return this; } };
      return { ok: true, status, type: 'basic', headers: { get: () => 'text/html; charset=utf-8' }, body: 'NEW PAGE', clone() { return this; } };
    },
  };
  vm.createContext(sandbox);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'public', 'sw-v2.js'), 'utf8'), sandbox);
  const request = (p, mode = 'cors', method = 'GET') => ({ url: `https://bo.test${p}`, mode, method });
  const fire = async (req) => {
    let answer = null;
    listeners.fetch({ request: req, respondWith: (pr) => { answer = pr; } });
    return answer ? await answer : null;
  };
  const activate = async () => { let w; listeners.activate({ waitUntil: (p) => { w = p; } }); await w; };
  return { fire, request, fetched, stores, activate };
}

async function main() {
  console.log('Back office v2 (/v2/): the service worker\n');

  let w = load();
  await w.activate();
  assert.deepStrictEqual([...w.stores.keys()], [], 'the older worker\'s cache is gone');
  ok('a new worker deletes the older workers\' caches');

  w = load();
  const page = await w.fire(w.request('/v2/sales-explorer', 'navigate'));
  assert.strictEqual(page.body, 'NEW PAGE');
  assert.deepStrictEqual(w.fetched, ['/v2/sales-explorer']);
  ok('a /v2/ page always comes from the server first, never from an old copy');

  w = load({ online: false });
  await w.activate();
  const cache = w.stores;
  const version = /const VERSION = '([^']+)'/.exec(fs.readFileSync(path.join(__dirname, '..', 'public', 'sw-v2.js'), 'utf8'))[1];
  cache.set(`vesopa-v2-${version}`, new Map([['/v2/__shell', 'SAVED PAGE']]));
  const offline = await w.fire(w.request('/v2/', 'navigate'));
  assert.strictEqual(offline, 'SAVED PAGE');
  ok('the saved copy only when the server cannot be reached');

  // A release restarting the back office answers 502 for a few seconds: the
  // saved page opens, never the server's error page (owner, 2026-12-11).
  w = load({ status: 502 });
  await w.activate();
  w.stores.set(`vesopa-v2-${version}`, new Map([['/v2/__shell', 'SAVED PAGE']]));
  assert.strictEqual(await w.fire(w.request('/v2/', 'navigate')), 'SAVED PAGE');
  ok('a server error (502 while it restarts) opens the saved page, not the error page');

  w = load();
  assert.strictEqual(await w.fire(w.request('/api/receipts/1/pdf')), null);
  assert.strictEqual(await w.fire(w.request('/api/x', 'cors', 'POST')), null);
  assert.strictEqual(await w.fire(w.request('/dashboard', 'navigate')), null);
  ok('figures (/api/), changes and the classic back office are never touched');

  w = load();
  await w.fire(w.request('/app.js?v=abc'));
  await w.fire(w.request('/app.js?v=abc'));
  assert.deepStrictEqual(w.fetched, ['/app.js'], 'a versioned file is fetched once');
  ok('versioned files come from the device after the first time');

  // Notifications: shown with the app's icon and badge; a tap opens the page it is about.
  {
    const listeners = {};
    const shown = [];
    const posted = [];
    const opened = [];
    const win = { url: 'https://bo.test/v2/', focus: async () => {}, postMessage: (m) => posted.push(m) };
    const self = {
      location: { origin: 'https://bo.test' }, addEventListener: (t, f) => { listeners[t] = f; }, skipWaiting() {},
      registration: { showNotification: async (title, o) => shown.push({ title, ...o }) },
      clients: { claim: async () => {}, matchAll: async () => (opened.useWindow ? [win] : []), openWindow: async (u) => opened.push(u) },
    };
    const sb = { self, caches: { keys: async () => [] }, URL, Promise, setTimeout, console, fetch: async () => ({}) };
    vm.createContext(sb);
    vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'public', 'sw-v2.js'), 'utf8'), sb);
    let w;
    listeners.push({ data: { json: () => ({ title: 'Refund £4.50', body: 'Till 1 · M. Islam', url: '/v2/bill-report', tag: 'refund-1' }) }, waitUntil: (p) => { w = p; } });
    await w;
    assert.strictEqual(shown[0].title, 'Refund £4.50');
    assert.strictEqual(shown[0].body, 'Till 1 · M. Islam');
    assert.strictEqual(shown[0].icon, '/assets/v2/icon-192.png');
    assert.strictEqual(shown[0].data.url, '/v2/bill-report');
    listeners.push({ data: { json: () => ({ title: 'x', url: 'https://evil.example/' }) }, waitUntil: (p) => { w = p; } });
    await w;
    assert.strictEqual(shown[1].data.url, '/v2/', 'a link off the back office is never followed');
    let closed = false;
    listeners.notificationclick({ notification: { close: () => { closed = true; }, data: { url: '/v2/bill-report' } }, waitUntil: (p) => { w = p; } });
    await w;
    assert.ok(closed);
    assert.deepStrictEqual(opened, ['/v2/bill-report'], 'no window open: one opens on the page');
    opened.useWindow = true;
    listeners.notificationclick({ notification: { close() {}, data: { url: '/v2/devices' } }, waitUntil: (p) => { w = p; } });
    await w;
    assert.deepStrictEqual(JSON.parse(JSON.stringify(posted)), [{ type: 'vesopa:open', url: '/v2/devices' }], 'a window open: it changes page itself');
    ok('a notification shows with the app icon; a tap opens its page, never a link elsewhere');
  }

  const v2 = fs.readFileSync(path.join(__dirname, '..', 'public', 'v2.js'), 'utf8');
  assert.ok(/updateViaCache: 'none'/.test(v2) && /controllerchange/.test(v2) && /reg\.update\(\)/.test(v2));
  ok('the page checks for a new worker and reloads once when one takes over');

  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
