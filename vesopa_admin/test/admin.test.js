/**
 * admin.vesopa.com, end to end against a real MariaDB and a fake back office
 * and Gift (2026-10-05). The fakes answer the same routes the real apps do and
 * record what they were asked, so these checks prove what admin.vesopa.com
 * SENDS; the back office's side is proven by vesopa_server/test/admin-holds.
 *
 * SKIPPED when no database is reachable (root, no password, 127.0.0.1).
 */
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const express = require('express');
const mysql = require('mysql2/promise');

const DB = 'vesopa_admin_selftest';
const KEY = 'e'.repeat(40);
const GKEY = 'g'.repeat(40);

const roles = require('../src/roles');
const catalogue = require('../src/catalogue');

test('roles: Vesopa AI is for the owner and the Vesopa AI role only', () => {
  const owner = roles.principal({ email: 'info@vesopasoftware.com', ownerEmail: 'info@vesopasoftware.com' });
  const ai = roles.principal({ email: 'ana@x.com', row: { role: 'insights', status: 'active', apps: '*' }, ownerEmail: 'info@vesopasoftware.com' });
  assert.ok(roles.can(owner, 'insights.view'));
  assert.ok(roles.can(ai, 'insights.view'));
  assert.ok(!roles.can(ai, 'licences.view'), 'nothing else in the console');
  for (const r of ['support', 'billing', 'content', 'readonly']) {
    const who = roles.principal({ email: 'x@x.com', row: { role: r, status: 'active', apps: '*' }, ownerEmail: 'info@vesopasoftware.com' });
    assert.ok(!roles.can(who, 'insights.view'), r);
  }
});

test('roles: a role is limited to its apps, and the owner is everything', () => {
  const owner = roles.principal({ email: 'info@vesopasoftware.com', row: null, ownerEmail: 'info@vesopasoftware.com' });
  assert.ok(owner.isOwner && roles.can(owner, 'admins.manage') && roles.can(owner, 'licences.sell', 'gift'));
  const giftSupport = roles.principal({ email: 'g@x.com', row: { role: 'support', apps: 'gift', status: 'active' }, ownerEmail: 'info@vesopasoftware.com' });
  assert.ok(roles.can(giftSupport, 'licences.run', 'gift'));
  assert.ok(!roles.can(giftSupport, 'licences.run', 'epos'), 'not in an app it was not given');
  assert.ok(!roles.can(giftSupport, 'licences.sell', 'gift'), 'support moves no money');
  const suspended = roles.principal({ email: 's@x.com', row: { role: 'owner', apps: '*', status: 'suspended' }, ownerEmail: 'info@vesopasoftware.com' });
  assert.ok(!suspended.active && !roles.can(suspended, 'licences.view'));
  const nobody = roles.principal({ email: 'n@x.com', row: null, ownerEmail: 'info@vesopasoftware.com' });
  assert.ok(!nobody.active);
  assert.strictEqual(roles.cleanApps(['gift', 'nonsense', 'epos']), 'gift,epos');
  assert.strictEqual(roles.cleanApps(['*', 'gift']), '*');
});

test('catalogue: one state per line, from what the apps said', () => {
  const till = catalogue.BY_KEY.till;
  assert.strictEqual(catalogue.lineFor(till, { limits: { till: null } }).state, 'active', 'no limit is sold');
  assert.strictEqual(catalogue.lineFor(till, { limits: { till: 0 } }).state, 'off');
  const graceLine = catalogue.lineFor(till, { limits: { till: 2 }, inUse: { till: 1 }, holds: { till: { state: 'paused', stopped: false, graceUntil: '2026-10-06T10:00:00Z' } } });
  assert.deepStrictEqual([graceLine.state, graceLine.seats, graceLine.used, graceLine.until], ['grace', 2, 1, '2026-10-06T10:00:00Z']);
  const mem = catalogue.BY_KEY.memberships;
  assert.strictEqual(catalogue.lineFor(mem, { modules: { memberships: { allowed: false } } }).state, 'off');
  assert.strictEqual(catalogue.lineFor(mem, {
    modules: { memberships: { allowed: false, hold: { stopped: true } } },
    holds: { 'module:memberships': { state: 'removed', stopped: true, graceUntil: 'x' } },
  }).state, 'removed', 'a removed module still shows, as removed');
  assert.strictEqual(catalogue.lineFor(catalogue.BY_KEY.gift, { gift: { enabled: true, pending: { due_at: 'y', action: 'pause' } } }).state, 'grace');
});

function listen(app) {
  return new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
}

