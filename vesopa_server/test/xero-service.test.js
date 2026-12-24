/**
 * Xero for a venue (src/xero.js, src/xero_client.js) against a fake Xero and
 * a database kept in memory:
 *   - connect: PKCE challenge, state kept hashed, tokens sealed, one
 *     organisation chosen, a stale or unknown state refused;
 *   - the access token refreshed when near its end, the rotated refresh token
 *     stored, an expired connection marked;
 *   - a day sent as an invoice with a payment per tender; sent again with
 *     nothing changed calls Xero for nothing; changed, the old payments are
 *     removed and the same invoice updated (never a second one);
 *   - a held day waits; force sends it;
 *   - the nightly job sends yesterday once after 05:00 UK and catches up;
 *   - a 429 is waited out; return paths and mappings are cleaned.
 */
'use strict';

process.env.EXPRESS_SECRET_KEY = 'test-sealing-key';
process.env.XERO_CLIENT_ID = 'TESTCLIENT';
process.env.XERO_REDIRECT_URI = 'https://bo.test/xero/oauth/callback';

const assert = require('assert');
const { createXero, cleanMapping, safeReturn } = require('../src/xero');
const client = require('../src/xero_client');
const { unseal } = require('../src/express_kiosk');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

const OFFICE = 'venue@x.test';

function fakePool(sales) {
  const db = { conns: new Map(), pending: new Map(), maps: new Map(), days: new Map(), sales };
  const key = (o, s, d) => `${o}|${s}|${d}`;
  const pool = {
    db,
    async query(sql, a = []) {
      sql = sql.replace(/\s+/g, ' ').trim();
      if (/^CREATE TABLE|^ALTER TABLE/.test(sql)) return [[]];
      if (/bo_venue_region/.test(sql)) return [[]];
      if (/^UPDATE epos_xero_connections SET base_currency/.test(sql)) { Object.assign(db.conns.get(a[2]), { base_currency: a[0], tenant_name: a[1] || db.conns.get(a[2]).tenant_name }); return [{}]; }
      if (/^UPDATE epos_xero_connections SET tenant_id = \?, tenant_name = \?, contact_id = NULL/.test(sql)) { Object.assign(db.conns.get(a[2]), { tenant_id: a[0], tenant_name: a[1], contact_id: null }); return [{}]; }
      if (/^UPDATE epos_xero_connections SET tenants = \?/.test(sql)) { db.conns.get(a[1]).tenants = a[0]; return [{}]; }
      if (/^UPDATE epos_xero_connections SET status = 'expired', last_error = \? WHERE office/.test(sql)) { Object.assign(db.conns.get(a[1]), { status: 'expired', last_error: a[0] }); return [{}]; }
      if (/^DELETE FROM epos_xero_pending WHERE created_at/.test(sql)) return [{}];
      if (/^INSERT INTO epos_xero_pending/.test(sql)) { db.pending.set(a[0], { state_hash: a[0], office: a[1], user_email: a[2], verifier_enc: a[3], return_to: a[4] }); return [{}]; }
      if (/^SELECT \* FROM epos_xero_pending/.test(sql)) return [[db.pending.get(a[0])].filter(Boolean)];
      if (/^DELETE FROM epos_xero_pending WHERE state_hash/.test(sql)) { db.pending.delete(a[0]); return [{}]; }
      if (/^INSERT INTO epos_xero_connections/.test(sql)) {
        const [office, tenant_id, tenant_name, tenants, access_enc, refresh_enc, access_until, connected_by] = a;
        db.conns.set(office, { ...(db.conns.get(office) || { auto_send: 1, by_site: 0, day_start_hour: 4 }), office, tenant_id, tenant_name, tenants, access_enc, refresh_enc, access_until, connected_by, status: 'connected', last_error: null });
        return [{}];
      }
      if (/^SELECT \* FROM epos_xero_connections WHERE office/.test(sql)) return [[db.conns.get(a[0])].filter(Boolean)];
      if (/^SELECT \* FROM epos_xero_connections WHERE status/.test(sql)) return [[...db.conns.values()].filter((c) => c.status === 'connected' && c.auto_send && c.tenant_id)];
      if (/^UPDATE epos_xero_connections SET access_enc = \?, refresh_enc = \?/.test(sql)) { Object.assign(db.conns.get(a[3]), { access_enc: a[0], refresh_enc: a[1], access_until: a[2], status: 'connected' }); return [{}]; }
      if (/^UPDATE epos_xero_connections SET contact_id/.test(sql)) { db.conns.get(a[1]).contact_id = a[0]; return [{}]; }
      if (/^UPDATE epos_xero_connections SET last_error/.test(sql)) { db.conns.get(a[1]).last_error = a[0]; return [{}]; }
      if (/^UPDATE epos_xero_connections SET status = 'disconnected'/.test(sql)) { Object.assign(db.conns.get(a[0]), { status: 'disconnected', access_enc: null, refresh_enc: null }); return [{}]; }
      if (/^SELECT mapping FROM epos_xero_mappings/.test(sql)) { const m = db.maps.get(a[0]); return [[m ? { mapping: JSON.stringify(m) } : undefined].filter(Boolean)]; }
      if (/^SELECT \* FROM epos_xero_days WHERE office = \? AND site_id/.test(sql)) return [[db.days.get(key(a[0], a[1], a[2]))].filter(Boolean)];
      if (/^SELECT \* FROM epos_xero_days WHERE office = \? ORDER BY/.test(sql)) return [[...db.days.values()].filter((d) => d.office === a[0])];
      if (/^INSERT INTO epos_xero_days/.test(sql)) {
        const cols = sql.match(/\(office, site_id, day, ([^)]*)\)/)[1].split(', ');
        const k = key(a[0], a[1], a[2]);
        const row = { ...(db.days.get(k) || { tries: 0 }), office: a[0], site_id: a[1], day: a[2] };
        cols.forEach((c, i) => { row[c] = a[3 + i]; });
        db.days.set(k, row);
        return [{}];
      }
      // The day's sales (src/xero_summary.js loadDay): only for the day that has them.
      const forDay = (from) => db.sales.day && from.startsWith(db.sales.day);
      if (/FROM epos_order_lines l JOIN epos_orders o/.test(sql) && /closed_at BETWEEN/.test(sql)) return [forDay(a[1]) ? db.sales.lines : []];
      if (/FROM epos_orders o WHERE o.email/.test(sql)) return [forDay(a[1]) ? db.sales.orders : []];
      if (/FROM epos_payments pay JOIN epos_orders o/.test(sql) && /closed_at BETWEEN/.test(sql)) return [forDay(a[1]) ? db.sales.payments : []];
      if (/FROM epos_till_events e/.test(sql)) return [[]];
      throw new Error(`unexpected SQL: ${sql}`);
    },
  };
  return pool;
}

