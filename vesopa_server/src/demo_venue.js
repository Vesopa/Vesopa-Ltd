/**
 * Demo venues: a practice copy of a venue, which is itself a venue.
 *
 * WHY THIS IS SMALL
 *
 * Every back-office route, every till call, every kitchen ticket and every
 * kiosk order already finds its venue the same way -- an office key that every
 * table is scoped by. So a practice venue needs no filtering, no `demo` column
 * on sales, and no second database: it is a tenant, and tenants already cannot
 * see one another. Nothing downstream has to learn that demo venues exist,
 * which is exactly why a trainee cannot reach live data -- there is no code
 * path that would let them, not a check that might be forgotten.
 *
 * WHAT THIS REPLACES
 *
 * Until now a training sale was answered 200 and written NOWHERE (training.js).
 * A trainee could practise, but nobody could ever look at what they had done,
 * and it was EPOS-only -- the kiosk, the menu and the back office knew nothing
 * about training at all. Now practice is real work in a practice venue: its own
 * X and Z, its own reports, its own kitchen screen. The live venue's figures
 * cannot contain any of it because it belongs to a different tenant.
 *
 * The old discard stays in place. A till too old to know about demo venues
 * still sends training sales to the live office, and training.js still throws
 * them away. The twin is where practice is meant to go; the discard is the
 * backstop for a till that never learnt about it.
 *
 * HOW A TILL GETS INTO ONE
 *
 * Not by a header on each request, which would be one forgotten check away
 * from a practice sale in the real ledger. A training account signs on, the
 * till asks for a demo terminal token (`POST /till/demo/token`), and that token
 * *carries the practice venue's office key*. From then on every existing route
 * serves the practice venue without knowing it has done anything unusual, and
 * the token is incapable of naming the live one.
 */
const crypto = require('crypto');

const express = require('express');

const { requireAuth, requireTerminal, issueTerminalToken } = require('./auth');

/** A new value for a column that is unique across every venue, not within one. */
const fresh = (n) => () => crypto.randomBytes(n).toString('hex');

/** A demo office's address can never receive mail: .invalid cannot resolve (RFC 2606). */
const DEMO_EMAIL_DOMAIN = 'vesopa.invalid';

/**
 * The venue's SETUP: what a practice copy needs in order to be worth
 * practising on, in the order it has to be inserted.
 *
 * `links` name the columns that point at another table's auto-increment id.
 * Those cannot simply be copied -- the clone's rows get new ids -- so each is
 * rewritten through the map built as the parent table is copied. Tables absent
 * from a given database are skipped, not fatal: this list spans releases.
 *
 * `fresh` names the columns that are unique across EVERY venue rather than
 * within one, and so have to be generated instead of copied. There are only
 * four, and they were found by asking the database for its unique keys rather
 * than by reading the schema files, because the one that mattered most was not
 * where anybody would have looked: `dinein_venue.slug` is the venue's public
 * menu address, and a practice venue carrying a copy of it would be a second
 * venue claiming a real one's URL.
 */
