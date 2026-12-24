/**
 * The online installers' public API (src/online_install.js): what version to
 * install, and the server checking each step. No database: db.js is stubbed.
 */
'use strict';

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const path = require('node:path');

process.env.RELEASES_SECRET = 'test-secret';

// A tiny in-memory stand-in for db.js.
const sessions = new Map();
const events = [];
const releasesRows = [
  { id: 7, app: 'till', version: '1.16.67', file: 'VesopaEPOS-Setup-1.16.67.exe', size: 34500000, sha256: 'a'.repeat(64), signed: 0, withdrawn_at: null },
  { id: 6, app: 'till', version: '1.16.66', file: 'VesopaEPOS-Setup-1.16.66.exe', size: 34400000, sha256: 'b'.repeat(64), signed: 1, withdrawn_at: null },
];
const dbPath = require.resolve(path.join(__dirname, '..', 'src', 'db.js'));
require.cache[dbPath] = {
  id: dbPath, filename: dbPath, loaded: true,
  exports: {
    pool: null,
    async run(sql, p) {
      if (sql.startsWith('INSERT INTO adm_install_sessions')) {
        sessions.set(p[0], { id: p[0], app: p[1], release_id: p[2], version: p[3], started_at: new Date(), events: 0, outcome: null });
      } else if (sql.startsWith('INSERT INTO adm_install_events')) {
        events.push({ session: p[0], step: p[1], status: p[2], pc_ms: p[3], verified: p[5] });
      } else if (sql.startsWith('UPDATE adm_install_sessions')) {
        const s = sessions.get(p[2]);
        Object.assign(s, { last_step: p[0], outcome: p[1], events: s.events + 1 });
      }
      return {};
    },
    async one(sql, p) {
      if (sql.includes('FROM adm_install_sessions')) { const s = sessions.get(p[0]); return s && s.app === p[1] ? s : null; }
      if (sql.includes('FROM adm_releases WHERE id')) return releasesRows.find((r) => r.id === p[0]) || null;
      return null;
    },
    async all(sql, p) {
      return releasesRows.filter((r) => r.app === p[0] && !r.withdrawn_at);
    },
  },
};

const express = require('express');
const { router } = require('../src/online_install');

function serve() {
  const app = express();
  app.use(router);
  app.use((req, res) => res.status(404).json({ error: 'not found' }));
  return new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
}

async function call(base, method, p, body) {
  const r = await fetch(base + p, { method, headers: body ? { 'Content-Type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined });
  return { status: r.status, json: await r.json() };
}

test('online installer API', async (t) => {
  const server = await serve();
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(() => server.close());

  const a = await call(base, 'GET', '/install/till.json');
  await t.test('the newest published version, with a signed address and a session', () => {
    assert.strictEqual(a.status, 200);
    assert.strictEqual(a.json.version, '1.16.67');
    assert.strictEqual(a.json.sha256, 'a'.repeat(64));
    assert.match(a.json.url, /^https:\/\/admin\.vesopa\.com\/dl\/7\/[a-f0-9]{40}\/VesopaEPOS-Setup-1\.16\.67\.exe$/);
    assert.match(a.json.session, /^[a-f0-9]{32}$/);
  });

  await t.test('an unknown app is 404', async () => {
    assert.strictEqual((await call(base, 'GET', '/install/nope.json')).status, 404);
  });

  await t.test('steps are recorded with the PC\'s milliseconds', async () => {
    const r = await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'downloading', status: 'ok', ms: 5321 });
    assert.strictEqual(r.status, 200);
    assert.strictEqual(r.json.ok, true);
    assert.strictEqual(typeof r.json.server_ms, 'number');
    assert.strictEqual(events.at(-1).pc_ms, 5321);
  });

  await t.test('verifying: the right fingerprint passes, a wrong one does not', async () => {
    const good = await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'verifying', ms: 80, data: { sha256: 'A'.repeat(64) } });
    assert.strictEqual(good.json.verified, true);
    const bad = await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'verifying', ms: 80, data: { sha256: 'c'.repeat(64) } });
    assert.strictEqual(bad.json.verified, false);
  });

  await t.test('done: the installed version must be the one sent', async () => {
    const no = await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'done', ms: 1, data: { installed: '1.16.66' } });
    assert.strictEqual(no.json.verified, false);
    const yes = await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'done', ms: 1, data: { installed: '1.16.67' } });
    assert.strictEqual(yes.json.verified, true);
    assert.strictEqual(sessions.get(a.json.session).outcome, 'installed');
  });

  await t.test('bad reports are refused', async () => {
    assert.strictEqual((await call(base, 'POST', '/install/till/events', { session: 'x', step: 'done', ms: 1 })).status, 400);
    assert.strictEqual((await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'hack', ms: 1 })).status, 400);
    assert.strictEqual((await call(base, 'POST', '/install/till/events', { session: a.json.session, step: 'done', ms: -5 })).status, 400);
    assert.strictEqual((await call(base, 'POST', '/install/kitchen/events', { session: a.json.session, step: 'done', ms: 1 })).status, 404);
  });
});
