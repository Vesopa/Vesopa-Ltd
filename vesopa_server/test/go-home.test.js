// Vesopa Go's Home for a venue with no products (owner, 2026-12-12): the
// day's takings with the last five payments (/api/tap/today `recent`), and
// the logo's corner radius a manager sets from Go (/api/tap/go-options/look).
const assert = require('assert');
const http = require('http');
const express = require('express');

const { issueTerminalToken } = require('../src/auth');
const tap = require('../src/tap');

const SECRET = 'go-home-test-secret';
const OFFICE = 'jony@venue.test';
let saved = null; // epos_go_options row

const pool = {
  async getConnection() { throw new Error('not used'); },
  async query(sql, args = []) {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (s.startsWith('SELECT COUNT(*) AS sales')) {
      return [[{ sales: 3, net_minor: 125000, covers: 0, tips_minor: 0, discount_minor: 0, first_at: null, last_at: null }]];
    }
    if (s.startsWith('SELECT pay.method AS method, COUNT(*)')) {
      return [[{ method: 'qr', count: 2, total_minor: 100000 }, { method: 'cash', count: 1, total_minor: 25000 }]];
    }
    if (s.startsWith('SELECT pay.method AS method, COALESCE(pay.applied_minor')) {
      assert.ok(/ORDER BY at DESC LIMIT 5$/.test(s), 'newest five');
      assert.strictEqual(args[0], OFFICE);
      return [[
        { method: 'qr', amount_minor: 50000, at: new Date('2026-12-12T10:05:00Z'), clerk: 'Rony' },
        { method: 'cash', amount_minor: '25000', at: new Date('2026-12-12T09:40:00Z'), clerk: null },
      ]];
    }
    if (/FROM epos_(orders|order_lines)/.test(s)) return [[]];
    if (s.includes('FROM bo_clarks c')) {
      const staff = {
        1: { name: 'Rony', pin: '1234', grp: 5, is_manager: 1 },
        2: { name: 'Sam', pin: '2222', grp: 6, is_manager: 0 },
      }[args[0]];
      return [staff && args[1] === OFFICE ? [staff] : []];
    }
    if (s.startsWith('CREATE TABLE IF NOT EXISTS epos_go_options')) return [{}];
    if (s.startsWith('SELECT options FROM epos_go_options')) return [saved ? [{ options: saved }] : []];
    if (s.startsWith('INSERT INTO epos_go_options')) {
      saved = args[1];
      return [{ affectedRows: 1 }];
    }
    throw new Error('unexpected SQL in test: ' + s.slice(0, 90));
  },
};

async function main() {
  const app = express();
  app.use(express.json());
  app.use(tap.tapRoutes({ pool, secret: SECRET, fetchImpl: async () => ({ ok: false, status: 404, text: async () => '{}' }) }));
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  const token = issueTerminalToken({ officeEmail: OFFICE, officeId: 1, email: 'rony@venue.test' }, SECRET);
  const go = async (method, path, body) => {
    const r = await fetch(base + path, {
      method,
      headers: { Authorization: 'Bearer ' + token, ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: r.status, body: await r.json().catch(() => null) };
  };
  try {
    // Today: the takings, the payments by method, and the last five.
    const today = await go('GET', '/api/tap/today');
    assert.strictEqual(today.status, 200);
    assert.strictEqual(today.body.net_minor, 125000);
    assert.strictEqual(today.body.payments.reduce((n, p) => n + p.count, 0), 3);
    assert.deepStrictEqual(today.body.recent, [
      { method: 'qr', amount_minor: 50000, at: '2026-12-12T10:05:00.000Z', clerk: 'Rony' },
      { method: 'cash', amount_minor: 25000, at: '2026-12-12T09:40:00.000Z', clerk: null },
    ]);

    // The logo's corners: a manager only, kept between 4 and 9.
    assert.strictEqual((await go('PUT', '/api/tap/go-options/look', { clerk_id: 2, pin: '2222', mark_radius: 8 })).status, 403);
    assert.strictEqual((await go('PUT', '/api/tap/go-options/look', { clerk_id: 1, pin: '9999', mark_radius: 8 })).status, 403);
    assert.strictEqual((await go('PUT', '/api/tap/go-options/look', { clerk_id: 1, pin: '1234', mark_radius: 'big' })).status, 400);
    const ok = await go('PUT', '/api/tap/go-options/look', { clerk_id: 1, pin: '1234', mark_radius: 8 });
    assert.strictEqual(ok.status, 200);
    assert.strictEqual(ok.body.mark_radius, 8);
    assert.strictEqual(JSON.parse(saved).mark_radius, 8);
    const high = await go('PUT', '/api/tap/go-options/look', { clerk_id: 1, pin: '1234', mark_radius: 20 });
    assert.strictEqual(high.body.mark_radius, 9);
    // Nothing else of the venue's options moved.
    assert.strictEqual(JSON.parse(saved).idle_seconds, 120);
    console.log('go-home.test.js: all passed');
  } finally {
    server.close();
  }
}

main().catch((e) => { console.error(e); process.exit(1); });
