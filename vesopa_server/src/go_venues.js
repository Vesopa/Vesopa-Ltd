/**
 * Changing a Vesopa Go device's venue from its own Settings (2026-12-23).
 *
 * The owner: "Choosing the venue should be more easy using the Vesopa Go in
 * the settings of the same Vesopa account venues but should require managers
 * pin." Until now "Switch venue" signed the device out, gave its licence back
 * and sent somebody through Vesopa's sign-in page again.
 *
 *   POST /till/venues/unlock  { pin }             a manager's PIN -> the venues
 *   POST /till/venues/switch  { pass, venue, .. } one of them -> a new token
 *
 * WHICH VENUES
 *
 * Those of the Vesopa account that signed this device in (`commissionedBy` on
 * its token), read fresh each time so a venue taken off that login goes from
 * the list. ONLY when that login manages the venue the device is in: Vesopa's
 * own staff set devices up at customers' venues (terminal_vesopa.js,
 * placeGoForAdmin), and a customer's manager must not be shown Vesopa's
 * venues because of it. Otherwise, and for a device licensed with an access
 * key, the list is this venue and its test venue.
 *
 * Every venue is offered with its test venue (demo_venue.js), made on first
 * use, so training starts from the phone with nobody opening the back office.
 *
 * WHOSE PIN
 *
 * A manager of the venue the device belongs to, checked here and not on the
 * phone. In a test venue it is still the LIVE venue's manager: the test venue
 * has only training accounts, and a trainee must not be able to put the device
 * back on the real till. A training account is never a manager, whatever
 * group it is in.
 *
 * WHAT COMES BACK
 *
 * A terminal token and nothing else. Not the back-office session that
 * /commission/site answers with: a till PIN must not buy one of those.
 */
const crypto = require('crypto');

const express = require('express');
const jwt = require('jsonwebtoken');

const { requireTerminal, issueTerminalToken } = require('./auth');
const demo = require('./demo_venue');
const { isPracticeOffice } = require('./training');

const PASS_SCOPE = 'venue-switch';
const PASS_TTL = '5m';

/** A device practising is signed in for a season, not for ten years. */
const PRACTICE_TTL = '90d';

/** Wrong PINs allowed before a device has to wait. Four digits are guessable. */
const TRIES = 6;
const WAIT_MS = 10 * 60 * 1000;

const text = (v, max) => {
  const s = v == null ? '' : String(v).trim();
  return s ? s.slice(0, max) : null;
};

function samePin(a, b) {
  const h = (t) => crypto.createHash('sha256').update(String(t)).digest();
  return crypto.timingSafeEqual(h(a), h(b));
}

/** The manager this PIN belongs to at [office], or null. */
async function managerByPin(db, office, pin) {
  const typed = String(pin == null ? '' : pin).trim();
  if (!typed) return null;
  const [rows] = await db.query(
    `SELECT c.id, c.clark_name AS name, c.pin_code AS pin,
            c.permission_group_id AS grp, g.is_manager
       FROM bo_clarks c
       LEFT JOIN epos_permission_groups g ON g.id = c.permission_group_id AND g.email = c.email
      WHERE c.email = ? AND COALESCE(c.active, 1) = 1 AND COALESCE(c.training, 0) = 0`,
    [office]
  );
  // In no group is unrestricted, as on the till (GET /till/staff).
  return rows.find((c) => c.pin != null && String(c.pin).trim() !== ''
    && samePin(String(c.pin).trim(), typed)
    && (c.grp == null || Number(c.is_manager) === 1)) || null;
}

