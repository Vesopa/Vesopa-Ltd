'use strict';

/**
 * A member's card in Apple Wallet, held near a Vesopa Reader (owner,
 * 2026-12-23: "Apple Hold Near Reader also shown for the membership cards,
 * loyalty cards ... I need the same way to read membership card").
 *
 * The reader (firmware 0.11.0, vas.h) makes the iPhone bring up the card and
 * passes on what it answers: the card number and the time, encrypted to our
 * reader key. The key is only here, so a reader taken from a venue gives
 * nothing away. The card number is the pass's `nfc.message`
 * (wallet_apple.js), the same as its QR code, and names the member as a
 * swiped card does at the till.
 *
 * .env:
 *   APPLE_WALLET_NFC_READER_KEY   the private half of APPLE_WALLET_NFC_KEY:
 *                                 PEM, PEM with \n escaped, or base64 of
 *                                 PKCS#8 DER. More than one, with commas
 *                                 between, while cards move to a new key
 *   APPLE_WALLET_NFC_TYPE         the pass type our cards with tap have
 *   READER_APPLE_PASS_TYPES       other pass types to ask for as well (tests),
 *                                 commas between; four at most in all
 * Without a key or a pass type this is off, and readers are never told to ask.
 *
 * What the iPhone sends (public descriptions of Apple's Value Added Services;
 * test/reader-apple-pass.test.js opens a published recording of a real one):
 *   4 bytes    the start of SHA-256 of our public key's X: which key
 *   32 bytes   X of the iPhone's one-time public key
 *   the rest   AES-256-GCM: seconds since 2001 (4 bytes), then the message
 */

const crypto = require('node:crypto');
const { pkcs8Of } = require('./go_smart_tap');

const APPLE_EPOCH_MS = Date.UTC(2001, 0, 1);
/** How old a tap may be: the reader's way here, and an iPhone's clock a little off. */
const FRESH_MS = 3 * 60 * 1000;
const LABEL = 'ApplePay encrypted VAS data';
const COMPRESSED = Buffer.from('3039301306072a8648ce3d020106082a8648ce3d030107032200', 'hex');
const sha256 = (v) => crypto.createHash('sha256').update(v).digest();
const list = (v) => String(v || '').split(',').map((s) => s.trim()).filter(Boolean);

/** ANSI X9.63 key derivation with SHA-256, one block (32 bytes). */
const derive = (secret, info) => sha256(Buffer.concat([secret, Buffer.from([0, 0, 0, 1]), info]));

function readConfig(env = process.env) {
  const keys = list(env.APPLE_WALLET_NFC_READER_KEY).map(pkcs8Of).filter(Boolean).map((b64) => {
    const key = crypto.createPrivateKey({ key: Buffer.from(b64, 'base64'), format: 'der', type: 'pkcs8' });
    return { key, id: sha256(Buffer.from(crypto.createPublicKey(key).export({ format: 'jwk' }).x, 'base64url')).subarray(0, 4) };
  });
  const types = [...new Set([...list(env.APPLE_WALLET_NFC_TYPE), ...list(env.READER_APPLE_PASS_TYPES)])]
    .filter((t) => /^pass\.[A-Za-z0-9.-]{3,150}$/.test(t)).slice(0, 4).map((id) => ({ id, hash: sha256(id) }));
  return { enabled: keys.length > 0 && types.length > 0, keys, types };
}

