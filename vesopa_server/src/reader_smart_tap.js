'use strict';

/**
 * A member's card in Google Wallet, held near a Vesopa Reader (owner,
 * 2026-12-25: "PontardaweRFC Google Wallet already showing the Hold near
 * reader ... we need that read").
 *
 * Google calls it Smart Tap. The phone only answers a reader that proves, by
 * signing the phone's own random number, that it holds the key uploaded in the
 * Google Pay & Wallet Console. That key is issuer-wide, so it is NOT given to
 * the ESP32: whoever took a reader apart would have it. The reader passes
 * messages on and this server does the cryptography, over the reader's live
 * link while the phone is still held there:
 *
 *   phone  -> reader   SELECT SMART TAP's answer (the phone's nonce)
 *   reader -> server   {t:'gtap', id, select}
 *   server -> reader   {t:'gtap', id, neg, get, seq}: the signed NEGOTIATE
 *                      command, and GET DATA with where its sequence byte goes
 *   reader <-> phone   both commands, with no more waiting for the server
 *   reader -> server   the credential {type:'gst', value:'id.negotiate.data'},
 *                      opened here with this session's one-time key
 *
 * The protocol is the one Vesopa Go speaks on Android
 * (vesopa_go/android/.../smarttap/SmartTapSession.java), from Google's
 * Apache-2.0 sample terminal; the same .env keys as go_smart_tap.js. Google
 * certifies readers and this one is not certified: tests only until it is.
 */

const crypto = require('node:crypto');
const zlib = require('node:zlib');
const { readConfig } = require('./go_smart_tap');
const { memberByCard } = require('./reader_apple_pass');

/** How long a phone may take between the reader's question and its card. */
const SESSION_MS = 15 * 1000;
const MAX_SESSIONS = 500;
/** The pass records a redemption value sits in: loyalty, generic, gift, offer, event, flight, transit ... */
const PASS_TYPES = new Set(['ly', 'gr', 'gp', 'of', 'gc', 'et', 'fl', 'tr', 'pl']);
const SESSION_ID = /^[0-9a-f]{8}$/;
const u32 = (n) => { const b = Buffer.alloc(4); b.writeUInt32BE(n); return b; };

// ---- NDEF, as Smart Tap nests it --------------------------------------------

const rec = (type, ...payload) => ({ type: Buffer.from(type), payload: Buffer.concat(payload) });

function message(...records) {
  return Buffer.concat(records.map((r, i) => {
    const short = r.payload.length < 256;
    const head = 0x04 | (i === 0 ? 0x80 : 0) | (i === records.length - 1 ? 0x40 : 0) | (short ? 0x10 : 0);
    return Buffer.concat([Buffer.from([head, r.type.length]), short ? Buffer.from([r.payload.length]) : u32(r.payload.length), r.type, r.payload]);
  }));
}

/** The records in b: [{ name, type, payload }]. Throws on anything cut short. */
function parse(b) {
  const out = [];
  let i = 0;
  const take = (n) => {
    if (n > b.length - i) throw new Error('cut short');
    i += n;
    return b.subarray(i - n, i);
  };
  while (i < b.length) {
    const head = take(1)[0];
    if (head & 0x20) throw new Error('chunked');
    const typeLen = take(1)[0];
    const len = head & 0x10 ? take(1)[0] : take(4).readUInt32BE(0);
    const idLen = head & 0x08 ? take(1)[0] : 0;
    const type = take(typeLen).toString('latin1');
    const id = take(idLen).toString('latin1');
    // Google's own names are in the type of an external record, else in the id.
    out.push({ name: (head & 0x07) === 0x04 ? type : id || type, type, payload: take(len) });
    if (head & 0x40) break;
  }
  return out;
}

const find = (records, name) => records.find((r) => r.name === name) || null;

/** A value record's text: an NDEF text record, or one byte of format and the value. */
function textOf(r) {
  const p = r.payload;
  if (!p.length) return '';
  if (r.type === 'T') return p.subarray(1 + (p[0] & 0x3f)).toString(p[0] & 0x80 ? 'utf16le' : 'utf8');
  if (p[0] === 0x05) return p.subarray(1).toString('hex').replace(/f+$/, '');
  return p.subarray(1).toString('utf8');
}

const apdu = (ins, data) => {
  if (data.length > 255) throw new Error('command too long');
  return Buffer.concat([Buffer.from([0x90, ins, 0, 0, data.length]), data, Buffer.from([0])]);
};

// ---- One tap ----------------------------------------------------------------

/** The commands for a phone that answered SELECT SMART TAP with `select` (its status word taken off). */
function begin(select, config) {
  // Two bytes of lowest version, two of highest, then the phone's nonce in a record.
  const nonce = parse(select.subarray(4))[0];
  if (!nonce || nonce.payload.length < 17) throw new Error('no phone nonce');
  const mobileNonce = Buffer.from(nonce.payload.subarray(1));
  const ecdh = crypto.createECDH('prime256v1');
  const mine = ecdh.generateKeys(null, 'compressed');
  const readerNonce = crypto.randomBytes(32);
  const session = crypto.randomBytes(8);
  const collector = u32(config.collectorId);
  const key = crypto.createPrivateKey({ key: Buffer.from(config.key, 'base64'), format: 'der', type: 'pkcs8' });
  const signature = crypto.sign('sha256', Buffer.concat([readerNonce, mobileNonce, collector, mine]), key);
  const collectorRecord = message(rec('cld', Buffer.from([4]), collector));
  const neg = apdu(0x53, message(rec('ngr', Buffer.from([0, 1]), message(
    rec('ses', session, Buffer.from([1, 1])),
    rec('cpr', readerNonce, Buffer.from([1]), mine, u32(config.keyVersion), message(rec('sig', Buffer.from([4]), signature), rec('cld', Buffer.from([4]), collector))),
  ))));
  const get = apdu(0x50, message(rec('srq', Buffer.from([0, 1]), message(
    rec('ses', session, Buffer.from([2, 1])),
    rec('mer', collectorRecord),
    // Every kind of pass: a club's card may be a Loyalty or a Generic one.
    rec('slr', message(rec('str', Buffer.from([0])))),
  ))));
  return { neg, get, seq: get.indexOf(session) + 8, state: { ecdh, mine, readerNonce, mobileNonce, collector, signature } };
}

