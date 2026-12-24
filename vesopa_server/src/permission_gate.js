/**
 * The back office's permission keys, checked on the server (2026-12-09).
 *
 * Until now most keys (catalogue.*, reports.*, people.*, floor.*, most of
 * commerce.* and programming.*) only hid menu items: a role without
 * "Change the catalogue" could still PUT /api/products/:id, and the Staff
 * role ("Look, do not touch") could read every till PIN from GET /api/staff.
 * The owner chose to close that with the new back office (docs/OWNER-REQUESTS.md).
 *
 * One gate in front of every /api route, rather than a guard in forty modules,
 * so the whole policy is the table below and one test reads it.
 *
 * Who it applies to: a signed-in back-office user (a session JWT with no
 * `scope`) who has a role. Everyone else goes straight through to the route's
 * own check, exactly as before:
 *   - no token, a bad token, or a device token (till, Go, kitchen, display):
 *     the route decides, as it always has;
 *   - admin.vesopa.com's service key: not a JWT, the route decides;
 *   - the platform admin, and logins with no role: unrestricted (attachAccess).
 *
 * The rules:
 *   - Changes (POST, PUT, PATCH, DELETE) need the area's "change" key:
 *     catalogue.edit, programming.edit, floor.edit, people.edit,
 *     commerce.edit, reports.schedules.edit, reports.timesheets.edit.
 *   - Reads are open to any signed-in user of the venue, because pages share
 *     them (Screen Programming lists products, Promotions lists departments),
 *     EXCEPT data that is private: staff and their PINs, back-office logins
 *     and roles, customers, sales, receipts and reports, timesheets.
 *   - A few POSTs are reads (running a report, previewing an import) and are
 *     listed as such.
 *   - Areas with no key of their own borrow the nearest one for changes
 *     (2026-12-10): modules and the local link's settings programming.edit,
 *     memberships, classes and gym visits people.edit, events commerce.edit.
 *     Dine-in orders are not listed and behave as before.
 *
 * A key ending in `.*` means any key in that area, e.g. `reports.*`.
 */
const jwt = require('jsonwebtoken');
const { attachAccess } = require('./permissions');

const ANY_REPORT = ['reports.*', 'dashboard.view'];
const CUSTOMERS = ['people.customers', 'commerce.loyalty', 'commerce.gift_cards', 'commerce.cards', 'commerce.wallet', 'commerce.deposits'];

/**
 * In order; the first rule whose pattern matches the path (under /api) wins.
 * `read`  - keys, any of which allows GET/HEAD (null: open to the venue)
 * `write` - keys, any of which allows a change (null: as before)
 * `reads` - methods other than GET that only read (e.g. ['POST'])
 */
