const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const express = require('express');

const walletLog = require('./wallet_log');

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
 * they are), and how it words its questions.
 *
 * ONLY A CARD WITH `nfc` IS HELD TO IT. On the iPhone simulator, 2026-12-24,
 * Wallet refused PassKit's tap card without the right account ("Pass
 * Disabled") and skipped the check on every card without `nfc`, PassKit's own
 * included. So this goes with the Hold Near Reader card, and waits, as that
 * does, for Apple's NFC certificate.
 *
 * APPLE_WALLET_ACCOUNT_LOCK
 *   (blank)  off
 *   tap      the Hold Near Reader card is only given out tied to an account
 *   all      the standard card too. For staging: Wallet does not enforce it.
 *
 * WHO GETS WHAT WITH IT ON
 *   A browser on an iPhone, iOS 17 or later: the page that ties the card, then
 *     the card. Once tied, the same link gives the card, and only a phone on
 *     that Apple Account can use it.
 *   The club's app, older iPhones, ?card=standard: the standard card, as now.
 *   Nobody: a Hold Near Reader card that is not tied.
 *   A phone still holding the tap card after staff untied it: a void card.
 */

const SESSION_URL = 'https://wallet.apple.com/securePassSession';
const RELYING_PARTY = 'com.vesopa';
const SESSION_MINUTES = 15;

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

// ---- The members' cards -----------------------------------------------------------------

const KINDS = new Set(['loyalty', 'customer']);

/**
 * Whether what asked can tie a card: a browser on an iPhone with iOS 17. The
 * club's app downloads the card file itself ("VesopaLoyalty (iPhone)") and
 * could do nothing with a page.
 */
function canLink(userAgent) {
  const ios = /\biPhone OS (\d+)[_ ]/.exec(String(userAgent || ''));
  return Boolean(ios) && Number(ios[1]) >= 17 && !/VesopaLoyalty/.test(userAgent);
}

/** The names and lengths in a reply we could not read, never what they held. */
function shapeOf(body, depth = 0) {
  if (body == null || typeof body === 'number' || typeof body === 'boolean') return String(body === null ? 'null' : typeof body);
  if (isText(body)) return `text ${body.length}`;
  if (depth > 3) return '...';
  if (Array.isArray(body)) return `[${body.slice(0, 3).map((v) => shapeOf(v, depth + 1)).join(', ')}]`;
  return `{${Object.keys(body).slice(0, 12).map((k) => `${k.slice(0, 40)}: ${shapeOf(body[k], depth + 1)}`).join(', ')}}`;
}

