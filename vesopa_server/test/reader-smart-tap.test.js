'use strict';

// A member's card in Google Wallet on a Vesopa Reader (src/reader_smart_tap.js), against the
// simulated Wallet phone Vesopa Go is tested with (vesopa_go/tool/smarttap/wallet_sim.js).

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const http = require('node:http');
const path = require('node:path');
const readline = require('node:readline');
const { spawn } = require('node:child_process');
const express = require('express');
const jwt = require('jsonwebtoken');
const { WebSocket } = require('ws');

const { smartTaps, parse, message, rec, SESSION_MS } = require('../src/reader_smart_tap');
const { vesopaReaderRoutes } = require('../src/vesopa_reader');

const SIM = path.join(__dirname, '..', '..', 'vesopa_go', 'tool', 'smarttap', 'wallet_sim.js');
const MEMBER = '11111111-2222-3333-4444-555555555555';
const pair = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const env = { GOOGLE_SMART_TAP_KEY: pair.privateKey.export({ type: 'pkcs8', format: 'pem' }), GOOGLE_SMART_TAP_KEY_VERSION: '2', GOOGLE_SMART_TAP_COLLECTOR_ID: '55414480' };
const spki = (key) => key.export({ format: 'der', type: 'spki' }).toString('base64');

/** The simulated phone: say(hex APDU) -> hex answer with its status word. */
function phone(value, { type = 'gr', split = '', key = pair.publicKey, version = '2' } = {}) {
  const p = spawn(process.execPath, [SIM, spki(key), '55414480', version, value, type, split], { stdio: ['pipe', 'pipe', 'inherit'] });
  const lines = readline.createInterface({ input: p.stdout })[Symbol.asyncIterator]();
  return {
    async say(hex) { p.stdin.write(`${hex}\n`); return (await lines.next()).value; },
    close() { p.kill(); },
  };
}

/** What the firmware does with a phone on the reader (smart_tap.h): the credential's value, or the status word. */
async function tap(ph, start) {
  const select = await ph.say('00A4040009A000000476D000011100');
  assert.ok(select.endsWith('9000'));
  const go = await start('a1b2c3d4', select.slice(0, -4));
  if (go.error) return go;
  const neg = await ph.say(go.neg);
  if (!neg.endsWith('9000')) return { sw: neg.slice(-4) };
  const get = Buffer.from(go.get, 'hex');
  const nrs = parse(Buffer.from(neg.slice(0, -4), 'hex')).find((r) => r.name === 'nrs');
  get[go.seq] = parse(nrs.payload).find((r) => r.name === 'ses').payload[8] + 1;
  let data = '';
  let a = await ph.say(get.toString('hex'));
  while (a.endsWith('9100')) { data += a.slice(0, -4); a = await ph.say('90C0000000'); }
  if (!a.endsWith('9000')) return { sw: a.slice(-4) };
  return { value: `a1b2c3d4.${neg.slice(0, -4)}.${data}${a.slice(0, -4)}` };
}

test('NDEF: nested, long, and cut short', () => {
  const inner = message(rec('a', Buffer.from('x')), rec('bb', Buffer.alloc(300, 7)));
  const [a, b] = parse(inner);
  assert.deepEqual([a.name, a.payload.toString(), b.name, b.payload.length], ['a', 'x', 'bb', 300]);
  assert.throws(() => parse(inner.subarray(0, 40)), /cut short/);
  assert.throws(() => parse(Buffer.from([0xd4])), /cut short/);
});

test('a tap names the member: Generic and Loyalty passes, in one part and in two, whatever the keys', async () => {
  const t = smartTaps({ env, findMember: async (o, v) => (o === 'club@x' && v.startsWith('10500') ? MEMBER : null) });
  assert.equal(t.enabled, true);
  await Promise.all(Array.from({ length: 12 }, async (_, i) => {
    const ph = phone(`10500${i}`, { type: i % 2 ? 'ly' : 'gr', split: i % 3 ? '' : 'split' });
    try {
      const got = await tap(ph, (id, sel) => t.start('club@x', `VR-${i}`, id, sel));
      assert.ok(got.value, JSON.stringify(got));
      const who = await t.check('club@x', `VR-${i}`, got.value);
      assert.deepEqual([who.outcome, who.identity, who.holder.holder_id], ['ok', `10500${i}`, MEMBER]);
      // The same answer again, or on another reader: that session is over.
      assert.equal((await t.check('club@x', `VR-${i}`, got.value)).reason, 'gpass_old');
    } finally { ph.close(); }
  }));
});