/** The values on the cards the phone sent: [{ type, value }]. */
function open(state, negotiated, data) {
  const nrs = find(parse(negotiated), 'nrs');
  const theirs = nrs && find(parse(nrs.payload), 'dpk');
  if (!theirs) throw new Error('no phone key');
  const srs = find(parse(data), 'srs');
  const reb = srs && find(parse(srs.payload), 'reb');
  if (!reb) return [];  // an answer with no card in it
  const flags = reb.payload[0];
  const sealed = reb.payload.subarray(1);
  if (sealed.length < 12 + 32) throw new Error('too short');
  const shared = state.ecdh.computeSecret(theirs.payload);
  const info = Buffer.concat([state.readerNonce, state.mobileNonce, state.collector, state.mine, state.signature]);
  const keys = Buffer.from(crypto.hkdfSync('sha256', shared, theirs.payload, info, 48));
  const body = sealed.subarray(0, -32);
  const mac = crypto.createHmac('sha256', keys.subarray(16)).update(body).digest();
  if (!crypto.timingSafeEqual(mac, sealed.subarray(-32))) throw new Error('bad mac');
  const d = crypto.createDecipheriv('aes-128-ctr', keys.subarray(0, 16), Buffer.concat([body.subarray(0, 12), Buffer.alloc(4)]));
  let plain = Buffer.concat([d.update(body.subarray(12)), d.final()]);
  if (flags & 0x02) plain = zlib.inflateSync(plain, { maxOutputLength: 64 * 1024 });
  const out = [];
  for (const asv of parse(plain)) {
    if (asv.name !== 'asv') continue;
    for (const pass of parse(asv.payload)) {
      if (!PASS_TYPES.has(pass.name)) continue;
      const n = find(parse(pass.payload), 'n');
      const value = n ? textOf(n).trim() : '';
      if (value) out.push({ type: pass.name, value });
    }
  }
  return out;
}

function smartTaps({ pool = null, env = process.env, now = () => Date.now(), config = readConfig(env), findMember = (office, value) => memberByCard(pool, office, value) } = {}) {
  /** "office|reader|id" -> { state, until }: used once. */
  const sessions = new Map();
  const keyOf = (office, reader, id) => `${office}|${reader}|${id}`;
  return {
    enabled: config.enabled,
    config,
    /** A phone answered the reader: the commands to send it, or { error }. */
    start(office, reader, id, select) {
      if (!config.enabled) return { error: 'off' };
      if (!SESSION_ID.test(String(id || '')) || !/^(?:[0-9a-f]{2}){20,300}$/i.test(String(select || ''))) return { error: 'bad' };
      const t = now();
      for (const [k, s] of sessions) if (t > s.until) sessions.delete(k);
      if (sessions.size >= MAX_SESSIONS) return { error: 'busy' };
      let s;
      try { s = begin(Buffer.from(select, 'hex'), config); } catch { return { error: 'bad' }; }
      sessions.set(keyOf(office, reader, id), { state: s.state, until: t + SESSION_MS });
      return { neg: s.neg.toString('hex'), get: s.get.toString('hex'), seq: s.seq };
    },
    /** Who holds the card a reader read: as reader_apple_pass.js check() answers. */
    async check(office, reader, value) {
      if (!config.enabled) return { outcome: 'unknown', reason: 'gpass_off' };
      const [id, negotiated, data] = String(value || '').split('.');
      const k = keyOf(office, reader, id);
      const s = sessions.get(k);
      sessions.delete(k);
      if (!s || now() > s.until) return { outcome: 'refused', reason: 'gpass_old' };
      let cards;
      try { cards = open(s.state, Buffer.from(negotiated || '', 'hex'), Buffer.from(data || '', 'hex')); } catch { return { outcome: 'unknown', reason: 'gpass_damaged' }; }
      if (!cards.length) return { outcome: 'unknown', reason: 'gpass_none' };
      // More than one card of ours: the one that is a member here.
      for (const c of cards) {
        const m = await findMember(office, c.value);
        if (m) return { outcome: 'ok', identity: c.value, holder: { holder_kind: 'member', holder_id: m, status: 'active', ref: null } };
      }
      return { outcome: 'unknown', reason: 'pass_no_member', identity: cards[0].value };
    },
  };
}

/** Why a Google Wallet card did not name a member, in words. */
const SMART_TAP_TEXT = {
  gpass_off: 'Google Wallet cards are not set up on this server.',
  gpass_old: 'That took too long. Hold the phone on the reader again.',
  gpass_damaged: 'That Google Wallet card could not be read. Hold the phone on the reader again.',
  gpass_none: 'The phone answered, but sent no membership card.',
};

module.exports = { smartTaps, begin, open, parse, message, rec, SMART_TAP_TEXT, SESSION_MS };
