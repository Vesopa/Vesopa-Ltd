'use strict';

/**
 * Updates for the Vesopa Reader over the Wi-Fi (owner, 2026-12-23: "build the
 * Wi-Fi update with the Update button or update automatically").
 *
 * The newest firmware is two files put on the server by
 * vesopa_go/vesopa_reader/tool/release_firmware.py: latest.json and the .bin it
 * names, in vesopa_server/firmware/reader/ (or READER_FIRMWARE_DIR). They are
 * signed with Vesopa's own key, which is not on this server. Every reader
 * checks that signature itself (firmware ota_sign.h); it is checked here too,
 * so a bad release is never offered.
 *
 * Every released version is kept there (vesopa-reader-<version>.bin and .json,
 * put there by the workflow "Vesopa Reader - release"); latest.json is the
 * newest.
 *
 * A reader is updated when someone presses Update (back office, or Vesopa Go's
 * Vesopa Reader Connect), or by itself, outside the working hours chosen in
 * admin.vesopa.com (reader_policy.js): when a version is chosen there for
 * every registered reader, or "Update automatically" is on for this one. Both
 * are off until someone turns them on (owner's rule, 2026-10-20: venues update
 * when asked). Either way it starts only between payments and taps.
 *
 * The state is kept on the reader's row (bo_vesopa_readers), so a restart of
 * this server in the middle of an update loses nothing:
 *   wanted   asked for, given to the reader at its next hello
 *   sent     the reader has it: it goes quiet for about a minute
 *   done     the reader came back on the new version
 *   failed   it did not, and update_note says why; the old version still runs
 */

const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

// The same key as the firmware's ota_sign.h (test/reader-firmware.test.js checks that they match).
const PUBLIC_KEY = `-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEUC+ZCrzMB66/uAXH4osINMphmDnn
7OLglaI47d47neIt4uA6aV/CsrM1H95HOt1ZhXWbovuR0IePPy70X22dCQ==
-----END PUBLIC KEY-----
`;
const VERSION = /^\d{1,4}\.\d{1,4}\.\d{1,4}$/;
/** The reader's program slot (partitions.csv). */
const SLOT = 0x1F0000;
const LOOK_MS = 10 * 1000;
/** A reader gone this long after it took an update is not coming back by itself. */
const QUIET_MS = 10 * 60 * 1000;
const RETRY_MS = 30 * 1000;
const MAX_TRIES = 3;
/** "Update automatically" waits for the reader to have been unused this long. */
const IDLE_MS = 10 * 60 * 1000;

/** Is version a newer than b? False when either is not a version. */
function newer(a, b) {
  if (!VERSION.test(a || '') || !VERSION.test(b || '')) return false;
  const x = a.split('.').map(Number);
  const y = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i];
  return false;
}

const signedText = (m) => `vesopa-reader-fw-v1|${m.version}|${m.size}|${m.sha256}`;

