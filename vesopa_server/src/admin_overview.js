/**
 * The back office's half of admin.vesopa.com's live overview (2026-10-05).
 *
 * One read for every venue: devices by kind and how many are online now, when
 * the venue was last heard from, today's takings, overdue invoices and any
 * holds. admin.vesopa.com draws its home screen from this and its venue list
 * from the same rows, so the two cannot disagree.
 *
 * Since 2026-12-25 each venue also says whether a device ever signed in, whether
 * it ever made a sale, when it was last used, its last 15 days, when it signed
 * up and whether it pays or is on a free trial. Facts only: which venues count
 * as activated or in use is decided in vesopa_admin/src/venue_groups.js.
 *
 * Read-only, platform admin only (mounted under /api/admin, behind the admin
 * gate in admin.js). Each part is asked on its own and an absent table is an
 * empty part, so the overview still draws against a server mid-migration.
 */
const express = require('express');

const isSoft = (e) => e && (e.code === 'ER_NO_SUCH_TABLE' || e.code === 'ER_BAD_FIELD_ERROR');

async function rows(db, sql, params = []) {
  try {
    const [r] = await db.query(sql, params);
    return r;
  } catch (e) {
    if (isSoft(e)) return [];
    throw e;
  }
}

/**
 * A device not heard from in this long counts as offline whatever its flag says.
 *
 * Fifteen: what a running device sends regularly is its hardware report
 * (bo_device_health, every ten minutes) and its update check-in
 * (bo_app_installs); bo_devices is written only when a till starts. Ten minutes against bo_devices alone read every venue as
 * offline (2026-11-04: 0 of 36 online on the admin home page).
 */
const ONLINE_MINUTES = 15;

/** The stretch "in use" looks at (the owner, 2026-12-25: "live for the past 15 days"). */
const RECENT_DAYS = 15;

/** How far back the last sale is dated. A venue whose last one is older says "more than" this. */
const LAST_SALE_DAYS = 365;

const lower = (s) => String(s || '').toLowerCase();
const iso = (ms) => (Number.isFinite(ms) ? new Date(ms).toISOString() : null);
const NONE = Object.freeze({ orders: 0, total_minor: 0 });
const NO_SALES = Object.freeze({ today: NONE, recent: NONE, age: null, ever: false });

/**
 * Every venue's sales: today, the last RECENT_DAYS, the last one's age, and
 * whether there was ever one. Asked by venue, so each is a short range of
 * idx_orders_email_closed (email, closed_at). Without the venues named, even
 * today's takings read every sale there is.
 */
async function salesByVenue(db, emails) {
  const out = new Map();
  if (!emails.length) return out;
  const of = (office) => {
    const k = lower(office);
    if (!out.has(k)) out.set(k, { ...NO_SALES });
    return out.get(k);
  };
  // A till whose clock is a month ahead has not sold in the last RECENT_DAYS, nor
  // been used until then. Its bills stay in today's, where they always were.
  const past = 'closed_at < NOW() + INTERVAL 1 DAY';
  const recent = await rows(db,
    `SELECT email AS office, SUM(${past}) AS orders, COALESCE(SUM(IF(${past}, total_minor, 0)), 0) AS total_minor,
            SUM(closed_at >= CURDATE()) AS today_orders,
            COALESCE(SUM(IF(closed_at >= CURDATE(), total_minor, 0)), 0) AS today_minor
       FROM epos_orders WHERE email IN (?) AND closed_at >= NOW() - INTERVAL ? DAY GROUP BY email`, [emails, RECENT_DAYS]);
  for (const r of recent) {
    const s = of(r.office);
    s.recent = { orders: Number(r.orders), total_minor: Number(r.total_minor) };
    s.today = { orders: Number(r.today_orders), total_minor: Number(r.today_minor) };
    s.ever = true;
  }
  const last = await rows(db,
    `SELECT email AS office, TIMESTAMPDIFF(SECOND, MAX(closed_at), NOW()) AS age
       FROM epos_orders WHERE email IN (?) AND closed_at >= NOW() - INTERVAL ? DAY AND ${past}
      GROUP BY email`, [emails, LAST_SALE_DAYS]);
  for (const r of last) Object.assign(of(r.office), { age: Math.max(0, Number(r.age)), ever: true });
  // Any sale before that: MAX() is one jump to the end of each venue's range, where
  // DISTINCT read every old sale of a venue that has closed.
  const unsure = emails.filter((e) => !(out.get(lower(e)) || {}).ever);
  if (unsure.length) {
    for (const r of await rows(db, 'SELECT email AS office, MAX(closed_at) AS at FROM epos_orders WHERE email IN (?) GROUP BY email', [unsure])) if (r.at) of(r.office).ever = true;
  }
  return out;
}

