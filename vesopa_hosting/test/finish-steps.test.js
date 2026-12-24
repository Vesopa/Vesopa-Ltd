/**
 * The last step of a panel action must not turn finished work into a 500.
 *
 *     node --test test/finish-steps.test.js
 *
 * 2026-12-22: creating a mailbox made the mailbox and then answered HTTP 500,
 * every time, because the welcome email's template used a `req` it did not
 * have. The same slip sat in the file manager's error answer; saving a coupon
 * always failed on a column count; and attaching a domain to a plan asked Let's
 * Encrypt for two certificates in a row for a name that already had one.
 *
 * The real routes run here against fakes for the database, the node and the
 * mail server. Nothing leaves this process.
 */

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('path');
const http = require('node:http');

const SRC = path.join(__dirname, '..', 'src');

/** Put a fake in the place of one of our own modules, before anything loads it. */
function fake(file, exports) {
  const id = require.resolve(path.join(SRC, file));
  require.cache[id] = { id, filename: id, loaded: true, exports };
  return exports;
}

// ---- fakes -----------------------------------------------------------------

const node = {
  calls: [], domains: [], accounts: new Set(), refuse: null, cert: null,
};
const mail = { sent: [], fail: false };
const queries = [];
let rows = () => [];

const call = (name) => { node.calls.push(name); };
const refusal = (code, message) => Object.assign(new Error(message), { code });

fake('db.js', {
  query: async (sql, args = []) => { queries.push({ sql, args }); return rows(sql, args) || []; },
  one: async (sql, args = []) => (rows(sql, args) || [])[0] || null,
  logActivity: async (entry) => { queries.push({ log: entry }); },
  settings: async () => ({}),
});

fake('integrations/hestia.js', {
  isLive: () => true,
  listMailDomains: async () => { call('listMailDomains'); return node.domains; },
  addMailDomain: async () => { call('addMailDomain'); },
  removeWebmailAlias: async () => { call('removeWebmailAlias'); },
  addMailAccount: async ({ domain, account }) => {
    call('addMailAccount');
    if (node.refuse) throw node.refuse;
    const address = `${account}@${domain}`;
    if (node.accounts.has(address)) throw refusal(4, 'That object already exists.');
    node.accounts.add(address);
  },
  addDnsDomain: async () => { call('addDnsDomain'); },
  webDomainExists: async () => true,
  webDomainCert: async () => node.cert,
  enableSSL: async () => { call('enableSSL'); node.cert = goodCert(89); },
  userStats: async () => null,
});

const realMailer = require(path.join(SRC, 'mailer.js'));
fake('mailer.js', {
  ...realMailer,
  sendMail: async (message) => { mail.sent.push(message); return !mail.fail; },
});

const goodCert = (days) => ({
  ok: true, valid: true, self_signed: false, days_left: days, expires_at: new Date(Date.now() + days * 864e5),
});

const realNameservers = require(path.join(SRC, 'nameservers.js'));
fake('nameservers.js', {
  ...realNameservers,
  check: async () => ({ matched: true, nameservers: ['ns1.vesopa.com'], extras: [], error: '' }),
  servedByUs: async () => ({ reachable: true, served: true }),
  pointsAtUs: async () => ({ pointed: true, addresses: ['203.0.113.10'] }),
  mxPointsAtUs: async () => ({ pointed: true, exclusive: true, exchangers: [], others: [] }),
});

class FileError extends Error {}
fake('files.js', {
  FileError,
  accountFor: async () => 'u1',
  call: async () => { throw new TypeError('something unexpected'); },
});

// ---- a panel to talk to ----------------------------------------------------

const express = require('express');
const cookieParser = require('cookie-parser');
const i18n = require('../src/i18n');

const customer = { id: 7, email: 'customer@example.test', hestia_user: 'u1' };

