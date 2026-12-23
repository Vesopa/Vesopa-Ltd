/**
 * Which rows of epos_play_alexa_devices are one Echo (owner, 2026-12-23: "I
 * have only one Echo Show 5. Why is it showing 3?").
 *
 * Amazon never says. An Echo has a different id in each skill, so one Echo used
 * with three names is three rows; and it is given new ids (its own and its
 * Amazon account's userId) each time a skill is switched off and on again, so
 * its row from before stays behind and is never used again. What we go by:
 *
 *  DEAD, removed (play_alexa.js arrived()). Within one skill every Echo of an
 *  Amazon account has the same userId, and a connection is one Amazon account.
 *  So when an Echo comes with a new userId, the rows of the same connection and
 *  skill that carry another one are from before, and cannot be used again.
 *
 *  OLDER, left out of the list but kept (isOlder). With no such proof: a row of
 *  the same skill, from the same connection or person, silent for 12 hours, and
 *  another came after it went silent, on an Echo of the same size. It may still
 *  be a real second Echo that is only asleep, so nothing is removed: it is back
 *  on the list at its next word, or when somebody says it is an Echo of its own.
 *
 *  ONE ECHO (`echo`, the same on each of its rows). Two rows of one skill are
 *  never one Echo. A code made for a particular Echo settles it, and so does
 *  the owner. Otherwise the first time a name is used it is taken to be on the
 *  Echo of the same size, without that name yet, that was used most recently:
 *  somebody at an Echo says one name and then the other. It is decided once and
 *  kept, so the list does not change as the screens are used. If both then show
 *  a screen at the same time they are two Echos, and are separated.
 *
 *  `echo` is NULL until something settles it, then:
 *    x…     taken to be one Echo, as above
 *    t…     told so: by a code, or by the owner
 *    own-…  the owner (or two screens at once) says it is on its own
 *    old-…  another row has taken its place on the same Echo
 */
'use strict';

const crypto = require('crypto');

const SILENT_MS = 12 * 3600000;
const time = (d) => (d ? new Date(d).getTime() : 0);
const seen = (r) => time(r.last_seen) || time(r.linked_at);
/** Rows from before there were three skills are the Customer Display's. */
const skillOf = (r) => r.skill || 'customer';
const starts = (r, mark) => String(r.echo || '').startsWith(mark);
const newKey = (mark) => `${mark}${crypto.randomBytes(8).toString('hex')}`;

const sameOwner = (a, b) => (a.link_id || null) === (b.link_id || null) || Boolean(a.link_id && b.link_id && a.linked_by && a.linked_by === b.linked_by);

function isOlder(r, rows, at) {
  if (starts(r, 'old-')) return true;
  if (starts(r, 'own-') || at - seen(r) < SILENT_MS) return false;
  return rows.some((n) => n.id > r.id && skillOf(n) === skillOf(r) && sameOwner(n, r)
    && !(n.user_hash && n.user_hash === r.user_hash) // the same account now: two Echos
    // No size: not seen since sizes were kept. One that is seen now may be it.
    && ((n.shape || null) === (r.shape || null) || Boolean(!r.shape && n.user_hash))
    && time(n.linked_at) >= seen(r));
}

/** { echos: [{ key, rows }], older: [row] }. Each Echo's rows are the most recently used first. */
function echosOf(rows, at) {
  const older = rows.filter((r) => isOlder(r, rows, at));
  const by = new Map();
  for (const r of rows.filter((x) => !older.includes(x)).sort((a, b) => seen(b) - seen(a) || b.id - a.id)) {
    let key = r.echo || `e${r.id}`;
    if (by.has(key) && by.get(key).some((x) => skillOf(x) === skillOf(r))) key = `e${r.id}`;
    by.set(key, [...(by.get(key) || []), r]);
  }
  const first = (e) => Math.min(...e.rows.map((r) => time(r.linked_at)));
  const echos = [...by].map(([key, list]) => ({ key, rows: list })).sort((a, b) => first(a) - first(b) || Math.min(...a.rows.map((r) => r.id)) - Math.min(...b.rows.map((r) => r.id)));
  return { echos, older };
}

const shapeOf = (e) => (e.rows.find((r) => r.shape) || {}).shape || null;

/** The Echo a name just used for the first time is taken to be on, or null. `quietFor`: it has been silent at least this long. */
function likelyEcho(row, rows, at, quietFor = 0) {
  if (!row.shape) return null;
  return echosOf(rows, at).echos
    .filter((e) => !e.rows.some((r) => r.id === row.id || skillOf(r) === skillOf(row) || starts(r, 'own-')))
    .filter((e) => shapeOf(e) === row.shape && at - seen(e.rows[0]) >= quietFor)
    .sort((a, b) => seen(b.rows[0]) - seen(a.rows[0]))[0] || null;
}

module.exports = { echosOf, likelyEcho, isOlder, skillOf, shapeOf, seen, starts, newKey };