const SETUP = [
  { table: 'bo_product_departments' },
  { table: 'bo_product_groups' },
  { table: 'bo_print_categories' },
  { table: 'bo_tax_rates' },
  // Products name their department and group by NAME, not by id, so only the
  // print category has to be rewritten.
  { table: 'bo_products', links: { print_category_id: 'bo_print_categories' } },

  // A screen's top and bottom bars are screens too, and a button can open
  // another screen or a modifier group copied after it: those are put right
  // once everything is in (LATE_LINKS). Left as they were, 224 of Pontardawe
  // RFC's practice buttons opened the LIVE venue's screens, and its bars were
  // the live ones -- the practice venue looked nothing like the real one in
  // Vesopa Go (owner, 2026-11-02).
  { table: 'epos_screens' },
  { table: 'epos_screen_buttons', links: { screen_id: 'epos_screens' } },
  { table: 'epos_modifier_groups', links: { screen_id: 'epos_screens' } },
  { table: 'epos_product_modifiers', links: { group_id: 'epos_modifier_groups' } },
  { table: 'epos_screen_schedules', links: { screen_id: 'epos_screens' } },
  // Vesopa Go's own arrangement of a screen for phones or tablets.
  { table: 'epos_go_layouts', links: { screen_id: 'epos_screens' }, dropUnlinked: true },

  { table: 'floor_rooms' },
  // public_id is in a QR code on a table and is unique across every venue, so
  // it is generated. The room/table-number key beside it needs nothing: room_id
  // is remapped above, so the pair is already new.
  {
    table: 'floor_tables',
    links: { room_id: 'floor_rooms' },
    fresh: { public_id: fresh(16) },
  },

  { table: 'epos_till_settings' },
  { table: 'epos_tender_settings' },
  { table: 'epos_templates' },
  { table: 'epos_permission_groups' },
  { table: 'bo_user_roles' },
  { table: 'bo_error_reasons' },
  { table: 'cash_denominations' },
  { table: 'epos_rules' },
  { table: 'epos_branding' },
  { table: 'epos_fonts' },

  { table: 'epos_promotions' },
  // Which products an offer covers. These two name no venue, only their offer
  // (`childOf`), so they are found by it: until 2026-12-24 they were skipped
  // as having no venue, and no deal ever worked in a practice venue.
  { table: 'epos_promotion_products', links: { promotion_id: 'epos_promotions' }, childOf: 'promotion_id' },
  { table: 'bo_mix_match' },
  { table: 'bo_mix_match_products', links: { mix_match_id: 'bo_mix_match' }, childOf: 'mix_match_id' },

  { table: 'epos_kitchen_screens' },
  // Never the venue's own online Dojo key: a practice venue taking a payment
  // on it would be real money (2026-11-02). It pays on the sandbox instead.
  { table: 'epos_express_settings', fresh: { dojo_key_enc: () => null, dojo_key_hint: () => null, board_token: fresh(16) } },
  { table: 'epos_tap_settings' },
  { table: 'bo_pack_sizes' },
  { table: 'bo_finalise_keys' },
  { table: 'bo_till_names' },
  // What the venue has switched on (memberships, events): the till and Go
  // show their keys by it.
  { table: 'bo_venue_modules' },
  // How the venue set up Vesopa Go, its country, its money and its language
  // (2026-12-23): without them Go in the practice venue ran on the defaults
  // and did not look or behave like the one the staff use.
  { table: 'epos_go_options' },
  { table: 'bo_venue_region' },
  { table: 'bo_venue_currency' },
  { table: 'bo_venue_language' },

  // The public menu. A practice venue must not answer on the real venue's
  // address, and should not be reachable from the street at all -- so the slug
  // becomes an unguessable one and any custom domain is dropped.
  {
    table: 'dinein_venue',
    fresh: {
      slug: () => `demo-${crypto.randomBytes(6).toString('hex')}`,
      custom_domain: () => null,
    },
  },
  { table: 'dinein_sections' },
  { table: 'dinein_items', links: { section_id: 'dinein_sections' } },
  { table: 'dinein_item_meals', links: { item_id: 'dinein_items' } },
  { table: 'dinein_qr_designs' },

  { table: 'epos_loyalty_settings' },
  { table: 'epos_loyalty_tiers' },
  { table: 'epos_loyalty_schemes' },
  // The members, so the practice venue finds the same people (owner,
  // 2026-11-02: "completely same synced"). Names, card and member numbers,
  // points, memberships, photos and phone numbers come; their email
  // addresses, passwords, sign-ins and home addresses never do, so a
  // rehearsal can never email or sign in as a real member. New ids: the live
  // ones are unique across every venue.
  {
    table: 'epos_customers',
    links: { scheme_id: 'epos_loyalty_schemes' },
    fresh: {
      id: () => crypto.randomUUID(),
      email: () => null,
      password_hash: () => null,
      password_set_at: () => null,
      vesopa_sub: () => null,
      address_line1: () => null,
      address_line2: () => null,
      town: () => null,
      postcode: () => null,
      notes: () => null,
      family_head_id: () => null,
      marketing_opt_in: () => 0,
      renewal_reminders: () => 0,
    },
  },
  { table: 'epos_card_settings' },
  { table: 'epos_card_sequences' },
  // join_slug is the address a customer adds a Wallet card from: unique across
  // every venue, and not something a practice copy should share.
  { table: 'epos_wallet_settings', fresh: { join_slug: fresh(8) } },

  // Only the training accounts. A practice venue holding every real clerk's PIN
  // would be a copy of the venue's credentials for the sake of a rehearsal.
  {
    table: 'bo_clarks',
    where: 'COALESCE(training, 0) = 1',
    links: { permission_group_id: 'epos_permission_groups' },
  },
];

/**
 * Ids that point at a row copied LATER than the row holding them, or at a row
 * of the same table: written as they were, then rewritten here once every
 * table is in. One UPDATE per column, mapping every old id at once, so a new
 * id that happens to equal another old one is never rewritten twice. An id
 * with no copy becomes NULL: never a pointer into the live venue.
 */
const LATE_LINKS = [
  ['epos_screens', 'top_bar_id', 'epos_screens'],
  ['epos_screens', 'bottom_bar_id', 'epos_screens'],
  ['epos_screen_buttons', 'target_screen_id', 'epos_screens'],
  ['epos_screen_buttons', 'modifier_group_id', 'epos_modifier_groups'],
  ['epos_till_settings', 'home_screen_id', 'epos_screens'],
  ['epos_till_settings', 'top_bar_screen_id', 'epos_screens'],
  ['epos_till_settings', 'bottom_bar_screen_id', 'epos_screens'],
  ['epos_till_settings', 'pay_top_bar_screen_id', 'epos_screens'],
  ['epos_till_settings', 'pay_bottom_bar_screen_id', 'epos_screens'],
  ['bo_clarks', 'default_screen_id', 'epos_screens'],
];

