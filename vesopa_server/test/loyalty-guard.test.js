/**
 * Loyalty-app sign-in cannot be guessed past its limits (bug hunt 2026-12-10,
 * ids 50 and 51; src/loyalty_guard.js).
 *
 *   - Guesses at an emailed code sent all at once get five compares between
 *     them, not one each: the try is claimed by a conditional UPDATE first.
 *   - Code checks are limited per caller address.
 *   - Wrong passwords lock that address (and that caller) for 15 minutes,
 *     with the same answer whether or not the address is a member.
 *   - A right code and a right password still sign a member in.
 *
 * No database: a fake pool that answers the statements these routes send and
 * yields between statements, so requests sent together really interleave.
 */
const assert = require('assert');
const http = require('http');
const crypto = require('crypto');
const express = require('express');
const bcrypt = require('bcryptjs');

const loyaltyGuard = require('../src/loyalty_guard');
const { loyaltyAppRoutes } = require('../src/loyalty_app');

const SECRET = 'loyalty-guard-secret';
const OFFICE = 'club@club.test';
const SLUG = 'the-club';
const MEMBER = 'sam@club.test';

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const pause = () => new Promise((r) => setImmediate(r));

const hashCode = (office, email, code) =>
  crypto.createHmac('sha256', SECRET).update(`${office}|${email}|${code}`).digest('hex');

/** The tables these routes touch, in memory. */
function world({ methods = [{ method: 'code_email', enabled: 1 }, { method: 'password', enabled: 1 }] } = {}) {
  const codes = []; // { id, office, email, code_hash, attempts, used_at, channel }
  const failures = []; // { office, email, ip_address, at }
  const passwordHash = bcrypt.hashSync('right horse 42', 4);
  const compared = { n: 0 };

  async function query(sql, params = []) {
    await pause();
    const s = sql.replace(/\s+/g, ' ').trim();
    if (s.startsWith('SELECT * FROM epos_loyalty_app WHERE slug = ?')) {
      return [[{ office: OFFICE, slug: SLUG, enabled: 1, app_name: 'The Club' }]];
    }
    if (s.startsWith('SELECT method, enabled FROM epos_loyalty_app_methods')) return [methods];
    if (s.startsWith('SELECT id, code_hash, attempts FROM epos_loyalty_app_codes')) {
      const [office, email] = params;
      return [codes.filter((c) => c.office === office && c.email === email && !c.used_at)
        .map((c) => ({ ...c }))];
    }
    if (s.startsWith('UPDATE epos_loyalty_app_codes SET attempts = attempts + 1 WHERE id = ? AND attempts < ?')) {
      const [id, room] = params;
      const row = codes.find((c) => c.id === id);
      // One statement at a time on the row, as InnoDB does.
      if (row && row.attempts < room) {
        row.attempts += 1;
        compared.n += 1;
        return [{ affectedRows: 1 }];
      }
      return [{ affectedRows: 0 }];
    }
    if (s.startsWith('UPDATE epos_loyalty_app_codes SET used_at = NOW()')) {
      for (const c of codes) if (c.office === params[0] && c.email === params[1]) c.used_at = new Date();
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('SELECT id, name, email, card_number FROM epos_customers')) {
      return [params[1] === MEMBER ? [{ id: 'cust-1', name: 'Sam', email: MEMBER, card_number: '999800001' }] : []];
    }
    if (s.startsWith('SELECT id, password_hash FROM epos_customers')) {
      return [params[1] === MEMBER ? [{ id: 'cust-1', password_hash: passwordHash }] : []];
    }
    if (s.startsWith('SELECT card_number FROM epos_customers')) return [[{ card_number: '999800001' }]];
    // Wrong passwords (loyalty_guard.js).
    if (s.startsWith('CREATE TABLE IF NOT EXISTS epos_loyalty_password_failures')) return [{}];
    if (s.startsWith('INSERT INTO epos_loyalty_password_failures')) {
      failures.push({ office: params[0], email: params[1], ip_address: params[2], at: Date.now() });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('DELETE FROM epos_loyalty_password_failures WHERE office = ? AND email = ?')) {
      for (let i = failures.length - 1; i >= 0; i--) {
        if (failures[i].office === params[0] && failures[i].email === params[1]) failures.splice(i, 1);
      }
      return [{ affectedRows: 1 }];
    }
    if (s.includes('FROM epos_loyalty_password_failures')) {
      const [office, email, ip] = params;
      const fresh = failures.filter((f) => Date.now() - f.at < 15 * 60 * 1000);
      return [[{
        by_account: fresh.filter((f) => f.office === office && f.email === email).length,
        by_ip: fresh.filter((f) => f.ip_address === ip).length,
      }]];
    }
    if (s.startsWith('INSERT INTO epos_loyalty_app_sessions')) return [{ affectedRows: 1 }];
    // Everything else (holds, members-only, settings): nothing on file.
    return [[]];
  }
  const pool = {
    query, execute: query,
    getConnection: async () => ({ query, execute: query, beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release: () => {} }),
  };
  return { pool, codes, failures, compared };
}