/** A Xero that records every call. */
function fakeXero() {
  const calls = [];
  let n = 0;
  const state = { refreshes: 0, failRefresh: false, rateLimitOnce: false, multi: false, archived: false, revoked: false };
  const reply = (status, body, headers = {}) => ({
    ok: status < 400, status,
    headers: { get: (h) => headers[h.toLowerCase()] || null },
    json: async () => body, text: async () => JSON.stringify(body),
  });
  async function fetchImpl(url, opt = {}) {
    const body = opt.body && /json/.test((opt.headers || {})['Content-Type'] || '') ? JSON.parse(opt.body) : opt.body;
    calls.push({ url, method: opt.method || 'GET', body, headers: opt.headers || {} });
    if (url.endsWith('/connect/token')) {
      const f = new URLSearchParams(opt.body);
      if (f.get('grant_type') === 'authorization_code') {
        assert.strictEqual(f.get('client_id'), 'TESTCLIENT');
        assert.ok(f.get('code_verifier') && f.get('code_verifier').length >= 43);
        return reply(200, { access_token: 'AT1', refresh_token: 'RT1', expires_in: 1800 });
      }
      if (state.failRefresh) return reply(400, { error: 'invalid_grant' });
      state.refreshes++;
      return reply(200, { access_token: `AT${state.refreshes + 1}`, refresh_token: `RT${state.refreshes + 1}`, expires_in: 1800 });
    }
    if (url.endsWith('/connections')) {
      return reply(200, [{ id: 'conn-1', tenantId: 'T1', tenantName: 'The Kitchen Ltd', tenantType: 'ORGANISATION' },
        ...(state.multi ? [{ id: 'conn-2', tenantId: 'T2', tenantName: 'Demo Company (UK)', tenantType: 'ORGANISATION' }] : [])]);
    }
    if (/\/connections\/conn-\d$/.test(url)) return reply(204, {});
    if (state.revoked) return reply(403, { Title: 'Forbidden', Detail: 'AuthenticationUnsuccessful' });
    if (url.endsWith('/Organisation')) return reply(200, { Organisations: [{ Name: 'The Kitchen Ltd', BaseCurrency: 'GBP' }] });
    if (/\/Contacts\/C1$/.test(url) && (opt.method || 'GET') === 'GET') return reply(200, { Contacts: [{ ContactID: 'C1', ContactStatus: state.archived ? 'ARCHIVED' : 'ACTIVE' }] });
    if (/\/Contacts\/C1$/.test(url)) { state.archived = false; return reply(200, { Contacts: [{ ContactID: 'C1', ContactStatus: 'ACTIVE' }] }); }
    if (state.rateLimitOnce && url.includes('/Contacts')) { state.rateLimitOnce = false; return reply(429, {}, { 'retry-after': '1' }); }
    if (url.includes('/Contacts?where')) return reply(200, { Contacts: [] });
    if (url.endsWith('/Contacts')) return reply(200, { Contacts: [{ ContactID: 'C1' }] });
    if (/\/Invoices$/.test(url)) return reply(200, { Invoices: [{ InvoiceID: body.Invoices[0].InvoiceID || 'INV1' }] });
    if (/\/Payments$/.test(url)) return reply(200, { Payments: [{ PaymentID: `P${++n}` }] });
    if (/\/Payments\/P\d+$/.test(url)) return reply(200, { Payments: [{}] });
    return reply(404, { Message: 'not here' });
  }
  return { calls, fetchImpl, state };
}