/**
 * What a reset empties: everything a practice session PRODUCES.
 *
 * Deliberately also the list of what is never cloned in the first place. A
 * practice venue starts with no sales and no gift cards. Its members are the
 * one exception (owner, 2026-11-02, so the practice venue finds the same
 * people): they come without email addresses, passwords or home addresses, so
 * nothing done in practice can reach a real member.
 */
const PRACTICE = [
  'epos_payments',
  'epos_order_lines',
  'epos_orders',
  'epos_open_bill_revs',
  'epos_open_bill_tombstones',
  'epos_open_bills',
  'epos_kitchen_ticket_lines',
  'epos_kitchen_ticket_stations',
  'epos_kitchen_tickets',
  'epos_void_log',
  'epos_clerk_sessions',
  'epos_time_clock',
  'dinein_order_lines',
  'dinein_orders',
  'dinein_diners',
  'epos_express_orders',
  'epos_express_prints',
  'epos_express_counters',
  'epos_loyalty_txns',
  // Not epos_customers: since 2026-11-02 the members are copied in as setup
  // (contact details left out), so a reset keeps them and a refresh renews them.
  'epos_gift_card_txns',
  'epos_gift_cards',
  'epos_deposits',
  'epos_card_issues',
  'epos_gym_visits',
  'bo_report_runs',
];

// ---------------------------------------------------------------------------
// Reading the shape of the database
//
// Discovered rather than declared, because the tenant key is not spelled the
// same everywhere: the legacy PHP tables call it `email`, the ones added since
// call it `office`, and a couple carry the numeric `office_id`. A hand-written
// list of which is which would be wrong the first time somebody added a table.
// ---------------------------------------------------------------------------

const shapeCache = new Map();

/**
 * epos_customers carries the CUSTOMER's address in `email` and the venue's in
 * `email_key`. Read the usual way, a clone looked for members whose own email
 * was the venue's, and a reset deleted none of them.
 */
const TENANT_OVERRIDE = { epos_customers: 'email_key' };

async function shapeOf(db, table) {
  if (shapeCache.has(table)) return shapeCache.get(table);
  const [rows] = await db.query(
    `SELECT COLUMN_NAME AS name, EXTRA AS extra
       FROM information_schema.COLUMNS
      WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?`,
    [table]
  );
  if (!rows.length) {
    shapeCache.set(table, null);
    return null;
  }
  const names = rows.map((r) => r.name);
  const auto = rows.find((r) => String(r.extra || '').includes('auto_increment'));
  // In preference order: the two string keys first, because they are the tenant
  // key proper; office_id is a foreign key that only some tables carry.
  // A table whose `email` is somebody's own address names its venue otherwise.
  const own = TENANT_OVERRIDE[table];
  const tenant = (own && names.includes(own) ? own : null)
    || ['office', 'email', 'office_id'].find((c) => names.includes(c)) || null;
  const shape = {
    columns: names,
    auto: auto ? auto.name : null,
    tenant,
    tenantIsId: tenant === 'office_id',
  };
  shapeCache.set(table, shape);
  return shape;
}

/** Forgotten after a migration, so a column added by a deploy is seen. */
function forgetShapes() {
  shapeCache.clear();
}

// ---------------------------------------------------------------------------
// Finding the twin
// ---------------------------------------------------------------------------

/** The office row for a tenant key. */
async function officeByEmail(db, email) {
  const [[row]] = await db.query(
    `SELECT id, name, contact_email, status, demo_of, demo_refreshed_at, demo_reset_at
       FROM offices WHERE contact_email = ?`,
    [email]
  );
  return row || null;
}

async function officeById(db, id) {
  const [[row]] = await db.query(
    `SELECT id, name, contact_email, status, demo_of, demo_refreshed_at, demo_reset_at
       FROM offices WHERE id = ?`,
    [id]
  );
  return row || null;
}

/**
 * The practice venue belonging to a live one, or null.
 *
 * A missing `demo_of` column (a server whose migration has not run) means no
 * venue has a twin, which is exactly true rather than an error.
 */
async function demoFor(db, liveEmail) {
  try {
    const live = await officeByEmail(db, liveEmail);
    if (!live || live.demo_of != null) return null;
    const [[row]] = await db.query(
      `SELECT id, name, contact_email, status FROM offices WHERE demo_of = ?`,
      [live.id]
    );
    return row || null;
  } catch (e) {
    if (e.code === 'ER_BAD_FIELD_ERROR') return null;
    throw e;
  }
}

/** Whether this tenant key is a practice venue. */
async function isDemo(db, email) {
  try {
    const office = await officeByEmail(db, email);
    return !!(office && office.demo_of != null);
  } catch (e) {
    if (e.code === 'ER_BAD_FIELD_ERROR') return false;
    throw e;
  }
}

// ---------------------------------------------------------------------------
// Cloning
// ---------------------------------------------------------------------------

/**
 * Copy one table's rows from one venue to another, rewriting the tenant key and
 * any id that points at a table already copied.
 *
 * Row by row rather than `INSERT ... SELECT`, because the new ids have to be
 * learnt as they are assigned so the children can be pointed at them. A clone
 * runs on demand and rarely; being readable is worth more here than being fast.
 */