function call(server, method, url, { cookie, form, json, headers: extra } = {}) {
  return new Promise((resolve, reject) => {
    const body = form ? new URLSearchParams(form).toString() : json ? JSON.stringify(json) : null;
    const req = http.request({
      host: '127.0.0.1', port: server.address().port, method, path: url,
      headers: {
        ...(cookie ? { Cookie: cookie } : {}),
        ...(body ? { 'Content-Type': json ? 'application/json' : 'application/x-www-form-urlencoded', 'Content-Length': Buffer.byteLength(body) } : {}),
        ...(extra || {}),
      },
    }, (res) => {
      let data = '';
      res.on('data', (c) => { data += c; });
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, text: data }));
    });
    req.on('error', reject);
    if (body) req.write(body);
    req.end();
  });
}

const flashOf = (res) => {
  const c = [].concat(res.headers['set-cookie'] || []).find((x) => x.startsWith('va_flash='));
  return c ? JSON.parse(Buffer.from(c.split(';')[0].slice(9), 'base64url').toString('utf8')) : null;
};

test('admin.vesopa.com end to end', async (t) => {
  let root;
  try {
    root = await mysql.createConnection({ host: '127.0.0.1', user: 'root', password: '', multipleStatements: true });
  } catch (e) {
    t.skip(`no database reachable (${e.code})`);
    return;
  }
  await root.query(`DROP DATABASE IF EXISTS ${DB}; CREATE DATABASE ${DB} CHARACTER SET utf8mb4; USE ${DB};`);
  await root.query(fs.readFileSync(path.join(__dirname, '..', 'schema', 'schema.sql'), 'utf8'));
  await root.query(fs.readFileSync(path.join(__dirname, '..', 'schema', 'schema.sql'), 'utf8'));
  await root.end();

  // The fake back office: the routes vesopa_admin calls, and a record of them.
  const asked = [];
  const holds = {};
  const limits = { till: null, kitchen: 1, display: null, express: 0 };
  const eposApp = express();
  eposApp.use(express.json());
  eposApp.use((req, res, next) => {
    if (req.get('authorization') !== `Bearer ${KEY}`) return res.status(401).json({ error: 'no' });
    asked.push({ method: req.method, url: req.url, as: req.get('x-vesopa-admin'), body: req.body });
    next();
  });
  const venue = () => ({
    id: 7, name: 'The Arms', email: 'arms@pub.test', status: 'active', plan: 'Pro',
    devices: { till: { total: 2, online: 0 } }, online: 0, device_count: 2, last_seen_at: new Date(Date.now() - 3600e3).toISOString(),
    today: { orders: 12, total_minor: 45600 }, overdue: { count: 1, amount_minor: 4900 },
    holds: Object.values(holds),
  });
  eposApp.get('/api/admin/overview', (_req, res) => res.json({
    at: new Date().toISOString(), online_minutes: 10,
    totals: { venues: 1, active: 1, paused: 0, devices: 2, online: 0, today_minor: 45600, today_orders: 12, overdue_invoices: 1, overdue_minor: 4900, holds_in_grace: Object.values(holds).filter((h) => !h.stopped).length, holds_stopped: 0 },
    venues: [venue()],
  }));
  // Vesopa AI (owner_ai.js): what the page asks the back office for.
  eposApp.get('/api/admin/insights/briefing', (_req, res) => res.json({
    greeting: 'Good morning', name: 'info', headline: 'Every venue together took £456.00 from 12 sales.',
    ai: null, ai_status: 'off', today: { label: 'Today so far', compare: 'Last Saturday', cards: [] },
    income: { headline: 'Monthly recurring revenue is £29.00.', cards: [] }, signups: { headline: '0 new venues' },
    alerts: [{ tone: 'bad', title: '£49.00 overdue from 1 venue', detail: 'The Arms £49.00.' }], actions: [],
    meta: { period: { key: 'today', label: 'Today so far' }, site: { label: 'All venues (1)' }, definitions: [], freshness: {}, records: { source: 'venues', period: 'today' } },
  }));
  eposApp.post('/api/admin/insights/ask', (req, res) => res.json({ intent: req.body.intent || 'revenue', title: 'Vesopa income', headline: 'Monthly recurring revenue is £29.00.', why: [], cards: [], meta: { read_only: true }, asked: req.body }));
  eposApp.get('/api/admin/insights/records', (req, res) => res.json({ source: req.query.source, title: 'Invoices', columns: [], rows: [] }));
  eposApp.get('/api/admin/offices/7/licence-limits', (_req, res) => res.json({ limits, keys: [] }));
  eposApp.get('/api/admin/licences', (_req, res) => res.json({ venues: [{ id: 7, products: [{ kind: 'till', in_use: 2 }] }] }));
  eposApp.get('/api/admin/offices/7/modules', (_req, res) => res.json([{ key: 'memberships', allowed: false, charge_minor: 2900 }]));
  eposApp.put('/api/admin/offices/7/licence-limits', (req, res) => { Object.assign(limits, req.body); res.json({ ok: true }); });
  eposApp.put('/api/admin/offices/7/modules', (_req, res) => res.json([]));
  eposApp.put('/api/admin/offices/7/holds/:item', (req, res) => {
    if (req.body.action === 'resume') { delete holds[req.params.item]; return res.json({ ok: true, hold: null }); }
    holds[req.params.item] = { item: req.params.item, state: req.body.action === 'remove' ? 'removed' : 'paused', stopped: false, graceUntil: new Date(Date.now() + req.body.grace_hours * 3600e3).toISOString(), reason: req.body.reason };
    res.json({ ok: true, hold: holds[req.params.item] });
  });
  // Feedback on the new back office (/v2/, 2026-12-09).
  eposApp.get('/api/admin/feedback', (req, res) => res.json({
    rows: [{ id: 1, office: 'arms@pub.test', office_name: 'The Arms', person: 'm@pub.test', shell: 'v2', view: 'idle', trigger_by: 'saved', rating: 4, comment: '=cmd tabs are better', created_at: new Date().toISOString() }]
      .filter((r) => !req.query.office || r.office === req.query.office),
    pages: [{ view: 'idle', answers: 1, average: 4, comments: 1 }],
  }));
  eposApp.get('/api/admin/modules', (_req, res) => res.json([{ key: 'memberships', label: 'Memberships', price_minor: 2900, active: true, venues: 0 }]));
  // Bangladesh merchants (2026-12-10).
  const BD = 'owner@dhakacafe.test';
  eposApp.get('/api/admin/bd/merchants', (_req, res) => res.json({ merchants: [{ office: BD, venue: 'Dhaka Cafe', legal_name: 'Abdur Rahman', identity: 'manual_review', payout: { method: 'bkash', hint: 'bKash ••678' }, approval: 'pending', created_at: new Date().toISOString() }] }));
  eposApp.get('/api/admin/bd/balances', (_req, res) => res.json({ balances: [{ office: BD, owed_minor: 122500, held: 1 }] }));
  eposApp.get('/api/admin/bd/alerts', (_req, res) => res.json({ alerts: [{ id: 4, office: BD, kind: 'held', detail: 'Settled by the signed return page only', created_at: new Date().toISOString() }] }));
  eposApp.get('/api/admin/bd/feature-requests', (_req, res) => res.json({ requests: [{ id: 2, office: BD, venue: 'Dhaka Cafe', feature: 'stock', label: 'Stock', status: 'requested', created_at: new Date().toISOString() }] }));
  eposApp.get('/api/admin/bd/payout-runs', (_req, res) => res.json({ runs: [], payout_at: '23:00' }));
  eposApp.get('/api/admin/bd/merchants/:office', (req, res) => res.json({ merchant: { office: req.params.office, venue: 'Dhaka Cafe', identity: 'manual_review', approval: 'pending' },
    payout_details: { method: 'bkash', account_name: 'Abdur Rahman', wallet_number: '01712345678' }, test_passed: false, test_payments: [], audit: [] }));
  eposApp.get('/api/admin/bd/ledger', (_req, res) => res.json({ entries: [{ id: 9, kind: 'sale', environment: 'live', gross_minor: 125000, vesopa_fee_minor: 2500, net_minor: 122500, fee_bps: 200, verification: 'held', created_at: new Date().toISOString() }] }));
  eposApp.get('/api/admin/bd/payouts', (_req, res) => res.json({ payouts: [] }));
  eposApp.post('/api/admin/bd/merchants/:office/test-payment', (req, res) => res.status(201).json({ id: 'vt-1', environment: 'live', url: 'https://menu.vesopa.test/pay/abc123', amount_minor: req.body.amount_minor }));
  eposApp.post('/api/admin/bd/ledger/:id/refund', (req, res) => (req.body.reference ? res.status(201).json({ entry: { id: 10 } }) : res.status(400).json({ error: "Give BosheBoshe's refund reference." })));
  // Versions (2026-10-05): what the back office holds, and what it was sent.
  const pins = [];
  let updatesOn = false;
  eposApp.get('/api/admin/app-versions', (req, res) => res.json({
    enabled: updatesOn, pins: pins.filter((p) => p.app === req.query.app),
    devices: [
      { office_id: 7, app: 'till', device_id: 'PC-1', device_name: 'Bar till', version: '1.14.2', install: 'direct', last_seen_at: new Date().toISOString() },
      { office_id: 7, app: 'till', device_id: 'PC-2', device_name: 'Back till', version: '1.14.1', install: 'direct', last_seen_at: new Date().toISOString() },
    ].filter((d) => d.app === req.query.app),
  }));
  eposApp.put('/api/admin/app-versions/:app', (req, res) => {
    const b = req.body;
    const offices = b.offices === 'default' ? ['default'] : b.offices;
    for (const o of offices) {
      const i = pins.findIndex((p) => p.app === req.params.app && (o === 'default' ? p.default : p.office_id === o));
      if (i >= 0) pins.splice(i, 1);
      if (!b.clear) pins.push({ app: req.params.app, default: o === 'default', office_id: o === 'default' ? null : o, version: b.version, url: b.url, sha256: b.sha256, store: !!b.store });
    }
    res.json({ ok: true });
  });
  eposApp.put('/api/admin/app-versions-settings', (req, res) => { updatesOn = req.body.enabled; res.json({ ok: true, enabled: updatesOn }); });
  const eposServer = await listen(eposApp);

  const giftAsked = [];
  let giftOn = true;
  const giftApp = express();
  giftApp.use((req, res, next) => (req.get('authorization') === `Bearer ${GKEY}` ? next() : res.status(401).json({ error: 'no' })));
  giftApp.get('/api/admin/venues', (_req, res) => res.json({ venues: [{ office_id: 7, enabled: giftOn }] }));
  giftApp.post('/api/admin/venues/:id/:what', (req, res) => { giftAsked.push(req.params.what); giftOn = req.params.what === 'enable'; res.json({ ok: true }); });
  const giftServer = await listen(giftApp);

  Object.assign(process.env, {
    DB_HOST: '127.0.0.1', DB_USER: 'root', DB_PASSWORD: '', DB_NAME: DB,
    EPOS_API: `http://127.0.0.1:${eposServer.address().port}`, EPOS_SERVICE_KEY: KEY,
    GIFT_API: `http://127.0.0.1:${giftServer.address().port}`, GIFT_SERVICE_KEY: GKEY,
    HOSTING_SERVICE_KEY: '', SMTP_HOST: '', OWNER_EMAIL: 'info@vesopasoftware.com',
    RELEASES_DIR: fs.mkdtempSync(path.join(require('os').tmpdir(), 'releases-')), RELEASES_SECRET: 's'.repeat(40),
  });
  const db = require('../src/db');
  const { build } = require('../src/server');
  const scheduler = require('../src/scheduler');
  const server = await listen(build());

  async function signIn(email) {
    const token = crypto.randomBytes(16).toString('hex');
    const csrf = crypto.randomBytes(16).toString('hex');
    await db.run(
      'INSERT INTO adm_sessions (id, email, csrf, expires_at) VALUES (?, ?, ?, DATE_ADD(UTC_TIMESTAMP(), INTERVAL 1 HOUR))',
      [crypto.createHash('sha256').update(token).digest('hex'), email, csrf]
    );
    return { cookie: `va_sid=${token}`, csrf };
  }

  try {
    await t.test('signed out, every page goes to sign-in', async () => {
      const r = await call(server, 'GET', '/');
      assert.strictEqual(r.status, 303);
      assert.strictEqual(r.headers.location, '/signin');
      const s = await call(server, 'GET', '/signin');
      assert.match(s.text, /Sign-in is not set up/);
    });

    const owner = await signIn('info@vesopasoftware.com');

    await t.test('the owner sees the live overview', async () => {
      const r = await call(server, 'GET', '/', { cookie: owner.cookie });
      assert.strictEqual(r.status, 200, r.text.slice(0, 300));
      assert.match(r.text, /£456\.00/);
      assert.match(r.text, /The Arms<\/b>: no device online/);
      assert.match(r.text, /1 overdue invoice/);
    });

    await t.test('the venue page shows every catalogue line', async () => {
      const r = await call(server, 'GET', '/venues/7', { cookie: owner.cookie });
      assert.strictEqual(r.status, 200, r.text.slice(0, 300));
      for (const l of ['Till', 'Kitchen screen', 'Express kiosk', 'Memberships', 'Gift cards and tickets']) assert.ok(r.text.includes(l), l);
      assert.match(r.text, /2 in use · no limit/);
    });

    await t.test('pause goes to the back office as the admin, with a grace day, and is logged', async () => {
      asked.length = 0;
      const r = await call(server, 'POST', '/venues/7/items/till', { cookie: owner.cookie, form: { _csrf: owner.csrf, action: 'pause', reason: 'Unpaid', grace_hours: '24' } });
      assert.strictEqual(r.status, 303);
      assert.match(flashOf(r).text, /Till paused\. It keeps working until/);
      const put = asked.find((a) => a.method === 'PUT' && a.url === '/api/admin/offices/7/holds/till');
      assert.deepStrictEqual(put.body, { action: 'pause', reason: 'Unpaid', grace_hours: 24 });
      assert.strictEqual(put.as, 'info@vesopasoftware.com');
      const [row] = await db.all("SELECT * FROM adm_audit WHERE action = 'till.pause'");
      assert.ok(row && row.ok === 1 && row.venue_name === 'The Arms');
      const page = await call(server, 'GET', '/venues/7', { cookie: owner.cookie });
      assert.match(page.text, /Pausing · stops/);
      assert.match(page.text, />Resume</);
    });

    await t.test('add a device app sets its seats and lifts any hold', async () => {
      asked.length = 0;
      await call(server, 'POST', '/venues/7/items/express', { cookie: owner.cookie, form: { _csrf: owner.csrf, action: 'add', seats: '2' } });
      assert.deepStrictEqual(asked.find((a) => a.url.endsWith('/licence-limits') && a.method === 'PUT').body, { express: 2 });
      assert.ok(asked.find((a) => a.url.endsWith('/holds/express') && a.body.action === 'resume'));
    });

    await t.test('a form without its token changes nothing', async () => {
      asked.length = 0;
      const r = await call(server, 'POST', '/venues/7/items/till', { cookie: owner.cookie, form: { action: 'resume' } });
      assert.strictEqual(r.status, 403);
      assert.strictEqual(asked.filter((a) => a.method === 'PUT').length, 0);
    });

    await t.test('support can pause but not remove; a Gift-only admin cannot open venues', async () => {
      await db.run("INSERT INTO adm_admins (email, role, apps, status) VALUES ('sam@vesopa.com', 'support', '*', 'active'), ('gina@vesopa.com', 'support', 'gift', 'active')");
      const sam = await signIn('sam@vesopa.com');
      const r = await call(server, 'POST', '/venues/7/items/memberships', { cookie: sam.cookie, form: { _csrf: sam.csrf, action: 'remove' } });
      assert.match(flashOf(r).text, /Support\) cannot remove Memberships/);
      const gina = await signIn('gina@vesopa.com');
      const v = await call(server, 'GET', '/venues', { cookie: gina.cookie });
      assert.strictEqual(v.status, 403);
      const a = await call(server, 'GET', '/admins', { cookie: sam.cookie });
      assert.strictEqual(a.status, 403);
    });

    await t.test('pausing Gift waits for the grace day, then the scheduler switches it off', async () => {
      giftAsked.length = 0;
      await call(server, 'POST', '/venues/7/items/gift', { cookie: owner.cookie, form: { _csrf: owner.csrf, action: 'pause', grace_hours: '24' } });
      assert.deepStrictEqual(giftAsked, [], 'nothing yet');
      assert.strictEqual(await scheduler.runDue(new Date()), 0);
      assert.strictEqual(await scheduler.runDue(new Date(Date.now() + 25 * 3600e3)), 1);
      assert.deepStrictEqual(giftAsked, ['disable']);
      await call(server, 'POST', '/venues/7/items/gift', { cookie: owner.cookie, form: { _csrf: owner.csrf, action: 'resume' } });
      assert.deepStrictEqual(giftAsked, ['disable', 'enable']);
    });

    await t.test('admins: the owner adds a per-app admin; nobody else can make an Owner', async () => {
      const r = await call(server, 'POST', '/admins', { cookie: owner.cookie, form: { _csrf: owner.csrf, email: 'Hal@Vesopa.com', role: 'billing', apps: 'hosting' } });
      assert.match(flashOf(r).text, /hal@vesopa\.com can sign in as Billing/);
      const [hal] = await db.all("SELECT * FROM adm_admins WHERE email = 'hal@vesopa.com'");
      assert.deepStrictEqual([hal.role, hal.apps], ['billing', 'hosting']);
      await db.run("INSERT INTO adm_admins (email, role, apps, status) VALUES ('mia@vesopa.com', 'owner', '*', 'active')");
      const mia = await signIn('mia@vesopa.com');
      const m = await call(server, 'POST', '/admins', { cookie: mia.cookie, form: { _csrf: mia.csrf, email: 'x@vesopa.com', role: 'owner', apps: '*' } });
      assert.match(flashOf(m).text, /Only the owner can make another Owner/);
    });

    await t.test('Vesopa AI: the owner, and only the people the owner invites', async () => {
      // The owner opens it; the menu offers it.
      let r = await call(server, 'GET', '/ai', { cookie: owner.cookie });
      assert.strictEqual(r.status, 200, r.text.slice(0, 200));
      assert.match(r.text, /href="\/ai"[^>]*>Vesopa AI/);
      r = await call(server, 'GET', '/ai/api/briefing', { cookie: owner.cookie });
      assert.strictEqual(JSON.parse(r.text).headline, 'Every venue together took £456.00 from 12 sales.');
      // A question needs the page's token.
      r = await call(server, 'POST', '/ai/api/ask', { cookie: owner.cookie, json: { question: 'Who owes us money?' } });
      assert.strictEqual(r.status, 403);
      r = await call(server, 'POST', '/ai/api/ask', { cookie: owner.cookie, json: { question: 'Who owes us money?' }, headers: { 'X-CSRF-Token': owner.csrf } });
      assert.strictEqual(r.status, 200);
      const sent = asked.filter((a) => a.url === '/api/admin/insights/ask').pop();
      assert.strictEqual(sent.body.question, 'Who owes us money?');
      assert.strictEqual(sent.as, 'info@vesopasoftware.com', 'the back office is told who asked');
      // The owner invites somebody to Vesopa AI by email.
      r = await call(server, 'POST', '/admins', { cookie: owner.cookie, form: { _csrf: owner.csrf, email: 'Ana@Vesopa.com', role: 'insights', apps: '*' } });
      assert.match(flashOf(r).text, /ana@vesopa\.com can sign in as Vesopa AI/);
      const ana = await signIn('ana@vesopa.com');
      r = await call(server, 'GET', '/', { cookie: ana.cookie });
      assert.deepStrictEqual([r.status, r.headers.location], [303, '/ai'], 'lands on Vesopa AI');
      r = await call(server, 'GET', '/ai', { cookie: ana.cookie });
      assert.strictEqual(r.status, 200);
      assert.doesNotMatch(r.text, />Invite people</, 'only the owner invites');
      r = await call(server, 'POST', '/ai/api/ask', { cookie: ana.cookie, json: { intent: 'devices' }, headers: { 'X-CSRF-Token': ana.csrf } });
      assert.strictEqual(r.status, 200, 'sees the same as the owner');
      r = await call(server, 'GET', '/venues', { cookie: ana.cookie });
      assert.strictEqual(r.status, 403, 'and nothing else in the console');
      // Somebody with another role does not see it.
      const hal = await signIn('hal@vesopa.com');
      r = await call(server, 'GET', '/ai', { cookie: hal.cookie });
      assert.strictEqual(r.status, 403);
      r = await call(server, 'GET', '/ai/api/briefing', { cookie: hal.cookie });
      assert.strictEqual(r.status, 403);
      // Suspended: gone at once.
      await db.run("UPDATE adm_admins SET status = 'suspended' WHERE email = 'ana@vesopa.com'");
      r = await call(server, 'GET', '/ai/api/briefing', { cookie: ana.cookie });
      assert.notStrictEqual(r.status, 200);
    });

    await t.test('the daily summary goes once a day, after eight', async () => {
      const morning = new Date('2026-10-06T09:30:00Z');
      await db.run("UPDATE adm_audit SET at = '2026-10-06 07:00:00'");
      assert.strictEqual(await scheduler.dailySummary(new Date('2026-10-06T05:00:00Z')), false, 'not before eight');
      assert.strictEqual(await scheduler.dailySummary(morning), true);
      assert.strictEqual(await scheduler.dailySummary(morning), false, 'once');
    });
    await t.test('an installer added on the box shows on Downloads and downloads for an admin', async () => {
      const releases = require('../src/releases');
      const src = path.join(require('os').tmpdir(), 'VesopaEPOS-Setup-1.15.0.exe');
      fs.writeFileSync(src, 'MZ pretend installer');
      const r = await releases.add({ app: 'till', version: '1.15.0.0', source: src, signed: true, by: 'pc' });
      assert.strictEqual(r.version, '1.15.0');
      assert.strictEqual(r.sha256, crypto.createHash('sha256').update('MZ pretend installer').digest('hex'));
      await assert.rejects(releases.add({ app: 'till', version: '1.15.0', source: src }), /already there/);
      await assert.rejects(releases.add({ app: 'spaceship', version: '1.0.0', source: src }), /No app called/);
      const older = path.join(require('os').tmpdir(), 'VesopaEPOS-Setup-1.14.2.exe');
      fs.writeFileSync(older, 'MZ older');
      await releases.add({ app: 'till', version: '1.14.2', source: older });

      const page = await call(server, 'GET', '/downloads', { cookie: owner.cookie });
      assert.strictEqual(page.status, 200, page.text.slice(0, 300));
      assert.ok(page.text.indexOf('<b>1.15.0</b>') < page.text.indexOf('<b>1.14.2</b>'), 'newest first');
      assert.match(page.text, /unsigned/);
      const file = await call(server, 'GET', `/downloads/${r.id}`, { cookie: owner.cookie });
      assert.strictEqual(file.status, 200);
      assert.strictEqual(file.text, 'MZ pretend installer');
      assert.match(file.headers['content-disposition'], /VesopaEPOS-Setup-1\.15\.0\.exe/);
      const [row] = await db.all("SELECT * FROM adm_audit WHERE action = 'release.download'");
      assert.strictEqual(row.item, 'till:1.15.0');

      const signedOut = await call(server, 'GET', `/downloads/${r.id}`);
      assert.strictEqual(signedOut.status, 303, 'Downloads needs a sign-in');
      const giftOnly = await signIn('giftonly@x.test');
      await db.run("INSERT INTO adm_admins (email, role, apps, status) VALUES ('giftonly@x.test', 'support', 'gift', 'active')");
      const refused = await call(server, 'GET', `/downloads/${r.id}`, { cookie: giftOnly.cookie });
      assert.strictEqual(refused.status, 403);

      const url = releases.deviceUrl(r);
      const dl = await call(server, 'GET', new URL(url).pathname);
      assert.strictEqual(dl.status, 200, 'a device needs no sign-in with the signed address');
      assert.strictEqual(dl.text, 'MZ pretend installer');
      const forged = await call(server, 'GET', new URL(url).pathname.replace(/\/dl\/(\d+)\/[0-9a-f]+/, '/dl/$1/' + '0'.repeat(40)));
      assert.strictEqual(forged.status, 404);
    });

    await t.test('Versions: a venue is set to a version, the default saved, and prompts switched on', async () => {
      const releases = require('../src/releases');
      const v115 = await releases.find('till', '1.15.0');
      const page = await call(server, 'GET', '/versions?app=till', { cookie: owner.cookie });
      assert.strictEqual(page.status, 200, page.text.slice(0, 300));
      assert.match(page.text, /Update prompts off/);
      assert.match(page.text, /No auto updates/);
      assert.match(page.text, /Bar till/);

      asked.length = 0;
      const r = await call(server, 'POST', '/versions', { cookie: owner.cookie, form: { _csrf: owner.csrf, app: 'till', bulk: 'rows', pin_7: String(v115.id), was_7: 'follow' } });
      assert.strictEqual(r.status, 303);
      assert.match(flashOf(r).text, /Till: 1 venue changed/);
      const put = asked.find((a) => a.method === 'PUT' && a.url === '/api/admin/app-versions/till');
      assert.deepStrictEqual(put.body.offices, [7]);
      assert.strictEqual(put.body.version, '1.15.0');
      assert.strictEqual(put.body.sha256, v115.sha256);
      assert.strictEqual(put.body.url, releases.deviceUrl(v115));

      const shown = await call(server, 'GET', '/versions?app=till', { cookie: owner.cookie });
      assert.match(shown.text, /None on version/, 'neither till runs 1.15.0 yet');

      const d = await call(server, 'POST', '/versions/default', { cookie: owner.cookie, form: { _csrf: owner.csrf, app: 'till', choice: 'none' } });
      assert.match(flashOf(d).text, /default is now No auto updates/);
      const on = await call(server, 'POST', '/versions/updates', { cookie: owner.cookie, form: { _csrf: owner.csrf, app: 'till', enabled: '1' } });
      assert.match(flashOf(on).text, /Update prompts are on/);
      assert.strictEqual(updatesOn, true);

      const billing = await signIn('billing@x.test');
      await db.run("INSERT INTO adm_admins (email, role, apps, status) VALUES ('billing@x.test', 'billing', '*', 'active')");
      const no = await call(server, 'GET', '/versions?app=till', { cookie: billing.cookie });
      assert.strictEqual(no.status, 403, 'billing downloads but does not move venues');
      const yes = await call(server, 'GET', '/downloads', { cookie: billing.cookie });
      assert.strictEqual(yes.status, 200);
    });

    // 2026-10-08: one choice moves a venue's Store copies as well, once the
    // version is live on the Store.
    await t.test('Store: marking a version live re-sends it with the Store, and Store-only versions can be chosen', async () => {
      const releases = require('../src/releases');
      const v115 = await releases.find('till', '1.15.0');
      asked.length = 0;
      const on = await call(server, 'POST', `/downloads/${v115.id}`, { cookie: owner.cookie, form: { _csrf: owner.csrf, action: 'store-on' } });
      assert.strictEqual(on.status, 303);
      assert.match(flashOf(on).text, /live on the Store/);
      const put = asked.find((a) => a.method === 'PUT' && a.url === '/api/admin/app-versions/till');
      assert.ok(put, 'the venue already on 1.15.0 was re-sent');
      assert.deepStrictEqual(put.body.offices, [7]);
      assert.strictEqual(put.body.store, true);
      assert.strictEqual(put.body.url, releases.deviceUrl(v115), 'installed copies still get the installer');

      const add = await call(server, 'POST', '/downloads/store', { cookie: owner.cookie, form: { _csrf: owner.csrf, app: 'till', version: '1.15.1' } });
      assert.match(flashOf(add).text, /1\.15\.1 is marked as live/);
      const only = await releases.find('till', '1.15.1');
      assert.strictEqual(only.file, '');
      const page = await call(server, 'GET', '/downloads', { cookie: owner.cookie });
      assert.match(page.text, /Store only/);
      const nofile = await call(server, 'GET', `/downloads/${only.id}`, { cookie: owner.cookie });
      assert.strictEqual(nofile.status, 303, 'nothing to download');

      asked.length = 0;
      const r = await call(server, 'POST', '/versions', { cookie: owner.cookie, form: { _csrf: owner.csrf, app: 'till', bulk: 'rows', pin_7: String(only.id), was_7: String(v115.id) } });
      assert.match(flashOf(r).text, /1 venue changed/);
      const sent = asked.find((a) => a.method === 'PUT' && a.url === '/api/admin/app-versions/till');
      assert.deepStrictEqual({ version: sent.body.version, store: sent.body.store, url: sent.body.url }, { version: '1.15.1', store: true, url: undefined });
      const versions = await call(server, 'GET', '/versions?app=till', { cookie: owner.cookie });
      assert.match(versions.text, /1\.15\.1 · Store only/);
      assert.match(versions.text, /1\.15\.0 · EXE \+ Store/);
    });

    await t.test('Feedback: what people say about /v2/, per page, as a page or a CSV', async () => {
      const shown = await call(server, 'GET', '/feedback', { cookie: owner.cookie });
      assert.strictEqual(shown.status, 200);
      assert.match(shown.text, /The Arms/);
      assert.match(shown.text, /After a save/);
      const csv = await call(server, 'GET', '/feedback?office=arms%40pub.test&format=csv', { cookie: owner.cookie });
      assert.match(csv.text, /"'=cmd tabs are better"/, 'a formula never reaches a spreadsheet');
    });

    await t.test('Bangladesh merchants: list, a test payment before approval, refunds by Vesopa only', async () => {
      const list = await call(server, 'GET', '/bd', { cookie: owner.cookie });
      assert.strictEqual(list.status, 200);
      assert.match(list.text, /Dhaka Cafe/);
      assert.match(list.text, /Needs checking/);
      assert.match(list.text, /Feature requests/);
      const one = await call(server, 'GET', `/bd/merchant?office=${encodeURIComponent(BD)}`, { cookie: owner.cookie });
      assert.match(one.text, /01712345678/, 'the account to pay');
      assert.match(one.text, /No verified test payment yet/);
      asked.length = 0;
      const made = await call(server, 'POST', '/bd/merchant/test-payment', { cookie: owner.cookie, form: { _csrf: owner.csrf, office: BD, amount: '10' } });
      assert.strictEqual(made.status, 303);
      assert.match(made.headers.location, /pay=https%3A%2F%2Fmenu\.vesopa\.test%2Fpay%2Fabc123/);
      assert.strictEqual(asked.find((a) => a.url.endsWith('/test-payment')).body.amount_minor, 1000, 'taka to poisha');
      const refused = await call(server, 'POST', '/bd/ledger/9/refund', { cookie: owner.cookie, form: { _csrf: owner.csrf, office: BD, amount: '250', reason: 'Wrong order' } });
      assert.match(flashOf(refused).text, /refund reference/);
      const refunded = await call(server, 'POST', '/bd/ledger/9/refund', { cookie: owner.cookie, form: { _csrf: owner.csrf, office: BD, amount: '250', reason: 'Wrong order', reference: 'BB-R1' } });
      assert.match(flashOf(refunded).text, /Refund of ৳250\.00 recorded/);
    });
  } finally {
    server.close();
    eposServer.close();
    giftServer.close();
    await db.pool.query(`DROP DATABASE IF EXISTS ${DB}`).catch(() => {});
    await db.pool.end();
  }
});
