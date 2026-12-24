const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const express = require('express');

const A = require('./wallet_apple');
const QR = require('./qr');

/**
 * One card, one Apple Account (owner, 2026-12-24: "every single pass should be
 * attached to single iCloud account", on our own certificate, not PassKit's).
 *
 * HOW APPLE DOES IT. There is no iCloud container. The lock is a passkey:
 *
 *   1. The member taps a link to wallet.apple.com/securePassSession. Wallet
 *      asks for Face ID and makes a key in their iCloud Keychain, for our
 *      `relyingPartyIdentifier` and this member's `accountHash`.
 *   2. Wallet sends the key's proof to our `callbackURL`: an ordinary WebAuthn
 *      assertion (clientDataJSON, authenticatorData, signature).
 *   3. The card carries `fidoProfile` (whose key: `keyHash`) and
 *      `issuerBindingData` (the proof). A phone whose iCloud does not hold
 *      that key does not take the card.
 *
 * Apple does not publish this. It was read from the owner's own two test cards
 * (2026-12-24): `keyHash` is SHA-256 of the 65-byte public key, and the
 * signatures check out as WebAuthn. Two things only a real iPhone can say: the
 * exact shape of what it sends back (readProof() looks for the pieces wherever
 * they are), and whether it does this for a pass type with an ordinary
 * certificate. Hence the trial below, and no member's card is locked yet.
 */

const SESSION_URL = 'https://wallet.apple.com/securePassSession';
const RELYING_PARTY = 'com.vesopa';
const SESSION_MINUTES = 10;
// A locked trial card stays a day, to be tried on a phone with another account.
const LOCKED_MINUTES = 24 * 60;

const sha256 = (b) => crypto.createHash('sha256').update(b).digest();

/** 22 letters and digits, as Apple Wallet is known to take: 128 bits. */
function accountHash(secret, office, subjectId) {
  const digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  let n = BigInt('0x' + crypto.createHmac('sha256', String(secret))
    .update(`wallet-account-lock\n${office}\n${subjectId}`).digest('hex').slice(0, 32));
  let out = '';
  for (let i = 0; i < 22; i += 1) { out = digits[Number(n % 62n)] + out; n /= 62n; }
  return out;
}

/** The link that asks for Face ID and ties the account. */
function sessionLink({ account, session, callbackURL, passTypeIdentifier, teamIdentifier, name, relyingParty = RELYING_PARTY, now = new Date() }) {
  const ask = {
    fidoProfile: { relyingPartyIdentifier: relyingParty, accountHash: account },
    creationTimestamp: now.toISOString().replace(/\.\d+Z$/, 'Z'),
    sessionIdentifier: String(session),
    callbackURL,
    passTypeIdentifier,
    teamIdentifier,
    displayableName: name,
  };
  return `${SESSION_URL}#${Buffer.from(JSON.stringify(ask), 'utf8').toString('base64')}`;
}

/** Apple's session numbers are whole numbers of up to 128 bits. */
const newSession = () => BigInt('0x' + crypto.randomBytes(16).toString('hex')).toString();

// ---- Reading what the phone sends back ------------------------------------------------

const isText = (v) => typeof v === 'string';
const unb64 = (s) => Buffer.from(s.replace(/-/g, '+').replace(/_/g, '/'), 'base64');