async function copyTable(db, entry, ctx) {
  const shape = await shapeOf(db, entry.table);
  const child = shape && !shape.tenant && entry.childOf;
  if (!shape || (!shape.tenant && !child)) return { table: entry.table, rows: 0, skipped: true };

  const fromValue = shape.tenantIsId ? ctx.fromId : ctx.fromEmail;
  const toValue = shape.tenantIsId ? ctx.toId : ctx.toEmail;

  const where = entry.where ? ` AND (${entry.where})` : '';
  let source;
  try {
    if (child) {
      const parents = [...(ctx.ids.get(entry.links[child]) || new Map()).keys()];
      if (!parents.length) return { table: entry.table, rows: 0 };
      [source] = await db.query(
        `SELECT * FROM \`${entry.table}\` WHERE \`${child}\` IN (${parents.map(() => '?').join(', ')})`,
        parents
      );
    } else {
      [source] = await db.query(
        `SELECT * FROM \`${entry.table}\` WHERE \`${shape.tenant}\` = ?${where}`,
        [fromValue]
      );
    }
  } catch (e) {
    // A `where` naming a column this release does not have yet (training, say)
    // means there is nothing of that kind to copy.
    if (e.code === 'ER_BAD_FIELD_ERROR') return { table: entry.table, rows: 0, skipped: true };
    throw e;
  }
  if (!source.length) return { table: entry.table, rows: 0 };

  // The id map for this table, so children can find their new parents.
  const map = new Map();
  ctx.ids.set(entry.table, map);

  const copied = shape.columns.filter((c) => c !== shape.auto);
  const placeholders = copied.map(() => '?').join(', ');
  const columnList = copied.map((c) => `\`${c}\``).join(', ');

  for (const row of source) {
    // A row whose key IS the link (a Go layout of a screen that was not
    // copied) has nothing to belong to, and is left out.
    if (entry.dropUnlinked && Object.entries(entry.links || {}).some(([c, parent]) => {
      const m = ctx.ids.get(parent);
      return row[c] != null && !(m && m.has(row[c]));
    })) continue;
    const values = copied.map((column) => {
      // Generated before anything else is considered: a column that is unique
      // across every venue is never the tenant key and never a link, and
      // copying it is precisely the bug this is here to prevent.
      const make = entry.fresh && entry.fresh[column];
      if (make) return make(row);
      if (column === shape.tenant) return toValue;
      // A table carrying BOTH keys (some do) must have both rewritten, or the
      // clone would point half at the practice venue and half at the real one.
      if (column === 'office' || column === 'email') return ctx.toEmail;
      if (column === 'office_id') return ctx.toId;
      const parent = entry.links && entry.links[column];
      if (parent && row[column] != null) {
        const parentMap = ctx.ids.get(parent);
        const mapped = parentMap && parentMap.get(row[column]);
        // A child whose parent was not copied keeps nothing rather than
        // pointing at a live row: a stray id across the tenant boundary is the
        // one thing this whole design exists to prevent.
        return mapped == null ? null : mapped;
      }
      return row[column];
    });

    const [res] = await db.execute(
      `INSERT INTO \`${entry.table}\` (${columnList}) VALUES (${placeholders})`,
      values
    );
    if (shape.auto && row[shape.auto] != null && res.insertId) {
      map.set(row[shape.auto], res.insertId);
    }
  }

  return { table: entry.table, rows: source.length };
}

/**
 * Run [fn] in one transaction, so a copy that fails half way leaves the
 * practice venue exactly as it was instead of with half its products.
 */
async function inTransaction(db, fn) {
  if (typeof db.getConnection !== 'function') return fn(db);
  const conn = await db.getConnection();
  try {
    await conn.beginTransaction();
    const out = await fn(conn);
    await conn.commit();
    return out;
  } catch (e) {
    try { await conn.rollback(); } catch { /* the connection has gone */ }
    throw e;
  } finally {
    conn.release();
  }
}

/** The account a practice venue is given when the live one has no training accounts. */
const TRAINEE = Object.freeze({ name: 'Trainee', pins: ['1234', '2468', '1357', '4321', '9753', '8642'] });

/**
 * Somebody who can sign on. Only training accounts are copied, so a venue
 * that never made one had a practice venue no PIN could open. This account is
 * in the practice venue alone: the live venue's staff list is not touched.
 *
 * Its PIN is shown on the PIN pad there, so it is never one that anybody at
 * the live venue has: a manager's PIN is what takes a device back to the real
 * till (go_venues.js), and on the first venue this was tried at the manager's
 * was 1234.
 */
