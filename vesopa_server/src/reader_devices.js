'use strict';

/**
 * Every Vesopa Reader there is, for admin.vesopa.com (owner, 2026-12-25: "this
 * device should be registered properly on the admin ... not every time it
 * connects, a single device can be registered in the admin once, and there we
 * can see what public key every device is using, and what they read last time.
 * So every data should be sent to the admin for the testing now").
 *
 * bo_vesopa_readers says which reader is paired to which venue. This is about
 * the device itself: one row for one piece of hardware (its id comes from the
 * chip's own MAC address), whatever venue it is at, however often it restarts
 * or is paired again.
 *
 *   bo_reader_devices   the device. It appears here the first time it says
 *                       hello; an admin presses Register once, and it stays
 *   bo_reader_reads     what each device read, newest kept 90 days
 *
 * What a read keeps: what kind of card, how it went, and a card number with
 * only its last four digits showing, except at a test venue
 * (reader_test_cards.js), where testers need to see all of it. A bank card is
 * its scheme and last four, as everywhere: the whole number never leaves the
 * reader.
 */

const KEEP_DAYS = 90;
const KEEP_IN_MEMORY = 100;
/** "Last seen" is written at most this often. */
const SEEN_MS = 60 * 1000;
const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);
const clean = (v, n) => clamp(String(v == null ? '' : v).replace(/[^\x20-\x7E]/g, ''), n);
const iso = (t) => (t ? new Date(t).toISOString() : null);

/** What a reader may say about its own hardware. */
function boardOf(v) {
  if (!v || typeof v !== 'object') return null;
  const b = {};
  if (clean(v.chip, 32)) b.chip = clean(v.chip, 32);
  if (/^(?:[0-9A-F]{2}:){5}[0-9A-F]{2}$/i.test(v.mac || '')) b.mac = v.mac.toUpperCase();
  for (const [k, max] of [['flash_kb', 1 << 20], ['heap', 1 << 24], ['block', 1 << 24], ['rssi', 0], ['up', 2 ** 31]]) {
    const n = Number(v[k]);
    if (v[k] != null && Number.isInteger(n) && n <= max && n >= -200) b[k] = n;
  }
  if (/^[0-9a-f]{16}$/.test(v.ota_key || '')) b.ota_key = v.ota_key;
  if (clean(v.reset, 24)) b.reset = clean(v.reset, 24);
  if (typeof v.nfc === 'boolean') b.nfc = v.nfc;
  return Object.keys(b).length ? b : null;
}

/** "105000123" as "•••• 0123": enough to tell two cards apart. */
const masked = (number) => {
  const s = clamp(number, 64);
  return s.length > 4 ? `•••• ${s.slice(-4)}` : s ? '••••' : null;
};

