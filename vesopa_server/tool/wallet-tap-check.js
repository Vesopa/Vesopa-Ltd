/**
 * Can a phone's membership card be read by a Vesopa Reader? What is live, on
 * both sides of the tap (owner, 2026-12-25: "Check proper codes of Apple and
 * Google Wallet passes to work properly").
 *
 *   node tool/wallet-tap-check.js [reader id]
 *
 * It only looks: at Google's own copy of the issuer, the club's card class and
 * the cards in it, at this server's settings and Apple certificate, and at what
 * the reader last read. It changes nothing, here or at Google.
 *
 * The repository and the workflow's logs are public: no name, card number, key
 * or address is printed, only counts and yes or no.
 *
 * Run as the app's user in the app's folder, with its .env (workflow "Vesopa
 * Reader - card test", steps: check).
 */
const path = require('node:path');
const crypto = require('node:crypto');
const src = (name) => require(path.join(process.cwd(), 'src', name));

const CLUB = 'pontardawe-rfc';
const TEST_MEMBER = { office: 'info@vesopa.com', email: 'test@test.com' };
const PAGES = 20;  // of 100 cards
/** A log line without a card's id or any long number. */
const safe = (line) => String(line || '').replace(/\b(?=[0-9A-F]*\d)[0-9A-F]{8,20}\b/g, '…').replace(/\d{6,}/g, '…').replace(/[^\s@]+@[^\s@]+/g, '…');
const spkiOf = (pem) => crypto.createPublicKey(pem).export({ format: 'der', type: 'spki' }).toString('base64');

/** Google's side. get(path) answers { status, body } from the Wallet API. */
async function google({ get, issuerId, tap, look, member, say }) {
  if (!tap.enabled) return say(false, 'this server has a Smart Tap key');
  say(true, `this server has a Smart Tap key: version ${tap.keyVersion}, Collector ID ${tap.collectorId}`);
  const issuer = await get(`/issuer/${issuerId}`);
  const m = (issuer.body || {}).smartTapMerchantData || {};
  if (issuer.status !== 200) say(null, `Google would not show the issuer (${issuer.status}), so its key is not compared`);
  else {
    say(String(m.smartTapMerchantId || '') === String(tap.collectorId), `Google's Collector ID is the same (${m.smartTapMerchantId || 'none'})`);
    const keys = m.authenticationKeys || [];
    const mine = keys.find((k) => Number(k.id) === tap.keyVersion);
    say(!!mine, `Google has key version ${tap.keyVersion} (it has: ${keys.map((k) => k.id).join(', ') || 'none'})`);
    if (mine) {
      let same = false;
      try { same = spkiOf(mine.publicKeyPem) === tap.publicKey; } catch { /* not a key */ }
      say(same, 'and it is the other half of this server\'s key');
    }
  }
  const kinds = [];
  if (look.poster && look.poster.loyalty) kinds.push(['generic', look.poster.loyalty, 'the members\' card']);
  if (look.classIds && look.classIds.loyalty) kinds.push(['loyalty', look.classIds.loyalty, 'the older loyalty card']);
  for (const [kind, name, words] of kinds) {
    const id = `${issuerId}.${name}`;
    const c = await get(`/${kind}Class/${encodeURIComponent(id)}`);
    if (c.status !== 200) { say(null, `${words}: Google has no such class (${c.status})`); continue; }
    say(c.body.enableSmartTap === true, `${words}: Hold near reader is on`);
    say((c.body.redemptionIssuers || []).map(String).includes(String(issuerId)), `${words}: our readers may read it`);
    const seen = { all: 0, active: 0, number: 0, saved: 0, savedNoNumber: 0 };
    let token = '';
    for (let page = 0; page < PAGES; page++) {
      const l = await get(`/${kind}Object?classId=${encodeURIComponent(id)}&maxResults=100${token ? `&token=${encodeURIComponent(token)}` : ''}`);
      if (l.status !== 200) { say(null, `${words}: Google would not list the cards (${l.status})`); break; }
      for (const o of l.body.resources || []) {
        seen.all++;
        const active = String(o.state || '').toUpperCase() === 'ACTIVE';
        if (active) seen.active++;
        if (o.smartTapRedemptionValue) seen.number++;
        if (o.hasUsers) { seen.saved++; if (active && !o.smartTapRedemptionValue) seen.savedNoNumber++; }
      }
      token = ((l.body.pagination || {}).nextPageToken) || '';
      if (!token) break;
    }
    say(seen.savedNoNumber === 0, `${words}: ${seen.all} made, ${seen.active} active, ${seen.saved} on phones, ${seen.number} with a number to send; on phones without one: ${seen.savedNoNumber}`);
    if (member) {
      const o = await get(`/${kind}Object/${encodeURIComponent(`${id}.${member.suffix}`)}`);
      if (o.status !== 200) say(null, `${words}: the test member has none (${o.status})`);
      else say(o.body.smartTapRedemptionValue === member.number, `${words}: the test member's sends their number (${o.body.state}, ${o.body.hasUsers ? 'on a phone' : 'not on a phone'})`);
    }
  }
}