async function ensureTrainee(db, live, demo) {
  const shape = await shapeOf(db, 'bo_clarks');
  if (!shape || !shape.columns.includes('training')) return false;
  const [have] = await db.query('SELECT * FROM `bo_clarks` WHERE `email` = ?', [demo.contact_email]);
  if (have.some((c) => c.active == null || Number(c.active) === 1)) return false;
  const [staff] = await db.query('SELECT * FROM `bo_clarks` WHERE `email` = ?', [live.contact_email]);
  const taken = new Set(staff.map((c) => String(c.pin_code == null ? '' : c.pin_code).trim()));
  let pin = TRAINEE.pins.find((x) => !taken.has(x));
  while (!pin || taken.has(pin)) pin = String(crypto.randomInt(1000, 10000));
  await db.execute(
    'INSERT INTO `bo_clarks` (`email`, `pluid`, `clark_name`, `pin_code`, `active`, `training`) VALUES (?, ?, ?, ?, ?, ?)',
    [demo.contact_email, 1, TRAINEE.name, pin, 1, 1]
  );
  return true;
}

/**
 * Fill a practice venue with a copy of the live venue's setup.
 *
 * Refuses anything but a practice venue as the destination, checked here rather
 * than trusted from the caller: this function writes to every table a venue
 * owns, and pointing it at a real office would overwrite a trading venue with a
 * second copy of itself.
 */
async function cloneSetup(db, { fromEmail, toEmail }) {
  const live = await officeByEmail(db, fromEmail);
  const demo = await officeByEmail(db, toEmail);
  if (!live) throw new Error(`No such venue: ${fromEmail}`);
  if (!demo) throw new Error(`No such venue: ${toEmail}`);
  if (demo.demo_of == null) {
    throw new Error('Refusing to clone into a venue that is not a practice one.');
  }
  if (Number(demo.demo_of) !== Number(live.id)) {
    throw new Error('That practice venue belongs to a different venue.');
  }

  const ctx = {
    fromEmail: live.contact_email,
    fromId: live.id,
    toEmail: demo.contact_email,
    toId: demo.id,
    ids: new Map(),
  };

  const report = [];
  for (const entry of SETUP) {
    report.push(await copyTable(db, entry, ctx));
  }
  for (const [table, column, parent] of LATE_LINKS) {
    await relink(db, ctx, table, column, parent);
  }
  await ensureTrainee(db, live, demo);
  await db.execute('UPDATE offices SET demo_refreshed_at = NOW() WHERE id = ?', [demo.id]);
  return report;
}

/** Point one column of the practice venue's rows at its own copies (LATE_LINKS). */
async function relink(db, ctx, table, column, parent) {
  const shape = await shapeOf(db, table);
  if (!shape || !shape.tenant || !shape.columns.includes(column)) return;
  const value = shape.tenantIsId ? ctx.toId : ctx.toEmail;
  const map = ctx.ids.get(parent) || new Map();
  const pairs = [...map.entries()];
  if (pairs.length) {
    const cases = pairs.map(() => 'WHEN ? THEN ?').join(' ');
    await db.execute(
      `UPDATE \`${table}\` SET \`${column}\` = CASE \`${column}\` ${cases} ELSE NULL END
        WHERE \`${shape.tenant}\` = ? AND \`${column}\` IS NOT NULL AND \`${column}\` <> 0`,
      [...pairs.flat(), value]
    );
  } else {
    await db.execute(`UPDATE \`${table}\` SET \`${column}\` = NULL WHERE \`${shape.tenant}\` = ? AND \`${column}\` <> 0`, [value]);
  }
}

/** Empty a practice venue's own setup, so a refresh replaces rather than doubles. */
async function clearSetup(db, demoEmail, demoId) {
  // Reverse order: children before the parents they point at.
  for (const entry of [...SETUP].reverse()) {
    const shape = await shapeOf(db, entry.table);
    if (shape && !shape.tenant && entry.childOf) {
      const above = await shapeOf(db, entry.links[entry.childOf]);
      if (!above || !above.tenant || !above.auto) continue;
      await db.execute(
        `DELETE FROM \`${entry.table}\` WHERE \`${entry.childOf}\` IN
           (SELECT \`${above.auto}\` FROM \`${entry.links[entry.childOf]}\` WHERE \`${above.tenant}\` = ?)`,
        [above.tenantIsId ? demoId : demoEmail]
      );
      continue;
    }
    if (!shape || !shape.tenant) continue;
    const value = shape.tenantIsId ? demoId : demoEmail;
    await db.execute(`DELETE FROM \`${entry.table}\` WHERE \`${shape.tenant}\` = ?`, [value]);
  }
}

/**
 * Throw away what a practice venue has produced, keeping what it was given.
 *
 * The setup stays, so a trainee can carry straight on; the sales, bills,
 * tickets and practice customers go.
 */
async function resetDemo(db, demoEmail) {
  const demo = await officeByEmail(db, demoEmail);
  if (!demo || demo.demo_of == null) {
    throw new Error('That is not a practice venue.');
  }
  for (const table of PRACTICE) {
    const shape = await shapeOf(db, table);
    if (!shape || !shape.tenant) continue;
    const value = shape.tenantIsId ? demo.id : demo.contact_email;
    await db.execute(`DELETE FROM \`${table}\` WHERE \`${shape.tenant}\` = ?`, [value]);
  }
  await db.execute('UPDATE offices SET demo_reset_at = NOW() WHERE id = ?', [demo.id]);
  return demo;
}

