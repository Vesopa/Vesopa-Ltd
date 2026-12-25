'use strict';
/**
 * Vesopa Drop accounts: one customer account across every restaurant.
 *
 * WHY A SEPARATE ACCOUNT
 *
 * A venue's own diner account (dinein_diners, dinein_otp.js) belongs to one
 * venue: its token names the office, and its addresses and order history are
 * that venue's. Vesopa Drop is one app for many restaurants, so a customer
 * signs in once and keeps one name, one address book and one order history
 * wherever they order (owner, 2026-12-24: "One Drop account").
 *
 * WHAT IT DOES NOT DO
 *
 * It never places or changes an order. The app still orders through the
 * venue's own routes (POST /api/public/dinein/delivery/order and /order), as a
 * guest, so tills, kitchen screens, payments and receipts are exactly as
 * before. Afterwards the app LINKS the order it just placed to the account
 * (POST /api/public/drop/orders/link), which only records who placed it.
 *
 * Sign-in is a 6-digit code to the email address, as dinein_otp.js does it:
 * the code is never stored (salted SHA-256, compared timing-safe), 10 minutes,
 * 5 tries, at most 4 codes an hour per address and 12 per connection.
 *
 * Tables: schema/schema_drop_accounts.sql (new tables only).
 *
 * The app's live order notifications (drop_push.js) are mounted at the end.
 */

const express = require('express');
const crypto = require('crypto');
const jwt = require('jsonwebtoken');

const postcodes = require('./postcodes');
const { cleanEmail, newCode, hashCode, sameHash } = require('./dinein_otp');

const SESSION_DAYS = 90;
const CODE_TTL_MINUTES = 10;
const MAX_ATTEMPTS = 5;
const MAX_SENDS_PER_EMAIL = 4; // per hour
const MAX_SENDS_PER_IP = 12; // per hour
const MAX_ADDRESSES = 10;
// An order can be linked to an account only soon after it was placed: the app
// links it straight away, and an old order's link (the public id) is not a way
// to collect somebody else's history.
const LINK_WINDOW_HOURS = 2;
const PHONE = /^[+0-9 ()-]{6,20}$/;

function text(v, max) {
  return String(v == null ? '' : v).replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, max);
}

function maskEmail(email) {
  const at = email.indexOf('@');
  if (at < 1) return email;
  const name = email.slice(0, at);
  return name.slice(0, Math.min(2, name.length)) + '•••' + email.slice(at);
}

function codeEmail(code) {
  return `<!doctype html><html><body style="margin:0;background:#F4F5F1;
  font:16px/1.5 -apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#111">
  <div style="max-width:440px;margin:0 auto;padding:32px 20px">
    <div style="background:#fff;border-radius:16px;padding:28px 24px;text-align:center">
      <div style="font-weight:800;font-size:18px;letter-spacing:.02em">Vesopa Drop</div>
      <p style="margin:18px 0 8px;color:#555">Your sign-in code</p>
      <div style="font:800 34px/1.2 ui-monospace,Menlo,Consolas,monospace;letter-spacing:.22em">${code}</div>
      <p style="margin:18px 0 0;color:#555;font-size:14px">It works for ${CODE_TTL_MINUTES} minutes.
      If you did not ask for it, you can ignore this email.</p>
    </div>
  </div></body></html>`;
}

/**
 * @param {object} o
 * @param {import('mysql2/promise').Pool} o.pool
 * @param {string} o.secret JWT secret
 * @param {Function} [o.sendMail] the mailer (src/mailer.js sendMail by default)
 */