/** Apple's side: only this server can say. */
function apple({ config, reader, enhanced, say }) {
  say(reader.enabled, `readers are told to ask iPhones: ${reader.types.map((t) => t.id).join(', ') || 'no'}`);
  say(!!config.nfcKey, 'cards would carry the reader\'s public key');
  if (config.nfcKey && reader.keys.length) {
    // The compressed key ends with X, which is what a reader's key id is made from.
    const x = Buffer.from(config.nfcKey, 'base64').subarray(-32);
    const id = crypto.createHash('sha256').update(x).digest().subarray(0, 4);
    say(reader.keys.some((k) => k.id.equals(id)), 'and this server holds the other half of it');
  }
  say(enhanced, `the certificate for ${config.nfcType || 'the tap card'} is Apple's NFC one${enhanced ? '' : ': it is not, so members get the card without Hold Near Reader and no reader can read it'}`);
}

async function main(readerId) {
  require('dotenv').config({ quiet: true });
  let bad = 0;
  const say = (ok, words) => { if (ok === false) bad++; console.log(`${ok === null ? '?     ' : ok ? 'OK    ' : 'NO    '} ${safe(words)}`); };
  const G = src('wallet_google.js');
  const A = src('wallet_apple.js');
  const g = G.readConfig(process.env);
  const token = G.makeTokenSource(g);
  const get = async (at) => {
    const res = await fetch(`${G.WALLET_API}${at}`, { headers: { Authorization: `Bearer ${await token()}` }, signal: AbortSignal.timeout(20000) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const pool = require('mysql2/promise').createPool({
    host: process.env.DB_HOST || '127.0.0.1', port: Number(process.env.DB_PORT) || 3306,
    user: process.env.DB_USER, password: process.env.DB_PASSWORD, database: process.env.DB_NAME,
  });
  try {
    const [rows] = await pool.query('SELECT id, card_number FROM epos_customers WHERE email_key = ? AND LOWER(email) = ? LIMIT 2', [TEST_MEMBER.office, TEST_MEMBER.email]);
    const member = rows.length === 1 ? { suffix: G.idSuffix(rows[0].id), number: String(rows[0].card_number || rows[0].id) } : null;
    console.log('--- Google Wallet, as Google has it');
    await google({ get, issuerId: g.issuerId, tap: src('go_smart_tap.js').readConfig(process.env), look: src('venue_looks.js').lookFor(CLUB).google, member, say });
  } catch (e) { say(false, `Google Wallet could not be checked: ${e.message}`); } finally { await pool.end(); }
  console.log('--- Apple Wallet');
  const config = A.readConfig(process.env);
  apple({ config, reader: src('reader_apple_pass.js').readConfig(process.env), enhanced: A.enhancedCertificate(path.join(config.certDir, config.nfcCer || '')), say });
  if (/^VR-[0-9A-F]{6}$/.test(readerId || '')) {
    console.log('--- the reader, as admin.vesopa.com shows it');
    const res = await fetch(`http://127.0.0.1:${process.env.PORT || 4000}/api/admin/readers/${readerId}/live`, { headers: { Authorization: `Bearer ${process.env.ADMIN_SERVICE_KEY}`, 'X-Vesopa-Admin': 'card-test@vesopa.com' } });
    const { reader: r, logs = [], reads = [], error } = await res.json().catch(() => ({}));
    if (!r) say(false, error || `the back office answered ${res.status}`);
    else {
      say(!!r.online, `firmware ${r.fw}, ${r.online ? 'online' : 'OFFLINE'}, at ${r.venue}`);
      say(!!(r.can || {}).google, 'asks Android phones for their card');
      say(!!(r.can || {}).apple, 'asks iPhones for their card');
      for (const l of logs.filter((x) => /started|phone|wallet|card|server/i.test(x.line)).slice(-40)) console.log(`       ${l.at.slice(5, 19).replace('T', ' ')} ${safe(l.line)}`);
      console.log('       What it read last:');
      for (const x of reads) console.log(`       ${x.at.slice(5, 19).replace('T', ' ')} ${x.kind}, ${x.source || '-'}: ${x.outcome}${x.reason ? ` (${x.reason})` : ''}`);
    }
  }
  console.log(bad ? `${bad} not right` : 'ALL RIGHT');
}

module.exports = { google, apple };
// From standard input on the server ("node - VR-..."), or by hand.
if (require.main === module || !module.parent) main(process.argv[2]).catch((e) => { console.error(`check stopped: ${safe(e.message)}`); process.exitCode = 1; });