const SALES = {
  day: '2026-12-14',
  orders: [{ id: 'A', service_minor: 0, gratuity_minor: 0, voucher_minor: 0, points_value_minor: 0, deposit_minor: 0 }],
  lines: [{ order_id: 'A', line_no: 0, quantity: 2, unit_price_minor: 450, tax_percentage: 20, discount_minor: 0, order_discount_minor: 0 }],
  payments: [{ order_id: 'A', method: 'card', amount_minor: 600 }, { order_id: 'A', method: 'cash', amount_minor: 300 }],
};
const MAP = { sales_default: '200', rounding: '260', tender: { card: '091', cash: '090' }, tax: { '20': 'OUTPUT2' }, no_vat_tax: 'NONE' };

(async () => {
  let clock = new Date('2026-12-15T06:00:00Z');
  const pool = fakePool(JSON.parse(JSON.stringify(SALES)));
  const x = fakeXero();
  const svc = createXero({ pool, fetchImpl: x.fetchImpl, now: () => clock, log: { warn() {} },
    client: { ...client, api: (o) => client.api({ ...o, wait: async () => {} }) } });

  // ---- connect ----
  const url = new URL(await svc.beginConnect(OFFICE, 'owner@x.test', '/v2/#accounting'));
  assert.strictEqual(url.origin + url.pathname, 'https://login.xero.com/identity/connect/authorize');
  assert.strictEqual(url.searchParams.get('code_challenge_method'), 'S256');
  assert.ok(url.searchParams.get('scope').includes('accounting.invoices'));
  assert.ok(!url.searchParams.get('scope').includes('accounting.transactions'));
  assert.deepStrictEqual(url.searchParams.get('scope').split(' ').sort(),
    ['accounting.contacts', 'accounting.invoices', 'accounting.payments', 'accounting.settings.read', 'offline_access'], 'only what is used');
  const st = url.searchParams.get('state');
  assert.ok(![...pool.db.pending.keys()].includes(st), 'state is kept hashed');
  await assert.rejects(svc.finishConnect('nope', 'code'), /expired/);
  const done = await svc.finishConnect(st, 'CODE');
  assert.deepStrictEqual(done, { office: OFFICE, returnTo: '/v2/#accounting', choose: false });
  const c = pool.db.conns.get(OFFICE);
  assert.strictEqual(c.tenant_id, 'T1');
  assert.ok(!String(c.refresh_enc).includes('RT1') && unseal(c.refresh_enc) === 'RT1', 'tokens sealed');
  assert.strictEqual(c.base_currency, 'GBP', "the organisation's currency read");
  await assert.rejects(svc.finishConnect(st, 'CODE'), /expired/, 'a state works once');
  ok('connect: PKCE, hashed state used once, sealed tokens, one organisation chosen');

  // ---- send a day ----
  pool.db.maps.set(OFFICE, MAP);
  let [r] = await svc.sendAll(OFFICE, '2026-12-14', { by: 'test' });
  assert.strictEqual(r.status, 'sent');
  const inv = x.calls.filter((cl) => /\/Invoices$/.test(cl.url));
  assert.strictEqual(inv.length, 1);
  assert.strictEqual(inv[0].method, 'PUT');
  assert.strictEqual(inv[0].headers['xero-tenant-id'], 'T1');
  assert.ok(inv[0].headers['Idempotency-Key']);
  const doc = inv[0].body.Invoices[0];
  assert.deepStrictEqual([doc.Reference, doc.Contact.ContactID, doc.LineItems[0].UnitAmount, doc.LineItems[0].TaxType], ['VESOPA-2026-12-14', 'C1', 9, 'OUTPUT2']);
  assert.deepStrictEqual([doc.CurrencyCode, doc.Url], ['GBP', 'https://backoffice.vesopaepos.com/accounting']);
  assert.ok(!('TaxAmount' in doc.LineItems[0]), 'tax amounts are left to Xero');
  const pays = x.calls.filter((cl) => /\/Payments$/.test(cl.url)).map((cl) => [cl.body.Payments[0].Account.Code, cl.body.Payments[0].Amount, cl.body.Payments[0].Invoice.InvoiceID]);
  assert.deepStrictEqual(pays, [['091', 6, 'INV1'], ['090', 3, 'INV1']]);
  ok('a day: one invoice, a payment per tender into the mapped accounts');

  const before = x.calls.length;
  [r] = await svc.sendAll(OFFICE, '2026-12-14', { by: 'test' });
  assert.strictEqual(x.calls.length, before, 'nothing changed, nothing sent');

  pool.db.sales.payments[1].amount_minor = 302; // 2p over: still sent, with a difference line
  [r] = await svc.sendAll(OFFICE, '2026-12-14', { by: 'test' });
  const after = x.calls.slice(before);
  assert.deepStrictEqual(after.filter((cl) => /\/Payments\/P/.test(cl.url)).map((cl) => [cl.url.split('/').pop(), cl.body.Status]), [['P1', 'DELETED'], ['P2', 'DELETED']]);
  const upd = after.find((cl) => /\/Invoices$/.test(cl.url));
  assert.deepStrictEqual([upd.method, upd.body.Invoices[0].InvoiceID], ['POST', 'INV1']);
  assert.ok(upd.body.Invoices[0].LineItems.some((l) => l.AccountCode === '260' && l.UnitAmount === 0.02));
  assert.strictEqual(r.status, 'sent');
  ok('resend: old payments removed, the same invoice updated, never a second');

  // ---- held ----
  pool.db.sales.payments[1].amount_minor = 900;
  [r] = await svc.sendAll(OFFICE, '2026-12-14', { by: 'test' });
  assert.strictEqual(r.status, 'held');
  assert.ok(/differ by 6\.00/.test(r.message));
  [r] = await svc.sendAll(OFFICE, '2026-12-14', { by: 'test', force: true });
  assert.strictEqual(r.status, 'sent');
  pool.db.sales.payments[1].amount_minor = 300;
  ok('a day that does not add up is held; force sends it');

  // ---- token refresh ----
  clock = new Date(clock.getTime() + 40 * 60 * 1000);
  const a = await svc.accessFor(OFFICE);
  assert.strictEqual(a.token, 'AT2');
  assert.strictEqual(unseal(pool.db.conns.get(OFFICE).refresh_enc), 'RT2', 'rotated refresh token stored');
  const [p1, p2] = await Promise.all([svc.accessFor(OFFICE), svc.accessFor(OFFICE)]);
  assert.deepStrictEqual([p1.token, p2.token, x.state.refreshes], ['AT2', 'AT2', 1]);
  ok('access token refreshed near its end, rotated refresh token kept, one refresh at a time');

  // ---- nightly ----
  pool.db.days.clear();
  pool.db.sales.day = '2026-12-14';
  clock = new Date('2026-12-15T03:00:00Z'); // 03:00 UK: too early
  let n = x.calls.length;
  await svc.tick();
  assert.strictEqual(x.calls.length, n);
  clock = new Date('2026-12-15T05:30:00Z');
  await svc.tick();
  const sent = [...pool.db.days.values()];
  assert.deepStrictEqual(sent.filter((d) => d.status === 'sent').map((d) => d.day), ['2026-12-14']);
  assert.strictEqual(sent.filter((d) => d.status === 'empty').length, 6, 'the other six catch-up days had no sales');
  n = x.calls.length;
  await svc.tick();
  assert.strictEqual(x.calls.length, n, 'once per day');
  ok('nightly: after 05:00 UK, yesterday once, a week caught up');

  // ---- expiry, rate limit, disconnect ----
  clock = new Date(clock.getTime() + 5 * 60 * 60 * 1000);
  x.state.failRefresh = true;
  await assert.rejects(svc.accessFor(OFFICE));
  assert.strictEqual(pool.db.conns.get(OFFICE).status, 'expired');
  x.state.failRefresh = false;
  pool.db.conns.get(OFFICE).status = 'connected';
  pool.db.conns.get(OFFICE).contact_id = null;
  x.state.rateLimitOnce = true;
  const id = await (async () => { const r2 = await svc.call(OFFICE, { path: '/api.xro/2.0/Contacts?where=x' }); return r2; })();
  assert.deepStrictEqual(id, { Contacts: [] });
  await svc.disconnect(OFFICE);
  assert.ok(x.calls.some((cl) => cl.method === 'DELETE' && cl.url.endsWith('/connections/conn-1')));
  assert.strictEqual(pool.db.conns.get(OFFICE).status, 'disconnected');
  const s = await svc.status(OFFICE);
  assert.strictEqual(s.connected, false);
  assert.ok(!JSON.stringify(s).includes('RT'), 'status never carries a token');
  ok('expired connection marked; 429 waited out; disconnect removes it at Xero');

  // ---- voided in Xero, then resent: a new invoice with its own number ----
  {
    const pool2 = fakePool(JSON.parse(JSON.stringify(SALES)));
    const x2 = fakeXero();
    const svc2 = createXero({ pool: pool2, fetchImpl: x2.fetchImpl, now: () => new Date('2026-12-15T06:00:00Z'), log: { warn() {} } });
    const u2 = new URL(await svc2.beginConnect(OFFICE, 'o', '/accounting'));
    await svc2.finishConnect(u2.searchParams.get('state'), 'CODE');
    pool2.db.maps.set(OFFICE, MAP);
    await svc2.sendAll(OFFICE, '2026-12-14', { by: 't' });
    const row = pool2.db.days.get(`${OFFICE}|0|2026-12-14`);
    Object.assign(row, { status: 'removed', doc_id: null, payment_ids: null, payload_hash: null });
    const from = x2.calls.length;
    const [again] = await svc2.sendAll(OFFICE, '2026-12-14', { by: 't' });
    const put = x2.calls.slice(from).find((cl) => /\/Invoices$/.test(cl.url));
    assert.deepStrictEqual([put.method, put.body.Invoices[0].InvoiceNumber, put.body.Invoices[0].InvoiceID], ['PUT', 'VESOPA-2026-12-14-2', undefined]);
    assert.strictEqual(x2.calls.slice(from).filter((cl) => /\/Payments\/P/.test(cl.url)).length, 0, 'no old payments to remove');
    assert.strictEqual(again.status, 'sent');
  }
  ok('voided in Xero then resent: a new invoice, numbered -2');

  // ---- certification: several organisations, archived contact, disconnected in Xero ----
  {
    const pool3 = fakePool(JSON.parse(JSON.stringify(SALES)));
    const x3 = fakeXero();
    x3.state.multi = true;
    const svc3 = createXero({ pool: pool3, fetchImpl: x3.fetchImpl, now: () => new Date('2026-12-15T06:00:00Z'), log: { warn() {} } });
    const u3 = new URL(await svc3.beginConnect(OFFICE, 'o', '/accounting'));
    const r3 = await svc3.finishConnect(u3.searchParams.get('state'), 'CODE');
    assert.strictEqual(r3.choose, true, 'two organisations: the person chooses');
    assert.strictEqual((await svc3.status(OFFICE)).tenants.length, 2);
    await svc3.chooseTenant(OFFICE, 'T1');
    assert.ok(x3.calls.some((cl) => cl.method === 'DELETE' && cl.url.endsWith('/connections/conn-2')), 'the unused organisation is disconnected');
    assert.ok(!x3.calls.some((cl) => cl.method === 'DELETE' && cl.url.endsWith('/connections/conn-1')));
    const st3 = await svc3.status(OFFICE);
    assert.deepStrictEqual([st3.organisation, st3.tenants.length, st3.base_currency], ['The Kitchen Ltd', 1, 'GBP']);
    await assert.rejects(svc3.chooseTenant(OFFICE, 'T9'), /Not one of/);

    pool3.db.maps.set(OFFICE, MAP);
    pool3.db.conns.get(OFFICE).contact_id = 'C1';
    x3.state.archived = true;
    const [d3] = await svc3.sendAll(OFFICE, '2026-12-14', { by: 't' });
    assert.strictEqual(d3.status, 'sent');
    assert.ok(x3.calls.some((cl) => cl.method === 'POST' && cl.url.endsWith('/Contacts/C1') && cl.body.Contacts[0].ContactStatus === 'ACTIVE'), 'archived contact made active, not used archived');

    x3.state.revoked = true;
    const [d4] = await svc3.sendAll(OFFICE, '2026-12-13', { by: 't', force: true });
    assert.strictEqual(d4.status, 'empty');
    pool3.db.sales.day = '2026-12-13';
    const [d5] = await svc3.sendAll(OFFICE, '2026-12-13', { by: 't' });
    assert.strictEqual(d5.status, 'failed');
    const st5 = await svc3.status(OFFICE);
    assert.deepStrictEqual([st5.connected, st5.status], [false, 'expired']);
    assert.ok(/no longer connected to The Kitchen Ltd/.test(st5.last_error), st5.last_error);
  }
  ok('certification: one organisation kept and the rest disconnected; never an archived contact; a disconnect in Xero asks to reconnect');

  // ---- no default is assumed ----
  {
    const { buildDay } = require('../src/xero_summary');
    const b = buildDay({ orders: [{ id: 'A', service_minor: 100 }], lines: [], payments: [{ order_id: 'A', method: 'cash', amount_minor: 100 }], refunds: [] },
      { sales_default: '200', tender: { cash: '090' } });
    assert.ok(b.problems.some((p) => /outside VAT/.test(p)));
  }
  ok('no tax rate is assumed for money outside VAT');

  // ---- a Xero "Web app" (client secret) instead of PKCE ----
  {
    process.env.XERO_CLIENT_SECRET = 'shh';
    const u = new URL(client.authorizeUrl({ state: 's', challenge: 'c' }));
    assert.strictEqual(u.searchParams.get('code_challenge'), null, 'no PKCE with a secret');
    let seen;
    await client.exchangeCode('CODE', 'verifier', async (_url, opt) => { seen = opt; return { ok: true, status: 200, json: async () => ({ access_token: 'a' }) }; });
    assert.strictEqual(seen.headers.Authorization, `Basic ${Buffer.from('TESTCLIENT:shh').toString('base64')}`);
    assert.ok(!/client_id|code_verifier/.test(seen.body), 'secret in the header, no verifier');
    delete process.env.XERO_CLIENT_SECRET;
    assert.ok(new URL(client.authorizeUrl({ state: 's', challenge: 'c' })).searchParams.get('code_challenge'));
  }
  ok('a Web app authenticates with its secret (Basic), a PKCE app with the verifier');

  // ---- cleaning ----
  assert.strictEqual(safeReturn('https://evil.test/'), '/accounting');
  assert.strictEqual(safeReturn('//evil.test'), '/accounting');
  assert.strictEqual(safeReturn('/v2/#accounting'), '/v2/#accounting');
  assert.deepStrictEqual(cleanMapping({ sales_default: ' 200 ', service: '<script>', tender: { 'Gift Card': '815', Cash: '' }, tax: { 20: 'OUTPUT2', x: 'BAD', '5.0': 'rroutput' }, no_vat_tax: 'NONE' }),
    { sales_default: '200', tender: { gift_card: '815' }, tax: { '20': 'OUTPUT2' }, no_vat_tax: 'NONE' });
  ok('return paths stay on the site; mappings cleaned');

  console.log(`\n${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
