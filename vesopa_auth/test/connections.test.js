/**
 * Services a venue has connected, such as Xero, on /account/apps: what the
 * back office may tell us (POST /api/app/venue-connections), and that nobody
 * ever sees a venue that is not theirs. src/connections.js.
 *
 * Who sees what is decided in SQL, so this wants a real MariaDB, and an empty
 * database it may drop:
 *
 *     AUTH_TEST_DB=vesopa_auth_test DB_HOST=127.0.0.1 DB_USER=root node --test test/connections.test.js
 *
 * Without AUTH_TEST_DB only what needs no database is checked.
 */

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const NAME = process.env.AUTH_TEST_DB || '';
const needsDb = { skip: NAME ? false : 'AUTH_TEST_DB is not set' };
if (NAME && !/test/.test(NAME)) throw new Error('AUTH_TEST_DB is dropped and made again: its name must say test');
if (NAME) process.env.DB_NAME = NAME;
process.env.ACTIVITY_LOG_DIR ||= path.join(require('node:os').tmpdir(), 'vesopa-auth-test-activity');

const root = path.join(__dirname, '..');
const connections = require('../src/connections');
const db = require('../src/db');

const PAGE = 'https://backoffice.example.com/accounting';
let base; let server; let bo; let other; let plain; let people;

function sql(input, database = NAME) {
  return execFileSync('mysql', ['-h', process.env.DB_HOST || '127.0.0.1', '-u', process.env.DB_USER || 'root',
    ...(process.env.DB_PASSWORD ? [`-p${process.env.DB_PASSWORD}`] : []), ...(database ? [database] : [])], { input });
}

/** An application with a secret, signing people in on its own site. */
async function application(slug, { site = 'https://backoffice.example.com', firstParty = 1 } = {}) {
  const clientId = crypto.randomBytes(16).toString('hex');
  const made = await db.execute(
    `INSERT INTO applications (organisation_id, client_id, name, slug, client_type, is_first_party)
     VALUES (1, ?, ?, ?, 'web', ?)`, [clientId, slug, slug, firstParty],
  );
  await db.execute("INSERT INTO application_redirect_uris (application_id, uri, kind) VALUES (?, ?, 'login')", [made.insertId, `${site}/auth/callback`]);
  const { secret } = await require('../src/portal').mintSecret(made.insertId, 'test', null);
  return { id: made.insertId, clientId, secret };
}

async function person(email, { verified = true, recovery = '', revoked = '' } = {}) {
  const made = await db.execute('INSERT INTO users (public_id, display_name, webauthn_handle) VALUES (?, ?, ?)',
    [require('../src/crypto').newId(), email, crypto.randomBytes(32)]);
  const add = (address, extra) => db.execute(
    `INSERT INTO user_identities (user_id, type, identifier, identifier_norm, verified_at, is_recovery, revoked_at)
     VALUES (?, 'email', ?, ?, ${extra.verified ? 'NOW()' : 'NULL'}, ?, ${extra.revoked ? 'NOW()' : 'NULL'})`,
    [made.insertId, address, address, extra.recovery ? 1 : 0],
  );
  await add(email, { verified });
  if (recovery) await add(recovery, { verified: true, recovery: true });
  if (revoked) await add(revoked, { verified: true, revoked: true });
  return made.insertId;
}

async function send(body, app = bo, { raw } = {}) {
  const res = await fetch(`${base}/api/app/venue-connections`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      ...(app ? { authorization: `Basic ${Buffer.from(`${app.clientId}:${app.secret}`).toString('base64')}` } : {}),
    },
    body: raw ?? JSON.stringify(body),
  });
  return { status: res.status, body: await res.json().catch(() => ({})) };
}
const xero = (more) => ({ service: 'xero', state: 'connected', manage_url: PAGE, people: [], ...more });
const count = async () => Number((await db.one('SELECT COUNT(*) AS n FROM venue_connections')).n);

