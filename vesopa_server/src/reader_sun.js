'use strict';

/**
 * NTAG 424 DNA "SUN" taps for the Vesopa Reader (owner, 2026-12-08: Vesopa
 * Reader modes; phase 5). A plain tag's id can be copied onto another tag; an
 * NTAG 424 DNA with Secure Dynamic Messaging (SDM) instead gives, on every
 * tap, a URL carrying
 *
 *   picc_data (or e)  its id and a tap counter, AES-128 encrypted with the
 *                     tag's SDM meta-read key
 *   cmac (or c)       an AES-CMAC under a session key made from the SDM
 *                     file-read key, the id and the counter
 *
 * (NXP AN12196, "NTAG 424 DNA and NTAG 424 DNA TagTamper features and
 * hints"). Only someone holding the keys can make a valid one, and the counter
 * only goes up, so a copied URL is refused the second time.
 *
 * Built behind a setting: a venue that has not given its keys (back office,
 * Devices › Card readers › Secure tags) has its NTAG 424 taps taken as the
 * plain id the reader also sends, exactly as before. Once the keys are set,
 * each tap is checked here; a card linked by a checked tap (type `sun`) is
 * then refused when only its plain id is shown ("needs_sun").
 *
 * The keys are kept encrypted (AES-256-GCM under a key made from the server's
 * secret) and never sent back out.
 */

const crypto = require('node:crypto');

const ZERO = Buffer.alloc(16);
const HEX32 = /^[0-9a-f]{32}$/i;

// ---- AES-CMAC (RFC 4493) ----------------------------------------------------

function aesEcb(key, block) {
  const c = crypto.createCipheriv('aes-128-ecb', key, null);
  c.setAutoPadding(false);
  return Buffer.concat([c.update(block), c.final()]);
}

function shift1(b) {
  const out = Buffer.alloc(16);
  for (let i = 0; i < 16; i++) out[i] = ((b[i] << 1) | (i < 15 ? b[i + 1] >> 7 : 0)) & 0xff;
  return out;
}

function subkeys(key) {
  const l = aesEcb(key, ZERO);
  const k1 = shift1(l);
  if (l[0] & 0x80) k1[15] ^= 0x87;
  const k2 = shift1(k1);
  if (k1[0] & 0x80) k2[15] ^= 0x87;
  return [k1, k2];
}

function cmac(key, msg) {
  const [k1, k2] = subkeys(key);
  const n = Math.max(1, Math.ceil(msg.length / 16));
  const whole = msg.length > 0 && msg.length % 16 === 0;
  const last = Buffer.alloc(16);
  msg.copy(last, 0, (n - 1) * 16);
  if (!whole) last[msg.length - (n - 1) * 16] = 0x80;
  const sub = whole ? k1 : k2;
  for (let i = 0; i < 16; i++) last[i] ^= sub[i];
  let x = Buffer.alloc(16);
  for (let b = 0; b < n - 1; b++) {
    const blk = msg.subarray(b * 16, b * 16 + 16);
    for (let i = 0; i < 16; i++) x[i] ^= blk[i];
    x = aesEcb(key, x);
  }
  for (let i = 0; i < 16; i++) x[i] ^= last[i];
  return aesEcb(key, x);
}

// ---- The SUN message ----------------------------------------------------------

