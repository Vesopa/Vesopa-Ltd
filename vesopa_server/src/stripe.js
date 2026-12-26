/**
 * Stripe for a venue, beside Dojo and Teya (2026-11-04): "We have dojo and
 * Teya, now add Stripe as well. Do not remove any others."
 *
 *   * Off for every venue until a manager turns it on: no row, nothing changes.
 *   * Each venue is its own connected account (v2, Express dashboard, Vesopa
 *     sets pricing, Stripe holds losses; connect-recommend-plan.md) and every
 *     payment is a direct charge on it.
 *   * Stripe is chosen per way of paying -- Tap to Pay, online (QR, menus,
 *     tickets), memberships -- so a venue can keep Dojo or Teya for the rest.
 *   * Nothing takes a Stripe payment until the venue's card payments and
 *     payouts are active.
 *
 * The tills and Go never hold a Stripe key: they ask this server for a
 * Terminal connection token and for the venue's payments.
 */
'use strict';

const express = require('express');

const stripe = require('./stripe_client');
const { goOptionsFor } = require('./go_options');
const { requireAuth, requireTerminal } = require('./auth');
const { attachAccess, requirePermission } = require('./permissions');
const { cardAsks, TOO_LATE } = require('./card_asks');

const USES = ['tap', 'online', 'memberships'];

