/**
 * Who can sign in to a venue's apps, run from admin.vesopa.com alone.
 *
 * Owner, 2026-12-09: "from admin.vesopa.com we add a new venue and it should
 * work properly without touching anything in auth.vesopa.com". The venue apps
 * on auth.vesopa.com (back office, till, kitchen screen, customer display,
 * kiosk) do not let people join on their own, so a venue's manager used to be
 * turned away until somebody added them there as well (Alltwen RFC's manager,
 * the same day).
 *
 * Now:
 *   * every venue's own email is let in automatically (sync(), every 10
 *     minutes, and whenever the venue's page is opened), with the manager
 *     roles. An address with no Vesopa account yet gets one, unconfirmed:
 *     the emailed code at its first sign-in confirms it.
 *   * the venue page's "Who can sign in" card shows each address and lets an
 *     admin let in another address or take one out.
 *
 * What an admin took out here stays out: sync() never lets back in an address
 * removed here (adm_venue_people.removed_at), nor one somebody suspended or
 * removed on auth.vesopa.com itself.
 */
const db = require('./db');
const auth = require('./apps/auth');
const audit = require('./audit');

let tableReady = null;
function ready() {
  tableReady = tableReady || db.run(
    `CREATE TABLE IF NOT EXISTS adm_venue_people (
       venue_id   INT UNSIGNED NOT NULL,
       email      VARCHAR(255) NOT NULL,
       added_by   VARCHAR(190) NULL,
       added_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
       removed_at DATETIME NULL,
       removed_by VARCHAR(190) NULL,
       PRIMARY KEY (venue_id, email)
     ) DEFAULT CHARSET=utf8mb4`
  ).catch((e) => { tableReady = null; throw e; });
  return tableReady;
}

const clean = (e) => String(e || '').trim().toLowerCase().slice(0, 255);
const validEmail = (e) => /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(e);

/** Nobody has ever been let in or taken out: all venue apps without a membership. */
function untouched(person) {
  const states = Object.values(person.apps || {}).map((a) => a.status);
  return person.valid && !states.some((s) => s === 'suspended' || s === 'removed') && states.some((s) => s == null);
}

async function rows(venueId) {
  await ready();
  return db.all('SELECT * FROM adm_venue_people WHERE venue_id = ? ORDER BY added_at', [Number(venueId)]);
}

/** The venue's people, with what auth.vesopa.com says about each. */
async function people(venue) {
  const extra = await rows(venue.id);
  const emails = [];
  if (venue.email) emails.push(clean(venue.email));
  for (const r of extra) if (!emails.includes(r.email)) emails.push(r.email);
  const removed = new Set(extra.filter((r) => r.removed_at).map((r) => r.email));
  if (!emails.length || !auth.connected()) return { people: [], connected: auth.connected() };
  const found = await auth.status(emails.filter(validEmail));
  return {
    connected: true,
    people: found.map((p) => ({ ...p, venueEmail: p.email === clean(venue.email), removedHere: removed.has(p.email) })),
  };
}

async function grant(who, venue, email) {
  const e = clean(email);
  if (!validEmail(e)) throw Object.assign(new Error('That does not look like an email address.'), { status: 400 });
  await ready();
  try {
    const person = await auth.grant(e, who.email);
    await db.run(
      `INSERT INTO adm_venue_people (venue_id, email, added_by) VALUES (?, ?, ?)
       ON DUPLICATE KEY UPDATE removed_at = NULL, removed_by = NULL, added_by = VALUES(added_by), added_at = CURRENT_TIMESTAMP`,
      [Number(venue.id), e, String(who.email).slice(0, 190)]
    );
    await audit.record({ actor: who.email, action: 'access.grant', app: 'auth', venueId: venue.id, venueName: venue.name, detail: { email: e, created_account: !!person.created_account } });
    return person;
  } catch (err) {
    await audit.record({ actor: who.email, action: 'access.grant', app: 'auth', venueId: venue.id, venueName: venue.name, detail: { email: e, error: err.message }, ok: false });
    throw err;
  }
}

async function remove(who, venue, email) {
  const e = clean(email);
  if (!validEmail(e)) throw Object.assign(new Error('That does not look like an email address.'), { status: 400 });
  await ready();
  await auth.remove(e, who.email);
  await db.run(
    `INSERT INTO adm_venue_people (venue_id, email, added_by, removed_at, removed_by) VALUES (?, ?, NULL, UTC_TIMESTAMP(), ?)
     ON DUPLICATE KEY UPDATE removed_at = UTC_TIMESTAMP(), removed_by = VALUES(removed_by)`,
    [Number(venue.id), e, String(who.email).slice(0, 190)]
  );
  await audit.record({ actor: who.email, action: 'access.remove', app: 'auth', venueId: venue.id, venueName: venue.name, detail: { email: e } });
}

const SYNC_ACTOR = 'access@admin.vesopa.com';

/**
 * Let every venue's own email in, where nobody has decided otherwise. Venues
 * that are not active are left alone. Returns how many were let in.
 */
async function sync(venues) {
  if (!auth.connected()) return 0;
  await ready();
  const removed = new Set((await db.all('SELECT venue_id, email FROM adm_venue_people WHERE removed_at IS NOT NULL'))
    .map((r) => `${r.venue_id} ${r.email}`));
  const wanted = new Map();
  for (const v of venues || []) {
    const e = clean(v.email);
    if (!validEmail(e) || e.endsWith('.invalid')) continue;
    if (v.status && v.status !== 'active') continue;
    if (removed.has(`${v.id} ${e}`)) continue;
    if (!wanted.has(e)) wanted.set(e, v);
  }
  const emails = [...wanted.keys()];
  let granted = 0;
  for (let i = 0; i < emails.length; i += 50) {
    // eslint-disable-next-line no-await-in-loop
    const found = await auth.status(emails.slice(i, i + 50));
    for (const p of found.filter(untouched)) {
      const v = wanted.get(p.email);
      try {
        // eslint-disable-next-line no-await-in-loop
        await grant({ email: SYNC_ACTOR }, v, p.email);
        granted += 1;
      } catch (e) {
        console.warn(`[venue_access] ${v.id}:`, e.message);
      }
    }
  }
  return granted;
}

module.exports = { people, grant, remove, sync, untouched, SYNC_ACTOR };