/** picc_data and cmac from the tag's URL (or "picc:cmac"), or null. */
function parse(text) {
  const s = String(text || '').slice(0, 300);
  const param = (names) => {
    for (const n of names) {
      const m = new RegExp(`[?&]${n}=([0-9A-Fa-f]+)`).exec(s);
      if (m) return { hex: m[1], at: m.index + 1 + n.length + 1 };
    }
    return null;
  };
  let picc = param(['picc_data', 'e', 'p']);
  let mac = param(['cmac', 'c', 'm']);
  if (!picc || !mac) {
    const m = /^([0-9A-Fa-f]{32}):([0-9A-Fa-f]{16})$/.exec(s);
    if (!m) return null;
    return { picc: Buffer.from(m[1], 'hex'), mac: Buffer.from(m[2], 'hex'), inputs: [Buffer.alloc(0)] };
  }
  if (picc.hex.length !== 32 || mac.hex.length !== 16) return null;
  // What the CMAC covers: nothing (SDMMACInputOffset = SDMMACOffset, NXP's example), or the
  // URL's text from the PICC data up to the CMAC's value (a common set-up).
  const inputs = [Buffer.alloc(0)];
  if (mac.at > picc.at) inputs.push(Buffer.from(s.slice(picc.at, mac.at), 'latin1'));
  return { picc: Buffer.from(picc.hex, 'hex'), mac: Buffer.from(mac.hex, 'hex'), inputs };
}

/**
 * Checks a SUN message with the venue's keys: { uid, ctr } (uid as upper-case hex)
 * or { error }. metaKey and fileKey: 16-byte Buffers.
 */
function verify(text, metaKey, fileKey) {
  const p = parse(text);
  if (!p) return { error: 'not_sun' };
  const d = crypto.createDecipheriv('aes-128-cbc', metaKey, ZERO);
  d.setAutoPadding(false);
  const plain = Buffer.concat([d.update(p.picc), d.final()]);
  const tag = plain[0];
  // PICCDataTag: bit 7 the id is mirrored, bit 6 the counter, low bits the id's length (7).
  if ((tag & 0xc0) !== 0xc0 || (tag & 0x0f) !== 7) return { error: 'bad_key' };
  const uid = plain.subarray(1, 8);
  const ctrBytes = plain.subarray(8, 11);
  const ctr = ctrBytes[0] | (ctrBytes[1] << 8) | (ctrBytes[2] << 16);
  const sv2 = Buffer.concat([Buffer.from([0x3c, 0xc3, 0x00, 0x01, 0x00, 0x80]), uid, ctrBytes]);
  const session = cmac(fileKey, sv2);
  const ok = p.inputs.some((input) => {
    const full = cmac(session, input);
    const short = Buffer.from([1, 3, 5, 7, 9, 11, 13, 15].map((i) => full[i]));
    return crypto.timingSafeEqual(short, p.mac);
  });
  if (!ok) return { error: 'bad_cmac' };
  return { uid: uid.toString('hex').toUpperCase(), ctr };
}

// ---- Keys and counters, per venue ---------------------------------------------------