function dropAccountRoutes({ pool, secret, sendMail }) {
  const mail = sendMail || require('./mailer').sendMail;
  const router = express.Router();
  const json = express.json({ limit: '16kb' });

  const ipOf = (req) =>
    String(req.headers['x-forwarded-for'] || '').split(',')[0].trim() || req.ip || null;

  function tokenFor(c) {
    return jwt.sign({ scope: 'drop', sub: c.id, v: c.token_version }, secret, { expiresIn: SESSION_DAYS + 'd' });
  }

  /** The signed-in customer, or null. A bad, old or signed-out token is a guest, never an error. */
  async function who(req) {
    const h = String(req.headers.authorization || '');
    if (!h.startsWith('Bearer ')) return null;
    let claims;
    try { claims = jwt.verify(h.slice(7), secret); } catch { return null; }
    if (!claims || claims.scope !== 'drop') return null;
    const [[c]] = await pool.query(
      'SELECT id, email, name, phone, token_version FROM drop_customers WHERE id = ?', [Number(claims.sub)]
    );
    if (!c || Number(c.token_version) !== Number(claims.v)) return null;
    return c;
  }

  const account = (c) => ({ email: c.email, name: c.name || null, phone: c.phone || null });
  const signIn = (res) => res.status(401).json({ error: 'Please sign in again.' });

  // ------------------------------------------------------------- sign-in

  router.post('/api/public/drop/otp/send', json, async (req, res, next) => {
    try {
      const email = cleanEmail((req.body || {}).email);
      if (!email) return res.status(400).json({ error: 'That does not look like an email address.' });
      const ip = ipOf(req);
      // Code requests (an email and an internet address each) are kept one
      // day only, as the Drop privacy policy says: long enough for the hourly
      // limits below, then gone.
      await pool.execute('DELETE FROM drop_otp WHERE created_at < NOW() - INTERVAL 24 HOUR');
      const [[perEmail]] = await pool.query(
        'SELECT COUNT(*) AS n FROM drop_otp WHERE email = ? AND created_at > NOW() - INTERVAL 1 HOUR', [email]
      );
      if (Number(perEmail.n) >= MAX_SENDS_PER_EMAIL) {
        return res.status(429).json({ error: 'That is a lot of codes. Please wait a little while before asking for another.' });
      }
      if (ip) {
        const [[perIp]] = await pool.query(
          'SELECT COUNT(*) AS n FROM drop_otp WHERE ip = ? AND created_at > NOW() - INTERVAL 1 HOUR', [ip]
        );
        if (Number(perIp.n) >= MAX_SENDS_PER_IP) {
          return res.status(429).json({ error: 'Too many codes from this connection. Please try again later.' });
        }
      }
      const code = newCode();
      const salt = crypto.randomBytes(16).toString('hex');
      const sent = await mail({
        to: email,
        subject: `${code} is your Vesopa Drop code`,
        text: `${code} is your Vesopa Drop sign-in code.\n\nIt works for ${CODE_TTL_MINUTES} minutes. `
          + 'If you did not ask for it, you can ignore this email.\n',
        html: codeEmail(code),
        account: 'menu',
        fromName: 'Vesopa Drop',
      });
      if (!sent) return res.status(503).json({ error: 'We could not send the code just now. Please try again in a moment.' });
      const challenge = crypto.randomBytes(16).toString('hex');
      await pool.execute(
        'INSERT INTO drop_otp (public_id, email, code_hash, code_salt, expires_at, ip)'
          + ' VALUES (?, ?, ?, ?, NOW() + INTERVAL ? MINUTE, ?)',
        [challenge, email, hashCode(code, salt), salt, CODE_TTL_MINUTES, ip]
      );
      res.json({ ok: true, challenge, masked: maskEmail(email), expires_in: CODE_TTL_MINUTES * 60 });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/public/drop/otp/verify', json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const wrong = { error: 'That code is not right, or it has expired.' };
      const [[ch]] = await pool.query(
        'SELECT *, (expires_at < NOW()) AS expired FROM drop_otp WHERE public_id = ?', [String(b.challenge || '')]
      );
      if (!ch || ch.consumed_at || Number(ch.expired)) return res.status(400).json(wrong);
      if (ch.attempts >= MAX_ATTEMPTS) return res.status(429).json({ error: 'Too many tries. Ask for a new code.' });
      // Counted before it is checked, so a crash or a race cannot hand out a free guess.
      await pool.execute('UPDATE drop_otp SET attempts = attempts + 1 WHERE id = ?', [ch.id]);
      const given = String(b.code || '').replace(/\D/g, '');
      if (given.length !== 6 || !sameHash(hashCode(given, ch.code_salt), ch.code_hash)) return res.status(400).json(wrong);
      // One use only, even if two requests race with the right code.
      const [used] = await pool.execute(
        'UPDATE drop_otp SET consumed_at = NOW() WHERE id = ? AND consumed_at IS NULL', [ch.id]
      );
      if (!used.affectedRows) return res.status(400).json(wrong);
      const [made] = await pool.execute('INSERT IGNORE INTO drop_customers (email) VALUES (?)', [ch.email]);
      const [[c]] = await pool.query(
        'SELECT id, email, name, phone, token_version FROM drop_customers WHERE email = ?', [ch.email]
      );
      await pool.execute('UPDATE drop_customers SET last_seen_at = NOW() WHERE id = ?', [c.id]);
      res.json({ ok: true, token: tokenFor(c), account: account(c), is_new: made.affectedRows === 1 });
    } catch (e) {
      next(e);
    }
  });

  // ------------------------------------------------------------- the account

  router.get('/api/public/drop/me', async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      res.json({ account: account(c) });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/public/drop/me', json, async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      const b = req.body || {};
      const name = 'name' in b ? text(b.name, 120) : c.name || '';
      const phone = 'phone' in b ? text(b.phone, 20) : c.phone || '';
      if (phone && !PHONE.test(phone)) return res.status(400).json({ error: 'That does not look like a phone number.' });
      await pool.execute('UPDATE drop_customers SET name = ?, phone = ? WHERE id = ?', [name || null, phone || null, c.id]);
      res.json({ ok: true, account: { email: c.email, name: name || null, phone: phone || null } });
    } catch (e) {
      next(e);
    }
  });

  /** Sign out on every phone: every token issued so far stops working. */
  router.post('/api/public/drop/signout', json, async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return res.json({ ok: true });
      await pool.execute('UPDATE drop_customers SET token_version = token_version + 1 WHERE id = ?', [c.id]);
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Delete the account (the App Store requires it in the app). The orders stay,
   * because they are the restaurants' records of sales, but no longer name the
   * account; the addresses, the links and the account go.
   */
  router.post('/api/public/drop/delete', json, async (req, res, next) => {
    let conn = null;
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      conn = await pool.getConnection();
      await conn.beginTransaction();
      await conn.execute('DELETE FROM drop_customer_orders WHERE customer_id = ?', [c.id]);
      await conn.execute('DELETE FROM drop_addresses WHERE customer_id = ?', [c.id]);
      await conn.execute('DELETE FROM drop_otp WHERE email = ?', [c.email]);
      await conn.execute('DELETE FROM drop_customers WHERE id = ?', [c.id]);
      await conn.commit();
      res.json({ ok: true });
    } catch (e) {
      if (conn) await conn.rollback().catch(() => {});
      next(e);
    } finally {
      if (conn) conn.release();
    }
  });

  // ------------------------------------------------------------- addresses

  router.get('/api/public/drop/addresses', async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      const [rows] = await pool.query(
        'SELECT id, label, line1, line2, town, postcode, instructions FROM drop_addresses'
          + ' WHERE customer_id = ? ORDER BY id DESC', [c.id]
      );
      res.json({ addresses: rows });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/public/drop/addresses', json, async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      const b = req.body || {};
      const line1 = text(b.line1, 120);
      const postcode = postcodes.normalise(b.postcode);
      if (!line1) return res.status(400).json({ error: 'Please enter the house number and street.' });
      if (!postcode) return res.status(400).json({ error: 'Please enter a full UK postcode, like SA8 4EG.' });
      const [[n]] = await pool.query('SELECT COUNT(*) AS n FROM drop_addresses WHERE customer_id = ?', [c.id]);
      if (Number(n.n) >= MAX_ADDRESSES) return res.status(409).json({ error: 'You can keep up to 10 addresses. Delete one first.' });
      const [r] = await pool.execute(
        'INSERT INTO drop_addresses (customer_id, label, line1, line2, town, postcode, instructions)'
          + ' VALUES (?, ?, ?, ?, ?, ?, ?)',
        [c.id, text(b.label, 40) || null, line1, text(b.line2, 120) || null, text(b.town, 80) || null,
          postcode, text(b.instructions, 300) || null]
      );
      res.status(201).json({ ok: true, id: r.insertId, postcode });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/api/public/drop/addresses/:id', async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      const [r] = await pool.execute('DELETE FROM drop_addresses WHERE id = ? AND customer_id = ?', [req.params.id, c.id]);
      if (!r.affectedRows) return res.status(404).json({ error: 'No such address.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ------------------------------------------------------------- orders

  /** Record that the signed-in customer placed this order (the app calls it right after ordering). */
  router.post('/api/public/drop/orders/link', json, async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      const pid = String((req.body || {}).order || '');
      if (!/^[A-Za-z0-9]{16,64}$/.test(pid)) return res.status(400).json({ error: 'No such order.' });
      const [[o]] = await pool.query(
        'SELECT id, (placed_at > NOW() - INTERVAL ? HOUR) AS recent FROM dinein_orders WHERE public_id = ?',
        [LINK_WINDOW_HOURS, pid]
      );
      if (!o) return res.status(404).json({ error: 'No such order.' });
      const [[had]] = await pool.query('SELECT customer_id FROM drop_customer_orders WHERE dinein_order_id = ?', [o.id]);
      if (had) {
        if (Number(had.customer_id) === Number(c.id)) return res.json({ ok: true });
        return res.status(409).json({ error: 'That order is already on another account.' });
      }
      if (!Number(o.recent)) return res.status(409).json({ error: 'Only a new order can be added to your account.' });
      await pool.execute('INSERT IGNORE INTO drop_customer_orders (customer_id, dinein_order_id) VALUES (?, ?)', [c.id, o.id]);
      const [[now]] = await pool.query('SELECT customer_id FROM drop_customer_orders WHERE dinein_order_id = ?', [o.id]);
      if (!now || Number(now.customer_id) !== Number(c.id)) return res.status(409).json({ error: 'That order is already on another account.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** The customer's orders at every restaurant, newest first. */
  router.get('/api/public/drop/orders', async (req, res, next) => {
    try {
      const c = await who(req);
      if (!c) return signIn(res);
      const [rows] = await pool.query(
        'SELECT o.public_id, o.status, o.total_minor, o.placed_at,'
          + '       v.slug AS venue_slug, COALESCE(NULLIF(TRIM(v.display_name), ""), ofc.name) AS venue_name'
          + '  FROM drop_customer_orders l'
          + '  JOIN dinein_orders o ON o.id = l.dinein_order_id'
          + '  LEFT JOIN dinein_venue v ON v.office_id = o.office_id'
          + '  LEFT JOIN offices ofc ON ofc.id = o.office_id'
          + ' WHERE l.customer_id = ?'
          + ' ORDER BY o.placed_at DESC, o.id DESC LIMIT 100',
        [c.id]
      );
      res.json({ orders: rows });
    } catch (e) {
      next(e);
    }
  });

  // Live order notifications (src/drop_push.js) come in with this router: the
  // live server.js has lines of its own and is never replaced, and it already
  // mounts this one. They are an extra, so whatever is wrong with them (a file
  // not copied yet, say), signing in goes on.
  try {
    router.use(require('./drop_push').dropPush({ pool, sweep: process.env.NODE_ENV !== 'test' }));
  } catch (e) {
    console.warn('[drop push] not started:', e.code || e.message);
  }

  return router;
}

module.exports = { dropAccountRoutes, maskEmail, LINK_WINDOW_HOURS };
