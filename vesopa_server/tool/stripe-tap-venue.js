/**
 * Tap to Pay on Vesopa's own live Stripe account for one venue, wherever it
 * is (owner, 2026-12-13: "Add proper settings to enable the tap to pay on
 * every device no matter wherever they are"; first for Jony Rony Shop).
 *
 *   node tool/stripe-tap-venue.js --office joni.dnj@onzep.uk           check, change nothing
 *   node tool/stripe-tap-venue.js --office joni.dnj@onzep.uk --apply   on
 *   node tool/stripe-tap-venue.js --office joni.dnj@onzep.uk --off     off (use_tap = 0)
 *
 * On: a live Terminal location named after the venue (Stripe wants an
 * address in the account's country: Vesopa's UK address, copied from the
 * Kitchen's live location), and the venue's epos_stripe_settings row set to
 * Vesopa's account ('platform'), live, cards and payouts active, enabled,
 * Tap to Pay on. Every device of the venue then takes Tap to Pay through
 * Stripe (tap.js tapProviderFor), unless a device was set otherwise in
 * Devices, Terminals. A venue outside the UK is charged in GBP at the day's
 * rate (stripe.js inPounds). The row before the change is printed so it can
 * be put back by hand.
 */
'use strict';

require('dotenv').config();
const mysql = require('mysql2/promise');

const arg = (n) => { const i = process.argv.indexOf(n); return i > 0 ? process.argv[i + 1] : null; };
const OFFICE = String(arg('--office') || '').trim();
const mode = process.argv.includes('--apply') ? 'apply' : process.argv.includes('--off') ? 'off' : 'check';
const KITCHEN = 'manager@vesopa.co.uk';
const liveKey = String(process.env.STRIPE_LIVE_SECRET_KEY || '').trim();

function form(obj, prefix = '', out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(obj || {})) {
    if (v === undefined || v === null) continue;
    const key = prefix ? `${prefix}[${k}]` : k;
    if (typeof v === 'object') form(v, key, out);
    else out.append(key, String(v));
  }
  return out;
}

async function stripe(method, url, body) {
  const r = await fetch(`https://api.stripe.com${url}`, {
    method,
    headers: { Authorization: `Bearer ${liveKey}`, ...(body ? { 'Content-Type': 'application/x-www-form-urlencoded' } : {}) },
    body: body ? form(body).toString() : undefined,
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`Stripe ${method} ${url.split('?')[0]}: ${(j.error && j.error.message) || r.status}`);
  return j;
}

async function locationFor(name) {
  const list = await stripe('GET', '/v1/terminal/locations?limit=100');
  const mine = (list.data || []).find((l) => (l.metadata || {}).vesopa_office === OFFICE);
  if (mine) return { id: mine.id, made: false };
  const kitchen = (list.data || []).find((l) => (l.metadata || {}).vesopa_office === KITCHEN);
  const a = (kitchen && kitchen.address) || {};
  if (!a.line1 || !a.city || !a.postal_code) throw new Error("no UK address to copy (the Kitchen's live location): nothing changed");
  const made = await stripe('POST', '/v1/terminal/locations', {
    display_name: String(name).slice(0, 100),
    address: { line1: a.line1, line2: a.line2 || undefined, city: a.city, postal_code: a.postal_code, country: a.country || 'GB' },
    metadata: { vesopa_office: OFFICE },
  });
  return { id: made.id, made: true };
}

async function main() {
  if (!OFFICE || !/@/.test(OFFICE)) throw new Error('--office <the venue\'s office email> is needed');
  const db = mysql.createPool({
    connectionLimit: 1,
    host: process.env.DB_HOST || 'localhost',
    user: process.env.DB_USER,
    password: process.env.DB_PASS || process.env.DB_PASSWORD,
    database: process.env.DB_NAME || 'vesopa_eposdb',
  });
  try {
    const [[venue]] = await db.query('SELECT name FROM offices WHERE contact_email = ? LIMIT 1', [OFFICE]);
    if (!venue) throw new Error(`no venue ${OFFICE}: nothing changed`);
    const [[row]] = await db.query('SELECT * FROM epos_stripe_settings WHERE office = ?', [OFFICE]);
    console.log(`${venue.name}: Stripe row ${row ? JSON.stringify({ account_id: row.account_id, environment: row.environment, enabled: row.enabled, use_tap: row.use_tap, location: Boolean(row.location_id), card_payments: row.card_payments, payouts: row.payouts }) : 'none'}`);
    console.log(`Live key on the server: ${/^(sk|rk)_live_/.test(liveKey) ? 'yes' : 'NO'}`);
    if (mode === 'check') return console.log('check only: run with --apply to turn Tap to Pay on, --off to turn it off');
    if (mode === 'off') {
      const [r] = await db.execute('UPDATE epos_stripe_settings SET use_tap = 0 WHERE office = ?', [OFFICE]);
      return console.log(`${venue.name}: Tap to Pay off (${r.affectedRows} row)`);
    }
    if (!/^(sk|rk)_live_/.test(liveKey)) throw new Error('STRIPE_LIVE_SECRET_KEY is not a live key here: nothing changed');
    const loc = await locationFor(venue.name);
    console.log(`Live Terminal location "${venue.name}": ${loc.made ? 'made' : 'found'}`);
    await db.execute(
      `INSERT INTO epos_stripe_settings (office, account_id, enabled, use_tap, location_id, card_payments, payouts, environment)
       VALUES (?, 'platform', 1, 1, ?, 'active', 'active', 'live')
       ON DUPLICATE KEY UPDATE account_id = 'platform', enabled = 1, use_tap = 1, location_id = VALUES(location_id),
         card_payments = 'active', payouts = 'active', environment = 'live'`,
      [OFFICE, loc.id]);
    console.log(`${venue.name}: Tap to Pay on, live, on Vesopa's account`);
  } finally {
    await db.end();
  }
}

main().catch((e) => { console.error(`! ${e.message}`); process.exit(1); });
