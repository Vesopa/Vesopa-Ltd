/**
 * Which venues are which (the owner, 2026-12-25): "All the no devices venue are
 * the non activated venue. Which should not be shown with the activated venue."
 *
 *   ACTIVATED       a device has signed in at least once, or it has made a sale
 *     In use          a device heard from or a sale in the last 15 x 24 hours
 *     Not active      neither in that time
 *     Paused          paused by Vesopa
 *   NOT ACTIVATED   neither, ever: most are free trials that never started
 *
 * This is the one place that decides. The words are only how the console shows
 * a venue: nothing is paused, removed or stopped by them. The facts come from
 * the back office (vesopa_server/src/admin_overview.js); an older back office
 * does not send them, and then nothing is sorted (sorted() is false).
 */
const DAYS = 15;
const DAY = 86400e3;
const WORDS = { in_use: 'In use', not_active: 'Not active', paused: 'Paused', not_activated: 'Not activated' };
const ORDER = Object.keys(WORDS);

const sorted = (o) => Boolean(o && o.recent_days);
const activated = (v) => Boolean(v.device_ever || v.sale_ever);
const usedLately = (v, now = Date.now()) => Boolean(v.last_used_at) && now - new Date(v.last_used_at).getTime() <= DAYS * DAY;

function groupOf(v, now) {
  if (!activated(v)) return 'not_activated';
  if (v.status === 'paused') return 'paused';
  return v.status !== 'archived' && usedLately(v, now) ? 'in_use' : 'not_active';
}

/** Somebody pays and has not started: the one kind of not activated venue to ring today. (Not one that has closed.) */
const paysUnstarted = (v) => !activated(v) && Boolean(v.paying) && v.status !== 'archived';

// ---- The lists on the Venues page ---------------------------------------------

/** The chips over the activated list, in their order. The words after a count, then who is in it. */
const SHOW = {
  'in-use': { label: 'In use', says: `used in the last ${DAYS} days`, has: (v) => groupOf(v) === 'in_use' },
  'not-active': { label: 'Not active', says: `not used in the last ${DAYS} days`, has: (v) => groupOf(v) === 'not_active' },
  paused: { label: 'Paused', says: 'paused, or with something paused', has: (v) => v.status === 'paused' || v.holds.length > 0 },
  owing: { label: 'Invoice overdue', says: 'with an invoice overdue', has: (v) => v.overdue.count > 0 },
  offline: { label: 'No device online', says: 'with no device online now', has: (v) => v.device_count > 0 && v.online === 0 },
  all: { label: 'All activated', says: 'activated', has: () => true },
};
const NEW = 'not-activated';
/** The filters a venue that never started can fit too: said in a line under the list, never put in it. */
const EITHER = ['paused', 'owing'];

