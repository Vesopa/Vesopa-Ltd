// What a Vesopa Go device runs as, set by the back office (src/go_modes.js).
const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');

const SECRET = 'test-secret';
const OFFICE = 'venue@venue.test';
// Registered through Vesopa Go (tap.js createVenue): offices.plan = 'tap'.
const TAP_OFFICE = 'stall@venue.test';
const plans = new Map([[OFFICE, 'pro'], [TAP_OFFICE, 'tap']]);
const modes = new Map(); // `${office}|${device}` -> row
const seats = new Map([
  ['seat-1', { device_id: 'ipad-1', device_name: 'Bar iPad', kind: 'go' }],
  ['seat-2', { device_id: 'phone-2', device_name: 'Stall phone', kind: 'go' }],
]);
const displaySeats = [];

const pool = {
  async query(sql, args = []) {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (s.startsWith('CREATE TABLE IF NOT EXISTS bo_go_device_modes')) return [{}];
    if (s.startsWith('SELECT device_id, device_name, kind FROM bo_till_seats WHERE id = ?')) {
      const row = seats.get(args[0]);
      return [row ? [row] : []];
    }
    // Settings, Licences (GET /api/go/licence).
    if (s.startsWith('SELECT device_name, kind, signed_in_at, signed_in_by, last_seen_at FROM bo_till_seats WHERE id = ?')) {
      const row = seats.get(args[0]);
      return [row ? [{ ...row, signed_in_at: new Date('2026-12-01T10:00:00Z'), signed_in_by: 'jo@venue.test', last_seen_at: null }] : []];
    }
    if (s.startsWith('SELECT COUNT(*) AS n FROM bo_till_seats')) return [[{ n: 2 }]];
    // requireTerminal's seat check.
    if (s.includes('FROM bo_till_seats') && s.includes('released_at')) {
      if (s.startsWith('SELECT device_id, device_name, signed_in_at')) {
        return [[{ device_id: 'ipad-1', device_name: 'Bar iPad', signed_in_at: new Date(), last_seen_at: new Date() }]];
      }
      return [[{ id: args[0], released_at: null }]];
    }
    if (s.startsWith('SELECT mode FROM bo_go_device_modes')) {
      const row = modes.get(`${args[0]}|${args[1]}`);
      return [row ? [row] : []];
    }
    if (s.startsWith('INSERT INTO bo_go_device_modes (office, device_id, mode, running, running_at)')) {
      const key = `${args[0]}|${args[1]}`;
      modes.set(key, { mode: 'ask', ...(modes.get(key) || {}), device_id: args[1], running: args[2] });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('INSERT INTO bo_go_device_modes (office, device_id, mode, updated_by)')) {
      const key = `${args[0]}|${args[1]}`;
      modes.set(key, { ...(modes.get(key) || {}), device_id: args[1], mode: args[2], updated_by: args[3] });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('SELECT device_id, mode, running')) {
      return [[...modes.entries()].filter(([k]) => k.startsWith(args[0] + '|')).map(([, v]) => v)];
    }
    if (s.startsWith('SELECT name FROM offices')) return [[{ name: 'The Venue' }]];
    if (s.startsWith('SELECT plan FROM offices WHERE contact_email = ?')) return [plans.has(args[0]) ? [{ plan: plans.get(args[0]) }] : []];
    if (s.startsWith('SELECT contact_email FROM offices WHERE id = ?')) return [[{ contact_email: Number(args[0]) === 8 ? TAP_OFFICE : OFFICE }]];
    throw new Error('unexpected SQL in test: ' + s.slice(0, 90));
  },
};

// The licences module, faked: a display seat is counted.
require.cache[require.resolve('../src/licences')] = {
  exports: {
    signInDevice: async (_p, d) => { displaySeats.push(d); return `dseat-${displaySeats.length}`; },
    stateFor: async (_p, office, kind) => ({
      kind, label: 'Vesopa Go', locked: false, status: 'active', endsAt: '2027-01-01T00:00:00.000Z', renewBy: null,
      limit: 3, key: { prefix: 'VES-GO-AB12' }, device: 'Bar iPad', office,
    }),
  },
};
// Permissions, faked: a manager may, staff may not.
require.cache[require.resolve('../src/permissions')] = {
  exports: {
    attachAccess: () => (req, _res, next) => next(),
    requirePermission: () => (req, res, next) => (req.user.role === 'manager' ? next() : res.status(403).json({ error: 'no' })),
  },
};
const { goModeRoutes } = require('../src/go_modes');
// Whoever keeps a box standing on a device (go_live.js) hears of each change of its mode.
const heard = [];
require('../src/go_notices').onChange((office) => { heard.push(office); });