function deviceStore(pool, { now = () => Date.now() } = {}) {
  const q = (sql, args) => (pool ? pool.query(sql, args) : Promise.resolve([[]]));
  const write = (p) => p.catch((e) => console.warn('[reader_devices] could not save:', e.message));
  const rows = new Map();
  const reads = new Map();
  let added = 0;

  const ready = !pool ? Promise.resolve() : (async () => {
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_devices (
      reader_id VARCHAR(40) NOT NULL PRIMARY KEY,
      name VARCHAR(60) NULL,
      note VARCHAR(200) NULL,
      registered_at DATETIME(3) NULL,
      registered_by VARCHAR(191) NULL,
      first_seen_at DATETIME(3) NOT NULL,
      last_seen_at DATETIME(3) NULL,
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NULL,
      fw VARCHAR(24) NULL,
      ip VARCHAR(15) NULL,
      board TEXT NULL,
      last_read TEXT NULL,
      last_read_at DATETIME(3) NULL,
      read_count INT NOT NULL DEFAULT 0
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    await q(`CREATE TABLE IF NOT EXISTS bo_reader_reads (
      id BIGINT AUTO_INCREMENT PRIMARY KEY,
      reader_id VARCHAR(40) NOT NULL,
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      at DATETIME(3) NOT NULL,
      source VARCHAR(16) NOT NULL,
      kind VARCHAR(16) NOT NULL,
      outcome VARCHAR(12) NOT NULL,
      reason VARCHAR(32) NULL,
      card VARCHAR(80) NULL,
      message VARCHAR(200) NULL,
      fw VARCHAR(24) NULL,
      KEY reader_at (reader_id, at),
      KEY at (at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    const [all] = await q('SELECT * FROM bo_reader_devices');
    const json = (s) => { try { return s ? JSON.parse(s) : null; } catch { return null; } };
    const ms = (d) => (d ? new Date(d).getTime() : null);
    for (const r of all) {
      const live = rows.get(r.reader_id);  // said hello while this was being read
      rows.set(r.reader_id, {
        id: r.reader_id, name: r.name || null, note: r.note || null, registeredAt: ms(r.registered_at), registeredBy: r.registered_by || null,
        firstSeen: ms(r.first_seen_at), lastSeen: ms(r.last_seen_at), office: r.office || null, fw: r.fw || null, ip: r.ip || null,
        board: json(r.board), lastRead: json(r.last_read), lastReadAt: ms(r.last_read_at), readCount: Number(r.read_count) || 0, savedAt: 0,
        ...(live ? { lastSeen: live.lastSeen, office: live.office, fw: live.fw, ip: live.ip, board: live.board || json(r.board) } : {}),
      });
    }
  })().catch((e) => console.warn('[reader_devices] could not read the tables:', e.message));

  const save = (d) => {
    d.savedAt = now();
    write(q(`INSERT INTO bo_reader_devices (reader_id, first_seen_at, last_seen_at, office, fw, ip, board) VALUES (?, ?, ?, ?, ?, ?, ?)
      ON DUPLICATE KEY UPDATE last_seen_at = VALUES(last_seen_at), office = VALUES(office), fw = VALUES(fw), ip = VALUES(ip), board = VALUES(board)`,
    [d.id, new Date(d.firstSeen), new Date(d.lastSeen), d.office, d.fw, d.ip, d.board ? JSON.stringify(d.board) : null]));
  };

  return {
    ready,
    /** A reader said hello. The first time ever, it appears here, not registered yet. */
    hello(id, { office, fw, ip, board }) {
      const t = now();
      const isNew = !rows.has(id);
      if (isNew) rows.set(id, { id, name: null, note: null, registeredAt: null, registeredBy: null, firstSeen: t, lastSeen: t, office: null, fw: null, ip: null, board: null, lastRead: null, lastReadAt: null, readCount: 0, savedAt: 0 });
      const d = rows.get(id);
      const changed = isNew || d.office !== office || d.fw !== (fw || d.fw) || d.ip !== (ip || d.ip);
      Object.assign(d, { lastSeen: t, office, fw: fw || d.fw, ip: ip || d.ip, board: boardOf(board) || d.board });
      if (changed || t - d.savedAt >= SEEN_MS) save(d);
    },
    get: (id) => rows.get(id) || null,
    list: () => [...rows.values()],
    /** Registered once, by an admin. Again only changes its name and note. */
    async register(id, { name, note, by }) {
      const d = rows.get(id);
      if (!d) return null;
      if (!d.registeredAt) Object.assign(d, { registeredAt: now(), registeredBy: clamp(by, 191) || null });
      if (name !== undefined) d.name = clamp(name, 60) || null;
      if (note !== undefined) d.note = clamp(note, 200) || null;
      await q('UPDATE bo_reader_devices SET name = ?, note = ?, registered_at = ?, registered_by = ? WHERE reader_id = ?',
        [d.name, d.note, new Date(d.registeredAt), d.registeredBy, id]);
      return d;
    },
    /** One read: { office, source, kind, outcome, reason, card, message, fw }. */
    noteRead(id, r) {
      const at = now();
      const row = {
        at, office: clamp(r.office, 191), source: clamp(r.source, 16) || 'read', kind: clamp(r.kind, 16) || 'card', outcome: clamp(r.outcome, 12) || 'read',
        reason: clamp(r.reason, 32) || null, card: clamp(r.card, 80) || null, message: clamp(r.message, 200) || null, fw: clamp(r.fw, 24) || null,
      };
      const list = reads.get(id) || [];
      list.unshift(row);
      if (list.length > KEEP_IN_MEMORY) list.length = KEEP_IN_MEMORY;
      reads.set(id, list);
      write(q('INSERT INTO bo_reader_reads (reader_id, office, at, source, kind, outcome, reason, card, message, fw) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, row.office, new Date(at), row.source, row.kind, row.outcome, row.reason, row.card, row.message, row.fw]));
      if (++added % 200 === 1) write(q('DELETE FROM bo_reader_reads WHERE at < ?', [new Date(at - KEEP_DAYS * 24 * 3600 * 1000)]));
      const d = rows.get(id);
      if (!d) return;
      d.lastRead = { source: row.source, kind: row.kind, outcome: row.outcome, card: row.card, message: row.message };
      d.lastReadAt = at;
      d.readCount += 1;
      write(q('UPDATE bo_reader_devices SET last_read = ?, last_read_at = ?, read_count = read_count + 1 WHERE reader_id = ?', [JSON.stringify(d.lastRead), new Date(at), id]));
    },
    /** What it read, newest first. */
    async reads(id, limit = 50) {
      const n = Math.min(200, Math.max(1, Number(limit) || 50));
      const list = pool
        ? (await q('SELECT at, office, source, kind, outcome, reason, card, message, fw FROM bo_reader_reads WHERE reader_id = ? ORDER BY at DESC, id DESC LIMIT ?', [id, n]))[0]
        : (reads.get(id) || []).slice(0, n);
      return list.map((r) => ({ at: iso(r.at), office: r.office, source: r.source, kind: r.kind, outcome: r.outcome, reason: r.reason || null, card: r.card || null, message: r.message || null, fw: r.fw || null }));
    },
  };
}

module.exports = { deviceStore, boardOf, masked, iso };