/** The newest release on this server, checked; null when there is none or it is not right. */
function firmwareStore({ dir = process.env.READER_FIRMWARE_DIR || path.join(__dirname, '..', 'firmware', 'reader'), publicKey = PUBLIC_KEY, now = () => Date.now() } = {}) {
  let looked = -Infinity;
  let stamp = '';
  let latest = null;
  function read() {
    const manifest = path.join(dir, 'latest.json');
    let st;
    try { st = fs.statSync(manifest); } catch { stamp = ''; latest = null; return; }
    const s = `${st.mtimeMs}|${st.size}`;
    if (s === stamp) return;
    try {
      const m = JSON.parse(fs.readFileSync(manifest, 'utf8'));
      if (!VERSION.test(m.version) || m.file !== path.basename(String(m.file)) || !/^[0-9a-f]{64}$/.test(m.sha256)) throw new Error('not a release');
      const data = fs.readFileSync(path.join(dir, m.file));
      if (data.length !== m.size || crypto.createHash('sha256').update(data).digest('hex') !== m.sha256) throw new Error('the file does not match latest.json');
      if (!crypto.verify('sha256', Buffer.from(signedText(m)), publicKey, Buffer.from(String(m.sig), 'base64'))) throw new Error('not signed by Vesopa');
      latest = { version: m.version, size: m.size, sha256: m.sha256, sig: m.sig, notes: String(m.notes || '').slice(0, 300), releasedAt: m.released_at || null, data };
      stamp = s;
    } catch (e) {
      // Not remembered as read: the .bin may still be on its way up.
      latest = null;
      stamp = '';
      console.warn('[reader_firmware] the release on this server is not offered:', e.message);
    }
  }
  /** version -> its manifest, once its signature has been checked; the file is checked when it is asked for. */
  const known = new Map();
  let listed = -Infinity;
  let files = new Set();
  function look() {
    if (now() - listed < LOOK_MS) return;
    listed = now();
    let names = [];
    try { names = fs.readdirSync(dir); } catch { /* no release yet */ }
    files = new Set(names);
    for (const name of names) {
      const v = (/^vesopa-reader-(\d{1,4}\.\d{1,4}\.\d{1,4})\.json$/.exec(name) || [])[1];
      if (!v || known.has(v)) continue;
      try {
        const m = JSON.parse(fs.readFileSync(path.join(dir, name), 'utf8'));
        if (m.version !== v || !/^[0-9a-f]{64}$/.test(m.sha256) || !crypto.verify('sha256', Buffer.from(signedText(m)), publicKey, Buffer.from(String(m.sig), 'base64'))) throw new Error('not signed by Vesopa');
        known.set(v, { version: v, size: m.size, sha256: m.sha256, sig: m.sig, notes: String(m.notes || '').slice(0, 300), releasedAt: m.released_at || null });
      } catch (e) {
        console.warn(`[reader_firmware] ${name} is not offered:`, e.message);
      }
    }
  }
  return {
    latest() {
      if (now() - looked >= LOOK_MS) { looked = now(); read(); }
      return latest;
    },
    /** Every version kept here, newest first, without the files. */
    list() {
      look();
      const all = new Map([...known].filter(([v]) => files.has(`vesopa-reader-${v}.bin`)));
      const l = this.latest();
      if (l && !all.has(l.version)) all.set(l.version, { ...l, data: undefined });
      return [...all.values()].sort((a, b) => (newer(a.version, b.version) ? -1 : 1));
    },
    /** One version with its file, checked; null when it is not here or not right. */
    get(version) {
      const l = this.latest();
      if (l && l.version === version) return l;
      look();
      const m = known.get(version);
      if (!m) return null;
      try {
        const data = fs.readFileSync(path.join(dir, `vesopa-reader-${version}.bin`));
        if (data.length === m.size && crypto.createHash('sha256').update(data).digest('hex') === m.sha256) return { ...m, data };
      } catch { /* gone */ }
      return null;
    },
    /**
     * A release put here from admin.vesopa.com (owner, 2026-12-25): the two
     * files release_firmware.py makes. The signature is checked first, with
     * the same key the readers hold, so nothing Vesopa did not sign is kept.
     * { ok, version } or { status, error }.
     */
    put(m, data) {
      const no = (error) => ({ status: 400, error });
      if (!m || typeof m !== 'object' || !VERSION.test(m.version || '') || !/^[0-9a-f]{64}$/.test(m.sha256 || '')) return no('latest.json is not a reader release.');
      if (!Buffer.isBuffer(data) || data[0] !== 0xe9 || data.length > SLOT) return no('That .bin is not a reader program. Use the vesopa-reader-<version>.bin that release_firmware.py made.');
      if (data.length !== m.size || crypto.createHash('sha256').update(data).digest('hex') !== m.sha256) return no('The two files do not belong together: the .bin is not the one latest.json describes.');
      let signed = false;
      try { signed = crypto.verify('sha256', Buffer.from(signedText(m)), publicKey, Buffer.from(String(m.sig), 'base64')); } catch { /* not a signature */ }
      if (!signed) return no('Not signed by Vesopa, so no reader would take it.');
      if (!data.includes(`vesopa-reader-fw:${m.version}\0`)) return no(`The program inside is not version ${m.version}.`);
      const old = this.latest();
      if (old && !newer(m.version, old.version)) return { status: 409, error: `Version ${old.version} is already here. A release must be newer.` };
      const file = `vesopa-reader-${m.version}.bin`;
      const manifest = { version: m.version, size: m.size, sha256: m.sha256, sig: String(m.sig), file, notes: String(m.notes || '').slice(0, 300), released_at: String(m.released_at || '').slice(0, 30) || new Date(now()).toISOString() };
      fs.mkdirSync(dir, { recursive: true });
      // The program first and whole, then what names it: a reader is never offered half a file.
      const said = `${JSON.stringify(manifest, null, 1)}\n`;
      for (const [name, body] of [[file, data], [file.replace(/bin$/, 'json'), said], ['latest.json', said]]) {
        fs.writeFileSync(path.join(dir, `${name}.part`), body);
        fs.renameSync(path.join(dir, `${name}.part`), path.join(dir, name));
      }
      looked = -Infinity;
      listed = -Infinity;
      return { ok: true, version: m.version };
    },
  };
}

/**
 * The update of each reader. `store` is vesopa_reader.js's readerStore; the
 * reader object is its in-memory one ({ fw, ota, jobs, socket, usedAt, ... }).
 */
