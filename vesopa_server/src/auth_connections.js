/**
 * Tells auth.vesopa.com which services a venue has connected here, such as
 * Xero, so that "Connected apps" there can show them (owner, 2026-12-25).
 *
 * Auth never reads this database, so it is told: the venue, the name of its
 * account at the service, whether it still works, and the addresses of the
 * people who may see that (the venue's back office logins who may manage it,
 * and whoever connected it). Never a token.
 *
 * Told when something changes, and all of them again after a start and every
 * hour. That is what puts right a message auth missed, and a login that was
 * added or closed since. Nobody waits for it and nothing it does can fail
 * them: with auth down, or no client for it in .env, the service itself works
 * the same.
 *
 * One of these per service (src/xero.js has the first):
 *   service     the name auth knows it by
 *   permission  the back office permission to manage it
 *   page        where that is done, in full
 *   offices()   every venue that has, or had, a connection
 *   read(o)     { state: 'connected' | 'reconnect' | 'none', account, by } or null
 */
'use strict';

const { authConfig } = require('./venue_provision');
const { parsePermissions } = require('./permissions');

const AFTER_START = 20 * 1000;
const EVERY = 60 * 60 * 1000;

function authConnections({ pool, service, permission, page, offices, read, fetchImpl = fetch, env = process.env, log = console }) {
  // Only the live back office speaks for a venue: a staging copy of its
  // database would tell people about connections that are not theirs.
  const on = () => {
    const c = authConfig(env);
    return Boolean(c.clientId && c.clientSecret && page()
      && !/\/\/staging\./.test(`${env.BACKOFFICE_URL || ''} ${env.XERO_REDIRECT_URI || ''}`));
  };

  async function linkedTo(officeId) {
    try {
      return (await pool.query('SELECT user_id FROM bo_user_sites WHERE office_id = ?', [officeId]))[0].map((r) => r.user_id);
    } catch (e) {
      if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
      return [];
    }
  }

  async function entry(office) {
    const now = (await read(office)) || { state: 'none' };
    if (now.state === 'none') return { service, venue_email: office, state: 'none' };
    const [[venue]] = await pool.query('SELECT id, name FROM offices WHERE contact_email = ? LIMIT 1', [office]);
    // Its own logins, and those let into it as another of their sites (sites.js).
    // A venue from before venues had a row of their own is its one login.
    const [logins] = await pool.query(
      `SELECT u.email, r.id AS role_id, r.permissions
         FROM backoffice_users u LEFT JOIN bo_user_roles r ON r.id = u.role_id
        WHERE u.approved = 'Y' AND ${venue ? '(u.office_id = ? OR u.id IN (?))' : 'u.email = ?'}`,
      venue ? [venue.id, [0, ...await linkedTo(venue.id)]] : [office]);
    // No role is every permission, as in the back office (permissions.js).
    const people = logins.filter((u) => !u.role_id || parsePermissions(u.permissions).includes(permission)).map((u) => u.email);
    if (now.by) {
      const [[who]] = await pool.query("SELECT email FROM backoffice_users WHERE email = ? AND approved = 'Y' LIMIT 1", [now.by]);
      if (who) people.push(who.email);
    }
    return {
      service,
      venue_email: office,
      venue_name: (venue && venue.name) || office,
      account_name: now.account || '',
      state: now.state,
      manage_url: page(),
      people: [...new Set(people)].slice(0, 100),
    };
  }

  async function send(office) {
    const c = authConfig(env);
    const res = await fetchImpl(`${c.issuer}/api/app/venue-connections`, {
      method: 'POST',
      headers: {
        Authorization: `Basic ${Buffer.from(`${encodeURIComponent(c.clientId)}:${encodeURIComponent(c.clientSecret)}`).toString('base64')}`,
        Accept: 'application/json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ connections: [await entry(office)] }),
      signal: AbortSignal.timeout(10000),
    });
    if (!res.ok) {
      // Auth says which part it refused, never the value.
      const why = await res.json().then((r) => String(r.error_description || '').slice(0, 200)).catch(() => '');
      throw new Error(`auth.vesopa.com answered ${res.status}${why && `: ${why}`}`);
    }
  }

  // One at a time, each read as it is sent: what auth hears last is what is so.
  const waiting = new Set();
  let running = null;
  let quiet = false; // said once, not every hour, until it works again
  async function run() {
    for (const office of waiting) {
      waiting.delete(office);
      try {
        await send(office);
        quiet = false;
      } catch (e) {
        if (!quiet) log.warn(`[auth-connections] ${service}: ${e.message}`);
        quiet = true;
      }
    }
    running = null;
  }

  /** This venue's connection changed. Returns at once. */
  function tell(office) {
    if (!office || !on()) return;
    waiting.add(office);
    running ||= Promise.resolve().then(run);
  }

  async function tellAll() {
    if (!on()) return;
    try { for (const office of await offices()) tell(office); } catch (e) { log.warn(`[auth-connections] ${service}: ${e.message}`); }
  }

  function start() {
    setTimeout(tellAll, AFTER_START).unref();
    setInterval(tellAll, EVERY).unref();
  }

  /** For tests: everything told so far has been sent. */
  const settled = async () => { while (running) await running; };

  return { tell, tellAll, start, settled };
}

module.exports = { authConnections };