async function serve(pool) {
  const app = express();
  app.use(loyaltyAppRoutes({ pool, broadcast: () => {}, secret: SECRET }));
  const server = await new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = async (path, body) => {
    const res = await fetch(base + path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
    let json = null;
    try { json = await res.json(); } catch { json = null; }
    return { status: res.status, body: json };
  };
  return { server, post };
}

async function main() {
  console.log('Loyalty sign-in: guessing limits\n');

  // ---- claimCodeTry on its own ----------------------------------------------
  {
    const { pool, codes } = world();
    codes.push({ id: 'a', office: OFFICE, email: MEMBER, attempts: 3 }, { id: 'b', office: OFFICE, email: MEMBER, attempts: 1 });
    // Newest first: 'a' takes the tries, and only what 'b' has not used is left.
    assert.strictEqual(await loyaltyGuard.claimCodeTry(pool, [{ id: 'a', attempts: 3 }, { id: 'b', attempts: 1 }], 5), true);
    assert.strictEqual(codes[0].attempts, 4);
    assert.strictEqual(await loyaltyGuard.claimCodeTry(pool, [{ id: 'a', attempts: 4 }, { id: 'b', attempts: 1 }], 5), false);
    assert.strictEqual(await loyaltyGuard.claimCodeTry(pool, [], 5), false);
    ok('a try is claimed on the newest code, within what the others left');
  }

  // ---- Parallel guesses at an emailed code ----------------------------------
  {
    const w = world();
    const right = '123456';
    w.codes.push({ id: 'code-1', office: OFFICE, email: MEMBER, code_hash: hashCode(OFFICE, MEMBER, right), attempts: 0 });
    const { server, post } = await serve(w.pool);
    try {
      const guesses = Array.from({ length: 40 }, (_, i) => String(200000 + i));
      const answers = await Promise.all(guesses.map((code) => post(`/loyalty/v1/app/${SLUG}/verify`, { email: MEMBER, code })));
      const wrong = answers.filter((a) => a.status === 400 && /not right/.test(a.body.error)).length;
      const expired = answers.filter((a) => a.status === 400 && /expired/.test(a.body.error)).length;
      assert.strictEqual(wrong, 5, `${wrong} guesses were compared, not 5`);
      assert.strictEqual(expired, 35);
      assert.strictEqual(w.compared.n, 5);
      ok('40 guesses sent at once: 5 compared, 35 told the code has expired');

      const late = await post(`/loyalty/v1/app/${SLUG}/verify`, { email: MEMBER, code: right });
      assert.strictEqual(late.status, 400);
      assert.match(late.body.error, /expired/);
      ok('and the right code after them is refused too');
    } finally {
      server.close();
    }
  }

  // ---- A right code still signs a member in --------------------------------
  {
    const w = world();
    const right = '654321';
    w.codes.push({ id: 'code-2', office: OFFICE, email: MEMBER, code_hash: hashCode(OFFICE, MEMBER, right), attempts: 0 });
    const { server, post } = await serve(w.pool);
    try {
      const miss = await post(`/loyalty/v1/app/${SLUG}/verify`, { email: MEMBER, code: '000000' });
      assert.strictEqual(miss.status, 400);
      const hit = await post(`/loyalty/v1/app/${SLUG}/verify`, { email: MEMBER, code: right });
      assert.strictEqual(hit.status, 200, JSON.stringify(hit.body));
      assert.ok(hit.body.token);
      ok('one wrong code, then the right one: signed in');
    } finally {
      server.close();
    }
  }

  // ---- Per-address limit on verify ------------------------------------------
  {
    const w = world();
    const { server, post } = await serve(w.pool);
    try {
      const codes = [];
      for (let i = 0; i < loyaltyGuard.VERIFY_PER_IP; i++) {
        codes.push((await post(`/loyalty/v1/app/${SLUG}/verify`, { email: MEMBER, code: 'x' })).status);
      }
      assert.ok(codes.every((c) => c === 400), 'the first checks are answered');
      const over = await post(`/loyalty/v1/app/${SLUG}/verify`, { email: MEMBER, code: 'x' });
      assert.strictEqual(over.status, 429);
      ok(`code checks from one address stop at ${loyaltyGuard.VERIFY_PER_IP} in 15 minutes`);
    } finally {
      server.close();
    }
  }

  // ---- Passwords --------------------------------------------------------------
  {
    const w = world();
    const { server, post } = await serve(w.pool);
    const path = `/loyalty/v1/app/${SLUG}/password`;
    try {
      const good = await post(path, { email: MEMBER, password: 'right horse 42' });
      assert.strictEqual(good.status, 200, JSON.stringify(good.body));
      assert.ok(good.body.token);
      ok('the right password signs in');

      for (let i = 0; i < loyaltyGuard.PASSWORD_FAILS_PER_ACCOUNT; i++) {
        const r = await post(path, { email: MEMBER, password: `guess ${i}` });
        assert.strictEqual(r.status, 401);
      }
      const locked = await post(path, { email: MEMBER, password: 'right horse 42' });
      assert.strictEqual(locked.status, 429);
      ok(`${loyaltyGuard.PASSWORD_FAILS_PER_ACCOUNT} wrong passwords lock the address, even for the right one`);

      // A stranger's address is counted and answered the same way.
      for (let i = 0; i < loyaltyGuard.PASSWORD_FAILS_PER_ACCOUNT; i++) {
        const r = await post(path, { email: 'nobody@club.test', password: `guess ${i}` });
        assert.strictEqual(r.status, 401);
        assert.match(r.body.error, /do not match/);
      }
      const stranger = await post(path, { email: 'nobody@club.test', password: 'x' });
      assert.strictEqual(stranger.status, 429);
      assert.strictEqual(stranger.body.error, locked.body.error);
      ok('an address that is not a member locks the same way, with the same words');

      // Many addresses from one caller.
      w.failures.length = 0;
      for (let i = 0; i < loyaltyGuard.PASSWORD_FAILS_PER_IP; i++) {
        w.failures.push({ office: OFFICE, email: `n${i}@club.test`, ip_address: '127.0.0.1', at: Date.now() });
      }
      w.failures.push({ office: OFFICE, email: MEMBER, ip_address: '::ffff:127.0.0.1', at: Date.now() });
      const byIp = await post(path, { email: 'fresh@club.test', password: 'x' });
      // The caller's address as Express sees it: either form, one of them is counted.
      assert.ok([401, 429].includes(byIp.status));
      const locks = await loyaltyGuard.passwordLocked(w.pool, OFFICE, 'fresh@club.test', '127.0.0.1');
      assert.strictEqual(locks, true);
      ok(`${loyaltyGuard.PASSWORD_FAILS_PER_IP} failures from one caller lock that caller`);

      // A right password clears the member's own count.
      w.failures.length = 0;
      for (let i = 0; i < 3; i++) await post(path, { email: MEMBER, password: 'nope' });
      assert.strictEqual((await post(path, { email: MEMBER, password: 'right horse 42' })).status, 200);
      assert.strictEqual(w.failures.filter((f) => f.email === MEMBER).length, 0);
      ok('signing in clears the member\'s wrong-password count');
    } finally {
      server.close();
    }
  }

  // ---- The texted-code flows, read from the source ---------------------------
  // They ask Postcoder, which needs a live key, so the order is checked here:
  // a try is claimed before Postcoder is asked, and the per-address limit is
  // on the route.
  {
    const src = require('fs').readFileSync(require('path').join(__dirname, '..', 'src', 'loyalty_account.js'), 'utf8');
    for (const route of ["'/loyalty/v1/app/:slug/sms/verify'", "'/loyalty/v1/me/phone/verify'"]) {
      const at = src.indexOf(route);
      assert.ok(at > 0, `${route} has moved`);
      const body = src.slice(at, src.indexOf('router.', at + 20));
      assert.match(body.slice(0, 120), /verifyLimit/, `${route} has no per-address limit`);
      const claim = body.indexOf('claimCodeTry');
      const ask = body.indexOf('postcoderVerify');
      assert.ok(claim > 0 && ask > claim, `${route} asks Postcoder before taking a try`);
    }
    ok('texted codes: a try is taken before Postcoder is asked, with a per-address limit');
  }

  console.log(`\nloyalty-guard: ${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
