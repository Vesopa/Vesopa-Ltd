/**
 * Why have one venue's card payments stopped? Read only.
 *
 *     node tool/venue-card-check.js <office>
 *
 * Prints the venue's saved card settings (Dojo / Paymentsense Connect; Teya,
 * Barclaycard and Stripe only whether a row exists), asks Dojo or Connect
 * with the saved key whether it is still accepted and which card machines
 * are on the account, and summarises the venue's card log for the last 7
 * days with the newest attempts and their messages.
 *
 * Nothing is changed. The output goes to a public Actions log, so no key,
 * email address, card number or auth code is printed; ids are cut short.
 * (Nicky, Alltwen RFC, 2026-12-11: "the card integration have stopped working".)
 */
require('dotenv').config();
const mysql = require('mysql2/promise');
const { verifyDojo, verifyConnect } = require('../src/dojo_settings');
const { unseal } = require('../src/express_kiosk');

const office = String(process.argv[2] || '').trim().toLowerCase();
const short = (v) => (v ? `…${String(v).slice(-4)}` : '-');
const mask = (s) => String(s ?? '').replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/g, '<email>').replace(/\d{6,}/g, '#').slice(0, 160);
const when = (d) => (d ? new Date(d).toISOString().replace('T', ' ').slice(0, 19) + 'Z' : '-');

async function exists(pool, table) {
  try { const [[r]] = await pool.query(`SELECT COUNT(*) AS n FROM ${table} WHERE office = ?`, [office]); return r.n; }
  catch (e) { return e.code === 'ER_NO_SUCH_TABLE' ? 'no table' : e.code || e.message; }
}

async function main() {
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(office)) throw new Error('usage: node tool/venue-card-check.js <office email>');
  const pool = mysql.createPool({
    host: process.env.DB_HOST || '127.0.0.1', port: Number(process.env.DB_PORT || 3306), user: process.env.DB_USER,
    password: process.env.DB_PASSWORD, database: process.env.DB_NAME || 'vesopa_eposdb', connectionLimit: 2, charset: 'utf8mb4',
  });
  try {
    const [[venue]] = await pool.query('SELECT id, name FROM offices WHERE LOWER(contact_email) = ? LIMIT 1', [office]);
    console.log(venue ? `venue ${venue.id} ${venue.name}` : 'venue not found by that email');

    const [[s]] = await pool.query('SELECT * FROM epos_dojo_settings WHERE office = ?', [office]);
    if (!s) {
      console.log('dojo settings: none saved, so the tills are on the public Dojo SANDBOX key (no real payments)');
    } else {
      console.log(`dojo settings: platform ${s.platform || 'dojo'}, environment ${s.environment}, key ${short(s.key_hint)}, `
        + `machine ${short(s.terminal_id)}, reseller ${s.reseller_id ? 'set' : 'blank'}, result wait ${s.result_seconds}s, `
        + `address ${s.base_url ? new URL(s.base_url).host.replace(/^[^.]+/, '<account>') : '-'}`);
      console.log(`  saved ${when(s.updated_at)} by ${s.updated_by ? '<email>' : '-'}${s.created_at ? `, first ${when(s.created_at)}` : ''}`);
      const key = s.api_key_enc ? unseal(s.api_key_enc) : null;
      if (!key) console.log('  the saved key cannot be opened on this server (EXPRESS_SECRET_KEY changed?)');
      else {
        const check = s.platform === 'connect'
          ? await verifyConnect({ key, baseUrl: s.base_url, terminalId: s.terminal_id, resellerId: s.reseller_id })
          : await verifyDojo({ key, resellerId: s.reseller_id, terminalId: s.terminal_id });
        console.log(`  asked ${s.platform === 'connect' ? 'Connect' : 'Dojo'} now: ${check.ok ? 'key accepted' : 'REFUSED'}: ${mask(check.message)}`);
        for (const t of check.terminals || []) {
          console.log(`    machine ${short(t.id)} tid ${short(t.tid)} status ${t.status || '-'}${t.id === s.terminal_id ? '  <- the saved one' : ''}`);
        }
      }
    }
    for (const t of ['epos_teya_settings', 'epos_barclaycard_settings', 'epos_stripe_settings']) {
      console.log(`${t}: ${await exists(pool, t)}`);
    }

    const [days] = await pool.query(
      `SELECT DATE(at) AS d, kind, outcome, COUNT(*) AS n FROM epos_card_transactions
        WHERE office = ? AND at >= UTC_TIMESTAMP() - INTERVAL 7 DAY GROUP BY d, kind, outcome ORDER BY d, kind, outcome`, [office]);
    console.log(`\ncard log, last 7 days (${days.length ? '' : 'nothing'}):`);
    for (const r of days) console.log(`  ${String(r.d instanceof Date ? r.d.toISOString().slice(0, 10) : r.d)}  ${r.kind}  ${r.outcome}  x${r.n}`);

    // Cashback (Nicky, 2026-12-11: "check cashback as well"): the venue's
    // setting, and card payments that carried cashback, last 7 days.
    try {
      const [[t]] = await pool.query('SELECT allow_cashback FROM epos_tender_settings WHERE office = ?', [office]);
      console.log(`\ncashback key on the till: ${t ? (Number(t.allow_cashback) ? 'ON' : 'off') : 'off (no tender settings saved)'}`);
    } catch (e) { console.log(`\ncashback setting: ${e.code || e.message}`); }
    try {
      const [cb] = await pool.query(
        `SELECT o.closed_at AS at, pay.method, pay.amount_minor, pay.cashback_minor
           FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
          WHERE o.email = ? AND o.closed_at >= UTC_TIMESTAMP() - INTERVAL 7 DAY AND pay.cashback_minor > 0
          ORDER BY o.closed_at DESC LIMIT 25`, [office]);
      console.log(`card payments with cashback, last 7 days: ${cb.length}`);
      for (const r of cb) {
        console.log(`  ${when(r.at)}  ${r.method}  paid ${(Number(r.amount_minor || 0) / 100).toFixed(2)}  cashback ${(Number(r.cashback_minor) / 100).toFixed(2)}`);
      }
    } catch (e) { console.log(`cashback payments: ${e.code || e.message}`); }

    const [last] = await pool.query(
      `SELECT at, terminal, kind, outcome, amount_minor, dojo_status, message, terminal_id, receipt_lines
         FROM epos_card_transactions WHERE office = ? ORDER BY at DESC LIMIT 25`, [office]);
    console.log('\nnewest 25:');
    for (const r of last) {
      console.log(`  ${when(r.at)}  till ${mask(r.terminal)}  ${r.kind}/${r.outcome}  ${(Number(r.amount_minor || 0) / 100).toFixed(2)}`
        + `  machine ${short(r.terminal_id)}  ${r.dojo_status || ''}  ${mask(r.message)}`);
      let lines = [];
      try { lines = typeof r.receipt_lines === 'string' ? JSON.parse(r.receipt_lines) : (r.receipt_lines || []); } catch { lines = []; }
      const cash = lines.filter((l) => /cash\s*back|cashback|total/i.test(String(l)));
      if (cash.length) console.log(`      machine receipt: ${cash.map((l) => mask(String(l).trim())).join(' | ')}`);
    }
  } finally {
    await pool.end();
  }
}

main().catch((e) => { console.error(mask(e.message || e)); process.exit(1); });