function stripeRoutes({ pool, broadcast = () => {}, secret, client = stripe, capCheck = null, onEvent = null }) {
  // Helpers a stand-in client (tests) leaves out come from the real one.
  client = { ...stripe, ...client };
  const asks = cardAsks(pool);
  const router = express.Router();
  const auth = requireAuth(secret);
  const attach = attachAccess({ pool });
  const guard = (key) => [auth, attach, requirePermission(key)];

  let ready = null;
  function ensure() {
    ready ||= pool.query(`CREATE TABLE IF NOT EXISTS epos_stripe_settings (
        office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
        account_id VARCHAR(64) NULL,
        enabled TINYINT(1) NOT NULL DEFAULT 0,
        use_tap TINYINT(1) NOT NULL DEFAULT 0,
        use_online TINYINT(1) NOT NULL DEFAULT 0,
        use_memberships TINYINT(1) NOT NULL DEFAULT 0,
        location_id VARCHAR(64) NULL,
        card_payments VARCHAR(24) NULL,
        payouts VARCHAR(24) NULL,
        requirements_due INT NOT NULL DEFAULT 0,
        environment VARCHAR(12) NULL,
        updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`).catch((e) => { ready = null; throw e; });
    return ready;
  }

  async function tenantEmail(req) {
    if (req.user.officeId) {
      const [[office]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (office) return office.contact_email;
    }
    return req.user.email;
  }

  async function settingsFor(office) {
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_stripe_settings WHERE office = ?', [office]);
    return row || null;
  }

  async function save(office, fields) {
    await ensure();
    const cols = Object.keys(fields);
    await pool.execute(
      `INSERT INTO epos_stripe_settings (office, ${cols.join(', ')}) VALUES (?, ${cols.map(() => '?').join(', ')})
       ON DUPLICATE KEY UPDATE ${cols.map((c) => `${c} = VALUES(${c})`).join(', ')}`,
      [office, ...cols.map((c) => fields[c])]);
  }

  /** What the back office and the tills are told: never a key. */
  function view(row) {
    const r = row || {};
    const live = r.card_payments === 'active' && r.payouts === 'active';
    const on = client.configuredFor(r.environment);
    return {
      configured: on,
      environment: on ? client.environmentOf(r.environment) : null,
      publishable_key: on ? client.publishableFor(r.environment) : null,
      // Vesopa Software Ltd's own account takes this venue's payments.
      platform: r.account_id === client.PLATFORM,
      google_pay_environment: process.env.GOOGLE_PAY_ENV === 'PRODUCTION' ? 'PRODUCTION' : 'TEST',
      google_pay_merchant_id: process.env.GOOGLE_PAY_MERCHANT_ID || null,
      enabled: Boolean(Number(r.enabled)),
      account: r.account_id || null,
      ready: live,
      card_payments: r.card_payments || null,
      payouts: r.payouts || null,
      requirements_due: Number(r.requirements_due) || 0,
      uses: Object.fromEntries(USES.map((u) => [u, Boolean(Number(r[`use_${u}`]))])),
      location: r.location_id || null,
    };
  }

  /** Re-read the venue's capabilities from Stripe and keep them. */
  async function refresh(office, row) {
    if (!row || !row.account_id) return row;
    const s = row.account_id === client.PLATFORM
      ? await client.platformReadiness(client.optsFor(row))
      : client.readiness(await client.retrieveAccount(row.account_id, client.optsFor(row)));
    const fields = { card_payments: s.card_payments, payouts: s.payouts, requirements_due: s.requirements_due };
    await save(office, fields);
    return { ...row, ...fields };
  }

  const fail = (res, e, next) => (e instanceof stripe.StripeError
    ? res.status(e.status >= 500 ? 502 : e.status).json({ error: e.message, code: e.code })
    : next(e));

  /**
   * Whether Stripe answered and said no, so nothing of it can happen later.
   * Two of its refusals are not that: the same payment is still being made,
   * and a reader that may have heard it and did not say.
   */
  const NOT_SURE = new Set(['idempotency_key_in_use', 'terminal_reader_timeout']);
  const saidNo = (e) => e instanceof stripe.StripeError && e.status >= 400 && e.status < 500 && !NOT_SURE.has(e.code);

  /**
   * Run [start] for the id the device gave this payment (none from an older
   * Go: started as it always was). One already started is answered, never
   * started twice; one the device was told never arrived is refused.
   */
  async function onceFor(req, res, start) {
    const id = String((req.body && req.body.id) || '');
    if (!asks.valid(id)) return start('');
    const done = await asks.begin(req.office, id);
    if (!done) return res.status(503).json({ error: 'That payment is still being started.' });
    try {
      if (asks.isClosed(req.office, id)) return res.status(409).json({ error: TOO_LATE, started: false });
      const had = await asks.find(req.office, id);
      // Google Pay asked again is Stripe's to answer: one token, one charge.
      if (had && had.reader) {
        return had.refused ? res.status(409).json({ error: TOO_LATE, started: false }) : res.json({ id: had.payment_id, reader: had.reader });
      }
      return await start(id);
    } finally { done(); }
  }

  // ---- Back office ------------------------------------------------------------

  router.get('/stripe-settings', guard('commerce.tender'), async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      let row = await settingsFor(office);
      if (req.query.refresh && row && row.account_id) row = await refresh(office, row).catch(() => row);
      res.json(view(row));
    } catch (e) { fail(res, e, next); }
  });

  /** On or off, and which ways of paying use Stripe. Dojo and Teya are untouched. */
  router.put('/stripe-settings', guard('commerce.edit'), async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const b = req.body || {};
      const fields = {};
      if ('enabled' in b) fields.enabled = b.enabled ? 1 : 0;
      for (const u of USES) if (b.uses && u in b.uses) fields[`use_${u}`] = b.uses[u] ? 1 : 0;
      if (!Object.keys(fields).length) return res.status(400).json({ error: 'Nothing to change.' });
      await save(office, fields);
      broadcast({ type: 'till-settings' }, { office });
      res.json(view(await settingsFor(office)));
    } catch (e) { fail(res, e, next); }
  });

  /** The venue's connected account, made once. */
  router.post('/stripe/account', guard('commerce.edit'), async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const had = await settingsFor(office);
      if (had && had.account_id) return res.json(view(had));
      const [[venue]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [office]);
      const acct = await client.createAccount({ email: office, name: venue && venue.name });
      const s = client.readiness(acct);
      await save(office, {
        account_id: acct.id, environment: client.environment(),
        card_payments: s.card_payments, payouts: s.payouts, requirements_due: s.requirements_due,
      });
      res.status(201).json(view(await settingsFor(office)));
    } catch (e) { fail(res, e, next); }
  });

  /** A client secret for the embedded components on the Payments page. */
  router.post('/stripe/account-session', guard('commerce.edit'), async (req, res, next) => {
    try {
      const row = await settingsFor(await tenantEmail(req));
      if (!row || !row.account_id) return res.status(409).json({ error: 'Set up the venue\'s Stripe account first.' });
      if (row.account_id === client.PLATFORM) {
        return res.status(409).json({ error: 'This venue takes payments into Vesopa Software Ltd\'s own Stripe account. See them at dashboard.stripe.com.', platform: true });
      }
      const s = await client.accountSession(row.account_id, client.optsFor(row));
      res.json({ client_secret: s.client_secret, publishable_key: client.publishableFor(row.environment) });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/stripe/login-link', guard('commerce.edit'), async (req, res, next) => {
    try {
      const row = await settingsFor(await tenantEmail(req));
      if (!row || !row.account_id) return res.status(409).json({ error: 'Set up the venue\'s Stripe account first.' });
      if (row.account_id === client.PLATFORM) return res.json({ url: 'https://dashboard.stripe.com/' });
      const l = await client.loginLink(row.account_id, client.optsFor(row));
      res.json({ url: l.url });
    } catch (e) { fail(res, e, next); }
  });

  /** Where the venue's Tap to Pay readers are, as Stripe Terminal needs one. */
  router.post('/stripe/location', guard('commerce.edit'), async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const row = await settingsFor(office);
      if (!row || !row.account_id) return res.status(409).json({ error: 'Set up the venue\'s Stripe account first.' });
      const b = req.body || {};
      if (!b.line1 || !b.city || !b.postcode) return res.status(400).json({ error: 'The venue\'s address, town and postcode are needed.' });
      const [[venue]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [office]);
      const loc = await client.createLocation(row.account_id, { name: b.name || (venue && venue.name) || 'Venue', line1: b.line1, city: b.city, postcode: b.postcode }, client.optsFor(row));
      await save(office, { location_id: loc.id });
      res.json(view(await settingsFor(office)));
    } catch (e) { fail(res, e, next); }
  });

  // ---- Tills and Vesopa Go ------------------------------------------------------

  const terminal = requireTerminal(secret);

  /** Live only when the venue chose Stripe for Tap to Pay and Stripe says it may take cards. */
  /**
   * A venue outside the UK on Vesopa's own Stripe account (owner, 2026-12-13:
   * "make Jony Rony shop as well"): Stripe Terminal there charges in GBP only,
   * so the venue's amount (taka for Bangladesh) is turned into pence at the
   * day's rate (fx_rates.js). The venue's own amount, currency and the rate
   * ride on the payment. A UK venue is charged exactly what Go sends.
   */
  async function inPounds(office, amount) {
    let currency = 'GBP';
    try { currency = String((await require('./region').regionStore(pool).regionFor(office)).currency || 'GBP').toUpperCase(); } catch (_) { /* UK */ }
    if (currency === 'GBP') return { amount, currency, rate: 1, converted: false };
    if (currency !== 'BDT') throw Object.assign(new Error(`Tap to Pay cannot convert ${currency} yet.`), { status: 409 });
    const rates = await require('./fx_rates').bdtRates();
    if (!rates || !(rates.GBP > 0)) throw Object.assign(new Error('No exchange rate for taka just now; try again in a minute.'), { status: 503 });
    return { amount: Math.max(30, Math.round(amount * rates.GBP)), currency, rate: rates.GBP, converted: true, original: amount };
  }

  async function venueNameFor(office) {
    try {
      const [[o]] = await pool.query('SELECT name FROM offices WHERE contact_email = ? LIMIT 1', [office]);
      return (o && o.name) || office;
    } catch (_) { return office; }
  }

  /**
   * Card payments on a device (Tap to Pay, Stripe readers): owner, 2026-12-17,
   * "make Tap to Pay work with charges enabled only". Payouts may still be off:
   * the money waits in the Stripe balance until they are switched on. The
   * back office still shows both (view().ready).
   */
  const chargesReady = (v) => v.card_payments === 'active';

  async function tapReady(req, res) {
    const row = await settingsFor(req.office);
    const v = view(row);
    if (!v.configured || !v.enabled || !v.uses.tap) {
      res.status(409).json({ error: 'This venue does not take Tap to Pay through Stripe.' });
      return null;
    }
    if (!chargesReady(v)) {
      res.status(409).json({ error: 'The venue\'s Stripe account is not ready to take cards yet. Finish it in the back office (Payments).' });
      return null;
    }
    return row;
  }

  /**
   * A new Vesopa Go venue whose sign-up checks are not all done is capped
   * (go_onboarding.js): £250 a payment, £1,000 a day. True when the payment
   * may go ahead; otherwise the answer is sent.
   */
  async function withinCap(req, res, row, amount) {
    const hook = router.capCheck || capCheck;
    if (!hook) return true;
    const why = await hook(req.office, row, amount);
    if (!why) return true;
    res.status(409).json({ error: why, code: 'onboarding_limit' });
    return false;
  }

  router.get('/till/stripe/config', terminal, async (req, res, next) => {
    try {
      // Tills and Go: ready once Stripe lets the account charge cards.
      const v = view(await settingsFor(req.office));
      res.json({ ...v, ready: chargesReady(v), payouts_ready: v.ready });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/till/stripe/connection-token', terminal, async (req, res, next) => {
    try {
      const row = await tapReady(req, res);
      if (!row) return;
      const t = await client.connectionToken(row.account_id, row.location_id, client.optsFor(row));
      res.json({ secret: t.secret, location: row.location_id, account: row.account_id });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/till/stripe/payments', terminal, async (req, res, next) => {
    try {
      const row = await tapReady(req, res);
      if (!row) return;
      const asked = Math.round(Number(req.body && req.body.amount_minor));
      if (!Number.isInteger(asked) || asked < 30) return res.status(400).json({ error: 'At least 30p.' });
      let fx;
      try { fx = await inPounds(req.office, asked); } catch (e) { return res.status(e.status || 409).json({ error: e.message }); }
      const amount = fx.amount;
      if (!(await withinCap(req, res, row, amount))) return;
      const venue = fx.converted ? await venueNameFor(req.office) : null;
      const pi = await client.createTerminalPayment(row.account_id, {
        amountMinor: amount,
        reference: req.body.reference ? String(req.body.reference).slice(0, 80) : undefined,
        description: fx.converted
          ? `${venue} · ${(fx.original / 100).toFixed(2)} ${fx.currency} at ${fx.rate}`.slice(0, 200)
          : (req.body.description ? String(req.body.description).slice(0, 200) : undefined),
        attempt: req.body.attempt ? String(req.body.attempt).replace(/[^\w-]/g, '').slice(0, 40) || undefined : undefined,
        ...(fx.converted ? { metadata: { vesopa_venue: String(venue).slice(0, 200), vesopa_amount_minor: String(fx.original), vesopa_currency: fx.currency, vesopa_fx_rate: String(fx.rate) } } : {}),
      }, client.optsFor(row));
      res.status(201).json({ id: pi.id, client_secret: pi.client_secret, status: pi.status, account: row.account_id,
        charged: { amount_minor: amount, currency: 'GBP' }, ...(fx.converted ? { converted_from: { amount_minor: fx.original, currency: fx.currency, rate: fx.rate } } : {}) });
    } catch (e) { fail(res, e, next); }
  });

  /**
   * Google Pay on Go's pay page: the token Google made for this venue, charged
   * on its account. A bank's extra check cannot be shown on Go, so such a
   * payment is called off and the clerk takes it another way.
   */
  router.post('/till/stripe/google-pay', terminal, async (req, res, next) => {
    try {
      if ((await goOptionsFor(pool, req.office)).google_pay_gateway !== 'stripe') {
        return res.status(409).json({ error: 'Google Pay through Stripe is off for this venue.' });
      }
      const row = await settingsFor(req.office);
      if (!row || !row.account_id || !Number(row.enabled)) return res.status(409).json({ error: 'Connect Stripe in the back office first.' });
      const amount = Math.round(Number(req.body && req.body.amount_minor));
      const token = String((req.body && req.body.token) || '');
      if (!Number.isInteger(amount) || amount < 30) return res.status(400).json({ error: 'At least 30p.' });
      if (!/^tok_\w{4,}$/.test(token)) return res.status(400).json({ error: 'Google Pay gave no card.' });
      await onceFor(req, res, async (id) => {
        if (!(await withinCap(req, res, row, amount))) return;
        // Written down first: this one charges the card as it is made.
        if (id) await asks.save(req.office, id);
        let pi;
        try {
          pi = await client.createWalletPayment(row.account_id, {
            amountMinor: amount,
            token,
            reference: req.body.reference ? String(req.body.reference).slice(0, 80) : undefined,
            description: 'Vesopa Go, Google Pay',
          }, client.optsFor(row));
        } catch (e) {
          if (id && saidNo(e)) await asks.refuse(req.office, id);
          throw e;
        }
        if (id) await asks.save(req.office, id, { paymentId: pi.id });
        if (pi.status === 'succeeded') return res.status(201).json({ id: pi.id, status: pi.status });
        await client.cancelPayment(row.account_id, pi.id, client.optsFor(row)).catch(() => {});
        res.status(402).json({ error: 'The bank wants a check Go cannot show. Nothing was taken. Use another way to pay.' });
      });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/till/stripe/payments/:id', terminal, async (req, res, next) => {
    try {
      const row = await settingsFor(req.office);
      if (!row || !row.account_id) return res.status(404).json({ error: 'No Stripe account.' });
      const pi = await client.retrievePayment(row.account_id, req.params.id, { ...client.optsFor(row), expandCharge: true });
      // The bank's answer, so Go shows a decline even when the phone's own
      // Stripe software never reports it (2026-11-08, Kitchen iPhone 12).
      const e = pi.last_payment_error || null;
      // Why the card failed, from the charge (2026-11-09): Stripe's fraud
      // check stopping it (outcome.type 'blocked') is not the bank saying no,
      // and a card from abroad often needs its bank to allow UK payments.
      const ch = pi.latest_charge && typeof pi.latest_charge === 'object' ? pi.latest_charge : null;
      const failed = ch && ch.status === 'failed' && pi.status === 'requires_payment_method' ? ch : null;
      const o = (failed && failed.outcome) || {};
      const card = (ch && ch.payment_method_details && ch.payment_method_details.card_present) || {};
      res.json({
        id: pi.id, status: pi.status, amount_minor: pi.amount, amount_received: pi.amount_received,
        charge: ch ? ch.id : (pi.latest_charge || null),
        // For the receipt of a payment taken on another device (a Go card
        // terminal, 2026-12-15): scheme, last four and the bank's code only.
        card: ch && ch.status === 'succeeded' ? {
          brand: card.brand || null,
          last4: card.last4 || null,
          auth_code: (card.receipt && card.receipt.authorization_code) || null,
        } : null,
        error: e || failed ? {
          code: (e && e.code) || (failed && failed.failure_code) || null,
          decline_code: (e && e.decline_code) || null,
          message: (e && e.message) || (failed && failed.failure_message) || null,
          charge: (e && e.charge) || (failed && failed.id) || null,
          blocked: o.type === 'blocked',
          reason: o.reason || null,
          advice: o.advice_code || null,
          network_code: o.network_decline_code || null,
          card_country: card.country || null,
        } : null,
      });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/till/stripe/payments/:id/cancel', terminal, async (req, res, next) => {
    try {
      const row = await settingsFor(req.office);
      if (!row || !row.account_id) return res.status(404).json({ error: 'No Stripe account.' });
      const pi = await client.cancelPayment(row.account_id, req.params.id, client.optsFor(row));
      res.json({ id: pi.id, status: pi.status });
    } catch (e) { fail(res, e, next); }
  });

  // ---- Card readers (an iPad, or any device the venue sends to a reader) -------

  /**
   * The readers Stripe lets a server drive (process_payment_intent): the only
   * kind Go can send a payment to. Anything else (an M2, a phone's own Tap to
   * Pay) answers "This device type does not support the server-driven
   * integration mode" (owner, 2026-12-08), so it is marked and refused here.
   */
  const SERVER_DRIVEN = new Set(['bbpos_wisepos_e', 'stripe_s700', 'stripe_s710', 'simulated_wisepos_e', 'simulated_stripe_s700']);
  const readerView = (r) => ({
    id: r.id,
    label: r.label || r.serial_number || r.id,
    device_type: r.device_type,
    status: r.status,
    simulated: String(r.device_type || '').startsWith('simulated'),
    server_driven: SERVER_DRIVEN.has(String(r.device_type || '')),
  });

  router.get('/till/stripe/readers', terminal, async (req, res, next) => {
    try {
      const row = await tapReady(req, res);
      if (!row) return;
      const list = await client.listReaders(row.account_id, row.location_id, client.optsFor(row));
      res.json({ environment: client.environmentOf(row.environment), readers: (list.data || []).map(readerView) });
    } catch (e) { fail(res, e, next); }
  });

  /**
   * Add a reader at the venue's location: the code its screen shows, or, in a
   * sandbox only, Stripe's simulated reader. Go asks a manager first.
   */
  router.post('/till/stripe/readers', terminal, async (req, res, next) => {
    try {
      const row = await tapReady(req, res);
      if (!row) return;
      const b = req.body || {};
      const simulated = b.simulated === true;
      if (simulated && client.environmentOf(row.environment) === 'live') {
        return res.status(400).json({ error: 'A simulated card machine is for the sandbox only.' });
      }
      const code = simulated ? 'simulated-wpe' : String(b.registration_code || '').trim();
      if (!code) return res.status(400).json({ error: 'Type the code the card machine shows.' });
      const r = await client.registerReader(row.account_id, {
        code,
        label: String(b.label || (simulated ? 'Test card machine' : '')).slice(0, 60),
        location: row.location_id,
      }, client.optsFor(row));
      res.status(201).json(readerView(r));
    } catch (e) { fail(res, e, next); }
  });

  /** Rename a reader (2026-11-16): the name every device at the venue then shows. */
  router.post('/till/stripe/readers/:id/label', terminal, async (req, res, next) => {
    try {
      const row = await tapReady(req, res);
      if (!row) return;
      const label = String((req.body || {}).label || '').trim().slice(0, 60);
      if (!label) return res.status(400).json({ error: 'Type a name for the card machine.' });
      const r = await client.renameReader(row.account_id, req.params.id, label, client.optsFor(row));
      res.json(readerView(r));
    } catch (e) { fail(res, e, next); }
  });

  router.post('/till/stripe/reader-payments', terminal, async (req, res, next) => {
    try {
      const row = await tapReady(req, res);
      if (!row) return;
      const b = req.body || {};
      const reader = String(b.reader || '');
      if (!reader.startsWith('tmr_')) return res.status(400).json({ error: 'Which card machine?' });
      const amount = Math.round(Number(b.amount_minor));
      if (!Number.isInteger(amount) || amount < 30) return res.status(400).json({ error: 'At least 30p.' });
      if (!(await withinCap(req, res, row, amount))) return;
      // Before any payment exists: a reader Stripe will not let a server drive is refused in words.
      const target = await client.retrieveReader(row.account_id, reader, client.optsFor(row)).catch(() => null);
      if (target && target.device_type && !SERVER_DRIVEN.has(String(target.device_type))) {
        return res.status(409).json({
          error: "This Stripe card machine can't take a payment sent from Vesopa Go (only a WisePOS E, S700 or S710 can). Use Tap to Pay, QR Pay or cash.",
          code: 'not_server_driven',
        });
      }
      await onceFor(req, res, async (id) => {
        const pi = await client.createTerminalPayment(row.account_id, {
          amountMinor: amount,
          reference: b.reference ? String(b.reference).slice(0, 80) : undefined,
          description: b.description ? String(b.description).slice(0, 200) : 'Vesopa Go, card machine',
        }, client.optsFor(row));
        // Before the reader is told, so the device can always find it.
        if (id) await asks.save(req.office, id, { paymentId: pi.id, reader });
        try {
          await client.processOnReader(row.account_id, reader, pi.id, client.optsFor(row));
        } catch (e) {
          // No answer from Stripe: the reader may be asking for the card.
          if (!saidNo(e)) await client.cancelReaderAction(row.account_id, reader, client.optsFor(row)).catch(() => {});
          const off = await client.cancelPayment(row.account_id, pi.id, client.optsFor(row)).then(() => true, () => false);
          if (!off && !saidNo(e)) throw e;
          if (id) await asks.refuse(req.office, id);
          return res.status(saidNo(e) ? e.status : 502).json({ error: e.message, code: e.code, started: false });
        }
        res.status(201).json({ id: pi.id, reader });
      });
    } catch (e) { fail(res, e, next); }
  });

  /**
   * What became of a payment the device only has its own id for (it lost the
   * answer): Stripe's id and the reader it went to. `known: false` is final,
   * and an id with no payment is one Stripe never answered for.
   */
  router.get('/till/stripe/asked/:id', terminal, async (req, res, next) => {
    try {
      const id = String(req.params.id);
      const had = asks.valid(id) ? await asks.lookUp(req.office, id, () => asks.find(req.office, id)) : null;
      if (had === undefined) return res.status(503).json({ error: 'That payment is still being started.' });
      if (!had || had.refused) return res.status(404).json({ error: 'No such payment.', known: false });
      res.json({ id: had.payment_id || null, reader: had.reader || null });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/till/stripe/reader-payments/:id', terminal, async (req, res, next) => {
    try {
      const row = await settingsFor(req.office);
      if (!row || !row.account_id) return res.status(404).json({ error: 'No Stripe account.' });
      const pi = await client.retrievePayment(row.account_id, req.params.id, client.optsFor(row));
      const reader = req.query.reader ? await client.retrieveReader(row.account_id, String(req.query.reader), client.optsFor(row)).catch(() => null) : null;
      const on = reader && reader.action && reader.action.status === 'in_progress' && reader.action.process_payment_intent;
      // idle: the reader is no longer asking for this payment's card.
      res.json({ id: pi.id, ...client.readerState(pi, reader), idle: Boolean(reader) && !(on && on.payment_intent === pi.id) });
    } catch (e) { fail(res, e, next); }
  });

  /** Stop it on the reader, then the payment. Once the card is in, Stripe finishes it. */
  router.post('/till/stripe/reader-payments/:id/cancel', terminal, async (req, res, next) => {
    try {
      const row = await settingsFor(req.office);
      if (!row || !row.account_id) return res.status(404).json({ error: 'No Stripe account.' });
      const reader = String((req.body && req.body.reader) || '');
      if (reader) await client.cancelReaderAction(row.account_id, reader, client.optsFor(row)).catch(() => {});
      try {
        const pi = await client.cancelPayment(row.account_id, req.params.id, client.optsFor(row));
        res.json({ id: pi.id, state: pi.status === 'canceled' ? 'cancelled' : 'pending' });
      } catch (e) {
        res.json({ id: req.params.id, state: 'pending', cancel_refused: true });
      }
    } catch (e) { fail(res, e, next); }
  });

  /** Sandbox only: the simulated reader is handed Stripe's test card. */
  router.post('/till/stripe/readers/:id/present', terminal, async (req, res, next) => {
    try {
      const row = await settingsFor(req.office);
      if (!row || !row.account_id) return res.status(404).json({ error: 'No Stripe account.' });
      if (client.environmentOf(row.environment) === 'live') return res.status(400).json({ error: 'Sandbox only.' });
      const card = String((req.body && req.body.card) || 'approved');
      if (!client.TEST_CARDS[card]) return res.status(400).json({ error: 'Which test card?' });
      await client.presentTestCard(row.account_id, req.params.id, { ...client.optsFor(row), card });
      res.json({ ok: true, card });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/till/stripe/refunds', terminal, async (req, res, next) => {
    try {
      const row = await settingsFor(req.office);
      if (!row || !row.account_id) return res.status(404).json({ error: 'No Stripe account.' });
      const b = req.body || {};
      if (!b.payment_intent) return res.status(400).json({ error: 'Which payment?' });
      const r = await client.refund(row.account_id, {
        paymentIntent: String(b.payment_intent),
        amountMinor: b.amount_minor ? Math.round(Number(b.amount_minor)) : undefined,
        reference: b.reference ? String(b.reference).slice(0, 80) : undefined,
      }, client.optsFor(row));
      res.status(201).json({ id: r.id, status: r.status, amount_minor: r.amount });
    } catch (e) { fail(res, e, next); }
  });

  // ---- Webhook -------------------------------------------------------------------

  /**
   * Stripe's events, signature-checked against STRIPE_WEBHOOK_SECRET over
   * the raw body (server.js keeps req.rawBody). An account event re-reads
   * that venue's capabilities, so Stripe switches on the moment it is allowed.
   */
  router.post('/stripe/webhook', async (req, res) => {
    // The sandbox endpoint and the live one (2026-11-08) sign with their own secrets.
    const sig = req.get('Stripe-Signature');
    const ok = [process.env.STRIPE_WEBHOOK_SECRET, process.env.STRIPE_LIVE_WEBHOOK_SECRET]
      .some((sec) => sec && stripe.verifyWebhook(req.rawBody, sig, sec));
    if (!ok) return res.status(400).json({ error: 'Bad signature' });
    const event = req.body || {};
    try {
      const accountId = event.account
        || (event.related_object && event.related_object.id)
        || (event.data && event.data.object && event.data.object.object === 'account' && event.data.object.id);
      if (accountId && /account|capability|requirements/.test(String(event.type || ''))) {
        await ensure();
        const [[row]] = await pool.query('SELECT * FROM epos_stripe_settings WHERE account_id = ?', [accountId]);
        if (row) {
          await refresh(row.office, row);
          broadcast({ type: 'till-settings' }, { office: row.office });
        }
      }
      // A payment or a reader moved on (2026-11-07): told to the venue's tills
      // and Go at once, so a decline, a retry or a refund shows without waiting
      // for the next poll. The payment's own status still decides a sale.
      const what = String(event.type || '');
      // An event on Vesopa's own account (no event.account) belongs to the
      // venue that takes payments there in that mode, when there is one.
      let owner = event.account || null;
      if (!owner && /^(payment_intent\.|charge\.refunded|terminal\.reader\.action_)/.test(what)) {
        await ensure();
        const [rows] = await pool.query('SELECT office FROM epos_stripe_settings WHERE account_id = ? AND environment = ?',
          [client.PLATFORM, event.livemode ? 'live' : 'sandbox']);
        if (rows.length === 1) owner = { office: rows[0].office };
      }
      if (owner && /^(payment_intent\.|charge\.refunded|terminal\.reader\.action_)/.test(what)) {
        await ensure();
        const [[row]] = typeof owner === 'object' ? [[owner]]
          : await pool.query('SELECT office FROM epos_stripe_settings WHERE account_id = ?', [owner]);
        const obj = (event.data && event.data.object) || {};
        if (row) {
          broadcast({
            type: 'stripe-payment',
            event: what,
            id: obj.object === 'terminal.reader'
              ? (obj.action && obj.action.process_payment_intent && obj.action.process_payment_intent.payment_intent) || null
              : obj.payment_intent || obj.id || null,
            reader: obj.object === 'terminal.reader' ? obj.id : null,
            status: obj.status || null,
            message: (obj.last_payment_error && obj.last_payment_error.message)
              || (obj.action && obj.action.failure_message) || null,
          }, { office: row.office });
        }
      }
      // Vesopa Go sign-ups (go_onboarding.js): identity checks and licences.
      const hook = router.onStripeEvent || onEvent;
      if (hook) await hook(event);
    } catch (e) {
      console.error('stripe webhook', e && e.message);
    }
    res.json({ received: true });
  });

  // For go_onboarding.js, which makes a new venue's account and reads its state.
  router.settings = { settingsFor, save, refresh, view };
  return router;
}

module.exports = { stripeRoutes };
