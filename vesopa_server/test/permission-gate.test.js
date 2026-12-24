/**
 * The back office's permission keys, checked on the server (2026-12-09).
 *
 * Each standard role against the routes its pages use: what it may read and
 * change, and what it is now refused. Device tokens, the platform admin, the
 * service key and logins with no role go through untouched. A fake pool stands
 * in for MySQL: it only answers "this login's role".
 */
const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');

const { permissionGate, ruleFor, RULES } = require('../src/permission_gate');
const { STANDARD_ROLES, BACKOFFICE_PERMISSIONS } = require('../src/permissions');

const SECRET = 'test-secret';
const ROLES = Object.fromEntries(STANDARD_ROLES.map((r) => [r.display_name, r.permissions]));
// user id -> role permissions (null: no role)
const USERS = { 1: ROLES.Owner, 2: ROLES.Manager, 3: ROLES.Accountant, 4: ROLES.Staff, 5: null };

const pool = {
  async query(sql, args) {
    assert.match(sql, /bo_user_roles/);
    const perms = USERS[args[0]];
    return [perms ? [{ permissions: JSON.stringify(perms) }] : []];
  },
};

let passed = 0;
function ok(name) { passed++; console.log(`  ok  ${name}`); }

async function main() {
  console.log('Back office: permission keys checked on the server\n');

  // Every key in the table exists (a typo would refuse everybody).
  const keys = new Set(BACKOFFICE_PERMISSIONS.flatMap((g) => g.keys.map((k) => k.key)));
  for (const r of RULES) {
    for (const k of [...(r.read || []), ...(r.write || [])]) {
      if (k.endsWith('.*')) assert.ok([...keys].some((x) => x.startsWith(k.slice(0, -1))), k);
      else assert.ok(keys.has(k), `unknown key ${k} in ${r.path}`);
    }
  }
  ok('every key in the rules is a real permission');

  assert.deepStrictEqual(ruleFor('POST', '/reports/run').reads, true);
  assert.deepStrictEqual(ruleFor('POST', '/reports/schedules').reads, false);
  assert.deepStrictEqual(ruleFor('POST', '/screens/12/suggest').reads, true);
  assert.strictEqual(ruleFor('GET', '/products').keys, undefined); // open to the venue
  assert.deepStrictEqual(ruleFor('PUT', '/products/5').keys, ['catalogue.edit']);
  assert.strictEqual(ruleFor('GET', '/sites'), null);
  ok('reads, changes and reads-by-POST are told apart');

  const app = express();
  app.use(express.json());
  app.use('/api', permissionGate({ pool, secret: SECRET }));
  app.all(/^\/api\/.*/, (_req, res) => res.json({ reached: true }));
  const server = await new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
  const port = server.address().port;

  const call = (method, path, token) => new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port, method, path: `/api${path}`, headers: {
      'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}),
    } }, (res) => { res.resume(); res.on('end', () => resolve(res.statusCode)); });
    req.on('error', reject);
    req.end(method === 'GET' || method === 'DELETE' ? undefined : '{}');
  });
  const as = (sub, extra = {}) => jwt.sign({ sub, email: `u${sub}@x.test`, role: 'office', officeId: 9, ...extra }, SECRET);

  const expect = async (who, token, cases) => {
    for (const [method, path, code] of cases) {
      const got = await call(method, path, token);
      assert.strictEqual(got, code, `${who}: ${method} ${path} gave ${got}, expected ${code}`);
    }
    ok(`${who}: ${cases.length} routes as expected`);
  };

  await expect('Staff ("look, do not touch")', as(4), [
    ['GET', '/products', 200],
    ['PUT', '/products/5', 403],
    ['GET', '/staff', 403], // till PINs
    ['GET', '/customers', 200],
    ['POST', '/customers', 403],
    ['GET', '/sales-explorer', 403],
    ['PUT', '/screens/3/buttons', 403],
    ['POST', '/promotions', 403],
    ['GET', '/users', 403],
    ['GET', '/live', 200], // dashboard.view
    ['POST', '/reports/run', 403], // a report key, not just the dashboard
    ['POST', '/express/orders/7/ready', 200], // moving an order along by hand, as before
    ['POST', '/wallet/apple/loyalty/12', 200], // a customer's card on their phone
    ['DELETE', '/wallet/apple/loyalty/12/lock', 200], // and off an old Apple Account
    ['POST', '/loyalty-app/audience', 200], // a count, not a change
    // The dashboard's own calls keep working on dashboard.view (2026-12-10).
    ['GET', '/analytics/overview', 200],
    ['GET', '/home/summary', 200],
    ['GET', '/dashboard/layout', 200],
    // Receipts carry customers' names and phones; the void log names clerks.
    ['GET', '/receipts/abc', 403],
    ['GET', '/receipts/abc/pdf', 403],
    ['GET', '/sales', 403],
    ['GET', '/voids', 403],
    ['GET', '/open-bills', 403],
    // Areas that had no rule: reads as before, changes refused.
    ['GET', '/modules', 200],
    ['PUT', '/modules/dinein', 403],
    ['GET', '/memberships/members', 200],
    ['POST', '/memberships/members/7/renew', 403],
    ['POST', '/memberships/members/7/cancel', 403],
    ['POST', '/classes/sessions/3/book', 403],
    ['GET', '/events', 200],
    ['POST', '/events', 403],
    ['POST', '/events/4/issue', 403],
    ['DELETE', '/events/4', 403],
    ['PUT', '/gym/settings', 403],
    ['POST', '/gym/visits/9/close', 403],
    ['GET', '/lan/settings', 200],
    ['PUT', '/lan/settings', 403],
  ]);
  await expect('Staff, with a capital letter in the address (Express matches it anyway)', as(4), [
    ['GET', '/Staff', 403],
    ['GET', '/STAFF', 403],
    ['PUT', '/Products/1', 403],
    ['PUT', '/Cards/settings', 403],
    ['POST', '/Reports/Run', 403],
  ]);
  await expect('Accountant (the figures)', as(3), [
    ['GET', '/sales-explorer', 200],
    ['POST', '/reports/run', 200],
    ['POST', '/reports/export', 200],
    ['POST', '/reports/schedules', 200],
    ['GET', '/timesheets', 200],
    ['PUT', '/timesheets/4', 403],
    ['PUT', '/products/5', 403],
    ['GET', '/staff', 403],
    ['DELETE', '/floor/tables/2', 403],
    ['GET', '/receipts/abc', 200], // reports.*
    ['GET', '/voids', 200],
    ['GET', '/sales', 200],
    ['GET', '/open-bills', 200],
    ['PUT', '/modules/dinein', 403],
    ['POST', '/events', 403],
  ]);
  await expect('Manager (everything but back-office logins)', as(2), [
    ['GET', '/staff', 200],
    ['PUT', '/staff/1', 200],
    ['PUT', '/products/5', 200],
    ['PUT', '/screens/3/buttons', 200],
    ['POST', '/promotions', 200],
    ['GET', '/users', 403],
    ['GET', '/user-roles', 403],
    ['GET', '/receipts/abc', 200],
    ['PUT', '/modules/dinein', 200],
    ['POST', '/memberships/members/7/renew', 200],
    ['POST', '/classes/sessions/3/checkin', 200],
    ['POST', '/events/4/issue', 200],
    ['PUT', '/gym/settings', 200],
    ['POST', '/gym/visits/9/close', 200],
    ['PUT', '/lan/settings', 200],
  ]);
  await expect('Owner', as(1), [['GET', '/users', 200], ['POST', '/users', 200], ['PUT', '/products/5', 200]]);
  await expect('a login with no role (as before)', as(5), [['GET', '/staff', 200], ['PUT', '/products/5', 200], ['GET', '/users', 200]]);
  await expect('the platform admin', as(9, { role: 'admin' }), [['GET', '/staff', 200], ['DELETE', '/products/5', 200]]);
  await expect('a till token (the route decides)', jwt.sign({ scope: 'terminal', office: 'v@x.test' }, SECRET), [
    ['GET', '/staff', 200], ['POST', '/promotions', 200],
    // A till's own calls on the local link and the events door are not a person's.
    ['POST', '/lan/report', 200], ['POST', '/events/checkin', 200],
  ]);
  await expect('the service key or a bad token (the route decides)', 'not-a-jwt', [['GET', '/staff', 200]]);
  await expect('no token (the route decides)', null, [['GET', '/staff', 200]]);

  server.close();
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
