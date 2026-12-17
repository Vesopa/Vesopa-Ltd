/**
 * Group baskets: "Shared basket by link" (Scrum V Express, owner 2026-12-13).
 *
 * A host starts a basket for a venue and shares its six-letter code. Friends
 * join with the code and a first name, and each keeps their own lines in it
 * from their own phone. The host checks out once, through the venue's
 * ordinary collection or delivery checkout, and the group becomes ONE order:
 * the tills and kitchen screens get one ticket, each line noted "For <name>".
 *
 * NO DUPLICATES, NOTHING MISSING
 *
 * Checkout is the existing order route (dinein.js collection, delivery.js
 * delivery), not a copy of it. `checkout` below runs in front of those two
 * routes: when the body names a group it claims the group with a single
 *
 *   UPDATE dinein_groups SET status = 'ordering' WHERE ... status IN ('open','locked')
 *
 * so only one request can ever hold it, swaps the body's lines for the
 * group's stored lines, and lets the real route price and write the order.
 * When the route answers 201 the group is 'ordered' with the order's id; any
 * other answer gives the claim back, so the host can fix the problem (a dish
 * sold out, the minimum not met) and try again. A process that dies mid
 * checkout leaves the group 'ordering' for good: the host is told to check
 * with the café rather than risk a second order.
 *
 * Prices are never taken from a phone: every view and the checkout price the
 * stored lines with menu_core's priceBasket, the same as a single basket.
 */
'use strict';

const crypto = require('crypto');
const express = require('express');

const core = require('./menu_core');
const { BasketError } = core;

const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const HOURS = 6;
const MAX_MEMBERS = 12;
const MAX_LINES = 30;
const CHECKOUT_PATHS = [
  '/api/public/dinein/venue/:slug/order',
  '/api/public/dinein/venue/:slug/delivery/order',
];

const text = (v, max) => String(v == null ? '' : v).trim().slice(0, max);
const hash = (key) => crypto.createHash('sha256').update(String(key)).digest('hex');
const cleanCode = (raw) => String(raw || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 6);

function newCode() {
  let out = '';
  for (let i = 0; i < 6; i++) out += ALPHABET[crypto.randomInt(ALPHABET.length)];
  return out;
}

/** What a phone may keep in the basket: the fields priceBasket reads. */
function cleanLines(raw) {
  if (!Array.isArray(raw)) return null;
  const out = [];
  for (const l of raw.slice(0, MAX_LINES)) {
    const id = Number(l && l.item_id);
    if (!Number.isInteger(id) || id <= 0) continue;
    const line = {
      item_id: id,
      qty: Math.max(1, Math.min(20, Math.trunc(Number(l.qty)) || 1)),
    };
    const note = text(l.note, 200);
    if (note) line.note = note;
    if (Array.isArray(l.add_ons)) {
      const addOns = l.add_ons
        .map((a) => Number(a && a.item_id !== undefined ? a.item_id : a))
        .filter((n) => Number.isInteger(n) && n > 0)
        .slice(0, 20);
      if (addOns.length) line.add_ons = addOns;
    }
    const meal = Number(l.meal_plu);
    if (Number.isInteger(meal) && meal > 0) line.meal_plu = meal;
    if (['remove', 'call', 'refund'].includes(l.unavailable_action)) line.unavailable_action = l.unavailable_action;
    out.push(line);
  }
  return out;
}