const RULES = [
  // People. Staff carry their till PINs.
  { path: /^\/(staff|clerks)(\/|$)/, read: ['people.staff'], write: ['people.edit'] },
  { path: /^\/users(\/|$)/, read: ['people.users'], write: ['people.edit'] },
  { path: /^\/user-roles(\/|$)/, read: ['people.roles', 'people.users'], write: ['people.edit'] },
  { path: /^\/permission-groups(\/|$)/, read: ['people.permission_groups', 'people.staff'], write: ['people.edit'] },
  { path: /^\/customers(\/|$)/, read: CUSTOMERS, write: ['people.edit'] },
  { path: /^\/customer-photo$/, read: CUSTOMERS, write: ['people.edit'] },
  { path: /^\/import\/customers(\/|$)/, read: ['people.customers'], write: ['people.edit'], reads: ['POST:/import/customers/preview'] },

  // The test venue (demo_venue.js). Every page asks GET /demo for its banner;
  // the page itself shows the training PINs, so it reads as Staff does.
  { path: /^\/demo\/setup$/, read: ['people.staff'] },
  { path: /^\/demo(\/|$)/, write: ['people.edit'] },

  // Sales and reports.
  { path: /^\/reports\/schedules(\/|$)/, read: ['reports.schedules'], write: ['reports.schedules.edit'], reads: ['POST:/reports/schedules/:id/export'] },
  { path: /^\/reports\/schedule-options$/, read: ['reports.schedules'] },
  { path: /^\/reports$/, read: ANY_REPORT },
  // Running a report is reading the figures: a report key, not just the dashboard.
  { path: /^\/reports\//, read: ['reports.*'], write: ['reports.*'], reads: ['POST:/reports/run', 'POST:/reports/export'] },
  // Sales, receipts (customer names and phones), the void log and open bills
  // are the figures themselves: a report key (2026-12-10). The dashboard's own
  // calls keep dashboard.view: /live, /analytics/overview and /home/summary.
  { path: /^\/live(\/|$)/, read: ANY_REPORT },
  { path: /^\/(sales|receipts|voids|open-bills)(\/|$)/, read: ['reports.*'] },
  { path: /^\/sales-explorer$/, read: ['reports.sales_explorer'] },
  { path: /^\/till-report$/, read: ['reports.till_report'] },
  { path: /^\/bill-report$/, read: ['reports.bill_report'] },
  { path: /^\/analytics\/(overview|clerks|promotions|loyalty|stock)$/, read: ANY_REPORT },
  { path: /^\/timesheets(\/|$)/, read: ['reports.timesheets'], write: ['reports.timesheets.edit'] },

  // The catalogue.
  { path: /^\/products\/bulk\/modifiers$/, write: ['catalogue.edit', 'programming.edit'] },
  { path: /^\/products\/[^/]+\/modifiers$/, write: ['catalogue.edit', 'programming.edit'] },
  { path: /^\/(products|product-image)(\/|$)/, write: ['catalogue.edit'] },
  { path: /^\/import(\/|$)/, write: ['catalogue.edit', 'programming.edit'], reads: ['POST:/import/catalogue/preview'] },
  { path: /^\/dinein(\/|$)/, write: ['catalogue.edit', 'programming.edit'] },

  // Programming: the till's keys, screens and settings.
  { path: /^\/(departments|groups|print-categories|tax|finalise-keys|error-reasons|mix-match|modifier-groups|denominations|denomination-image|fonts)(\/|$)/, write: ['programming.edit'] },
  { path: /^\/price-levels(\/|$)/, write: ['programming.edit'], reads: ['POST:/price-levels/preview'] },
  { path: /^\/screens(\/|$)/, write: ['programming.edit'], reads: ['POST:/screens/:id/suggest'] },
  { path: /^\/(till-settings|branding)(\/|$)/, write: ['programming.edit'] },
  // The currency the back office shows money in (owner, 2026-12-11).
  { path: /^\/venue-currency$/, write: ['programming.edit'] },
  { path: /^\/kitchen\/(users|screens|branding)(\/|$)/, write: ['programming.edit'] },
  // Not orders: staff move an order along by hand (express_kiosk.js), as before.
  { path: /^\/express\/(settings|kiosks|meals)(\/|$)/, write: ['programming.edit'] },
  { path: /^\/(devices|display-adverts|till-sites|till-names)(\/|$)/, write: ['programming.edit', 'programming.devices'] },

  // The floor plan.
  { path: /^\/floor(\/|$)/, write: ['floor.edit'] },

  // Commerce.
  { path: /^\/vouchers(\/|$)/, write: ['commerce.edit', 'people.edit'] },
  // Putting a customer's card on their phone is a front-desk job (Customers page).
  // And so is untying it from an old Apple Account (/lock).
  { path: /^\/wallet\/(apple\/[^/]+\/[^/]+(\/lock)?|passes\/[^/]+\/[^/]+)$/, write: ['commerce.edit', 'people.customers'] },
  { path: /^\/wallet\/diagnose$/, write: ['commerce.edit'], reads: ['POST:/wallet/diagnose'] },
  { path: /^\/loyalty-app\/audience$/, write: ['commerce.edit'], reads: ['POST:/loyalty-app/audience'] },
  { path: /^\/(promotions|gift-cards|deposits|loyalty|loyalty-app|rules|cards|wallet|staff-drinks)(\/|$)/, write: ['commerce.edit'] },

  // Areas that had no rule (bug hunt 2026-12-10, id 8): a read-only role could
  // switch modules off, renew memberships for nothing and issue free tickets.
  // Reads stay open to the venue, as before; only changes need a key.
  //   - Modules are the venue's own set-up, and some carry a charge:
  //     programming.edit, the key for how the venue's tills are set up.
  { path: /^\/modules(\/|$)/, write: ['programming.edit'] },
  //   - Memberships and classes are changes to members' records (join, renew,
  //     freeze, cancel, book, check in): people.edit, as for customers.
  { path: /^\/(memberships|classes)(\/|$)/, write: ['people.edit'] },
  //   - Event tickets are sold, issued, refunded and scanned: money and stock
  //     of seats, so commerce.edit, as for vouchers and gift cards.
  { path: /^\/events(\/|$)/, write: ['commerce.edit'] },
  //   - The gym's settings are the venue's set-up (programming.edit); closing a
  //     member's visit by hand is their attendance record (people.edit).
  { path: /^\/gym\/settings(\/|$)/, write: ['programming.edit'] },
  { path: /^\/gym(\/|$)/, write: ['people.edit'] },
  //   - The local link's settings (which till is the hub, extra addresses) are
  //     the tills' set-up: programming.edit, as for Devices. The rest of /lan is
  //     either a device's own call (a device token, which this gate passes) or
  //     guarded for Vesopa support and the platform admin in lan.js.
  { path: /^\/lan\/settings(\/|$)/, write: ['programming.edit'] },

  // Xero (src/xero.js): the route guards say which of the two keys; here only
  // that nobody without either reaches it. Preview is a read.
  { path: /^\/xero(\/|$)/, read: ['accounting.xero', 'accounting.xero.connect'], write: ['accounting.xero', 'accounting.xero.connect'] },
];

function patternOf(spec) {
  const [method, path] = spec.split(':/');
  const re = new RegExp('^/' + path.replace(/:[a-z]+/gi, '[^/]+') + '$');
  return { method, re };
}
for (const rule of RULES) rule.readCalls = (rule.reads || []).map(patternOf);

const READ_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);