const plain = (s) => String(s == null ? '' : s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
/** Every word typed is in the name, the email or the number. */
function matches(v, q) {
  const text = plain(`${v.name} ${v.email} ${v.id}`);
  return plain(q).split(/\s+/).filter(Boolean).every((w) => text.includes(w));
}

const time = (iso) => (iso ? new Date(iso).getTime() : 0);
const byName = (a, b) => String(a.name).localeCompare(String(b.name));
const starsFirst = (stars) => (a, b) => Number(stars.has(Number(b.id))) - Number(stars.has(Number(a.id)));
/** The most taken in the last 15 days, then the last used. */
const busiest = (a, b) => (b.recent.total_minor - a.recent.total_minor) || (time(b.last_used_at) - time(a.last_used_at)) || byName(a, b);
/** Those who pay first, then the newest. */
const newest = (a, b) => (Number(paysUnstarted(b)) - Number(paysUnstarted(a))) || (time(b.created_at) - time(a.created_at)) || byName(a, b);

/**
 * The Venues page: the two areas, never mixed in one list.
 *
 *   counts   how many are activated and how many are not
 *   chips    the activated area's filters, each with its number
 *   lists    [{ area, rows }]: one, or both when something was looked for
 *   others   how many not activated venues fit the open filter (paused, owing)
 *   part     the filter that narrows the not activated to those (`only`)
 */
function lists(venues, { q = '', show = 'in-use', only = '', stars = new Set() } = {}) {
  const order = (rows, by) => [...rows].sort((a, b) => starsFirst(stars)(a, b) || by(a, b));
  const on = venues.filter(activated);
  const off = venues.filter((v) => !activated(v));
  const area = show === NEW ? NEW : 'activated';
  const filter = SHOW[show] || SHOW['in-use'];
  // A search looks everywhere. Only an old address (/venues?show=paused&q=...) narrows it.
  const narrow = q && ['paused', 'owing', 'offline'].includes(show) ? filter.has : null;
  const part = !q && area === NEW && EITHER.includes(only) ? SHOW[only] : null;
  let rowsOn = [];
  let rowsOff = [];
  if (q) {
    rowsOn = on.filter((v) => matches(v, q) && (!narrow || narrow(v)));
    rowsOff = off.filter((v) => matches(v, q) && (!narrow || narrow(v)));
  } else if (area === NEW) rowsOff = part ? off.filter(part.has) : off;
  else rowsOn = on.filter(filter.has);
  const out = [{ area: 'activated', rows: order(rowsOn, busiest) }, { area: NEW, rows: order(rowsOff, newest) }];
  return {
    area, narrow: narrow ? filter : null, filter, part,
    others: !q && EITHER.includes(show) ? off.filter(filter.has).length : 0,
    counts: { activated: on.length, [NEW]: off.length },
    chips: Object.entries(SHOW).map(([key, s]) => ({ key, label: s.label, n: on.filter(s.has).length })),
    lists: out.filter((l) => l.rows.length || (!q && l.area === area)),
  };
}

/** What the box in the top bar looks through: starred first, then in this file's order of groups. */
function finder(venues, stars = new Set(), known = true) {
  const rows = venues.map((v) => ({ id: v.id, name: v.name, email: v.email, group: known ? groupOf(v) : null }));
  return rows.sort((a, b) => starsFirst(stars)(a, b) || (ORDER.indexOf(a.group) - ORDER.indexOf(b.group)) || byName(a, b));
}

// ---- In words ------------------------------------------------------------------

const london = (t) => new Date(t).toLocaleDateString('en-CA', { timeZone: 'Europe/London' });
/** "2 November", with its year when that is not this one. */
function day(at, now = Date.now()) {
  const d = london(at);
  const year = d.slice(0, 4) === london(now).slice(0, 4) ? {} : { year: 'numeric' };
  return new Date(`${d}T12:00:00Z`).toLocaleDateString('en-GB', { timeZone: 'UTC', day: 'numeric', month: 'long', ...year });
}

/** "Used today", "3 days ago", "Last used 2 November". */
function lastUsed(v, now = Date.now()) {
  if (!v.last_used_at) return activated(v) ? 'More than a year ago' : 'Never used';
  const n = Math.round((Date.parse(london(now)) - Date.parse(london(v.last_used_at))) / DAY);
  if (n <= 0) return 'Used today';
  if (n === 1) return 'Used yesterday';
  // As the rule counts it, so "15 days ago" is never said of one that is not active.
  return usedLately(v, now) ? `${n} days ago` : `Last used ${day(v.last_used_at, now)}`;
}

/** What a venue is on. */
function planWords(v, now = Date.now()) {
  if (v.paying) return 'Paying';
  if (v.trial) return !v.trial.ends_on ? 'Free trial' : `${v.trial.over ? 'Trial ended' : 'Free trial until'} ${day(v.trial.ends_on, now)}`;
  return v.paid_ever ? 'Paid before, not now' : 'Nothing paid yet';
}

module.exports = { DAYS, WORDS, ORDER, SHOW, NEW, EITHER, sorted, activated, usedLately, groupOf, paysUnstarted, matches, lists, finder, busiest, day, lastUsed, planWords };
