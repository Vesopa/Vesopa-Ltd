const path = require('path');
const crypto = require('crypto');
const express = require('express');
const bcrypt = require('bcryptjs');
const multer = require('multer');
const { RECEIPT_ORDER_SELECT } = require('./till_guard');
const { requireAuth } = require('./auth');
const {
  ensureMemberNumber,
  backfill: backfillMemberNumbers,
} = require('./member_numbers');
const { accessGuard } = require('./permissions');
const loyaltySchemes = require('./loyalty_schemes');
const receiptStatus = require('./receipt_status');
const { receiptPdf, loadBranding } = require('./receipt_pdf');
const { ALLERGENS, cleanAllergens } = require('./allergens');
const { DIETARY, saveProductExtras } = require('./product_info');
const { inviteToVesopa, LIVE: VESOPA_SIGN_IN, ONLY: VESOPA_ONLY } = require('./backoffice_auth');

// Product images. Stored on disk under public/uploads and served statically.
// Capped and type-checked, so an upload cannot fill the disk or smuggle in a
// script disguised as an image.
const upload = multer({
  storage: multer.diskStorage({
    destination: path.join(__dirname, '..', 'public', 'uploads'),
    filename: (_req, file, cb) => {
      const ext = (path.extname(file.originalname) || '.png').toLowerCase();
      cb(null, `${crypto.randomUUID()}${ext}`);
    },
  }),
  limits: { fileSize: 4 * 1024 * 1024 },
  fileFilter: (_req, file, cb) => {
    const ok = ['image/png', 'image/jpeg', 'image/webp', 'image/gif'];
    cb(ok.includes(file.mimetype) ? null : new Error('Images only'), ok.includes(file.mimetype));
  },
});

/**
 * Back-office API. Replaces the PHP pages.
 *
 * Every mutation broadcasts over the WebSocket, so an open back-office tab and
 * every till on the floor see the change immediately — that is what "live data"
 * means here, rather than the operator hitting refresh.
 */
/**
 * Each clerk's starting screen (schema_staff_default_screen.sql), merged onto
 * a staff list by id. Its own query so a database without the column loses
 * only this and the list still loads.
 */
/** Each staff row's photo, where the column exists (schema_staff_photo.sql). */
async function withPhotos(pool, email, rows) {
  try {
    const [found] = await pool.query(
      'SELECT id, photo_url FROM bo_clarks WHERE email = ? AND photo_url IS NOT NULL', [email]);
    const byId = new Map(found.map((r) => [Number(r.id), r.photo_url]));
    return rows.map((r) => ({ ...r, photo_url: byId.get(Number(r.id)) ?? null }));
  } catch (e) {
    if (e.code === 'ER_BAD_FIELD_ERROR') return rows;
    throw e;
  }
}

