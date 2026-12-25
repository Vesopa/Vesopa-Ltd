/**
 * Xero for a venue (owner, 2026-12-15): each trading day's takings go to the
 * venue's Xero organisation as one sales invoice with a payment per tender
 * (src/xero_summary.js builds it), automatically every night, with Send now
 * and Resend in the back office and on the till.
 *
 *   * Off for every venue until an admin connects Xero: no row, nothing sent.
 *   * Connecting is Xero's own sign-in (PKCE, src/xero_client.js). Tokens are
 *     sealed at rest (express_kiosk seal(), as Dojo and Teya keys); the
 *     browser and the tills never see one.
 *   * A venue with sites can send one invoice per site.
 *   * A resend replaces the same invoice (its payments are removed first), so
 *     a day is never in Xero twice.
 *   * The nightly job sends yesterday after 05:00 UK and catches up to seven
 *     days back. A day whose sales and payments differ by more than a few
 *     pence, or with anything unmapped, is held for a person to look at.
 *
 * Routes, all under /api (back office) unless marked:
 *   GET    /xero/status                 connection, mapping state, last days
 *   POST   /xero/connect                -> { url } of Xero's sign-in
 *   GET    /xero/oauth/callback         (root) Xero returns here
 *   POST   /xero/tenant                 choose the organisation
 *   POST   /xero/disconnect
 *   GET    /xero/accounts               the organisation's accounts and tax rates
 *   GET    /xero/mapping  PUT /xero/mapping
 *   GET    /xero/days                   history
 *   GET    /xero/days/:day/preview      what would be sent (no send)
 *   POST   /xero/days/:day/send         send or resend
 *   GET    /till/xero/status            (root, till token)
 *   POST   /till/xero/send              (root, till token) { day }
 */
'use strict';

const crypto = require('crypto');
const express = require('express');

const xero = require('./xero_client');
const summary = require('./xero_summary');
const { seal, unseal } = require('./express_kiosk');
const { requireAuth, requireTerminal } = require('./auth');
const { attachAccess, requirePermission } = require('./permissions');
const { authConnections } = require('./auth_connections');

const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const SEND_AFTER = 5 * 60; // minutes after UK midnight
const CATCH_UP = 7;

function ukNow(at = new Date()) {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false,
  }).formatToParts(at).map((x) => [x.type, x.value]));
  return { day: `${p.year}-${p.month}-${p.day}`, minutes: (Number(p.hour) % 24) * 60 + Number(p.minute) };
}

