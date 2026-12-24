/**
 * More than one site under one login.
 *
 * WHY THIS IS SMALL
 *
 * Every back-office route already finds its venue the same way: the office id
 * in the signed session -> offices.contact_email, the tenant key every table is
 * scoped by. So managing a second site is holding a session for that site, and
 * switching is issuing a new session with the other office in it -- after
 * checking this login is allowed there. Nothing else in the back office has to
 * learn that sites exist, and nothing one site does can touch another, because
 * nothing ever could.
 *
 * WHO MAY MANAGE WHICH SITE
 *
 * A login's own office (backoffice_users.office_id), plus the sites the platform
 * admin has linked to it (bo_user_sites). The link is checked on every switch,
 * so taking a site away takes effect at the next switch; a session already
 * inside the site keeps working until it expires, like any other session.
 *
 * TILLS
 *
 * A till belongs to exactly one site. A login with more than one is asked which
 * site the till is for when it is signed in (1.7.3.0); an older till asks
 * nothing and is signed in to the login's own office, as it always was.
 */
const express = require('express');
const jwt = require('jsonwebtoken');
const { requireAuth, issueToken } = require('./auth');

/**
 * The sites this login may manage: its own office first, then the linked ones,
 * by name. Archived sites are left out -- there is nothing to manage in one.
 */
async function sitesFor(db, userId) {
  const [[me]] = await db.query('SELECT office_id FROM backoffice_users WHERE id = ?', [userId]);
  let linked = [];
  try {
    [linked] = await db.query(
      `SELECT o.id, o.name, o.contact_email, o.status
         FROM bo_user_sites s JOIN offices o ON o.id = s.office_id
        WHERE s.user_id = ? AND o.status <> 'archived'
        ORDER BY o.name`,
      [userId]
    );
  } catch (e) {
    if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
  }
  const sites = [];
  if (me && me.office_id) {
    const [[home]] = await db.query(
      'SELECT id, name, contact_email, status FROM offices WHERE id = ?',
      [me.office_id]
    );
    if (home) sites.push({ ...home, home: true });
  }
  for (const site of linked) {
    if (!sites.some((s) => s.id === site.id)) sites.push({ ...site, home: false });
  }

  // A practice venue is a site like any other, so switching into training in the
  // back office is the switcher that already exists rather than a second
  // mechanism -- and coming back out is the same drop-down, which is the part a
  // manager has to be able to find in a hurry.
  //
  // Only the twins of sites this login already manages: the link is what grants
  // the demo, so nobody can reach a practice venue belonging to somebody else.
  const real = sites.filter((s) => s.demo_of == null).map((s) => s.id);
  if (real.length) {
    try {
      const [demos] = await db.query(
        `SELECT id, name, contact_email, status, demo_of FROM offices
          WHERE demo_of IN (${real.map(() => '?').join(',')})`,
        real
      );
      for (const demo of demos) {
        if (!sites.some((s) => s.id === demo.id)) {
          sites.push({ ...demo, home: false, demo: true });
        }
      }
    } catch (e) {
      // A server whose migration has not run has no demo venues, which is not
      // a reason to fail to list the real ones.
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
    }
  }
  return sites;
}

/** Whether this login may manage that office. */
async function mayManage(db, userId, officeId) {
  const sites = await sitesFor(db, userId);
  return sites.find((s) => Number(s.id) === Number(officeId)) || null;
}

// ---------------------------------------------------------------------------
// Vesopa support (2026-11-16)
// ---------------------------------------------------------------------------
//
// Nicky: "a master user for technical support. So it be me logging in and able
// to select any company from my login and able to do any changes for that
// customer." A Vesopa member of staff on the list below sees every company in
// the site picker. The session keeps their own name and email, so the activity
// log shows who made each change, and each visit is written to
// bo_support_visits.

/** The people this starts with. More are added as rows, not as code. */
const FIRST_SUPPORT_STAFF = [
  ['support@vesopa.com', 'Nicky Tidbell'],
  ['muzahid@vesopa.com', 'Muzahid Islam'],
];

let supportReady = null;
function ensureSupportTables(db) {
  if (!supportReady) {
    supportReady = (async () => {
      await db.query(
        `CREATE TABLE IF NOT EXISTS bo_support_staff (
           email VARCHAR(191) NOT NULL PRIMARY KEY,
           name VARCHAR(191) NULL,
           created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
         )`
      );
      await db.query(
        `CREATE TABLE IF NOT EXISTS bo_support_visits (
           id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
           email VARCHAR(191) NOT NULL,
           office_id INT NOT NULL,
           office_name VARCHAR(255) NULL,
           at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
           KEY by_office (office_id, at)
         )`
      );
      const [[have]] = await db.query('SELECT COUNT(*) AS n FROM bo_support_staff');
      if (!Number(have.n)) {
        for (const [email, name] of FIRST_SUPPORT_STAFF) {
          await db.query('INSERT IGNORE INTO bo_support_staff (email, name) VALUES (?, ?)', [email, name]);
        }
      }
    })().catch((e) => {
      supportReady = null;
      throw e;
    });
  }
  return supportReady;
}

