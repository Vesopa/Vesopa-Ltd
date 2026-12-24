/**
 * A manager's approval from Vesopa Go, checked on the server where Go sends
 * the PIN, and a device-mode change only for a device of the caller's venue
 * (bug hunt 2026-12-10, id 24; src/go_approval.js, src/go_modes.js).
 *
 * Today's Go sends only the manager's name. That still works, logged as
 * unverified, so no Go in a venue stops refunding or switching mode.
 */
const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');

const { checkApproval, ApprovalError } = require('../src/go_approval');

const SECRET = 'go-approval-secret';
const OFFICE = 'venue@venue.test';

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

/** Staff of the venue: id -> clerk row (as the join returns it). */
const CLERKS = {
  1: { id: 1, name: 'Mo (manager)', pin: '1111', grp: 3, is_manager: 1, can_refund: 1 },
  2: { id: 2, name: 'Sam (staff)', pin: '2222', grp: 1, is_manager: 0, can_refund: 0 },
  3: { id: 3, name: 'Ali (refunds)', pin: '3333', grp: 2, is_manager: 0, can_refund: 1 },
  4: { id: 4, name: 'Jo (no group)', pin: '4444', grp: null, is_manager: null, can_refund: null },
};
const clerkPool = {
  async query(sql, [id, office]) {
    assert.match(sql, /FROM bo_clarks c/);
    assert.match(sql, /c\.email = \?/);
    return [office === OFFICE && CLERKS[id] ? [CLERKS[id]] : []];
  },
};

async function approvals() {
  const warned = [];
  const log = { warn: (m) => warned.push(m) };
  const opts = { action: 'card refund', permission: 'can_refund', log };

  // Today's Go: a name, no PIN. Taken, and logged.
  const today = await checkApproval(clerkPool, OFFICE, { approved_by: 'Mo' }, opts);
  assert.deepStrictEqual([today.verified, today.name], [false, 'Mo']);
  assert.strictEqual(warned.length, 1);
  assert.match(warned[0], /unverified card refund at venue@venue\.test/);
  ok("today's Go (a name, no PIN) is taken as before, and logged as unverified");

  await assert.rejects(checkApproval(clerkPool, OFFICE, {}, opts), (e) => e instanceof ApprovalError && e.status === 400);
  ok('no approval at all is refused, as before');

  const mo = await checkApproval(clerkPool, OFFICE, { approved_by: 'typed name', approver_id: 1, approver_pin: '1111' }, opts);
  assert.deepStrictEqual([mo.verified, mo.name, mo.clerkId], [true, 'Mo (manager)', 1]);
  const ali = await checkApproval(clerkPool, OFFICE, { approver_id: 3, approver_pin: '3333' }, opts);
  assert.strictEqual(ali.verified, true);
  const jo = await checkApproval(clerkPool, OFFICE, { approver_id: 4, approver_pin: '4444' }, opts);
  assert.strictEqual(jo.verified, true);
  ok("a manager's PIN, a refund key, or no group (as on the till) approves; the name is the clerk's own");

  for (const body of [
    { approver_id: 1, approver_pin: '9999' }, // wrong PIN
    { approver_id: 2, approver_pin: '2222' }, // staff with no refund key
    { approver_id: 7, approver_pin: '1111' }, // nobody here
    { approver_pin: '1111' }, // no clerk named
  ]) {
    await assert.rejects(checkApproval(clerkPool, OFFICE, body, opts), (e) => e instanceof ApprovalError && e.status === 403, JSON.stringify(body));
  }
  await assert.rejects(checkApproval(clerkPool, 'other@venue.test', { approver_id: 1, approver_pin: '1111' }, opts), (e) => e.status === 403);
  ok("a wrong PIN, a clerk who may not refund, or another venue's clerk is refused");
}