function createXero({ pool, client = xero, fetchImpl = fetch, authFetch = fetch, now = () => new Date(), log = console }) {
  let ready = null;
  function ensure() {
    const t = (sql) => pool.query(sql);
    ready ||= Promise.all([
      t(`CREATE TABLE IF NOT EXISTS epos_xero_connections (
          office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
          tenant_id VARCHAR(64) NULL,
          tenant_name VARCHAR(255) NULL,
          tenants TEXT NULL,
          access_enc TEXT NULL,
          refresh_enc TEXT NULL,
          access_until DATETIME NULL,
          connected_by VARCHAR(255) NULL,
          status VARCHAR(16) NOT NULL DEFAULT 'connected',
          last_error VARCHAR(500) NULL,
          contact_id VARCHAR(64) NULL,
          base_currency VARCHAR(3) NULL,
          auto_send TINYINT(1) NOT NULL DEFAULT 1,
          by_site TINYINT(1) NOT NULL DEFAULT 0,
          day_start_hour TINYINT NOT NULL DEFAULT 4,
          start_day DATE NULL,
          updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`),
      t(`CREATE TABLE IF NOT EXISTS epos_xero_pending (
          state_hash CHAR(64) NOT NULL PRIMARY KEY,
          office VARCHAR(190) NOT NULL,
          user_email VARCHAR(255) NULL,
          verifier_enc TEXT NOT NULL,
          return_to VARCHAR(255) NULL,
          created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`),
      t(`CREATE TABLE IF NOT EXISTS epos_xero_mappings (
          office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
          mapping TEXT NOT NULL,
          updated_by VARCHAR(255) NULL,
          updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`),
      t(`CREATE TABLE IF NOT EXISTS epos_xero_days (
          office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
          site_id INT NOT NULL DEFAULT 0,
          day DATE NOT NULL,
          status VARCHAR(16) NOT NULL,
          doc_type VARCHAR(16) NULL,
          doc_id VARCHAR(64) NULL,
          payment_ids TEXT NULL,
          payload_hash CHAR(64) NULL,
          gross_minor INT NULL,
          paid_minor INT NULL,
          difference_minor INT NULL,
          message VARCHAR(500) NULL,
          tries INT NOT NULL DEFAULT 0,
          sent_by VARCHAR(255) NULL,
          sent_at DATETIME NULL,
          updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
          PRIMARY KEY (office, site_id, day)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`),
    ]).then(() => pool.query('ALTER TABLE epos_xero_connections ADD COLUMN base_currency VARCHAR(3) NULL').catch(() => {}))
      .catch((e) => { ready = null; throw e; });
    return ready;
  }

  async function connection(office) {
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_xero_connections WHERE office = ?', [office]);
    return row || null;
  }

  async function mappingFor(office) {
    await ensure();
    const [[row]] = await pool.query('SELECT mapping FROM epos_xero_mappings WHERE office = ?', [office]);
    try { return row ? JSON.parse(row.mapping) : {}; } catch { return {}; }
  }

  // ---- "Connected apps" on auth.vesopa.com (src/auth_connections.js) ---------
  const onAuth = authConnections({
    pool, log, service: 'xero', permission: 'accounting.xero.connect', page: () => backOfficeUrl('/accounting'), fetchImpl: authFetch,
    offices: async () => {
      await ensure();
      return (await pool.query('SELECT office FROM epos_xero_connections'))[0].map((r) => r.office);
    },
    read: async (office) => {
      const c = await connection(office);
      if (!c || !c.tenant_id || c.status === 'disconnected') return null;
      return { state: c.status === 'connected' && c.refresh_enc ? 'connected' : 'reconnect', account: c.tenant_name, by: c.connected_by };
    },
  });

  // ---- tokens ---------------------------------------------------------------
  const locks = new Map();
  /** A live access token for the venue, refreshed (once at a time) when it is near its end. */
  async function accessFor(office) {
    const prior = locks.get(office) || Promise.resolve();
    let release;
    const mine = new Promise((r) => { release = r; });
    const chain = prior.then(() => mine);
    locks.set(office, chain);
    await prior;
    try {
      const c = await connection(office);
      if (!c || c.status === 'disconnected' || !c.refresh_enc) throw Object.assign(new Error('Xero is not connected.'), { status: 409 });
      const until = c.access_until ? new Date(c.access_until).getTime() : 0;
      const access = unseal(c.access_enc);
      if (access && until - now().getTime() > 120000) return { token: access, tenantId: c.tenant_id, conn: c };
      const refreshToken = unseal(c.refresh_enc);
      if (!refreshToken) throw Object.assign(new Error('The Xero connection cannot be read: connect Xero again.'), { status: 409 });
      let t;
      try {
        t = await client.refresh(refreshToken, fetchImpl);
      } catch (e) {
        if (e.status === 400) {
          await pool.query("UPDATE epos_xero_connections SET status = 'expired', last_error = ? WHERE office = ?",
            ['Xero asked for the venue to sign in again (connection expired or removed in Xero).', office]);
          onAuth.tell(office);
        }
        throw e;
      }
      // Xero rotates the refresh token on every use: store the new one first.
      await pool.query(
        "UPDATE epos_xero_connections SET access_enc = ?, refresh_enc = ?, access_until = ?, status = 'connected', last_error = NULL WHERE office = ?",
        [seal(t.access_token), seal(t.refresh_token || refreshToken), new Date(now().getTime() + (Number(t.expires_in) || 1800) * 1000), office]);
      if (c.status !== 'connected') onAuth.tell(office);
      return { token: t.access_token, tenantId: c.tenant_id, conn: c };
    } finally {
      release();
      if (locks.get(office) === chain) locks.delete(office);
    }
  }

  /**
   * One API call for the venue. A 401 or 403 means the venue (or someone in
   * Xero, under Settings > Connected apps) disconnected this app, or the
   * organisation was taken away: the connection is marked and the page asks
   * them to connect again (certification checkpoint 1).
   */
  const call = async (office, opts) => {
    const { token, tenantId, conn } = await accessFor(office);
    try {
      return await client.api({ accessToken: token, tenantId, fetchImpl, ...opts });
    } catch (e) {
      if (e.status === 401 || e.status === 403) {
        const org = conn && conn.tenant_name ? conn.tenant_name : 'the organisation';
        // Said the same way on the page, the day and the till.
        e.message = `Xero says Vesopa is no longer connected to ${org} (it may have been disconnected in Xero). Connect to Xero again.`;
        await pool.query("UPDATE epos_xero_connections SET status = 'expired', last_error = ? WHERE office = ?", [e.message, office]).catch(() => {});
        onAuth.tell(office);
      }
      throw e;
    }
  };

  // ---- sites ----------------------------------------------------------------
  async function unitsFor(office, conn) {
    if (!conn || !conn.by_site) return [{ id: 0, name: null, scope: null }];
    const [sites] = await pool.query('SELECT id, name FROM bo_till_sites WHERE office = ? ORDER BY sort, name', [office]).catch(() => [[]]);
    if (!sites.length) return [{ id: 0, name: null, scope: null }];
    const inSite = (alias, id) => ` AND ${alias}terminal IN (SELECT terminal FROM bo_till_names WHERE office = ? AND site_id = ?)`;
    const units = sites.map((s) => ({
      id: Number(s.id), name: s.name,
      scope: { sql: inSite('o.', s.id), eventSql: inSite('e.', s.id), params: [office, Number(s.id)] },
    }));
    const none = ` AND (%Aterminal IS NULL OR %Aterminal NOT IN (SELECT terminal FROM bo_till_names WHERE office = ? AND site_id IS NOT NULL))`;
    units.push({ id: -1, name: 'Not in a site', scope: { sql: none.replace(/%A/g, 'o.'), eventSql: none.replace(/%A/g, 'e.'), params: [office] } });
    return units;
  }

  const referenceFor = (day, unit) => `VESOPA-${unit.id > 0 ? `S${unit.id}-` : unit.id < 0 ? 'NOSITE-' : ''}${day}`;

  async function build(office, day, unit, conn) {
    const data = await summary.loadDay({ pool, office, day, startHour: conn ? Number(conn.day_start_hour) || 4 : 4, scope: unit.scope });
    return summary.buildDay(data, await mappingFor(office));
  }

  async function dayRow(office, siteId, day) {
    const [[row]] = await pool.query('SELECT * FROM epos_xero_days WHERE office = ? AND site_id = ? AND day = ?', [office, siteId, day]);
    return row || null;
  }

  async function mark(office, siteId, day, fields) {
    const cols = Object.keys(fields);
    await pool.query(
      `INSERT INTO epos_xero_days (office, site_id, day, ${cols.join(', ')}) VALUES (?, ?, ?, ${cols.map(() => '?').join(', ')})
       ON DUPLICATE KEY UPDATE ${cols.map((c) => `${c} = VALUES(${c})`).join(', ')}`,
      [office, siteId, day, ...cols.map((c) => fields[c])]);
  }

  /**
   * The "Vesopa EPOS Sales" customer the days are invoiced to. Never an
   * archived contact (checkpoint 6): one archived in Xero since is made
   * active again, as the venue's own name for its takings.
   */
  async function contactFor(office, conn) {
    const name = 'Vesopa EPOS Sales';
    let found;
    if (conn.contact_id) {
      found = await call(office, { path: `/api.xro/2.0/Contacts/${conn.contact_id}` }).catch((e) => { if (e.status === 404) return null; throw e; });
    }
    if (!found || !(found.Contacts || []).length) {
      const where = encodeURIComponent(`Name=="${name}"`);
      found = await call(office, { path: `/api.xro/2.0/Contacts?where=${where}&includeArchived=true` });
    }
    const contact = (found.Contacts || [])[0];
    let id = contact && contact.ContactID;
    if (contact && contact.ContactStatus === 'ARCHIVED') {
      await call(office, { method: 'POST', path: `/api.xro/2.0/Contacts/${id}`, body: { Contacts: [{ ContactID: id, ContactStatus: 'ACTIVE' }] } });
    }
    if (!id) {
      const made = await call(office, { method: 'PUT', path: '/api.xro/2.0/Contacts', body: { Contacts: [{ Name: name }] } });
      id = made.Contacts && made.Contacts[0] && made.Contacts[0].ContactID;
    }
    if (id && id !== conn.contact_id) await pool.query('UPDATE epos_xero_connections SET contact_id = ? WHERE office = ?', [id, office]);
    return id;
  }

  /**
   * Send (or resend) one day for one unit. `force` sends a held day (a
   * person looked at it). Returns the day's row.
   */
  async function sendDay(office, day, unit, { force = false, by = 'nightly' } = {}) {
    const conn = await connection(office);
    if (!conn || conn.status === 'disconnected') throw Object.assign(new Error('Xero is not connected.'), { status: 409 });
    if (!conn.tenant_id) throw Object.assign(new Error('Choose the Xero organisation first.'), { status: 409 });
    const built = await build(office, day, unit, conn);
    const prev = await dayRow(office, unit.id, day);
    const totals = { gross_minor: built.totals.gross_minor, paid_minor: built.totals.paid_minor, difference_minor: built.totals.difference_minor };

    if (built.empty) {
      await mark(office, unit.id, day, { status: 'empty', message: 'No sales', ...totals });
      return dayRow(office, unit.id, day);
    }
    const blocking = built.problems.filter((p) => /^No /.test(p));
    if (blocking.length || (built.held && !force)) {
      await mark(office, unit.id, day, { status: 'held', message: built.problems.join(' ').slice(0, 500), ...totals });
      return dayRow(office, unit.id, day);
    }

    const tries = (prev ? Number(prev.tries) || 0 : 0) + 1;
    // A voided or deleted invoice keeps its number in Xero: a new one for the
    // same day gets a suffix rather than a clashing number.
    const fresh = prev && (prev.status === 'removed' || (prev.doc_type && prev.doc_type !== built.type));
    const reference = referenceFor(day, unit) + (fresh ? `-${tries}` : '');
    const hash = crypto.createHash('sha256').update(JSON.stringify({ l: built.lines, p: built.payments, t: built.type })).digest('hex');
    if (prev && prev.status === 'sent' && prev.payload_hash === hash) return prev; // nothing changed

    try {
      const contactId = await contactFor(office, conn);
      // A resend: take the old payments off, so the document can be changed.
      if (prev && prev.payment_ids) {
        for (const id of JSON.parse(prev.payment_ids || '[]')) {
          await call(office, { method: 'POST', path: `/api.xro/2.0/Payments/${id}`, body: { Status: 'DELETED' } })
            .catch((e) => { if (e.status !== 404) throw e; });
        }
      }
      let docId = prev && prev.doc_type === built.type ? prev.doc_id : null;
      if (prev && prev.doc_id && prev.doc_type && prev.doc_type !== built.type) {
        // The day turned from sale to credit (or back): void the old document.
        const kind = prev.doc_type === 'ACCREC' ? 'Invoices' : 'CreditNotes';
        await call(office, { method: 'POST', path: `/api.xro/2.0/${kind}/${prev.doc_id}`, body: { Status: 'VOIDED' } }).catch(() => {});
      }
      const doc = summary.xeroDocument(built, { day, reference, contactId, invoiceId: docId, currency: await venueCurrency(office), url: backOfficeUrl('/accounting') });
      const isInvoice = built.type === 'ACCREC';
      const path = isInvoice ? '/api.xro/2.0/Invoices' : '/api.xro/2.0/CreditNotes';
      // Per attempt: Xero replays a cached answer for a key it has seen, which
      // would skip re-creating payments removed on an earlier resend.
      const key = `${office}|${unit.id}|${day}|${hash}|${tries}`;
      const res = await call(office, {
        method: docId ? 'POST' : 'PUT', path,
        body: isInvoice ? { Invoices: [doc] } : { CreditNotes: [doc] },
        idempotencyKey: crypto.createHash('sha256').update(key).digest('hex').slice(0, 64),
      });
      const saved = (isInvoice ? res.Invoices : res.CreditNotes || [])[0] || {};
      docId = saved.InvoiceID || saved.CreditNoteID || docId;
      const paymentIds = [];
      for (const p of built.payments) {
        const body = {
          Payments: [{
            ...(isInvoice ? { Invoice: { InvoiceID: docId } } : { CreditNote: { CreditNoteID: docId } }),
            Account: { Code: p.account },
            Date: day,
            Amount: Math.abs(p.amount),
            Reference: `${reference} ${p.method}`,
          }],
        };
        const r = await call(office, { method: 'PUT', path: '/api.xro/2.0/Payments', body,
          idempotencyKey: crypto.createHash('sha256').update(`${key}|${p.method}`).digest('hex').slice(0, 64) });
        const pid = r.Payments && r.Payments[0] && r.Payments[0].PaymentID;
        if (pid) paymentIds.push(pid);
      }
      await mark(office, unit.id, day, {
        status: 'sent', doc_type: built.type, doc_id: docId, payment_ids: JSON.stringify(paymentIds), payload_hash: hash,
        message: built.problems.join(' ').slice(0, 500) || null, ...totals,
        tries, sent_by: by, sent_at: now(),
      });
    } catch (e) {
      await mark(office, unit.id, day, {
        status: 'failed', message: String(e.message || e).slice(0, 500), ...totals,
        tries,
      });
      await pool.query('UPDATE epos_xero_connections SET last_error = ? WHERE office = ?', [String(e.message || e).slice(0, 500), office]).catch(() => {});
    }
    return dayRow(office, unit.id, day);
  }

  /** The venue's own currency (GBP for a UK venue): what its till took. */
  async function venueCurrency(office) {
    try { return String((await require('./region').regionStore(pool).regionFor(office)).currency || 'GBP').toUpperCase(); }
    catch { return 'GBP'; }
  }

  /** The organisation's base currency, read once at connecting (checkpoint 6). */
  async function readOrganisation(office) {
    try {
      const r = await call(office, { path: '/api.xro/2.0/Organisation' });
      const org = (r.Organisations || [])[0] || {};
      await pool.query('UPDATE epos_xero_connections SET base_currency = ?, tenant_name = COALESCE(?, tenant_name) WHERE office = ?',
        [org.BaseCurrency || null, org.Name || null, office]);
    } catch (e) {
      log.warn('[xero] organisation:', e.message);
    }
  }

  /**
   * Use one organisation; take this app off the others the person allowed
   * in the same sign-in, so nothing is reached that is not used (checkpoint 1).
   */
  async function chooseTenant(office, tenantId) {
    const c = await connection(office);
    let tenants = [];
    try { tenants = JSON.parse((c && c.tenants) || '[]'); } catch { tenants = []; }
    const t = tenants.find((x) => x.tenantId === tenantId);
    if (!t) throw Object.assign(new Error('Not one of the organisations Xero allowed.'), { status: 400 });
    await pool.query('UPDATE epos_xero_connections SET tenant_id = ?, tenant_name = ?, contact_id = NULL WHERE office = ?', [t.tenantId, t.tenantName, office]);
    for (const other of tenants.filter((x) => x.tenantId !== tenantId && x.connectionId)) {
      await call(office, { method: 'DELETE', path: `/connections/${other.connectionId}` }).catch((e) => log.warn('[xero] drop unused organisation:', e.message));
    }
    await pool.query('UPDATE epos_xero_connections SET tenants = ? WHERE office = ?', [JSON.stringify([t]), office]);
    await readOrganisation(office);
    onAuth.tell(office);
  }

  async function sendAll(office, day, opts) {
    const conn = await connection(office);
    const out = [];
    for (const unit of await unitsFor(office, conn)) {
      const row = await sendDay(office, day, unit, opts);
      out.push({ site_id: unit.id, site: unit.name, ...view(row) });
    }
    return out;
  }

  const view = (r) => r && ({
    day: r.day instanceof Date ? ymd(r.day) : String(r.day).slice(0, 10), site_id: Number(r.site_id), status: r.status, type: r.doc_type,
    doc_id: r.doc_id, gross_minor: r.gross_minor, paid_minor: r.paid_minor, difference_minor: r.difference_minor,
    message: r.message, sent_by: r.sent_by, sent_at: r.sent_at, tries: r.tries,
  });
  const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

  /** What the back office and the till are shown: never a token. */
  async function status(office) {
    const c = await connection(office);
    const m = await mappingFor(office);
    const [days] = await pool.query('SELECT * FROM epos_xero_days WHERE office = ? ORDER BY day DESC, site_id LIMIT 30', [office]);
    let tenants = [];
    try { tenants = c && c.tenants ? JSON.parse(c.tenants) : []; } catch { tenants = []; }
    return {
      configured: client.configured(),
      connected: Boolean(c && c.status === 'connected' && c.refresh_enc),
      status: c ? c.status : 'none',
      organisation: c ? c.tenant_name : null,
      tenant_id: c ? c.tenant_id : null,
      tenants: tenants.map((t) => ({ id: t.tenantId, name: t.tenantName })),
      last_error: c ? c.last_error : null,
      auto_send: c ? Boolean(c.auto_send) : true,
      by_site: c ? Boolean(c.by_site) : false,
      day_start_hour: c ? Number(c.day_start_hour) : 4,
      start_day: c && c.start_day ? (c.start_day instanceof Date ? ymd(c.start_day) : String(c.start_day).slice(0, 10)) : null,
      mapped: Boolean(m.sales_default && m.no_vat_tax && m.tender && Object.keys(m.tender).length),
      base_currency: c ? c.base_currency || null : null,
      venue_currency: await venueCurrency(office),
      days: days.map(view),
    };
  }

  // ---- the nightly job ------------------------------------------------------
  let running = false;
  async function tick() {
    if (running) return;
    const uk = ukNow(now());
    if (uk.minutes < SEND_AFTER) return;
    running = true;
    try {
      await ensure();
      const [conns] = await pool.query("SELECT * FROM epos_xero_connections WHERE status = 'connected' AND auto_send = 1 AND tenant_id IS NOT NULL");
      for (const c of conns) {
        const m = await mappingFor(c.office);
        if (!m.sales_default || !m.no_vat_tax || !m.tender) continue;
        for (let back = CATCH_UP; back >= 1; back--) {
          const day = summary.dayBefore(uk.day, back);
          const start = c.start_day ? (c.start_day instanceof Date ? ymd(c.start_day) : String(c.start_day).slice(0, 10)) : null;
          if (start && day < start) continue;
          for (const unit of await unitsFor(c.office, c)) {
            const row = await dayRow(c.office, unit.id, day);
            // Sent, empty or held days wait for a person; failed days retry up to 5 times.
            if (row && (row.status !== 'failed' || Number(row.tries) >= 5)) continue;
            try { await sendDay(c.office, day, unit, { by: 'nightly' }); }
            catch (e) { log.warn(`[xero] ${c.office} ${day}: ${e.message}`); }
          }
        }
      }
    } catch (e) {
      log.warn('[xero] nightly:', e.message);
    } finally {
      running = false;
    }
  }

  function start() {
    const timer = setInterval(() => { tick().catch(() => {}); }, 5 * 60 * 1000);
    if (timer.unref) timer.unref();
    setTimeout(() => tick().catch(() => {}), 30000).unref?.();
    onAuth.start();
    return timer;
  }

  // ---- connecting -----------------------------------------------------------
  async function beginConnect(office, userEmail, returnTo) {
    if (!client.configured()) throw Object.assign(new Error('Xero is not set up on this server (XERO_CLIENT_ID).'), { status: 503 });
    await ensure();
    const state = crypto.randomBytes(24).toString('hex');
    const { verifier, challenge } = client.pkce();
    await pool.query('DELETE FROM epos_xero_pending WHERE created_at < NOW() - INTERVAL 1 HOUR');
    await pool.query('INSERT INTO epos_xero_pending (state_hash, office, user_email, verifier_enc, return_to) VALUES (?, ?, ?, ?, ?)',
      [crypto.createHash('sha256').update(state).digest('hex'), office, userEmail || null, seal(verifier) || verifier, safeReturn(returnTo)]);
    return client.authorizeUrl({ state, challenge });
  }

  async function finishConnect(state, code) {
    await ensure();
    const hash = crypto.createHash('sha256').update(String(state || '')).digest('hex');
    const [[p]] = await pool.query('SELECT * FROM epos_xero_pending WHERE state_hash = ? AND created_at > NOW() - INTERVAL 30 MINUTE', [hash]);
    if (!p) throw Object.assign(new Error('This Xero sign-in has expired. Start again from the back office.'), { status: 400 });
    await pool.query('DELETE FROM epos_xero_pending WHERE state_hash = ?', [hash]);
    const verifier = unseal(p.verifier_enc) || p.verifier_enc;
    const t = await client.exchangeCode(code, verifier, fetchImpl);
    const conns = await client.api({ accessToken: t.access_token, path: '/connections', fetchImpl });
    const tenants = (Array.isArray(conns) ? conns : []).filter((x) => x.tenantType === 'ORGANISATION' || !x.tenantType);
    const one = tenants.length === 1 ? tenants[0] : null;
    const prev = await connection(p.office);
    const keep = prev && tenants.find((x) => x.tenantId === prev.tenant_id);
    const chosen = one || keep || null;
    await pool.query(
      `INSERT INTO epos_xero_connections (office, tenant_id, tenant_name, tenants, access_enc, refresh_enc, access_until, connected_by, status, last_error)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'connected', NULL)
       ON DUPLICATE KEY UPDATE tenant_id = VALUES(tenant_id), tenant_name = VALUES(tenant_name), tenants = VALUES(tenants),
         access_enc = VALUES(access_enc), refresh_enc = VALUES(refresh_enc), access_until = VALUES(access_until),
         connected_by = VALUES(connected_by), status = 'connected', last_error = NULL,
         contact_id = IF(VALUES(tenant_id) <=> tenant_id, contact_id, NULL)`,
      [p.office, chosen ? chosen.tenantId : null, chosen ? chosen.tenantName : null,
        JSON.stringify(tenants.map((x) => ({ tenantId: x.tenantId, tenantName: x.tenantName, connectionId: x.id }))),
        seal(t.access_token), seal(t.refresh_token), new Date(now().getTime() + (Number(t.expires_in) || 1800) * 1000), p.user_email]);
    if (chosen) await readOrganisation(p.office);
    onAuth.tell(p.office);
    return { office: p.office, returnTo: p.return_to || '/accounting', choose: !chosen };
  }

  async function disconnect(office) {
    const c = await connection(office);
    if (!c) return;
    try {
      let tenants = [];
      try { tenants = JSON.parse(c.tenants || '[]'); } catch { tenants = []; }
      const mine = tenants.find((x) => x.tenantId === c.tenant_id);
      if (mine && mine.connectionId) await call(office, { method: 'DELETE', path: `/connections/${mine.connectionId}` });
    } catch (e) {
      log.warn('[xero] disconnect at Xero:', e.message);
    }
    await pool.query("UPDATE epos_xero_connections SET status = 'disconnected', access_enc = NULL, refresh_enc = NULL, access_until = NULL WHERE office = ?", [office]);
    onAuth.tell(office);
  }

  /**
   * Xero's webhook events (verified by the route). Our own sends raise
   * events too, so only a document of ours that is now voided or deleted in
   * Xero changes anything: its day is marked 'removed', and Resend makes a
   * new one.
   */
  async function handleWebhook(events) {
    await ensure();
    for (const ev of events || []) {
      if (!['INVOICE', 'CREDITNOTE'].includes(ev.eventCategory) || ev.eventType !== 'UPDATE' || !ev.resourceId) continue;
      const [rows] = await pool.query(
        `SELECT d.* FROM epos_xero_days d JOIN epos_xero_connections c ON c.office = d.office
          WHERE d.doc_id = ? AND c.tenant_id = ? AND d.status = 'sent'`, [String(ev.resourceId), String(ev.tenantId || '')]);
      for (const row of rows) {
        try {
          const kind = row.doc_type === 'ACCRECCREDIT' ? 'CreditNotes' : 'Invoices';
          const r = await call(row.office, { path: `/api.xro/2.0/${kind}/${row.doc_id}` });
          const doc = ((r.Invoices || r.CreditNotes) || [])[0] || {};
          if (['VOIDED', 'DELETED'].includes(doc.Status)) {
            await mark(row.office, Number(row.site_id), row.day instanceof Date ? ymd(row.day) : String(row.day).slice(0, 10), {
              status: 'removed', doc_id: null, payment_ids: null, payload_hash: null,
              message: `${doc.Status === 'VOIDED' ? 'Voided' : 'Deleted'} in Xero. Resend to put it back.`,
            });
          }
        } catch (e) {
          log.warn('[xero] webhook:', e.message);
        }
      }
    }
  }

  return { ensure, connection, mappingFor, accessFor, call, unitsFor, build, sendDay, sendAll, status, tick, start, beginConnect, finishConnect, disconnect, referenceFor, handleWebhook, chooseTenant, onAuth };
}

