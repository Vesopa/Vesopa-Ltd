/**
 * A venue that registers itself gets its Vesopa apps (owner, 2026-12-12).
 *
 * WHY. souvikislam4@gmail.com started an Enterprise trial on vesopaepos.com
 * and was then turned away twice: auth.vesopa.com said the account "has just
 * not been given access to Vesopa Back Office", and the till said "There is no
 * back-office user for that address". A website trial never made a venue (an
 * admin had to link one by hand), and neither it nor a Vesopa Go registration
 * granted the venue apps at auth.vesopa.com. The owner: "In future any item
 * activated from Go registration and EPOS website registration should by
 * default enable their specific applications of auth Vesopa."
 *
 * WHAT IT DOES
 *
 *   grantVenueApps(email)   auth.vesopa.com's /api/app/venue-access, action
 *                           grant, with the back office's own confidential
 *                           client: the venue manager's membership of every
 *                           venue app (EPOS, Back Office, Kitchen, Display,
 *                           Express). Auth allows the back office to grant
 *                           only. Never throws; says what happened.
 *   provisionSubscription   a live website subscription (trial, active,
 *                           past due) with no venue: the venue its email
 *                           already has, else a new one with its owner (as
 *                           admin.vesopa.com's New office writes them, with an
 *                           unusable password: they sign in with Vesopa), then
 *                           linked, then the apps granted. Idempotent.
 *   POST /api/web-subscriptions/:publicId/provision
 *                           vesopaepos.com calls this as a trial starts. It
 *                           only acts on a live subscription with no venue,
 *                           read from the database, so the id is all it needs.
 *   catchUp()               once at start: every live subscription still with
 *                           no venue. Not a periodic job.
 */
'use strict';

const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const express = require('express');

const LIVE_STATES = ['trial', 'active', 'past_due'];
const PUBLIC_ID = /^[a-f0-9]{16,40}$/;

function authConfig(env = process.env) {
  return {
    issuer: String(env.VESOPA_AUTH_ISSUER || 'https://auth.vesopa.com').replace(/\/+$/, ''),
    clientId: String(env.VESOPA_AUTH_BACKOFFICE_CLIENT_ID || ''),
    clientSecret: String(env.VESOPA_AUTH_BACKOFFICE_CLIENT_SECRET || ''),
  };
}

/** Grants the venue apps at auth.vesopa.com. { ok, status, message }; never throws. */
async function grantVenueApps(email, { actor = 'self-registration', fetchImpl = fetch, env = process.env } = {}) {
  const c = authConfig(env);
  const address = String(email || '').trim().toLowerCase();
  if (!address) return { ok: false, status: 0, message: 'no email' };
  if (!c.clientId || !c.clientSecret) return { ok: false, status: 0, message: 'the back office has no auth.vesopa.com client' };
  const basic = Buffer.from(`${encodeURIComponent(c.clientId)}:${encodeURIComponent(c.clientSecret)}`).toString('base64');
  try {
    const res = await fetchImpl(`${c.issuer}/api/app/venue-access`, {
      method: 'POST',
      headers: { Authorization: `Basic ${basic}`, Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'grant', email: address, actor }),
      signal: AbortSignal.timeout(15000),
    });
    const text = await res.text();
    if (!res.ok) {
      let msg = text.slice(0, 200);
      try { const j = JSON.parse(text); msg = j.detail || j.error_description || j.title || j.error || msg; } catch { /* as text */ }
      console.warn(`[venue-provision] auth grant for ${address} answered ${res.status}: ${msg}`);
      return { ok: false, status: res.status, message: msg };
    }
    return { ok: true, status: res.status, message: 'granted' };
  } catch (e) {
    console.warn(`[venue-provision] auth grant for ${address} failed: ${e.message}`);
    return { ok: false, status: 0, message: e.message };
  }
}