/** What a piece of text may be hiding: JSON, or bytes in hex or base64. */
function insides(text) {
  const out = [];
  const t = text.trim();
  if (/^[[{]/.test(t)) { try { out.push(JSON.parse(t)); } catch { /* not JSON */ } }
  if (/^(?:[0-9a-f]{2}){8,}$/i.test(t)) out.push(Buffer.from(t, 'hex'));
  else if (/^[\w+/-]{16,}={0,2}$/.test(t)) out.push(unb64(t));
  return out;
}

/** Every object, text and run of bytes in it, however deeply wrapped. */
function everything(body) {
  const found = { objects: [], texts: [], bytes: [] };
  let left = 2000; // a body can only cost so much
  (function walk(v, depth) {
    if (v == null || depth > 8 || left-- <= 0) return;
    if (Buffer.isBuffer(v)) {
      found.bytes.push(v);
      if (v[0] === 0x7b || v[0] === 0x5b) { try { walk(JSON.parse(v.toString('utf8')), depth + 1); } catch { /* bytes */ } }
    } else if (isText(v)) {
      found.texts.push(v);
      for (const inside of insides(v)) walk(inside, depth + 1);
    } else if (typeof v === 'object') {
      if (!Array.isArray(v)) found.objects.push(v);
      for (const inside of Object.values(v)) walk(inside, depth + 1);
    }
  })(body, 0);
  return found;
}

// P-256, to work a public key out of a signature.
const P = 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffffn;
const N = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551n;
const B = 0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604bn;
const G = [0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296n, 0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5n];
const mod = (x, m) => ((x % m) + m) % m;
function power(b, e, m) { let r = 1n; let x = mod(b, m); for (let k = e; k > 0n; k >>= 1n) { if (k & 1n) r = (r * x) % m; x = (x * x) % m; } return r; }
const inverse = (x, m) => power(x, m - 2n, m);
function add(p, q) {
  if (!p) return q;
  if (!q) return p;
  if (p[0] === q[0] && mod(p[1] + q[1], P) === 0n) return null;
  const slope = p[0] === q[0]
    ? mod((3n * p[0] * p[0] - 3n) * inverse(2n * p[1], P), P)
    : mod((q[1] - p[1]) * inverse(q[0] - p[0], P), P);
  const x = mod(slope * slope - p[0] - q[0], P);
  return [x, mod(slope * (p[0] - x) - p[1], P)];
}
function times(k, p) { let r = null; let q = p; for (let n = k; n > 0n; n >>= 1n) { if (n & 1n) r = add(r, q); q = add(q, q); } return r; }
const big = (b) => BigInt('0x' + (b.toString('hex') || '0'));
const bytes32 = (n) => Buffer.from(n.toString(16).padStart(64, '0'), 'hex');

/** The two integers of a DER signature, or null. */
function readSignature(sig) {
  if (sig.length < 8 || sig[0] !== 0x30 || sig[1] !== sig.length - 2 || sig[2] !== 2) return null;
  const s = 4 + sig[3];
  if (sig[s] !== 2 || s + 2 + sig[s + 1] !== sig.length) return null;
  const pair = [big(sig.subarray(4, s)), big(sig.subarray(s + 2))];
  return pair.every((n) => n > 0n && n < N) ? pair : null;
}

/** The public keys (65 bytes each) that could have made this signature. */
function possibleKeys(signed, signature) {
  const pair = readSignature(signature);
  if (!pair) return [];
  const [r, s] = pair;
  const e = big(sha256(signed));
  const back = inverse(r, N);
  const keys = [];
  for (const x of [r, r + N]) {
    if (x >= P) continue;
    const y = power(x ** 3n - 3n * x + B, (P + 1n) / 4n, P);
    if (mod(y * y - (x ** 3n - 3n * x + B), P) !== 0n) continue;
    for (const point of [[x, y], [x, P - y]]) {
      const q = add(times(mod(s * back, N), point), times(mod(-e * back, N), G));
      if (q) keys.push(Buffer.concat([Buffer.from([4]), bytes32(q[0]), bytes32(q[1])]));
    }
  }
  return keys;
}

/**
 * The lock in what a phone sent, or the reason there is none.
 *
 * Checked, not trusted: the proof must be for our relying party, made with
 * Face ID or the passcode, by a key that is kept in iCloud, and signed by the
 * very key the same message names. The key is worked out from the signature,
 * so it does not matter how the message spells it.
 */
function readProof(body, { relyingParty = RELYING_PARTY } = {}) {
  const all = everything(body);
  const proofs = all.objects.filter((o) => ['clientDataJSON', 'authenticatorData', 'signature'].every((k) => isText(o[k])));
  if (!proofs.length) return { problem: 'no signed proof in it' };
  let problem = '';
  for (const proof of proofs) {
    const client = unb64(proof.clientDataJSON);
    const auth = unb64(proof.authenticatorData);
    let said = {};
    try { said = JSON.parse(client.toString('utf8')); } catch { /* refused below */ }
    if (said.type !== 'webauthn.get') { problem = 'the proof is not a sign-in proof'; continue; }
    if (auth.length < 37 || !auth.subarray(0, 32).equals(sha256(relyingParty))) { problem = 'the proof is for somebody else'; continue; }
    if ((auth[32] & 0x05) !== 0x05) { problem = 'no Face ID or passcode'; continue; }
    if ((auth[32] & 0x08) !== 0x08) { problem = 'the key is not kept in iCloud'; continue; }
    const signed = Buffer.concat([auth, sha256(client)]);
    const key = possibleKeys(signed, unb64(proof.signature)).find((k) => {
      const hash = sha256(k);
      return all.texts.some((t) => t.toLowerCase() === hash.toString('hex')) ||
        all.bytes.some((b) => b.includes(hash) || (b.includes(k.subarray(1, 33)) && b.includes(k.subarray(33))));
    });
    if (!key) { problem = 'the message does not name the key that signed'; continue; }
    // Handed to the card exactly as the phone wrote it.
    const { clientDataJSON, authenticatorData, signature } = proof;
    return {
      keyHash: sha256(key).toString('hex'),
      binding: Buffer.from(JSON.stringify({ clientDataJSON, authenticatorData, signature }), 'utf8').toString('hex'),
    };
  }
  return { problem };
}

/** What a locked card carries, beside everything else on it. */
function lockFields({ account, keyHash, binding, helpUrl, relyingParty = RELYING_PARTY }) {
  return {
    fidoProfile: { relyingPartyIdentifier: relyingParty, accountHash: account, keyHash },
    issuerBindingData: { issuerBindingData: binding, ...(helpUrl ? { learnMoreURL: helpUrl } : {}) },
    sharingProhibited: true,
  };
}

// ---- The trial --------------------------------------------------------------------------

/**
 * A private page for one iPhone: a made-up member's card, locked to whoever
 * adds it. No member, no database. Off unless APPLE_WALLET_LOCK_TRIAL holds a
 * key of 20 characters or more, which is then the page's address.
 *
 * What the phone sends is kept in logs/wallet-lock/, because Apple does not say
 * what it looks like: it is a public key and a signature, not personal details.
 */
function trialRoutes({ config, secret, assetsDir, env = process.env, logDir = path.join(__dirname, '..', 'logs', 'wallet-lock'), clock = () => Date.now() }) {
  const router = express.Router();
  const key = String(env.APPLE_WALLET_LOCK_TRIAL || '').trim();
  if (!/^[\w-]{20,64}$/.test(key) || !config.configured) return router;

  const look = require('./venue_looks').lookFor('pontardawe-rfc');
  const sessions = new Map();
  const sweep = () => { for (const [id, s] of sessions) if (clock() - s.made > (s.status === 'locked' ? LOCKED_MINUTES : SESSION_MINUTES) * 60000) sessions.delete(id); };
  const open = (id) => { sweep(); return sessions.get(String(id)); };
  const keep = (name, what) => {
    try {
      fs.mkdirSync(logDir, { recursive: true });
      fs.writeFileSync(path.join(logDir, name), JSON.stringify(what, null, 1), { mode: 0o600 });
    } catch (e) { console.warn('[wallet lock] could not keep the reply:', e.message); }
  };
  const fresh = (res) => res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Robots-Tag': 'noindex' });

  router.get(`/wallet/lock/try/${key}`, (req, res) => {
    sweep();
    if (sessions.size > 50) return res.status(429).send('Too many tries. Wait ten minutes.');
    const id = newSession();
    // One card per page opened, so a second Apple Account can be tried on it.
    sessions.set(id, { made: clock(), account: accountHash(secret, 'trial', id), status: 'waiting' });
    const link = sessionLink({
      account: sessions.get(id).account,
      session: id,
      callbackURL: `https://${req.hostname}/wallet/lock/reply/${id}`,
      passTypeIdentifier: A.appleTypeFor('loyalty', config, false),
      teamIdentifier: config.teamId,
      name: 'Pontardawe RFC test card',
    });
    return fresh(res).type('html').send(trialPage(link, id));
  });

  router.all('/wallet/lock/reply/:session', express.text({ type: () => true, limit: '64kb' }), (req, res) => {
    const s = open(req.params.session);
    if (!s) return res.status(404).json({ error: 'This session has ended.' });
    const body = req.body && Object.keys(req.body).length ? req.body : req.query;
    keep(`${clock()}-${req.method}.json`, { method: req.method, type: req.headers['content-type'] || '', agent: req.headers['user-agent'] || '', body });
    if (s.status === 'locked') return res.status(409).json({ error: 'This card already has its account.' });
    const proof = readProof(body);
    if (proof.problem) { s.status = 'unread'; s.problem = proof.problem; } else Object.assign(s, proof, { status: 'locked' });
    console.log(`[wallet lock] a phone answered: ${proof.problem || 'locked'}`);
    return fresh(res).status(200).json({});
  });

  router.get('/wallet/lock/status/:session', (req, res) => {
    const s = open(req.params.session);
    fresh(res).json({ status: s ? s.status : 'ended' });
  });

  // The same card for the second phone: its address, as a QR to scan.
  router.get('/wallet/lock/second/:session.svg', (req, res) => {
    const s = open(req.params.session);
    if (!s || s.status !== 'locked') return res.status(404).send('This card is not ready.');
    return fresh(res).type('image/svg+xml').send(QR.svg(`https://${req.hostname}/wallet/lock/card/${req.params.session}.pkpass`, { size: 260, dark: '#111111', light: '#ffffff' }));
  });

  router.get('/wallet/lock/card/:session.pkpass', (req, res) => {
    const s = open(req.params.session);
    if (!s || s.status !== 'locked') return res.status(404).send('This card is not ready.');
    const built = A.buildPkpass({
      kind: 'loyalty',
      config: { ...config, webServiceUrl: '' },
      assetsDir,
      serial: `lock-trial-${req.params.session}`,
      brand: {
        office: 'trial', issuer_name: look.name, look_art: 'pontardawe-rfc', look_phase: 'night',
        latitude: look.location.lat, longitude: look.location.lon, terms: 'Test card. Not a real membership.',
      },
      subject: {
        id: 'trial', name: 'Test Card', card_number: '000000000', member_no: '0', points: 105, tier: 'Test',
        scheme: 'Test member', expires_on: new Date(clock() + 7 * 86400000).toISOString().slice(0, 10),
      },
      lock: lockFields({ account: s.account, keyHash: s.keyHash, binding: s.binding, helpUrl: look.website }),
    });
    return fresh(res).set({ 'Content-Type': 'application/vnd.apple.pkpass', 'Content-Disposition': 'inline; filename="test-card.pkpass"' }).send(built.bytes);
  });

  return router;
}

function trialPage(link, session) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>Test card</title><style>
body{margin:0;background:#240609;color:#fff;font:17px/1.5 -apple-system,system-ui,sans-serif;display:grid;place-items:center;min-height:100vh}
main{max-width:22rem;padding:2rem;text-align:center}h1{font-size:1.5rem;margin:0 0 .5rem}p{color:#f0cd96;margin:0 0 1.5rem}
a{display:block;background:#000;color:#fff;border:1px solid #a6a6a6;border-radius:12px;padding:1rem;text-decoration:none;font-weight:600}[hidden]{display:none!important}img{display:block;margin:1rem auto;border-radius:12px}section{margin-top:2.5rem}
</style></head><body><main><h1>Pontardawe RFC test card</h1>
<p id="say">Use Safari on your iPhone. The card will be locked to your Apple Account.</p>
<a id="lock" href="${link}">Lock to my Apple Account</a>
<a id="add" href="/wallet/lock/card/${session}.pkpass" hidden>Add to Apple Wallet</a>
<section id="second" hidden><p>Then scan this with an iPhone on a different Apple Account. That iPhone should refuse the card.</p>
<img id="code" width="260" height="260" alt="QR for the second iPhone"></section></main><script>
var say=document.getElementById('say'),lock=document.getElementById('lock'),add=document.getElementById('add');
var words={unread:'Your iPhone answered, but the lock could not be read. Tell Vesopa.',ended:'This page has run out. Open the link again.'};
function look(){fetch('/wallet/lock/status/${session}',{cache:'no-store'}).then(function(r){return r.json()}).then(function(d){
if(d.status==='locked'){say.textContent='Locked to your Apple Account. Now add the card.';lock.hidden=true;add.hidden=false;document.getElementById('code').src='/wallet/lock/second/${session}.svg';document.getElementById('second').hidden=false;return}
if(words[d.status]){say.textContent=words[d.status];if(d.status==='ended'){lock.hidden=true;return}}
setTimeout(look,1500)}).catch(function(){setTimeout(look,3000)})}
look();
</script></body></html>`;
}

module.exports = { accountHash, sessionLink, newSession, readProof, lockFields, trialRoutes, RELYING_PARTY };