test('the wrong key is refused by the phone; a changed byte, a slow tap and nonsense by the server', async () => {
  let clock = 1e6;
  const t = smartTaps({ env, now: () => clock, findMember: async () => null });
  const other = phone('1', { key: crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' }).publicKey });
  assert.deepEqual(await tap(other, (id, sel) => t.start('o', 'r', id, sel)), { sw: '9500' });
  other.close();
  const old = phone('1', { version: '1' });
  assert.deepEqual(await tap(old, (id, sel) => t.start('o', 'r', id, sel)), { sw: '9500' }, 'the phone holds another key version');
  old.close();

  const ph = phone('77');
  const got = await tap(ph, (id, sel) => t.start('o', 'r', id, sel));
  ph.close();
  const bent = got.value.slice(0, -1) + (got.value.endsWith('0') ? '1' : '0');
  assert.equal((await t.check('o', 'r', bent)).reason, 'gpass_damaged');
  const again = phone('77');
  const slow = await tap(again, (id, sel) => t.start('o', 'r', id, sel));
  again.close();
  clock += SESSION_MS + 1;
  assert.equal((await t.check('o', 'r', slow.value)).reason, 'gpass_old');

  for (const bad of ['', 'zz', '00'.repeat(30), 'ff'.repeat(60)]) assert.ok(t.start('o', 'r', 'a1b2c3d4', bad).error, bad);
  assert.equal(t.start('o', 'r', 'not an id', '00'.repeat(40)).error, 'bad');
  assert.equal(smartTaps({ env: {} }).start('o', 'r', 'a1b2c3d4', '00'.repeat(40)).error, 'off');
});

test('on the live link: the reader is told to ask, "Read a card" names the member, and a test reader another venue\'s', async (t) => {
  const taps = smartTaps({ env, findMember: async (o, v) => (o === 'manager@vesopa.co.uk' && v === '105000123' ? MEMBER : null) });
  const app = express();
  const routes = vesopaReaderRoutes({ secret: 's', taps, passes: { enabled: false, hashes: [] }, venueOfCard: async (v) => (v === '500777' ? 'club@pontardawe' : null), venueName: async () => 'Pontardawe RFC' });
  app.use(routes);
  const server = http.createServer(app);
  server.on('upgrade', (req, s, head) => { if (!routes.upgrade(req, s, head)) s.destroy(); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections?.(); await new Promise((r) => server.close(r)); });
  const at = `127.0.0.1:${server.address().port}`;
  const call = async (token, method, url, body) => (await fetch(`http://${at}${url}`, { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined })).json();
  const go = jwt.sign({ scope: 'terminal', office: 'manager@vesopa.co.uk', officeId: 1 }, 's');
  const { token } = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-GTAP01' });
  const ws = new WebSocket(`ws://${at}/api/reader/ws`, { headers: { Authorization: `Bearer ${token}` } });
  const inbox = [];
  const waiting = [];
  ws.on('message', (m) => { const v = JSON.parse(m); if (waiting.length) waiting.shift()(v); else inbox.push(v); });
  const next = () => (inbox.length ? Promise.resolve(inbox.shift()) : new Promise((r) => waiting.push(r)));
  await new Promise((r) => ws.on('open', r));
  t.after(() => ws.terminate());

  ws.send(JSON.stringify({ t: 'hello', fw: '0.11.0', roles: 1 }));
  await next();
  assert.equal((await next()).gst, undefined, 'an older reader is left as it was');
  ws.send(JSON.stringify({ t: 'hello', fw: '0.12.0', roles: 1, gst: 1 }));
  await next();
  const older = await next();
  assert.deepEqual([older.gst, older.whose], [1, undefined]);
  ws.send(JSON.stringify({ t: 'hello', fw: '0.12.2', roles: 1, gst: 1, whose: 1 }));
  await next();
  assert.equal((await next()).whose, 1);

  const read = async (id, value) => {
    await call(go, 'POST', '/api/go/readers/VR-GTAP01/jobs', { id, kind: 'read' });
    assert.equal((await next()).t, 'job');
    const ph = phone(value);
    const got = await tap(ph, async (tid, select) => { ws.send(JSON.stringify({ t: 'gtap', id: tid, select })); return next(); });
    ph.close();
    ws.send(JSON.stringify({ t: 'result', id, status: 'read', credential: { type: 'gst', value: got.value, tech: 'googlepass' } }));
    assert.equal((await next()).t, 'ack');
    await new Promise((r) => setTimeout(r, 30));
    const { job } = await call(go, 'GET', `/api/go/readers/VR-GTAP01/jobs/${id}`);
    assert.equal(job.state, 'done');
    return job.result;
  };
  const mine = await read('job-g001', '105000123');
  assert.deepEqual([mine.outcome, mine.holder.id, mine.credential.type], ['ok', MEMBER, 'gst']);
  assert.match(mine.message, /Google Wallet: a member of this venue/);
  assert.equal(mine.card.uid, '105000123', 'Vesopa Go takes it as it takes the QR code');
  const theirs = await read('job-g002', '500777');
  assert.deepEqual([theirs.outcome, theirs.reason, theirs.venue, theirs.holder], ['ok', 'other_venue', 'Pontardawe RFC', undefined]);
  assert.match(theirs.message, /Pontardawe RFC membership card in Google Wallet: read correctly/);
  const nobody = await read('job-g003', '999');
  assert.deepEqual([nobody.status, nobody.outcome, nobody.reason, nobody.card], ['error', 'unknown', 'pass_no_member', null]);

  // Vesopa Go asked the reader over the Wi-Fi: no job here, so the reader asks whose card it is.
  const whose = async (id, value) => {
    const ph = phone(value);
    const got = await tap(ph, async (tid, select) => { ws.send(JSON.stringify({ t: 'gtap', id: tid, select })); return next(); });
    ph.close();
    ws.send(JSON.stringify({ t: 'whose', id, credential: { type: 'gst', value: got.value, tech: 'googlepass' } }));
    return next();
  };
  const a = await whose('0000a001', '105000123');
  assert.deepEqual([a.t, a.id, a.outcome, a.number], ['whose', '0000a001', 'ok', '105000123']);
  const b = await whose('0000a002', '500777');
  assert.deepEqual([b.outcome, b.number], ['ok', '500777'], 'a test venue reads every venue');
  assert.match(b.message, /belongs to Pontardawe RFC/);
  const c = await whose('0000a003', '999');
  assert.deepEqual([c.outcome, c.number], ['unknown', undefined]);
  assert.match(c.message, /not a member of this venue/);
  ws.send(JSON.stringify({ t: 'whose', id: '0000a004', credential: { type: 'uid', value: '04A1B2C3' } }));
  const d = await next();
  assert.deepEqual([d.id, d.outcome, d.number], ['0000a004', 'unknown', undefined], 'only cards of ours');
});

test('a trading venue\'s reader never gives another venue\'s number', async (t) => {
  const taps = smartTaps({ env, findMember: async () => null });
  const app = express();
  const routes = vesopaReaderRoutes({ secret: 's', taps, passes: { enabled: false, hashes: [] }, isTestOffice: () => false, venueOfCard: async () => 'club@pontardawe', venueName: async () => 'Pontardawe RFC' });
  app.use(routes);
  const server = http.createServer(app);
  server.on('upgrade', (req, s, head) => { if (!routes.upgrade(req, s, head)) s.destroy(); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections?.(); await new Promise((r) => server.close(r)); });
  const at = `127.0.0.1:${server.address().port}`;
  const go = jwt.sign({ scope: 'terminal', office: 'club@shop', officeId: 1 }, 's');
  const { token } = await (await fetch(`http://${at}/api/go/readers/pair`, { method: 'POST', headers: { Authorization: `Bearer ${go}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ reader_id: 'VR-GTAP02' }) })).json();
  const ws = new WebSocket(`ws://${at}/api/reader/ws`, { headers: { Authorization: `Bearer ${token}` } });
  await new Promise((r) => ws.on('open', r));
  t.after(() => ws.terminate());
  const next = () => new Promise((r) => ws.once('message', (m) => r(JSON.parse(m))));
  const ph = phone('500777');
  const got = await tap(ph, async (tid, select) => { const n = next(); ws.send(JSON.stringify({ t: 'gtap', id: tid, select })); return n; });
  ph.close();
  const n = next();
  ws.send(JSON.stringify({ t: 'whose', id: '0000b001', credential: { type: 'gst', value: got.value } }));
  const said = await n;
  assert.deepEqual([said.outcome, said.number], ['unknown', undefined]);
  assert.ok(!JSON.stringify(said).includes('500777') && !JSON.stringify(said).includes('Pontardawe'));
});
