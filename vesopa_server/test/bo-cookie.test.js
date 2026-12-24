/**
 * The back office's session in an HttpOnly cookie (src/bo_cookie.js, owner
 * 2026-12-11: "Local browser shouldn't keep any sensitive information").
 * A small app with the real middleware and routes; no database.
 */
const assert = require('assert');
const express = require('express');
const jwt = require('jsonwebtoken');
const c = require('../src/bo_cookie');
const { requireAuth } = require('../src/auth');

const S = 'test-secret';
const app = express();
// As till-guard.test.js: a rate limit on the test app, as every real route has one.
app.use(require('express-rate-limit').rateLimit({ windowMs: 60 * 1000, limit: 10000 }));
app.use(c.cookieSession({ secret: S }));
app.use(express.json());
app.post('/api/login', (req, res) => res.json({ token: jwt.sign({ sub: 1, email: 'm@x' }, S, { expiresIn: req.body.remember ? '30d' : '12h' }), user: { id: 1 } }));
app.post('/api/till-login', (_req, res) => res.json({ token: jwt.sign({ scope: 'terminal', office: 'v' }, S) }));
app.get('/api/me', requireAuth(S), (req, res) => res.json({ email: req.user.email }));
app.post('/api/save', requireAuth(S), (_req, res) => res.json({ ok: true }));
app.use('/api', c.cookieRoutes({ secret: S, express }));

let passed = 0;
const check = async (name, fn) => { await fn(); passed++; console.log(`  ok  ${name}`); };

const srv = app.listen(0, async () => {
  const u = `http://127.0.0.1:${srv.address().port}`;
  const go = async (p, o = {}) => {
    const r = await fetch(u + p, { ...o, headers: { 'Content-Type': 'application/json', ...(o.headers || {}) } });
    return { s: r.status, b: await r.text(), sc: r.headers.get('set-cookie') || '' };
  };
  const same = { 'Sec-Fetch-Site': 'same-origin' };
  console.log('Back office session cookie\n');
  try {
    let ck = '';
    await check('a back-office sign-in puts the session in an HttpOnly, Secure, Strict cookie; the page gets "cookie"', async () => {
      const r = await go('/api/login', { method: 'POST', headers: { 'X-Vesopa-Request': '1' }, body: JSON.stringify({ remember: false }) });
      assert.strictEqual(JSON.parse(r.b).token, 'cookie');
      assert.ok(/HttpOnly/.test(r.sc) && /Secure/.test(r.sc) && /SameSite=Strict/.test(r.sc) && !/Domain=/i.test(r.sc), r.sc);
      assert.ok(!/Max-Age/.test(r.sc), 'without "keep me signed in" it ends with the browser');
      ck = r.sc.split(';')[0];
    });
    await check('"keep me signed in" keeps the cookie as long as the token', async () => {
      const r = await go('/api/login', { method: 'POST', headers: { 'X-Vesopa-Request': '1' }, body: JSON.stringify({ remember: true }) });
      assert.ok(/Max-Age=2\d{6}/.test(r.sc), r.sc);
    });
    await check('"Bearer cookie" from this site reads and writes', async () => {
      assert.strictEqual((await go('/api/me', { headers: { Authorization: 'Bearer cookie', Cookie: ck, ...same } })).s, 200);
      assert.strictEqual((await go('/api/save', { method: 'POST', headers: { Authorization: 'Bearer cookie', Cookie: ck, ...same }, body: '{}' })).s, 200);
    });
    await check('from another site, or another origin, the cookie is not used', async () => {
      assert.strictEqual((await go('/api/save', { method: 'POST', headers: { Authorization: 'Bearer cookie', Cookie: ck, 'Sec-Fetch-Site': 'cross-site' }, body: '{}' })).s, 401);
      assert.strictEqual((await go('/api/save', { method: 'POST', headers: { Authorization: 'Bearer cookie', Cookie: ck, Origin: 'https://evil.example' }, body: '{}' })).s, 401);
      assert.strictEqual((await go('/api/me', { headers: { Cookie: ck } })).s, 401, 'the cookie alone is not a sign-in');
    });
    await check('tills and apps keep their own tokens, and get no cookie', async () => {
      const r = await go('/api/till-login', { method: 'POST', body: '{}' });
      assert.ok(JSON.parse(r.b).token.split('.').length === 3 && !r.sc);
      const real = jwt.sign({ sub: 2, email: 'old@x' }, S, { expiresIn: '12h' });
      assert.strictEqual((await go('/api/me', { headers: { Authorization: `Bearer ${real}` } })).s, 200);
    });
    await check('a session from before is moved into the cookie once; sign-out clears it', async () => {
      const real = jwt.sign({ sub: 2, email: 'old@x' }, S, { expiresIn: '12h' });
      const a = await go('/api/session/adopt', { method: 'POST', headers: { Authorization: `Bearer ${real}`, ...same }, body: '{}' });
      assert.strictEqual(JSON.parse(a.b).token, 'cookie');
      assert.ok(a.sc.startsWith('vesopa_bo='));
      assert.strictEqual((await go('/api/session/adopt', { method: 'POST', headers: { Authorization: `Bearer ${real}`, 'Sec-Fetch-Site': 'cross-site' }, body: '{}' })).s, 401);
      assert.ok(/Max-Age=0/.test((await go('/api/session/end', { method: 'POST' })).sc));
    });
    console.log(`\n${passed} checks passed`);
  } catch (e) {
    console.error(e);
    process.exitCode = 1;
  } finally {
    srv.close();
  }
});