/**
 * Who pays, and who has only ever had a free trial. Four places know: the back
 * office's own invoices, vesopaepos.com's subscriptions, Vesopa Go's licence,
 * and what was typed on the office. Each is read on its own.
 *
 * Money taken in a sandbox was never paid: it is what a test sign-up leaves
 * behind. (web_subscriptions.dojo_mode does not say: it is written once, at
 * sign-up.) A trial that was cancelled ended that day, whatever its date says.
 * Answers (office) => ({ paying, paid_ever, trial: { ends_on, over } | null }).
 */
async function plansByVenue(db) {
  const day = (col) => `DATE_FORMAT(${col}, '%Y-%m-%d')`;
  const trial = (ends, done) => `${done} AS done, ${day(`IF(${done}, LEAST(${ends}, updated_at), ${ends})`)} AS ends_on`;
  const [marks, invoices, charges, web, webPaid, go] = await Promise.all([
    rows(db, `SELECT id, is_demo, ${day('trial_ends_on')} AS ends_on FROM offices WHERE is_demo = 1 OR trial_ends_on IS NOT NULL`),
    rows(db, "SELECT DISTINCT office_id FROM subscription_invoices WHERE status = 'paid' AND amount_minor > 0"),
    rows(db, "SELECT DISTINCT office_id FROM subscriptions WHERE status = 'active' AND amount_minor > 0"),
    rows(db, `SELECT id, venue_id, email, status, ${trial('trial_ends_at', "status IN ('cancelled', 'ended')")} FROM web_subscriptions WHERE status <> 'pending_card'`),
    rows(db, "SELECT DISTINCT subscription_id AS id FROM web_sub_invoices WHERE status = 'paid' AND COALESCE(payment_intent_id, '') NOT LIKE 'pi_sandbox_%'"),
    rows(db, `SELECT office, licence_status, environment = 'sandbox' AS sandbox, ${trial('trial_end', "licence_status IN ('canceled', 'unpaid', 'incomplete_expired')")} FROM go_onboarding WHERE licence_status IS NOT NULL`),
  ]);
  const ids = (list, field) => new Set(list.map((r) => Number(r[field])));
  const invoiced = ids(invoices, 'office_id');
  const charged = ids(charges, 'office_id');
  const settled = ids(webPaid, 'id');
  const today = new Date().toISOString().slice(0, 10);
  return (o) => {
    const id = Number(o.id);
    const email = lower(o.contact_email);
    const mark = marks.find((r) => Number(r.id) === id);
    const subs = web.filter((r) => (r.venue_id ? Number(r.venue_id) === id : lower(r.email) === email));
    const licence = go.find((r) => lower(r.office) === email);
    const webPays = subs.some((r) => ['active', 'past_due'].includes(r.status) && settled.has(Number(r.id)));
    const goPays = Boolean(licence && licence.licence_status === 'active' && !Number(licence.sandbox));
    const paying = webPays || goPays || (invoiced.has(id) && charged.has(id));
    const paidEver = paying || invoiced.has(id) || subs.some((r) => settled.has(Number(r.id)));
    const dated = [mark, licence, ...subs].filter((r) => r && r.ends_on);
    const ends = dated.map((r) => r.ends_on).sort().pop() || null;
    const runs = dated.some((r) => !Number(r.done) && r.ends_on >= today);
    const named = Boolean(mark && Number(mark.is_demo)) || subs.some((r) => r.status === 'trial') || /\b(trial|free|demo)\b/i.test(o.plan || '');
    return { paying, paid_ever: paidEver, trial: !paidEver && (ends || named) ? { ends_on: ends, over: Boolean(ends && !runs) } : null };
  };
}