async function modeChange() {
  const modes = new Map([[`${OFFICE}|screen-2`, { mode: 'display', device_id: 'screen-2' }]]);
  const seats = new Map([['seat-1', { device_id: 'phone-1', device_name: 'Bar phone', kind: 'go' }]]);
  const pool = {
    async query(sql, args = []) {
      const s = sql.replace(/\s+/g, ' ').trim();
      if (s.startsWith('CREATE TABLE IF NOT EXISTS bo_go_device_modes')) return [{}];
      if (s.startsWith('SELECT device_id, device_name, kind FROM bo_till_seats WHERE id = ?')) {
        const row = seats.get(args[0]);
        return [row ? [row] : []];
      }
      if (s.startsWith('SELECT device_id FROM bo_go_device_modes WHERE office = ? AND device_id = ?')) {
        return [modes.has(`${args[0]}|${args[1]}`) ? [{ device_id: args[1] }] : []];
      }
      if (s.startsWith('SELECT device_id FROM bo_till_seats WHERE office = ? AND device_id = ?')) {
        return [args[1] === 'till-9' && args[0] === OFFICE ? [{ device_id: 'till-9' }] : []];
      }
      if (s.startsWith('INSERT INTO bo_go_device_modes (office, device_id, mode, updated_by)')) {
        modes.set(`${args[0]}|${args[1]}`, { device_id: args[1], mode: args[2], updated_by: args[3] });
        return [{ affectedRows: 1 }];
      }
      if (s.includes('FROM bo_clarks c')) return [args[0] === 1 ? [CLERKS[1]] : []];
      return [[]];
    },
  };
  // Licences and permissions are not what this is about.
  require.cache[require.resolve('../src/licences')] = { exports: { signInDevice: async () => 'seat-x' } };
  require.cache[require.resolve('../src/permissions')] = {
    exports: { attachAccess: () => (_q, _s, n) => n(), requirePermission: () => (_q, _s, n) => n() },
  };
  // requireTerminal's seat check: every seat is live.
  require.cache[require.resolve('../src/till_seats')] = {
    exports: { seatFor: async (claims) => ({ seatId: claims.jti, released: false }) },
  };
  delete require.cache[require.resolve('../src/auth')];
  delete require.cache[require.resolve('../src/go_modes')];
  const { goModeRoutes } = require('../src/go_modes');

  const app = express();
  app.use(goModeRoutes({ pool, secret: SECRET, auth: (_q, _s, n) => n() }));
  const server = http.createServer(app).listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  const phone = jwt.sign({ scope: 'terminal', office: OFFICE }, SECRET, { jwtid: 'seat-1' });
  const change = async (body, token = phone) => {
    const res = await fetch(`${base}/api/go/mode/change`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json().catch(() => null) };
  };
  const quiet = console.warn;
  console.warn = () => {};
  try {
    assert.strictEqual((await change({ device_id: 'phone-1', mode: 'kitchen' })).status, 200);
    assert.strictEqual(modes.get(`${OFFICE}|phone-1`).mode, 'kitchen');
    ok('mode change: this phone, as today (no PIN sent)');

    assert.strictEqual((await change({ device_id: 'screen-2', mode: 'kitchen' })).status, 200);
    assert.strictEqual((await change({ device_id: 'till-9', mode: 'display' })).status, 200);
    ok("mode change: a screen this venue already has (Go's remote page)");

    const stranger = await change({ device_id: 'someone-elses', mode: 'display' });
    assert.strictEqual(stranger.status, 403);
    assert.ok(!modes.has(`${OFFICE}|someone-elses`));
    ok('mode change: a device id this venue has never had is refused');

    const proved = await change({ device_id: 'phone-1', mode: 'epos', approver_id: 1, approver_pin: '1111' });
    assert.strictEqual(proved.status, 200);
    assert.match(modes.get(`${OFFICE}|phone-1`).updated_by, /Mo \(manager\)/);
    assert.strictEqual((await change({ device_id: 'phone-1', mode: 'display', approver_id: 1, approver_pin: '0000' })).status, 403);
    ok("mode change: a manager's PIN, when sent, is checked and named");
  } finally {
    console.warn = quiet;
    server.close();
  }
}

(async () => {
  console.log('Vesopa Go: approvals and mode changes checked on the server\n');
  await approvals();
  await modeChange();
  console.log(`\ngo-approval: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
