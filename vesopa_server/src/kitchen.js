/**
 * Vesopa Kitchen — the server half.
 *
 * Three audiences, three routers, deliberately kept apart because they are
 * authorised differently and confusing them is how a wall screen ends up able
 * to read a venue's takings:
 *
 *   kitchenRoutes      the back office, on a session token. Creates the logins
 *                      and the screens, and can watch the board.
 *   kitchenAppRoutes   the screens themselves, on a kitchen token. Read the
 *                      board, bump, recall, rush. Nothing else exists to them.
 *   tillKitchenRoutes  the tills, unauthenticated like /till/orders. Push
 *                      tickets in.
 *
 * See vesopa_epos_kitchen/docs/architecture.md for why a ticket is one row per
 * fire rather than one per station, and why its delivery mode lives on the
 * till-settings row.
 */

const express = require('express');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const crypto = require('crypto');

/**
 * A line's id as the column holds it (CHAR(36)). Vesopa Go names a choice's
 * line "<line id>-m<n>", 39 characters, and every Go ticket with a modifier
 * on a kitchen item failed on it -- "Data too long for column 'id'", the
 * whole ticket lost (2026-11-02). A longer id becomes a UUID-shaped hash of
 * itself, the same every time, so a resent ticket is still the same lines.
 */
function lineId(id) {
  const raw = id == null ? '' : String(id);
  if (!raw) return crypto.randomUUID();
  if (raw.length <= 36) return raw;
  const h = crypto.createHash('sha1').update(raw).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-5${h.slice(13, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;
}

const { requireAuth, requireTerminal, verifyPassword, AccessDeniedError } = require('./auth');
const { queueGoTicket } = require('./kitchen_prints');
const tillGuard = require('./till_guard');
const training = require('./training');
const licences = require('./licences');
const { cleanAllergens, readAllergens } = require('./allergens');
const { goDeviceNames } = require('./go_device_names');

/**
 * The stations a screen may watch.
 *
 * Six, matching the till's printer slots and the back office's product editor.
 * A seventh here would let a manager point a screen at a station no product can
 * be routed to, and the emptiness would be discovered during service.
 *
 * The receipt printer is deliberately absent: a product routed there prints at
 * the counter, which is the whole point of it, and a counter is not a kitchen.
 */
const KP_STATIONS = ['kp1', 'kp2', 'kp3', 'kp4', 'kp5', 'kp6'];

/** Where a station's tickets come out. See schema_kitchen.sql. */
const DELIVERY_MODES = ['printer', 'screen', 'both'];

/**
 * How long a kitchen screen stays signed in.
 *
 * Ten years, the same as a till, and deliberately long: signing out is the back
 * office's to do, by taking the seat back. The alternative is a screen bolted to a
 * wall above a fryer that signs itself out at seven o'clock on a Friday because
 * a token aged out — a kitchen blinded during the busiest service of the week,
 * by a security measure protecting a list of what has been ordered for dinner.
 */
const KITCHEN_TOKEN_TTL = '3650d';

/**
 * Express middleware for the routes only a signed-in kitchen screen may call.
 *
 * The mirror of `requireTerminal`: it refuses a back-office session token, and
 * `requireAuth` refuses this one. So a token lifted off a screen in a kitchen
 * opens the board for that venue and nothing else at all.
 */
function requireKitchen(secret) {
  return (req, res, next) => {
    const header = req.headers.authorization || '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : null;
    if (!token) {
      return res.status(401).json({ error: 'This screen is not signed in' });
    }

    try {
      const claims = jwt.verify(token, secret);
      if (claims.scope !== 'kitchen' || !claims.office) {
        return res.status(401).json({ error: 'Not a kitchen token' });
      }
      req.kitchen = claims;
      req.office = claims.office;
      next();
    } catch {
      res.status(401).json({ error: 'This screen needs to be signed in again' });
    }
  };
}

/** The station keys in a stored comma-separated list, unknown names dropped. */
function parseStations(raw) {
  if (!raw) return [];
  const seen = new Set(
    String(raw)
      .split(',')
      .map((s) => s.trim().toLowerCase())
      .filter((s) => KP_STATIONS.includes(s))
  );
  // Station order, not the order they happened to be typed in, so two screens
  // configured the same way read the same way.
  return KP_STATIONS.filter((s) => seen.has(s));
}

/** The storable form. Null for "every station", which is what empty means. */
function formatStations(list) {
  const stations = parseStations(Array.isArray(list) ? list.join(',') : list);
  return stations.length ? stations.join(',') : null;
}

// ---------------------------------------------------------------------------
// Which sites a kitchen cooks for (2026-11-04)
// ---------------------------------------------------------------------------
//
// The owner: "Pontardawe RFC has 4 sites so they might have 3 kitchens or maybe
// 2 kitchens, venues sites should be selected to multiple selected to send to
// that specific sites." A site is a named group of tills (till_sites.js), so a
// ticket remembers the till that fired it and the site that till was in, and a
// screen lists the sites it cooks for. Empty means every site, which is what a
// one-kitchen venue has always had. Screens filter; the server stores both.

let sitesReady = null;
let sitesOk = false;

/** Add the columns on first use, so a deploy needs no SQL run by hand. */
function ensureKitchenSites(pool) {
  if (!sitesReady) {
    const add = (sql) => pool.query(sql).catch((e) => {
      if (!e || e.code !== 'ER_DUP_FIELDNAME') throw e;
    });
    sitesReady = add('ALTER TABLE epos_kitchen_tickets ADD COLUMN terminal VARCHAR(120) NULL')
      .then(() => add('ALTER TABLE epos_kitchen_tickets ADD COLUMN site_id INT NULL'))
      .then(() => add('ALTER TABLE epos_kitchen_screens ADD COLUMN site_ids VARCHAR(255) NULL'))
      .then(() => { sitesOk = true; })
      .catch((e) => {
        // Tickets still flow without the columns; the next request tries again.
        console.error('kitchen sites columns', e && e.message);
        sitesReady = null;
      });
  }
  return sitesReady;
}

/** Site ids from a list or "1,2", unique and in order. */
function parseSites(raw) {
  const list = Array.isArray(raw) ? raw : String(raw || '').split(',');
  return [...new Set(list.map((s) => Number(s)).filter((n) => Number.isInteger(n) && n > 0))]
    .sort((a, b) => a - b);
}

/**
 * A screen row as the screens and the back office read it. [tillSites] is the
 * venue's till-to-site map, carried on each screen so a screen hearing a
 * ticket over the local link can place it with no other lookup.
 */
function screenOut(r, tillSites) {
  const { site_ids: raw, ...rest } = r;
  return {
    ...rest,
    stations: parseStations(r.stations),
    sites: parseSites(raw),
    ...(tillSites ? { till_sites: tillSites } : {}),
  };
}

/** The storable form. Null for "every site". */
function formatSites(list) {
  const sites = parseSites(list).slice(0, 40);
  return sites.length ? sites.join(',') : null;
}

/**
 * The venue's sites, and which site each till is in: the screens' pickers
 * read the first, and a screen hearing a ticket over the local link (which
 * carries the till's name, not its site) reads the second.
 */
async function venueSites(pool, office) {
  try {
    const [sites] = await pool.query(
      'SELECT id, name, colour FROM bo_till_sites WHERE office = ? ORDER BY sort, name', [office]);
    const [tills] = await pool.query(
      'SELECT terminal, label, site_id FROM bo_till_names WHERE office = ? AND site_id IS NOT NULL', [office]);
    return {
      sites: sites.map((s) => ({ id: s.id, name: s.name, colour: s.colour || null })),
      tillSites: Object.fromEntries(tills.map((t) => [t.terminal, t.site_id])),
      tills: tills.map((t) => ({ terminal: t.terminal, label: t.label || null, siteId: t.site_id })),
    };
  } catch (e) {
    if (e && (e.code === 'ER_NO_SUCH_TABLE' || e.code === 'ER_BAD_FIELD_ERROR')) {
      return { sites: [], tillSites: {}, tills: [] };
    }
    throw e;
  }
}

/** Which till a ticket came from: what it says, else the open bill's. */
async function ticketTerminal(conn, ticket) {
  const said = String(ticket.terminal || '').trim().slice(0, 120);
  if (said) return said;
  try {
    const [[bill]] = await conn.query(
      'SELECT terminal FROM epos_open_bills WHERE id = ? AND office = ?',
      [ticket.order_id || ticket.id, ticket.office]);
    return (bill && bill.terminal) || null;
  } catch {
    return null;
  }
}

async function siteOfTill(conn, office, terminal) {
  if (!terminal) return null;
  try {
    const [[row]] = await conn.query(
      'SELECT site_id FROM bo_till_names WHERE office = ? AND terminal = ?', [office, terminal]);
    return (row && row.site_id) || null;
  } catch {
    return null;
  }
}

/**
 * The id each line is stored under. A till fires the same line of a bill more
 * than once: a void after it was sent, a reprint, one more of the same. That is
 * a new ticket, but the line kept its id, and the id is the table's key: the
 * whole ticket was refused, and the sender kept it and everything after it back
 * (2026-12-23: no void from Vesopa Go had ever reached a kitchen). A line id
 * another ticket has already is made anew from this ticket and the line, the
 * same each time, so a ticket sent twice is still the same ticket.
 */
async function lineIds(conn, ticketId, lines) {
  const wanted = lines.map((l) => lineId(l.id));
  if (!wanted.length) return wanted;
  const [rows] = await conn.query(
    `SELECT id FROM epos_kitchen_ticket_lines WHERE id IN (${wanted.map(() => '?').join(',')})`, wanted);
  const taken = new Set(rows.map((r) => r.id.toLowerCase())); // the key ignores case
  return wanted.map((id, i) => {
    const own = taken.has(id.toLowerCase()) ? lineId(`${ticketId}/${id}/${i}`) : id;
    taken.add(own.toLowerCase()); // and never one line's id twice on one ticket
    return own;
  });
}

/**
 * Write one fired ticket: the header, its lines, and a progress row for each
 * station it is waiting on.
 *
 * Shared by the tills' POST /till/kitchen/tickets and by Vesopa Express, so a
 * kiosk order lands on the board as exactly the ticket a till would have sent.
 * The caller owns the transaction; this never commits.
 *
 * Idempotent by the ticket id the sender minted. Returns { duplicate: true }
 * when the ticket is already held -- a sender that retries after a dropped
 * connection re-sends the same id and the kitchen does not cook the order
 * twice, which matters more here than for a sale: a duplicated sale is a figure
 * to correct and a duplicated ticket is food.
 */
async function recordTicket(conn, ticket) {
  const lines = Array.isArray(ticket.lines) ? ticket.lines : [];
  // An item taken off after the kitchen had it. It was filed as a new order,
  // with the void only in the small note. A kitchen screen or a till's printer
  // from before this knows no such kind and heads it as an order, so VOID is in
  // front of each item and in the line under the table as well: they show both.
  const off = ticket.kind === 'void';
  const said = (name) => (/^void\b/i.test(name) ? name : `VOID ${name}`);

  // Which stations this ticket is waiting on: the union of its lines'.
  const stations = new Set();
  for (const line of lines) {
    for (const station of parseStations(line.stations)) stations.add(station);
  }

  // The till and its site, when the columns are there (ensureKitchenSites).
  const where = sitesOk ? await ticketTerminal(conn, ticket) : null;
  const site = sitesOk ? await siteOfTill(conn, ticket.office, where) : null;
  const [result] = await conn.execute(
    `INSERT IGNORE INTO epos_kitchen_tickets
       (id, office, order_id, ticket_no, kind, table_number, room_name,
        staff_name, covers, note, placed_at${sitesOk ? ', terminal, site_id' : ''})
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?${sitesOk ? ', ?, ?' : ''})`,
    [
      ticket.id,
      ticket.office,
      ticket.order_id || ticket.id,
      ticket.ticket_no ?? null,
      ['sale', 'table', 'reprint', 'void'].includes(ticket.kind)
        ? ticket.kind
        : 'sale',
      ticket.table_number ?? null,
      (off ? (ticket.room_name ? said(String(ticket.room_name)).slice(0, 120) : 'VOID') : ticket.room_name) ?? null,
      ticket.staff_name ?? null,
      ticket.covers ?? null,
      ticket.note ?? null,
      ticket.placed_at ? new Date(ticket.placed_at) : new Date(),
      ...(sitesOk ? [where, site] : []),
    ]
  );

  if (result.affectedRows === 0) return { duplicate: true, stations: [] };

  // What is in the food, frozen at the moment it is fired.
  //
  // A snapshot, unlike the customer menu, which reads the catalogue live. The
  // board in front of a chef has to keep saying what the plate they are making
  // contains even if a manager edits the product mid-service, and it has to
  // keep saying it on a screen that has lost its network.
  //
  // Taken from the PLU the sender names. A till on the previous version sends
  // neither the allergens nor the PLU, and the column stays NULL -- which reads
  // as "nobody has said", not as "contains nothing".
  const plus = [
    ...new Set(lines.map((l) => Number(l.plu_id)).filter((p) => p > 0)),
  ];
  const allergensByPlu = new Map();
  if (plus.length) {
    const [rows] = await conn.query(
      'SELECT pluid, allergens FROM bo_products' +
        ' WHERE email = ? AND pluid IN (' + plus.map(() => '?').join(',') + ')',
      [ticket.office, ...plus]
    );
    for (const r of rows) allergensByPlu.set(r.pluid, r.allergens);
  }

  const ids = await lineIds(conn, ticket.id, lines);
  let seq = 0;
  for (const line of lines) {
    // What the sender said wins over what the catalogue says, because a till
    // that has already resolved a price-level or a variant knows something this
    // lookup does not. cleanAllergens drops anything that is not one of the
    // fourteen rather than refusing the ticket: a mis-typed code must never
    // stop food reaching a kitchen.
    const declared = line.allergens !== undefined && line.allergens !== null
      ? cleanAllergens(line.allergens)
      : allergensByPlu.get(Number(line.plu_id)) ?? null;

    await conn.execute(
      `INSERT INTO epos_kitchen_ticket_lines
         (id, ticket_id, seq, quantity, name, note, stations, is_modifier,
          allergens)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [
        ids[seq],
        ticket.id,
        seq++,
        Number(line.quantity) || 1,
        (off && !line.is_modifier ? said(String(line.name || '')) : String(line.name || '')).slice(0, 255),
        line.note ? String(line.note).slice(0, 500) : null,
        formatStations(line.stations),
        // A till on the previous version sends nothing here, and every one of
        // its lines is a dish in its own right -- which is the default.
        line.is_modifier ? 1 : 0,
        declared,
      ]
    );
  }

  for (const station of stations) {
    await conn.execute(
      `INSERT INTO epos_kitchen_ticket_stations (ticket_id, station, status)
       VALUES (?, ?, 'open')`,
      [ticket.id, station]
    );
  }

  return { duplicate: false, stations: [...stations] };
}

/**
 * Assemble tickets, their lines and their per-station progress.
 *
 * Three queries and a stitch rather than one join, because a join would repeat
 * every ticket header once per line per station and the board is re-fetched
 * every thirty seconds by every screen in the building.
 */
async function loadTickets(pool, ids) {
  if (ids.length === 0) return [];

  const holes = ids.map(() => '?').join(', ');

  const [tickets] = await pool.query(
    `SELECT id, order_id, ticket_no, kind, table_number, room_name, staff_name,
            covers, note, rushed, placed_at, created_at${sitesOk ? ', terminal, site_id' : ''}
       FROM epos_kitchen_tickets
      WHERE id IN (${holes})`,
    ids
  );

  const [lines] = await pool.query(
    `SELECT id, ticket_id, seq, quantity, name, note, stations, made_at,
            made_by, is_modifier, allergens
       FROM epos_kitchen_ticket_lines
      WHERE ticket_id IN (${holes})
      ORDER BY ticket_id, seq`,
    ids
  );

  const [states] = await pool.query(
    `SELECT ticket_id, station, status, done_at, done_by
       FROM epos_kitchen_ticket_stations
      WHERE ticket_id IN (${holes})`,
    ids
  );

  const linesByTicket = new Map();
  for (const line of lines) {
    if (!linesByTicket.has(line.ticket_id)) linesByTicket.set(line.ticket_id, []);
    linesByTicket.get(line.ticket_id).push({
      id: line.id,
      seq: line.seq,
      quantity: Number(line.quantity),
      name: line.name,
      note: line.note,
      // An answer about the line above it — "Rare", "Dash Coke" — rather than a
      // dish of its own. `seq` already puts it directly under its item.
      isModifier: line.is_modifier === 1,
      stations: parseStations(line.stations),
      // What is in it, as the catalogue said when the ticket was fired. An
      // empty list here means nobody has declared anything, not that the dish
      // is free of the fourteen — `allergensDeclared` is the one that says
      // which, and the board has to word itself from that, not from a count.
      allergens: readAllergens(line.allergens),
      allergensDeclared: line.allergens !== null && line.allergens !== undefined,
      // When this item was crossed off as made, and by whom. Null until it is.
      madeAt: line.made_at,
      madeBy: line.made_by,
    });
  }

  const statesByTicket = new Map();
  for (const state of states) {
    if (!statesByTicket.has(state.ticket_id)) {
      statesByTicket.set(state.ticket_id, []);
    }
    statesByTicket.get(state.ticket_id).push({
      station: state.station,
      status: state.status,
      doneAt: state.done_at,
      doneBy: state.done_by,
    });
  }

  return tickets.map((t) => ({
    id: t.id,
    orderId: t.order_id,
    ticketNo: t.ticket_no,
    kind: t.kind,
    tableNumber: t.table_number,
    roomName: t.room_name,
    staffName: t.staff_name,
    covers: t.covers,
    note: t.note,
    rushed: t.rushed === 1,
    placedAt: t.placed_at,
    // The till that fired it and that till's site, for a screen that cooks
    // for some of the venue's sites only. Null from a kiosk or an old till.
    terminal: t.terminal || null,
    siteId: t.site_id || null,
    lines: linesByTicket.get(t.id) || [],
    stations: statesByTicket.get(t.id) || [],
  }));
}

/**
 * The board for one office: everything still open, plus what has been completed
 * recently enough to still be recalled.
 *
 * `recallMinutes` is the screen's own recall window. Capped at a day: a screen
 * asking for a year of completed orders would drag the whole service history
 * across the wire every thirty seconds.
 */
async function loadBoard(pool, office, recallMinutes) {
  await ensureKitchenSites(pool);
  const minutes = Math.min(1440, Math.max(1, Number(recallMinutes) || 60));

  // One pass, grouped by ticket:
  //
  //   SUM(status <> 'done') > 0   still has work outstanding somewhere
  //   MAX(done_at) >= cutoff      finished, recently enough to still recall
  //
  // The second clause is `MAX` rather than "every station done": a ticket whose
  // grill is finished and whose fryer is not is caught by the first clause
  // anyway, and a screen watching only the grill needs to see it in its own
  // Completed tab. Deciding *whose* work is outstanding is the client's job —
  // it knows which stations it watches. See Ticket.completedAtFor.
  //
  // Driven off epos_kitchen_tickets with the office filter on the outside, so
  // it reads one venue's rows rather than grouping every venue's stations and
  // then discarding all but one.
  const [rows] = await pool.query(
    `SELECT t.id
       FROM epos_kitchen_tickets t
       JOIN epos_kitchen_ticket_stations s ON s.ticket_id = t.id
      WHERE t.office = ?
      GROUP BY t.id
     HAVING SUM(s.status <> 'done') > 0
         OR MAX(s.done_at) >= DATE_SUB(NOW(), INTERVAL ? MINUTE)
      ORDER BY t.rushed DESC, t.placed_at ASC`,
    [office, minutes]
  );

  // Housekeeping, at most once an hour per process and never awaited.
  purgeOldTickets(pool);

  const tickets = await loadTickets(pool, rows.map((r) => r.id));
  if (tickets.some((t) => t.terminal)) {
    const names = await goDeviceNames(pool, office);
    for (const t of tickets) if (names.of(t.terminal) !== t.terminal) t.terminalLabel = names.of(t.terminal);
  }

  // The ORDER BY above is lost to the IN () lookup, so it is restated here.
  const rank = new Map(rows.map((r, i) => [r.id, i]));
  tickets.sort((a, b) => rank.get(a.id) - rank.get(b.id));
  return tickets;
}

/**
 * Throw away tickets nobody can reach any more.
 *
 * Without this the table grows for the life of the installation: the board only
 * ever reads the last hour, so everything older is dead weight that still has
 * to be skipped by the index.
 *
 * A week, not a day, and not a night. A week is long enough that a support call
 * about "the kitchen never got Saturday's order" can still be answered from the
 * data, and short enough that a busy venue's table stays small. Nothing else
 * reads these rows — takings live in epos_orders, and are untouched by this.
 *
 * Fired lazily from the board fetch rather than on a timer, at most once an
 * hour per process. A cron entry would be one more thing to install on a
 * server; a delete that runs when somebody is already looking at the kitchen is
 * one fewer.
 */
const PURGE_EVERY_MS = 60 * 60 * 1000;
const PURGE_AFTER_DAYS = 7;
let lastPurge = 0;

function purgeOldTickets(pool) {
  const now = Date.now();
  if (now - lastPurge < PURGE_EVERY_MS) return;
  lastPurge = now;

  // Deliberately not awaited: this is housekeeping and a screen waiting on it
  // would be a screen waiting on a delete. The lines and station rows go with
  // it through ON DELETE CASCADE.
  pool
    .execute(
      `DELETE FROM epos_kitchen_tickets
        WHERE placed_at < DATE_SUB(NOW(), INTERVAL ? DAY)
        LIMIT 5000`,
      [PURGE_AFTER_DAYS]
    )
    .catch((e) => console.error('kitchen ticket purge failed', e));
}

/** What this venue calls each station, from the row the till already reads. */
async function stationNames(pool, office) {
  const [[row]] = await pool.query(
    `SELECT printer_name_kp1, printer_name_kp2, printer_name_kp3,
            printer_name_kp4, printer_name_kp5, printer_name_kp6
       FROM epos_till_settings WHERE office = ?`,
    [office]
  );
  if (!row) return {};
  const names = {};
  for (const station of KP_STATIONS) {
    const name = (row[`printer_name_${station}`] || '').trim();
    if (name) names[station] = name;
  }
  return names;
}

// ---------------------------------------------------------------------------
// White-label branding for the screen
// ---------------------------------------------------------------------------
//
// What a kitchen screen calls itself and what it shows on its start screen.
// Stored on the venue's existing `epos_branding` row in its own `kitchen_*`
// columns — see schema_kitchen_branding.sql for why they are separate from the
// receipt's name and logo rather than shared with them.
//
// Every field falls back rather than failing: an empty kitchen name becomes
// "Vesopa Kitchen", an empty logo becomes the venue's receipt logo and then the
// bundled mark. A venue that has never opened this page has no row at all, and
// gets the built-in look — which is the same look it has today.

/** The defaults, and the shape every read returns. */
const KITCHEN_BRANDING_DEFAULTS = {
  splashEnabled: true,
  splashMs: 1800,
  appName: '',
  tagline: '',
  logoUrl: null,
  splashBg: '',
  accent: '',
  showPoweredBy: true,
  tvSize: 'auto',
  zoom: 100,
  touch: true,
  tiles: [],
  note: '',
};

/** Kitchen widgets (2026-10-17), off by default. See the kitchen app's kitchen_tiles.dart. */
const KITCHEN_TILES = ['clock', 'open', 'late', 'oldest', 'average', 'allday', 'note'];

/** A list (or comma text) of tile ids, keeping only known ones, in order. */
function cleanTiles(value) {
  const list = Array.isArray(value) ? value : String(value || '').split(',');
  const want = new Set(list.map((t) => String(t).trim().toLowerCase()));
  return KITCHEN_TILES.filter((t) => want.has(t));
}

/**
 * How big the board is drawn, for screens that are TVs (2026-10-17).
 *
 * Meirion: "Can we put the option of zooming in or the possibility of making
 * the kitchen screen larger please" -- on a TV across the kitchen, and "the
 * problem mate not touch screen", so it is chosen here and on the till rather
 * than on the screen. The kitchen app turns a preset into a scale from the
 * panel's resolution, so a 55" 4K TV and a 55" HD TV come out the same size.
 */
const TV_SIZES = ['auto', 'monitor', 'tv32', 'tv43', 'tv55', 'tv65', 'tv75', 'tv100'];
const ZOOM_MIN = 50;
const ZOOM_MAX = 300;

/** A preset name, or [fallback] for anything else. */
function cleanTvSize(value, fallback = 'auto') {
  const v = String(value ?? '').trim().toLowerCase();
  return TV_SIZES.includes(v) ? v : fallback;
}

/** A zoom percentage within bounds, or [fallback]. */
function cleanZoom(value, fallback = 100) {
  if (value === null || value === undefined || value === '') return fallback;
  const n = Math.round(Number(value));
  return Number.isFinite(n) ? Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, n)) : fallback;
}

/** Touch on (1), off (0), or [fallback] when not given. */
function cleanTouch(value, fallback = 1) {
  if (value === null || value === undefined || value === '') return fallback;
  return value === false || value === 0 || value === '0' ? 0 : 1;
}

/**
 * How long the start screen may hold, in milliseconds.
 *
 * Clamped, and not merely validated. The person typing in this box is branding
 * a screen; the person who pays for a number they got wrong is a chef watching
 * a logo instead of an order. Zero is allowed and means "no hold" — the way to
 * turn the thing off entirely is the toggle beside it.
 */
const SPLASH_MS_MAX = 6000;

/** `#RRGGBB`, or '' — never anything else, because every screen parses it. */
function cleanHex(raw) {
  const hex = String(raw || '').trim();
  if (!hex) return '';
  const withHash = hex.startsWith('#') ? hex : `#${hex}`;
  return /^#[0-9a-fA-F]{6}$/.test(withHash) ? withHash.toLowerCase() : '';
}

/**
 * Read a venue's kitchen branding, with the receipt row as the fallback.
 *
 * **Never throws.** This is bundled into `/kitchen/login` and
 * `/kitchen/profile`, so anything that escapes here stops every screen in every
 * venue from signing in — over a logo. The specific way that happens is a
 * server deployed ahead of its migration: `deploy.sh` applies the schema before
 * restarting node, but a hand-rolled deploy, a rollback, or a migration that
 * failed quietly does not, and then these columns do not exist and the SELECT
 * is an ER_BAD_FIELD_ERROR.
 *
 * So a read that fails degrades to the built-in look, which is exactly what the
 * app does with an empty value anyway. The venue's screens carry on showing
 * orders, unbranded, until somebody applies the migration.
 */
async function kitchenBranding(pool, office) {
  let row;
  try {
    [[row]] = await pool.query(
      `SELECT venue_name, logo_url,
              kitchen_splash_enabled, kitchen_splash_ms, kitchen_app_name,
              kitchen_tagline, kitchen_logo_url, kitchen_splash_bg,
              kitchen_accent, kitchen_show_powered_by,
              kitchen_tv_size, kitchen_zoom_percent, kitchen_touch,
              kitchen_tiles, kitchen_note
         FROM epos_branding
        WHERE office = ?`,
      [office]
    );
  } catch (e) {
    console.error('kitchen branding unreadable, falling back to standard', e);
    return { ...KITCHEN_BRANDING_DEFAULTS };
  }
  if (!row) return { ...KITCHEN_BRANDING_DEFAULTS };

  return {
    splashEnabled: row.kitchen_splash_enabled !== 0,
    splashMs: Math.min(
      SPLASH_MS_MAX,
      Math.max(0, Number(row.kitchen_splash_ms ?? KITCHEN_BRANDING_DEFAULTS.splashMs))
    ),
    appName: String(row.kitchen_app_name || '').trim(),
    // The venue's trading name is a better second choice than nothing: a screen
    // showing a logo and "The Bell" is branded, and one showing a logo alone is
    // ambiguous in a group that runs four sites.
    tagline: String(row.kitchen_tagline || '').trim() ||
      String(row.venue_name || '').trim(),
    logoUrl:
      String(row.kitchen_logo_url || '').trim() ||
      String(row.logo_url || '').trim() ||
      null,
    splashBg: cleanHex(row.kitchen_splash_bg),
    accent: cleanHex(row.kitchen_accent),
    showPoweredBy: row.kitchen_show_powered_by !== 0,
    tvSize: cleanTvSize(row.kitchen_tv_size),
    zoom: cleanZoom(row.kitchen_zoom_percent),
    touch: row.kitchen_touch !== 0,
    tiles: cleanTiles(row.kitchen_tiles),
    note: String(row.kitchen_note || '').trim(),
  };
}

/**
 * The columns a write may set, and the only ones it may.
 *
 * A whitelist rather than a spread of req.body, because this row also carries
 * the receipt's layout and a caller that could name its own columns could
 * restyle every VAT receipt the venue prints from the kitchen's settings panel.
 */
function kitchenBrandingUpdate(body) {
  const patch = {};
  const has = (key) => body && Object.prototype.hasOwnProperty.call(body, key);

  if (has('splashEnabled')) {
    patch.kitchen_splash_enabled = body.splashEnabled ? 1 : 0;
  }
  if (has('splashMs')) {
    const ms = Number(body.splashMs);
    patch.kitchen_splash_ms = Number.isFinite(ms)
      ? Math.min(SPLASH_MS_MAX, Math.max(0, Math.round(ms)))
      : KITCHEN_BRANDING_DEFAULTS.splashMs;
  }
  if (has('appName')) {
    patch.kitchen_app_name = String(body.appName || '').trim().slice(0, 40);
  }
  if (has('tagline')) {
    patch.kitchen_tagline = String(body.tagline || '').trim().slice(0, 80);
  }
  if (has('logoUrl')) {
    const url = String(body.logoUrl || '').trim().slice(0, 255);
    // Only a path this server serves. A remote URL here would have every screen
    // in the venue fetching a third party's image on every launch, and would be
    // the one thing on a kitchen wall that a stranger could change.
    patch.kitchen_logo_url = /^\/uploads\/[A-Za-z0-9._-]+$/.test(url) ? url : null;
  }
  if (has('splashBg')) patch.kitchen_splash_bg = cleanHex(body.splashBg);
  if (has('accent')) patch.kitchen_accent = cleanHex(body.accent);
  if (has('showPoweredBy')) {
    patch.kitchen_show_powered_by = body.showPoweredBy ? 1 : 0;
  }
  if (has('tvSize')) patch.kitchen_tv_size = cleanTvSize(body.tvSize);
  if (has('zoom')) patch.kitchen_zoom_percent = cleanZoom(body.zoom);
  if (has('touch')) patch.kitchen_touch = cleanTouch(body.touch);
  if (has('tiles')) patch.kitchen_tiles = cleanTiles(body.tiles).join(',');
  if (has('note')) patch.kitchen_note = String(body.note || '').trim().slice(0, 160);
  return patch;
}

/**
 * Apply a branding patch, creating the venue's row if it has none.
 *
 * `INSERT … ON DUPLICATE KEY UPDATE` rather than a read-modify-write: two
 * screens saving at once is not a race worth losing a logo to, and a venue that
 * has never opened the receipt designer has no row for an UPDATE to find.
 */
async function saveKitchenBranding(pool, office, patch) {
  if (!Object.keys(patch).length) return;
  const cols = Object.keys(patch);
  await pool.execute(
    `INSERT INTO epos_branding (office, ${cols.map((c) => `\`${c}\``).join(', ')})
     VALUES (?${', ?'.repeat(cols.length)})
     ON DUPLICATE KEY UPDATE
       ${cols.map((c) => `\`${c}\` = VALUES(\`${c}\`)`).join(', ')}`,
    [office, ...cols.map((c) => patch[c])]
  );
}


// ---------------------------------------------------------------------------
// The back office
// ---------------------------------------------------------------------------

/** Set a screen's sites. Every site when [list] is empty. */
async function saveScreenSites(pool, office, id, list) {
  if (!sitesOk) return;
  await pool.execute(
    'UPDATE epos_kitchen_screens SET site_ids = ? WHERE id = ? AND office = ?',
    [formatSites(list), id, office]);
}

/** Rename a screen; refuses an empty name or one another screen has. */
async function renameScreen(pool, office, id, raw) {
  const name = String(raw || '').trim().slice(0, 80);
  if (!name) return { status: 400, error: 'The kitchen needs a name.' };
  const [[clash]] = await pool.query(
    'SELECT id FROM epos_kitchen_screens WHERE office = ? AND name = ? AND id <> ?', [office, name, id]);
  if (clash) return { status: 409, error: `This venue already has a kitchen called "${name}".` };
  await pool.execute('UPDATE epos_kitchen_screens SET name = ? WHERE id = ? AND office = ?', [name, id, office]);
  return { name };
}

/**
 * A new named screen from a till or a kitchen device: a name, and optionally
 * its stations and sites. The rest takes the venue's defaults.
 */
async function createScreen(pool, office, body) {
  await ensureKitchenSites(pool);
  const name = String(body.name || '').trim().slice(0, 80);
  if (!name) return { status: 400, error: 'The kitchen needs a name.' };
  const [[clash]] = await pool.query(
    'SELECT id FROM epos_kitchen_screens WHERE office = ? AND name = ?', [office, name]);
  if (clash) return { status: 409, error: `This venue already has a kitchen called "${name}".` };
  const [result] = await pool.execute(
    'INSERT INTO epos_kitchen_screens (office, name, stations) VALUES (?, ?, ?)',
    [office, name, formatStations(body.stations)]);
  const id = result.insertId;
  if (body.sites) await saveScreenSites(pool, office, id, body.sites);
  return { id };
}

function kitchenRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);

  /** The tenant key: the office's contact email, as every other route uses. */
  async function tenantEmail(req) {
    if (req.user.officeId) {
      const [[office]] = await pool.query(
        'SELECT contact_email FROM offices WHERE id = ?',
        [req.user.officeId]
      );
      if (office) return office.contact_email;
    }
    return req.user.email;
  }

  // ---- Logins -------------------------------------------------------------

  router.get('/kitchen/users', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const [rows] = await pool.query(
        `SELECT id, username, display_name, active, last_seen_at, created_at
           FROM epos_kitchen_users
          WHERE office = ?
          ORDER BY username`,
        [office]
      );
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  /**
   * Whether a username is usable.
   *
   * Lower case, no spaces, and short. This is typed on glass with a finger, by
   * somebody wearing gloves, so every character it does not need is a character
   * that will be got wrong at six o'clock on a Saturday.
   */
  function validUsername(raw) {
    const name = String(raw || '').trim().toLowerCase();
    if (name.length < 2) return null;
    if (name.length > 60) return null;
    // `@` and `+` are allowed because venues do use an email address as the
    // login for the screen in the office — it is the one string everybody
    // there already knows. Still no spaces and no upper case: this is typed
    // one character at a time on glass, and a capital costs a shift tap.
    if (!/^[a-z0-9._+@-]+$/.test(name)) return null;
    return name;
  }

  router.post('/kitchen/users', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const username = validUsername(req.body?.username);
      const password = String(req.body?.password || '');

      if (!username) {
        return res.status(400).json({
          error:
            'A username of two or more characters, using letters, numbers, ' +
            'dots, dashes, underscores, + or @. It gets typed on a screen ' +
            'with a finger, so keep it short.',
        });
      }
      // Four, not eight. This is a shared login for a screen in a locked
      // kitchen that can read what has been ordered for dinner, and a
      // twelve-character password on an on-screen keyboard is a password
      // written on the wall beside the screen.
      if (password.length < 4) {
        return res.status(400).json({
          error: 'The password needs to be at least 4 characters.',
        });
      }

      const [[existing]] = await pool.query(
        'SELECT id FROM epos_kitchen_users WHERE office = ? AND username = ?',
        [office, username]
      );
      if (existing) {
        return res.status(409).json({
          error: `This venue already has a kitchen login called "${username}".`,
        });
      }

      const hash = await bcrypt.hash(password, 12);
      const [result] = await pool.execute(
        `INSERT INTO epos_kitchen_users
           (office, username, password, display_name, active)
         VALUES (?, ?, ?, ?, ?)`,
        [
          office,
          username,
          hash,
          String(req.body?.display_name || '').trim().slice(0, 120) || null,
          req.body?.active === false ? 0 : 1,
        ]
      );

      res.status(201).json({ id: result.insertId, username });
    } catch (e) {
      next(e);
    }
  });

  router.put('/kitchen/users/:id', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const [[user]] = await pool.query(
        'SELECT id FROM epos_kitchen_users WHERE id = ? AND office = ?',
        [req.params.id, office]
      );
      if (!user) return res.status(404).json({ error: 'No such kitchen login' });

      const sets = [];
      const params = [];

      if (Object.prototype.hasOwnProperty.call(req.body, 'display_name')) {
        sets.push('display_name = ?');
        params.push(
          String(req.body.display_name || '').trim().slice(0, 120) || null
        );
      }
      if (Object.prototype.hasOwnProperty.call(req.body, 'active')) {
        sets.push('active = ?');
        params.push(req.body.active ? 1 : 0);
      }
      // Only when one was actually typed. An empty box means "leave it alone",
      // not "set the password to nothing" — otherwise renaming a login would
      // silently unlock it.
      if (req.body?.password) {
        if (String(req.body.password).length < 4) {
          return res.status(400).json({
            error: 'The password needs to be at least 4 characters.',
          });
        }
        sets.push('password = ?');
        params.push(await bcrypt.hash(String(req.body.password), 12));
      }

      if (sets.length === 0) return res.json({ ok: true });

      params.push(req.params.id);
      await pool.execute(
        `UPDATE epos_kitchen_users SET ${sets.join(', ')} WHERE id = ?`,
        params
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/kitchen/users/:id', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      await pool.execute(
        'DELETE FROM epos_kitchen_users WHERE id = ? AND office = ?',
        [req.params.id, office]
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- Screens ------------------------------------------------------------

  /**
   * Clamp a screen's thresholds so a board cannot be configured into
   * uselessness.
   *
   * Amber has to arrive before red, and both have to arrive after the food has
   * had a chance to be cooked — a board that is entirely red is a board with no
   * information on it.
   */
  function thresholds(body, current) {
    const warn = Math.min(
      3600,
      Math.max(60, Number(body?.warn_seconds ?? current?.warn_seconds ?? 480))
    );
    const late = Math.min(
      7200,
      Math.max(
        warn + 60,
        Number(body?.late_seconds ?? current?.late_seconds ?? 900)
      )
    );
    return { warn, late };
  }

  router.get('/kitchen/screens', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const [rows] = await pool.query(
        `SELECT id, name, stations, columns_count, tv_size, zoom_percent, touch,
                warn_seconds, late_seconds,
                recall_minutes, sound, sort_order${sitesOk ? ', site_ids' : ''}
           FROM epos_kitchen_screens
          WHERE office = ?
          ORDER BY sort_order, name`,
        [office]
      );
      res.json(rows.map((r) => screenOut(r)));
    } catch (e) {
      next(e);
    }
  });

  async function writeScreen(req, res, id) {
    await ensureKitchenSites(pool);
    // Whether this is a create, decided *before* `id` is reassigned by the
    // insert below. Reading it off `id` afterwards made every create answer
    // 200: by the time the status was chosen, the new row's id was sitting in
    // the variable that was supposed to mean "there was already a row".
    const creating = !id;
    const office = await tenantEmail(req);
    const name = String(req.body?.name || '').trim().slice(0, 80);
    if (!name) return res.status(400).json({ error: 'The screen needs a name.' });

    let current = null;
    if (id) {
      const [[row]] = await pool.query(
        'SELECT * FROM epos_kitchen_screens WHERE id = ? AND office = ?',
        [id, office]
      );
      if (!row) return res.status(404).json({ error: 'No such screen' });
      current = row;
    }

    const { warn, late } = thresholds(req.body, current);
    // The screen's own size and touch, or NULL for the venue's. Left as they
    // were when the form that saved did not send them (an older page).
    const sent = (key) => req.body && Object.prototype.hasOwnProperty.call(req.body, key);
    const tvSize = sent('tv_size')
      ? cleanTvSize(req.body.tv_size, null)
      : (current ? current.tv_size : null);
    const zoom = sent('zoom_percent')
      ? cleanZoom(req.body.zoom_percent, null)
      : (current ? current.zoom_percent : null);
    const touch = sent('touch')
      ? cleanTouch(req.body.touch, null)
      : (current ? current.touch : null);
    const values = [
      name,
      formatStations(req.body?.stations),
      Math.min(6, Math.max(0, Number(req.body?.columns_count) || 0)),
      warn,
      late,
      Math.min(1440, Math.max(5, Number(req.body?.recall_minutes) || 60)),
      req.body?.sound === false ? 0 : 1,
      Number(req.body?.sort_order) || 0,
      tvSize,
      zoom,
      touch,
    ];

    if (id) {
      await pool.execute(
        `UPDATE epos_kitchen_screens
            SET name = ?, stations = ?, columns_count = ?, warn_seconds = ?,
                late_seconds = ?, recall_minutes = ?, sound = ?, sort_order = ?,
                tv_size = ?, zoom_percent = ?, touch = ?
          WHERE id = ? AND office = ?`,
        [...values, id, office]
      );
    } else {
      const [[clash]] = await pool.query(
        'SELECT id FROM epos_kitchen_screens WHERE office = ? AND name = ?',
        [office, name]
      );
      if (clash) {
        return res
          .status(409)
          .json({ error: `This venue already has a screen called "${name}".` });
      }
      const [result] = await pool.execute(
        `INSERT INTO epos_kitchen_screens
           (office, name, stations, columns_count, warn_seconds, late_seconds,
            recall_minutes, sound, sort_order, tv_size, zoom_percent, touch)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        [office, ...values]
      );
      id = result.insertId;
    }

    // Its sites, when the form sent them: every site when none are ticked.
    if (sent('sites')) await saveScreenSites(pool, office, id, req.body.sites);

    // Every screen in the venue re-reads its profile. A manager who widens the
    // grill board should see it widen on the wall, not at the next restart.
    broadcast({ type: 'kitchen.screens', office }, { office });
    res.status(creating ? 201 : 200).json({ id });
  }

  router.post('/kitchen/screens', auth, (req, res, next) =>
    writeScreen(req, res, null).catch(next)
  );

  router.put('/kitchen/screens/:id', auth, (req, res, next) =>
    writeScreen(req, res, Number(req.params.id)).catch(next)
  );

  router.delete('/kitchen/screens/:id', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      await pool.execute(
        'DELETE FROM epos_kitchen_screens WHERE id = ? AND office = ?',
        [req.params.id, office]
      );
      broadcast({ type: 'kitchen.screens', office }, { office });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- Branding -----------------------------------------------------------
  //
  // What the screens in this venue call themselves, and what their start screen
  // shows. Venue-wide, like the station names and for the same reason: "the
  // kitchen screen" should mean one thing across a site, and a manager should be
  // able to restyle it without climbing onto a stool with a keyboard.
  //
  // The kitchen app can write these too, over its own token — see
  // kitchenAppRoutes below. That is a deliberate second door and it is narrower:
  // it costs the screen's own password to open. A back-office session is already
  // the venue's credential, so here it does not.

  router.get('/kitchen/branding', auth, async (req, res, next) => {
    try {
      res.json(await kitchenBranding(pool, await tenantEmail(req)));
    } catch (e) {
      next(e);
    }
  });

  router.put('/kitchen/branding', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      await saveKitchenBranding(pool, office, kitchenBrandingUpdate(req.body));
      const branding = await kitchenBranding(pool, office);
      // Screens cache this, so tell them it has moved rather than leaving it to
      // the next reconnect: a manager who has just changed the logo is standing
      // in front of the wall waiting to see it.
      broadcast({ type: 'kitchen.branding', office, branding }, { office });
      res.json(branding);
    } catch (e) {
      next(e);
    }
  });

  // ---- The board, for a manager watching from the office ------------------
  //
  // `/kitchen/monitor`, not `/kitchen/board`, and the difference is load-bearing:
  // both routers are mounted under /api, this one first, so a shared path would
  // put `requireAuth` in front of every screen's board fetch — and requireAuth
  // refuses a kitchen token, ends the request, and never falls through to the
  // router that would have served it. Every screen in every venue would have
  // gone blank.

  /**
   * How many products point at each station.
   *
   * The Kitchen screens page is otherwise six toggles with nothing to tell a
   * manager which of them matter. A venue rang up saying orders were not
   * reaching the screens, and the answer was that every one of their products
   * routed to DRINKS while DRINKS was still set to Printer — visible in ten
   * seconds with this next to the toggle, and not visible at all without it.
   *
   * Counted over `printer_routes`, the comma-separated column the product
   * editor writes, so a dish on the grill *and* the pass counts for both.
   */
  router.get('/kitchen/routing', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const [rows] = await pool.query(
        `SELECT printer_routes FROM bo_products
          WHERE email = ? AND printer_routes IS NOT NULL
            AND printer_routes <> ''`,
        [office]
      );

      const counts = Object.fromEntries(KP_STATIONS.map((s) => [s, 0]));
      for (const row of rows) {
        for (const station of parseStations(row.printer_routes)) {
          counts[station] += 1;
        }
      }

      const [[total]] = await pool.query(
        'SELECT COUNT(*) n FROM bo_products WHERE email = ?',
        [office]
      );
      res.json({ counts, products: total.n, routed: rows.length });
    } catch (e) {
      next(e);
    }
  });

  router.get('/kitchen/monitor', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      res.json({
        serverTime: new Date().toISOString(),
        stationNames: await stationNames(pool, office),
        tickets: await loadBoard(pool, office, req.query.minutes || 60),
      });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

// ---------------------------------------------------------------------------
// The screens themselves
// ---------------------------------------------------------------------------

function kitchenAppRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const kitchen = requireKitchen(secret);

  /**
   * Everything a screen needs to draw itself, in one response.
   *
   * Bundled rather than left as four fetches because a kitchen screen makes
   * this call on every launch and every reconnect, and a wall-mounted machine
   * on a venue's wifi is exactly where four sequential round trips turn into a
   * visible pause.
   */
  async function profile(office) {
    await ensureKitchenSites(pool);
    const place = await venueSites(pool, office);
    const [[venue]] = await pool.query(
      'SELECT name, status FROM offices WHERE contact_email = ?',
      [office]
    );
    const [screens] = await pool.query(
      `SELECT id, name, stations, columns_count, tv_size, zoom_percent, touch,
                warn_seconds, late_seconds,
              recall_minutes, sound, sort_order${sitesOk ? ', site_ids' : ''}
         FROM epos_kitchen_screens
        WHERE office = ?
        ORDER BY sort_order, name`,
      [office]
    );
    return {
      office,
      officeName: venue?.name || null,
      stationNames: await stationNames(pool, office),
      // Sent on every sign-in and every reconnect, and cached by the screen, so
      // the start screen is branded on a cold boot with no network. A logo that
      // needs the server to be up is a logo nobody sees on the one morning the
      // line is down.
      branding: await kitchenBranding(pool, office),
      screens: screens.map((s) => screenOut(s, place.tillSites)),
      // The venue's sites, for naming them on the board and choosing them.
      sites: place.sites,
      tills: place.tills,
    };
  }

  router.post('/kitchen/login', async (req, res, next) => {
    try {
      // Email and password, like the till (2026-10-17): no venue to type. The
      // venue comes from whichever account the email belongs to.
      if (!String(req.body?.office || '').trim() && req.body?.email) {
        return await loginByEmail(req, res);
      }
      const username = String(req.body?.username || '').trim().toLowerCase();
      const password = String(req.body?.password || '');
      const office = String(req.body?.office || '').trim();

      if (!username || !password || !office) {
        return res.status(400).json({
          error: 'The venue, a username and a password are all required.',
        });
      }

      const [[user]] = await pool.query(
        `SELECT id, username, password, display_name, active
           FROM epos_kitchen_users
          WHERE office = ? AND username = ?`,
        [office, username]
      );

      // Deliberately vague, and deliberately the same message for a missing
      // user and a wrong password: saying which half was wrong tells whoever is
      // standing at the screen which logins exist.
      const wrong = { error: 'That username or password is not right.' };
      if (!user) return res.status(401).json(wrong);
      if (!(await bcrypt.compare(password, user.password || ''))) {
        return res.status(401).json(wrong);
      }
      if (!user.active) {
        return res
          .status(403)
          .json({ error: 'This kitchen login has been turned off.' });
      }

      const [[venue]] = await pool.query(
        'SELECT status FROM offices WHERE contact_email = ?',
        [office]
      );
      // A paused office's screens go dark with its tills. A kitchen still
      // cooking for a business that has been suspended is the suspension not
      // meaning anything.
      if (venue && venue.status !== 'active') {
        return res.status(402).json({
          error: `This office is ${venue.status}. Contact Vesopa support.`,
        });
      }

      await pool.execute(
        'UPDATE epos_kitchen_users SET last_seen_at = NOW() WHERE id = ?',
        [user.id]
      );

      // A kitchen licence seat. Until now only tills were counted, so a venue
      // paying for one screen could run six. Refused rather than evicted: a
      // screen that vanished would take the orders being cooked with it.
      const clampText = (v, n) => (v == null ? null : String(v).trim().slice(0, n) || null);
      try {
        await licences.signInDevice(pool, {
          office,
          kind: 'kitchen',
          deviceId: clampText(req.body?.device_id, 64),
          deviceName: clampText(req.body?.device_name, 120),
          fingerprint: clampText(req.body?.device_fingerprint, 64),
          licenceKey: clampText(req.body?.licence_key, 64),
          by: user.username,
        });
      } catch (e) {
        if (e.name === 'SeatLimitError') {
          return res.status(409).json({
            error: e.message,
            licences: e.limit,
            seats: (e.seats || []).map((x) => ({ name: x.device_name })),
          });
        }
        if (e.licenceKey) return res.status(403).json({ error: e.message, licence_key: true });
        throw e;
      }

      res.json({
        token: jwt.sign(
          {
            scope: 'kitchen',
            office,
            user: user.username,
            name: user.display_name || user.username,
          },
          secret,
          { expiresIn: KITCHEN_TOKEN_TTL }
        ),
        user: {
          username: user.username,
          name: user.display_name || user.username,
        },
        ...(await profile(office)),
      });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Sign a screen in with an email and a password.
   *
   * The venue's back office account first (the same check the till makes),
   * then a kitchen login whose username is that email. Either way the venue is
   * the account's, so nobody has to know the office's contact address.
   */
  async function loginByEmail(req, res) {
    const email = String(req.body?.email || '').trim().toLowerCase();
    const password = String(req.body?.password || '');
    if (!email || !password) {
      return res.status(400).json({ error: 'Your email and password are both required.' });
    }
    const wrong = { error: 'That email or password is not right.' };

    let office = null;
    let who = null;
    try {
      const account = await verifyPassword(pool, email, password);
      if (account && account.officeEmail) {
        office = account.officeEmail;
        who = { username: account.email, name: account.name || account.email };
      }
    } catch (e) {
      if (e instanceof AccessDeniedError) return res.status(403).json({ error: e.message });
      throw e;
    }

    if (!office) {
      const [users] = await pool.query(
        `SELECT id, office, username, password, display_name, active
           FROM epos_kitchen_users WHERE username = ?`,
        [email]
      );
      const matches = [];
      for (const u of users) {
        if (await bcrypt.compare(password, u.password || '')) matches.push(u);
      }
      if (matches.length > 1) {
        return res.status(409).json({ error: 'That login is used at more than one venue. Ask the office to give this screen its own.' });
      }
      const user = matches[0];
      if (!user) return res.status(401).json(wrong);
      if (!user.active) return res.status(403).json({ error: 'This kitchen login has been turned off.' });
      office = user.office;
      who = { username: user.username, name: user.display_name || user.username };
      await pool.execute('UPDATE epos_kitchen_users SET last_seen_at = NOW() WHERE id = ?', [user.id]);
    }

    const [[venue]] = await pool.query('SELECT status FROM offices WHERE contact_email = ?', [office]);
    if (venue && venue.status !== 'active') {
      return res.status(402).json({ error: `This office is ${venue.status}. Contact Vesopa support.` });
    }

    const clampText = (v, n) => (v == null ? null : String(v).trim().slice(0, n) || null);
    try {
      await licences.signInDevice(pool, {
        office,
        kind: 'kitchen',
        deviceId: clampText(req.body?.device_id, 64),
        deviceName: clampText(req.body?.device_name, 120),
        fingerprint: clampText(req.body?.device_fingerprint, 64),
        licenceKey: clampText(req.body?.licence_key, 64),
        by: who.username,
      });
    } catch (e) {
      if (e.name === 'SeatLimitError') {
        return res.status(409).json({
          error: e.message,
          licences: e.limit,
          seats: (e.seats || []).map((x) => ({ name: x.device_name })),
        });
      }
      if (e.licenceKey) return res.status(403).json({ error: e.message, licence_key: true });
      throw e;
    }

    return res.json({
      token: jwt.sign(
        { scope: 'kitchen', office, user: who.username, name: who.name },
        secret,
        { expiresIn: KITCHEN_TOKEN_TTL }
      ),
      user: who,
      ...(await profile(office)),
    });
  }

  /** Re-read the venue's screens and station names without signing in again. */
  router.get('/kitchen/profile', kitchen, async (req, res, next) => {
    try {
      res.json({
        user: { username: req.kitchen.user, name: req.kitchen.name },
        ...(await profile(req.office)),
      });
    } catch (e) {
      next(e);
    }
  });


  /**
   * Check the password of the login this screen is already signed in as.
   *
   * Two callers, one question. Signing a screen out asks for it, because the
   * button sits on a header a chef leans against and the cost of a mis-tap is a
   * board that stops showing orders until somebody who knows the venue's
   * credentials walks in. Editing the venue's branding asks for it because that
   * is a venue-wide change being made from a shared panel on a wall.
   *
   * Deliberately *not* a second login: it does not issue a token and it cannot
   * be used to become a different user. It answers "is the person at this
   * screen the person who set it up?" and nothing else.
   *
   * Rate limiting is the bcrypt round cost and the fact that the caller already
   * holds a valid kitchen token — this route tells an attacker who has one
   * nothing they could not learn from /kitchen/login, which needs no token.
   */
  async function passwordMatches(office, username, password) {
    if (!password) return false;
    const [[user]] = await pool.query(
      `SELECT password, active FROM epos_kitchen_users
        WHERE office = ? AND username = ?`,
      [office, username]
    );
    if (!user || !user.active) return false;
    return bcrypt.compare(password, user.password || '');
  }

  /**
   * 200 either way, with the answer in the body.
   *
   * A wrong password is not an authorisation failure of *this request* — the
   * request carried a good token and is entitled to an answer. Saying 401 would
   * make it indistinguishable from the token having expired, and the screen
   * would tell somebody their password was wrong when what actually happened is
   * that it needs signing in again. Those two send a chef to two different
   * places at six o'clock on a Saturday.
   */
  router.post('/kitchen/verify', kitchen, async (req, res, next) => {
    try {
      /*
       * A screen commissioned with a Vesopa account has no typed password to
       * re-enter, and this route exists to stop a passer-by in a kitchen
       * rebranding a display.
       *
       * Said plainly rather than answered with "that is not the password for
       * this screen", which would be true and useless: there is no password
       * for this screen, and the person reading it would try three more times.
       * Branding is a venue-wide setting and the back office is where every
       * other one of them already lives.
       */
      if (req.kitchen && req.kitchen.via === 'vesopa') {
        return res.status(403).json({
          error: 'This screen was set up with a Vesopa account, so it has no '
            + 'screen password. Change the branding in the back office under '
            + 'Kitchen screens.',
        });
      }

      const ok = await passwordMatches(
        req.office,
        req.kitchen.user,
        String(req.body?.password || '')
      );
      res.json({ ok });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Restyle the venue's screens from one of them.
   *
   * The same fields the back office edits, behind the screen's own password.
   * Venue-wide, so it is broadcast: a venue with a grill board and a fryer board
   * should not end up with two different logos because somebody changed one.
   *
   * The logo itself is not settable here — only the back office uploads images.
   * A kiosk in full screen with no keyboard is a poor place to browse a
   * filesystem, and it keeps the one route that writes files behind a session.
   *
   * `/kitchen/profile/branding`, and *not* `/kitchen/branding`, for the same
   * load-bearing reason `/kitchen/monitor` is not `/kitchen/board`: both routers
   * are mounted under /api with the back office's first, so a shared path would
   * put `requireAuth` in front of this handler — and requireAuth refuses a
   * kitchen token, ends the request, and never falls through to the router that
   * would have served it. Every screen's save would have failed with 401 while
   * the back office's worked, which is the sort of bug that gets diagnosed in a
   * kitchen at service.
   */
  router.put('/kitchen/profile/branding', kitchen, async (req, res, next) => {
    try {
      const ok = await passwordMatches(
        req.office,
        req.kitchen.user,
        String(req.body?.password || '')
      );
      // 403, not 401, and for the same reason /kitchen/verify answers 200: the
      // token is fine and the screen must not be told to sign in again over a
      // mistyped password.
      if (!ok) {
        return res
          .status(403)
          .json({ error: 'That is not the password for this screen.' });
      }

      const patch = kitchenBrandingUpdate(req.body);
      delete patch.kitchen_logo_url;

      await saveKitchenBranding(pool, req.office, patch);
      const branding = await kitchenBranding(pool, req.office);
      broadcast(
        { type: 'kitchen.branding', office: req.office, branding },
        { office: req.office }
      );
      res.json(branding);
    } catch (e) {
      next(e);
    }
  });

  /**
   * Name this kitchen and choose the sites it cooks for, from the screen
   * itself (2026-11-04: "kitchen can be named as well with the device").
   *
   * A screen set up with an account (Vesopa Go, or Continue with Vesopa) asks
   * for the manager's PIN on the device first; one signed in with a kitchen
   * login gives that login's password here, as branding does.
   */
  async function mayEditScreens(req) {
    if (req.kitchen && (req.kitchen.via === 'go' || req.kitchen.via === 'vesopa')) return true;
    return passwordMatches(req.office, req.kitchen.user, String(req.body?.password || ''));
  }

  router.post('/kitchen/profile/screens', kitchen, async (req, res, next) => {
    try {
      if (!(await mayEditScreens(req))) {
        return res.status(403).json({ error: 'That is not the password for this screen.' });
      }
      const made = await createScreen(pool, req.office, req.body || {});
      if (made.error) return res.status(made.status).json({ error: made.error });
      broadcast({ type: 'kitchen.screens', office: req.office }, { office: req.office });
      res.status(201).json({ id: made.id, ...(await profile(req.office)) });
    } catch (e) {
      next(e);
    }
  });

  router.put('/kitchen/profile/screens/:id', kitchen, async (req, res, next) => {
    try {
      if (!(await mayEditScreens(req))) {
        return res.status(403).json({ error: 'That is not the password for this screen.' });
      }
      const id = Number(req.params.id);
      const [[row]] = await pool.query(
        'SELECT id FROM epos_kitchen_screens WHERE id = ? AND office = ?', [id, req.office]);
      if (!row) return res.status(404).json({ error: 'No such kitchen.' });
      const body = req.body || {};
      if ('name' in body) {
        const renamed = await renameScreen(pool, req.office, id, body.name);
        if (renamed.error) return res.status(renamed.status).json({ error: renamed.error });
      }
      if ('stations' in body) {
        await pool.execute('UPDATE epos_kitchen_screens SET stations = ? WHERE id = ? AND office = ?',
          [formatStations(body.stations), id, req.office]);
      }
      if ('sites' in body) {
        await ensureKitchenSites(pool);
        await saveScreenSites(pool, req.office, id, body.sites);
      }
      broadcast({ type: 'kitchen.screens', office: req.office }, { office: req.office });
      res.json({ id, ...(await profile(req.office)) });
    } catch (e) {
      next(e);
    }
  });

  router.get('/kitchen/board', kitchen, async (req, res, next) => {
    try {
      res.json({
        serverTime: new Date().toISOString(),
        stationNames: await stationNames(pool, req.office),
        tickets: await loadBoard(pool, req.office, req.query.minutes || 60),
      });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Mark stations done.
   *
   * The screen sends the stations *it* watches, so bumping on the grill closes
   * the grill and leaves the fryer alone. Omitting them closes the lot, which
   * is what a single-screen kitchen means by the tick.
   *
   * A state assignment rather than a counter, so a request retried over a flaky
   * link cannot half-finish an order: pressing the tick twice is pressing it
   * once.
   */
  router.post('/kitchen/tickets/:id/bump', kitchen, async (req, res, next) => {
    try {
      const wanted = parseStations(req.body?.stations);
      const [[ticket]] = await pool.query(
        'SELECT id FROM epos_kitchen_tickets WHERE id = ? AND office = ?',
        [req.params.id, req.office]
      );
      if (!ticket) return res.status(404).json({ error: 'No such ticket' });

      const by = String(req.kitchen.name || req.kitchen.user || '').slice(0, 120);

      if (wanted.length) {
        const holes = wanted.map(() => '?').join(', ');
        await pool.execute(
          `UPDATE epos_kitchen_ticket_stations
              SET status = 'done', done_at = NOW(), done_by = ?
            WHERE ticket_id = ? AND station IN (${holes}) AND status <> 'done'`,
          [by, req.params.id, ...wanted]
        );
      } else {
        await pool.execute(
          `UPDATE epos_kitchen_ticket_stations
              SET status = 'done', done_at = NOW(), done_by = ?
            WHERE ticket_id = ? AND status <> 'done'`,
          [by, req.params.id]
        );
      }

      broadcast(
        { type: 'kitchen.ticket', id: req.params.id, office: req.office },
        { office: req.office }
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Cross one item off a ticket, or put it back.
   *
   * The unit a chef actually works in. Station progress decides which tab a
   * card sits in; this decides what is left to cook on the card in front of
   * them, so a long ticket does not have to be held in someone's head until
   * every item is ready.
   *
   * Persisted rather than kept on the screen because the board re-fetches on a
   * timer: local-only ticks would vanish under the chef mid-service, which
   * looks exactly like the screen losing the order. It also means two screens
   * watching the same station agree about what has been made.
   *
   * A state assignment, like bumping, so a double tap on a steamed-up screen is
   * one tap.
   */
  router.post(
    '/kitchen/tickets/:id/lines/:lineId',
    kitchen,
    async (req, res, next) => {
      try {
        const made = req.body?.made !== false;

        // Joined to the ticket so a screen cannot reach another venue's line by
        // guessing an id — the office filter has to be on the ticket, which is
        // where it lives.
        const [[line]] = await pool.query(
          `SELECT l.id
             FROM epos_kitchen_ticket_lines l
             JOIN epos_kitchen_tickets t ON t.id = l.ticket_id
            WHERE l.id = ? AND l.ticket_id = ? AND t.office = ?`,
          [req.params.lineId, req.params.id, req.office]
        );
        if (!line) return res.status(404).json({ error: 'No such item' });

        const by = String(req.kitchen.name || req.kitchen.user || '').slice(0, 120);

        await pool.execute(
          made
            ? `UPDATE epos_kitchen_ticket_lines
                  SET made_at = NOW(), made_by = ?
                WHERE id = ? AND made_at IS NULL`
            : `UPDATE epos_kitchen_ticket_lines
                  SET made_at = NULL, made_by = NULL
                WHERE id = ?`,
          made ? [by, req.params.lineId] : [req.params.lineId]
        );

        broadcast(
          { type: 'kitchen.ticket', id: req.params.id, office: req.office },
          { office: req.office }
        );
        res.json({ ok: true });
      } catch (e) {
        next(e);
      }
    }
  );

  /** Put it back on the board. Every station, whichever screen asked. */
  router.post('/kitchen/tickets/:id/recall', kitchen, async (req, res, next) => {
    try {
      const [[ticket]] = await pool.query(
        'SELECT id FROM epos_kitchen_tickets WHERE id = ? AND office = ?',
        [req.params.id, req.office]
      );
      if (!ticket) return res.status(404).json({ error: 'No such ticket' });

      await pool.execute(
        `UPDATE epos_kitchen_ticket_stations
            SET status = 'open', done_at = NULL, done_by = NULL
          WHERE ticket_id = ?`,
        [req.params.id]
      );

      // The items go back too. Recall means "that went out wrong", and a ticket
      // that returns to the board with every line already crossed off tells the
      // kitchen there is nothing to do — which is the opposite of what pressing
      // it meant.
      await pool.execute(
        `UPDATE epos_kitchen_ticket_lines
            SET made_at = NULL, made_by = NULL
          WHERE ticket_id = ?`,
        [req.params.id]
      );

      broadcast(
        { type: 'kitchen.ticket', id: req.params.id, office: req.office },
        { office: req.office }
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** Front of the board, regardless of age. The kitchen's own priority call. */
  router.post('/kitchen/tickets/:id/rush', kitchen, async (req, res, next) => {
    try {
      const [result] = await pool.execute(
        'UPDATE epos_kitchen_tickets SET rushed = ? WHERE id = ? AND office = ?',
        [req.body?.rushed === false ? 0 : 1, req.params.id, req.office]
      );
      if (!result.affectedRows) {
        return res.status(404).json({ error: 'No such ticket' });
      }
      broadcast(
        { type: 'kitchen.ticket', id: req.params.id, office: req.office },
        { office: req.office }
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

// ---------------------------------------------------------------------------
// The tills
// ---------------------------------------------------------------------------

function tillKitchenRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const terminal = requireTerminal(secret);
  // Tickets: a terminal token when one is sent, else as before (till_guard.js).
  const tillToken = tillGuard.optionalTerminal(secret, { pool });

  // ---- Running the kitchen screen from the till (2026-10-17) ---------------
  //
  // "The problem mate not touch screen": a kitchen screen on a TV cannot be
  // tapped, so the till does what a chef's finger would -- size, touch on or
  // off, and bump, recall and rush. The same settings and the same actions as
  // the back office and the screen itself; every screen redraws on the push.

  router.get('/till/kitchen/display', terminal, async (req, res, next) => {
    try {
      const office = req.office;
      await ensureKitchenSites(pool);
      const branding = await kitchenBranding(pool, office);
      const [screens] = await pool.query(
        `SELECT id, name, stations, tv_size, zoom_percent, touch${sitesOk ? ', site_ids' : ''}
           FROM epos_kitchen_screens WHERE office = ?
          ORDER BY sort_order, name`,
        [office]
      );
      const place = await venueSites(pool, office);
      res.json({
        sizes: TV_SIZES,
        tilesSupported: KITCHEN_TILES,
        sites: place.sites,
        venue: {
          tvSize: branding.tvSize,
          zoom: branding.zoom,
          touch: branding.touch,
          tiles: branding.tiles,
          note: branding.note,
        },
        screens: screens.map((r) => ({
          id: r.id,
          name: r.name,
          stations: parseStations(r.stations),
          sites: parseSites(r.site_ids),
          tvSize: r.tv_size || null,
          zoom: r.zoom_percent == null ? null : cleanZoom(r.zoom_percent),
          touch: r.touch == null ? null : r.touch !== 0,
        })),
      });
    } catch (e) {
      next(e);
    }
  });

  /** A new named kitchen, from the till: its name, stations and sites. */
  router.post('/till/kitchen/display', terminal, async (req, res, next) => {
    try {
      const made = await createScreen(pool, req.office, req.body || {});
      if (made.error) return res.status(made.status).json({ error: made.error });
      broadcast({ type: 'kitchen.screens', office: req.office }, { office: req.office });
      res.status(201).json({ id: made.id });
    } catch (e) {
      next(e);
    }
  });

  /** The venue's default: every screen without its own setting. */
  router.put('/till/kitchen/display', terminal, async (req, res, next) => {
    try {
      const office = req.office;
      const body = req.body || {};
      const patch = {};
      if ('tvSize' in body) patch.kitchen_tv_size = cleanTvSize(body.tvSize);
      if ('zoom' in body) patch.kitchen_zoom_percent = cleanZoom(body.zoom);
      if ('touch' in body) patch.kitchen_touch = cleanTouch(body.touch);
      if ('tiles' in body) patch.kitchen_tiles = cleanTiles(body.tiles).join(',');
      if ('note' in body) patch.kitchen_note = String(body.note || '').trim().slice(0, 160);
      await saveKitchenBranding(pool, office, patch);
      const branding = await kitchenBranding(pool, office);
      broadcast({ type: 'kitchen.branding', office, branding }, { office });
      res.json({
        tvSize: branding.tvSize,
        zoom: branding.zoom,
        touch: branding.touch,
        tiles: branding.tiles,
        note: branding.note,
      });
    } catch (e) {
      next(e);
    }
  });

  /** One named screen. A null hands that setting back to the venue's default. */
  router.put('/till/kitchen/display/:id', terminal, async (req, res, next) => {
    try {
      const office = req.office;
      const id = Number(req.params.id);
      const body = req.body || {};
      const [[row]] = await pool.query(
        'SELECT id, tv_size, zoom_percent, touch FROM epos_kitchen_screens WHERE id = ? AND office = ?',
        [id, office]
      );
      if (!row) return res.status(404).json({ error: 'No such kitchen screen.' });
      const tvSize = 'tvSize' in body ? cleanTvSize(body.tvSize, null) : row.tv_size;
      const zoom = 'zoom' in body ? cleanZoom(body.zoom, null) : row.zoom_percent;
      const touch = 'touch' in body ? cleanTouch(body.touch, null) : row.touch;
      await pool.execute(
        'UPDATE epos_kitchen_screens SET tv_size = ?, zoom_percent = ?, touch = ? WHERE id = ? AND office = ?',
        [tvSize, zoom, touch, id, office]
      );
      // Its name and sites, from the till as from the back office (2026-11-04).
      const renamed = 'name' in body ? await renameScreen(pool, office, id, body.name) : null;
      if (renamed && renamed.error) return res.status(renamed.status).json({ error: renamed.error });
      if ('sites' in body) {
        await ensureKitchenSites(pool);
        await saveScreenSites(pool, office, id, body.sites);
      }
      broadcast({ type: 'kitchen.screens', office }, { office });
      res.json({ id, tvSize, zoom, touch: touch == null ? null : touch !== 0 });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Show a tab on the kitchen screens: open, counts, stock or completed. For a
   * screen nobody touches. `screen` picks one named screen; none means all.
   */
  router.post('/till/kitchen/view', terminal, (req, res) => {
    const tab = String(req.body?.tab || '');
    if (!['open', 'counts', 'stock', 'completed'].includes(tab)) {
      return res.status(400).json({ error: 'Choose open, counts, stock or completed.' });
    }
    const screen = Number(req.body?.screen) || null;
    broadcast({ type: 'kitchen.view', office: req.office, tab, screen }, { office: req.office });
    return res.json({ ok: true, tab, screen });
  });

  /** The board, as the kitchen screens see it. */
  router.get('/till/kitchen/board', terminal, async (req, res, next) => {
    try {
      res.json({
        serverTime: new Date().toISOString(),
        stationNames: await stationNames(pool, req.office),
        tickets: await loadBoard(pool, req.office, req.query.minutes || 60),
      });
    } catch (e) {
      next(e);
    }
  });

  /** Who pressed it, for the ticket's history: the till's signed-in clerk. */
  const tillBy = (req) =>
    String(req.body?.by || req.terminal?.name || req.terminal?.email || 'Till').slice(0, 120);

  router.post('/till/kitchen/tickets/:id/bump', terminal, async (req, res, next) => {
    try {
      const done = await bumpTicket(pool, req.office, req.params.id, parseStations(req.body?.stations), tillBy(req));
      if (!done) return res.status(404).json({ error: 'No such ticket' });
      broadcast({ type: 'kitchen.ticket', id: req.params.id, office: req.office }, { office: req.office });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.post('/till/kitchen/tickets/:id/recall', terminal, async (req, res, next) => {
    try {
      const done = await recallTicket(pool, req.office, req.params.id);
      if (!done) return res.status(404).json({ error: 'No such ticket' });
      broadcast({ type: 'kitchen.ticket', id: req.params.id, office: req.office }, { office: req.office });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.post('/till/kitchen/tickets/:id/rush', terminal, async (req, res, next) => {
    try {
      const [result] = await pool.execute(
        'UPDATE epos_kitchen_tickets SET rushed = ? WHERE id = ? AND office = ?',
        [req.body?.rushed === false ? 0 : 1, req.params.id, req.office]
      );
      if (!result.affectedRows) return res.status(404).json({ error: 'No such ticket' });
      broadcast({ type: 'kitchen.ticket', id: req.params.id, office: req.office }, { office: req.office });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Accept a fired ticket from a terminal.
   *
   * Unauthenticated, exactly like /till/orders, and idempotent by the ticket id
   * the till minted. A till that retries after a dropped connection re-sends
   * the same id and the kitchen does not get the order twice — which matters
   * more here than it does for a sale, because a duplicated sale is a figure to
   * correct and a duplicated ticket is food that gets cooked.
   */
  router.post('/till/kitchen/tickets', tillToken, async (req, res, next) => {
    const ticket = req.body;
    // A signed till's ticket is its own venue's, whatever the body says.
    if (ticket && typeof ticket === 'object' && req.terminal) ticket.office = req.office;
    if (!ticket || !ticket.id || !ticket.office) {
      return res
        .status(400)
        .json({ error: 'A ticket id and an office are required' });
    }
    // Only Vesopa Go, which always signs, may ask for a till to print it.
    const unsigned = tillGuard.goTicketProblem(req, ticket);
    if (unsigned) return res.status(unsigned.status).json({ error: unsigned.error });

    // Practice orders are not cooked. A trainee's ticket on the kitchen screen
    // is food somebody makes for nobody.
    try {
      if (await training.isTrainingSale(pool, ticket.office, ticket)) {
        return res.status(200).json(training.IGNORED);
      }
    } catch (e) {
      return next(e);
    }

    const lines = Array.isArray(ticket.lines) ? ticket.lines : [];
    if (lines.length === 0) {
      // Nothing was routed to a screen. Accepted rather than refused: the till
      // is telling us about a fire that had no screen-bound lines, and that is
      // not an error on either side.
      return res.status(202).json({ status: 'empty' });
    }

    // Which stations this ticket is waiting on: the union of its lines'.
    const stations = new Set();
    for (const line of lines) {
      for (const station of parseStations(line.stations)) stations.add(station);
    }
    if (stations.size === 0) {
      return res.status(202).json({ status: 'unrouted' });
    }

    // Before the transaction: adding a column commits whatever is open.
    await ensureKitchenSites(pool);
    const conn = await pool.getConnection();
    try {
      await conn.beginTransaction();

      // The header, the lines and one progress row per station -- written by
      // recordTicket below, which Vesopa Express calls too. Already had it:
      // roll back rather than adding a second set of lines to the ticket that
      // is already on the board.
      const written = await recordTicket(conn, ticket);
      if (written.duplicate) {
        await conn.rollback();
        return res.status(200).json({ status: 'duplicate', id: ticket.id });
      }

      await conn.commit();

      // Only once the ticket is durable. A screen told about an order that then
      // failed to commit is a screen showing food nobody ordered.
      broadcast(
        { type: 'kitchen.ticket', id: ticket.id, office: ticket.office },
        { office: ticket.office }
      );

      // A phone has no printer: Go's ticket waits for a till that has one
      // (kitchen_prints.js). The kitchen board has it either way, so a failure
      // here is logged, not handed back to be sent again.
      if (ticket.source === 'go') {
        try {
          await queueGoTicket(pool, broadcast, ticket, await readModes(pool, ticket.office));
        } catch (err) {
          console.error('[kitchen] could not queue a Go ticket for printing', err.message);
        }
      }

      res.status(201).json({ status: 'accepted', id: ticket.id });
    } catch (err) {
      await conn.rollback();
      next(err);
    } finally {
      conn.release();
    }
  });

  /**
   * Where each station delivers, read and written by a commissioned till.
   *
   * The brief asks for this to be settable from the till's own settings as well
   * as from the back office, and it is the right ask: the person plugging a
   * screen into the kitchen wall is standing at the till, not at a laptop.
   *
   * Guarded by the terminal token rather than a session, because a till has no
   * usable session — the one from commissioning expired months ago — and
   * because the scope is exactly right: a commissioned terminal may say where
   * its own venue's kitchen stations deliver, and may do nothing else here. It
   * writes six columns and reads none of the office's data back.
   */
  router.get(
    '/till/kitchen/modes',
    requireTerminal(secret),
    async (req, res, next) => {
      try {
        res.json(await readModes(pool, req.office));
      } catch (e) {
        next(e);
      }
    }
  );

  router.put(
    '/till/kitchen/modes',
    requireTerminal(secret),
    async (req, res, next) => {
      try {
        const given = KP_STATIONS.filter((s) =>
          Object.prototype.hasOwnProperty.call(req.body || {}, s)
        );
        if (given.length === 0) {
          return res.status(400).json({ error: 'Nothing to change.' });
        }

        const cols = given.map((s) => `kitchen_mode_${s}`);
        // An unrecognised mode becomes 'printer' rather than being refused. A
        // till on a later release naming a mode this server has never heard of
        // must leave the kitchen printing, not leave it silent.
        const values = given.map((s) =>
          DELIVERY_MODES.includes(req.body[s]) ? req.body[s] : 'printer'
        );

        await pool.execute(
          `INSERT INTO epos_till_settings
             (office, ${cols.map((c) => `\`${c}\``).join(', ')})
           VALUES (${['?', ...cols.map(() => '?')].join(', ')})
           ON DUPLICATE KEY UPDATE
             ${cols.map((c) => `\`${c}\` = VALUES(\`${c}\`)`).join(', ')}`,
          [req.office, ...values]
        );

        // The same signal a back-office save sends, so every till re-reads its
        // settings — including the one that just wrote them, which is what
        // keeps four terminals in a venue agreeing.
        broadcast({ type: 'till-settings' });
        res.json(await readModes(pool, req.office));
      } catch (e) {
        next(e);
      }
    }
  );

  return router;
}

/**
 * Mark a ticket's stations done (all of them when [stations] is empty), as the
 * kitchen screen's tick does. False when the ticket is not this venue's.
 */
async function bumpTicket(pool, office, id, stations, by) {
  const [[ticket]] = await pool.query(
    'SELECT id FROM epos_kitchen_tickets WHERE id = ? AND office = ?',
    [id, office]
  );
  if (!ticket) return false;
  if (stations.length) {
    const holes = stations.map(() => '?').join(', ');
    await pool.execute(
      `UPDATE epos_kitchen_ticket_stations
          SET status = 'done', done_at = NOW(), done_by = ?
        WHERE ticket_id = ? AND station IN (${holes}) AND status <> 'done'`,
      [by, id, ...stations]
    );
  } else {
    await pool.execute(
      `UPDATE epos_kitchen_ticket_stations
          SET status = 'done', done_at = NOW(), done_by = ?
        WHERE ticket_id = ? AND status <> 'done'`,
      [by, id]
    );
  }
  return true;
}

/** Put a ticket back on the board with its items un-crossed, as recall does. */
async function recallTicket(pool, office, id) {
  const [[ticket]] = await pool.query(
    'SELECT id FROM epos_kitchen_tickets WHERE id = ? AND office = ?',
    [id, office]
  );
  if (!ticket) return false;
  await pool.execute(
    `UPDATE epos_kitchen_ticket_stations
        SET status = 'open', done_at = NULL, done_by = NULL
      WHERE ticket_id = ?`,
    [id]
  );
  await pool.execute(
    `UPDATE epos_kitchen_ticket_lines
        SET made_at = NULL, made_by = NULL
      WHERE ticket_id = ?`,
    [id]
  );
  return true;
}

/** The six delivery modes for an office, defaulting anything unset. */
async function readModes(pool, office) {
  const [[row]] = await pool.query(
    `SELECT kitchen_mode_kp1, kitchen_mode_kp2, kitchen_mode_kp3,
            kitchen_mode_kp4, kitchen_mode_kp5, kitchen_mode_kp6
       FROM epos_till_settings WHERE office = ?`,
    [office]
  );
  return Object.fromEntries(
    KP_STATIONS.map((s) => [
      s,
      DELIVERY_MODES.includes(row?.[`kitchen_mode_${s}`])
        ? row[`kitchen_mode_${s}`]
        : 'printer',
    ])
  );
}

module.exports = {
  kitchenRoutes,
  kitchenAppRoutes,
  tillKitchenRoutes,
  requireKitchen,
  KP_STATIONS,
  DELIVERY_MODES,
  // For Vesopa Express, which raises its tickets through the same writer and
  // routes them with the same station rules.
  recordTicket,
  readModes,
  parseStations,
  formatStations,
  // So the back office can say "Grill: printed" rather than "kp1: printed".
  stationNames,
  parseSites,
  formatSites,
  venueSites,
  // For Vesopa Play's Alexa skill (src/play_alexa.js): the board on an Echo
  // Show, and "order 12 is ready" by voice.
  loadBoard,
  bumpTicket,
  recallTicket,
  // For the live boxes (src/go_live.js): the tickets of a bill just paid.
  loadTickets,
};