/** A page of the back office, for the invoice's "Go to Vesopa EPOS" link. */
function backOfficeUrl(p) {
  const base = String(process.env.BACKOFFICE_URL || 'https://backoffice.vesopaepos.com').replace(/\/+$/, '');
  return /^https:\/\//.test(base) ? `${base}${p}` : null;
}

/** Only a path on this site: never an open redirect. */
function safeReturn(v) {
  const s = String(v || '');
  return /^\/(?!\/)[A-Za-z0-9/_\-?=&#.]{0,200}$/.test(s) ? s : '/accounting';
}

/** Mapping as typed in the back office, cleaned. Account codes are Xero's codes (up to 10 characters). */
function cleanMapping(body) {
  const code = (v) => { const s = String(v || '').trim(); return /^[A-Za-z0-9.\-_ ]{1,10}$/.test(s) ? s : null; };
  const tax = (v) => { const s = String(v || '').trim(); return /^[A-Z0-9_]{1,40}$/.test(s) ? s : null; };
  const out = {};
  for (const k of ['sales_default', 'service', 'gratuity', 'voucher', 'points', 'deposit', 'rounding', 'refunds']) {
    const c = code(body[k]);
    if (c) out[k] = c;
  }
  out.tender = {};
  for (const [k, v] of Object.entries(body.tender || {})) {
    const key = summary.methodKey(k);
    const c = code(v);
    if (c) out.tender[key] = c;
  }
  out.tax = {};
  for (const [k, v] of Object.entries(body.tax || {})) {
    const t = tax(v);
    if (t && /^\d+(\.\d+)?$/.test(String(k))) out.tax[summary.rateKey(k)] = t;
  }
  const nv = tax(body.no_vat_tax);
  if (nv) out.no_vat_tax = nv;
  return out;
}

function xeroRoutes({ pool, secret, service = null }) {
  const svc = service || createXero({ pool });
  const router = express.Router();
  const auth = requireAuth(secret);
  const attach = attachAccess({ pool });
  const guard = (key) => [auth, attach, requirePermission(key)];
  const VIEW = 'accounting.xero';
  const ADMIN = 'accounting.xero.connect';

  async function office(req) {
    if (req.user.officeId) {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (o) return o.contact_email;
    }
    return req.user.email;
  }
  const fail = (res, e, next) => (e && e.status && e.status < 500
    ? res.status(e.status).json({ error: e.message })
    : (e && e.name === 'XeroError') ? res.status(502).json({ error: `Xero: ${e.message}` }) : next(e));

  router.get('/xero/status', guard(VIEW), async (req, res, next) => {
    try { res.json(await svc.status(await office(req))); } catch (e) { fail(res, e, next); }
  });

  router.post('/xero/connect', guard(ADMIN), async (req, res, next) => {
    try { res.json({ url: await svc.beginConnect(await office(req), req.user.email, req.body && req.body.return_to) }); }
    catch (e) { fail(res, e, next); }
  });

  router.post('/xero/tenant', guard(ADMIN), async (req, res, next) => {
    try {
      const o = await office(req);
      await svc.chooseTenant(o, String((req.body && req.body.tenant_id) || ''));
      res.json(await svc.status(o));
    } catch (e) { fail(res, e, next); }
  });

  router.post('/xero/disconnect', guard(ADMIN), async (req, res, next) => {
    try { const o = await office(req); await svc.disconnect(o); res.json(await svc.status(o)); } catch (e) { fail(res, e, next); }
  });

  router.put('/xero/settings', guard(ADMIN), async (req, res, next) => {
    try {
      const o = await office(req);
      const b = req.body || {};
      const hour = Math.max(0, Math.min(8, Number(b.day_start_hour ?? 4) || 0));
      const start = /^\d{4}-\d{2}-\d{2}$/.test(String(b.start_day || '')) ? b.start_day : null;
      await pool.query('UPDATE epos_xero_connections SET auto_send = ?, by_site = ?, day_start_hour = ?, start_day = ? WHERE office = ?',
        [b.auto_send === false ? 0 : 1, b.by_site ? 1 : 0, hour, start, o]);
      res.json(await svc.status(o));
    } catch (e) { fail(res, e, next); }
  });

  router.get('/xero/accounts', guard(VIEW), async (req, res, next) => {
    try {
      const o = await office(req);
      const [acc, tax] = await Promise.all([
        svc.call(o, { path: '/api.xro/2.0/Accounts' }),
        svc.call(o, { path: '/api.xro/2.0/TaxRates' }),
      ]);
      res.json({
        // ACTIVE only, and never Xero's system accounts (receivables, VAT,
        // rounding, retained earnings...): certification checkpoint 6.
        accounts: (acc.Accounts || []).filter((a) => a.Status === 'ACTIVE' && a.Code && !a.SystemAccount).map((a) => ({
          code: a.Code, name: a.Name, type: a.Type, class: a.Class,
          payments: a.Type === 'BANK' || Boolean(a.EnablePaymentsToAccount),
        })),
        tax_rates: (tax.TaxRates || []).filter((t) => t.Status === 'ACTIVE' && t.CanApplyToRevenue !== false).map((t) => ({
          type: t.TaxType, name: t.Name, rate: Number(t.EffectiveRate ?? t.DisplayTaxRate ?? 0),
        })),
      });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/xero/mapping', guard(VIEW), async (req, res, next) => {
    try {
      const o = await office(req);
      // What needs a mapping: the tenders and VAT rates this venue really uses.
      const [methods] = await pool.query(
        `SELECT DISTINCT LOWER(pay.method) AS method FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
          WHERE o.email = ? AND o.closed_at > NOW() - INTERVAL 120 DAY`, [o]).catch(() => [[]]);
      const [rates] = await pool.query(
        `SELECT DISTINCT l.tax_percentage AS rate FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
          WHERE o.email = ? AND o.closed_at > NOW() - INTERVAL 120 DAY`, [o]).catch(() => [[]]);
      const tenders = [...new Set(['cash', 'card', ...methods.map((r) => summary.methodKey(r.method))])];
      const vat = [...new Set(['20', '5', '0', ...rates.map((r) => summary.rateKey(r.rate))])];
      res.json({ mapping: await svc.mappingFor(o), tenders, vat_rates: vat });
    } catch (e) { fail(res, e, next); }
  });

  router.put('/xero/mapping', guard(ADMIN), async (req, res, next) => {
    try {
      const o = await office(req);
      await svc.ensure();
      const m = cleanMapping(req.body || {});
      await pool.query(
        `INSERT INTO epos_xero_mappings (office, mapping, updated_by) VALUES (?, ?, ?)
         ON DUPLICATE KEY UPDATE mapping = VALUES(mapping), updated_by = VALUES(updated_by)`,
        [o, JSON.stringify(m), req.user.email || null]);
      res.json({ mapping: m });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/xero/days', guard(VIEW), async (req, res, next) => {
    try { res.json((await svc.status(await office(req))).days); } catch (e) { fail(res, e, next); }
  });

  router.get('/xero/days/:day/preview', guard(VIEW), async (req, res, next) => {
    try {
      if (!DAY_RE.test(req.params.day)) return res.status(400).json({ error: 'A day is YYYY-MM-DD.' });
      const o = await office(req);
      const conn = await svc.connection(o);
      const out = [];
      for (const unit of await svc.unitsFor(o, conn)) {
        const b = await svc.build(o, req.params.day, unit, conn);
        out.push({ site_id: unit.id, site: unit.name, reference: svc.referenceFor(req.params.day, unit), ...b });
      }
      res.json({ day: req.params.day, units: out });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/xero/days/:day/send', guard(VIEW), async (req, res, next) => {
    try {
      if (!DAY_RE.test(req.params.day)) return res.status(400).json({ error: 'A day is YYYY-MM-DD.' });
      const uk = ukNow();
      if (req.params.day >= uk.day) return res.status(400).json({ error: 'Only a day that has ended can be sent.' });
      const o = await office(req);
      res.json({ results: await svc.sendAll(o, req.params.day, { force: Boolean(req.body && req.body.force), by: req.user.email || 'back office' }) });
    } catch (e) { fail(res, e, next); }
  });

  return { router, service: svc };
}

/** Root routes: Xero's return and the till's two calls. */
function xeroPublicRoutes({ svc, secret }) {
  const router = express.Router();
  const terminal = requireTerminal(secret);
  const page = (title, text, href) => `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title}</title><body style="font-family:system-ui;background:#F2EFE6;color:#0B0E0A;display:grid;place-items:center;min-height:90vh">
<div style="max-width:420px;text-align:center"><h2>${title}</h2><p>${text}</p>${href ? `<p><a href="${href}" style="color:#5E7A0E">Back to the back office</a></p><script>(function(){var ok=${JSON.stringify(!/xero=(cancelled|failed)/.test(href))};try{if(window.opener&&window.opener.location.origin===location.origin){window.opener.postMessage({type:'vesopa:xero',ok:ok},location.origin);setTimeout(function(){window.close();},600);return;}}catch(e){}setTimeout(function(){location.replace(${JSON.stringify(href)});},1200);})()</script>` : ''}</div>`;
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

  router.get('/xero/oauth/callback', async (req, res) => {
    if (req.query.error) {
      return res.status(400).send(page('Xero was not connected', esc(req.query.error_description || req.query.error), '/accounting?xero=cancelled'));
    }
    try {
      const r = await svc.finishConnect(req.query.state, String(req.query.code || ''));
      const sep = r.returnTo.includes('?') ? '&' : '?';
      res.send(page('Xero connected', r.choose ? 'Choose which organisation to send the takings to.' : 'Taking you back…',
        `${r.returnTo}${sep}xero=${r.choose ? 'choose' : 'connected'}`));
    } catch (e) {
      res.status(400).send(page('Xero was not connected', esc(e.message), '/accounting?xero=failed'));
    }
  });

  // Xero's webhooks (XERO_WEBHOOK_KEY): x-xero-signature is the HMAC-SHA256
  // of the raw body. A wrong signature is 401 and a right one 200 with no
  // body, at once, as Xero's "Intent to receive" check requires; the events
  // are handled after the answer.
  router.post('/webhooks/xero', (req, res) => {
    const key = process.env.XERO_WEBHOOK_KEY || '';
    const raw = req.rawBody || Buffer.from(JSON.stringify(req.body || {}));
    const given = Buffer.from(String(req.headers['x-xero-signature'] || ''));
    const want = Buffer.from(key ? crypto.createHmac('sha256', key).update(raw).digest('base64') : '');
    if (!key || given.length !== want.length || !crypto.timingSafeEqual(given, want)) return res.status(401).end();
    res.status(200).end();
    const events = (req.body && req.body.events) || [];
    if (events.length) svc.handleWebhook(events).catch((e) => console.warn('[xero] webhook:', e.message));
  });

  router.get('/till/xero/status', terminal, async (req, res, next) => {
    try {
      const s = await svc.status(req.office);
      res.json({ connected: s.connected, organisation: s.organisation, status: s.status, last_error: s.last_error, mapped: s.mapped, days: s.days.slice(0, 7) });
    } catch (e) { next(e); }
  });

  router.post('/till/xero/send', terminal, async (req, res, next) => {
    try {
      const uk = ukNow();
      const day = DAY_RE.test(String((req.body && req.body.day) || '')) ? req.body.day : require('./xero_summary').dayBefore(uk.day);
      if (day >= uk.day) return res.status(400).json({ error: 'Only a day that has ended can be sent.' });
      const by = `till ${(req.terminal && (req.terminal.name || req.terminal.terminal)) || ''}`.trim();
      res.json({ day, results: await svc.sendAll(req.office, day, { force: Boolean(req.body && req.body.force), by }) });
    } catch (e) {
      if (e && e.status && e.status < 500) return res.status(e.status).json({ error: e.message });
      next(e);
    }
  });

  return router;
}

module.exports = { createXero, xeroRoutes, xeroPublicRoutes, cleanMapping, safeReturn, ukNow };