/**
 * The practice venue for a live one, made if it is not there yet.
 *
 * The address is `.invalid`, which cannot resolve and so cannot be delivered
 * to. That is not decoration: a practice venue that could email would
 * eventually email a real customer a rehearsal.
 */
async function ensureDemo(db, liveEmail) {
  const live = await officeByEmail(db, liveEmail);
  if (!live) throw new Error(`No such venue: ${liveEmail}`);
  if (live.demo_of != null) throw new Error('That venue is already a practice one.');

  const existing = await demoFor(db, liveEmail);
  if (existing) return existing;

  const email = `demo.${live.id}@${DEMO_EMAIL_DOMAIN}`;
  // The venue and its copy together: a first copy that failed used to leave an
  // empty practice venue behind that looked ready.
  return inTransaction(db, async (tx) => {
    await tx.execute(
      `INSERT INTO offices (name, contact_email, status, plan, demo_of)
       VALUES (?, ?, 'active', NULL, ?)`,
      [`${live.name} — Demo`, email, live.id]
    );
    const demo = await officeByEmail(tx, email);
    await cloneSetup(tx, { fromEmail: live.contact_email, toEmail: demo.contact_email });
    return demo;
  });
}

// ---------------------------------------------------------------------------
// Keeping it in step with the live venue
// ---------------------------------------------------------------------------

let syncTable = null;
/** One row per practice venue: whether it syncs itself, and how the last one went. */
function ensureSyncTable(db) {
  syncTable = syncTable || db.query(
    `CREATE TABLE IF NOT EXISTS bo_demo_sync (
       demo_id    INT          NOT NULL PRIMARY KEY,
       auto_sync  TINYINT(1)   NOT NULL DEFAULT 1,
       last_ok_at DATETIME     NULL,
       last_error VARCHAR(255) NULL,
       error_at   DATETIME     NULL,
       changed_by VARCHAR(255) NULL
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`
  ).catch((e) => { syncTable = null; throw e; });
  return syncTable;
}

async function syncState(db, demoId) {
  await ensureSyncTable(db);
  const [[row]] = await db.query('SELECT auto_sync, last_ok_at, last_error, error_at FROM bo_demo_sync WHERE demo_id = ?', [demoId]);
  return {
    auto: row ? Number(row.auto_sync) === 1 : true,
    last_error: (row && row.last_error) || null,
    error_at: (row && row.error_at) || null,
  };
}

async function setAutoSync(db, demoId, on, by) {
  await ensureSyncTable(db);
  await db.query(
    `INSERT INTO bo_demo_sync (demo_id, auto_sync, changed_by) VALUES (?, ?, ?)
     ON DUPLICATE KEY UPDATE auto_sync = VALUES(auto_sync), changed_by = VALUES(changed_by)`,
    [demoId, on ? 1 : 0, by || null]
  );
}

async function noteSync(db, demoId, error) {
  await ensureSyncTable(db);
  if (error) {
    await db.query(
      `INSERT INTO bo_demo_sync (demo_id, last_error, error_at) VALUES (?, ?, NOW())
       ON DUPLICATE KEY UPDATE last_error = VALUES(last_error), error_at = NOW()`,
      [demoId, String(error.message || error).slice(0, 255)]
    );
  } else {
    await db.query(
      `INSERT INTO bo_demo_sync (demo_id, last_ok_at) VALUES (?, NOW())
       ON DUPLICATE KEY UPDATE last_ok_at = NOW(), last_error = NULL, error_at = NULL`,
      [demoId]
    );
  }
}

/** One sync of a venue at a time: a double press must not copy twice. */
const syncing = new Map();

/**
 * Make the practice venue match the live one: created when there is none,
 * emptied of its setup and copied again when there is. Practice sales stay.
 * All or nothing, and how it went is kept for the back office to show.
 */
function syncDemo(db, liveEmail) {
  const key = String(liveEmail).toLowerCase();
  if (syncing.has(key)) return syncing.get(key);
  const run = (async () => {
    forgetShapes();
    // Asked before it is made: ensureDemo copies on creation, so only one that
    // was already there is emptied and copied again.
    const existed = await demoFor(db, liveEmail);
    if (!existed) {
      const made = await ensureDemo(db, liveEmail);
      await noteSync(db, made.id, null).catch(() => {});
      return { demo: made, created: true };
    }
    try {
      await inTransaction(db, async (tx) => {
        await clearSetup(tx, existed.contact_email, existed.id);
        await cloneSetup(tx, { fromEmail: liveEmail, toEmail: existed.contact_email });
      });
    } catch (e) {
      await noteSync(db, existed.id, e).catch(() => {});
      throw e;
    }
    await noteSync(db, existed.id, null).catch(() => {});
    return { demo: existed, created: false };
  })().finally(() => syncing.delete(key));
  syncing.set(key, run);
  return run;
}