async function main() {
  const app = express();
  const auth = (req, res, next) => {
    try {
      req.user = jwt.verify(String(req.headers.authorization || '').slice(7), SECRET);
      next();
    } catch {
      res.status(401).end();
    }
  };
  app.use(goModeRoutes({ pool, secret: SECRET, auth }));
  const server = http.createServer(app).listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  const terminal = jwt.sign({ scope: 'terminal', office: OFFICE, commissionedBy: 'jo@venue.test' }, SECRET, { jwtid: 'seat-1' });
  const manager = jwt.sign({ id: 1, email: 'boss@venue.test', role: 'manager', officeId: 7 }, SECRET);
  const staff = jwt.sign({ id: 2, email: 'sam@venue.test', role: 'staff', officeId: 7 }, SECRET);
  const go = async (method, path, { auth: a = terminal, body } = {}) => {
    const r = await fetch(base + path, {
      method, headers: { Authorization: `Bearer ${a}`, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined,
    });
    return { status: r.status, body: await r.json().catch(() => ({})) };
  };
  try {
    // A device nobody has set asks.
    let m = await go('GET', '/api/go/mode');
    assert.strictEqual(m.status, 200);
    assert.deepStrictEqual([m.body.mode, m.body.fixed, m.body.device_id], ['ask', false, 'ipad-1']);

    // On ask, the device may make itself a kitchen screen or a display.
    const k = await go('POST', '/api/go/mode-token', { body: { mode: 'kitchen' } });
    assert.strictEqual(k.status, 200);
    const kc = jwt.verify(k.body.token, SECRET);
    assert.deepStrictEqual([kc.scope, kc.office, kc.via], ['kitchen', OFFICE, 'go']);
    const d = await go('POST', '/api/go/mode-token', { body: { mode: 'display' } });
    assert.strictEqual(jwt.verify(d.body.token, SECRET).scope, 'display');
    assert.strictEqual(displaySeats[0].kind, 'display', 'a display licence is counted');
    assert.strictEqual(displaySeats[0].deviceId, 'go-ipad-1');
    assert.strictEqual((await go('POST', '/api/go/mode-token', { body: { mode: 'till' } })).status, 400);

    // The back office lists it, and only a manager sets it.
    const list = await go('GET', '/api/go/device-modes', { auth: manager });
    assert.strictEqual(list.body.devices[0].device_id, 'ipad-1');
    assert.strictEqual(list.body.devices[0].mode, 'ask');
    assert.strictEqual((await go('PUT', '/api/go/device-modes/ipad-1', { auth: staff, body: { mode: 'kitchen' } })).status, 403);
    assert.strictEqual((await go('PUT', '/api/go/device-modes/ipad-1', { auth: manager, body: { mode: 'nope' } })).status, 400);
    assert.deepStrictEqual(heard, [], 'nothing changed yet');
    assert.strictEqual((await go('PUT', '/api/go/device-modes/ipad-1', { auth: manager, body: { mode: 'epos' } })).status, 200);
    assert.deepStrictEqual(heard.splice(0), [OFFICE], 'set in the back office');

    // Fixed as a till: it opens as one, and cannot make itself a screen.
    m = await go('GET', '/api/go/mode');
    assert.deepStrictEqual([m.body.mode, m.body.fixed], ['epos', true]);
    const refused = await go('POST', '/api/go/mode-token', { body: { mode: 'display' } });
    assert.strictEqual(refused.status, 403);
    assert.match(refused.body.error, /EPOS/);

    // Fixed as a kitchen: the kitchen token, and the device says what it shows.
    await go('PUT', '/api/go/device-modes/ipad-1', { auth: manager, body: { mode: 'kitchen' } });
    assert.strictEqual((await go('POST', '/api/go/mode-token', { body: { mode: 'kitchen' } })).status, 200);
    heard.length = 0;
    assert.strictEqual((await go('POST', '/api/go/mode/report', { body: { running: 'kitchen' } })).status, 200);
    assert.deepStrictEqual(heard.splice(0), [OFFICE], 'reported by the device');
    const after = await go('GET', '/api/go/device-modes', { auth: manager });
    assert.deepStrictEqual([after.body.devices[0].mode, after.body.devices[0].running], ['kitchen', 'kitchen']);
    // A till-plan venue's devices list every mode, none locked.
    assert.ok(after.body.modes.every((x) => !x.locked));
    assert.strictEqual((await go('GET', '/api/go/mode')).body.locked.length, 0);

    // Settings, Licences, This device (2026-12-17): the venue's Go licence,
    // the key's prefix only, this seat and how many are in use.
    const lic = await go('GET', '/api/go/licence');
    assert.strictEqual(lic.status, 200);
    assert.strictEqual(lic.body.venue, 'The Venue');
    assert.strictEqual(lic.body.status, 'active');
    assert.deepStrictEqual(lic.body.seats, { limit: 3, in_use: 2 });
    assert.strictEqual(lic.body.key_prefix, 'VES-GO-AB12');
    assert.strictEqual(lic.body.seat.signed_in_by, 'jo@venue.test');
    assert.ok(!JSON.stringify(lic.body).includes('token'), 'no secret goes to the device');
    assert.strictEqual((await go('GET', '/api/go/licence', { auth: manager })).status, 401, 'a device token only');

    // ---- A venue registered through Vesopa Go (plan 'tap', owner 2026-12-12):
    // Kitchen and Customer display are shown but locked, and refused here.
    const tapTerminal = jwt.sign({ scope: 'terminal', office: TAP_OFFICE, commissionedBy: 'rony@venue.test' }, SECRET, { jwtid: 'seat-2' });
    const tapManager = jwt.sign({ id: 3, email: 'rony@venue.test', role: 'manager', officeId: 8 }, SECRET);
    const tm = await go('GET', '/api/go/mode', { auth: tapTerminal });
    assert.strictEqual(tm.status, 200);
    assert.strictEqual(tm.body.plan, 'tap');
    assert.deepStrictEqual(tm.body.locked, ['kitchen', 'display']);
    assert.strictEqual(tm.body.lock_note, 'Needs a till plan');
    // The back office: listed with the lock, and refused with a clear message.
    const tapList = await go('GET', '/api/go/device-modes', { auth: tapManager });
    const byId = Object.fromEntries(tapList.body.modes.map((x) => [x.id, x]));
    assert.strictEqual(byId.kitchen.locked, true);
    assert.strictEqual(byId.display.note, 'Needs a till plan');
    assert.ok(!byId.epos.locked && !byId.terminal.locked);
    for (const mode of ['kitchen', 'display']) {
      const r = await go('PUT', '/api/go/device-modes/phone-2', { auth: tapManager, body: { mode } });
      assert.strictEqual(r.status, 403, mode);
      assert.match(r.body.error, /needs a till plan/);
      assert.strictEqual(r.body.locked, true);
    }
    assert.strictEqual((await go('PUT', '/api/go/device-modes/phone-2', { auth: tapManager, body: { mode: 'terminal' } })).status, 200);
    assert.strictEqual((await go('PUT', '/api/go/device-modes/phone-2', { auth: tapManager, body: { mode: 'epos' } })).status, 200);
    // The device: no kitchen or display credential, and no switching to one.
    const tok = await go('POST', '/api/go/mode-token', { auth: tapTerminal, body: { mode: 'kitchen' } });
    assert.strictEqual(tok.status, 403);
    assert.match(tok.body.error, /Vesopa Kitchen needs a till plan/);
    const sw = await go('POST', '/api/go/mode/change', { auth: tapTerminal, body: { device_id: 'phone-2', mode: 'display' } });
    assert.strictEqual(sw.status, 403);
    assert.match(sw.body.error, /customer display needs a till plan/);
    // Admin is refused the same way.
    const admin = jwt.sign({ id: 9, email: 'admin@vesopa.test', role: 'admin' }, SECRET);
    assert.strictEqual((await go('PUT', '/api/admin/offices/8/go-modes/phone-2', { auth: admin, body: { mode: 'kitchen' } })).status, 403);
    // A kitchen set before the lock reads as "ask": the device chooses again.
    modes.set(`${TAP_OFFICE}|phone-2`, { device_id: 'phone-2', mode: 'kitchen' });
    assert.deepStrictEqual(Object.values((({ mode, fixed }) => ({ mode, fixed }))((await go('GET', '/api/go/mode', { auth: tapTerminal })).body)), ['ask', false]);
    // Only 'tap' venues are affected: the till-plan venue still switches.
    assert.strictEqual((await go('PUT', '/api/go/device-modes/ipad-1', { auth: manager, body: { mode: 'display' } })).status, 200);
    // Changed on the device, or from a phone's remote.
    heard.length = 0;
    assert.strictEqual((await go('POST', '/api/go/mode/change', { body: { device_id: 'ipad-1', mode: 'epos' } })).status, 200);
    assert.deepStrictEqual(heard, [OFFICE], 'changed on the device');
    console.log('go-modes.test.js: all passed');
  } finally {
    server.close();
  }
}

main().catch((e) => { console.error(e); process.exit(1); });
