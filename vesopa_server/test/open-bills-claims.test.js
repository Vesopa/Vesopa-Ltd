/**
 * Open bills between tills, 1.16.66 (bug hunt 2026-12-10, ids 18, 52, 53, 75).
 *
 *   - The feed reads the head rev FIRST and bounds every read by it, so a
 *     change committed while it runs is never skipped by the cursor (id 18).
 *   - Who holds a bill is ordered by this server's counter (claim_rev), not by
 *     the clocks of different machines: a till taken over by a claim cannot
 *     push the bill back onto itself; a till that took it over the local link
 *     can (ids 52, 53). A till too old to send base_claim_rev is judged by the
 *     changed_at stamps exactly as before.
 *   - Tombstones pruned after a day leave a watermark; a till asking from
 *     before it gets every open bill and reset: true (id 75).
 *
 * No MySQL: a small in-memory pool answers the statements terminals.js makes.
 *
 *   node test/open-bills-claims.test.js
 */
const assert = require('assert');
const express = require('express');
const jwt = require('jsonwebtoken');
const { terminalRoutes } = require('../src/terminals');

const SECRET = 'test-secret';
const OFFICE = 'venue@example.com';

function memoryPool() {
  const state = {
    rev: 0,
    pruned: 0,
    bills: new Map(),
    tombstones: new Map(), // id -> { rev, reason, old }
    calls: [],
    // Runs between the head read and the bills read, to prove the bound.
    afterHead: null,
  };

  async function run(sql, params = []) {
    const q = sql.replace(/\s+/g, ' ').trim();
    state.calls.push(q);
    if (/^ALTER TABLE/.test(q)) {
      const e = new Error('dup'); e.code = 'ER_DUP_FIELDNAME'; throw e;
    }
    if (/^CREATE TABLE/.test(q)) return [[]];
    if (/^SELECT MAX\(rev\) AS rev FROM epos_open_bill_tombstones/.test(q)) {
      const old = [...state.tombstones.values()].filter((t) => t.old).map((t) => t.rev);
      return [[{ rev: old.length ? Math.max(...old) : null }]];
    }
    if (/^UPDATE epos_open_bill_revs SET pruned_rev/.test(q)) {
      state.pruned = Math.max(state.pruned, params[0]);
      return [{ affectedRows: 1 }];
    }
    if (/^DELETE FROM epos_open_bill_tombstones WHERE office = \? AND rev <= \?/.test(q)) {
      for (const [id, t] of state.tombstones) if (t.old && t.rev <= params[1]) state.tombstones.delete(id);
      return [{ affectedRows: 1 }];
    }
    if (/^DELETE FROM epos_open_bill_tombstones WHERE id = \?/.test(q)) {
      state.tombstones.delete(params[0]);
      return [{ affectedRows: 1 }];
    }
    if (/^SELECT rev, pruned_rev FROM epos_open_bill_revs/.test(q)) {
      const row = { rev: state.rev, pruned_rev: state.pruned };
      if (state.afterHead) { const f = state.afterHead; state.afterHead = null; await f(); }
      return [[row]];
    }
    if (/^INSERT INTO epos_open_bill_revs/.test(q)) { state.rev += 1; return [{}]; }
    if (/^SELECT rev FROM epos_open_bill_revs/.test(q)) return [[{ rev: state.rev }]];
    if (/FROM epos_open_bills WHERE office = \? AND rev > \? AND rev <= \?/.test(q)) {
      const [, from, head] = params;
      return [[...state.bills.values()].filter((b) => b.rev > from && b.rev <= head)
        .sort((a, b) => a.rev - b.rev).map((b) => ({ ...b }))];
    }
    if (/FROM epos_open_bill_tombstones WHERE office = \? AND rev > \? AND rev <= \?/.test(q)) {
      const [, from, head] = params;
      return [[...state.tombstones.entries()].filter(([, t]) => t.rev > from && t.rev <= head)
        .map(([id, t]) => ({ id, rev: t.rev, reason: t.reason }))];
    }
    if (/^SELECT terminal, total_minor.* FOR UPDATE/.test(q)) {
      const b = state.bills.get(params[0]);
      return [[b ? { ...b } : undefined].filter(Boolean)];
    }
    if (/^INSERT INTO epos_open_bills/.test(q)) {
      const [id, , terminal, table, room, covers, staff, clerk, status, payload, total, lines, rev] = params;
      const old = state.bills.get(id) || {};
      state.bills.set(id, {
        ...old, id, terminal, table_number: table, room_id: room, covers, staff_id: staff,
        clerk_name: clerk, status, payload, total_minor: total, line_count: lines, rev,
      });
      return [{ affectedRows: 1 }];
    }
    if (/^UPDATE epos_open_bills SET client_changed_at = \?/.test(q)) {
      state.bills.get(params[1]).client_changed_at = params[0];
      return [{ affectedRows: 1 }];
    }
    if (/^UPDATE epos_open_bills SET claim_rev = \?/.test(q)) {
      state.bills.get(params[1]).claim_rev = params[0];
      return [{ affectedRows: 1 }];
    }
    if (/^UPDATE epos_open_bills SET terminal = \?, claimed_at = NOW\(\)/.test(q)) {
      const [terminal, rev, now, claimRev, id] = params;
      const b = state.bills.get(id);
      if (!b) return [{ affectedRows: 0 }];
      b.terminal = terminal; b.rev = rev; b.claim_rev = claimRev;
      b.client_changed_at = Math.max(b.client_changed_at || 0, now);
      return [{ affectedRows: 1 }];
    }
    if (/^SELECT id, terminal, table_number.* FROM epos_open_bills WHERE id = \?/.test(q)) {
      const b = state.bills.get(params[0]);
      return [[b ? { ...b } : undefined].filter(Boolean)];
    }
    if (/^DELETE FROM epos_open_bills WHERE id = \?/.test(q)) {
      state.bills.delete(params[0]);
      return [{ affectedRows: 1 }];
    }
    if (/^INSERT INTO epos_open_bill_tombstones/.test(q)) {
      state.tombstones.set(params[0], { rev: params[2], reason: params[3], old: false });
      return [{ affectedRows: 1 }];
    }
    if (/^INSERT INTO epos_lan_conflicts/.test(q)) { state.conflicts = (state.conflicts || 0) + 1; return [{}]; }
    // Training checks and anything else: nothing found.
    return [[]];
  }

  const conn = {
    query: run, execute: run,
    beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release() {},
  };
  return { state, query: run, execute: run, getConnection: async () => conn };
}

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