function accountLocks({ pool, secret, env = process.env, logDir = path.join(__dirname, '..', 'logs', 'wallet-lock') }) {
  const asked = String(env.APPLE_WALLET_ACCOUNT_LOCK || '').trim().toLowerCase();
  const mode = asked === 'tap' || asked === 'all' ? asked : '';

  /** Whether this card is one that must be tied. */
  const wanted = (kind, nfc) => Boolean(mode) && KINDS.has(kind) && (mode === 'all' || Boolean(nfc));

  const account = (row) => accountHash(secret, row.office, `${row.kind}/${row.subject_id}/${row.generation}`);

  async function find(office, kind, subjectId) {
    const [[row]] = await pool.query(
      'SELECT * FROM epos_wallet_account_locks WHERE office = ? AND kind = ? AND subject_id = ?',
      [office, kind, String(subjectId)]
    );
    return row || null;
  }

  /** What a tied card carries, or null when it is not tied. */
  async function fields(office, kind, subjectId, helpUrl) {
    const row = await find(office, kind, subjectId);
    if (!row || !row.key_hash) return null;
    return lockFields({ account: account(row), keyHash: row.key_hash, binding: row.binding, helpUrl: /^https:\/\//.test(helpUrl || '') ? helpUrl : '' });
  }

  /**
   * A session for this member's phone to answer, or null when it is tied.
   *
   * An open one is kept: Safari loads the page again when the member comes back
   * from Wallet, and their answer may still be on its way to the first one.
   */
  async function start(office, kind, subjectId) {
    await pool.execute(
      `INSERT INTO epos_wallet_account_locks (office, kind, subject_id, session_id, session_until)
       VALUES (?, ?, ?, ?, DATE_ADD(NOW(), INTERVAL ${SESSION_MINUTES} MINUTE))
       ON DUPLICATE KEY UPDATE
         problem       = IF(key_hash IS NULL AND (session_until IS NULL OR session_until < NOW()), NULL, problem),
         session_id    = IF(key_hash IS NULL AND (session_until IS NULL OR session_until < NOW()), VALUES(session_id), session_id),
         session_until = IF(key_hash IS NULL, VALUES(session_until), session_until)`,
      [office, kind, String(subjectId), newSession()]
    );
    const row = await find(office, kind, subjectId);
    return row && !row.key_hash ? { session: row.session_id, account: account(row) } : null;
  }

  const open = async (session) => {
    if (!/^\d{1,40}$/.test(String(session))) return null;
    const [[row]] = await pool.query(
      'SELECT * FROM epos_wallet_account_locks WHERE session_id = ? AND session_until >= NOW()', [String(session)]
    );
    return row || null;
  };

  async function status(session) {
    const row = await open(session);
    return !row ? 'ended' : row.key_hash ? 'locked' : row.problem ? 'unread' : 'waiting';
  }

  /** What the phone sent. The first account to answer has the card. */
  async function reply(session, body, req) {
    const row = await open(session);
    if (!row) return { code: 404, error: 'This session has ended.' };
    const note = (event, detail, ok) => walletLog.record(pool, { office: row.office, event, kind: row.kind, subjectId: row.subject_id, detail, ok, req });
    const proof = readProof(body);
    if (proof.problem) {
      await pool.execute('UPDATE epos_wallet_account_locks SET problem = ? WHERE session_id = ? AND key_hash IS NULL', [proof.problem, String(session)]);
      note('lock_unread', `${proof.problem}: ${shapeOf(body)}`, false);
      return { code: 200 };
    }
    const [done] = await pool.execute(
      `UPDATE epos_wallet_account_locks SET key_hash = ?, binding = ?, locked_at = NOW(), problem = NULL
        WHERE session_id = ? AND key_hash IS NULL`,
      [proof.keyHash, proof.binding, String(session)]
    );
    if (done.affectedRows) {
      note('locked', 'tied to one Apple Account', true);
      return { code: 200 };
    }
    const now = await open(session); // the same phone again, or another one
    return now && now.key_hash === proof.keyHash ? { code: 200 } : { code: 409, error: 'This card already has its account.' };
  }

  /** Staff untie a card, for a member who has changed Apple Account. */
  async function unlink(office, kind, subjectId, req) {
    const [done] = await pool.execute(
      `UPDATE epos_wallet_account_locks
          SET generation = generation + 1, key_hash = NULL, binding = NULL, locked_at = NULL,
              session_id = NULL, session_until = NULL, problem = NULL
        WHERE office = ? AND kind = ? AND subject_id = ? AND key_hash IS NOT NULL`,
      [office, kind, String(subjectId)]
    );
    if (done.affectedRows) walletLog.record(pool, { office, event: 'unlocked', kind, subjectId: String(subjectId), detail: 'untied by staff', req });
    return Boolean(done.affectedRows);
  }

  /** For the back office: null when this card is not one that is tied. */
  async function state(office, kind, subjectId, nfc) {
    if (!wanted(kind, nfc)) return null;
    const row = await find(office, kind, subjectId).catch(() => null);
    return { linked: Boolean(row && row.key_hash), since: (row && row.key_hash && row.locked_at) || null };
  }

  /**
   * Under /wallet/c/, which is what the club's own address lets through to
   * this server (loyalty_host.js).
   */
  function routes() {
    const router = express.Router();
    if (!mode) return router;
    const fresh = (res) => res.set('Cache-Control', 'no-store');
    router.all('/wallet/c/lock/reply/:session', express.text({ type: () => true, limit: '64kb' }), async (req, res, next) => {
      try {
        const body = req.body && Object.keys(req.body).length ? req.body : req.query;
        // Staging only: Apple does not say what a phone sends. Keys and
        // signatures, no personal details.
        if (env.APPLE_WALLET_ACCOUNT_LOCK_KEEP === '1') {
          fs.mkdirSync(logDir, { recursive: true });
          fs.writeFileSync(path.join(logDir, `${Date.now()}-${req.method}.json`), JSON.stringify({ type: req.headers['content-type'] || '', agent: req.headers['user-agent'] || '', body }, null, 1), { mode: 0o600 });
        }
        const out = await reply(req.params.session, body, req);
        fresh(res).status(out.code).json(out.error ? { error: out.error } : {});
      } catch (e) { next(e); }
    });
    router.get('/wallet/c/lock/status/:session', async (req, res, next) => {
      try { fresh(res).json({ status: await status(req.params.session) }); } catch (e) { next(e); }
    });
    return router;
  }

  return { mode, wanted, fields, start, status, reply, unlink, state, routes };
}

/** The page that ties a member's card, then gives it to them. */
function lockPage({ link, session, card, brand }) {
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
  const colour = (v, or) => (/^#[0-9a-f]{6}$/i.test(String(v || '')) ? v : or);
  const back = colour(brand.background, '#111111'); const ink = colour(brand.ink, '#ffffff'); const soft = colour(brand.soft, '#c9ced6');
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><meta name="referrer" content="no-referrer"><meta name="theme-color" content="${back}"><title>${esc(brand.name)} card</title><style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:${back};color:${ink};font:17px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
main{max-width:23rem;padding:2rem 1.5rem;text-align:center}h1{font-size:1.5rem;line-height:1.25;margin:0 0 .75rem}p{margin:0 0 1.5rem;color:${soft}}
.go{display:block;min-height:24px;background:#000;color:#fff;border:1px solid #a6a6a6;border-radius:12px;padding:.9rem 1rem;text-decoration:none;font-weight:600}
.other{display:inline-block;margin-top:1.5rem;padding:.6rem;color:${soft};font-size:.95rem}[hidden]{display:none!important}
</style></head><body><main><h1>${esc(brand.name)} card</h1>
<p id="say" role="status">Your card will be linked to your Apple Account, so nobody else can use it. Your iPhone will ask for Face ID.</p>
<a class="go" id="lock" href="${esc(link)}">Link and add to Apple Wallet</a>
<a class="go" id="add" href="${esc(card)}" hidden>Add to Apple Wallet</a>
<a class="other" href="${esc(card)}&amp;card=standard">Get the standard card instead</a></main><script>
var say=document.getElementById('say'),lock=document.getElementById('lock'),add=document.getElementById('add');
function look(){fetch('/wallet/c/lock/status/${esc(session)}',{cache:'no-store'}).then(function(r){return r.json()}).then(function(d){
if(d.status==='locked'){say.textContent='Your card is linked. Now add it to Wallet.';lock.hidden=true;add.hidden=false;return}
if(d.status==='ended'){say.textContent='This page has run out. Go back and tap Add to Apple Wallet again.';lock.hidden=true;return}
if(d.status==='unread')say.textContent='Your card could not be linked. Try again, or get the standard card.';
setTimeout(look,1500)}).catch(function(){setTimeout(look,3000)})}
look();
</script></body></html>`;
}

module.exports = { accountHash, sessionLink, newSession, readProof, lockFields, canLink, shapeOf, accountLocks, lockPage, RELYING_PARTY };