async function overview(db) {
  let offices = await rows(db,
    `SELECT id, name, contact_email, status, plan, paused_at, pause_reason
       FROM offices WHERE demo_of IS NULL ORDER BY name`);
  if (!offices.length) {
    offices = await rows(db, 'SELECT id, name, contact_email, status, plan FROM offices ORDER BY name');
  }

  // Every machine and the latest it was heard from, the way Fleet reads it
  // (device_health.js): bo_devices (written when a till starts), the apps'
  // update check-ins (bo_app_installs) and the hardware reports
  // (bo_device_health), merged by machine id here rather than joined (the
  // tables' collations have differed). Ages are worked out by the database so
  // its clock is the only one that matters. Machines quiet for 60 days are
  // left out, as Fleet leaves them out.
  const ageOf = (col) => `TIMESTAMPDIFF(SECOND, ${col}, NOW())`;
  const machines = await rows(db,
    `SELECT office, device_id, kind, last_seen_at AS at, ${ageOf('last_seen_at')} AS age FROM bo_devices`);
  const installs = await rows(db,
    `SELECT office, device_id, app AS kind, MAX(last_seen_at) AS at, ${ageOf('MAX(last_seen_at)')} AS age
       FROM bo_app_installs GROUP BY office, device_id, app`);
  const reports = await rows(db,
    `SELECT office, device_id, app AS kind, MAX(updated_at) AS at, ${ageOf('MAX(updated_at)')} AS age
       FROM bo_device_health GROUP BY office, device_id, app`);
  const seen = new Map();
  for (const [list, names] of [[machines, true], [installs, false], [reports, false]]) {
    for (const r of list) {
      if (!r.device_id) continue;
      const id = `${String(r.office).toLowerCase()}|${r.device_id}`;
      const age = r.age == null ? Infinity : Number(r.age);
      const m = seen.get(id);
      if (!m) seen.set(id, { office: r.office, kind: r.kind || 'unknown', at: r.at, age });
      else {
        if (names) m.kind = r.kind || m.kind;
        if (age < m.age) { m.age = age; m.at = r.at; }
      }
    }
  }
  const grouped = new Map();
  const heard = new Map(); // venue -> how long ago any device was, however old
  for (const m of seen.values()) {
    const at = lower(m.office);
    heard.set(at, Math.min(heard.has(at) ? heard.get(at) : Infinity, m.age));
    if (m.age > 60 * 86400) continue;
    const k = `${String(m.office).toLowerCase()}|${m.kind}`;
    const g = grouped.get(k) || { office: m.office, kind: m.kind, total: 0, online: 0, last_seen_at: null };
    g.total += 1;
    if (m.age <= ONLINE_MINUTES * 60) g.online += 1;
    if (m.at && (!g.last_seen_at || new Date(m.at) > new Date(g.last_seen_at))) g.last_seen_at = m.at;
    grouped.set(k, g);
  }
  const devices = [...grouped.values()];
  const sold = await salesByVenue(db, offices.map((o) => o.contact_email).filter(Boolean));
  const planOf = await plansByVenue(db);
  const signedUp = new Map((await rows(db, 'SELECT id, UNIX_TIMESTAMP(created_at) AS at FROM offices WHERE created_at IS NOT NULL'))
    .map((r) => [Number(r.id), iso(Number(r.at) * 1000)]));
  const overdue = await rows(db,
    `SELECT office_id, COUNT(*) AS n, COALESCE(SUM(amount_minor), 0) AS amount_minor
       FROM subscription_invoices WHERE status = 'overdue' GROUP BY office_id`);
  const holds = await rows(db, 'SELECT * FROM bo_admin_holds');

  const shape = require('./admin_holds').shape;
  const byOffice = (list, field) => {
    const out = {};
    for (const r of list) (out[lower(r[field])] = out[lower(r[field])] || []).push(r);
    return out;
  };
  const dev = byOffice(devices, 'office');
  const owed = Object.fromEntries(overdue.map((r) => [String(r.office_id), r]));
  const held = byOffice(holds, 'office');

  const now = Date.now();
  const venues = offices.map((o) => {
    const k = lower(o.contact_email);
    const kinds = {};
    let lastSeen = null;
    for (const d of dev[k] || []) {
      kinds[d.kind] = { total: Number(d.total), online: Number(d.online) || 0 };
      if (d.last_seen_at && (!lastSeen || new Date(d.last_seen_at) > lastSeen)) lastSeen = new Date(d.last_seen_at);
    }
    const s = sold.get(k) || NO_SALES;
    const i = owed[String(o.id)];
    const heardAge = heard.has(k) ? heard.get(k) : Infinity;
    // A sale too old to be dated may still be later than a device quiet as long: then nobody knows the day.
    const undated = s.ever && s.age == null && heardAge > LAST_SALE_DAYS * 86400;
    const usedAge = undated ? Infinity : Math.max(0, Math.min(heardAge, s.age ?? Infinity));
    return {
      id: o.id,
      name: o.name,
      email: o.contact_email,
      status: o.status,
      plan: o.plan || null,
      paused_at: o.paused_at || null,
      pause_reason: o.pause_reason || null,
      devices: kinds,
      online: Object.values(kinds).reduce((n, d) => n + d.online, 0),
      device_count: Object.values(kinds).reduce((n, d) => n + d.total, 0),
      last_seen_at: lastSeen ? lastSeen.toISOString() : null,
      today: s.today,
      overdue: { count: i ? Number(i.n) : 0, amount_minor: i ? Number(i.amount_minor) : 0 },
      holds: (held[k] || []).map((h) => shape(h)),
      device_ever: heard.has(k),
      sale_ever: s.ever,
      // null: never used, or not for last_sale_days (then sale_ever says which).
      last_used_at: iso(now - usedAge * 1000),
      recent: s.recent,
      created_at: signedUp.get(Number(o.id)) || null,
      ...planOf(o),
    };
  });

  const sum = (f) => venues.reduce((n, v) => n + f(v), 0);
  return {
    at: new Date().toISOString(),
    online_minutes: ONLINE_MINUTES,
    recent_days: RECENT_DAYS,
    last_sale_days: LAST_SALE_DAYS,
    totals: {
      venues: venues.length,
      active: venues.filter((v) => v.status === 'active').length,
      paused: venues.filter((v) => v.status === 'paused').length,
      devices: sum((v) => v.device_count),
      online: sum((v) => v.online),
      today_minor: sum((v) => v.today.total_minor),
      today_orders: sum((v) => v.today.orders),
      overdue_invoices: sum((v) => v.overdue.count),
      overdue_minor: sum((v) => v.overdue.amount_minor),
      holds_in_grace: sum((v) => v.holds.filter((h) => !h.stopped).length),
      holds_stopped: sum((v) => v.holds.filter((h) => h.stopped).length),
    },
    venues,
  };
}

function adminOverviewRoutes({ pool }) {
  const router = express.Router();
  router.get('/overview', async (_req, res, next) => {
    try {
      res.json(await overview(pool));
    } catch (e) {
      next(e);
    }
  });
  return router;
}

module.exports = { overview, adminOverviewRoutes, ONLINE_MINUTES, RECENT_DAYS, LAST_SALE_DAYS };
