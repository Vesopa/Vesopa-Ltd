/**
 * Vesopa Go's counter pages (owner, 2026-12-25): the receipt as the back
 * office's own PDF, the cash drawer, and the venue's own screens saved from an
 * iPad.
 *
 *   GET  /api/tap/receipts/:id/pdf        the till's own receipt (receipt_pdf.js),
 *                                         so Go shows and prints the same one
 *   POST /api/tap/drawer                  what should be in the drawer today, and
 *                                         everything done with it
 *   PUT  /api/tap/screens/:id/buttons     a venue screen, for the Windows tills
 *                                         and every Go device
 *
 * All on the terminal's token, so a device only ever reaches its own venue.
 */
const express = require('express');

const { receiptPdf, loadBranding } = require('./receipt_pdf');
const { receiptUrl } = require('./public_receipt');
const receiptStatus = require('./receipt_status');
const { RECEIPT_ORDER_SELECT } = require('./till_guard');
const { resolveRange, sqlDateTime, UNKNOWN_TERMINAL } = require('./reports');
const { saveScreenButtons, buttonToJson, normaliseButton, functionKeysFor } = require('./screens');
const { saveGoLayout, FORMS } = require('./go_options');
const { goDeviceNames } = require('./go_device_names');

const RECEIPT_ID = /^[0-9a-fA-F-]{8,64}$/;
/** What the log shows. Cashback is a sale's own business and has its own figure. */
const LOGGED = new Set(['no_sale', 'paid_in', 'expense', 'refund', 'float']);
const LOG_LENGTH = 100;
/** How many products a wastage names in the log before it says how many more. */
const NAMED = 3;

const num = (v) => Number(v) || 0;
const iso = (v) => (v instanceof Date ? v : new Date(v)).toISOString();
const shortNumber = (id) => String(id || '').replace(/-/g, '').slice(0, 8).toUpperCase();
/** A server from before a table or a column: that part is left out. */
const notHere = (e) => !!e && (e.code === 'ER_NO_SUCH_TABLE' || e.code === 'ER_BAD_FIELD_ERROR');
/** Nobody can sign on without a PIN, so nobody can be them here: "null" is not one. */
const hasPin = (clerk) => clerk.pin != null && String(clerk.pin).trim() !== '';
const receiptOf = (e) => e.order_id || (receiptStatus.LEGACY_NOTE.exec(e.note || '') || [])[1] || null;
/** How Go says a refund went back, at the end of its note: "Receipt 12 (cash)". */
const goRoute = (note) => (/\((cash|toCard|machine)\)\s*$/.exec(String(note || '')) || [])[1] || null;

/**
 * How much of each refund came out of the drawer: a Map of event id -> pence.
 *
 * The event says how much went back and not how. Go writes it in the note; for
 * the Windows till it is worked out as the till's own Z does (refundCashMinor):
 * what is left after the card and gift card shares, and never more than was
 * paid in cash. A refund with no receipt is cash, as it is there.
 */
async function cashShares(pool, office, refunds) {
  const out = new Map();
  const byReceipt = new Set();
  for (const e of refunds) {
    const route = goRoute(e.note);
    const id = receiptOf(e);
    if (route) out.set(e.id, route === 'cash' ? num(e.amount_minor) : 0);
    else if (!id) out.set(e.id, num(e.amount_minor));
    else byReceipt.add(id);
  }
  if (!byReceipt.size) return out;

  const ids = [...byReceipt];
  const [orders] = await pool.query(
    'SELECT id, total_minor, closed_at FROM epos_orders WHERE email = ? AND id IN (?)', [office, ids]);
  const [paid] = await pool.query(
    `SELECT pay.order_id, COALESCE(SUM(COALESCE(pay.applied_minor, pay.amount_minor)), 0) AS cash_minor
       FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
      WHERE o.email = ? AND pay.method = 'cash' AND pay.order_id IN (?)
      GROUP BY pay.order_id`, [office, ids]);
  const cashPaid = new Map(paid.map((p) => [p.order_id, num(p.cash_minor)]));
  const status = await receiptStatus.statusFor(pool, office, orders);
  for (const o of orders) {
    const s = status.get(o.id);
    let elsewhere = s.card_refunded_minor + s.gift_card_refunded_minor;
    let cash = cashPaid.get(o.id) || 0;
    // Every refund of the receipt, oldest first: an earlier one has already
    // used up its share of the card, or of the cash.
    for (const r of s.refunds) {
      const route = goRoute(r.note);
      const back = route === 'cash' ? 0 : Math.min(r.amount_minor, route ? r.amount_minor : elsewhere);
      const drawer = route ? r.amount_minor - back : Math.min(r.amount_minor - back, cash);
      elsewhere = Math.max(elsewhere - back, 0);
      cash = Math.max(cash - drawer, 0);
      out.set(r.id, drawer);
    }
  }
  return out;
}