/** Opens one answer: { message, at (ms), type } or { error: 'other_key' | 'damaged' }. */
function openPass(data, { keys, types }) {
  if (data.length < 4 + 32 + 4 + 1 + 16) return { error: 'damaged' };
  const mine = keys.find((k) => k.id.equals(data.subarray(0, 4)));
  if (!mine) return { error: 'other_key' };
  let secret;
  try {
    // Either Y gives the same secret, so the even one stands for both.
    const publicKey = crypto.createPublicKey({ key: Buffer.concat([COMPRESSED, Buffer.from([2]), data.subarray(4, 36)]), format: 'der', type: 'spki' });
    secret = crypto.diffieHellman({ privateKey: mine.key, publicKey });
  } catch {
    return { error: 'damaged' };
  }
  const sealed = data.subarray(36, -16);
  const tag = data.subarray(-16);
  for (const type of types) {
    // Two ways of tying the answer to the pass type are in use; only the right one opens.
    for (const [info, aad] of [
      [Buffer.concat([Buffer.from([13]), Buffer.from(`id-aes256-GCM${LABEL}`), type.hash]), null],
      [Buffer.from(LABEL), type.hash],
    ]) {
      try {
        const d = crypto.createDecipheriv('aes-256-gcm', derive(secret, info), Buffer.alloc(16));
        if (aad) d.setAAD(aad);
        d.setAuthTag(tag);
        const plain = Buffer.concat([d.update(sealed), d.final()]);
        return { message: plain.subarray(4).toString('utf8'), at: APPLE_EPOCH_MS + plain.readUInt32BE(0) * 1000, type: type.id };
      } catch { /* the next way */ }
    }
  }
  return { error: 'damaged' };
}

/** The member with this card number, or this id for a member with no number (as /loyalty/card at the till). */
async function memberByCard(pool, office, message) {
  const asked = String(message || '').trim();
  const byId = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(asked);
  const number = byId ? asked.toLowerCase() : asked.replace(/\D/g, '');
  if (!pool || !number) return null;
  const [[row]] = await pool.query(`SELECT id FROM epos_customers WHERE email_key = ? AND ${byId ? 'id' : 'card_number'} = ? LIMIT 1`, [office, number]);
  return row ? row.id : null;
}

function applePasses({ pool = null, env = process.env, now = () => Date.now(), config = readConfig(env), findMember = (office, message) => memberByCard(pool, office, message) } = {}) {
  /** Answers already used, until they are too old anyway: a copy sent again is refused. */
  const seen = new Map();
  return {
    enabled: config.enabled,
    /** For admin.vesopa.com: the pass types asked for, and the public half of each key. */
    describe: () => ({
      types: config.types.map((t) => t.id),
      keys: config.keys.map((k) => ({ id: k.id.toString('hex'), public_key: crypto.createPublicKey(k.key).export({ format: 'der', type: 'spki' }).toString('base64') })),
    }),
    /** For a reader's config: what to ask iPhones for. */
    hashes: config.enabled ? config.types.map((t) => t.hash.toString('hex')) : [],
    /**
     * Who holds the card a reader read: as reader_credentials.js resolve()
     * answers, with `identity` for the tap history (never the card number).
     */
    async check(office, value) {
      const data = Buffer.from(String(value || ''), 'hex');
      const p = config.enabled ? openPass(data, config) : { error: 'off' };
      if (p.error) return { outcome: 'unknown', reason: `pass_${p.error}` };
      const t = now();
      for (const [k, until] of seen) if (t > until) seen.delete(k);
      const mark = sha256(data).toString('hex');
      if (Math.abs(t - p.at) > FRESH_MS) return { outcome: 'refused', reason: 'pass_old' };
      if (seen.has(mark)) return { outcome: 'refused', reason: 'replayed' };
      seen.set(mark, t + 2 * FRESH_MS);
      const id = await findMember(office, p.message);
      if (!id) return { outcome: 'unknown', reason: 'pass_no_member', identity: p.message };
      return { outcome: 'ok', identity: p.message, holder: { holder_kind: 'member', holder_id: id, status: 'active', ref: null } };
    },
  };
}

/** Why a Wallet card did not name a member, in words. */
const PASS_TEXT = {
  pass_off: 'Apple Wallet cards are not set up on this server.',
  pass_other_key: 'A Wallet card came up, but it was made with a different reader key.',
  pass_damaged: 'That Wallet card could not be read. Hold the iPhone on the reader again.',
  pass_old: 'That tap is too old. Check the time on the iPhone, then hold it on the reader again.',
  replayed: 'That tap was seen before. Hold the iPhone on the reader again.',
  pass_no_member: 'That Wallet card is not a member of this venue.',
};

module.exports = { applePasses, readConfig, openPass, memberByCard, PASS_TEXT, FRESH_MS };