/** Every practice venue that keeps itself in step and has not been copied since [since]. */
async function dueForSync(db, since) {
  await ensureSyncTable(db);
  const [rows] = await db.query(
    `SELECT l.contact_email AS live, d.name
       FROM offices d
       JOIN offices l ON l.id = d.demo_of
       LEFT JOIN bo_demo_sync s ON s.demo_id = d.id
      WHERE d.status = 'active' AND l.status = 'active'
        AND COALESCE(s.auto_sync, 1) = 1
        AND (d.demo_refreshed_at IS NULL OR d.demo_refreshed_at < ?)
        AND (s.error_at IS NULL OR s.error_at < ?)`,
    [since, since]
  );
  return rows;
}

/** After the nightly backups (03:00) and before anybody opens. */
const SYNC_AT_HOUR = 4;

/**
 * The nightly copy, for venues that leave it on. One venue failing does not
 * stop the next, and a failure waits for tomorrow rather than trying all night.
 */
function startDemoSync({ pool, changed = () => {}, log = console, now = () => new Date() }) {
  let running = false;
  const tick = async () => {
    const at = now();
    if (running || at.getHours() !== SYNC_AT_HOUR) return 0;
    running = true;
    let done = 0;
    try {
      const since = new Date(at);
      since.setHours(SYNC_AT_HOUR, 0, 0, 0);
      for (const venue of await dueForSync(pool, since)) {
        try {
          const { demo } = await syncDemo(pool, venue.live);
          changed(demo.contact_email);
          done++;
        } catch (e) {
          log.error(`[demo] nightly sync of ${venue.name} failed:`, e.message);
        }
      }
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') log.error('[demo] nightly sync:', e.message);
    } finally {
      running = false;
    }
    return done;
  };
  const t = setInterval(tick, 10 * 60 * 1000);
  if (t.unref) t.unref();
  return tick;
}

/** What a practice venue holds, for the back office to show it is really there. */
const COUNTED = {
  products: 'bo_products',
  screens: 'epos_screens',
  tables: 'floor_tables',
  members: 'epos_customers',
  sales: 'epos_orders',
};

async function countsFor(db, demo) {
  const out = {};
  for (const [name, table] of Object.entries(COUNTED)) {
    const shape = await shapeOf(db, table);
    if (!shape || !shape.tenant) { out[name] = 0; continue; }
    const [[row]] = await db.query(
      `SELECT COUNT(*) AS n FROM \`${table}\` WHERE \`${shape.tenant}\` = ?`,
      [shape.tenantIsId ? demo.id : demo.contact_email]
    );
    out[name] = Number(row.n);
  }
  return out;
}

/** Who can sign on in a practice venue, with the PIN to type. */
async function traineesOf(db, demoEmail) {
  const [rows] = await db.query('SELECT * FROM `bo_clarks` WHERE `email` = ?', [demoEmail]);
  return rows
    .filter((c) => c.active == null || Number(c.active) === 1)
    .map((c) => ({ name: c.clark_name, pin: String(c.pin_code == null ? '' : c.pin_code) }));
}

// ---------------------------------------------------------------------------
// Getting a till into one
// ---------------------------------------------------------------------------

/**
 * A terminal token for the practice venue.
 *
 * Short-lived, unlike the real one: a practice session is an afternoon, and a
 * ten-year credential for a venue nobody watches is a credential worth stealing.
 * It carries `demo` so a seat is never taken for it (till_seats.js) and so the
 * back office can tell a practice till from a real one at a glance.
 */
function demoTerminalToken(demo, commissionedBy, secret) {
  return issueTerminalToken(
    {
      officeEmail: demo.contact_email,
      officeId: demo.id,
      email: commissionedBy || null,
    },
    secret,
    '12h'
  );
}

