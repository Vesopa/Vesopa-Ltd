'use strict';

/**
 * Cards and tags linked to people, for the Vesopa Reader (owner, 2026-12-08:
 * "Vesopa Reader modes: membership, loyalty, staff cards, act as till
 * terminal"; docs/OWNER-REQUESTS.md).
 *
 * The reader only says what was tapped (a credential); this server decides
 * who that is and what they may do. A credential is
 *
 *   uid        a tag's or plain card's id (NTAG213/215/216, MIFARE Classic):
 *              easy to copy, so good for earning points and checking in only
 *   sun        an NTAG 424 DNA tag's SUN message (phase 5): its id once the
 *              server has checked the CMAC and the counter. Staff, members,
 *              redeeming
 *   phone      a phone or watch: a new random id on every tap. Never names
 *              anyone; the reader says "use the app QR"
 *   vas        a member's card in Apple Wallet, still encrypted: opened by
 *              reader_apple_pass.js, which finds the member by its number. It
 *              is never linked by hand
 *   gst        a member's card in Google Wallet (Smart Tap), still encrypted:
 *              opened by reader_smart_tap.js, as vas
 *   tag        a card a Vesopa Reader wrote for a member (reader_tags.js): the
 *              code on it, bound to the chip's own id
 *   wallet_fp  (phase 6) a Stripe card fingerprint from a real payment
 *
 * Never kept as it was read: what is stored is HMAC-SHA256 over type and
 * value, keyed per venue (a random key in bo_reader_venue_keys), so a copy of
 * the table names no tag and one venue's table says nothing about another's.
 *
 * Each credential has one holder (a member: epos_customers.id; or a member of
 * staff: phase 3) and a status: active, blocked or lost. Blocking is checked
 * here on every tap, so it takes effect on every reader at once.
 *
 * Kept in memory as well (loaded once, written through), like the readers
 * table: a tap is answered with no query. Without a database (tests), memory
 * only.
 */

const crypto = require('node:crypto');
const tags = require('./reader_tags');

const TYPES = new Set(['uid', 'sun', 'phone', 'vas', 'gst', 'tag', 'wallet_fp']);
const TECHS = new Set(['ntag213', 'ntag215', 'ntag216', 'ntag', 'ultralight', 'ntag424', 'classic', 'isodep', 'phone', 'applepass', 'googlepass', 'tag']);
const PURPOSES = new Set(['member', 'loyalty', 'staff', 'enrol', 'any']);
/** A tap's purpose in its history: an identify job's, or an always-on reader's role (reader_roles.js). */
const TAP_PURPOSES = new Set([...PURPOSES, 'checkin', 'clock', 'kiosk']);
const HOLDERS = new Set(['member', 'staff']);
const STATUSES = new Set(['active', 'blocked', 'lost']);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);