/**
 * The rule for a path under /api, and whether this call only reads.
 *
 * Lower-cased first: Express matches routes whatever the case
 * (/api/Staff reaches the /staff route), so the rules must too, or a capital
 * letter walks past them (found in review, 2026-12-09).
 */
function ruleFor(method, rawPath) {
  const path = String(rawPath).toLowerCase();
  const rule = RULES.find((r) => r.path.test(path));
  if (!rule) return null;
  const reads = READ_METHODS.has(method) || rule.readCalls.some((c) => c.method === method && c.re.test(path));
  return { keys: reads ? rule.read : rule.write, reads };
}

function allows(granted, keys) {
  return keys.some((k) => (k.endsWith('.*')
    ? [...granted].some((g) => g.startsWith(k.slice(0, -1)))
    : granted.has(k)));
}

/** Mounted at /api, before the routes. */
function permissionGate({ pool, secret }) {
  const attach = attachAccess({ pool });
  return (req, res, next) => {
    const rule = ruleFor(req.method, req.path);
    if (!rule || !rule.keys) return next();
    const header = req.headers.authorization || '';
    if (!header.startsWith('Bearer ')) return next();
    let claims;
    try {
      claims = jwt.verify(header.slice(7), secret);
    } catch {
      return next(); // not a session (or the service key): the route decides
    }
    if (claims.scope || claims.role === 'admin') return next();
    const user = req.user;
    req.user = claims;
    attach(req, res, (err) => {
      const access = req.access;
      req.user = user; // the route sets its own
      if (err) return next(err);
      if (access.unrestricted || allows(access.granted, rule.keys)) return next();
      res.status(403).json({ error: 'Your role does not include this.', permission: rule.keys[0] });
    });
  };
}

module.exports = { permissionGate, ruleFor, allows, RULES };