async function withServer(fn) {
  const pool = memoryPool();
  const app = express();
  app.use(express.json());
  app.use(terminalRoutes({ pool, broadcast: () => {}, secret: SECRET }));
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  const token = jwt.sign({ scope: 'terminal', office: OFFICE }, SECRET);
  const call = async (method, path, body) => {
    const res = await fetch(base + path, {
      method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  };
  try {
    await fn({ pool, call });
  } finally {
    server.close();
  }
}

const push = (call, id, terminal, extra = {}) => call('POST', '/till/open-bills', {
  id, terminal, status: 'parked', table_number: 7, total_minor: 1000, line_count: 1,
  payload: { lines: [] }, ...extra,
});

test('the feed reads the head first and never moves the cursor past a bill it did not send', async () => {
  await withServer(async ({ pool, call }) => {
    await push(call, 'b1', 'Bar');
    // Another till commits while the feed is between its reads.
    pool.state.afterHead = async () => { await push(call, 'b2', 'Lounge'); };
    const first = await call('GET', '/till/open-bills?since=0');
    assert.strictEqual(first.body.rev, 1, 'the cursor is the head read before the bills');
    assert.deepStrictEqual(first.body.bills.map((b) => b.id), ['b1']);
    const second = await call('GET', `/till/open-bills?since=${first.body.rev}`);
    assert.deepStrictEqual(second.body.bills.map((b) => b.id), ['b2'], 'the change is in the next answer');
    const headAt = pool.state.calls.findIndex((c) => /^SELECT rev, pruned_rev/.test(c));
    const billsAt = pool.state.calls.findIndex((c) => /FROM epos_open_bills WHERE office = \? AND rev > \?/.test(c));
    assert.ok(headAt >= 0 && headAt < billsAt, 'head before bills');
  });
});

test('a new bill and a claim each set claim_rev; the feed and the claim carry it', async () => {
  await withServer(async ({ call }) => {
    const p = await push(call, 'b1', 'Bar');
    assert.strictEqual(p.body.claim_rev, p.body.rev);
    const again = await push(call, 'b1', 'Bar', { base_claim_rev: p.body.claim_rev });
    assert.strictEqual(again.body.claim_rev, p.body.claim_rev, 'the same holder keeps its claim');
    const claim = await call('POST', '/till/open-bills/b1/claim', { terminal: 'Go 3' });
    assert.strictEqual(claim.body.terminal, 'Go 3');
    assert.strictEqual(claim.body.claim_rev, claim.body.rev);
    const feed = await call('GET', '/till/open-bills?since=0');
    assert.strictEqual(feed.body.bills[0].claim_rev, claim.body.rev);
  });
});

test('a till taken over by a claim cannot push the bill back, whatever its clock says', async () => {
  await withServer(async ({ pool, call }) => {
    const p = await push(call, 'b1', 'Bar', { changed_at: 1000 });
    await call('POST', '/till/open-bills/b1/claim', { terminal: 'Lounge' });
    // Bar's clock runs far ahead: by the stamps alone its copy would win.
    const back = await push(call, 'b1', 'Bar', { changed_at: Date.now() + 3600e3, base_claim_rev: p.body.claim_rev });
    assert.strictEqual(back.body.stale, true);
    assert.strictEqual(pool.state.bills.get('b1').terminal, 'Lounge');
    assert.strictEqual(pool.state.conflicts, 1, 'written down for the back office');
  });
});

test('a till that took the bill over the local link pushes it as a hand-over', async () => {
  await withServer(async ({ pool, call }) => {
    const p = await push(call, 'b1', 'Bar', { changed_at: Date.now() + 3600e3 });
    // Lounge took it from Bar over the LAN, carrying Bar's claim rev; its own
    // clock is behind Bar's, which used to make the push "stale".
    const handed = await push(call, 'b1', 'Lounge', { changed_at: 1000, base_claim_rev: p.body.claim_rev });
    assert.notStrictEqual(handed.body.stale, true);
    assert.strictEqual(pool.state.bills.get('b1').terminal, 'Lounge');
    assert.ok(handed.body.claim_rev > p.body.claim_rev, 'a new claim for the new holder');
    // Bar, still on its old claim, is now the stale one.
    const back = await push(call, 'b1', 'Bar', { changed_at: Date.now() + 7200e3, base_claim_rev: p.body.claim_rev });
    assert.strictEqual(back.body.stale, true);
  });
});

test('an old till without base_claim_rev is judged by the stamps, as before', async () => {
  await withServer(async ({ pool, call }) => {
    await push(call, 'b1', 'Bar', { changed_at: 5000 });
    const older = await push(call, 'b1', 'Lounge', { changed_at: 4000 });
    assert.strictEqual(older.body.stale, true);
    const newer = await push(call, 'b1', 'Lounge', { changed_at: 6000 });
    assert.notStrictEqual(newer.body.stale, true);
    assert.strictEqual(pool.state.bills.get('b1').terminal, 'Lounge');
    const noStamp = await push(call, 'b1', 'Bar');
    assert.notStrictEqual(noStamp.body.stale, true, 'no stamp and no claim: last write wins, as before');
  });
});

test('a till asking from before pruned retirements gets every open bill and reset', async () => {
  await withServer(async ({ pool, call }) => {
    await push(call, 'b1', 'Bar');
    await push(call, 'b2', 'Bar');
    await call('DELETE', '/till/open-bills/b2?reason=settled');
    const cursor = 1;
    // A day passes: the tombstone is old and goes on the next read.
    for (const t of pool.state.tombstones.values()) t.old = true;
    const feed = await call('GET', `/till/open-bills?since=${cursor}`);
    assert.strictEqual(feed.body.reset, true);
    assert.deepStrictEqual(feed.body.bills.map((b) => b.id), ['b1'], 'the whole list, from the start');
    assert.deepStrictEqual(feed.body.removed, []);
    assert.strictEqual(pool.state.tombstones.size, 0, 'pruned');
    const current = await call('GET', `/till/open-bills?since=${feed.body.rev}`);
    assert.ok(!current.body.reset, 'a cursor past the watermark reads as usual');
    const fresh = await call('GET', '/till/open-bills?since=0');
    assert.ok(!fresh.body.reset, 'a full read is not a reset');
  });
});

(async () => {
  let passed = 0;
  for (const [name, fn] of tests) {
    try {
      await fn();
      passed += 1;
      console.log(`  ok  ${name}`);
    } catch (e) {
      console.error(`  FAIL ${name}`);
      console.error(e);
      process.exitCode = 1;
    }
  }
  console.log(`${passed}/${tests.length} passed`);
})();