/** The credential as a reader may report it, or null. Its value is never logged or shown. */
function credentialOf(v) {
  if (!v || typeof v !== 'object') return null;
  const type = clamp(v.type, 12).toLowerCase();
  if (!TYPES.has(type) || type === 'wallet_fp') return null;  // wallet_fp only comes from Stripe, never a reader
  const tech = clamp(v.tech, 12).toLowerCase();
  // Google Wallet: this server's session, the phone's key, and the sealed card (reader_smart_tap.js).
  if (type === 'gst') {
    const sealed = String(v.value || '').slice(0, 9000).toLowerCase();
    return /^[0-9a-f]{8}\.(?:[0-9a-f]{2}){20,600}\.(?:[0-9a-f]{2}){1,3000}$/.test(sealed) ? { type, value: sealed, tech: 'googlepass' } : null;
  }
  let value = clamp(v.value, 330);
  if (type === 'tag') {
    const uid = clamp(v.uid, 20).toUpperCase();
    if (!/^[A-Za-z0-9_-]{22}$/.test(value) || !/^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$/.test(uid)) return null;
    return { type, value, uid, identity: `${value}:${uid}`, tech: TECHS.has(tech) ? tech : 'tag' };
  }
  if (type === 'vas') return /^(?:[0-9a-f]{2}){57,160}$/i.test(value) ? { type, value: value.toLowerCase(), tech: 'applepass' } : null;
  if (type === 'uid' || type === 'phone') {
    value = value.toUpperCase();
    // 4, 7 or 10 bytes in hex.
    if (!/^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$/.test(value)) return null;
  } else if (type === 'sun') {
    // The NDEF record exactly as the tag gave it (a URL with the PICC data and CMAC), checked in
    // reader_sun.js; and the tag's plain id, used as a uid tap while the venue has no keys set.
    if (!value || /[\s<>"']/.test(value)) return null;
    const uid = clamp(v.uid, 14).toUpperCase();
    return { type, value, tech: 'ntag424', ...(/^[0-9A-F]{14}$/.test(uid) ? { uid } : {}) };
  }
  return { type, value, tech: TECHS.has(tech) ? tech : ({ phone: 'phone', sun: 'ntag424' }[type] || 'tag') };
}

/** A short public handle for a stored credential: never the value, and not the whole hash. */
const refOf = (hash) => hash.slice(0, 16);

function credentialStore(pool, { now = () => Date.now() } = {}) {
  const q = (sql, args) => (pool ? pool.query(sql, args) : Promise.resolve([[]]));
  const keys = new Map();   // office -> Buffer
  const rows = new Map();   // "office|hash" -> row
  const k = (office, hash) => `${office}|${hash}`;
  const write = (p) => p.catch((e) => console.warn('[reader_credentials] could not save:', e.message));

  const ready = !pool ? Promise.resolve() : (async () => {
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_venue_keys (
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
      k CHAR(64) NOT NULL,
      created_at DATETIME(3) NOT NULL
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_credentials (
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      cred_hash CHAR(64) NOT NULL,
      type VARCHAR(12) NOT NULL,
      tech VARCHAR(12) NULL,
      holder_kind VARCHAR(8) NOT NULL,
      holder_id VARCHAR(64) NOT NULL,
      status VARCHAR(8) NOT NULL DEFAULT 'active',
      label VARCHAR(60) NULL,
      created_at DATETIME(3) NOT NULL,
      created_by VARCHAR(191) NULL,
      last_seen_at DATETIME(3) NULL,
      last_reader VARCHAR(40) NULL,
      PRIMARY KEY (office, cred_hash),
      KEY holder (office, holder_kind, holder_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_taps (
      id BIGINT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      at DATETIME(3) NOT NULL,
      reader_id VARCHAR(40) NOT NULL,
      cred_hash CHAR(64) NULL,
      purpose VARCHAR(8) NOT NULL,
      outcome VARCHAR(8) NOT NULL,
      holder_kind VARCHAR(8) NULL,
      holder_id VARCHAR(64) NULL,
      KEY office_at (office, at),
      KEY cred (office, cred_hash, at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    const [ks] = await q('SELECT office, k FROM bo_reader_venue_keys');
    for (const r of ks) keys.set(r.office, Buffer.from(r.k, 'hex'));
    const [all] = await q('SELECT * FROM bo_reader_credentials');
    for (const r of all) rows.set(k(r.office, r.cred_hash), rowOf(r));
  })().catch((e) => console.warn('[reader_credentials] could not read the tables:', e.message));

  function rowOf(r) {
    return {
      office: r.office, hash: r.cred_hash, type: r.type, tech: r.tech || null,
      holderKind: r.holder_kind, holderId: r.holder_id, status: r.status || 'active', label: r.label || null,
      createdAt: r.created_at ? new Date(r.created_at).getTime() : now(), createdBy: r.created_by || null,
      lastSeenAt: r.last_seen_at ? new Date(r.last_seen_at).getTime() : null, lastReader: r.last_reader || null,
    };
  }

  function venueKey(office) {
    if (!keys.has(office)) {
      const key = crypto.randomBytes(32);
      keys.set(office, key);
      write(q('INSERT IGNORE INTO bo_reader_venue_keys (office, k, created_at) VALUES (?, ?, ?)', [office, key.toString('hex'), new Date(now())]));
    }
    return keys.get(office);
  }

  /** The stored form of a credential (a sun credential is hashed by its checked tag id: phase 5). */
  const hashOf = (office, cred) => crypto.createHmac('sha256', venueKey(office)).update(`${cred.type === 'sun' ? 'uid' : cred.type}:${cred.identity || cred.value}`).digest('hex');

  /** What a venue's written cards are encrypted with (reader_tags.js): made from its key here, and never used for anything else. */
  const cardKey = (office) => Buffer.from(crypto.hkdfSync('sha256', venueKey(office), Buffer.alloc(0), 'Vesopa written member card 1', 32));

  const publicRow = (r) => r && ({
    ref: refOf(r.hash), type: r.type, tech: r.tech, holder_kind: r.holderKind, holder_id: r.holderId,
    status: r.status, label: r.label, created_at: new Date(r.createdAt).toISOString(),
    last_seen_at: r.lastSeenAt ? new Date(r.lastSeenAt).toISOString() : null, last_reader: r.lastReader,
  });

  function byRef(office, ref) {
    const want = clamp(ref, 64).toLowerCase();
    if (!/^[0-9a-f]{16,64}$/.test(want)) return null;
    for (const r of rows.values()) if (r.office === office && r.hash.startsWith(want)) return r;
    return null;
  }

  return {
    ready,
    publicRow,
    /**
     * Who holds this credential. { outcome: 'ok' | 'refused' | 'unknown', holder?, reason? }.
     * A phone is always unknown: its id is new every tap.
     */
    resolve(office, cred) {
      if (!cred || cred.type === 'phone') return { outcome: 'unknown', reason: 'phone' };
      if (cred.type === 'vas' || cred.type === 'gst') return { outcome: 'unknown', reason: 'pass_unchecked' };
      // A SUN tap is only named once reader_sun.js has checked it.
      if (cred.type === 'sun' && !cred.verified) return { outcome: 'unknown', reason: 'sun_unchecked' };
      const r = rows.get(k(office, hashOf(office, cred)));
      // A card we wrote, for somebody it no longer stands for, or a copy of one on another chip: its
      // plain id may still be linked by hand.
      if (!r && cred.type === 'tag') {
        const plain = this.resolve(office, { type: 'uid', value: cred.uid, tech: cred.tech });
        return plain.holder ? plain : { outcome: 'unknown', reason: 'tag_unknown' };
      }
      if (!r) return { outcome: 'unknown', reason: 'not_linked' };
      // Linked by a checked NTAG 424 tap: its plain id alone (which a copy can show) is not enough.
      if (r.type === 'sun' && cred.type !== 'sun') return { outcome: 'refused', reason: 'needs_sun', holder: publicRow(r) };
      if (r.status !== 'active') return { outcome: 'refused', reason: r.status, holder: publicRow(r) };
      return { outcome: 'ok', holder: publicRow(r) };
    },
    /** The code for a card of this venue: the number, encrypted; null when there is no number to put on it. */
    seal: (office, number) => tags.seal(cardKey(office), number),
    /** The number on a written card of this venue, decrypted, or null. Who may use it is resolve()'s to say. */
    unseal: (office, cred) => (cred && cred.type === 'tag' && keys.has(office) ? tags.unseal(cardKey(office), cred.value) : null),
    /** The venue, other than this one, a written card belongs to. For test venues only. */
    elsewhere(office, cred) {
      if (!cred || cred.type !== 'tag') return null;
      for (const other of keys.keys()) if (other !== office && rows.has(k(other, hashOf(other, cred)))) return other;
      return null;
    },
    /** A written card was wiped or written again: what it stood for is gone, whichever venue it was at. */
    async forget(cred) {
      for (const office of keys.keys()) {
        const hash = hashOf(office, cred);
        if (!rows.delete(k(office, hash))) continue;
        await q('DELETE FROM bo_reader_credentials WHERE office = ? AND cred_hash = ?', [office, hash]);
      }
    },
    /** A tap, for the card's history and "last seen". */
    noteTap(office, readerId, cred, purpose, outcome, holder) {
      const at = now();
      const hash = cred && cred.type !== 'phone' && (!['vas', 'gst'].includes(cred.type) || cred.identity) ? hashOf(office, cred) : null;
      const r = hash && rows.get(k(office, hash));
      if (r) {
        r.lastSeenAt = at;
        r.lastReader = readerId;
        write(q('UPDATE bo_reader_credentials SET last_seen_at = ?, last_reader = ? WHERE office = ? AND cred_hash = ?', [new Date(at), readerId, office, hash]));
      }
      write(q(`INSERT INTO bo_reader_taps (office, at, reader_id, cred_hash, purpose, outcome, holder_kind, holder_id)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)`, [office, new Date(at), readerId, hash, TAP_PURPOSES.has(purpose) ? purpose : 'any', outcome,
        holder ? holder.holder_kind : null, holder ? holder.holder_id : null]));
    },
    /**
     * Links a credential to a holder. { ok, row } or { error, status, holder? }:
     * 409 when another holder has it and `move` is not set.
     */
    async link(office, cred, { holderKind, holderId, label = null, by = null, move = false }) {
      if (!cred) return { status: 400, error: 'No card was read.' };
      if (cred.type === 'phone') return { status: 400, error: 'A phone gives a new id on every tap, so it cannot be a member or staff card. Use the app QR instead.' };
      if (cred.type === 'vas' || cred.type === 'gst') return { status: 400, error: `A card in ${cred.type === 'vas' ? 'Apple' : 'Google'} Wallet finds its member by itself: there is nothing to link.` };
      if (cred.type === 'sun' && !cred.verified) return { status: 400, error: 'This secure tag could not be checked. Set the secure-tag keys first.' };
      if (!HOLDERS.has(holderKind) || !clamp(holderId, 64)) return { status: 400, error: 'Link it to whom?' };
      if (holderKind === 'member' && !UUID.test(holderId)) return { status: 400, error: 'Which member?' };
      const hash = hashOf(office, cred);
      const old = rows.get(k(office, hash));
      if (old && (old.holderKind !== holderKind || old.holderId !== holderId) && !move) {
        return { status: 409, error: 'This card is already linked to someone else.', holder: publicRow(old) };
      }
      const row = {
        office, hash, type: cred.type, tech: cred.tech || null, holderKind, holderId: clamp(holderId, 64),
        status: 'active', label: clamp(label, 60) || null, createdAt: now(), createdBy: by,
        lastSeenAt: old ? old.lastSeenAt : null, lastReader: old ? old.lastReader : null,
      };
      rows.set(k(office, hash), row);
      await q(`INSERT INTO bo_reader_credentials (office, cred_hash, type, tech, holder_kind, holder_id, status, label, created_at, created_by)
        VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?, ?)
        ON DUPLICATE KEY UPDATE type = VALUES(type), tech = VALUES(tech), holder_kind = VALUES(holder_kind), holder_id = VALUES(holder_id),
        status = 'active', label = VALUES(label), created_at = VALUES(created_at), created_by = VALUES(created_by)`,
      [office, hash, row.type, row.tech, holderKind, row.holderId, row.label, new Date(row.createdAt), by]);
      return { ok: true, row: publicRow(row), moved: !!old && (old.holderKind !== holderKind || old.holderId !== holderId) };
    },
    /** The credentials one holder has. */
    list(office, holderKind, holderId) {
      return [...rows.values()]
        .filter((r) => r.office === office && r.holderKind === holderKind && r.holderId === holderId)
        .sort((a, b) => b.createdAt - a.createdAt)
        .map(publicRow);
    },
    async setStatus(office, ref, status) {
      const r = byRef(office, ref);
      if (!r) return { status: 404, error: 'No such card.' };
      if (!STATUSES.has(status)) return { status: 400, error: 'Active, blocked or lost?' };
      r.status = status;
      await q('UPDATE bo_reader_credentials SET status = ? WHERE office = ? AND cred_hash = ?', [status, office, r.hash]);
      return { ok: true, row: publicRow(r) };
    },
    async unlink(office, ref) {
      const r = byRef(office, ref);
      if (!r) return { status: 404, error: 'No such card.' };
      rows.delete(k(office, r.hash));
      await q('DELETE FROM bo_reader_credentials WHERE office = ? AND cred_hash = ?', [office, r.hash]);
      return { ok: true };
    },
    /** The last taps of one card (by ref), newest first. */
    async taps(office, ref, limit = 20) {
      const r = byRef(office, ref);
      if (!r || !pool) return [];
      const [t] = await q('SELECT at, reader_id, purpose, outcome FROM bo_reader_taps WHERE office = ? AND cred_hash = ? ORDER BY at DESC LIMIT ?', [office, r.hash, limit]);
      return t.map((x) => ({ at: new Date(x.at).toISOString(), reader_id: x.reader_id, purpose: x.purpose, outcome: x.outcome }));
    },
  };
}

module.exports = { credentialOf, credentialStore, PURPOSES, HOLDERS, STATUSES };