function sunStore(pool, secret, { now = () => Date.now() } = {}) {
  const box = crypto.createHash('sha256').update(`vesopa-reader-sun-keys|${secret}`).digest();
  const seal = (plain) => {
    const iv = crypto.randomBytes(12);
    const c = crypto.createCipheriv('aes-256-gcm', box, iv);
    const ct = Buffer.concat([c.update(plain, 'utf8'), c.final()]);
    return Buffer.concat([iv, c.getAuthTag(), ct]).toString('hex');
  };
  const open = (hex) => {
    const b = Buffer.from(hex, 'hex');
    const d = crypto.createDecipheriv('aes-256-gcm', box, b.subarray(0, 12));
    d.setAuthTag(b.subarray(12, 28));
    return Buffer.concat([d.update(b.subarray(28)), d.final()]).toString('utf8');
  };
  const keys = new Map();      // office -> { meta, file, setAt, setBy }
  const counters = new Map();  // "office|tag" -> last counter
  const q = (sql, args) => (pool ? pool.query(sql, args) : Promise.resolve([[]]));
  const write = (p) => p.catch((e) => console.warn('[reader_sun] could not save:', e.message));
  const ready = !pool ? Promise.resolve() : (async () => {
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_sun_keys (
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
      sealed VARCHAR(400) NOT NULL,
      set_at DATETIME(3) NOT NULL,
      set_by VARCHAR(191) NULL
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_sun_counters (
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      tag CHAR(64) NOT NULL,
      ctr INT UNSIGNED NOT NULL,
      PRIMARY KEY (office, tag)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    const [rows] = await q('SELECT office, sealed, set_at, set_by FROM bo_reader_sun_keys');
    for (const r of rows) {
      try {
        const k = JSON.parse(open(r.sealed));
        keys.set(r.office, { meta: Buffer.from(k.meta, 'hex'), file: Buffer.from(k.file, 'hex'), setAt: new Date(r.set_at).getTime(), setBy: r.set_by });
      } catch {
        console.warn('[reader_sun] the secure-tag keys of a venue could not be opened (was the server secret changed?)');
      }
    }
    const [cs] = await q('SELECT office, tag, ctr FROM bo_reader_sun_counters');
    for (const c of cs) counters.set(`${c.office}|${c.tag}`, Number(c.ctr));
  })().catch((e) => console.warn('[reader_sun] could not read the tables:', e.message));
  // The tag's id is not kept: only a hash of it with the venue.
  const tagOf = (office, uid) => crypto.createHash('sha256').update(`${office}|${uid}`).digest('hex');

  return {
    ready,
    /** { set, set_at, factory } for the back office; never the keys. */
    status(office) {
      const k = keys.get(office);
      return k ? { set: true, set_at: new Date(k.setAt).toISOString(), factory: k.meta.equals(ZERO) || k.file.equals(ZERO) } : { set: false };
    },
    async setKeys(office, metaHex, fileHex, by) {
      if (!HEX32.test(String(metaHex || '')) || !HEX32.test(String(fileHex || ''))) return { status: 400, error: 'Each key is 32 hex characters (16 bytes).' };
      const at = now();
      keys.set(office, { meta: Buffer.from(metaHex, 'hex'), file: Buffer.from(fileHex, 'hex'), setAt: at, setBy: by || null });
      await q(`INSERT INTO bo_reader_sun_keys (office, sealed, set_at, set_by) VALUES (?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE sealed = VALUES(sealed), set_at = VALUES(set_at), set_by = VALUES(set_by)`,
      [office, seal(JSON.stringify({ meta: metaHex.toLowerCase(), file: fileHex.toLowerCase() })), new Date(at), by || null]);
      return { ok: true };
    },
    async clearKeys(office) {
      keys.delete(office);
      await q('DELETE FROM bo_reader_sun_keys WHERE office = ?', [office]);
      return { ok: true };
    },
    /**
     * A credential as the server should treat it: { cred } or { outcome, reason }.
     * sun with the venue's keys: checked, and named by its tag id (identity).
     * sun without keys: the plain id the reader sent with it, as a uid tap.
     */
    check(office, cred) {
      if (!cred || cred.type !== 'sun') return { cred };
      const k = keys.get(office);
      if (!k) {
        if (cred.uid) return { cred: { type: 'uid', value: cred.uid, tech: 'ntag424' } };
        return { outcome: 'unknown', reason: 'sun_not_set_up' };
      }
      const v = verify(cred.value, k.meta, k.file);
      if (v.error) return { outcome: 'refused', reason: 'sun_invalid' };
      if (cred.uid && cred.uid !== v.uid) return { outcome: 'refused', reason: 'sun_invalid' };
      const key = `${office}|${tagOf(office, v.uid)}`;
      const last = counters.get(key);
      if (last !== undefined && v.ctr <= last) return { outcome: 'refused', reason: 'replayed' };
      counters.set(key, v.ctr);
      write(q(`INSERT INTO bo_reader_sun_counters (office, tag, ctr) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE ctr = GREATEST(ctr, VALUES(ctr))`, [office, tagOf(office, v.uid), v.ctr]));
      return { cred: { type: 'sun', value: cred.value, tech: 'ntag424', identity: v.uid, verified: true } };
    },
  };
}

module.exports = { cmac, parse, verify, sunStore };
