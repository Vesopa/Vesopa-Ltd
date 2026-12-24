/**
 * Delivery: Scrum V Express (owner, 2026-12-12).
 *
 * "A Foodpanda-style delivery platform for Scrum V Café, powered by Vesopa
 * EPOS ... one Android/iOS app with two modes", integrated with the venue's
 * Vesopa tills and kitchen screens. The owner's choices: build on Vesopa
 * online ordering (src/dinein.js); the café's own drivers, a manager assigns
 * each delivery; a radius from the venue (postcodes.io) with a flat fee, free
 * over an amount, a minimum order; the online-ordering hours with an on/off
 * switch; card online (the menu's own card set-up) or cash at the door.
 *
 * HOW IT FITS
 *
 * A delivery IS a dine-in order with no table, written by dinein.js's own
 * writeOrder, priced by menu_core's priceBasket, paid by dinein.js's own card
 * checkout. Every till and kitchen screen that takes a collection order takes
 * this one ("Deliver <name>"); no till release is needed. The fee is a line
 * of the order for a real catalogue product (`delivery_fee_plu`), so the till
 * rings it up and the takings count it.
 *
 * `status` stays the till's (placed, accepted, ready, served). Delivery has
 * its own progress in `delivery_state`: waiting -> assigned -> out ->
 * delivered (or failed). A driver never moves `status` by collecting food, so
 * an order nobody has rung up yet cannot drop off the tills; when the driver
 * hands it over, an order already on a till bill is marked served.
 *
 * WHO MAY DO WHAT (Restaurant mode)
 *
 * Staff sign in with their Vesopa account (auth.vesopa.com, the app's own
 * client: VESOPA_AUTH_DELIVERY_CLIENT_ID) and get a token of scope
 * 'delivery-staff' for one site. What they may do is read from their
 * back-office role on every request, never carried in the token, so a role
 * changed at eleven bites at eleven (src/permissions.js):
 *   delivery.manage  take orders (accept, reject, ready, collected, refund),
 *                    dish prices, the team list, assign
 *                    drivers, delivery settings, the menu's sold-out switches
 *   delivery.drive   the deliveries assigned to them, and nothing else
 * A user with no role is unrestricted, as everywhere else in the back office.
 */
'use strict';

const express = require('express');
const { liveDiner } = require('./diner_live');
const jwt = require('jsonwebtoken');
const bcrypt = require('bcryptjs');

const core = require('./menu_core');
const { BasketError } = core;
const { openState, offerOf, discountFor } = require('./dinein');
const postcodes = require('./postcodes');
const { parsePermissions } = require('./permissions');
const { linkAndFind } = require('./backoffice_auth');
const { resolveTillSite, sitePickToken, readSitePickToken, sitesFor, atSite } = require('./sites');

const STAFF_SCOPE = 'delivery-staff';
const STAFF_DAYS = 30;
const MILE_M = 1609.344;
const STATES = ['waiting', 'assigned', 'out', 'delivered', 'failed'];