before(async () => {
  if (!NAME) return;
  sql(`DROP DATABASE IF EXISTS \`${NAME}\`; CREATE DATABASE \`${NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci`, '');
  for (const f of ['schema.sql', 'schema_002_runtime.sql', 'schema_004_portal.sql']) sql(fs.readFileSync(path.join(root, 'schema', f)));
  await db.execute("INSERT INTO users (id, public_id, display_name, webauthn_handle) VALUES (1, 'OWNER', 'Owner', 'x')");
  await db.execute("INSERT INTO organisations (id, public_id, name, slug, owner_user_id) VALUES (1, 'ORG', 'Vesopa', 'vesopa', 1)");
  bo = await application('vesopa-backoffice');
  other = await application('vesopa-admin-console');
  plain = await application('somebody-else', { firstParty: 0 });
  people = {
    ana: await person('ana@one.example'),
    ben: await person('ben@two.example', { recovery: 'ana.home@one.example', revoked: 'old@one.example' }),
    unproved: await person('cat@one.example', { verified: false }),
  };
  server = require('../src/server').app.listen(0, '127.0.0.1');
  await new Promise((done) => { server.once('listening', done); });
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  if (server) { server.closeAllConnections(); server.close(); }
  await db.close();
  setTimeout(() => process.exit(), 200).unref();
});

test('the schema file makes the same tables as the first use does', () => {
  const flat = (s) => s.replace(/\s+/g, ' ').trim();
  const file = flat(fs.readFileSync(path.join(root, 'schema', 'schema_032_venue_connections.sql'), 'utf8').replace(/^--.*$/gm, ''));
  for (const table of connections.TABLES) assert.ok(file.includes(`${flat(table)};`), flat(table).slice(0, 60));
  assert.doesNotMatch(connections.TABLES.join(), /token|secret|refresh|access_/i, 'nowhere to keep a token');
});

test('only the back office may send, with its secret', needsDb, async () => {
  const one = { connections: [xero({ venue_email: 'office@one.example' })] };
  assert.equal((await send(one, null)).status, 401, 'no client');
  assert.equal((await send(null, null, { raw: '' })).status, 401, 'nothing at all');
  assert.equal((await send(one, { ...bo, secret: 'wrong' })).status, 401, 'wrong secret');
  assert.equal((await send(one, { ...bo, clientId: 'f'.repeat(32) })).status, 401, 'no such client');
  assert.equal((await send(one, other)).status, 403, 'another of our own applications');
  assert.equal((await send(one, plain)).status, 403, 'a third party');
  await connections.forUser(people.ana); // makes the tables
  assert.equal(await count(), 0);
});

test('each person sees their own venue and nobody else its', needsDb, async () => {
  const sent = await send({ connections: [
    xero({ venue_email: 'office@one.example', venue_name: 'One', account_name: 'One Ltd', people: ['Ana@One.example', 'cat@one.example', 'ana.home@one.example', 'old@one.example'] }),
    xero({ venue_email: 'office@two.example', venue_name: 'Two', account_name: 'Two Ltd', people: ['ben@two.example'] }),
  ] });
  assert.deepEqual(sent, { status: 200, body: { saved: 2, removed: 0 } }, 'and nothing about who has an account');

  const seen = async (who) => (await connections.forUser(people[who])).map((c) => `${c.name} ${c.venue_name} ${c.account_name} ${c.state}`);
  assert.deepEqual(await seen('ana'), ['Xero One One Ltd connected']);
  // Ben's recovery address, and one he no longer has, are on One's list.
  assert.deepEqual(await seen('ben'), ['Xero Two Two Ltd connected']);
  assert.deepEqual(await seen('unproved'), [], 'an address nobody proved shows nothing');
});

test('told again: changed in place, people taken off the list see it no more', needsDb, async () => {
  await send({ connections: [xero({ venue_email: 'office@one.example', venue_name: 'One', account_name: 'One Ltd', state: 'reconnect', people: ['ben@two.example'] })] });
  assert.equal(await count(), 2);
  assert.deepEqual(await connections.forUser(people.ana), []);
  assert.deepEqual((await connections.forUser(people.ben)).map((c) => c.state), ['reconnect', 'connected']);
});

test('disconnected: the entry goes, and only that venue', needsDb, async () => {
  const gone = { connections: [{ service: 'xero', venue_email: 'office@one.example', state: 'none' }] };
  assert.deepEqual((await send(gone)).body, { saved: 0, removed: 1 });
  assert.deepEqual((await send(gone)).body, { saved: 0, removed: 0 }, 'again is no trouble');
  assert.deepEqual((await connections.forUser(people.ben)).map((c) => c.venue_name), ['Two']);
  const [people1] = await db.query("SELECT COUNT(*) AS n FROM venue_connection_people");
  assert.equal(Number(people1.n), 1, "the list of who could see it goes with it");
  const told = await db.query("SELECT detail FROM audit_log WHERE action = 'venue_connection.changed' ORDER BY id");
  assert.equal(told.length, 4, 'two new, one that changed, one gone; not every repeat');
});