async function withPanel(mount, router, run, locale = 'en') {
  const app = express();
  app.use(express.urlencoded({ extended: false }));
  app.use(cookieParser());
  app.use((req, res, next) => {
    req.customer = customer;
    req.admin = { id: 1, email: 'staff@example.test', role: 'owner' };
    req.t = i18n.forLocale(locale).t;
    next();
  });
  app.use(mount, router);
  const thrown = [];
  app.use((err, req, res, _next) => { thrown.push(err); res.status(500).type('html').send('<p>error page</p>'); });
  const server = http.createServer(app);
  await new Promise((done) => { server.listen(0, '127.0.0.1', done); });
  try {
    return await run(`http://127.0.0.1:${server.address().port}`, thrown);
  } finally {
    server.closeAllConnections();
    await new Promise((done) => { server.close(done); });
  }
}

async function post(url, fields) {
  const res = await fetch(url, {
    method: 'POST',
    redirect: 'manual',
    headers: { cookie: 'vh_csrf=token', 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ _csrf: 'token', ...fields }),
  });
  const cookie = res.headers.getSetCookie().find((c) => c.startsWith('vh_flash='));
  const flash = cookie
    ? JSON.parse(Buffer.from(cookie.split(';')[0].slice('vh_flash='.length), 'base64url').toString('utf8'))
    : null;
  return { status: res.status, location: res.headers.get('location'), flash, body: await res.text() };
}

const created = () => queries.filter((q) => q.log && q.log.action === 'mailbox.created');

function resetMail(domains = [{ domain: 'example.test', accounts: 1, webmail: '' }]) {
  Object.assign(node, { calls: [], domains, accounts: new Set(), refuse: null });
  Object.assign(mail, { sent: [], fail: false });
  queries.length = 0;
  rows = (sql) => {
    if (/FROM services s JOIN plans/.test(sql)) return [{ id: 1, plan_name: 'Starter', mailboxes: 25 }];
    if (/FROM domains d/.test(sql)) return [{ domain: 'example.test', verify_method: 'ns', mail_enabled: 1 }];
    return [];
  };
}

const newMailbox = { account: 'hello', password: 'correct-horse-42' };
const mailRouter = require('../src/routes/panel-mail');

// ---- creating a mailbox ----------------------------------------------------

for (const locale of ['en', 'bn']) {
  test(`creating a mailbox ends on "ready", with both welcome emails sent (${locale})`, async () => {
    resetMail();
    await withPanel('/panel/mail', mailRouter, async (base, thrown) => {
      const res = await post(`${base}/panel/mail/example.test/create`, newMailbox);
      assert.deepEqual(thrown.map((e) => e.message), []);
      assert.equal(res.status, 302);
      assert.equal(res.location, '/panel/mail?domain=example.test');
      assert.equal(res.flash.kind, 'ok');
      assert.match(res.flash.message, /^hello@example\.test is ready\./);
    }, locale);
    assert.ok(node.accounts.has('hello@example.test'));
    assert.deepEqual(mail.sent.map((m) => m.to).sort(), ['customer@example.test', 'hello@example.test']);
    const title = i18n.forLocale(locale).t('Your new mailbox');
    mail.sent.forEach((m) => assert.ok(m.html.includes(title)));
    assert.equal(created().length, 1);
  });
}

test('a welcome email that cannot be sent does not undo the mailbox', async () => {
  resetMail();
  mail.fail = true;
  await withPanel('/panel/mail', mailRouter, async (base) => {
    const res = await post(`${base}/panel/mail/example.test/create`, newMailbox);
    assert.equal(res.status, 302);
    assert.equal(res.flash.kind, 'ok');
    assert.match(res.flash.message, /is ready\. Setup instructions are on this page\.$/);
  });
  assert.match(created()[0].log.detail, /welcome not delivered/);
});

test('pressing Create twice makes one mailbox and says it already exists', async () => {
  resetMail();
  await withPanel('/panel/mail', mailRouter, async (base) => {
    await post(`${base}/panel/mail/example.test/create`, newMailbox);
    const again = await post(`${base}/panel/mail/example.test/create`, newMailbox);
    assert.equal(again.status, 302);
    assert.equal(again.flash.kind, 'warn');
    assert.match(again.flash.message, /^hello@example\.test already exists, so nothing was changed\./);
  });
  assert.equal(node.accounts.size, 1);
  assert.equal(mail.sent.length, 2);
  assert.equal(created().length, 1);
});