async function withDefaultScreens(pool, email, rows) {
  try {
    const [found] = await pool.query(
      'SELECT id, default_screen_id FROM bo_clarks WHERE email = ? AND default_screen_id IS NOT NULL',
      [email]
    );
    const byId = new Map(found.map((r) => [Number(r.id), Number(r.default_screen_id)]));
    return rows.map((r) => ({ ...r, default_screen_id: byId.get(Number(r.id)) ?? null }));
  } catch (e) {
    if (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE') return rows;
    throw e;
  }
}

function backofficeRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);

  /**
   * Handing somebody a back-office login, or changing what one may do, is
   * itself a permission.
   *
   * A role can only ever subtract, so anyone able to edit users can restore
   * their own access by taking the role off their own row. Guarding these
   * routes is what stops the accountant promoting themselves.
   */
  const mayEditPeople = accessGuard({ pool, secret })('people.edit');

  /**
   * The tenant key. Catalogue rows carry the office's contact email — an
   * inheritance from the PHP schema — so every read and write must be scoped by
   * it. Without this, one customer sees (and can delete) another customer's
   * products.
   *
   * The platform admin is scoped to whichever office they are inspecting, or to
   * nothing, rather than being handed every office's rows in one undifferentiated
   * list.
   */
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

  /** Admins may read across offices; everyone else is pinned to their own. */
  function scope(req, email) {
    return req.user.role === 'admin' && req.query.office_email
      ? req.query.office_email
      : email;
  }

  // ---- Products -----------------------------------------------------------

  /**
   * The kitchen stations a product may be routed to.
   *
   * Fixed at six because the till's printer setup has six slots: offering a
   * seventh here would let a manager route food to a station no terminal can
   * print to, and the failure would surface in the kitchen at service rather
   * than in the form.
   */
  const KP_STATIONS = ['kp1', 'kp2', 'kp3', 'kp4', 'kp5', 'kp6'];

  /**
   * The five extra prices a product can carry. `price` is Price 1.
   *
   * Kept as a list rather than spelled out at each call site, because the whole
   * point of the feature is that all six behave identically and a loop is the
   * only way to say that once.
   */
  const PRICE_LEVELS = ['price_2', 'price_3', 'price_4', 'price_5', 'price_6'];

  /**
   * A level as it should be stored: a number, or NULL for "not set".
   *
   * NULL and 0 are opposite answers and the difference is money. NULL means
   * "this product has no special price at this level, charge Price 1"; 0 means
   * "give it away". A blank box in the form is the first of those, so an empty
   * string must never round to a zero.
   */
  /**
   * The printing category a product belongs to, as a value to store.
   *
   * NULL means "no category" — the product prints last on a kitchen ticket,
   * under no heading, exactly as it did before categories existed. A blank in
   * the form is that, so an empty string must not become a 0 pointing at a
   * category that does not exist.
   */
  function printCategoryId(value) {
    if (value === undefined || value === null || value === '') return null;
    const id = Number(value);
    return Number.isInteger(id) && id > 0 ? id : null;
  }

  function priceLevel(value) {
    if (value === undefined || value === null || value === '') return null;
    const number = Number(value);
    return Number.isFinite(number) && number >= 0 ? number : null;
  }

  /**
   * Normalise whatever the form sent into a stored routing string.
   *
   * Accepts an array (what the checkbox form posts) or a comma-separated
   * string (what an older client or an import sends), and understands the two
   * pre-numbering names so a legacy row edited in the new form is upgraded
   * rather than blanked. Unknown stations are dropped: a typo must not become
   * a route to a printer that does not exist.
   *
   * Returns null for "no kitchen", which is what the column means by empty.
   */
  function normaliseRoutes(value) {
    const parts = Array.isArray(value)
      ? value
      : String(value ?? '').split(',');

    const seen = new Set();
    for (const raw of parts) {
      const key = String(raw ?? '').trim().toLowerCase();
      if (!key) continue;
      const station = key === 'kitchen' ? 'kp1' : key === 'bar' ? 'kp2' : key;
      if (KP_STATIONS.includes(station)) seen.add(station);
    }

    // Sorted so the stored value is stable: "kp3,kp1" and "kp1,kp3" are the
    // same routing and should not read as an edit in the activity log.
    const routes = KP_STATIONS.filter((s) => seen.has(s));
    return routes.length ? routes.join(',') : null;
  }

  /**
   * The single station an older till should use for this product.
   *
   * The lowest-numbered one it is routed to, translated back into the names
   * that release understands. A product on KP 1 and KP 3 reaches an old
   * terminal as "kitchen" — one of its two printers rather than neither, which
   * is the better failure while a venue is mid-rollout.
   */
  function legacyRoute(p) {
    const routes = normaliseRoutes(p.printer_routes ?? p.printer_route);
    if (!routes) return null;
    const first = routes.split(',')[0];
    return first === 'kp1' ? 'kitchen' : first === 'kp2' ? 'bar' : first;
  }

  /** A form checkbox: absent means off, and "0" means off rather than truthy. */
  const flag = (v, fallback = 1) => {
    if (v === undefined || v === null || v === '') return fallback;
    return v === 0 || v === '0' || v === false || v === 'false' ? 0 : 1;
  };

  router.get('/products', auth, async (req, res, next) => {
    try {
      const email = scope(req, await tenantEmail(req));
      const [rows] = await pool.query(
        // low_stock_at comes along so the Stock screen can say "low" rather
        // than only printing a number nobody has a threshold for. The
        // dashboard has counted against it for a while; the list that would
        // tell you *which* products they are could not.
        `SELECT id, pluid, product_name, department_name, group_name,
                accounting_code, price, tax_percentage, stock_quantity,
                low_stock_at, button_position, button_color, printer_routes,
                print_to_receipt, emoji, image_url, print_category_id,
                is_modifier, barcode, allergens, renews_membership,
                -- The product list shows the case size and the unit cost
                -- (2026-09-22). Columns from schema_stock.sql, which every
                -- live database has, so the list never depends on a newer
                -- migration having run.
                pack_size_id, pack_cost, cost_price,
                ${PRICE_LEVELS.join(', ')}
         FROM bo_products
         WHERE email = ?
         ORDER BY department_name, button_position IS NULL, button_position,
                  product_name`,
        [email]
      );
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  /** One product, for the edit form. Scoped, so you cannot read another
      office's row by guessing its id. */
  router.get('/products/:id', auth, async (req, res, next) => {
    try {
      const email = await tenantEmail(req);
      const [[row]] = await pool.query(
        `SELECT * FROM bo_products
         WHERE id = ? AND (email = ? OR ? = 'admin')`,
        [req.params.id, email, req.user.role]
      );
      if (!row) return res.status(404).json({ error: 'No such product' });
      res.json(row);
    } catch (e) {
      next(e);
    }
  });

  router.post('/products', auth, async (req, res, next) => {
    const p = req.body;
    try {
      const email = await tenantEmail(req);

      // A PLU is the catalogue's key everywhere it matters: a screen button
      // carries one, the till indexes its products by one, and a kitchen route
      // is looked up through one. Two rows sharing it means one of the two is
      // unreachable — and nobody finds out until a clerk presses a key and the
      // wrong thing goes on the bill.
      //
      // So it is still required, and still unique — but it is no longer asked
      // for. The form stopped offering the field: "which numbers am I not
      // using" is a question about this table, and this is the only place that
      // can answer it without racing a second manager adding a product at the
      // same moment. An explicit pluid is still honoured, so an import or an
      // older client that sends one keeps working.
      if (p.pluid === undefined || p.pluid === null || p.pluid === '') {
        const [[row]] = await pool.query(
          'SELECT COALESCE(MAX(pluid), 0) + 1 AS next FROM bo_products WHERE email = ?',
          [email]
        );
        p.pluid = row.next;
      } else {
        // Refused on create only. Rows that already share a PLU are left alone
        // rather than made uneditable, and the products list flags them so a
        // venue can see what it has; PUT never changes a pluid.
        const [[clash]] = await pool.query(
          'SELECT id, product_name FROM bo_products WHERE email = ? AND pluid = ?',
          [email, p.pluid]
        );
        if (clash) {
          return res.status(409).json({
            error:
              `PLU ${p.pluid} is already used by "${clash.product_name}". ` +
              'Give this one a number of its own.',
          });
        }
      }

      const [result] = await pool.execute(
        `INSERT INTO bo_products
           (email, pluid, product_name, department_name, group_name,
            accounting_code, price, tax_percentage, stock_quantity,
            button_position, button_color, printer_route, printer_routes,
            print_to_receipt, emoji, image_url, print_category_id,
            is_modifier, barcode, allergens, renews_membership,
            ${PRICE_LEVELS.join(', ')})
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                 ${PRICE_LEVELS.map(() => '?').join(', ')})`,
        [
          // The office's key, not the individual's: two managers in one shop
          // must add to the same catalogue.
          await tenantEmail(req),
          p.pluid,
          p.product_name,
          p.department_name ?? null,
          p.group_name ?? null,
          p.accounting_code ?? null,
          p.price ?? 0,
          p.tax_percentage ?? 0,
          // A new product is NOT counted until somebody puts stock in (Stock
          // Levels, a delivery, a count). A 0 here made every product a tracked
          // 0, and the online menu then showed all of them sold out (Pontardawe
          // RFC, 2026-10-15).
          p.stock_quantity === '' ? null : p.stock_quantity ?? null,
          p.button_position || null,
          p.button_color || null,
          // The legacy column keeps the first station, so a terminal on the
          // previous release still routes this product somewhere sensible
          // instead of stopping. Dropped once no till reports an old version.
          legacyRoute(p),
          normaliseRoutes(p.printer_routes ?? p.printer_route),
          flag(p.print_to_receipt),
          p.emoji || null,
          p.image_url || null,
          printCategoryId(p.print_category_id),
          flag(p.is_modifier),
          barcode(p.barcode),
          cleanAllergens(p.allergens),
          // "Set a check box on a product (Renews membership)". Off unless
          // the form says otherwise: a product that silently renewed a
          // membership would move somebody's expiry a year for buying a pint.
          flag(p.renews_membership),
          ...PRICE_LEVELS.map((level) => priceLevel(p[level])),
        ]
      );

      // The step-by-step form's extra fields: description, calories, may
      // contain, diet, weighing. See src/product_info.js.
      await saveProductExtras(pool, result.insertId, email, p);

      // Tills hold a local copy of the catalogue; tell them to refresh it.
      broadcast({ type: 'catalogue.updated' });
      // The PLU goes back with the id because the client no longer knows it —
      // this route allocated it. Anything that has to key off a product the
      // moment it is created needs it: attaching modifier groups to a new
      // product is one round trip, not a re-fetch of the catalogue to find out
      // what number it was given.
      res.status(201).json({ id: result.insertId, pluid: p.pluid });
    } catch (e) {
      next(e);
    }
  });

  router.put('/products/:id', auth, async (req, res, next) => {
    const p = req.body;
    try {
      // Three columns the product form no longer carries — the screen editor
      // owns how a key looks, where it sits and what picture is on it. Each
      // column stays, and a save that does not mention one leaves it exactly as
      // it was. Dropping a field from a form must never quietly strip its value
      // off every product somebody edits the price of, and two of these would
      // do real damage if they did:
      //
      //   button_position  orders the built-in Default sale screen (see the
      //                    ORDER BY in the till's /till/products). Nulling it
      //                    on edit would reshuffle the grid of every venue that
      //                    has not programmed a screen of its own — silently,
      //                    one product at a time, as prices were updated.
      //   emoji            is still the face a product key falls back to when
      //                    the key has none of its own and there is no picture.
      //
      // An explicit value — from an import, from a template, from an older
      // client that still sends the field — applies as it always did.
      const keep = (field) => (p[field] === undefined ? field : '?');
      const kept = (field, value) => (p[field] === undefined ? [] : [value]);
      await pool.execute(
        `UPDATE bo_products
         SET product_name = ?, department_name = ?, group_name = ?,
             accounting_code = ?, price = ?, tax_percentage = ?,
             stock_quantity = ${keep('stock_quantity')},
             button_position = ${keep('button_position')},
             button_color = ${keep('button_color')},
             printer_route = ?, printer_routes = ?, print_to_receipt = ?,
             emoji = ${keep('emoji')}, image_url = ?,
             print_category_id = ${keep('print_category_id')},
             is_modifier = ${keep('is_modifier')},
             barcode = ${keep('barcode')},
             allergens = ${keep('allergens')},
             renews_membership = ${keep('renews_membership')},
             ${PRICE_LEVELS.map((l) => l + ' = ' + keep(l)).join(', ')}
         WHERE id = ? AND email = ?`,
        [
          p.product_name,
          p.department_name ?? null,
          p.group_name ?? null,
          p.accounting_code ?? null,
          p.price ?? 0,
          p.tax_percentage ?? 0,
          // STOCK IS THE LEDGER'S (2026-09-22). This used to be
          // `p.stock_quantity ?? 0`: saving any product through the editor
          // wrote its stock -- turning an untracked product into a tracked 0,
          // skipping the ledger, and letting a name edit overwrite a sale that
          // landed between reading the product and saving it. Now stock moves
          // only when a caller names it (an import, a template); the editor and
          // the product list do not, and change stock through Stock Levels.
          ...kept('stock_quantity', p.stock_quantity === '' ? null : p.stock_quantity ?? null),
          ...kept('button_position', p.button_position || null),
          ...kept('button_color', p.button_color || null),
          legacyRoute(p),
          normaliseRoutes(p.printer_routes ?? p.printer_route),
          flag(p.print_to_receipt),
          ...kept('emoji', p.emoji || null),
          p.image_url || null,
          ...kept('print_category_id', printCategoryId(p.print_category_id)),
          // Only when the caller sent it, same rule as emoji and the price
          // levels above: an import that knows nothing about modifiers must
          // not un-flag every one a venue has set.
          ...kept('is_modifier', flag(p.is_modifier)),
          ...kept('barcode', barcode(p.barcode)),
          // Only when the caller sent it, the same rule as barcode and the
          // price levels: an import that knows nothing about allergens must
          // not erase what a venue has declared about every product it
          // touches. Silently dropping a nut warning is the worst thing on
          // this form.
          ...kept('allergens', cleanAllergens(p.allergens)),
          // Only when the caller sent it, the same rule as the rest. An
          // import or a template that knows nothing about memberships must not
          // un-flag the product a club renews on — that is a season's
          // subscriptions quietly stopping working at the counter.
          ...kept('renews_membership', flag(p.renews_membership)),
          // Each level only when the caller sent it — the same rule as
          // button_position and emoji above. An import that knows nothing about
          // price levels must not strip a venue's happy-hour prices off every
          // product it touches.
          ...PRICE_LEVELS.flatMap((level) =>
            kept(level, priceLevel(p[level]))
          ),
          req.params.id,
          // Scoped: editing another office's product must be impossible even if
          // its id is guessed.
          await tenantEmail(req),
        ]
      );
      await saveProductExtras(pool, req.params.id, await tenantEmail(req), p);
      broadcast({ type: 'catalogue.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Change one thing about many products at once.
   *
   * "Select ten drinks, click KP2, and all ten route there" — the job a manager
   * currently does ten times through a modal. Only the fields actually present
   * in the body are written, so a bulk edit that sets a printer route cannot
   * quietly blank ten prices it never mentioned. That is the whole safety
   * property of this route, and the reason it builds its SET clause rather than
   * taking a fixed one.
   *
   * Everything is scoped to the office in a single UPDATE ... WHERE id IN,
   * which is also what makes it atomic: ten products change or none do.
   */
  router.patch('/products/bulk', auth, async (req, res, next) => {
    try {
      const email = await tenantEmail(req);
      const ids = [...new Set((req.body?.ids || []).map((n) => Number(n)))]
        .filter(Number.isFinite);
      if (!ids.length) {
        return res.status(400).json({ error: 'Choose some products first.' });
      }

      const p = req.body?.fields || {};
      const sets = [];
      const params = [];

      // Each of these is opt-in by presence. `undefined` means "not part of
      // this edit"; an empty string is a real instruction to clear the field,
      // which is how a manager takes a sub department off a batch of products.
      const text = (key, column) => {
        if (p[key] === undefined) return;
        sets.push(`${column} = ?`);
        params.push(p[key] === '' ? null : String(p[key]).slice(0, 255));
      };
      text('department_name', 'department_name');
      text('group_name', 'group_name');

      if (p.price !== undefined && p.price !== '') {
        const price = Number(p.price);
        if (!Number.isFinite(price) || price < 0) {
          return res.status(400).json({ error: 'That price is not a number.' });
        }
        sets.push('price = ?');
        params.push(price);
      }

      if (p.tax_percentage !== undefined && p.tax_percentage !== '') {
        const rate = Number(p.tax_percentage);
        if (!Number.isFinite(rate) || rate < 0) {
          return res.status(400).json({ error: 'That VAT rate is not a number.' });
        }
        sets.push('tax_percentage = ?');
        params.push(rate);
      }

      if (p.printer_routes !== undefined) {
        sets.push('printer_routes = ?', 'printer_route = ?');
        params.push(normaliseRoutes(p.printer_routes), legacyRoute(p));
      }

      if (!sets.length) {
        return res.status(400).json({ error: 'Nothing to change.' });
      }

      const [r] = await pool.execute(
        `UPDATE bo_products SET ${sets.join(', ')}
          WHERE email = ? AND id IN (${ids.map(() => '?').join(',')})`,
        [...params, email, ...ids]
      );

      broadcast({ type: 'catalogue.updated' });
      res.json({ ok: true, updated: r.affectedRows });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/products/:id', auth, async (req, res, next) => {
    try {
      const [r] = await pool.execute(
        'DELETE FROM bo_products WHERE id = ? AND email = ?',
        [req.params.id, await tenantEmail(req)]
      );
      // Zero rows means it was not theirs to delete.
      if (r.affectedRows === 0) {
        return res.status(404).json({ error: 'No such product' });
      }
      broadcast({ type: 'catalogue.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- Receipt branding ---------------------------------------------------
  //
  // What the till prints around the sale: logo, address, VAT number, footer
  // copy and the layout switches the Receipt Designer drives. One row per
  // office, created on first save.

  /** Columns the designer may write. Anything else in the body is ignored. */
  const BRANDING_FIELDS = [
    'venue_name', 'logo_url', 'address_line1', 'address_line2', 'city',
    'postcode', 'phone', 'website', 'vat_number', 'company_number',
    'header_note', 'footer_message', 'footer_note', 'social_line',
    'paper_width_mm', 'show_logo', 'show_vat_breakdown', 'show_barcode',
    'show_qr', 'qr_url', 'show_served_by', 'show_powered_by',
    // Paper and cutting (2026-10-08): the Standard print mode of every till
    // printer that has not been set to Custom. schema_print_options.sql.
    'print_cut', 'print_feed_lines', 'kitchen_beep',
  ];

  const BRANDING_DEFAULTS = {
    venue_name: '', logo_url: null, address_line1: '', address_line2: '',
    city: '', postcode: '', phone: '', website: '', vat_number: '',
    company_number: '', header_note: '',
    footer_message: 'Thank you for your custom', footer_note: '',
    social_line: '', paper_width_mm: 80, show_logo: 1, show_vat_breakdown: 1,
    show_barcode: 1, show_qr: 0, qr_url: '', show_served_by: 1,
    show_powered_by: 1, print_cut: 'full', print_feed_lines: 5, kitchen_beep: 0,
  };

  /**
   * Read the branding for the caller's office.
   *
   * Returns defaults rather than 404 when a venue has never saved any: the
   * till prints a receipt either way, and a missing row is not an error.
   */
  router.get('/branding', auth, async (req, res, next) => {
    try {
      const email = await tenantEmail(req);
      const [[row]] = await pool.query(
        'SELECT * FROM epos_branding WHERE office = ?',
        [email]
      );
      res.json(row || { office: email, ...BRANDING_DEFAULTS });
    } catch (e) {
      next(e);
    }
  });

  /**
   * The till's copy. Unauthenticated by design — a terminal fetches its own
   * venue's print header at sign-in, and this exposes nothing a customer does
   * not already read off their receipt.
   */
  /**
   * The fourteen allergens, as a list anything may read.
   *
   * Unauthenticated on purpose. It is a list fixed by law, identical for every
   * venue and carrying nothing about anybody's business — and the two things
   * that most need it are a kitchen board on a venue's own network and a menu
   * page a customer opens with no account at all. Putting a token in front of a
   * public statutory list would be a login prompt protecting nothing.
   *
   * Served from src/allergens.js so no surface spells the labels for itself.
   */
  router.get('/allergens', (_req, res) => {
    // The diet labels ride along: the product form's Allergens step shows
    // both, and one fetch is one fewer thing to fail.
    res.json({ allergens: ALLERGENS, dietary: DIETARY });
  });

  router.get('/branding/public', async (req, res, next) => {
    try {
      const office = String(req.query.office || '').trim();
      if (!office) return res.status(400).json({ error: 'office is required' });
      const [[row]] = await pool.query(
        'SELECT * FROM epos_branding WHERE office = ?',
        [office]
      );
      const out = row || { office, ...BRANDING_DEFAULTS };
      // The venue's mark wherever the venue put one (owner, 2026-10-31: "the
      // venue's logo here", on Vesopa Go's idle and PIN screens).
      out.mark_url = await venueMark(office, out);
      res.json(out);
    } catch (e) {
      next(e);
    }
  });

  /**
   * The first logo this venue has anywhere: the receipt's, the kitchen's, its
   * loyalty app's icon or logo, its dine-in menu's. A practice venue shows
   * its real venue's. Null when there is none; a missing table is no answer.
   */
  async function venueMark(office, branding) {
    const tries = [
      async () => branding.logo_url,
      async () => branding.kitchen_logo_url,
      async () => {
        const [[a]] = await pool.query('SELECT icon_url, logo_url FROM epos_loyalty_app WHERE office = ?', [office]);
        return a && (a.icon_url || a.logo_url);
      },
      async () => {
        const [[d]] = await pool.query(
          'SELECT d.logo_url FROM dinein_venue d JOIN offices o ON o.id = d.office_id WHERE o.contact_email = ?',
          [office]
        );
        return d && d.logo_url;
      },
    ];
    for (const t of tries) {
      try {
        const v = String((await t()) || '').trim();
        if (v) return v;
      } catch (e) {
        if (e.code !== 'ER_NO_SUCH_TABLE' && e.code !== 'ER_BAD_FIELD_ERROR') throw e;
      }
    }
    try {
      const [[live]] = await pool.query(
        `SELECT l.contact_email FROM offices d JOIN offices l ON l.id = d.demo_of
          WHERE d.contact_email = ? AND l.contact_email <> ?`,
        [office, office]
      );
      if (live) {
        const [[b]] = await pool.query('SELECT * FROM epos_branding WHERE office = ?', [live.contact_email]);
        return venueMark(live.contact_email, b || {});
      }
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
    }
    return null;
  }

  /** Create-or-update the caller's branding. */
  router.put('/branding', auth, async (req, res, next) => {
    try {
      const email = await tenantEmail(req);

      // Only known columns, so the body cannot reach anything it should not.
      const given = BRANDING_FIELDS.filter((f) =>
        Object.prototype.hasOwnProperty.call(req.body, f)
      );

      const values = given.map((f) => {
        const v = req.body[f];
        if (f === 'paper_width_mm') {
          // Anything other than the two real roll widths is a mistake.
          return Number(v) === 58 ? 58 : 80;
        }
        if (f.startsWith('show_') || f === 'kitchen_beep') return v && v !== '0' ? 1 : 0;
        if (f === 'print_cut') return ['full', 'partial', 'none'].includes(v) ? v : 'full';
        if (f === 'print_feed_lines') {
          const n = Number.parseInt(v, 10);
          return Number.isFinite(n) ? Math.min(12, Math.max(0, n)) : 5;
        }
        if (f === 'logo_url') return v || null;
        return v == null ? '' : String(v);
      });

      const cols = ['office', ...given];
      const params = [email, ...values];
      const update = given.map((f) => `\`${f}\` = VALUES(\`${f}\`)`);

      await pool.execute(
        `INSERT INTO epos_branding (${cols.map((c) => `\`${c}\``).join(', ')})
         VALUES (${cols.map(() => '?').join(', ')})
         ${update.length ? `ON DUPLICATE KEY UPDATE ${update.join(', ')}` : ''}`,
        params
      );

      const [[row]] = await pool.query(
        'SELECT * FROM epos_branding WHERE office = ?',
        [email]
      );
      // Tills cache branding; tell them it moved so receipts change without
      // anyone restarting a terminal.
      broadcast({ type: 'branding' });
      res.json(row);
    } catch (e) {
      next(e);
    }
  });

  // ---- Till behaviour: idle screen & staff sign-off -----------------------
  //
  // How the terminal behaves *between* sales, as opposed to what it prints
  // around one. One row per office, created on first save.

  /** Columns the till-behaviour editor may write. */
  /**
   * The printer slots a venue can name, in the order they are shown. The
   * receipt printer is last because that is where it was asked for, and
   * because a venue reading this list is nearly always looking for a kitchen
   * station.
   */
  const PRINTER_SLOTS = ['kp1', 'kp2', 'kp3', 'kp4', 'kp5', 'kp6', 'receipt'];
  const PRINTER_NAME_FIELDS = PRINTER_SLOTS.map((s) => `printer_name_${s}`);

  /**
   * Where each kitchen station's tickets come out: a printer, a Vesopa EPOS
   * Kitchen screen, or both.
   *
   * On this row rather than in a table of its own for the same reason the
   * printer *names* are: the till already fetches this row on startup and
   * re-polls it, and the till-settings broadcast already cache-busts it on
   * every terminal. Six short strings do not justify their own sync.
   *
   * The receipt printer has no mode. It is a routing destination — a product
   * routed there prints at the counter, which is the point of it — but it is
   * not a kitchen station, so it is deliberately absent from this list while
   * being present in the one above.
   */
  const KITCHEN_MODE_FIELDS = PRINTER_SLOTS
    .filter((s) => s !== 'receipt')
    .map((s) => `kitchen_mode_${s}`);

  const KITCHEN_MODES = ['printer', 'screen', 'both'];

  /**
   * A product's barcode, or null.
   *
   * Trimmed and stripped of everything a scanner would not type. A wedge
   * scanner sends the code and a Return, and the Return is not part of the
   * code — a barcode stored with trailing whitespace matches nothing at the
   * counter and there is no way to see why by looking at it.
   *
   * Blank is null and not an empty string, so a second product with no barcode
   * does not collide with the first under any future unique key, and so
   * "has a barcode" is a question the database can answer.
   */
  function barcode(value) {
    const code = String(value ?? '').replace(/[^0-9A-Za-z-]/g, '').slice(0, 64);
    return code || null;
  }

  /**
   * Which app may interrupt somebody, and whether it may make a noise.
   *
   * Named once and spread into both the whitelist and the defaults, so a
   * column added here cannot be accepted by the save and then missing from the
   * read — which is how a switch ends up appearing to reset itself.
   *
   * See schema_till_notifications.sql for what each one governs and for the
   * rule that combines them with each app's local toggle.
   */
  const NOTIFY_FIELDS = [
    'notify_master',
    'notify_till_dinein_new',
    'notify_kitchen_dinein_new',
    'notify_kitchen_ticket_new',
    'notify_till_sound',
    'notify_kitchen_sound',
    'notify_display_enabled',
  ];

  const TILL_FIELDS = [
    'idle_enabled', 'idle_image_url', 'idle_after_sale', 'idle_require_pin',
    'idle_message', 'signoff_seconds', 'change_window_seconds',
    'receipt_auto_print', 'buttons_show_prices', 'font_family',
    'price_level_names', 'consolidate_lines', 'cash_declaration',
    // What the screen facing the customer says above their name, and whether
    // it names them at all. See schema_till_customer_display.sql.
    'customer_display_greeting', 'customer_display_show_member',
    ...NOTIFY_FIELDS,
    ...PRINTER_NAME_FIELDS,
    ...KITCHEN_MODE_FIELDS,
  ];

  /** JSON.parse that answers null instead of throwing. */
  function safeJson(text) {
    try {
      return JSON.parse(text);
    } catch {
      return null;
    }
  }

  const TILL_DEFAULTS = {
    idle_enabled: 1,
    idle_image_url: null,
    idle_after_sale: 1,
    idle_require_pin: 1,
    idle_message: 'Touch to begin',
    signoff_seconds: 180,
    change_window_seconds: 30,
    // Off by default, and deliberately: the till no longer asks whether the
    // customer wants a receipt, so leaving this on would have every venue
    // that upgrades start printing paper for every sale without being asked.
    // A venue that wants one every time switches it on once.
    receipt_auto_print: 0,
    // What every till has always done: tap Carling three times and the bill
    // says "3  Carling". A venue that wants a line each turns it off.
    consolidate_lines: 1,
    // Never ask, which is what every till does today. See
    // schema_till_consolidate.sql for what the other two values mean.
    cash_declaration: 'off',
    // Null, not 'Welcome'. An empty greeting means "use the built-in one", so
    // a venue that clears the box gets the default back rather than being left
    // with a field it cannot empty. Same rule as the printer names above.
    customer_display_greeting: null,
    // On, because a customer display with a greeting and no name on it is a
    // screen that says "Welcome" to nobody. A venue that would rather not put
    // a name on a screen the queue can read turns it off.
    customer_display_show_member: 1,
    // On, except the customer display — it faces a queue, and the person who
    // needs to know a QR order has landed is behind the counter.
    notify_master: 1,
    notify_till_dinein_new: 1,
    notify_kitchen_dinein_new: 1,
    notify_kitchen_ticket_new: 1,
    notify_till_sound: 1,
    notify_kitchen_sound: 1,
    notify_display_enabled: 0,
    buttons_show_prices: 1,
    // Null means the app's own typeface, which is what every till wears today.
    // A venue picks one once and every terminal follows; see src/fonts.js.
    font_family: null,
    // Null, not "KP 1". An empty name means "use the built-in label", so a
    // venue that never opens this screen sees exactly what it always saw —
    // and a venue that later clears a name gets the default back rather than
    // an empty chip.
    ...Object.fromEntries(PRINTER_NAME_FIELDS.map((f) => [f, null])),
    // Every station on a printer, which is what every venue does today. A
    // venue that upgrades and never opens the kitchen page prints exactly as
    // it did yesterday.
    ...Object.fromEntries(KITCHEN_MODE_FIELDS.map((f) => [f, 'printer'])),
  };

  /**
   * Clamp the sign-off timer to something a shift can actually work with.
   *
   * 0 disables it. Below ~20s the till would lock while a clerk was still
   * reading the screen; above an hour it has stopped being a security measure
   * and the venue may as well switch it off honestly.
   */
  function signoffSeconds(v) {
    const n = Number(v);
    if (!Number.isFinite(n) || n <= 0) return 0;
    return Math.min(3600, Math.max(20, Math.round(n)));
  }

  /**
   * Clamp how long the change box stays up before the till signs off.
   *
   * 0 means "wait for a tap", the behaviour before this setting existed. The
   * floor is 5 seconds rather than 20: unlike the sign-off timer this one is
   * counting down in front of a customer who is being handed money, and a venue
   * that wants it brisk should be allowed to have it brisk. The ceiling is five
   * minutes — past that it is not a change window, it is the till being left.
   */
  function changeWindowSeconds(v) {
    const n = Number(v);
    if (!Number.isFinite(n) || n <= 0) return 0;
    return Math.min(300, Math.max(5, Math.round(n)));
  }

  /**
   * The currency the back office shows money in: Pound, Euro or Dollar
   * (owner, 2026-12-11: "Only add three currencies for now"). Its own small
   * table, apart from the venue's country (bo_venue_region), which also sets
   * VAT and how cards are paid: this changes only how amounts are written.
   */
  const CURRENCIES = { GBP: '£', EUR: '€', USD: '$' };
  let currencyTable = false;
  async function currencyReady() {
    if (currencyTable) return;
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_venue_currency (
      office VARCHAR(255) NOT NULL PRIMARY KEY,
      currency CHAR(3) NOT NULL DEFAULT 'GBP',
      updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    currencyTable = true;
  }
  router.get('/venue-currency', auth, async (req, res, next) => {
    try {
      await currencyReady();
      const office = await tenantEmail(req);
      const [[row]] = await pool.query('SELECT currency FROM bo_venue_currency WHERE office = ?', [office]);
      const currency = row && CURRENCIES[row.currency] ? row.currency : 'GBP';
      res.json({ currency, symbol: CURRENCIES[currency], choices: Object.entries(CURRENCIES).map(([code, symbol]) => ({ code, symbol })) });
    } catch (e) {
      next(e);
    }
  });
  router.put('/venue-currency', auth, async (req, res, next) => {
    try {
      const currency = String((req.body && req.body.currency) || '').toUpperCase();
      if (!CURRENCIES[currency]) return res.status(400).json({ error: 'Choose Pound (GBP), Euro (EUR) or Dollar (USD).' });
      await currencyReady();
      const office = await tenantEmail(req);
      await pool.query(
        'INSERT INTO bo_venue_currency (office, currency) VALUES (?, ?) ON DUPLICATE KEY UPDATE currency = VALUES(currency)',
        [office, currency]
      );
      res.json({ currency, symbol: CURRENCIES[currency] });
    } catch (e) {
      next(e);
    }
  });

  router.get('/till-settings', auth, async (req, res, next) => {
    try {
      const email = await tenantEmail(req);
      const [[row]] = await pool.query(
        'SELECT * FROM epos_till_settings WHERE office = ?',
        [email]
      );
      res.json(row || { office: email, ...TILL_DEFAULTS });
    } catch (e) {
      next(e);
    }
  });

  /**
   * The till's copy. Unauthenticated like branding: it says which picture to
   * show between sales and how long to wait before locking, which is not a
   * credential. The staff list this pairs with is *not* public — see
   * /till/staff, which needs a terminal token.
   */
  router.get('/till-settings/public', async (req, res, next) => {
    try {
      const office = String(req.query.office || '').trim();
      if (!office) return res.status(400).json({ error: 'office is required' });
      const [[row]] = await pool.query(
        'SELECT * FROM epos_till_settings WHERE office = ?',
        [office]
      );
      res.json(row || { office, ...TILL_DEFAULTS });
    } catch (e) {
      next(e);
    }
  });

  router.put('/till-settings', auth, async (req, res, next) => {
    try {
      const email = await tenantEmail(req);

      const given = TILL_FIELDS.filter((f) =>
        Object.prototype.hasOwnProperty.call(req.body, f)
      );

      const values = given.map((f) => {
        const v = req.body[f];
        if (f === 'signoff_seconds') return signoffSeconds(v);
        if (f === 'change_window_seconds') return changeWindowSeconds(v);
        if (f === 'idle_image_url') {
          // Same rule as the note-key images: the picture has to live here, or
          // a till with no route to the open internet shows a broken frame.
          const url = v ? String(v) : null;
          if (url && !/^\/(uploads|assets)\//.test(url)) return null;
          return url;
        }
        if (
          f === 'receipt_auto_print' ||
          f === 'buttons_show_prices' ||
          f === 'consolidate_lines' ||
          NOTIFY_FIELDS.includes(f)
        ) {
          return v ? 1 : 0;
        }
        // One of three ways of counting the drawer, and nothing else. Anything
        // unrecognised is 'off' rather than stored: a till reading a value it
        // does not understand would either invent a way of counting money or
        // refuse to close the day, and both are worse than not asking.
        if (f === 'cash_declaration') {
          const mode = String(v ?? '').trim().toLowerCase();
          return ['off', 'total', 'count'].includes(mode) ? mode : 'off';
        }
        // A font slug, or null for the app's own. Not checked against the
        // catalogue here for the same reason a button's is not — see
        // cleanFontFamily in src/screens.js. Blank clears it.
        if (f === 'font_family') {
          const slug = String(v ?? '')
            .trim()
            .toLowerCase()
            .replace(/[^a-z0-9-]/g, '')
            .slice(0, 64);
          return slug || null;
        }
        // A printer name is free text, trimmed, and blank means "no name" —
        // stored as NULL so the till falls back to the built-in label rather
        // than showing a station with an empty string for a name.
        if (f.startsWith('printer_name_')) {
          const name = String(v ?? '').trim().slice(0, 40);
          return name || null;
        }
        // What this venue calls Price 2 to Price 6 — "Happy Hour", "Staff",
        // "Function Room". Stored as JSON keyed by the level, because a till
        // key labelled "Price 2" tells a clerk nothing.
        //
        // Only levels 2-6 are nameable. Price 1 is the price, and a venue that
        // renamed it would have a product form whose first field agreed with
        // nothing else in the system.
        if (f === 'price_level_names') {
          if (v === null || v === undefined || v === '') return null;
          const source = typeof v === 'string' ? safeJson(v) : v;
          if (!source || typeof source !== 'object') return null;
          const names = {};
          for (const level of [2, 3, 4, 5, 6]) {
            const name = String(source[level] ?? source[`${level}`] ?? '')
              .trim()
              .slice(0, 40);
            if (name) names[level] = name;
          }
          return Object.keys(names).length ? JSON.stringify(names) : null;
        }
        // Anything unrecognised becomes 'printer'. A back office sent a mode
        // it does not know about must leave the kitchen printing, not leave it
        // silent — the failure of the safe default is paper nobody wanted, and
        // of the other one is food nobody cooks.
        if (f.startsWith('kitchen_mode_')) {
          return KITCHEN_MODES.includes(v) ? v : 'printer';
        }
        if (f.startsWith('idle_') && f !== 'idle_message') return v ? 1 : 0;
        return v == null ? '' : String(v);
      });

      const cols = ['office', ...given];
      const params = [email, ...values];
      const update = given.map((f) => `\`${f}\` = VALUES(\`${f}\`)`);

      await pool.execute(
        `INSERT INTO epos_till_settings (${cols.map((c) => `\`${c}\``).join(', ')})
         VALUES (${cols.map(() => '?').join(', ')})
         ${update.length ? `ON DUPLICATE KEY UPDATE ${update.join(', ')}` : ''}`,
        params
      );

      const [[row]] = await pool.query(
        'SELECT * FROM epos_till_settings WHERE office = ?',
        [email]
      );
      // Tills cache this; tell them it moved so a new idle picture appears
      // without anyone restarting a terminal.
      broadcast({ type: 'till-settings' });
      res.json(row);
    } catch (e) {
      next(e);
    }
  });

  /** Upload an idle-screen background; returns the URL to store on the row. */
  router.post('/till-settings/idle-image', auth, (req, res) => {
    upload.single('image')(req, res, (err) => {
      if (err) return res.status(400).json({ error: err.message });
      if (!req.file) return res.status(400).json({ error: 'No file' });
      res.status(201).json({ url: `/uploads/${req.file.filename}` });
    });
  });

  /** Upload a venue logo; returns the URL to store on the branding row. */
  router.post('/branding/logo', auth, (req, res) => {
    upload.single('image')(req, res, (err) => {
      if (err) return res.status(400).json({ error: err.message });
      if (!req.file) return res.status(400).json({ error: 'No file' });
      res.status(201).json({ url: `/uploads/${req.file.filename}` });
    });
  });

  /** Upload a product image; returns the URL to store on the product. */
  router.post(
    '/product-image',
    auth,
    (req, res) => {
      upload.single('image')(req, res, (err) => {
        if (err) return res.status(400).json({ error: err.message });
        if (!req.file) return res.status(400).json({ error: 'No file' });
        res.status(201).json({ url: `/uploads/${req.file.filename}` });
      });
    }
  );

  /**
   * Upload a customer's photograph; returns the URL to store on the customer.
   *
   * A route of its own rather than a second caller of `/product-image`, and
   * that is worth a sentence: they are the same upload today, and they are not
   * the same *thing*. One is a picture of a burger and the other is a
   * photograph of a person, which a venue has to be able to find, replace and
   * delete on request — so the two want to be separable later without a
   * migration of every URL in the database.
   */
  router.post('/customer-photo', auth, (req, res) => {
    upload.single('image')(req, res, (err) => {
      if (err) return res.status(400).json({ error: err.message });
      if (!req.file) return res.status(400).json({ error: 'No file' });
      res.status(201).json({ url: `/uploads/${req.file.filename}` });
    });
  });

  // Departments & groups are served by the programming router's CRUD factory
  // (with sort_order, edit and reorder). They used to have read-only handlers
  // here; removed so the fuller routes are not shadowed by mount order.

  // ---- Staff --------------------------------------------------------------
  //
  // Still stored in `bo_clarks`, which predates both apps and which vesopa_web's
  // admin panel also writes to — so the table keeps its name while the UI calls
  // these people Staff. Both paths are served: /staff is what the back office
  // now calls, /clerks stays so nothing already pointing at it breaks.
  //
  const STAFF_PATHS = ['/staff', '/clerks'];

  /**
   * Exactly four digits.
   *
   * Not "four or more": the till's PIN pad submits as soon as the fourth digit
   * lands, which is what makes signing on a one-second act. A five-digit PIN
   * would be checked after four and fail, so allowing one only lets a manager
   * create a staff member who can never sign in.
   */
  function validPin(pin) {
    return /^\d{4}$/.test(String(pin || ''));
  }

  /**
   * The staff list, PIN included.
   *
   * The PIN *is* returned here, unlike everywhere else a credential appears in
   * this API. That is a deliberate decision, not an oversight: a manager has to
   * be able to read a PIN back to the member of staff who forgot it, and this
   * page is already behind a back-office sign-in and scoped to one office. It is
   * a door code, not a password — nothing but a till accepts it.
   */
  router.get(STAFF_PATHS, auth, async (req, res, next) => {
    try {
      const email = scope(req, await tenantEmail(req));

      // `permission_group_id` arrives with schema_permissions.sql, and
      // deploy.sh applies migrations only when asked. Tried and fallen back
      // from rather than assumed, exactly as `member_no` is above: naming a
      // column that is not there yet takes the whole staff page down for the
      // sake of one field nobody has filled in.
      const WITH_GROUP = `
        SELECT c.id, c.pluid, c.clark_name, c.pin_code,
               COALESCE(c.active, 1) AS active,
               c.permission_group_id,
               g.name AS permission_group
          FROM bo_clarks c
          LEFT JOIN epos_permission_groups g
                 ON g.id = c.permission_group_id AND g.email = c.email
         WHERE c.email = ?
         ORDER BY c.pluid, c.clark_name`;

      // Training accounts (schema_staff_training.sql). Its own step, tried first,
      // so a database without the column loses only the badge.
      const WITH_TRAINING = WITH_GROUP.replace(
        'COALESCE(c.active, 1) AS active,',
        'COALESCE(c.active, 1) AS active, COALESCE(c.training, 0) AS training,'
      );

      // The hourly rate (schema_till_events.sql, 1.8.0.0), for the wage
      // reports. Tried first; a database without it loses only the column.
      const WITH_RATE = WITH_TRAINING.replace(
        'COALESCE(c.training, 0) AS training,',
        'COALESCE(c.training, 0) AS training, c.hourly_rate,'
      );

      const WITHOUT_GROUP = `
        SELECT id, pluid, clark_name, pin_code, COALESCE(active, 1) AS active
          FROM bo_clarks WHERE email = ?
         ORDER BY pluid, clark_name`;

      const missing = (e) =>
        e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE';
      let rows;
      try {
        [rows] = await pool.query(WITH_RATE, [email]);
      } catch (eRate) {
        if (!missing(eRate)) throw eRate;
        try {
          [rows] = await pool.query(WITH_TRAINING, [email]);
        } catch (e0) {
          if (!missing(e0)) throw e0;
          try {
            [rows] = await pool.query(WITH_GROUP, [email]);
          } catch (e) {
            if (!missing(e)) throw e;
            [rows] = await pool.query(WITHOUT_GROUP, [email]);
          }
        }
      }
      rows = await withDefaultScreens(pool, email, rows);
      rows = await withPhotos(pool, email, rows);
      res.json(rows.map((r) => ({ ...r, training: Number(r.training) === 1 })));
    } catch (e) {
      next(e);
    }
  });

  /**
   * The permission group a clerk belongs to, as a value to store.
   *
   * Null is not "no permissions", it is "as before" — see src/permissions.js.
   * A blank in the form therefore has to reach the database as NULL and not as
   * 0, which would be a foreign key to a group that does not exist.
   */
  function groupId(body) {
    const raw = body?.permission_group_id;
    if (raw === undefined || raw === null || raw === '') return null;
    const id = Number(raw);
    return Number.isInteger(id) && id > 0 ? id : null;
  }

  /**
   * What a member of staff costs an hour, written after the row is saved.
   *
   * Its own statement rather than another branch of the insert's fallback
   * chain, which is four deep already. Only when the form sent the field, so
   * an older tab cannot blank a rate; blank means NULL, which the wage
   * reports read as "no rate set" and say so. A database without the column
   * loses the rate and nothing else.
   */
  async function saveHourlyRate(email, id, body) {
    if (!body || !('hourly_rate' in body)) return;
    const raw = body.hourly_rate;
    const rate = raw === '' || raw === null || raw === undefined ? null : Number(raw);
    if (rate !== null && (!Number.isFinite(rate) || rate < 0)) return;
    try {
      await pool.execute('UPDATE bo_clarks SET hourly_rate = ? WHERE id = ? AND email = ?', [rate, id, email]);
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
    }
  }

  /**
   * The screen this clerk starts on, written after the row is saved, like the
   * hourly rate. Only an epos_screens row of this venue's is accepted; blank
   * means "wherever the till already is".
   */
  /**
   * The staff member's photo (schema_staff_photo.sql), shown on the till and
   * in Vesopa Go once they sign on. Only a picture this server handed out, or
   * an https address; blank removes it. A database without the column loses
   * the photo and nothing else.
   */
  async function savePhoto(email, id, body) {
    if (!body || !('photo_url' in body)) return;
    const url = String(body.photo_url || '').trim();
    const ok = /^(\/uploads\/|https:\/\/)[^\s"'<>]{1,480}$/.test(url) ? url : null;
    try {
      await pool.execute('UPDATE bo_clarks SET photo_url = ? WHERE id = ? AND email = ?', [ok, id, email]);
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
    }
  }

  async function saveDefaultScreen(email, id, body) {
    if (!body || !('default_screen_id' in body)) return;
    const raw = body.default_screen_id;
    let screen = raw === '' || raw === null || raw === undefined ? null : Number(raw);
    if (screen !== null && !(Number.isInteger(screen) && screen > 0)) return;
    try {
      if (screen !== null) {
        const [[ok]] = await pool.query('SELECT id FROM epos_screens WHERE id = ? AND office = ?', [screen, email]);
        if (!ok) screen = null;
      }
      await pool.execute('UPDATE bo_clarks SET default_screen_id = ? WHERE id = ? AND email = ?', [screen, id, email]);
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR' && e.code !== 'ER_NO_SUCH_TABLE') throw e;
    }
  }

  router.post(STAFF_PATHS, auth, async (req, res, next) => {
    const { clark_name, pin_code, pluid, active } = req.body;
    if (!clark_name || !pin_code) {
      return res.status(400).json({ error: 'Name and PIN are required' });
    }
    if (!validPin(pin_code)) {
      return res
        .status(400)
        .json({ error: 'A PIN must be exactly 4 digits, numbers only.' });
    }
    try {
      const email = await tenantEmail(req);

      // Two people on one PIN means the till cannot tell them apart, and every
      // sale either of them rings up is attributed to whichever row was found
      // first. Refused rather than silently mis-attributed.
      const [[clash]] = await pool.query(
        'SELECT clark_name FROM bo_clarks WHERE email = ? AND pin_code = ?',
        [email, String(pin_code)]
      );
      if (clash) {
        return res.status(409).json({
          error: `That PIN is already in use by ${clash.clark_name}.`,
        });
      }

      const values = [email, pluid ?? 0, clark_name, pin_code, active === 0 ? 0 : 1];

      // A training account is asked for explicitly and never implied: every
      // other way into this route creates somebody who sells for real.
      const trainee = req.body.training === true || req.body.training === 1;

      let result;
      try {
        [result] = await pool.execute(
          `INSERT INTO bo_clarks
             (email, pluid, clark_name, pin_code, active, permission_group_id,
              training)
           VALUES (?, ?, ?, ?, ?, ?, ?)`,
          [...values, groupId(req.body), trainee ? 1 : 0]
        );
      } catch (e0) {
        if (e0.code !== 'ER_BAD_FIELD_ERROR') throw e0;
        if (trainee) {
          // Refused rather than quietly created as a real clerk: a "training"
          // account that sells for real is the one outcome worse than none.
          return res.status(503).json({
            error: 'Training accounts are not available yet on this server.',
          });
        }
        try {
          [result] = await pool.execute(
            `INSERT INTO bo_clarks
               (email, pluid, clark_name, pin_code, active, permission_group_id)
             VALUES (?, ?, ?, ?, ?, ?)`,
            [...values, groupId(req.body)]
          );
        } catch (e) {
          if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
          [result] = await pool.execute(
            `INSERT INTO bo_clarks (email, pluid, clark_name, pin_code, active)
             VALUES (?, ?, ?, ?, ?)`,
            values
          );
        }
      }
      await saveHourlyRate(email, result.insertId, req.body);
      await saveDefaultScreen(email, result.insertId, req.body);
      await savePhoto(email, result.insertId, req.body);
      broadcast({ type: 'staff.updated' });
      res.status(201).json({ id: result.insertId });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Edit a clerk. The PIN is only overwritten when a new one is supplied —
   * blank means "leave the existing PIN", so a manager fixing a typo in a name
   * does not have to know or re-enter the operator's PIN.
   */
  router.put(
    STAFF_PATHS.map((p) => `${p}/:id`),
    auth,
    async (req, res, next) => {
    const { clark_name, pin_code, pluid, active } = req.body || {};
    if (!clark_name) {
      return res.status(400).json({ error: 'Name is required' });
    }
    if (pin_code && !validPin(pin_code)) {
      return res
        .status(400)
        .json({ error: 'A PIN must be exactly 4 digits, numbers only.' });
    }
    try {
      const email = await tenantEmail(req);

      if (pin_code) {
        const [[clash]] = await pool.query(
          `SELECT clark_name FROM bo_clarks
           WHERE email = ? AND pin_code = ? AND id <> ?`,
          [email, String(pin_code), req.params.id]
        );
        if (clash) {
          return res.status(409).json({
            error: `That PIN is already in use by ${clash.clark_name}.`,
          });
        }
      }

      const sets = ['clark_name = ?', 'pluid = ?'];
      const params = [clark_name, pluid ?? 0];
      if (pin_code) {
        sets.push('pin_code = ?');
        params.push(pin_code);
      }
      if (active !== undefined) {
        sets.push('active = ?');
        params.push(active ? 1 : 0);
      }
      // Only when the form sent it, like the group below: an older tab or the
      // import must never turn a trainee into a real clerk, or the reverse.
      if (req.body && 'training' in req.body) {
        sets.push('training = ?');
        params.push(req.body.training === true || req.body.training === 1 ? 1 : 0);
      }

      // Only when the form sent the field. A caller that does not know about
      // permission groups — an older browser tab, the import — must not clear
      // the group off everybody it touches.
      const setsWithGroup = [...sets];
      const paramsWithGroup = [...params];
      if (req.body && 'permission_group_id' in req.body) {
        setsWithGroup.push('permission_group_id = ?');
        paramsWithGroup.push(groupId(req.body));
      }

      params.push(req.params.id, email);
      paramsWithGroup.push(req.params.id, email);

      let r;
      try {
        [r] = await pool.execute(
          `UPDATE bo_clarks SET ${setsWithGroup.join(', ')} WHERE id = ? AND email = ?`,
          paramsWithGroup
        );
      } catch (e) {
        if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        [r] = await pool.execute(
          `UPDATE bo_clarks SET ${sets.join(', ')} WHERE id = ? AND email = ?`,
          params
        );
      }
      if (r.affectedRows === 0) {
        return res.status(404).json({ error: 'No such staff member' });
      }
      await saveHourlyRate(email, req.params.id, req.body);
      await saveDefaultScreen(email, req.params.id, req.body);
      await savePhoto(email, req.params.id, req.body);
      broadcast({ type: 'staff.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  }
  );

  router.delete(
    STAFF_PATHS.map((p) => `${p}/:id`),
    auth,
    async (req, res, next) => {
      try {
        const [r] = await pool.execute(
          'DELETE FROM bo_clarks WHERE id = ? AND email = ?',
          [req.params.id, await tenantEmail(req)]
        );
        if (r.affectedRows === 0) {
          return res.status(404).json({ error: 'No such staff member' });
        }
        broadcast({ type: 'staff.updated' });
        res.json({ ok: true });
      } catch (e) {
        next(e);
      }
    }
  );

  // ---- Back-office users (managers / employees) ---------------------------

  /**
   * The people who can sign into the back office, as opposed to clerks, who
   * only have a till PIN.
   *
   * An office user sees only their own office's users; the platform admin sees
   * everyone. Scoping this in SQL rather than in the UI is what actually stops
   * one customer reading another's staff list.
   */
  router.get('/users', auth, async (req, res, next) => {
    try {
      const admin = req.user.role === 'admin';
      const withRole =
        // `staff_id` is the till operator this login belongs to, when there is
        // one. Matched on name and not on email, because bo_clarks.email is the
        // OFFICE key -- the tenant column, shared by every clerk in the venue --
        // and no personal address is held for a clerk anywhere. So the name is
        // the only thing the two records have in common, and a venue with two
        // people of the same name gets the lower id rather than a guess.
        //
        // Collated on both sides for the reason wallet.js documents at length:
        // bo_clarks.email is utf8mb3 and offices.contact_email is utf8mb4, and
        // MariaDB refuses to compare them when the statement is prepared -- so
        // leaving this alone would 500 the user list for every venue, empty or
        // not. Converting in the query keeps a live ALTER off a shared table.
        `SELECT u.id, u.email, u.name, u.approved, u.role, u.office_id,
                u.role_id, r.display_name AS role_name,
                o.name AS office_name,
                (SELECT c.id FROM bo_clarks c
                  WHERE CONVERT(c.email USING utf8mb4) COLLATE utf8mb4_general_ci
                      = CONVERT(o.contact_email USING utf8mb4) COLLATE utf8mb4_general_ci
                    AND CONVERT(c.clark_name USING utf8mb4) COLLATE utf8mb4_general_ci
                      = CONVERT(u.name USING utf8mb4) COLLATE utf8mb4_general_ci
                  ORDER BY c.id LIMIT 1) AS staff_id
         FROM backoffice_users u
         LEFT JOIN offices o ON o.id = u.office_id
         LEFT JOIN bo_user_roles r ON r.id = u.role_id
         ${admin ? '' : 'WHERE u.office_id = ?'}
         ORDER BY o.name, u.name`;

      // `role_id` arrives with schema_permissions.sql and deploy.sh applies
      // migrations only when asked, so this is tried and fallen back from
      // rather than assumed. The user list is how a locked-out manager gets
      // back in; it must not be the page that breaks on a half-migrated
      // database.
      const WITHOUT_ROLE = withRole
        .replace('u.role_id, r.display_name AS role_name,\n                ', '')
        .replace('LEFT JOIN bo_user_roles r ON r.id = u.role_id\n         ', '');

      let rows;
      try {
        [rows] = await pool.query(withRole, admin ? [] : [req.user.officeId]);
      } catch (e) {
        if (e.code !== 'ER_BAD_FIELD_ERROR' && e.code !== 'ER_NO_SUCH_TABLE') throw e;
        [rows] = await pool.query(WITHOUT_ROLE, admin ? [] : [req.user.officeId]);
      }
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  router.post('/users', auth, async (req, res, next) => {
    const { email, name, approved } = req.body || {};
    let { password } = req.body || {};

    if (!email || !name) {
      return res.status(400).json({ error: 'Name and email are required' });
    }

    /*
     * NO PASSWORD IS ASKED FOR WHEN VESOPA IS THE ONLY WAY IN.
     *
     * With `VESOPA_AUTH_BACKOFFICE_ONLY` on, the password form is not rendered
     * and no password can ever be used — so demanding one here means a manager
     * inventing a secret, typing it twice, and sending it to a colleague over
     * WhatsApp for a door that is not there. That is not a smaller risk than no
     * password; it is a real credential in a chat log for nothing.
     *
     * The column is NOT NULL and the hash is what stops the row being a way in
     * if the flag is ever turned back off, so it is filled with random bytes
     * that are hashed and then thrown away. Nobody knows it, including us.
     */
    if (!password) {
      if (!VESOPA_ONLY) {
        return res.status(400).json({ error: 'Name, email and password are required' });
      }
      password = crypto.randomBytes(32).toString('base64url');
    }

    // A non-admin can only add people to their own office — never to someone
    // else's, and never as a platform admin.
    const officeId =
      req.user.role === 'admin'
        ? req.body.office_id || null
        : req.user.officeId;

    try {
      const hash = await bcrypt.hash(password, 12);
      const values = [email, hash, name, approved === false ? 'N' : 'Y', officeId];

      let r;
      try {
        [r] = await pool.execute(
          `INSERT INTO backoffice_users
             (email, password, name, approved, role, office_id, role_id)
           VALUES (?, ?, ?, ?, 'office', ?, ?)`,
          [...values, await roleFor(req, req.body?.role_id)]
        );
      } catch (e) {
        if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        [r] = await pool.execute(
          `INSERT INTO backoffice_users
             (email, password, name, approved, role, office_id)
           VALUES (?, ?, ?, ?, 'office', ?)`,
          values
        );
      }
      broadcast({ type: 'users.updated' });

      /*
       * INVITE THEM STRAIGHT AWAY, when Vesopa is how people sign in here.
       *
       * A staff row on its own is a person who cannot get in and has not been
       * told anything — and the manager has no reason to suspect a second step
       * exists, because from their side they have just added somebody. So the
       * invitation goes with the row.
       *
       * Its failure is REPORTED, NOT THROWN. The user has been created and
       * that must stand; what an unreachable Vesopa costs is one press of
       * "Invite through Vesopa" on the row that is now in the list.
       */
      let invited = null;
      if (VESOPA_SIGN_IN) {
        invited = await inviteToVesopa({
          email,
          message: `You have been added to the back office for ${req.user.officeName || 'your venue'}.`,
        });
      }

      res.status(201).json({
        id: r.insertId,
        invited: invited ? invited.ok : null,
        invite_error: invited && !invited.ok ? invited.error : undefined,
      });
    } catch (e) {
      if (e.code === 'ER_DUP_ENTRY') {
        return res.status(409).json({ error: 'That email is already in use' });
      }
      next(e);
    }
  });

  /**
   * Send — or re-send — the Vesopa invitation for somebody already on the list.
   *
   * The row and the invitation are separate things and either can exist without
   * the other: somebody added before Vesopa sign-in was switched on has a row
   * and no invitation, and somebody who deleted the email has a row and a dead
   * one. This is the button for both.
   *
   * `mayEditPeople`, the same permission as changing a role. Sending an
   * invitation decides who may hold an account here, which is the same kind of
   * decision.
   */
  router.post('/users/:id/vesopa-invite', mayEditPeople, async (req, res, next) => {
    try {
      if (!VESOPA_SIGN_IN) {
        return res.status(400).json({ error: 'Vesopa sign-in is not switched on here.' });
      }

      const [rows] = await pool.execute(
        'SELECT email, name, office_id, role FROM backoffice_users WHERE id = ?',
        [req.params.id],
      );
      const person = rows[0];
      if (!person) return res.status(404).json({ error: 'No such user' });

      // The same isolation as every other route here: an office manager acts
      // on their own office and nobody else's.
      if (req.user.role !== 'admin' && person.office_id !== req.user.officeId) {
        return res.status(403).json({ error: 'That user is not in your office' });
      }

      const result = await inviteToVesopa({
        email: person.email,
        message: `You have been added to the back office for ${req.user.officeName || 'your venue'}.`,
      });
      if (!result.ok) return res.status(502).json({ error: result.error });

      return res.json({ ok: true, expires_in_days: result.expiresInDays });
    } catch (e) {
      return next(e);
    }
  });

  /**
   * The role to store, checked against the caller's own office.
   *
   * Null for "no role", which means unrestricted — see src/permissions.js. The
   * office check is the point: without it a manager of one venue could hand
   * their user a role belonging to another, and roles are the thing that
   * decides what the back office will show.
   */
  async function roleFor(req, raw) {
    if (raw === undefined || raw === null || raw === '') return null;
    const id = Number(raw);
    if (!Number.isInteger(id) || id <= 0) return null;

    const [[role]] = await pool.query(
      'SELECT id FROM bo_user_roles WHERE id = ? AND email = ?',
      [id, await tenantEmail(req)]
    );
    return role ? id : null;
  }

  /**
   * Give somebody a role, or take it away.
   *
   * Separate from the rest of the user record because it is the one field that
   * changes what a person can reach, and a route that only ever touches it is
   * one whose guard is obvious.
   */
  router.put('/users/:id/role', mayEditPeople, async (req, res, next) => {
    try {
      const [[target]] = await pool.query(
        'SELECT office_id FROM backoffice_users WHERE id = ?',
        [req.params.id]
      );
      if (!target) return res.status(404).json({ error: 'No such user' });

      if (req.user.role !== 'admin' && target.office_id !== req.user.officeId) {
        return res.status(403).json({ error: 'Not your office' });
      }

      await pool.execute('UPDATE backoffice_users SET role_id = ? WHERE id = ?', [
        await roleFor(req, req.body?.role_id),
        req.params.id,
      ]);
      broadcast({ type: 'users.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** Reset someone's password. */
  router.post('/users/:id/password', auth, async (req, res, next) => {
    const { password } = req.body || {};
    if (!password || password.length < 6) {
      return res
        .status(400)
        .json({ error: 'Password must be at least 6 characters' });
    }
    try {
      const [[target]] = await pool.query(
        'SELECT office_id, role FROM backoffice_users WHERE id = ?',
        [req.params.id]
      );
      if (!target) return res.status(404).json({ error: 'No such user' });

      // Stop an office user resetting the password of anyone outside their
      // office — including the platform admin.
      if (
        req.user.role !== 'admin' &&
        target.office_id !== req.user.officeId
      ) {
        return res.status(403).json({ error: 'Not your office' });
      }

      const hash = await bcrypt.hash(password, 12);
      await pool.execute('UPDATE backoffice_users SET password = ? WHERE id = ?', [
        hash,
        req.params.id,
      ]);
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/users/:id', auth, async (req, res, next) => {
    try {
      const [[target]] = await pool.query(
        'SELECT office_id, role FROM backoffice_users WHERE id = ?',
        [req.params.id]
      );
      if (!target) return res.status(404).json({ error: 'No such user' });

      if (Number(req.params.id) === Number(req.user.sub)) {
        return res.status(400).json({ error: 'You cannot delete yourself' });
      }
      if (target.role === 'admin') {
        return res
          .status(403)
          .json({ error: 'The platform administrator cannot be deleted' });
      }
      if (req.user.role !== 'admin' && target.office_id !== req.user.officeId) {
        return res.status(403).json({ error: 'Not your office' });
      }

      await pool.execute('DELETE FROM backoffice_users WHERE id = ?', [
        req.params.id,
      ]);
      broadcast({ type: 'users.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- Live trading -------------------------------------------------------

  /**
   * Today's takings, for the dashboard.
   *
   * Scoped, like everything that reads `epos_orders`. This route once selected
   * the day's orders with no owner at all, so the dashboard of a venue that had
   * not yet opened showed whatever every other venue on the platform had taken
   * that morning.
   */
  router.get('/live', auth, async (req, res, next) => {
    try {
      const office = scope(req, await tenantEmail(req));
      const [[totals]] = await pool.query(
        `SELECT COUNT(*) AS orders,
                COALESCE(SUM(total_minor), 0) AS gross_minor,
                COALESCE(SUM(tax_minor), 0)   AS tax_minor
         FROM epos_orders
         WHERE email = ? AND DATE(closed_at) = CURDATE()`,
        [office]
      );
      const [recent] = await pool.query(
        // How each was paid, so the dashboard's live list reads like the
        // Bill Report (owner, 2026-12-11).
        `SELECT o.id, o.table_number, o.total_minor, o.closed_at,
                (SELECT GROUP_CONCAT(DISTINCT p.method ORDER BY p.method SEPARATOR ', ')
                   FROM epos_payments p WHERE p.order_id = o.id) AS methods
         FROM epos_orders o
         WHERE o.email = ? AND o.closed_at IS NOT NULL
         ORDER BY o.closed_at DESC, o.id DESC LIMIT 12`,
        [office]
      );
      const [byTender] = await pool.query(
        `SELECT p.method AS label, SUM(COALESCE(p.applied_minor, p.amount_minor)) AS amount_minor
         FROM epos_payments p
         JOIN epos_orders o ON o.id = p.order_id
         WHERE o.email = ? AND DATE(o.closed_at) = CURDATE()
         GROUP BY p.method
         ORDER BY amount_minor DESC`,
        [office]
      );
      const [byDept] = await pool.query(
        `SELECT COALESCE(pr.department_name, 'Other') AS label,
                SUM(l.unit_price_minor * l.quantity)  AS amount_minor
         FROM epos_order_lines l
         JOIN epos_orders o  ON o.id = l.order_id
         LEFT JOIN bo_products pr
                ON pr.pluid = l.plu_id AND pr.email = o.email
         WHERE o.email = ? AND DATE(o.closed_at) = CURDATE()
         GROUP BY label
         ORDER BY amount_minor DESC`,
        [office]
      );

      res.json({ ...totals, recent, by_tender: byTender, by_department: byDept });
    } catch (e) {
      next(e);
    }
  });

  /**
   * The report breakdowns. Not time-boxed to today — this is the history.
   *
   * Every bucket carries the office, including the two joins. `pluid` and
   * `pin_code` are unique within an office and not across the platform, so a
   * join on either alone hands one venue another venue's product, group and
   * staff names — a leak of the catalogue on top of the leak of the takings.
   */
  router.get('/reports', auth, async (req, res, next) => {
    try {
      const office = scope(req, await tenantEmail(req));
      const bucket = (labelExpr, joinProducts) => `
        SELECT ${labelExpr} AS label,
               SUM(l.unit_price_minor * l.quantity) AS amount_minor
        FROM epos_order_lines l
        JOIN epos_orders o ON o.id = l.order_id
        ${joinProducts
          ? 'LEFT JOIN bo_products pr ON pr.pluid = l.plu_id AND pr.email = o.email'
          : ''}
        WHERE o.email = ? AND o.closed_at IS NOT NULL
        GROUP BY label
        ORDER BY amount_minor DESC
        LIMIT 12`;

      const [groups] = await pool.query(
        bucket("COALESCE(pr.group_name, 'Ungrouped')", true), [office]
      );
      const [departments] = await pool.query(
        bucket("COALESCE(pr.department_name, 'Other')", true), [office]
      );
      const [plu] = await pool.query(bucket('l.name', false), [office]);

      const [clerks] = await pool.query(
        `SELECT COALESCE(c.clark_name, CONCAT('PIN ', o.clerk_pin), 'Unassigned') AS label,
                SUM(o.total_minor) AS amount_minor
         FROM epos_orders o
         LEFT JOIN bo_clarks c
                ON c.pin_code = o.clerk_pin AND c.email = o.email
         WHERE o.email = ? AND o.closed_at IS NOT NULL
         GROUP BY label
         ORDER BY amount_minor DESC
         LIMIT 12`,
        [office]
      );

      res.json({ groups, departments, plu, clerks });
    } catch (e) {
      next(e);
    }
  });

  // ---- Customers ----------------------------------------------------------

  router.get('/customers', auth, async (req, res, next) => {
    try {
      const email = scope(req, await tenantEmail(req));
      const q = req.query.q ? `%${req.query.q}%` : null;
      // A membership number is quoted without its card prefix, so a typed run
      // of digits is matched against the end of the card too.
      const digits = String(req.query.q || '').replace(/\s+/g, '');
      const tail = /^\d+$/.test(digits) ? `%${digits}` : null;
      // The page filters and selects in the browser, so it is sent the whole
      // book rather than the first 200 by name -- which is what made customer
      // 201 impossible to find. Bounded all the same.
      const limit = Math.min(Math.max(Number(req.query.limit) || 10000, 1), 20000);
      const where = `
         FROM epos_customers
         WHERE email_key = ?
         -- A member erased at their own request is kept only as an anonymous
         -- row for the tax records; it is never listed (owner, 2026-12-11).
         AND name <> 'Deleted member'
         ${q ? `AND (name LIKE ? OR phone LIKE ? OR email LIKE ? OR card_number LIKE ?${tail ? ' OR card_number LIKE ?' : ''})` : ''}
         ORDER BY name
         LIMIT ${limit}`;

      const columns = `id, name, phone, email, card_number, discount_type,
                discount_value, points_balance, notes,
                DATE_FORMAT(membership_expiry, '%Y-%m-%d') AS membership_expiry`;

      const params = q ? [email, q, q, q, q, ...(tail ? [tail] : [])] : [email];

      // `member_no` is added by schema_swipe_cards.sql, `photo_url` by
      // schema_membership.sql and the scheme columns by
      // schema_loyalty_schemes.sql, and deploy.ps1 applies the migrations only
      // when it is asked to. So they are tried and fallen back from rather
      // than assumed: naming a column that is not there yet is an error, not a
      // degraded response, and it would take this whole page down.
      const SCHEME_COLS = `scheme_id, marketing_opt_in, address_line1, address_line2, town, postcode,
                lifetime_spend_minor, visits, tier_name`;
      const ATTEMPTS = [
        `${columns}, member_no, photo_url, ${SCHEME_COLS}`,
        `${columns}, member_no, photo_url`,
        `${columns}, member_no`,
        `${columns}, photo_url`,
        columns,
      ];
      let rows;
      for (const select of ATTEMPTS) {
        try {
          [rows] = await pool.query(`SELECT ${select} ${where}`, params);
          break;
        } catch (e) {
          if (e.code !== 'ER_BAD_FIELD_ERROR' || select === columns) throw e;
        }
      }
      // Anyone whose deletion has been carried out is gone from the list, even
      // a row the erase did not rename (owner, 2026-12-11: "Deleted customers
      // shouldn't be shown ... auto clean").
      try {
        const [gone] = await pool.query(
          "SELECT customer_id FROM epos_privacy_requests WHERE office = ? AND status = 'completed'",
          [email]
        );
        if (gone.length) {
          const out = new Set(gone.map((g) => String(g.customer_id)));
          rows = rows.filter((r) => !out.has(String(r.id)));
        }
      } catch (e) {
        if (e.code !== 'ER_NO_SUCH_TABLE') console.warn('[customers] completed deletions:', e.code || e.message);
      }
      // Who has asked for their account to be deleted, and when it happens.
      try {
        const [asks] = await pool.query(
          `SELECT customer_id, status, mode, due_at, created_at FROM epos_privacy_requests
            WHERE office = ? AND status IN ('scheduled','awaiting_review','needs_attention','processing')`,
          [email]
        );
        const byId = new Map(asks.map((a) => [String(a.customer_id), a]));
        for (const r of rows) {
          const a = byId.get(String(r.id));
          if (a) r.deletion = { status: a.status, mode: a.mode, due_at: a.due_at, requested_at: a.created_at };
        }
      } catch (e) {
        if (e.code !== 'ER_NO_SUCH_TABLE') console.warn('[customers] deletion requests:', e.code || e.message);
      }
      // The membership number people read, and the scheme's name and colour.
      res.json(await loyaltySchemes.decorateCustomers(pool, email, rows));
    } catch (e) {
      next(e);
    }
  });

  /**
   * One customer at a glance (owner, 2026-12-11: "frequency of buying,
   * average order value ..."): from the bills the till linked to them.
   */
  router.get('/customers/:id/insights', auth, async (req, res, next) => {
    try {
      const office = scope(req, await tenantEmail(req));
      const id = String(req.params.id);
      const [[t]] = await pool.query(
        `SELECT COUNT(*) AS bills, COALESCE(SUM(total_minor), 0) AS spend_minor,
                MIN(closed_at) AS first_at, MAX(closed_at) AS last_at,
                SUM(closed_at >= NOW() - INTERVAL 30 DAY) AS bills_30d
           FROM epos_orders
          WHERE email = ? AND customer_id = ? AND closed_at IS NOT NULL`,
        [office, id]
      );
      const bills = Number(t.bills) || 0;
      const spend = Number(t.spend_minor) || 0;
      const first = t.first_at ? new Date(t.first_at) : null;
      const last = t.last_at ? new Date(t.last_at) : null;
      const every = bills > 1 && first && last ? Math.max(1, Math.round((last - first) / 86400000 / (bills - 1))) : null;
      let favourites = [];
      try {
        const [fav] = await pool.query(
          `SELECT l.name, SUM(l.quantity) AS qty
             FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
            WHERE o.email = ? AND o.customer_id = ? AND o.closed_at IS NOT NULL
            GROUP BY l.name ORDER BY qty DESC LIMIT 3`,
          [office, id]
        );
        favourites = fav.map((f) => ({ name: f.name, qty: Number(f.qty) || 0 }));
      } catch { favourites = []; }
      // Their last bill and what was on it, and when they joined.
      let lastOrder = null;
      try {
        const [[o]] = await pool.query(
          `SELECT id, closed_at, total_minor FROM epos_orders
            WHERE email = ? AND customer_id = ? AND closed_at IS NOT NULL
            ORDER BY closed_at DESC LIMIT 1`,
          [office, id]
        );
        if (o) {
          const [lines] = await pool.query(
            'SELECT name, SUM(quantity) AS qty FROM epos_order_lines WHERE order_id = ? GROUP BY name ORDER BY MIN(id) LIMIT 12',
            [o.id]
          );
          lastOrder = { id: o.id, at: o.closed_at, total_minor: Number(o.total_minor) || 0, items: lines.map((l) => ({ name: l.name, qty: Number(l.qty) || 0 })) };
        }
      } catch { lastOrder = null; }
      let joined = null;
      try {
        const [[c]] = await pool.query('SELECT created_at FROM epos_customers WHERE id = ? AND email_key = ?', [id, office]);
        joined = c ? c.created_at : null;
      } catch { joined = null; }
      res.json({
        last_order: lastOrder,
        joined_at: joined,
        bills,
        spend_minor: spend,
        average_minor: bills ? Math.round(spend / bills) : 0,
        every_days: every,
        bills_30d: Number(t.bills_30d) || 0,
        first_at: first,
        last_at: last,
        days_since: last ? Math.floor((Date.now() - last) / 86400000) : null,
        favourites,
      });
    } catch (e) {
      if (e.code === 'ER_BAD_FIELD_ERROR') return res.json({ bills: 0, spend_minor: 0, average_minor: 0, every_days: null, bills_30d: 0, favourites: [] });
      next(e);
    }
  });

  router.post('/customers', auth, async (req, res, next) => {
    const c = req.body || {};
    if (!c.name) return res.status(400).json({ error: 'A name is required' });
    try {
      const { randomUUID } = require('crypto');
      const id = c.id || randomUUID();
      const values = [
        id,
        await tenantEmail(req),
        c.name,
        c.phone ?? null,
        c.email ?? null,
        c.card_number ?? null,
        c.discount_type ?? 'none',
        c.discount_value ?? 0,
        c.points_balance ?? 0,
        c.membership_expiry || null,
        c.notes ?? null,
      ];
      // `photo_url` arrives with schema_membership.sql, and the migrations are
      // applied only when the deploy is asked to — so it is tried and fallen
      // back from rather than assumed, exactly as `member_no` is on the list
      // route above. Saving a customer is not a thing to lose for the sake of
      // a field nobody has filled in yet.
      //
      // An empty string is a real instruction here: it is what the picker
      // sends when a photograph has been removed, and it has to reach the
      // database as NULL rather than as ''.
      try {
        await pool.execute(
          `INSERT INTO epos_customers
             (id, email_key, name, phone, email, card_number,
              discount_type, discount_value, points_balance,
              membership_expiry, notes, photo_url)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          [...values, c.photo_url || null]
        );
      } catch (e) {
        if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        await pool.execute(
          `INSERT INTO epos_customers
             (id, email_key, name, phone, email, card_number,
              discount_type, discount_value, points_balance,
              membership_expiry, notes)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          values
        );
      }
      const office = await tenantEmail(req);
      // The scheme, marketing choice and address, where the database has them.
      // Welcome points are given here, on joining, and not on later edits.
      const schemeId = c.scheme_id;
      await loyaltySchemes.saveCustomerExtras(pool, office, id, { ...c, scheme_id: undefined });
      if (schemeId) await loyaltySchemes.joinScheme(pool, office, id, schemeId);
      // A card with a member prefix sets the number: 999800001 is member 1.
      if (c.card_number) await loyaltySchemes.syncMemberNoToCard(pool, office, id, c.card_number);
      // Every member gets a number, whichever door they came in through. See
      // src/member_numbers.js for why this is not part of issuing a card.
      await ensureMemberNumber(pool, office, id);
      broadcast({ type: 'customers.updated' });
      res.status(201).json({ id });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Give every member who has not got a number one.
   *
   * For the venues that already have customers, which is all of them. Member
   * numbers used to be allocated only when a piece of plastic was issued, so
   * everybody who signed up from a poster, at the till or in this screen has
   * none — and their wallet card shows no member number at all until this has
   * run. See src/member_numbers.js.
   *
   * A button rather than something that happens at start-up: it writes a row per
   * customer, the numbering is permanent once done, and a venue should be able
   * to see the count before and after rather than have their members silently
   * renumbered by a deploy.
   *
   * Bounded per call, so a venue with twenty thousand customers is several
   * presses rather than one request that times out. `remaining` says whether to
   * press it again.
   */
  router.post('/customers/member-numbers/backfill', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const filled = await backfillMemberNumbers(pool, office, Number(req.body?.limit) || 500);

      const [[left]] = await pool.query(
        `SELECT COUNT(*) AS remaining FROM epos_customers
          WHERE email_key = ? AND member_no IS NULL`,
        [office]
      );

      res.json({ filled, remaining: Number(left.remaining) || 0 });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Set one field across a chosen list of customers.
   *
   * "Please allow a mass edit of customers so we can set expiry dates easier."
   * A venue running a membership year renews two hundred people on the same
   * date, and doing that through the edit form is two hundred modals.
   *
   * Deliberately narrow. It writes `membership_expiry` and nothing else: this
   * is the one field a venue sets on a whole list at once, and every other
   * column here — a name, a phone number, a points balance — describes one
   * person and would be a mistake to write across a selection. The shape
   * (`ids` plus `fields`) matches `PATCH /products/bulk` so a second field can
   * be added later without changing the contract.
   *
   * Ids are UUIDs, not numbers: `epos_customers.id` is CHAR(36). They are
   * matched as strings and scoped to the office in the same statement, so a
   * crafted request cannot reach another venue's customers.
   */
  router.patch('/customers/bulk', auth, async (req, res, next) => {
    try {
      const office = await tenantEmail(req);
      const ids = [...new Set(
        (Array.isArray(req.body?.ids) ? req.body.ids : [])
          .map((v) => String(v).trim())
          .filter(Boolean)
      )];
      if (!ids.length) {
        return res.status(400).json({ error: 'Choose some customers first.' });
      }
      // A cap, so a mistyped request cannot rewrite the whole customer book in
      // one statement. The page selects what is on screen, which is 200 rows.
      if (ids.length > 500) {
        return res.status(400).json({ error: 'Too many customers in one edit.' });
      }

      const fields = req.body?.fields || {};
      if (!('membership_expiry' in fields)) {
        return res.status(400).json({ error: 'Nothing to change.' });
      }

      // Empty string and null both mean "no expiry", which is how a venue
      // takes a date off a batch. Anything else has to be a real calendar date
      // — `2026-02-30` parses in some places and is not a day.
      const raw = fields.membership_expiry;
      let expiry = null;
      if (raw !== null && raw !== undefined && String(raw).trim() !== '') {
        const text = String(raw).trim().slice(0, 10);
        const parsed = /^\d{4}-\d{2}-\d{2}$/.test(text) ? new Date(`${text}T00:00:00Z`) : null;
        if (!parsed || Number.isNaN(parsed.getTime())
            || parsed.toISOString().slice(0, 10) !== text) {
          return res.status(400).json({ error: 'That is not a date. Use YYYY-MM-DD.' });
        }
        expiry = text;
      }

      const [r] = await pool.execute(
        `UPDATE epos_customers SET membership_expiry = ?
          WHERE email_key = ? AND id IN (${ids.map(() => '?').join(',')})`,
        [expiry, office, ...ids]
      );

      broadcast({ type: 'customers.updated' });
      res.json({ ok: true, updated: r.affectedRows, membership_expiry: expiry });
    } catch (e) {
      next(e);
    }
  });

  router.put('/customers/:id', auth, async (req, res, next) => {
    const c = req.body || {};
    try {
      const common = [
        c.name,
        c.phone ?? null,
        c.email ?? null,
        c.card_number ?? null,
        c.discount_type ?? 'none',
        c.discount_value ?? 0,
        c.points_balance ?? 0,
        c.membership_expiry || null,
        c.notes ?? null,
      ];
      const where = [req.params.id, await tenantEmail(req)];
      const SETS = `name = ?, phone = ?, email = ?, card_number = ?,
             discount_type = ?, discount_value = ?, points_balance = ?,
             membership_expiry = ?, notes = ?`;

      // Tried and fallen back from, for the same reason as the insert above.
      let r;
      try {
        [r] = await pool.execute(
          `UPDATE epos_customers SET ${SETS}, photo_url = ?
            WHERE id = ? AND email_key = ?`,
          [...common, c.photo_url || null, ...where]
        );
      } catch (e) {
        if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        [r] = await pool.execute(
          `UPDATE epos_customers SET ${SETS} WHERE id = ? AND email_key = ?`,
          [...common, ...where]
        );
      }
      if (r.affectedRows === 0) {
        return res.status(404).json({ error: 'No such customer' });
      }
      const office = where[1];
      await loyaltySchemes.saveCustomerExtras(pool, office, req.params.id, c);
      if (c.card_number) await loyaltySchemes.syncMemberNoToCard(pool, office, req.params.id, c.card_number);
      broadcast({ type: 'customers.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/customers/:id', auth, async (req, res, next) => {
    try {
      const [r] = await pool.execute(
        'DELETE FROM epos_customers WHERE id = ? AND email_key = ?',
        [req.params.id, await tenantEmail(req)]
      );
      if (r.affectedRows === 0) {
        return res.status(404).json({ error: 'No such customer' });
      }
      broadcast({ type: 'customers.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** Void log — who voided what, why, and for how much. */
  router.get('/voids', auth, async (req, res, next) => {
    try {
      const email = scope(req, await tenantEmail(req));
      const [rows] = await pool.query(
        `SELECT v.id, v.order_id, v.reason, v.items, v.scope, v.amount_minor,
                v.voided_at,
                c.clark_name AS clerk
         FROM epos_void_log v
         LEFT JOIN bo_clarks c
           ON c.pin_code = v.clerk_pin AND c.email = v.email
         WHERE v.email = ?
         ORDER BY v.voided_at DESC
         LIMIT 200`,
        [email]
      );
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  /**
   * One full order — header, lines and tenders — for the receipt viewer and
   * PDF in Sales Explorer / Bill Report. Scoped to the tenant so a manager
   * cannot pull another office's receipt by guessing an id; the platform admin
   * may read any.
   */
  async function receipt(req) {
    const email = await tenantEmail(req);
    // Named columns, not *: the row holds the PIN of the clerk who rang the
    // sale, and a receipt is no place for it (src/till_guard.js).
    const [[order]] = await pool.query(
      `SELECT ${RECEIPT_ORDER_SELECT} FROM epos_orders
       WHERE id = ? AND (email = ? OR ? = 'admin')`,
      [req.params.id, email, req.user.role]
    );
    if (!order) return null;

    const [lines] = await pool.query(
      `SELECT name, quantity, unit_price_minor, tax_percentage, note,
              is_modifier, discount_minor, promotion_name
       FROM epos_order_lines WHERE order_id = ? ORDER BY line_no`,
      [req.params.id]
    );
    // The columns the till's own reprint reads (/till/receipts/:id), so the
    // PDF below shows what was counted in, as the till's receipt does.
    const [payments] = await pool.query(
      `SELECT method, amount_minor, taken_at, reference, entry_mode,
              gratuity_minor, cash_breakdown
       FROM epos_payments WHERE order_id = ?`,
      [req.params.id]
    );
    // Paid, part refunded or refunded, with the refunds behind it.
    const status = (await receiptStatus.statusFor(pool, order.email, [order])).get(order.id);
    return { order, lines, payments, status };
  }

  router.get('/receipts/:id', auth, async (req, res, next) => {
    try {
      const r = await receipt(req);
      if (!r) return res.status(404).json({ error: 'No such receipt' });
      res.json(r);
    } catch (e) {
      next(e);
    }
  });

  /**
   * The same receipt as a PDF file, so it opens in any PDF reader on any
   * computer rather than depending on the browser's print dialog. `inline`
   * by default (it opens in a tab); `?download=1` saves it.
   */
  router.get('/receipts/:id/pdf', auth, async (req, res, next) => {
    try {
      const r = await receipt(req);
      if (!r) return res.status(404).json({ error: 'No such receipt' });
      // The till's own receipt, in the venue's receipt design (Receipt
      // Designer, epos_branding), marked as a reprint.
      const branding = await loadBranding(pool, r.order.email);
      const pdf = await receiptPdf(r, req.user.officeName, { branding, reprint: true, receiptUrl: require('./public_receipt').receiptUrl(req, r.order.id, secret) });
      const name = `receipt-${String(r.order.id).slice(0, 8)}.pdf`;
      res.set({
        'Content-Type': 'application/pdf',
        'Content-Length': pdf.length,
        'Content-Disposition': `${req.query.download ? 'attachment' : 'inline'}; filename="${name}"`,
        'Cache-Control': 'private, no-store',
      });
      res.end(pdf);
    } catch (e) {
      next(e);
    }
  });

  /** Sales history, for this office and no other. */
  router.get('/sales', auth, async (req, res, next) => {
    try {
      const [rows] = await pool.query(
        `SELECT id, table_number, tax_minor, total_minor, closed_at
         FROM epos_orders
         WHERE email = ? AND closed_at IS NOT NULL
         ORDER BY closed_at DESC
         LIMIT 100`,
        [scope(req, await tenantEmail(req))]
      );
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  return router;
}

module.exports = { backofficeRoutes };