/** The support row for an email, or null. */
async function supportStaff(db, email) {
  const clean = String(email || '').trim().toLowerCase();
  if (!clean) return null;
  try {
    await ensureSupportTables(db);
    const [[row]] = await db.query('SELECT email, name FROM bo_support_staff WHERE LOWER(email) = ?', [clean]);
    return row || null;
  } catch {
    return null;
  }
}

/** Whether this login is Vesopa support: on the list, or the platform admin. */
async function isSupport(db, userId) {
  const [[me]] = await db.query('SELECT email, role FROM backoffice_users WHERE id = ?', [userId]);
  if (!me) return false;
  if (me.role === 'admin') return true;
  return !!(await supportStaff(db, me.email));
}

/** Every company, for support: live ones first, by name. */
async function everyOffice(db) {
  const [rows] = await db.query(
    `SELECT id, name, contact_email, status, demo_of FROM offices
      WHERE status <> 'archived'
      ORDER BY (demo_of IS NOT NULL), name`
  );
  return rows.map((o) => ({ ...o, home: false, demo: o.demo_of != null }));
}

/**
 * A session for another site, for the same person.
 *
 * Keeps what is left of the current session's lifetime rather than starting a
 * new one: switching site must not be a way to turn a twelve-hour sign-in into
 * a thirty-day one.
 */
function sessionFor(claims, officeId, secret) {
  const now = Math.floor(Date.now() / 1000);
  const left = claims.exp ? Math.max(60, claims.exp - now) : 12 * 3600;
  return issueToken(
    { id: claims.sub, email: claims.email, name: claims.name, role: claims.role, officeId },
    secret,
    left
  );
}

function siteRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);

  /** The sites this login may manage, and which one this session is in. */
  router.get('/sites', auth, async (req, res, next) => {
    try {
      const own = await sitesFor(pool, req.user.sub);
      const support = await isSupport(pool, req.user.sub);
      let sites = own;
      if (support) {
        const mine = new Map(own.map((s) => [Number(s.id), s]));
        sites = (await everyOffice(pool)).map((o) => mine.get(Number(o.id)) || o);
      }
      res.json({
        current: req.user.officeId ?? null,
        support,
        sites: sites.map((s) => ({
          id: s.id, name: s.name, status: s.status, home: !!s.home,
          demo: !!s.demo,
          // Two companies can share a name; support tells them apart by this.
          ...(support ? { email: s.contact_email } : {}),
        })),
      });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Move this session to another site. Answers with the new session token;
   * the back office stores it and reloads into the site.
   */
  router.post('/sites/switch', auth, async (req, res, next) => {
    try {
      const officeId = Number((req.body || {}).office_id);
      if (!Number.isInteger(officeId) || officeId <= 0) {
        return res.status(400).json({ error: 'Which site?' });
      }
      let site = await mayManage(pool, req.user.sub, officeId);
      if (!site && (await isSupport(pool, req.user.sub))) {
        site = (await everyOffice(pool)).find((o) => Number(o.id) === officeId) || null;
        if (site) {
          await pool
            .query('INSERT INTO bo_support_visits (email, office_id, office_name) VALUES (?, ?, ?)', [
              String(req.user.email || '').slice(0, 191), site.id, site.name,
            ])
            .catch(() => {});
          console.log(`[support] ${req.user.email} opened ${site.name} (${site.id})`);
        }
      }
      if (!site) {
        return res.status(403).json({ error: 'This login cannot manage that site.' });
      }
      if (site.status !== 'active' && req.user.role !== 'admin') {
        return res.status(403).json({
          error: `${site.name} is ${site.status}. Please contact Vesopa support.`,
        });
      }
      res.json({
        token: sessionFor(req.user, site.id, secret),
        // The tenant key too: the back office's live-update socket subscribes
        // by it, and a switched session left listening to the old site would
        // show the old site's orders arriving.
        site: {
          id: site.id, name: site.name, email: site.contact_email, demo: !!site.demo,
        },
      });
    } catch (e) {
      next(e);
    }
  });


  // ---- Vesopa support logins, managed by the platform admin (2026-11-25) ----
  //
  // Nicky, Pontardawe RFC: "Create a super user for tech support with access
  // to all sites (This may be done but can't find how to enable it)." It was
  // done -- a login on the support list sees every company in the site picker
  // -- but the list could only be changed in the database. Now the platform
  // admin changes it under Administration > Support logins.

  const adminOnly = (req, res, nextFn) =>
    req.user && req.user.role === 'admin'
      ? nextFn()
      : res.status(403).json({ error: 'Administrator access only' });

  router.get('/admin/support-staff', auth, adminOnly, async (req, res, next) => {
    try {
      await ensureSupportTables(pool);
      const [staff] = await pool.query(
        `SELECT s.email, s.name, s.created_at,
                (SELECT COUNT(*) FROM backoffice_users u WHERE LOWER(u.email) = LOWER(s.email)) AS has_login,
                (SELECT MAX(v.at) FROM bo_support_visits v WHERE LOWER(v.email) = LOWER(s.email)) AS last_visit
           FROM bo_support_staff s
          ORDER BY s.name, s.email`
      );
      const [visits] = await pool.query(
        'SELECT email, office_id, office_name, at FROM bo_support_visits ORDER BY id DESC LIMIT 30'
      );
      res.json({
        staff: staff.map((r) => ({ ...r, has_login: Number(r.has_login) > 0 })),
        visits,
      });
    } catch (e) {
      next(e);
    }
  });

  router.post('/admin/support-staff', auth, adminOnly, async (req, res, next) => {
    try {
      const email = String((req.body || {}).email || '').trim().toLowerCase();
      const name = String((req.body || {}).name || '').trim().slice(0, 191) || null;
      if (email.length > 191 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
        return res.status(400).json({ error: 'Give the support person\'s email address.' });
      }
      await ensureSupportTables(pool);
      await pool.query(
        'INSERT INTO bo_support_staff (email, name) VALUES (?, ?) ON DUPLICATE KEY UPDATE name = COALESCE(VALUES(name), name)',
        [email, name]
      );
      const [[u]] = await pool.query('SELECT COUNT(*) AS n FROM backoffice_users WHERE LOWER(email) = ?', [email]);
      res.status(201).json({ ok: true, email, has_login: Number(u.n) > 0 });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/admin/support-staff/:email', auth, adminOnly, async (req, res, next) => {
    try {
      const email = String(req.params.email || '').trim().toLowerCase();
      await ensureSupportTables(pool);
      const [r] = await pool.query('DELETE FROM bo_support_staff WHERE LOWER(email) = ?', [email]);
      if (!r.affectedRows) return res.status(404).json({ error: 'Not on the support list.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

/**
 * A short-lived pass for a till that has to be asked which site it is for.
 *
 * A Vesopa sign-in token can be spent once, so a till cannot send it again with
 * the site chosen. This names the person who just proved who they are, for five
 * minutes, so the till can come back with the site.
 */
function sitePickToken(userId, secret) {
  return jwt.sign({ scope: 'site-pick', sub: userId }, secret, { expiresIn: '5m' });
}

function readSitePickToken(token, secret) {
  const claims = jwt.verify(String(token || ''), secret);
  if (claims.scope !== 'site-pick') throw new Error('Not a site-pick token');
  return claims.sub;
}

/**
 * The same person, signed in to a chosen site: what a till's credentials are
 * issued from once somebody has said which site the till is for.
 */
function atSite(user, site) {
  return {
    ...user,
    officeId: site.id,
    officeName: site.name,
    officeEmail: site.contact_email,
  };
}

/**
 * For a till that can ask: which site is this one for?
 *
 * Returns `{ user }` when the answer is settled -- one site, or [officeId]
 * names one this login may manage -- or `{ choose }` with the sites to offer.
 * A till that does not ask ([canAsk] false) always gets the login's own office,
 * exactly as before sites existed.
 */
async function resolveTillSite(db, user, { canAsk, officeId }) {
  if (!canAsk) return { user };
  const sites = (await sitesFor(db, user.id)).filter((s) => s.status === 'active');
  if (officeId) {
    const site = sites.find((s) => Number(s.id) === Number(officeId));
    if (!site) return { error: 'This login cannot set up a till for that site.' };
    return { user: atSite(user, site) };
  }
  if (sites.length <= 1) return { user };
  return { choose: sites.map((s) => ({ id: s.id, name: s.name, home: s.home })) };
}

module.exports = {
  siteRoutes,
  sitesFor,
  mayManage,
  isSupport,
  everyOffice,
  supportStaff,
  atSite,
  resolveTillSite,
  sitePickToken,
  readSitePickToken,
};