const text = (v, max) => String(v == null ? '' : v).trim().slice(0, max);
const minorOf = (price) => Math.round(Number(price || 0) * 100);
const missing = (e) => e && (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE');

/**
 * @param {object} deps
 * @param {object} deps.pool          mysql2 pool
 * @param {Function} deps.broadcast   server.js broadcast
 * @param {string} deps.secret        JWT secret
 * @param {object} deps.dinein        dinein router's `internals`
 * @param {Function} deps.verifyIdToken  (idToken) => claims, for the app's
 *                                    Vesopa client (terminal_vesopa.js)
 * @param {object} deps.vesopa        { enabled, issuer, clientId } for the app
 * @param {Function} deps.issueToken  auth.js issueToken (back-office session)
 * @param {Function} [deps.sendFcm]   push to one phone; loyalty_push.sendFcm
 */
/**
 * A driver's first name for a note the CUSTOMER can read on their tracking
 * page: enough to know who is coming, not the member of staff's full name.
 */
function firstName(name) {
  return String(name || '').trim().split(/\s+/)[0].slice(0, 40) || 'the driver';
}

function deliveryRoutes({ pool, broadcast, secret, dinein, verifyIdToken, vesopa, issueToken, sendFcm }) {
  const router = express.Router();
  const json = express.json({ limit: '64kb' });

  // =========================================================================
  // THE VENUE'S SETTINGS
  // =========================================================================

  async function venueBySlug(slug) {
    const [[venue]] = await pool.query(
      'SELECT * FROM dinein_venue WHERE slug = ?',
      [dinein.cleanSlug(slug)]
    );
    return venue && venue.is_published ? venue : null;
  }

  async function venueByOffice(officeId) {
    const [[venue]] = await pool.query('SELECT * FROM dinein_venue WHERE office_id = ?', [officeId]);
    return venue || null;
  }

  /** The delivery charge product, or null when the venue has not chosen one. */
  async function feeProduct(email, plu) {
    if (plu == null) return null;
    const [[p]] = await pool.query(
      'SELECT pluid, product_name, price FROM bo_products WHERE email = ? AND pluid = ? LIMIT 1',
      [email, plu]
    );
    return p ? { plu: Number(p.pluid), name: p.product_name, minor: minorOf(p.price) } : null;
  }

  /** Why this venue is not delivering right now, or null when it is. */
  function closedReason(venue) {
    if (!venue.ordering_open || !venue.delivery_open) {
      return 'Delivery is not available just now. Please call the café.';
    }
    if (venue.venue_lat == null || venue.venue_lng == null) {
      return 'Delivery is not set up yet. Please call the café.';
    }
    return null;
  }

  /** The fee for a basket of this value: 0 when free over the venue's amount. */
  function feeFor(venue, fee, basketMinor) {
    if (!fee) return 0;
    const freeOver = venue.delivery_free_over_minor;
    if (freeOver != null && basketMinor >= Number(freeOver)) return 0;
    return fee.minor;
  }

  /** What a customer is told before ordering. */
  async function publicSettings(venue) {
    const email = await dinein.emailOf(venue.office_id);
    const fee = await feeProduct(email, venue.delivery_fee_plu);
    const card = !!venue.delivery_card && !!(await dinein.payMethodFor(email));
    const reason = closedReason(venue) || (!card && !venue.delivery_cash
      ? 'Delivery cannot be paid for just now. Please call the café.' : null);
    const state = openState(venue);
    return {
      available: !reason && !(state.enforced && !state.open),
      reason: reason || (state.enforced && !state.open ? (venue.closed_message || 'The kitchen is closed just now.') : null),
      open: state,
      radius_m: Number(venue.delivery_radius_m),
      radius_miles: Math.round((Number(venue.delivery_radius_m) / MILE_M) * 10) / 10,
      fee_minor: fee ? fee.minor : 0,
      free_over_minor: venue.delivery_free_over_minor == null ? null : Number(venue.delivery_free_over_minor),
      min_order_minor: Number(venue.delivery_min_minor) || 0,
      minutes: Number(venue.delivery_minutes) || 45,
      pay: { card, cash: !!venue.delivery_cash },
    };
  }

  /** Measure a postcode from the venue. Throws when it cannot be measured now. */
  async function measure(venue, postcode) {
    const where = await postcodes.lookup(postcode);
    if (!where) return null;
    const distance = postcodes.distanceM(
      Number(venue.venue_lat), Number(venue.venue_lng), where.lat, where.lng
    );
    return { ...where, distance_m: distance, within: distance <= Number(venue.delivery_radius_m) };
  }

  router.get('/api/public/dinein/venue/:slug/delivery', async (req, res, next) => {
    try {
      const venue = await venueBySlug(req.params.slug);
      if (!venue) return res.status(404).json({ error: 'No venue at that address.' });
      res.json(await publicSettings(venue));
    } catch (e) {
      next(e);
    }
  });

  /** "Do you deliver to me?", before anybody fills a basket. */
  router.post('/api/public/dinein/venue/:slug/delivery/check', json, async (req, res, next) => {
    try {
      const venue = await venueBySlug(req.params.slug);
      if (!venue) return res.status(404).json({ error: 'No venue at that address.' });
      const reason = closedReason(venue);
      if (reason) return res.status(403).json({ error: reason });
      if (!postcodes.normalise(req.body && req.body.postcode)) {
        return res.status(400).json({ error: 'Please enter a full UK postcode, like SA8 4EG.' });
      }
      let where;
      try {
        where = await measure(venue, req.body.postcode);
      } catch (e) {
        console.error('[delivery] postcode lookup:', e.message);
        return res.status(503).json({ error: 'We could not check that postcode just now. Please try again.' });
      }
      if (!where) return res.status(404).json({ error: 'We could not find that postcode. Please check it.' });
      res.json({
        postcode: where.postcode,
        distance_m: where.distance_m,
        distance_miles: Math.round((where.distance_m / MILE_M) * 10) / 10,
        within: where.within,
        radius_m: Number(venue.delivery_radius_m),
      });
    } catch (e) {
      next(e);
    }
  });

  // =========================================================================
  // PLACING A DELIVERY
  // =========================================================================

  router.post('/api/public/dinein/venue/:slug/delivery/order', json, async (req, res, next) => {
    const conn = await pool.getConnection();
    try {
      const venue = await venueBySlug(req.params.slug);
      if (!venue) return res.status(404).json({ error: 'No venue at that address.' });
      const reason = closedReason(venue);
      if (reason) return res.status(403).json({ error: reason });
      const state = openState(venue);
      if (state.enforced && !state.open) {
        return res.status(409).json({
          error: venue.closed_message
            || (state.next
              ? 'The kitchen is closed. It opens ' +
                (state.next.today ? 'today' : state.next.day) + ' at ' + state.next.at + '.'
              : 'The kitchen is closed just now.'),
          closed: true,
          schedule: state,
        });
      }

      const body = req.body || {};
      const name = text(body.name, 120);
      const phone = text(body.phone, 40);
      const addr = body.address || {};
      const line1 = text(addr.line1, 120);
      const line2 = text(addr.line2, 120);
      const town = text(addr.town, 80);
      const instructions = text(body.instructions, 300);
      if (!name) return res.status(400).json({ error: 'Please leave a name for the order.' });
      if (phone.replace(/[^0-9]/g, '').length < 7) {
        return res.status(400).json({ error: 'Please leave a phone number the driver can call.' });
      }
      if (!line1) return res.status(400).json({ error: 'Please enter the house number and street.' });
      if (!postcodes.normalise(addr.postcode)) {
        return res.status(400).json({ error: 'Please enter a full UK postcode, like SA8 4EG.' });
      }
      const pay = body.pay === 'card' ? 'card' : body.pay === 'cash' ? 'cash' : null;
      if (!pay) return res.status(400).json({ error: 'Please choose how to pay.' });
      if (pay === 'cash' && !venue.delivery_cash) {
        return res.status(409).json({ error: 'Cash on delivery is not taken just now. Please pay by card.' });
      }

      let where;
      try {
        where = await measure(venue, addr.postcode);
      } catch (e) {
        console.error('[delivery] postcode lookup:', e.message);
        return res.status(503).json({ error: 'We could not check your postcode just now. Please try again.' });
      }
      if (!where) return res.status(400).json({ error: 'We could not find that postcode. Please check it.' });
      if (!where.within) {
        return res.status(422).json({
          error: `Sorry, ${where.postcode} is ${(where.distance_m / MILE_M).toFixed(1)} miles away; we deliver within ${(Number(venue.delivery_radius_m) / MILE_M).toFixed(1)} miles.`,
          out_of_area: true,
          distance_m: where.distance_m,
          radius_m: Number(venue.delivery_radius_m),
        });
      }

      const email = await dinein.emailOf(venue.office_id);
      let priced;
      try {
        priced = await core.priceBasket(conn, { officeId: venue.office_id, email, basket: body.lines });
      } catch (e) {
        if (e instanceof BasketError) return res.status(e.status).json({ error: e.message });
        throw e;
      }
      const subtotal = priced.subtotal;
      const discount = discountFor(offerOf(venue), subtotal);
      const basket = subtotal - discount;
      const minimum = Number(venue.delivery_min_minor) || 0;
      if (basket < minimum) {
        return res.status(422).json({
          error: `The minimum order for delivery is £${(minimum / 100).toFixed(2)}.`,
          below_minimum: true,
          min_order_minor: minimum,
        });
      }

      const fee = await feeProduct(email, venue.delivery_fee_plu);
      const feeMinor = feeFor(venue, fee, basket);
      const lines = priced.lines.slice();
      if (feeMinor > 0) {
        // The charge is a line for the venue's own product, so the till rings
        // it up at its own price and the takings count it.
        lines.push({
          item_id: null, plu_id: fee.plu, name: fee.name, qty: 1, unit: feeMinor,
          tax_percentage: 0, note: null, unavailable: 'remove', isModifier: false, parentIndex: null,
        });
      }
      const total = basket + feeMinor;

      let method = null;
      if (pay === 'card') {
        method = venue.delivery_card ? await dinein.payMethodFor(email) : null;
        if (!method) {
          return res.status(409).json({ error: 'Card payment is not available just now. Please choose cash on delivery.' });
        }
      }

      const who = await liveDiner(pool, dinein.dinerOf(req));
      const dinerId = who && who.office === venue.office_id ? who.id : null;
      const address = [line1, line2, town].filter(Boolean).join(', ');
      const pounds = (total / 100).toFixed(2);
      const note = [
        `DELIVERY to ${address}, ${where.postcode}`,
        pay === 'cash' ? `Cash on delivery: £${pounds}` : 'Paying online by card',
        instructions ? 'Driver: ' + instructions : null,
        text(body.note, 300) || null,
      ].filter(Boolean).join('. ');

      const { orderId, publicId } = await dinein.writeOrder(conn, {
        officeId: venue.office_id,
        email,
        tableId: null,
        label: ('Deliver ' + name).slice(0, 60),
        name,
        phone,
        note: note.slice(0, 500),
        dinerId,
        total,
        lines,
        status: method ? 'awaiting_payment' : 'placed',
        extra: {
          fulfilment: 'delivery',
          delivery_address: address.slice(0, 300),
          delivery_postcode: where.postcode,
          delivery_lat: where.lat,
          delivery_lng: where.lng,
          delivery_distance_m: where.distance_m,
          delivery_fee_minor: feeMinor,
          delivery_state: 'waiting',
          delivery_instructions: instructions || null,
          cash_due_minor: pay === 'cash' ? total : 0,
        },
      });

      let payUrl = null;
      if (method) {
        payUrl = await dinein.startCardPayment(method, {
          orderId, publicId, total, venue, lines,
          redirectUrl: dinein.publicBase(req, venue) + '/o/' + publicId,
        });
        if (!payUrl) {
          return res.status(502).json({ error: 'The card payment page could not be opened. Nothing was charged; please try again or choose cash.' });
        }
      }

      res.status(201).json({
        ok: true,
        public_id: publicId,
        number: orderId,
        subtotal_minor: subtotal,
        discount_minor: discount,
        delivery_fee_minor: feeMinor,
        total_minor: total,
        status: method ? 'awaiting_payment' : 'placed',
        pay_url: payUrl,
        delivery_minutes: Number(venue.delivery_minutes) || 45,
      });
    } catch (e) {
      await conn.rollback().catch(() => {});
      next(e);
    } finally {
      conn.release();
    }
  });

  // =========================================================================
  // A CUSTOMER'S ACCOUNT: saved addresses, and deleting the account
  // =========================================================================

  async function dinerRow(req) {
    const who = await liveDiner(pool, dinein.dinerOf(req));
    if (!who) return null;
    const [[d]] = await pool.query(
      'SELECT id, office_id, pass_hash FROM dinein_diners WHERE id = ? AND office_id = ?',
      [who.id, who.office]
    );
    return d || null;
  }

  router.get('/api/public/dinein/account/addresses', async (req, res, next) => {
    try {
      const d = await dinerRow(req);
      if (!d) return res.status(401).json({ error: 'Please sign in again.' });
      const [rows] = await pool.query(
        'SELECT id, label, line1, line2, town, postcode, instructions FROM dinein_diner_addresses' +
          ' WHERE diner_id = ? ORDER BY id DESC',
        [d.id]
      );
      res.json({ addresses: rows });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/public/dinein/account/addresses', json, async (req, res, next) => {
    try {
      const d = await dinerRow(req);
      if (!d) return res.status(401).json({ error: 'Please sign in again.' });
      const b = req.body || {};
      const line1 = text(b.line1, 120);
      const postcode = postcodes.normalise(b.postcode);
      if (!line1) return res.status(400).json({ error: 'Please enter the house number and street.' });
      if (!postcode) return res.status(400).json({ error: 'Please enter a full UK postcode, like SA8 4EG.' });
      const [[count]] = await pool.query(
        'SELECT COUNT(*) AS n FROM dinein_diner_addresses WHERE diner_id = ?', [d.id]
      );
      if (Number(count.n) >= 10) return res.status(409).json({ error: 'You can keep up to 10 addresses. Delete one first.' });
      const [r] = await pool.execute(
        'INSERT INTO dinein_diner_addresses (diner_id, office_id, label, line1, line2, town, postcode, instructions)' +
          ' VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [d.id, d.office_id, text(b.label, 40) || null, line1, text(b.line2, 120) || null,
          text(b.town, 80) || null, postcode, text(b.instructions, 300) || null]
      );
      res.status(201).json({ ok: true, id: r.insertId, postcode });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/api/public/dinein/account/addresses/:id', async (req, res, next) => {
    try {
      const d = await dinerRow(req);
      if (!d) return res.status(401).json({ error: 'Please sign in again.' });
      const [r] = await pool.execute(
        'DELETE FROM dinein_diner_addresses WHERE id = ? AND diner_id = ?', [req.params.id, d.id]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'No such address.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Delete the account (both app stores require it in the app). The orders
   * stay, because they are the venue's records of sales, but no longer name
   * the account; the addresses and the login go.
   */
  router.post('/api/public/dinein/account/delete', json, async (req, res, next) => {
    try {
      const d = await dinerRow(req);
      if (!d) return res.status(401).json({ error: 'Please sign in again.' });
      if (d.pass_hash) {
        const ok = await bcrypt.compare(String((req.body && req.body.password) || ''), d.pass_hash);
        if (!ok) return res.status(403).json({ error: 'That password is not right.' });
      }
      const conn = await pool.getConnection();
      try {
        await conn.beginTransaction();
        await conn.execute('UPDATE dinein_orders SET diner_id = NULL WHERE diner_id = ?', [d.id]);
        await conn.execute('DELETE FROM dinein_diner_addresses WHERE diner_id = ?', [d.id]);
        await conn.execute('DELETE FROM dinein_diners WHERE id = ?', [d.id]);
        await conn.commit();
      } catch (e) {
        await conn.rollback().catch(() => {});
        throw e;
      } finally {
        conn.release();
      }
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // =========================================================================
  // RESTAURANT MODE: staff sign-in
  // =========================================================================

  /** What the app needs to offer "Continue with Vesopa". */
  router.get('/api/delivery/vesopa/enabled', (_req, res) => {
    res.json(vesopa && vesopa.enabled && vesopa.clientId
      ? { enabled: true, issuer: vesopa.issuer, clientId: vesopa.clientId }
      : { enabled: false });
  });

  function staffToken(user) {
    return jwt.sign(
      { scope: STAFF_SCOPE, sub: user.id, officeId: user.officeId, office: user.officeEmail },
      secret,
      { expiresIn: STAFF_DAYS + 'd' }
    );
  }

  async function finishSignIn(user, res) {
    const access = await accessOf(user.id, user.officeId);
    if (!access) return res.status(403).json({ error: 'This account cannot use this venue.' });
    if (!access.manage && !access.drive) {
      return res.status(403).json({
        error: 'Your role does not include deliveries. Ask your manager to give you the Driver role, or the Delivery permissions.',
      });
    }
    return res.json({ token: staffToken(user), me: meOf(access) });
  }

  router.post('/api/delivery/staff/signin', json, async (req, res, next) => {
    try {
      if (!vesopa || !vesopa.enabled) return res.status(503).json({ error: 'Vesopa sign-in is not switched on here.' });
      let claims;
      try {
        claims = await verifyIdToken((req.body || {}).id_token);
      } catch (e) {
        console.warn('[delivery] refused a token:', e.message);
        return res.status(401).json({ error: 'That sign-in could not be accepted.' });
      }
      if (!claims.email || claims.email_verified !== true) {
        return res.status(403).json({ error: 'Your Vesopa account has no confirmed email address.' });
      }
      const user = await linkAndFind(pool, claims);
      if (!user) return res.status(403).json({ error: 'There is no staff login for that address. Ask your manager to add you.' });
      if (user.blocked) return res.status(403).json({ error: user.blocked });
      if (!user.officeEmail && user.role !== 'admin') {
        return res.status(403).json({ error: 'Your account is not attached to a venue.' });
      }
      const placed = await resolveTillSite(pool, user, { canAsk: true, officeId: (req.body || {}).office_id });
      if (placed.error) return res.status(403).json({ error: placed.error });
      if (placed.choose) {
        return res.json({ choose_site: true, sites: placed.choose, pick_token: sitePickToken(user.id, secret) });
      }
      if (!placed.user.officeId) return res.status(403).json({ error: 'Your account is not attached to a venue.' });
      return finishSignIn(placed.user, res);
    } catch (e) {
      next(e);
    }
  });

  /** The site chosen, for somebody who manages more than one. */
  router.post('/api/delivery/staff/signin/site', json, async (req, res, next) => {
    try {
      let userId;
      try {
        userId = readSitePickToken((req.body || {}).pick_token, secret);
      } catch {
        return res.status(401).json({ error: 'That took too long. Please sign in again.' });
      }
      const [[row]] = await pool.query(
        `SELECT u.id, u.email, u.name, u.role, u.approved, u.office_id,
                o.name AS office_name, o.contact_email AS office_email
           FROM backoffice_users u LEFT JOIN offices o ON o.id = u.office_id
          WHERE u.id = ?`,
        [userId]
      );
      if (!row || row.approved !== 'Y') return res.status(403).json({ error: 'That account can no longer sign in.' });
      const user = {
        id: row.id, email: row.email, name: row.name, role: row.role || 'office',
        officeId: row.office_id, officeName: row.office_name, officeEmail: row.office_email,
      };
      const placed = await resolveTillSite(pool, user, { canAsk: true, officeId: (req.body || {}).office_id });
      if (placed.error) return res.status(403).json({ error: placed.error });
      if (placed.choose) return res.status(400).json({ error: 'Which venue?' });
      return finishSignIn(placed.user, res);
    } catch (e) {
      next(e);
    }
  });

  /**
   * Who this is and what they may do at this site, read now. Null when the
   * login is gone, not approved, or no longer has the site.
   */
  async function accessOf(userId, officeId) {
    const [[u]] = await pool.query(
      `SELECT u.id, u.name, u.email, u.approved, u.role, u.role_id, r.id AS rid, r.permissions,
              o.id AS office_id, o.name AS office_name, o.contact_email AS office_email,
              COALESCE(o.status, 'active') AS office_status
         FROM backoffice_users u
         LEFT JOIN bo_user_roles r ON r.id = u.role_id
         JOIN offices o ON o.id = ?
        WHERE u.id = ?`,
      [officeId, userId]
    );
    if (!u || u.approved !== 'Y') return null;
    if (u.role !== 'admin') {
      if (u.office_status !== 'active') return null;
      const sites = await sitesFor(pool, u.id);
      if (!sites.some((s) => Number(s.id) === Number(officeId))) return null;
    }
    // No role (or the role since deleted): unrestricted, as in the back office.
    const unrestricted = u.role === 'admin' || u.role_id == null || u.rid == null;
    const granted = unrestricted ? null : new Set(parsePermissions(u.permissions));
    const manage = unrestricted || granted.has('delivery.manage');
    const drive = unrestricted || granted.has('delivery.drive') || manage;
    return {
      userId: u.id, name: u.name || u.email, email: u.email, role: u.role,
      officeId: u.office_id, officeName: u.office_name, officeEmail: u.office_email,
      manage, drive,
    };
  }

  function meOf(a) {
    return {
      id: a.userId, name: a.name, email: a.email,
      venue: { id: a.officeId, name: a.officeName },
      can: { manage: a.manage, drive: a.drive },
    };
  }

  /** Middleware: a Restaurant-mode token, and what its holder may do now. */
  const staff = async (req, res, next) => {
    try {
      const header = String(req.headers.authorization || '');
      if (!header.startsWith('Bearer ')) return res.status(401).json({ error: 'Please sign in.' });
      let claims;
      try {
        claims = jwt.verify(header.slice(7), secret);
      } catch {
        return res.status(401).json({ error: 'Please sign in again.' });
      }
      if (claims.scope !== STAFF_SCOPE || !claims.officeId) return res.status(401).json({ error: 'Please sign in again.' });
      const access = await accessOf(claims.sub, claims.officeId);
      if (!access || (!access.manage && !access.drive)) {
        return res.status(403).json({ error: 'This account can no longer use deliveries here.', signed_out: true });
      }
      req.staff = access;
      next();
    } catch (e) {
      next(e);
    }
  };
  const manager = (req, res, next) => (req.staff.manage
    ? next()
    : res.status(403).json({ error: 'Only a manager can do that.', permission: 'delivery.manage' }));

  router.get('/api/delivery/staff/me', staff, (req, res) => res.json(meOf(req.staff)));

  /**
   * A back-office session for the same person at the same site, for the
   * pages the back office already serves (stock, reports). Its own role
   * decides what those answer (permission_gate.js). Managers only.
   */
  router.post('/api/delivery/staff/session', staff, manager, (req, res) => {
    const s = req.staff;
    res.json({
      token: issueToken({ id: s.userId, email: s.email, name: s.name, role: s.role, officeId: s.officeId }, secret),
      expires_in: 12 * 3600,
    });
  });

  /** This phone's notification token, under this person (bo_push_devices). */
  router.post('/api/delivery/staff/push', staff, json, async (req, res, next) => {
    try {
      const token = String((req.body && req.body.token) || '').trim();
      const platform = String((req.body && req.body.platform) || '').toLowerCase();
      if (!/^[A-Za-z0-9_:\-.]{20,4096}$/.test(token)) return res.status(400).json({ error: 'That is not a notification token.' });
      if (!['android', 'ios'].includes(platform)) return res.status(400).json({ error: 'Platform must be android or ios.' });
      const s = req.staff;
      // Managers hear about every new order; a driver only about their own jobs.
      const prefs = s.manage ? { orders: true } : { orders: false };
      const hash = require('crypto').createHash('sha256').update(token).digest('hex');
      await pool.execute(
        `INSERT INTO bo_push_devices (office, user_id, role, app, platform, token, token_hash, prefs)
         VALUES (?, ?, ?, 'scrumvx', ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE office = VALUES(office), user_id = VALUES(user_id), role = VALUES(role),
           app = VALUES(app), platform = VALUES(platform), prefs = VALUES(prefs), disabled_at = NULL, fail_count = 0`,
        [s.officeEmail, String(s.userId), String(s.role || '').slice(0, 32) || null, platform, token, hash, JSON.stringify(prefs)]
      );
      res.status(201).json({ ok: true });
    } catch (e) {
      if (missing(e)) return res.status(503).json({ error: 'Notifications are not set up on this server yet.' });
      next(e);
    }
  });

  /** Tell one member of staff's phones (a driver given a job). Best effort. */
  async function notifyUser(officeEmail, userId, msg) {
    if (!sendFcm) return;
    try {
      const [devs] = await pool.query(
        "SELECT id, token FROM bo_push_devices WHERE office = ? AND user_id = ? AND app = 'scrumvx' AND disabled_at IS NULL",
        [officeEmail, String(userId)]
      );
      for (const d of devs) {
        const r = await sendFcm({ endpoint: d.token }, { title: msg.title, body: msg.body, id: msg.tag, kind: 'delivery' }, { which: 'go' });
        if (r === 'gone') await pool.query('UPDATE bo_push_devices SET disabled_at = NOW() WHERE id = ?', [d.id]);
      }
    } catch (e) {
      if (!missing(e)) console.warn('[delivery] push:', e.message);
    }
  }

  // =========================================================================
  // RESTAURANT MODE: orders and deliveries
  // =========================================================================

  /** One order, as the app shows it. */
  function shape(o) {
    const delivery = o.fulfilment === 'delivery'
      ? {
        state: o.delivery_state,
        address: o.delivery_address,
        postcode: o.delivery_postcode,
        lat: o.delivery_lat == null ? null : Number(o.delivery_lat),
        lng: o.delivery_lng == null ? null : Number(o.delivery_lng),
        distance_m: o.delivery_distance_m,
        fee_minor: o.delivery_fee_minor,
        instructions: o.delivery_instructions,
        driver_id: o.driver_user_id,
        driver_name: o.driver_name,
        assigned_at: o.assigned_at,
        out_at: o.out_at,
        delivered_at: o.delivered_at,
        cash_due_minor: o.cash_due_minor,
        cash_collected: !!o.cash_collected,
        note: o.delivery_note,
      }
      : null;
    return {
      id: o.id,
      public_id: o.public_id,
      number: o.id,
      label: o.table_label,
      kind: delivery ? 'delivery' : (o.table_id == null ? 'collection' : 'table'),
      status: o.status,
      status_note: o.status_note,
      name: o.customer_name,
      phone: o.customer_phone,
      note: o.note,
      total_minor: o.total_minor,
      pay_status: o.pay_status || null,
      paid_minor: o.paid_minor || 0,
      placed_at: o.placed_at,
      accepted_at: o.accepted_at,
      ready_at: o.ready_at,
      served_at: o.served_at,
      eta_minutes: o.eta_minutes,
      on_till_bill: !!o.order_id,
      delivery,
      lines: (o.lines || []).map((l) => ({
        name: l.name, qty: l.qty, unit_price_minor: l.unit_price_minor, note: l.note,
        is_modifier: !!l.is_modifier, allergens: l.allergens || [],
      })),
    };
  }

  router.get('/api/delivery/staff/orders', staff, async (req, res, next) => {
    try {
      const s = req.staff;
      const history = req.query.view === 'history';
      const rows = await dinein.readOrders(s.officeId, history
        ? { limit: 150, sinceHours: 24, liveOnly: true }
        : { status: 'placed,accepted,ready', limit: 150, sinceHours: 48, liveOnly: true });
      let list = rows;
      if (!s.manage) {
        // A driver sees their own deliveries, nothing else.
        list = rows.filter((o) => o.fulfilment === 'delivery' && Number(o.driver_user_id) === Number(s.userId));
      }
      if (!history) {
        // A delivery stays live until it is handed over, even once a till
        // has marked it served.
        list = list.filter((o) => o.fulfilment !== 'delivery' || !['delivered'].includes(o.delivery_state));
        if (s.manage || s.drive) {
          const [served] = await pool.query(
            "SELECT id FROM dinein_orders WHERE office_id = ? AND fulfilment = 'delivery'" +
              " AND status = 'served' AND delivery_state IN ('waiting', 'assigned', 'out', 'failed')" +
              ' AND placed_at >= (NOW() - INTERVAL 48 HOUR)' +
              (s.manage ? '' : ' AND driver_user_id = ?'),
            s.manage ? [s.officeId] : [s.officeId, s.userId]
          );
          if (served.length) {
            const extra = await dinein.readOrders(s.officeId, { status: 'served', limit: 150, sinceHours: 48, liveOnly: true });
            const ids = new Set(served.map((r) => r.id));
            list = list.concat(extra.filter((o) => ids.has(o.id)));
          }
        }
      }
      res.json({ orders: list.map(shape) });
    } catch (e) {
      next(e);
    }
  });

  async function orderOf(officeId, id) {
    const [[o]] = await pool.query(
      'SELECT * FROM dinein_orders WHERE id = ? AND office_id = ?', [id, officeId]
    );
    return o || null;
  }

  function changed(s, id, extra = {}) {
    broadcast({ type: 'dinein.changed', order_id: Number(id), ...extra }, { office: s.officeEmail });
  }

  // Accept, mark ready, collected (served), reject: the till's own transitions
  // (dinein.moveOrder), so a phone and a till can never disagree about what is
  // allowed. "Collected" is for collection orders; a delivery is finished by
  // its driver (delivered), which marks it served itself.
  router.post(['accepted', 'ready', 'served', 'rejected'].map((a) => '/api/delivery/staff/orders/:id/' + a), staff, manager, json, async (req, res, next) => {
    try {
      const action = req.path.split('/').pop();
      const out = await dinein.moveOrder(req.staff.officeId, req.params.id, action, {
        note: req.body && req.body.note,
      });
      res.status(out.status).json(out.json);
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/delivery/staff/orders/:id/refund', staff, manager, json, async (req, res, next) => {
    try {
      const out = await dinein.refundOrder(req.staff.officeId, req.params.id, req.body && req.body.reason);
      if (out.status === 200) {
        await pool.execute(
          "UPDATE dinein_orders SET delivery_state = IF(fulfilment = 'delivery', 'failed', delivery_state) WHERE id = ?",
          [req.params.id]
        );
      }
      res.status(out.status).json(out.json);
    } catch (e) {
      next(e);
    }
  });

  /** The people a manager may send with a delivery. */
  async function driversOf(officeId) {
    const [users] = await pool.query(
      `SELECT DISTINCT u.id, u.name, u.email, u.role, u.role_id, r.id AS rid, r.permissions, r.display_name
         FROM backoffice_users u
         LEFT JOIN bo_user_roles r ON r.id = u.role_id
         LEFT JOIN bo_user_sites s ON s.user_id = u.id
        WHERE u.approved = 'Y' AND (u.office_id = ? OR s.office_id = ?)
        ORDER BY u.name`,
      [officeId, officeId]
    ).catch(async (e) => {
      if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
      return pool.query(
        `SELECT u.id, u.name, u.email, u.role, u.role_id, r.id AS rid, r.permissions, r.display_name
           FROM backoffice_users u LEFT JOIN bo_user_roles r ON r.id = u.role_id
          WHERE u.approved = 'Y' AND u.office_id = ? ORDER BY u.name`,
        [officeId]
      );
    });
    return users
      .filter((u) => u.role !== 'admin')
      .map((u) => {
        const unrestricted = u.role_id == null || u.rid == null;
        const g = unrestricted ? null : new Set(parsePermissions(u.permissions));
        return {
          id: u.id,
          name: u.name || u.email,
          role: unrestricted ? null : u.display_name,
          driver: unrestricted || g.has('delivery.drive') || g.has('delivery.manage'),
          driver_role: !unrestricted && g.has('delivery.drive') && !g.has('delivery.manage'),
        };
      })
      .filter((u) => u.driver);
  }

  router.get('/api/delivery/staff/drivers', staff, manager, async (req, res, next) => {
    try {
      const drivers = await driversOf(req.staff.officeId);
      // How many deliveries each has on now, so the manager can spread them.
      const [busy] = await pool.query(
        "SELECT driver_user_id, COUNT(*) AS n FROM dinein_orders WHERE office_id = ? AND fulfilment = 'delivery'" +
          " AND delivery_state IN ('assigned', 'out') GROUP BY driver_user_id",
        [req.staff.officeId]
      );
      const load = new Map(busy.map((b) => [Number(b.driver_user_id), Number(b.n)]));
      res.json({ drivers: drivers.map((d) => ({ ...d, active: load.get(Number(d.id)) || 0 })) });
    } catch (e) {
      next(e);
    }
  });

  /** Send a delivery with a driver, or take it back (driver_id null). */
  router.post('/api/delivery/staff/orders/:id/assign', staff, manager, json, async (req, res, next) => {
    try {
      const s = req.staff;
      const o = await orderOf(s.officeId, req.params.id);
      if (!o) return res.status(404).json({ error: 'No such order.' });
      if (o.fulfilment !== 'delivery') return res.status(409).json({ error: 'That order is not a delivery.' });
      if (!['accepted', 'ready', 'served'].includes(o.status)) {
        return res.status(409).json({ error: o.status === 'placed' ? 'Accept the order first.' : 'That order is no longer going out.' });
      }
      if (!['waiting', 'assigned', 'failed'].includes(o.delivery_state)) {
        return res.status(409).json({ error: o.delivery_state === 'out' ? 'The driver is already on the way.' : 'That delivery is finished.' });
      }
      const driverId = req.body && req.body.driver_id != null ? Number(req.body.driver_id) : null;
      if (driverId == null) {
        await pool.execute(
          "UPDATE dinein_orders SET driver_user_id = NULL, driver_name = NULL, assigned_at = NULL, delivery_state = 'waiting' WHERE id = ?",
          [o.id]
        );
        changed(s, o.id, { delivery_state: 'waiting' });
        return res.json({ ok: true, delivery_state: 'waiting' });
      }
      const driver = (await driversOf(s.officeId)).find((d) => Number(d.id) === driverId);
      if (!driver) return res.status(400).json({ error: 'That person cannot take deliveries here.' });
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET driver_user_id = ?, driver_name = ?, assigned_at = NOW(), delivery_state = 'assigned', delivery_note = NULL" +
          " WHERE id = ? AND delivery_state IN ('waiting', 'assigned', 'failed')",
        [driver.id, String(driver.name).slice(0, 120), o.id]
      );
      if (!r.affectedRows) return res.status(409).json({ error: 'That delivery has just moved on. Refresh and try again.' });
      changed(s, o.id, { delivery_state: 'assigned' });
      notifyUser(s.officeEmail, driver.id, {
        title: 'New delivery: ' + (o.customer_name || 'order #' + o.id),
        body: [o.delivery_address, o.delivery_postcode].filter(Boolean).join(', ') +
          (Number(o.cash_due_minor) > 0 ? ` · collect £${(Number(o.cash_due_minor) / 100).toFixed(2)} cash` : ' · paid'),
        tag: 'delivery-' + o.id,
      });
      res.json({ ok: true, delivery_state: 'assigned', driver: { id: driver.id, name: driver.name } });
    } catch (e) {
      next(e);
    }
  });

  /** The driver's own job, or a manager acting for them. */
  async function jobOf(req, res) {
    const s = req.staff;
    const o = await orderOf(s.officeId, req.params.id);
    if (!o || o.fulfilment !== 'delivery') {
      res.status(404).json({ error: 'No such delivery.' });
      return null;
    }
    if (!s.manage && Number(o.driver_user_id) !== Number(s.userId)) {
      res.status(404).json({ error: 'No such delivery.' });
      return null;
    }
    return o;
  }

  router.post('/api/delivery/staff/orders/:id/pickup', staff, json, async (req, res, next) => {
    try {
      const o = await jobOf(req, res);
      if (!o) return;
      if (!['accepted', 'ready', 'served'].includes(o.status)) {
        return res.status(409).json({ error: 'That order is not ready to go out.' });
      }
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET delivery_state = 'out', out_at = NOW() WHERE id = ? AND delivery_state = 'assigned'" +
          " AND status NOT IN ('rejected', 'cancelled')",
        [o.id]
      );
      if (!r.affectedRows) {
        return res.status(409).json({ error: o.delivery_state === 'out' ? 'Already on the way.' : 'Assign a driver first.' });
      }
      changed(req.staff, o.id, { delivery_state: 'out' });
      res.json({ ok: true, delivery_state: 'out' });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/delivery/staff/orders/:id/delivered', staff, json, async (req, res, next) => {
    try {
      const o = await jobOf(req, res);
      if (!o) return;
      const due = Number(o.cash_due_minor) || 0;
      if (due > 0 && !(req.body && req.body.cash_collected === true)) {
        return res.status(400).json({
          error: `Collect £${(due / 100).toFixed(2)} cash first, then confirm it.`,
          cash_due_minor: due,
        });
      }
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET delivery_state = 'delivered', delivered_at = NOW(), cash_collected = ?" +
          " WHERE id = ? AND delivery_state = 'out'" +
          // Not an order that was turned down or cancelled after it went out.
          " AND status NOT IN ('rejected', 'cancelled')",
        [due > 0 ? 1 : 0, o.id]
      );
      if (!r.affectedRows) {
        return res.status(409).json({ error: o.delivery_state === 'delivered' ? 'Already delivered.'
          : ['rejected', 'cancelled'].includes(o.status) ? 'That order was cancelled. Bring it back to the restaurant.'
          : 'Tap Picked up first.' });
      }
      // Already on a till bill: the till's order is finished too. Not on one
      // yet: it stays on the tills, "accepted, not on a bill", to be rung up.
      if (o.order_id && ['accepted', 'ready'].includes(o.status)) {
        await dinein.moveOrder(req.staff.officeId, o.id, 'served', {});
      }
      if (due > 0) {
        await pool.execute(
          'UPDATE dinein_orders SET status_note = ? WHERE id = ?',
          [`Delivered. £${(due / 100).toFixed(2)} cash is with ${firstName(req.staff.name)}.`, o.id]
        );
      }
      changed(req.staff, o.id, { delivery_state: 'delivered' });
      res.json({ ok: true, delivery_state: 'delivered', cash_collected_minor: due });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/delivery/staff/orders/:id/failed', staff, json, async (req, res, next) => {
    try {
      const o = await jobOf(req, res);
      if (!o) return;
      const why = text(req.body && req.body.reason, 300);
      if (!why) return res.status(400).json({ error: 'Say what happened, for the manager.' });
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET delivery_state = 'failed', delivery_note = ? WHERE id = ? AND delivery_state IN ('assigned', 'out')",
        [why, o.id]
      );
      if (!r.affectedRows) return res.status(409).json({ error: 'That delivery is not on its way.' });
      changed(req.staff, o.id, { delivery_state: 'failed' });
      res.json({ ok: true, delivery_state: 'failed' });
    } catch (e) {
      next(e);
    }
  });

  // =========================================================================
  // RESTAURANT MODE: settings and the menu
  // =========================================================================

  async function settingsOf(officeId) {
    const venue = await venueByOffice(officeId);
    if (!venue) return null;
    const email = await dinein.emailOf(officeId);
    const fee = await feeProduct(email, venue.delivery_fee_plu);
    return {
      venue: {
        name: venue.display_name,
        slug: venue.slug,
        published: !!venue.is_published,
        postcode: venue.postcode,
        located: venue.venue_lat != null && venue.venue_lng != null,
      },
      ordering_open: !!venue.ordering_open,
      collection_open: !!venue.collection_open,
      delivery_open: !!venue.delivery_open,
      radius_miles: Math.round((Number(venue.delivery_radius_m) / MILE_M) * 10) / 10,
      fee_product: fee ? { plu: fee.plu, name: fee.name, price_minor: fee.minor } : null,
      free_over_minor: venue.delivery_free_over_minor == null ? null : Number(venue.delivery_free_over_minor),
      min_order_minor: Number(venue.delivery_min_minor) || 0,
      minutes: Number(venue.delivery_minutes) || 45,
      pay_card: !!venue.delivery_card,
      pay_cash: !!venue.delivery_cash,
      card_ready: !!(await dinein.payMethodFor(email)),
    };
  }

  router.get('/api/delivery/staff/settings', staff, manager, async (req, res, next) => {
    try {
      const out = await settingsOf(req.staff.officeId);
      if (!out) return res.status(404).json({ error: 'Set up the online menu in the back office first (Dine-in).' });
      res.json(out);
    } catch (e) {
      next(e);
    }
  });

  const money = (v) => (v === null || v === '' ? null : Math.round(Number(v)));
  const okMoney = (v) => v === null || (Number.isInteger(v) && v >= 0 && v <= 100000);

  router.put('/api/delivery/staff/settings', staff, manager, json, async (req, res, next) => {
    try {
      const s = req.staff;
      const venue = await venueByOffice(s.officeId);
      if (!venue) return res.status(404).json({ error: 'Set up the online menu in the back office first (Dine-in).' });
      const b = req.body || {};
      const sets = [];
      const args = [];
      const set = (col, val) => { sets.push(col + ' = ?'); args.push(val); };

      for (const flag of ['ordering_open', 'collection_open', 'delivery_open']) {
        if (b[flag] !== undefined) set(flag, b[flag] ? 1 : 0);
      }
      if (b.radius_miles !== undefined) {
        const miles = Number(b.radius_miles);
        if (!(miles >= 0.5 && miles <= 30)) return res.status(400).json({ error: 'The delivery distance must be between 0.5 and 30 miles.' });
        set('delivery_radius_m', Math.round(miles * MILE_M));
      }
      if (b.free_over_minor !== undefined) {
        const v = money(b.free_over_minor);
        if (!okMoney(v)) return res.status(400).json({ error: 'Free delivery over must be an amount up to £1,000, or blank.' });
        set('delivery_free_over_minor', v);
      }
      if (b.min_order_minor !== undefined) {
        const v = money(b.min_order_minor);
        if (v === null || !okMoney(v)) return res.status(400).json({ error: 'The minimum order must be an amount up to £1,000.' });
        set('delivery_min_minor', v);
      }
      if (b.minutes !== undefined) {
        const v = Math.round(Number(b.minutes));
        if (!(v >= 10 && v <= 240)) return res.status(400).json({ error: 'Delivery time must be between 10 and 240 minutes.' });
        set('delivery_minutes', v);
      }
      if (b.pay_card !== undefined) set('delivery_card', b.pay_card ? 1 : 0);
      if (b.pay_cash !== undefined) set('delivery_cash', b.pay_cash ? 1 : 0);
      const payCard = b.pay_card !== undefined ? !!b.pay_card : !!venue.delivery_card;
      const payCash = b.pay_cash !== undefined ? !!b.pay_cash : !!venue.delivery_cash;
      if (!payCard && !payCash) return res.status(400).json({ error: 'Keep at least one way to pay.' });

      const email = await dinein.emailOf(s.officeId);
      if (b.fee_plu !== undefined) {
        if (b.fee_plu === null) {
          set('delivery_fee_plu', null);
        } else {
          const fee = await feeProduct(email, Number(b.fee_plu));
          if (!fee) return res.status(400).json({ error: 'That product is not in the catalogue.' });
          set('delivery_fee_plu', fee.plu);
        }
      }

      // Where the venue is: from its postcode, whenever the postcode changes
      // or delivery is switched on without a position yet.
      let postcode = venue.postcode;
      if (b.postcode !== undefined) {
        postcode = postcodes.normalise(b.postcode);
        if (!postcode) return res.status(400).json({ error: "Please enter the venue's full postcode, like SA8 4EG." });
        set('postcode', postcode);
      }
      const opening = b.delivery_open !== undefined ? !!b.delivery_open : !!venue.delivery_open;
      if (b.postcode !== undefined || (opening && venue.venue_lat == null)) {
        if (!postcode) {
          return res.status(409).json({ error: "Add the venue's postcode first, so deliveries can be measured from it." });
        }
        let where;
        try {
          where = await postcodes.lookup(postcode);
        } catch (e) {
          console.error('[delivery] venue postcode lookup:', e.message);
          return res.status(503).json({ error: 'The postcode could not be checked just now. Please try again.' });
        }
        if (!where) return res.status(400).json({ error: 'That postcode was not found. Please check it.' });
        set('venue_lat', where.lat);
        set('venue_lng', where.lng);
      }

      if (sets.length) {
        await pool.execute('UPDATE dinein_venue SET ' + sets.join(', ') + ' WHERE office_id = ?', [...args, s.officeId]);
        broadcast({ type: 'dinein.updated' });
      }
      res.json(await settingsOf(s.officeId));
    } catch (e) {
      next(e);
    }
  });

  /** The catalogue, to choose the delivery charge product. */
  router.get('/api/delivery/staff/products', staff, manager, async (req, res, next) => {
    try {
      const q = text(req.query.q, 60);
      const [rows] = await pool.query(
        'SELECT pluid, product_name, price FROM bo_products WHERE email = ?' +
          (q ? ' AND product_name LIKE ?' : '') +
          ' AND COALESCE(is_modifier, 0) = 0 ORDER BY product_name LIMIT 30',
        q ? [req.staff.officeEmail, '%' + q.replace(/[%_\\]/g, '\\$&') + '%'] : [req.staff.officeEmail]
      ).catch(async (e) => {
        if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        return pool.query(
          'SELECT pluid, product_name, price FROM bo_products WHERE email = ?' +
            (q ? ' AND product_name LIKE ?' : '') + ' ORDER BY product_name LIMIT 30',
          q ? [req.staff.officeEmail, '%' + q.replace(/[%_\\]/g, '\\$&') + '%'] : [req.staff.officeEmail]
        );
      });
      res.json({ products: rows.map((p) => ({ plu: Number(p.pluid), name: p.product_name, price_minor: minorOf(p.price) })) });
    } catch (e) {
      next(e);
    }
  });

  /** The online menu, with each dish's sold-out switch. */
  router.get('/api/delivery/staff/menu', staff, manager, async (req, res, next) => {
    try {
      const officeId = req.staff.officeId;
      const [sections] = await pool.query(
        'SELECT id, name FROM dinein_sections WHERE office_id = ? AND active = 1 ORDER BY sort_order, id',
        [officeId]
      );
      const [items] = await pool.query(
        'SELECT i.id, i.section_id, i.plu_id, COALESCE(NULLIF(i.name, \'\'), p.product_name) AS name,' +
          ' p.price, i.available' +
          '  FROM dinein_items i LEFT JOIN bo_products p ON p.email = ? AND p.pluid = i.plu_id' +
          ' WHERE i.office_id = ? ORDER BY i.sort_order, i.id',
        [req.staff.officeEmail, officeId]
      );
      res.json({
        sections: sections.map((sec) => ({
          id: sec.id,
          name: sec.name,
          items: items.filter((i) => i.section_id === sec.id).map((i) => ({
            id: i.id, plu: i.plu_id, name: i.name, price_minor: minorOf(i.price), available: !!i.available,
          })),
        })),
      });
    } catch (e) {
      next(e);
    }
  });

  /** Sold out, or back on: the same switch as the back office's Stock page. */
  router.post('/api/delivery/staff/menu/items/:id/available', staff, manager, json, async (req, res, next) => {
    try {
      const available = !!(req.body && req.body.available);
      const [r] = await pool.execute(
        'UPDATE dinein_items SET available = ? WHERE id = ? AND office_id = ?',
        [available ? 1 : 0, req.params.id, req.staff.officeId]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'No such dish.' });
      broadcast({ type: 'dinein.updated' });
      broadcast({ type: 'stock.availability', office: req.staff.officeEmail }, { office: req.staff.officeEmail });
      res.json({ ok: true, available });
    } catch (e) {
      next(e);
    }
  });

  /**
   * A dish's price. It is the catalogue product's price -- the same one the
   * tills ring up -- so the menu and the tills can never disagree; the app
   * says so before it is changed. Managers only.
   */
  router.put('/api/delivery/staff/menu/items/:id/price', staff, manager, json, async (req, res, next) => {
    try {
      const minor = Number(req.body && req.body.price_minor);
      if (!Number.isInteger(minor) || minor < 0 || minor > 100000) {
        return res.status(400).json({ error: 'Please enter a price between £0.00 and £1,000.00.' });
      }
      const [[item]] = await pool.query(
        'SELECT plu_id FROM dinein_items WHERE id = ? AND office_id = ?',
        [req.params.id, req.staff.officeId]
      );
      if (!item || item.plu_id == null) return res.status(404).json({ error: 'No such dish.' });
      const [r] = await pool.execute(
        'UPDATE bo_products SET price = ? WHERE email = ? AND pluid = ?',
        [minor / 100, req.staff.officeEmail, item.plu_id]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'This dish has no product on the tills.' });
      broadcast({ type: 'catalogue.updated' });
      broadcast({ type: 'dinein.updated' });
      res.json({ ok: true, price_minor: minor });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Who works here and what each may do in Restaurant mode, read from their
   * back-office roles. Read-only: roles are changed in the back office, where
   * the rest of a person's permissions live. Managers only.
   */
  router.get('/api/delivery/staff/team', staff, manager, async (req, res, next) => {
    try {
      const [rows] = await pool.query(
        `SELECT u.id, u.name, u.email, u.approved, u.role, u.role_id, r.id AS rid,
                r.display_name AS role_name, r.permissions
           FROM backoffice_users u
           LEFT JOIN bo_user_roles r ON r.id = u.role_id
          WHERE u.office_id = ? AND u.approved = 'Y'
          ORDER BY u.name, u.id`,
        [req.staff.officeId]
      );
      res.json({
        team: rows.map((u) => {
          const unrestricted = u.role === 'admin' || u.role_id == null || u.rid == null;
          const granted = unrestricted ? null : new Set(parsePermissions(u.permissions));
          const manage = unrestricted || granted.has('delivery.manage');
          return {
            id: u.id,
            name: u.name || u.email,
            role: unrestricted ? 'Full access' : (u.role_name || 'Staff'),
            manage,
            drive: manage || (!unrestricted && granted.has('delivery.drive')),
            you: Number(u.id) === Number(req.staff.userId),
          };
        }),
      });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

module.exports = { deliveryRoutes, STAFF_SCOPE, STATES };