function readerUpdates({ store, firmware = firmwareStore(), now = () => Date.now(), policy = null, registered = () => false }) {
  /** The version a reader goes to: the one chosen in admin.vesopa.com, else the newest. */
  function goal() {
    const v = policy ? policy.get().version : 'none';
    if (v === 'none' || v === 'newest') return firmware.latest();
    return firmware.list().find((x) => x.version === v) || null;
  }
  /** Does this reader update by itself? 'all': chosen for every registered one; 'reader': for it alone. */
  const byItself = (row, r) => (policy && policy.get().version !== 'none' && registered(r.id) ? 'all' : row.autoUpdate ? 'reader' : null);
  const rowOf = (r) => store.get(r.office, r.id);
  const save = (r, u) => store.setUpdate(r.office, r.id, u);
  const idle = (r) => ![...r.jobs.values()].some((j) => j.state !== 'done');
  const overdue = (row) => row.updateState === 'sent' && now() - (row.updateAt || 0) > QUIET_MS;

  /** What a reader is given: the release, without the file. */
  const offer = (l) => ({ version: l.version, size: l.size, sha256: l.sha256, sig: l.sig });

  /** It is fetching the file: a slow download, taken up again and again, is not a reader that went missing. */
  function fetching(r) {
    const row = rowOf(r);
    if (row && row.updateState === 'sent') save(r, { updateAt: now() });
  }

  /** Is the reader away updating itself now? */
  function busy(r) {
    const row = rowOf(r);
    return !!row && row.updateState === 'sent' && !overdue(row);
  }

  /** The offer to give this reader now, or null. Giving it counts as a try. */
  function take(r) {
    const row = rowOf(r);
    const l = goal();
    if (!row || row.updateState !== 'wanted' || !r.ota || !l || !idle(r)) return null;
    if (row.updateTries > 0 && now() - (row.updateAt || 0) < RETRY_MS) return null;
    if (!newer(l.version, r.fw)) { save(r, { updateState: null, updateNote: null }); return null; }
    save(r, { updateState: 'sent', updateTo: l.version, updateAt: now(), updateTries: (row.updateTries || 0) + 1 });
    return offer(l);
  }

  function failed(r, row, note, retry) {
    const again = retry && (row.updateTries || 0) < MAX_TRIES;
    save(r, { updateState: again ? 'wanted' : 'failed', updateNote: note, updateAt: now() });
  }

  /**
   * After every hello (the reader's firmware is already on `r.fw`). [fresh]: the
   * first on a new connection, or one over HTTPS, so a reader that was away has
   * come back. Returns the offer to give the reader, or null.
   */
  function hello(r, b, { fresh }) {
    r.ota = b.ota === 1 || b.ota === true;
    const row = rowOf(r);
    if (!row) return null;
    const l = goal();
    if (row.updateTo && (r.fw === row.updateTo || newer(r.fw, row.updateTo))) {
      if (row.updateState && row.updateState !== 'done') save(r, { updateState: 'done', updateNote: null, updateAt: now() });
    } else if (b.ota_error) {
      const note = String(b.ota_error).replace(/[^\x20-\x7E]/g, '').slice(0, 140);
      // Only for an update this server gave it: a reader set back by hand has nothing to answer for.
      if (['sent', 'wanted', 'failed'].includes(row.updateState)) failed(r, row, note, b.ota_retry === true);
    } else if (row.updateState === 'sent' && fresh && !b.ota_wait) {
      failed(r, row, 'The update did not finish (was the reader unplugged?)', true);
    }
    // By itself: each version once, outside the working hours, when the reader has not been used for a while.
    if (byItself(row, r) && (!policy || policy.mayStart(r.office)) && r.ota && l && newer(l.version, r.fw) && row.updateTo !== l.version
      && !['wanted', 'sent'].includes(row.updateState) && now() - (r.usedAt || 0) >= IDLE_MS && idle(r)) {
      save(r, { updateState: 'wanted', updateTo: l.version, updateNote: null, updateAt: now(), updateTries: 0 });
    }
    return take(r);
  }

  /** Update pressed. Null when it is under way, else [http status, error]. */
  function request(r, online) {
    const row = r && rowOf(r);
    if (!row || row.revokedAt) return [404, 'No such reader.'];
    if (!online) return [409, 'That reader is not online. Is it plugged in and on the Wi-Fi?'];
    const l = goal();
    if (!l || !newer(l.version, r.fw)) return [409, 'This reader already has the newest version.'];
    if (!r.ota) return [409, 'This reader needs one update by USB cable first. After that it updates over the Wi-Fi.'];
    if (row.updateState === 'wanted' || busy(r)) return null;
    save(r, { updateState: 'wanted', updateTo: l.version, updateNote: null, updateAt: now(), updateTries: 0 });
    return null;
  }

  /** For the back office and Vesopa Go. */
  function view(row, r) {
    const l = goal();
    const fw = (r && r.fw) || null;
    const late = overdue(row);
    return {
      latest: l ? l.version : null,
      notes: l ? l.notes : null,
      available: !!(l && fw && newer(l.version, fw)),
      over_wifi: !!(r && r.ota),
      auto: !!row.autoUpdate,
      by_itself: r ? byItself(row, r) : null,
      state: late ? 'failed' : row.updateState || null,
      version: row.updateTo || null,
      note: late ? 'The reader has not come back since the update started. Unplug it and plug it in again.' : row.updateNote || null,
      at: row.updateAt ? new Date(row.updateAt).toISOString() : null,
    };
  }

  return { hello, take, request, busy, fetching, view, latest: goal, list: () => firmware.list(), file: (version) => firmware.get(version), put: (m, data) => firmware.put(m, data) };
}

module.exports = { firmwareStore, readerUpdates, newer, signedText, PUBLIC_KEY };
