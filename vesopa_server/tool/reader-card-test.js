/**
 * Writes a TEST member's card on a Vesopa Reader and reads it back, on the live
 * back office (owner, 2026-12-25: "try to write it ... then use the membership
 * card once after writing. Show the logs in the admin as well").
 *
 *   node tool/reader-card-test.js <reader id> <steps>
 *     steps: any of write, replace (write over something else), read, wipe, in
 *     order with commas between, e.g. write,read
 *
 * It asks this running back office for what admin.vesopa.com > Readers does
 * (src/reader_admin.js), so everything shows there as well: the live log and
 * "What it read". The card must be on the reader, which must be registered and
 * online.
 *
 * What goes on the card is the member's number, encrypted (src/reader_tags.js).
 * A read says whether it was decrypted, and whether the number that came off the
 * card is the test member's: yes or no, never the number.
 *
 * The member is the app stores' reviewer at Pontardawe RFC
 * (tool/make_review_member.py), nobody else. The repository and the workflow's
 * logs are public, so no name, card number or card id is printed.
 *
 * Run as the app's user in the app's folder, with its .env (workflow "Vesopa
 * Reader - card test"). It writes nothing to the database itself.
 */
require('dotenv').config({ quiet: true });

const TEST_MEMBER = { office: 'info@vesopa.com', email: 'test@test.com' };
const STEPS = ['write', 'replace', 'read', 'wipe'];
const [reader = '', steps = 'write,read'] = process.argv.slice(2);
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
/** A log line without a card's id or any long number. */
const safe = (line) => String(line || '').replace(/\b(?=[0-9A-F]*\d)[0-9A-F]{8,20}\b/g, '…').replace(/\d{6,}/g, '…');

async function api(method, path, body) {
  const res = await fetch(`http://127.0.0.1:${process.env.PORT || 4000}/api/admin/readers/${reader}${path}`, {
    method,
    headers: { Authorization: `Bearer ${process.env.ADMIN_SERVICE_KEY}`, 'Content-Type': 'application/json', 'X-Vesopa-Admin': 'card-test@vesopa.com' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(safe(out.error || `the back office answered ${res.status}`));
  return out;
}

async function testMember() {
  // For trying this tool without a database: READER_TEST_MEMBER=<office>|<member id>
  if (process.env.READER_TEST_MEMBER) { const [office, id, number] = process.env.READER_TEST_MEMBER.split('|'); return { office, id, number }; }
  const pool = require('mysql2/promise').createPool({
    host: process.env.DB_HOST || '127.0.0.1', port: Number(process.env.DB_PORT) || 3306,
    user: process.env.DB_USER, password: process.env.DB_PASSWORD, database: process.env.DB_NAME,
  });
  try {
    const [rows] = await pool.query('SELECT id, card_number FROM epos_customers WHERE email_key = ? AND LOWER(email) = ? ORDER BY created_at LIMIT 2', [TEST_MEMBER.office, TEST_MEMBER.email]);
    if (rows.length !== 1) throw new Error(`${rows.length ? 'more than one' : 'no'} test member at Pontardawe RFC (tool/make_review_member.py makes one)`);
    return { office: TEST_MEMBER.office, id: rows[0].id, number: String(rows[0].card_number || '') };
  } finally { await pool.end(); }
}

/** Runs one step on the reader and says how it went. */
async function step(name, start) {
  const { job } = await start();
  const until = Date.now() + 75 * 1000;
  let now = job;
  while (now.state !== 'done' && Date.now() < until) { await wait(500); now = (await api('GET', `/jobs/${job.id}`)).job; }
  const r = now.result || {};
  const ok = now.state === 'done' && r.outcome === 'ok' && (name === 'read' ? (r.credential || {}).type === 'tag' : r.status === 'written');
  console.log(`${ok ? 'OK    ' : 'FAILED'} ${name}: ${now.state !== 'done' ? 'no answer from the reader in time' : safe(r.message) || r.status}`);
  console.log(`       status ${r.status || '-'}, outcome ${r.outcome || '-'}${r.reason ? `, reason ${r.reason}` : ''}${r.credential ? `, card ${r.credential.type}/${r.credential.tech}` : ''}${r.venue ? `, venue ${r.venue}` : ''}`);
  if (r.sealed) console.log(`       ${name === 'read' ? 'it was encrypted, and this server decrypted it' : 'what is on the card is encrypted'}`);
  if (ok && name === 'read' && r.sealed) {
    const [last] = (await api('GET', '/live')).reads;
    const same = !!last && last.kind === 'written' && last.card === (await testMember()).number;
    console.log(`${same ? 'OK    ' : 'NO    '} the number that came off the card is the test member's`);
  }
  return ok;
}

(async () => {
  const list = steps.split(',').filter(Boolean);
  if (!/^VR-[0-9A-F]{6}$/.test(reader) || !list.length || !list.every((s) => STEPS.includes(s))) throw new Error('which reader (VR-XXXXXX), and which steps?');
  if (String(process.env.ADMIN_SERVICE_KEY || '').length < 32) throw new Error('ADMIN_SERVICE_KEY is not set here');
  const { reader: r } = await api('GET', '');
  console.log(`reader ${r.reader_id} at ${r.venue}${r.test_venue ? ' (test venue)' : ''}: firmware ${r.fw}, ${r.online ? 'online' : 'OFFLINE'}, ${r.registered_at ? 'registered' : 'NOT registered'}, writes cards: ${r.can.write ? 'yes' : 'no'}`);
  const from = (await api('GET', '/live')).seq;
  let ok = true;
  for (const name of list) {
    if (name === 'read') ok = await step(name, () => api('POST', '/jobs', { kind: 'read' }));
    else if (name === 'wipe') ok = await step(name, () => api('POST', '/write', { erase: true }));
    else {
      const m = await testMember();
      ok = await step(name, () => api('POST', '/write', { holder_id: m.id, office: m.office, replace: name === 'replace' }));
    }
    if (!ok) break;
    await wait(2500);  // the reader lets the same card settle before it looks again
  }
  const { logs, reads } = await api('GET', `/live?after=${from}`);
  console.log('--- the reader\'s log, as admin.vesopa.com shows it');
  for (const l of logs) console.log(`${l.at.slice(11, 19)} ${safe(l.line)}`);
  console.log('--- "What it read" in admin.vesopa.com');
  for (const x of reads.slice(0, list.length)) console.log(`${x.at.slice(11, 19)} ${x.kind}: ${x.outcome}${x.reason ? ` (${x.reason})` : ''}`);
  console.log(ok ? 'ALL OK' : 'STOPPED');
  process.exitCode = ok ? 0 : 1;
})().catch((e) => {
  console.error(`card test stopped: ${e.message}`);
  process.exitCode = 1;
});