function tapCounterRoutes({ pool, secret, terminal, send, managerOf, reportReader, TapError, broadcast = null }) {
  const router = express.Router();

  // ---- The receipt ------------------------------------------------------------

  /**
   * One sale's receipt, drawn as the back office draws it: the venue's receipt
   * design, its refunds, and the customer's own copy as a QR. `?reprint=1`
   * marks it as a copy.
   */
  router.get('/api/tap/receipts/:id/pdf', terminal, async (req, res, next) => {
    try {
      const id = String(req.params.id);
      const missing = () => new TapError(404, 'That sale is not in the back office yet. Try again in a moment.');
      if (!RECEIPT_ID.test(id)) throw missing();
      const [[order]] = await pool.query(
        `SELECT ${RECEIPT_ORDER_SELECT} FROM epos_orders WHERE id = ? AND email = ?`, [id, req.office]);
      if (!order) throw missing();
      const [lines] = await pool.query(
        `SELECT name, quantity, unit_price_minor, tax_percentage, note, is_modifier, discount_minor, promotion_name
           FROM epos_order_lines WHERE order_id = ? ORDER BY line_no`, [order.id]);
      const [payments] = await pool.query(
        `SELECT method, amount_minor, taken_at, reference, entry_mode, gratuity_minor, cash_breakdown
           FROM epos_payments WHERE order_id = ?`, [order.id]);
      let status = null;
      try {
        status = (await receiptStatus.statusFor(pool, req.office, [order])).get(order.id);
      } catch (e) {
        if (!notHere(e)) throw e; // no refunds are kept here, so there are none to say
      }
      const [[office]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [req.office]);
      const pdf = await receiptPdf({ order, lines, payments, status }, (office && office.name) || 'Your venue', {
        branding: await loadBranding(pool, req.office),
        reprint: String(req.query.reprint || '') === '1',
        receiptUrl: receiptUrl(req, order.id, secret),
      });
      res.set({
        'Content-Type': 'application/pdf',
        'Content-Length': pdf.length,
        'Content-Disposition': `inline; filename="receipt-${shortNumber(order.id)}.pdf"`,
        'Cache-Control': 'private, no-store',
      });
      res.end(pdf);
    } catch (e) { send(res, e, next); }
  });

  // ---- The drawer -------------------------------------------------------------

  /**
   * May this member of staff see the figures? A wrong PIN is refused; somebody
   * who may not read the X report gets the drawer without them, so they count
   * it blind.
   */
  async function seesFigures(office, body) {
    const who = [Number(body.clerk_id) || 0, office];
    let clerk;
    try {
      [[clerk]] = await pool.query(
        'SELECT pin_code AS pin FROM bo_clarks WHERE id = ? AND email = ? AND COALESCE(active, 1) = 1', who);
    } catch (e) {
      if (!notHere(e)) throw e;
      [[clerk]] = await pool.query('SELECT pin_code AS pin FROM bo_clarks WHERE id = ? AND email = ?', who);
    }
    if (!clerk || !hasPin(clerk) || String(clerk.pin) !== String(body.pin || '')) {
      throw new TapError(403, 'Sign on again to see the drawer.');
    }
    try {
      await reportReader(office, body);
      return true;
    } catch (e) {
      // The PIN is right, so all it can be refused for is the permission.
      if (e instanceof TapError && e.status === 403) return false;
      throw e;
    }
  }

  /** Wastage rung on a till or a Go device today: what went, and its cost. */
  async function wastageToday(office, from, to, scope, scopeParams) {
    let rows;
    try {
      [rows] = await pool.query(
        `SELECT d.id, d.notes, d.staff_name, d.terminal, d.completed_at AS at,
                l.product_name, l.quantity, l.unit_cost_minor, l.reason
           FROM bo_stock_docs d JOIN bo_stock_doc_lines l ON l.doc_id = d.id
          WHERE d.office = ? AND d.kind = 'wastage' AND d.status = 'completed'
            AND d.terminal IS NOT NULL AND d.completed_at BETWEEN ? AND ?${scope('d')}
          ORDER BY d.completed_at DESC, d.id LIMIT 1000`, [office, from, to, ...scopeParams]);
    } catch (e) {
      if (notHere(e)) return []; // a server without stock
      throw e;
    }
    const docs = new Map();
    for (const r of rows) {
      const doc = docs.get(r.id) || {
        id: r.id, kind: 'wastage', amount_minor: 0, reason: r.notes || r.reason || null,
        staff_name: r.staff_name || null, terminal: r.terminal || null, at: r.at, items: [],
      };
      doc.amount_minor += Math.round(Math.abs(num(r.quantity)) * num(r.unit_cost_minor));
      doc.items.push(`${Math.abs(num(r.quantity))} × ${r.product_name || 'Product'}`);
      docs.set(r.id, doc);
    }
    return [...docs.values()].map(({ items, ...doc }) => ({
      ...doc,
      what: items.slice(0, NAMED).join(', ') + (items.length > NAMED ? ` +${items.length - NAMED}` : ''),
    }));
  }

  /**
   * The drawer today: the float, what cash has come in and gone out, what
   * should be in it now, and every movement, newest first. One device's with
   * `terminal`, the whole venue's without. Counted as the Windows till's Z
   * counts it, over the same day as Reports.
   */
  router.post('/api/tap/drawer', terminal, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const office = req.office;
      const figures = await seesFigures(office, b);
      const range = resolveRange('today');
      const from = sqlDateTime(range.from);
      const to = sqlDateTime(range.to);
      const till = String(b.terminal || '').trim().slice(0, 128);
      const scope = (a) => (!till ? '' : till === UNKNOWN_TERMINAL
        ? ` AND (${a}.terminal IS NULL OR ${a}.terminal = '')` : ` AND ${a}.terminal = ?`);
      const scopeParams = till && till !== UNKNOWN_TERMINAL ? [till] : [];

      const [events] = await pool.query(
        `SELECT e.id, e.kind, e.amount_minor, e.note, e.reason, e.staff_name, e.terminal, e.order_id, e.at
           FROM epos_till_events e
          WHERE e.office = ? AND e.at BETWEEN ? AND ?${scope('e')}
          ORDER BY e.at DESC, e.created_at DESC`, [office, from, to, ...scopeParams])
        .catch((e) => { if (notHere(e)) return [[]]; throw e; });
      const wasted = await wastageToday(office, from, to, scope, scopeParams);
      const shares = figures ? await cashShares(pool, office, events.filter((e) => e.kind === 'refund')) : new Map();
      const names = await goDeviceNames(pool, office);

      const log = [
        ...events.filter((e) => LOGGED.has(e.kind)).map((e) => {
          const receipt = e.kind === 'refund' ? receiptOf(e) : null;
          // Who it was paid to or came from, or the receipt it was off.
          const what = e.kind === 'refund' ? (receipt && `Receipt ${shortNumber(receipt)}`) : e.note;
          return {
            id: e.id,
            kind: e.kind,
            amount_minor: Math.abs(num(e.amount_minor)),
            reason: e.reason || null,
            staff_name: e.staff_name || null,
            terminal: e.terminal || null,
            at: e.at,
            ...(what ? { what } : {}),
            ...(receipt ? { order_id: receipt } : {}),
            // A card refund is in the log but never left the drawer.
            ...(shares.has(e.id) ? { cash_minor: shares.get(e.id) } : {}),
          };
        }),
        ...wasted,
      ].sort((x, y) => new Date(y.at) - new Date(x.at)).slice(0, LOG_LENGTH)
        .map((e) => ({ ...e, ...(names.of(e.terminal) !== e.terminal ? { terminal_label: names.of(e.terminal) } : {}), at: iso(e.at) }));

      const out = { since: range.from.toISOString(), figures, events: log, can_float: true };
      res.set('Cache-Control', 'no-store');
      if (!figures) return res.json(out);

      const total = (kind) => events.filter((e) => e.kind === kind).reduce((t, e) => t + Math.abs(num(e.amount_minor)), 0);
      // The newest float of each till is its float: counted again, it replaces.
      const floats = new Map();
      for (const e of events) {
        const at = e.terminal || '';
        if (e.kind === 'float' && !floats.has(at)) floats.set(at, Math.abs(num(e.amount_minor)));
      }
      const float = floats.size ? [...floats.values()].reduce((t, v) => t + v, 0) : null;
      const [[sold]] = await pool.query(
        `SELECT COALESCE(SUM(CASE WHEN pay.method = 'cash' THEN COALESCE(pay.applied_minor, pay.amount_minor) ELSE 0 END), 0) AS cash_minor,
                COALESCE(SUM(pay.cashback_minor), 0) AS cashback_minor
           FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
          WHERE o.email = ? AND o.closed_at BETWEEN ? AND ?${scope('o')}`, [office, from, to, ...scopeParams]);
      const cashSales = num(sold && sold.cash_minor);
      const paidIn = total('paid_in');
      const paidOut = total('expense');
      const cashRefunds = events.filter((e) => e.kind === 'refund').reduce((t, e) => t + (shares.get(e.id) || 0), 0);
      const cashback = num(sold && sold.cashback_minor) + total('cashback');
      res.json({
        ...out,
        float_minor: float,
        cash_sales_minor: cashSales,
        paid_in_minor: paidIn,
        paid_out_minor: paidOut,
        cash_refunds_minor: cashRefunds,
        // Handed to a customer with a card payment. Nought at most venues.
        cashback_minor: cashback,
        expected_minor: (float || 0) + cashSales + paidIn - paidOut - cashRefunds - cashback,
      });
    } catch (e) { send(res, e, next); }
  });

  // ---- The venue's own screens --------------------------------------------------

  /**
   * A screen saved for the whole venue: written as the back office's editor
   * writes it, and the tills told the same way. This kind of device then drops
   * its own layout of that screen, or it would go on showing the old keys.
   */
  router.put('/api/tap/screens/:id/buttons', terminal, express.json({ limit: '512kb' }), async (req, res, next) => {
    try {
      const b = req.body || {};
      const screenId = Number(req.params.id);
      const form = String(b.form || '');
      if (!FORMS.includes(form) || !Number.isInteger(screenId) || screenId < 1) {
        throw new TapError(400, 'Which screen, for which kind of device?');
      }
      // Saving replaces every key, so a request without any must not empty it.
      if (!Array.isArray(b.buttons)) throw new TapError(400, 'There are no keys to save.');
      const clerk = await managerOf(req.office, b);
      if (!clerk || !hasPin(clerk)) throw new TapError(403, 'Only a manager can change the screens.');
      const [[screen]] = await pool.query('SELECT * FROM epos_screens WHERE id = ? AND office = ?', [screenId, req.office]);
      if (!screen) throw new TapError(404, 'No such screen at this venue.');
      const grid = { rows: screen.grid_rows, cols: screen.grid_cols, surface: screen.surface };
      if (b.buttons.length && !b.buttons.some((k) => normaliseButton(k, grid))) {
        throw new TapError(400, 'There are no keys to save.');
      }
      // The till takes some functions on its bars only (screens.js), and one
      // sent for a page is stored with nothing to do: a dead key on every till.
      // Said instead, before anything is written.
      const dead = [...new Set(b.buttons
        .filter((k) => k && k.kind === 'function' && k.functionKey && !functionKeysFor(screen.surface).includes(k.functionKey))
        .map((k) => String(k.label || '').trim().slice(0, 40) || String(k.functionKey).slice(0, 40).replace(/_/g, ' ')))].slice(0, 6);
      if (dead.length) {
        throw new TapError(400, `The tills cannot use these on a page: ${dead.join(', ')}. Take them off, then save again.`);
      }
      const saved = await saveScreenButtons(pool, req.office, screen, b.buttons);
      try {
        await saveGoLayout(pool, req.office, form, screen.id, null, clerk.name);
      } finally {
        // Last, so a device that reads its screens again finds the layout gone.
        if (broadcast) broadcast({ type: 'screens', office: req.office }, { office: req.office });
      }
      res.json({ ok: true, buttons: saved.map(buttonToJson) });
    } catch (e) { send(res, e, next); }
  });

  return router;
}

module.exports = { tapCounterRoutes };