test('a real refusal from the node is still reported as one', async () => {
  resetMail();
  node.refuse = refusal(8, 'The package limit was reached.');
  await withPanel('/panel/mail', mailRouter, async (base) => {
    const res = await post(`${base}/panel/mail/example.test/create`, newMailbox);
    assert.equal(res.flash.kind, 'error');
    assert.match(res.flash.message, /The package limit was reached/);
  });
  assert.equal(mail.sent.length, 0);
  assert.equal(created().length, 0);
});

test('a domain the node already has is not set up again for every mailbox', async () => {
  resetMail();
  await withPanel('/panel/mail', mailRouter, (base) => post(`${base}/panel/mail/example.test/create`, newMailbox));
  assert.deepEqual(node.calls, ['listMailDomains', 'addMailAccount']);
});

test('a domain the node does not have yet is set up first, without its webmail vhost', async () => {
  resetMail([]);
  await withPanel('/panel/mail', mailRouter, (base) => post(`${base}/panel/mail/example.test/create`, newMailbox));
  assert.deepEqual(node.calls, ['listMailDomains', 'addMailDomain', 'removeWebmailAlias', 'addMailAccount']);
});

test('a webmail vhost still on the domain is taken off', async () => {
  resetMail([{ domain: 'example.test', accounts: 0, webmail: 'roundcube' }]);
  await withPanel('/panel/mail', mailRouter, (base) => post(`${base}/panel/mail/example.test/create`, newMailbox));
  assert.deepEqual(node.calls, ['listMailDomains', 'removeWebmailAlias', 'addMailAccount']);
});

// ---- the file manager's error answer ---------------------------------------

test('an unexpected file manager error answers JSON, not the error page', async () => {
  await withPanel('/panel/files', require('../src/routes/panel-files'), async (base, thrown) => {
    const res = await fetch(`${base}/panel/files/api/list?path=web`);
    assert.deepEqual(thrown.map((e) => e.message), []);
    assert.equal(res.status, 500);
    assert.deepEqual(await res.json(), { ok: false, error: 'Something went wrong. Please try again.' });
  });
});

// ---- saving a coupon -------------------------------------------------------

test('the coupon INSERT gives a value for every column it names', () => {
  // The admin router's own guards need a staff session, so the statement is
  // read from the source: columns, values and bound parameters must agree.
  const source = require('node:fs').readFileSync(path.join(SRC, 'routes', 'admin.js'), 'utf8');
  const m = source.match(/INSERT INTO coupons\s*\(([^)]*)\)\s*VALUES \(([^)]*)\)/);
  const columns = m[1].split(',').map((c) => c.trim());
  const values = m[2].split(',').map((v) => v.trim());
  assert.equal(values.length, columns.length);
  assert.equal(values[columns.indexOf('active')], '1');
  assert.equal(values.filter((v) => v === '?').length, columns.length - 1);
});

// ---- attaching a domain ----------------------------------------------------

const linking = require('../src/domain-linking');
const hosted = {
  id: 3, customer_id: 7, domain: 'example.test', source: 'external', status: 'active', ns_verified_at: new Date(),
};

async function rebuildWith(cert) {
  node.calls = [];
  node.cert = cert;
  queries.length = 0;
  rows = (sql) => (/FROM domains WHERE id/.test(sql) ? [hosted] : []);
  const result = await linking.rebuild(hosted, customer);
  return { result, issued: node.calls.filter((c) => c === 'enableSSL').length };
}

test('a domain with a good certificate is attached without requesting another', async () => {
  const { result, issued } = await rebuildWith(goodCert(80));
  assert.equal(issued, 0);
  assert.equal(result.ok, true);
  assert.equal(result.built.ssl, true);
  assert.equal(result.verdict.pointed.ssl, true);
});

test('a domain with no certificate, or an unusable one, requests exactly one', async () => {
  const none = { ok: true, expires_at: null, days_left: null, valid: false };
  const unknown = { ok: false, error: 'node unreachable' };
  for (const cert of [none, unknown, goodCert(5), goodCert(-3), { ...goodCert(80), self_signed: true }]) {
    const { result, issued } = await rebuildWith(cert);
    assert.equal(issued, 1);
    assert.equal(result.built.ssl, true);
  }
});