test('hostile and oversized input is refused whole', needsDb, async () => {
  const was = await count();
  const good = xero({ venue_email: 'office@three.example' });
  const bad = {
    'no list': {},
    'not a list': { connections: 'xero' },
    'an empty list': { connections: [] },
    'too many': { connections: Array(51).fill(good) },
    nothing: { connections: [null] },
    'a service we do not know': { connections: [good, { ...good, service: 'xero\' OR 1=1 --' }] },
    "one of JavaScript's own names": { connections: [good, { ...good, service: '__proto__' }] },
    'a list for a service': { connections: [good, { ...good, service: ['xero'] }] },
    'a venue that is no address': { connections: [good, { ...good, venue_email: '<script>@x' }] },
    'an address as an object': { connections: [good, { ...good, venue_email: { toString: 'x' } }] },
    'a state we do not have': { connections: [good, { ...good, state: 'hacked' }] },
    'no page': { connections: [good, { ...good, manage_url: undefined }] },
    'a script for a page': { connections: [good, { ...good, manage_url: 'javascript:alert(1)' }] },
    "somebody else's site": { connections: [good, { ...good, manage_url: 'https://backoffice.example.com.evil.test/accounting' }] },
    'a site behind a name': { connections: [good, { ...good, manage_url: 'https://me@backoffice.example.com/' }] },
    'http for https': { connections: [good, { ...good, manage_url: PAGE.replace('https', 'http') }] },
    'people as text': { connections: [good, { ...good, people: 'ana@one.example' }] },
    'too many people': { connections: [good, { ...good, people: Array(101).fill('a@b.example') }] },
  };
  for (const [what, body] of Object.entries(bad)) {
    // eslint-disable-next-line no-await-in-loop
    const res = await send(body);
    assert.equal(res.status, 400, `${what}: ${res.status} ${JSON.stringify(res.body)}`);
  }
  const huge = await send({ connections: [{ ...good, venue_name: 'x'.repeat(40000) }] });
  assert.ok(huge.status >= 400 && !huge.body.saved, 'more than 32 KB is never read');
  assert.equal(await count(), was, 'a good one beside a bad one is not kept either');
});

test('names are kept as one plain line, no longer than they may be; odd people are left out', needsDb, async () => {
  await send({ connections: [xero({
    venue_email: 'office@three.example', venue_name: `  Three\u0000\n\u202eCafe ${'x'.repeat(300)}`, account_name: { a: 1 },
    access_token: 'never', refresh_token: 'never', people: ['ana@one.example', 'ANA@one.example', 'not an address', null, { a: 1 }, ['ana@one.example']],
  })] });
  const [c] = await connections.forUser(people.ana);
  assert.match(c.venue_name, /^Three Cafe x+$/);
  assert.equal(c.venue_name.length, 120);
  assert.equal(c.account_name, '');
  assert.ok(!JSON.stringify(await db.query('SELECT * FROM venue_connections')).includes('never'), 'a token sent by mistake is not kept');
});

test('/account/apps shows Xero to the person whose venue it is, and to nobody else', needsDb, async () => {
  await send({ connections: [xero({ venue_email: 'office@three.example', venue_name: 'Three <b>Cafe</b>', account_name: 'Three Ltd', people: ['ana@one.example'] })] });
  const page = async (who) => {
    const { token } = await require('../src/sessions').create({ userId: people[who], amr: ['pwd'] });
    const res = await fetch(`${base}/account/apps`, { headers: { cookie: `vesopa_sid=${token}` } });
    assert.equal(res.status, 200);
    return res.text();
  };
  const ana = await page('ana');
  assert.match(ana, /Connected services/);
  // Its own logo when we have it (public/brand/services/README.md), else the letter.
  const logo = require('fs').existsSync(require('path').join(__dirname, '..', 'public', 'brand', 'services', 'xero.svg'));
  assert.equal(/src="\/brand\/services\/xero\.svg"/.test(ana), logo);
  assert.match(ana, /Xero/);
  assert.match(ana, /Three &lt;b&gt;Cafe&lt;\/b&gt;/);
  assert.match(ana, /Xero organisation: Three Ltd/);
  assert.match(ana, /href="https:\/\/backoffice\.example\.com\/accounting"[^>]*>Manage in the back office/);
  const ben = await page('ben');
  assert.doesNotMatch(ben, /Three Ltd|Three &lt;/);
  assert.match(ben, /Two Ltd/);
  assert.doesNotMatch(await page('unproved'), /Connected services|Xero/);
});