function goVenueRoutes({ pool, secret, signInDevice, releaseSeat, sitesFor }) {
  const router = express.Router();
  const terminal = requireTerminal(secret);
  const claimSeat = signInDevice || ((db, a) => require('./licences').signInDevice(db, a));
  const freeSeat = releaseSeat || ((db, a) => require('./till_seats').releaseSeat(db, a));
  const sites = sitesFor || ((db, id) => require('./sites').sitesFor(db, id));

  const wrong = new Map();
  const deviceKey = (req) => `${req.office}|${(req.terminal && req.terminal.jti) || req.seatId || req.ip}`;
  function waiting(key) {
    const w = wrong.get(key);
    if (w && Date.now() - w.at > WAIT_MS) { wrong.delete(key); return false; }
    return !!w && w.n >= TRIES;
  }
  function failed(key) {
    const w = wrong.get(key);
    wrong.set(key, { n: (w ? w.n : 0) + 1, at: Date.now() });
    if (wrong.size > 5000) wrong.delete(wrong.keys().next().value);
  }

  /** The live venue this device belongs to: itself, or the one it practises for. */
  async function homeOf(office) {
    const here = await demo.officeByEmail(pool, office);
    if (!here) return null;
    return here.demo_of == null ? here : demo.officeById(pool, here.demo_of);
  }

  /** The live venues this device may be moved to: home first, then the account's others. */
  async function venuesFor(home, by) {
    const list = [home];
    const email = String(by || '').trim().toLowerCase();
    if (!email) return list;
    const [[user]] = await pool.query(
      'SELECT id, approved FROM backoffice_users WHERE LOWER(email) = ?', [email]);
    if (!user || user.approved !== 'Y') return list;
    const theirs = (await sites(pool, user.id)).filter((s) => !s.demo && s.status === 'active');
    if (!theirs.some((s) => Number(s.id) === Number(home.id))) return list;
    for (const s of theirs) {
      if (list.some((v) => Number(v.id) === Number(s.id)) || isPracticeOffice(s.contact_email)) continue;
      list.push(s);
    }
    return list;
  }

  router.post('/till/venues/unlock', terminal, express.json(), async (req, res, next) => {
    try {
      const key = deviceKey(req);
      if (waiting(key)) {
        return res.status(429).json({ error: 'Too many wrong PINs. Wait ten minutes and try again.' });
      }
      const home = await homeOf(req.office);
      if (!home) return res.status(404).json({ error: 'This venue could not be found.' });
      const manager = await managerByPin(pool, home.contact_email, (req.body || {}).pin);
      if (!manager) {
        failed(key);
        return res.status(403).json({ error: `That is not a manager's PIN at ${home.name}.` });
      }
      wrong.delete(key);

      const by = req.terminal.commissionedBy || null;
      const out = [];
      for (const v of await venuesFor(home, by)) {
        const twin = await demo.demoFor(pool, v.contact_email);
        out.push({
          id: Number(v.id),
          name: v.name,
          current: v.contact_email === req.office,
          test: { ready: !!twin, current: !!twin && twin.contact_email === req.office },
        });
      }
      res.json({
        venues: out,
        manager: manager.name,
        pass: jwt.sign(
          { scope: PASS_SCOPE, office: req.office, by, manager: manager.name },
          secret, { expiresIn: PASS_TTL }),
      });
    } catch (e) {
      next(e);
    }
  });

  router.post('/till/venues/switch', terminal, express.json(), async (req, res, next) => {
    try {
      const body = req.body || {};
      let pass;
      try {
        pass = jwt.verify(String(body.pass || ''), secret);
        // This device's own pass: another venue's cannot be used here.
        if (pass.scope !== PASS_SCOPE || pass.office !== req.office) throw new Error('scope');
      } catch {
        return res.status(401).json({ error: 'That took too long. Enter the manager\'s PIN again.' });
      }
      const home = await homeOf(req.office);
      if (!home) return res.status(404).json({ error: 'This venue could not be found.' });
      const by = req.terminal.commissionedBy || null;
      const wanted = Number(body.venue);
      const live = (await venuesFor(home, by)).find((v) => Number(v.id) === wanted);
      if (!live) return res.status(403).json({ error: 'This device cannot be moved to that venue.' });
      if (live.status !== 'active') {
        return res.status(403).json({ error: `${live.name} is ${live.status}. Please contact Vesopa support.` });
      }

      const practising = body.test === true;
      const target = practising ? await demo.ensureDemo(pool, live.contact_email) : live;
      const deviceId = text(body.device_id, 64);
      let seatId;
      try {
        seatId = await claimSeat(pool, {
          office: target.contact_email,
          kind: 'go',
          deviceId,
          deviceName: text(body.device_name, 120),
          by,
        });
      } catch (e) {
        if (e && e.name === 'SeatLimitError') {
          return res.status(409).json({
            error: e.limit === 0
              ? `${live.name} has no Vesopa Go licences. Ask Vesopa to add them.`
              : `Every Vesopa Go licence at ${live.name} is in use. Sign a device out there first (back office, Devices).`,
            licences: e.limit,
          });
        }
        throw e;
      }

      // The seats it leaves behind. Practising keeps the live venue's, so the
      // device can always come back to work; moving to another venue gives it
      // up, and leaving a test venue gives that one's up.
      const leaving = [];
      if (Number(live.id) !== Number(home.id)) leaving.push(home.contact_email);
      if (isPracticeOffice(req.office) && req.office !== target.contact_email) leaving.push(req.office);
      for (const office of deviceId ? leaving : []) {
        const [held] = await pool.query(
          'SELECT id FROM bo_till_seats WHERE office = ? AND device_id = ? AND released_at IS NULL',
          [office, deviceId]);
        for (const seat of held) {
          await freeSeat(pool, { office, seatId: seat.id, by, reason: `moved to ${target.name}`.slice(0, 120) });
        }
      }
      console.log(`[go] ${pass.manager} moved ${text(body.device_name, 120) || 'a device'} from ${req.office} to ${target.contact_email}`);

      res.json({
        terminalToken: issueTerminalToken(
          { officeEmail: target.contact_email, officeId: target.id, email: by },
          secret, practising ? PRACTICE_TTL : undefined, seatId),
        user: { officeEmail: target.contact_email, officeName: target.name },
        test: practising,
        live: { id: Number(live.id), name: live.name },
        // Who can sign on there, so the phone can say it (training accounts only).
        trainees: practising ? await demo.traineesOf(pool, target.contact_email) : [],
      });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

module.exports = { goVenueRoutes, managerByPin, TRIES };