function venueProvision({ pool, fetchImpl = fetch, env = process.env } = {}) {
  /** The venue for one live subscription with none; { venueId, created, grant }. */
  async function provisionSubscription(sub) {
    if (!sub || !LIVE_STATES.includes(sub.status)) return { skipped: 'not live' };
    const email = String(sub.email || '').trim().toLowerCase();
    if (!email) return { skipped: 'no email' };
    let venueId = sub.venue_id ? Number(sub.venue_id) : null;
    let created = false;
    if (!venueId) {
      const conn = await pool.getConnection();
      try {
        await conn.beginTransaction();
        const [[user]] = await conn.query('SELECT id, office_id FROM backoffice_users WHERE email = ? LIMIT 1 FOR UPDATE', [email]);
        const [[office]] = await conn.query('SELECT id FROM offices WHERE contact_email = ? LIMIT 1', [email]);
        venueId = (user && user.office_id) || (office && office.id) || null;
        if (!venueId) {
          const name = String(sub.venue_name || '').trim().replace(/\s+/g, ' ').slice(0, 120) || email;
          const [o] = await conn.execute(
            "INSERT INTO offices (name, contact_email, plan, status) VALUES (?, ?, ?, 'active')",
            [name, email, String(sub.plan_slug || '').slice(0, 40) || null]);
          venueId = o.insertId;
          created = true;
        }
        if (!user) {
          const unusable = await bcrypt.hash(crypto.randomBytes(32).toString('hex'), 10);
          const name = String(sub.contact_name || sub.venue_name || email).slice(0, 120);
          await conn.execute(
            `INSERT INTO backoffice_users (email, password, name, company, approved, role, office_id)
             VALUES (?, ?, ?, ?, 'Y', 'office', ?)`,
            [email, unusable, name, String(sub.venue_name || '').slice(0, 120) || name, venueId]);
        }
        await conn.execute('UPDATE web_subscriptions SET venue_id = ? WHERE id = ? AND venue_id IS NULL', [venueId, sub.id]);
        await conn.commit();
      } catch (e) {
        await conn.rollback().catch(() => {});
        throw e;
      } finally {
        conn.release();
      }
    }
    const grant = await grantVenueApps(email, { actor: `vesopaepos.com subscription ${sub.public_id || sub.id}`, fetchImpl, env });
    console.log(`[venue-provision] subscription ${sub.id} (${email}): venue ${venueId}${created ? ' created' : ''}, apps ${grant.ok ? 'granted' : `not granted (${grant.message})`}`);
    return { venueId, created, grant };
  }

  /** Once at start: every live subscription still with no venue. */
  async function catchUp() {
    let rows = [];
    try {
      [rows] = await pool.query(
        `SELECT * FROM web_subscriptions WHERE venue_id IS NULL AND status IN (${LIVE_STATES.map(() => '?').join(',')}) ORDER BY id LIMIT 50`,
        LIVE_STATES);
    } catch (e) {
      if (e && e.code === 'ER_NO_SUCH_TABLE') return 0;
      throw e;
    }
    let n = 0;
    for (const sub of rows) {
      try { if ((await provisionSubscription(sub)).venueId) n += 1; } catch (e) { console.warn(`[venue-provision] subscription ${sub.id}: ${e.message}`); }
    }
    return n;
  }

  const router = express.Router();
  const recent = new Map(); // ip -> [times]
  router.post('/api/web-subscriptions/:publicId/provision', async (req, res, next) => {
    try {
      const ip = String(req.ip || '');
      const times = (recent.get(ip) || []).filter((t) => Date.now() - t < 3600e3);
      if (times.length >= 60) return res.status(429).json({ error: 'Too many requests.' });
      recent.set(ip, [...times, Date.now()]);
      const id = String(req.params.publicId || '');
      if (!PUBLIC_ID.test(id)) return res.status(404).json({ error: 'No such subscription.' });
      const [[sub]] = await pool.query('SELECT * FROM web_subscriptions WHERE public_id = ? LIMIT 1', [id]);
      if (!sub) return res.status(404).json({ error: 'No such subscription.' });
      if (!LIVE_STATES.includes(sub.status)) return res.status(409).json({ error: 'That subscription is not live.' });
      const done = await provisionSubscription(sub);
      res.json({ ok: true, venue_id: done.venueId || null, apps: done.grant ? done.grant.ok : null });
    } catch (e) { next(e); }
  });

  router.provisionSubscription = provisionSubscription;
  router.catchUp = catchUp;
  return router;
}

module.exports = { venueProvision, grantVenueApps, authConfig, LIVE_STATES };
