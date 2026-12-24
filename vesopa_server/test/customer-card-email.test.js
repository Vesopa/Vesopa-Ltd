/**
 * A customer's card by email from Vesopa Go: to the venue's own address for
 * them and no other, once a minute, and only the cards the venue has on.
 */
const assert = require('assert');
const { test } = require('node:test');
const { sendCardRoute, cardEmail } = require('../src/customer_card_email');

const LABELS = { loyalty: 'Loyalty Card', customer: 'Membership Card' };

function rig({ customers = [{ id: 'c1', name: 'Rhys Morgan', email: 'rhys@example.com', office: 'a@x.test' }], brand = { enabled: 1, loyalty_enabled: 1, customer_enabled: 0, hex_background: '#0B0E0A' }, mail = true } = {}) {
  const sent = [];
  const clock = { t: 1_000_000 };
  const pool = {
    async query(sql, p) {
      if (/FROM epos_customers/.test(sql)) return [customers.filter((c) => c.id === p[0] && c.office === p[1])];
      if (/FROM offices/.test(sql)) return [[{ name: 'The Vesopa <Kitchen>' }]];
      throw new Error(sql);
    },
  };
  const route = sendCardRoute({
    pool, labels: LABELS, now: () => clock.t,
    readBrand: async () => brand,
    loadSubject: async (o, kind, id) => ({ id }),
    shortLink: (o, kind, id) => `https://x.test/wallet/s/${kind}-${id}`,
    sendMail: async (m) => { sent.push(m); if (mail instanceof Error) throw mail; return mail; },
  });
  const ask = async (id = 'c1', office = 'a@x.test', body = {}) => {
    const out = { status: 200 };
    const res = { status(s) { out.status = s; return res; }, json(b) { out.body = b; return res; } };
    await route({ params: { id }, office, terminal: { terminal: 't1' }, body }, res, (e) => { throw e; });
    return out;
  };
  return { ask, sent, clock };
}

test('goes to the address the venue has, whatever the till sends', async () => {
  const { ask, sent } = rig();
  const r = await ask('c1', 'a@x.test', { email: 'thief@example.com' });
  assert.deepStrictEqual([r.status, r.body], [200, { sent: true }]);
  assert.strictEqual(sent[0].to, 'rhys@example.com');
  assert.match(sent[0].html, /https:\/\/x\.test\/wallet\/c\/loyalty-c1/);
  assert.doesNotMatch(sent[0].html, /membership card|<Kitchen>/i, 'only the cards that are on, and the name is escaped');
  assert.match(sent[0].text, /Hello Rhys/);
});

test("another venue's customer is not found", async () => {
  const { ask, sent } = rig();
  assert.strictEqual((await ask('c1', 'b@y.test')).status, 404);
  assert.strictEqual(sent.length, 0);
});

test('no email, no cards switched on, wallet off: said plainly', async () => {
  assert.match((await rig({ customers: [{ id: 'c1', name: 'R', email: '', office: 'a@x.test' }] }).ask()).body.error, /no email address/);
  assert.strictEqual((await rig({ brand: { enabled: 1 } }).ask()).status, 409);
  assert.strictEqual((await rig({ brand: { enabled: 0, loyalty_enabled: 1 } }).ask()).status, 409);
});

test('once a minute for one customer; a failed email can be tried again', async () => {
  const { ask, sent, clock } = rig();
  await ask();
  assert.strictEqual((await ask()).status, 429);
  clock.t += 60_000;
  assert.strictEqual((await ask()).status, 200);
  assert.strictEqual(sent.length, 2);
  const down = rig({ mail: new Error('smtp') });
  assert.strictEqual((await down.ask()).status, 503);
  assert.strictEqual((await down.ask()).status, 503, 'not 429');
});

test('sixty an hour from one device', async () => {
  const customers = Array.from({ length: 70 }, (_, i) => ({ id: `c${i}`, name: 'A', email: `a${i}@example.com`, office: 'a@x.test' }));
  const { ask, sent } = rig({ customers });
  const got = [];
  for (const c of customers) got.push((await ask(c.id)).status);
  assert.strictEqual(sent.length, 60);
  assert.ok(got.slice(60).every((s) => s === 429));
});

test('both cards, a pale colour with dark letters', () => {
  const m = cardEmail({ venue: 'Club', colour: '#F2EFE6', name: '', cards: [{ label: 'Loyalty Card', url: 'https://a' }, { label: 'Membership Card', url: 'https://b' }] });
  assert.match(m.html, /background:#F2EFE6;color:#111111/);
  assert.match(m.text, /Loyalty Card: https:\/\/a\nMembership Card: https:\/\/b/);
});