function linesOf(member) {
  try {
    const parsed = JSON.parse(member.lines_json || '[]');
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

/** One member's lines, each noted with whose it is, ready for priceBasket. */
function forKitchen(member) {
  return linesOf(member).map((l) => ({
    ...l,
    note: ('For ' + member.name + (l.note ? ' - ' + l.note : '')).slice(0, 300),
  }));
}

/**
 * @param {object} deps
 * @param {object} deps.pool       mysql2 pool
 * @param {Function} deps.emailOf  dinein internals: office id -> catalogue email
 * @param {Function} deps.cleanSlug dinein internals
 */
function groupRoutes({ pool, emailOf, cleanSlug }) {
  const router = express.Router();
  const json = express.json({ limit: '64kb' });

  async function venueBySlug(slug) {
    const [[venue]] = await pool.query(
      'SELECT office_id, slug, display_name, is_published, ordering_open FROM dinein_venue WHERE slug = ?',
      [cleanSlug(slug)]
    );
    return venue && venue.is_published ? venue : null;
  }

  async function groupOf(code) {
    const [[g]] = await pool.query(
      'SELECT g.*, (g.expires_at < NOW()) AS expired, v.slug, v.display_name' +
        '  FROM dinein_groups g JOIN dinein_venue v ON v.office_id = g.office_id' +
        ' WHERE g.code = ?',
      [cleanCode(code)]
    );
    return g || null;
  }

  async function memberOf(group, key) {
    if (!key) return null;
    const [[m]] = await pool.query(
      'SELECT * FROM dinein_group_members WHERE group_id = ? AND key_hash = ?',
      [group.id, hash(key)]
    );
    return m || null;
  }

  const keyOf = (req) => text(req.headers['x-group-key'] || (req.body && req.body.key), 100);

  /** The group and who is asking, or an answer already sent. */
  async function load(req, res) {
    const group = await groupOf(req.params.code);
    if (!group) {
      res.status(404).json({ error: 'No group basket has that code. Please check it.' });
      return null;
    }
    if (group.expired && !['ordered', 'ordering'].includes(group.status)) {
      res.status(410).json({ error: 'That group basket has expired. Start a new one.' });
      return null;
    }
    return group;
  }

  function why(status) {
    if (status === 'locked') return 'The host has closed this basket while they check out.';
    if (status === 'ordering') return 'The host is placing this order now.';
    if (status === 'ordered') return 'This group order has already been placed.';
    return 'This group basket has been closed.';
  }

  async function addMember(groupId, name, isHost) {
    const key = crypto.randomBytes(24).toString('base64url');
    const [r] = await pool.execute(
      'INSERT INTO dinein_group_members (group_id, key_hash, name, is_host, lines_json) VALUES (?, ?, ?, ?, ?)',
      [groupId, hash(key), name, isHost ? 1 : 0, '[]']
    );
    return { key, member_id: r.insertId };
  }

  /** Everyone's lines, priced now. A member whose lines no longer price is flagged, not dropped. */
  async function view(group, me) {
    const [members] = await pool.query(
      'SELECT * FROM dinein_group_members WHERE group_id = ? ORDER BY is_host DESC, id',
      [group.id]
    );
    const email = await emailOf(group.office_id);
    const conn = await pool.getConnection();
    try {
      let total = 0;
      const out = [];
      for (const m of members) {
        const lines = linesOf(m);
        let priced = { lines: [], subtotal: 0 };
        let problem = null;
        if (lines.length) {
          try {
            priced = await core.priceBasket(conn, { officeId: group.office_id, email, basket: lines });
          } catch (e) {
            if (!(e instanceof BasketError)) throw e;
            problem = e.message;
          }
        }
        total += priced.subtotal;
        out.push({
          id: m.id,
          name: m.name,
          host: !!m.is_host,
          you: !!me && m.id === me.id,
          problem,
          // What the phone sent, to edit from; and what the kitchen will see.
          items: m.id === (me && me.id) ? lines : undefined,
          lines: priced.lines.map((l) => ({
            item_id: l.item_id, name: l.name, qty: l.qty, unit_minor: l.unit, note: l.note,
            is_modifier: !!l.isModifier,
          })),
          subtotal_minor: priced.subtotal,
        });
      }
      return {
        code: group.code,
        status: group.status,
        venue: { slug: group.slug, name: group.display_name },
        expires_at: group.expires_at,
        order_public_id: group.order_public_id || null,
        you: me ? { id: me.id, name: me.name, host: !!me.is_host } : null,
        members: out,
        total_minor: total,
        message: group.status === 'open' ? null : why(group.status),
      };
    } finally {
      conn.release();
    }
  }

  // ---------------------------------------------------------------- start
  router.post('/api/public/dinein/venue/:slug/group', json, async (req, res, next) => {
    try {
      const venue = await venueBySlug(req.params.slug);
      if (!venue) return res.status(404).json({ error: 'No venue at that address.' });
      if (!venue.ordering_open) return res.status(403).json({ error: 'Online ordering is closed just now.' });
      const name = text(req.body && req.body.name, 40);
      if (!name) return res.status(400).json({ error: 'Please enter your first name.' });
      // Tidy: groups more than two days past their time are gone.
      await pool.query('DELETE FROM dinein_groups WHERE expires_at < (NOW() - INTERVAL 2 DAY)').catch(() => {});
      let groupId = null;
      let code = null;
      for (let tries = 0; tries < 6 && !groupId; tries++) {
        code = newCode();
        try {
          const [r] = await pool.execute(
            `INSERT INTO dinein_groups (office_id, code, expires_at) VALUES (?, ?, NOW() + INTERVAL ${HOURS} HOUR)`,
            [venue.office_id, code]
          );
          groupId = r.insertId;
        } catch (e) {
          if (e.code !== 'ER_DUP_ENTRY') throw e;
        }
      }
      if (!groupId) return res.status(503).json({ error: 'Please try again.' });
      const host = await addMember(groupId, name, true);
      res.status(201).json({ ok: true, code, key: host.key, member_id: host.member_id });
    } catch (e) {
      next(e);
    }
  });

  // ---------------------------------------------------------------- join
  router.post('/api/public/dinein/group/:code/join', json, async (req, res, next) => {
    try {
      const group = await load(req, res);
      if (!group) return;
      if (group.status !== 'open') return res.status(409).json({ error: why(group.status), status: group.status });
      const name = text(req.body && req.body.name, 40);
      if (!name) return res.status(400).json({ error: 'Please enter your first name.' });
      const [[{ n }]] = await pool.query('SELECT COUNT(*) AS n FROM dinein_group_members WHERE group_id = ?', [group.id]);
      if (Number(n) >= MAX_MEMBERS) return res.status(409).json({ error: `A group basket holds up to ${MAX_MEMBERS} people.` });
      const member = await addMember(group.id, name, false);
      res.status(201).json({ ok: true, code: group.code, venue: { slug: group.slug, name: group.display_name }, ...member });
    } catch (e) {
      next(e);
    }
  });

  // ---------------------------------------------------------------- look
  router.get('/api/public/dinein/group/:code', async (req, res, next) => {
    try {
      const group = await load(req, res);
      if (!group) return;
      const me = await memberOf(group, keyOf(req));
      if (!me) return res.status(403).json({ error: 'Join this group basket first.', join: true });
      res.json(await view(group, me));
    } catch (e) {
      next(e);
    }
  });

  // ---------------------------------------------------------------- my lines
  router.put('/api/public/dinein/group/:code/lines', json, async (req, res, next) => {
    try {
      const group = await load(req, res);
      if (!group) return;
      const me = await memberOf(group, keyOf(req));
      if (!me) return res.status(403).json({ error: 'Join this group basket first.', join: true });
      const lines = cleanLines(req.body && req.body.lines);
      if (!lines) return res.status(400).json({ error: 'Send the lines as a list.' });
      // Only while open; the row lock keeps a change from landing after the
      // host has locked or checked out.
      const [r] = await pool.execute(
        "UPDATE dinein_group_members m JOIN dinein_groups g ON g.id = m.group_id" +
          " SET m.lines_json = ? WHERE m.id = ? AND g.status = 'open'",
        [JSON.stringify(lines), me.id]
      );
      if (!r.affectedRows) {
        const fresh = await groupOf(group.code);
        return res.status(409).json({ error: why(fresh.status), status: fresh.status });
      }
      res.json(await view(await groupOf(group.code), me));
    } catch (e) {
      next(e);
    }
  });

  // ---------------------------------------------------------------- host: lock, unlock, close
  router.post(['lock', 'unlock', 'close'].map((a) => '/api/public/dinein/group/:code/' + a), json, async (req, res, next) => {
    try {
      const group = await load(req, res);
      if (!group) return;
      const me = await memberOf(group, keyOf(req));
      if (!me || !me.is_host) return res.status(403).json({ error: 'Only the person who started the basket can do that.' });
      const action = req.path.split('/').pop();
      const to = { lock: 'locked', unlock: 'open', close: 'closed' }[action];
      const from = action === 'lock' ? ['open'] : action === 'unlock' ? ['locked'] : ['open', 'locked'];
      const [r] = await pool.query(
        'UPDATE dinein_groups SET status = ? WHERE id = ? AND status IN (?)',
        [to, group.id, from]
      );
      if (!r.affectedRows && group.status !== to) {
        return res.status(409).json({ error: why(group.status), status: group.status });
      }
      res.json(await view(await groupOf(group.code), me));
    } catch (e) {
      next(e);
    }
  });

  // ---------------------------------------------------------------- leave
  router.post('/api/public/dinein/group/:code/leave', json, async (req, res, next) => {
    try {
      const group = await load(req, res);
      if (!group) return;
      const me = await memberOf(group, keyOf(req));
      if (!me) return res.json({ ok: true });
      if (me.is_host) return res.status(409).json({ error: 'You started this basket. Close it instead.' });
      // A group that is over (cancelled by the host, or ordered) has nothing to
      // leave: the phone may forget it.
      if (group.status === 'closed' || group.status === 'ordered' || group.expired) return res.json({ ok: true });
      if (group.status !== 'open') return res.status(409).json({ error: why(group.status), status: group.status });
      await pool.execute('DELETE FROM dinein_group_members WHERE id = ?', [me.id]);
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---------------------------------------------------------------- checkout
  //
  // In front of the venue's real checkout routes. A body with no group_code
  // passes straight through, untouched.
  router.post(CHECKOUT_PATHS, json, async (req, res, next) => {
    const body = req.body || {};
    if (!body.group_code) return next();
    try {
      const group = await groupOf(body.group_code);
      const venue = await venueBySlug(req.params.slug);
      if (!group || !venue || group.office_id !== venue.office_id) {
        return res.status(404).json({ error: 'No group basket has that code for this venue.' });
      }
      const me = await memberOf(group, text(body.group_key, 100));
      if (!me || !me.is_host) return res.status(403).json({ error: 'Only the person who started the basket can place the order.' });
      if (group.status === 'ordered') {
        return res.status(409).json({ error: why('ordered'), status: 'ordered', public_id: group.order_public_id });
      }
      if (group.status === 'ordering') {
        const stale = Date.now() - new Date(group.updated_at).getTime() > 2 * 60 * 1000;
        return res.status(409).json({
          error: stale
            ? 'This order may already have gone through. Please check with the café before ordering again.'
            : why('ordering'),
          status: 'ordering',
        });
      }
      if (group.expired) return res.status(410).json({ error: 'That group basket has expired. Start a new one.' });

      // The claim: one request, ever. Made BEFORE the lines are read, so a
      // member who saves a change now is refused (the group is no longer open)
      // rather than accepted and then left out of the order.
      const [claim] = await pool.query(
        "UPDATE dinein_groups SET status = 'ordering' WHERE id = ? AND status IN ('open', 'locked')",
        [group.id]
      );
      if (!claim.affectedRows) {
        const fresh = await groupOf(group.code);
        return res.status(409).json({ error: why(fresh.status), status: fresh.status, public_id: fresh.order_public_id || undefined });
      }
      const before = group.status;

      const [members] = await pool.query(
        'SELECT * FROM dinein_group_members WHERE group_id = ? ORDER BY is_host DESC, id',
        [group.id]
      );
      const lines = members.flatMap(forKitchen);
      if (!lines.length) {
        await pool.query("UPDATE dinein_groups SET status = ? WHERE id = ? AND status = 'ordering'", [before, group.id]);
        return res.status(400).json({ error: 'There is nothing in the group basket yet.' });
      }

      // The group's state is settled BEFORE the answer leaves, so the host's
      // phone never sees 'ordering' after being told the order is in.
      let settled = false;
      const settle = (answer) => {
        if (settled) return Promise.resolve();
        settled = true;
        const placed = res.statusCode === 201 && answer && answer.public_id;
        return pool.query(
          placed
            ? "UPDATE dinein_groups SET status = 'ordered', order_public_id = ? WHERE id = ? AND status = 'ordering'"
            : "UPDATE dinein_groups SET status = ? WHERE id = ? AND status = 'ordering'",
          placed ? [answer.public_id, group.id] : [before, group.id]
        ).catch((e) => console.error('[groups] settle failed for group', group.id, e.message));
      };
      const send = res.json.bind(res);
      res.json = (payload) => {
        settle(payload).then(() => send(payload));
        return res;
      };
      // An answer that was not JSON (a redirect, say) gives the claim back once
      // it has been sent. NOT on 'close': a phone that drops off mid-checkout
      // closes the connection while the order is still being written, and
      // giving the claim back then let a retry place the order twice. A route
      // that dies without answering leaves the group 'ordering', and the host
      // is told after two minutes to check with the café.
      res.on('finish', () => settle(null));

      req.body = { ...body, lines };
      delete req.body.group_key;
      next();
    } catch (e) {
      next(e);
    }
  });

  return router;
}

module.exports = { groupRoutes, cleanLines, cleanCode, CHECKOUT_PATHS };