function demoRoutes({ pool, secret, changed = () => {} }) {
  const router = express.Router();
  const auth = requireAuth(secret);
  const terminal = requireTerminal(secret);

  /**
   * A till whose trainee has just signed on asks to be moved to the practice
   * venue. Answered only for a staff member who really is a training account --
   * the till asking is not enough, or a tampered till could put a real sale
   * somewhere it is never counted.
   */
  router.post('/till/demo/token', terminal, async (req, res, next) => {
    try {
      const training = require('./training');
      const office = req.office;
      if (await isDemo(pool, office)) {
        return res.status(400).json({ error: 'This till is already in training mode.' });
      }
      const body = req.body || {};
      const isTrainee =
        (await training.isTrainingStaff(pool, office, body.staff_id)) ||
        (await training.isTrainingPin(pool, office, body.clerk_pin));
      if (!isTrainee) {
        return res.status(403).json({ error: 'That is not a training account.' });
      }
      const demo = await ensureDemo(pool, office);
      res.json({
        token: demoTerminalToken(demo, req.terminal && req.terminal.commissionedBy, secret),
        venue: { name: demo.name, email: demo.contact_email },
        demo: true,
      });
    } catch (e) {
      next(e);
    }
  });

  /** Whether this venue has a practice copy, and when it was last refreshed. */
  router.get('/api/demo', auth, async (req, res, next) => {
    try {
      const office = await officeById(pool, req.user.officeId);
      if (!office) return res.status(404).json({ error: 'No venue on this login.' });
      if (office.demo_of != null) {
        const live = await officeById(pool, office.demo_of);
        return res.json({
          is_demo: true,
          live: live ? { id: live.id, name: live.name } : null,
          refreshed_at: office.demo_refreshed_at,
          reset_at: office.demo_reset_at,
        });
      }
      const demo = await demoFor(pool, office.contact_email);
      const full = demo ? await officeById(pool, demo.id) : null;
      res.json({
        is_demo: false,
        demo: full
          ? {
              id: full.id,
              name: full.name,
              refreshed_at: full.demo_refreshed_at,
              reset_at: full.demo_reset_at,
            }
          : null,
      });
    } catch (e) {
      if (e.code === 'ER_BAD_FIELD_ERROR') return res.json({ is_demo: false, demo: null });
      next(e);
    }
  });

  /**
   * The Test venue page: what is in the practice venue, whether it keeps
   * itself in step, and who can sign on. Kept apart from GET /api/demo, which
   * every page asks for its banner: this one carries PINs, so it needs the
   * Staff permission (permission_gate.js).
   */
  router.get('/api/demo/setup', auth, async (req, res, next) => {
    try {
      const office = await officeById(pool, req.user.officeId);
      if (!office) return res.status(404).json({ error: 'No venue on this login.' });
      const live = office.demo_of != null ? await officeById(pool, office.demo_of) : office;
      const demo = office.demo_of != null ? office : await demoFor(pool, office.contact_email);
      const base = { is_demo: office.demo_of != null, live: live ? { id: live.id, name: live.name } : null };
      if (!demo) return res.json({ ...base, demo: null });
      const full = await officeById(pool, demo.id);
      res.json({
        ...base,
        demo: {
          id: full.id,
          name: full.name,
          refreshed_at: full.demo_refreshed_at,
          reset_at: full.demo_reset_at,
          ...(await syncState(pool, full.id)),
          counts: await countsFor(pool, full),
          trainees: await traineesOf(pool, full.contact_email),
        },
      });
    } catch (e) {
      if (e.code === 'ER_BAD_FIELD_ERROR') return res.json({ is_demo: false, live: null, demo: null });
      next(e);
    }
  });

  /** Make the practice venue, or bring the one that exists back in step. */
  router.post('/api/demo/refresh', auth, async (req, res, next) => {
    try {
      const office = await officeById(pool, req.user.officeId);
      if (!office || office.demo_of != null) {
        return res.status(400).json({ error: 'Switch to the live venue first.' });
      }
      let done;
      try {
        done = await syncDemo(pool, office.contact_email);
      } catch (e) {
        console.error(`[demo] sync of ${office.name} failed:`, e);
        return res.status(500).json({
          error: 'The test venue could not be copied. It is as it was before; nothing in your live venue changed. Try again, and tell Vesopa support if it keeps happening.',
        });
      }
      changed(done.demo.contact_email);
      res.json({ ok: true, created: done.created, demo: { id: done.demo.id, name: done.demo.name } });
    } catch (e) {
      next(e);
    }
  });

  /** Whether the practice venue copies the live one every night. */
  router.put('/api/demo/settings', auth, express.json(), async (req, res, next) => {
    try {
      const on = (req.body || {}).auto;
      if (typeof on !== 'boolean') return res.status(400).json({ error: 'On or off?' });
      const office = await officeById(pool, req.user.officeId);
      if (!office) return res.status(404).json({ error: 'No venue on this login.' });
      const demo = office.demo_of != null ? office : await demoFor(pool, office.contact_email);
      if (!demo) return res.status(404).json({ error: 'There is no practice venue yet.' });
      await setAutoSync(pool, demo.id, on, req.user.email);
      res.json({ ok: true, auto: on });
    } catch (e) {
      next(e);
    }
  });

  /** Throw away the practice data, keep the practice venue. */
  router.post('/api/demo/reset', auth, async (req, res, next) => {
    try {
      const office = await officeById(pool, req.user.officeId);
      if (!office) return res.status(404).json({ error: 'No venue on this login.' });
      const target =
        office.demo_of != null ? office : await demoFor(pool, office.contact_email);
      if (!target) return res.status(404).json({ error: 'There is no practice venue yet.' });
      await inTransaction(pool, (tx) => resetDemo(tx, target.contact_email));
      changed(target.contact_email);
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

module.exports = {
  SETUP,
  PRACTICE,
  DEMO_EMAIL_DOMAIN,
  shapeOf,
  forgetShapes,
  demoFor,
  isDemo,
  ensureDemo,
  cloneSetup,
  clearSetup,
  resetDemo,
  TRAINEE,
  syncDemo,
  syncState,
  setAutoSync,
  startDemoSync,
  traineesOf,
  officeByEmail,
  officeById,
  demoTerminalToken,
  demoRoutes,
};
