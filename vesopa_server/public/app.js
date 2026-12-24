const $ = (id) => document.getElementById(id);
// The venue's currency for writing money: Pound, Euro or Dollar (owner,
// 2026-12-11). Kept on the device so the first paint is right; v2.js reads the
// venue's choice from the server and redraws if it changed.
const CUR_SYMBOL = { GBP: '£', EUR: '€', USD: '$' };
function curCode() {
  try { const c = localStorage.getItem('vesopa.currency'); return CUR_SYMBOL[c] ? c : 'GBP'; } catch { return 'GBP'; }
}
function curSym() { return CUR_SYMBOL[curCode()]; }
const money = (minor) =>
  new Intl.NumberFormat('en-GB', { style: 'currency', currency: curCode() })
    .format((Number(minor) || 0) / 100);
const time = (iso) =>
  iso ? new Date(iso).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }) : '—';
const date = (iso) =>
  iso ? new Date(iso).toLocaleDateString('en-GB') : '—';

// User-supplied text is injected as HTML, so it must be escaped or a product
// named `<img onerror=…>` would execute.
const esc = (s) => {
  const d = document.createElement('div');
  d.textContent = s ?? '';
  return d.innerHTML;
};


// ---- Appearance -----------------------------------------------------------
//
// Day, Night, or whatever the machine is set to. Applied to <html> as a
// `data-theme` attribute, which every colour in style.css is expressed
// against — so this is three lines of JavaScript and not a second stylesheet.
//
// Written before anything else runs, and read straight out of localStorage
// rather than waiting for a session, because a manager who has chosen Night
// must not be shown a white page for the length of a sign-in.
const THEME_KEY = 'vesopa.theme';

function readTheme() {
  try {
    const stored = localStorage.getItem(THEME_KEY);
    return stored === 'light' || stored === 'dark' ? stored : 'system';
  } catch {
    // Site data switched off. The system's own preference still applies,
    // through the media query in style.css; it just cannot be overridden.
    return 'system';
  }
}

function applyTheme(choice) {
  const root = document.documentElement;
  if (choice === 'system') root.removeAttribute('data-theme');
  else root.setAttribute('data-theme', choice);

  // The address bar and the task switcher on a phone read theme-color, and it
  // was a fixed lime — so a manager in Night mode got a bright green bar over a
  // near-black page. Read back from the rail rather than hardcoded twice: the
  // stylesheet already knows what colour the chrome is, and two lists of
  // colours are two lists to keep in step.
  const meta = document.getElementById('theme-colour');
  if (meta) {
    const rail = getComputedStyle(root).getPropertyValue('--rail').trim();
    // The new back office (owner, 2026-12-11: "android top bar and bottom bar
    // both colours should be Vesopa colours"): Vesopa Lime by day, Vesopa
    // black at night, so a dark page never sits under a bright bar.
    const dark = choice === 'dark' || (choice === 'system' && window.matchMedia && matchMedia('(prefers-color-scheme: dark)').matches);
    if (root.dataset.shell === 'v2') meta.setAttribute('content', dark ? '#0B0E0A' : '#A5C715');
    else if (rail) meta.setAttribute('content', rail);
  }

  document.querySelectorAll('[data-theme-set]').forEach((b) => {
    b.setAttribute('aria-pressed', String(b.dataset.themeSet === choice));
    // The menu items are radios in a menu rather than pressed buttons; both
    // attributes are set so the control reads correctly whichever it is.
    b.setAttribute('aria-checked', String(b.dataset.themeSet === choice));
  });
}

function setTheme(choice) {
  try {
    if (choice === 'system') localStorage.removeItem(THEME_KEY);
    else localStorage.setItem(THEME_KEY, choice);
  } catch {
    // Not remembered, but still applied for this session.
  }
  applyTheme(choice);

  // Redraw whatever is on screen. The charts are SVG with the series colour
  // baked into each stroke, and they resolve `--chart-1` … `--chart-8` at draw
  // time — so a page drawn in Day and then switched to Night keeps the Day
  // greens on a near-black card until something else happens to re-render it.
  // Guarded on `token`, because the switch is also on the sign-in page, where
  // there is no view to render. Reachable only from a click, so `token` is
  // long past its declaration by the time this runs.
  if (token) render();
}

applyTheme(readTheme());

// The rail and the theme corner, once the document has a body to hang them on.
// This file runs before </body> in some paths and after it in others, so both
// cases are covered rather than assuming either.
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', () => wireShell());
} else {
  wireShell();
}

document.addEventListener('click', (e) => {
  const key = e.target.closest?.('[data-theme-set]');
  if (key) {
    setTheme(key.dataset.themeSet);
    closeThemeMenu();
  }
});

// ---- Session --------------------------------------------------------------
//
// "Keep me signed in" decides which store the session lives in. sessionStorage
// dies with the tab, so an unticked sign-in on a shared back-office machine is
// gone when the browser closes; localStorage survives, and the server issues a
// correspondingly longer token so the two halves agree.
const SESSION_KEYS = { token: 'vesopa_token', user: 'vesopa_user' };

const readSession = (key) =>
  localStorage.getItem(key) ?? sessionStorage.getItem(key);

function saveSession(remember) {
  const store = remember ? localStorage : sessionStorage;
  const other = remember ? sessionStorage : localStorage;
  // Clear the store we are not using, or an earlier choice would linger and
  // outlive this one.
  other.removeItem(SESSION_KEYS.token);
  other.removeItem(SESSION_KEYS.user);
  store.setItem(SESSION_KEYS.token, token);
  store.setItem(SESSION_KEYS.user, JSON.stringify(me));
}

function clearSession() {
  for (const store of [localStorage, sessionStorage]) {
    store.removeItem(SESSION_KEYS.token);
    store.removeItem(SESSION_KEYS.user);
  }
}

let token = readSession(SESSION_KEYS.token);
let me = JSON.parse(readSession(SESSION_KEYS.user) || 'null');
let socket = null;
let currentView = 'dashboard';

// ---- API ------------------------------------------------------------------

async function api(path, options = {}) {
  const res = await fetch(`/api${path}`, {
    ...options,
    headers: {
      'Content-Type': 'application/json',
      // Says this is the back office itself: a session token in the reply is
      // put in the HttpOnly cookie, and the page gets "cookie" (src/bo_cookie.js).
      'X-Vesopa-Request': '1',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...(options.headers || {}),
    },
  });

  // An expired session drops back to sign-in rather than silently rendering
  // empty tables.
  if (res.status === 401) { signOut(); throw new Error('Session expired'); }
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || res.statusText);
  return res.status === 204 ? null : res.json();
}

// ---- Realtime -------------------------------------------------------------

/**
 * The back office runs on the same socket as the tills. A sale rung up on the
 * floor lands here without a refresh; a price changed here is pushed to every
 * till immediately.
 */
function connectSocket() {
  const proto = location.protocol === 'https:' ? 'wss' : 'ws';
  socket = new WebSocket(`${proto}://${location.host}/ws`);

  socket.onopen = () => {
    setLive(true);
    // Which venue this browser is watching. Only office-scoped pushes need it,
    // and only kitchen tickets are office-scoped today — without it the live
    // board would sit there polling while every other panel updated instantly.
    //
    // Not a credential, and not treated as one: what arrives over the socket is
    // a nudge carrying an id, and the board itself is fetched over HTTP with
    // this session's token deciding what may be read.
    // `officeEmail` is the tenant key the API scopes by; `email` is the
    // informal one every older row is keyed on, and what tenantEmail() falls
    // back to server side. A session stored before offices existed has only
    // the second, so both are tried.
    const office = me && (me.officeEmail || me.email);
    // The session token goes with it, so the server trusts this socket with
    // the details of a sale (amount, table) and not just that one happened.
    if (office) socket.send(JSON.stringify({ type: 'subscribe', office, token: token || undefined }));
  };
  socket.onerror = () => setLive(false);
  socket.onclose = () => {
    setLive(false);
    // A dashboard that quietly stops updating is worse than one that admits it
    // is offline — so reconnect, and say so meanwhile.
    setTimeout(() => { if (token) connectSocket(); }, 3000);
  };

  socket.onmessage = (e) => {
    const msg = JSON.parse(e.data);
    // Told to the page first, so it can note what is on screen before anything
    // is redrawn, and animate what changes (v2.js, owner 2026-12-11).
    try { document.dispatchEvent(new CustomEvent('vesopa:live', { detail: msg })); } catch { /* old browser */ }
    if (msg.type === 'order.created') onNewSale(msg);
    // A refund or a void changes the day's figures too: the charts move to the
    // new totals (owner, 2026-12-11: "animate and change once the order paid
    // or cancelled").
    if (msg.type === 'till.refund' || msg.type === 'till.void' || msg.type === 'voids.updated') onNewSale(msg);
    // Bill Report shows a new sale or refund as it happens, when its list is at
    // the top (a reload further down would lose the reader's place).
    if ((msg.type === 'order.created' || msg.type === 'till.refund') && currentView === 'bill_report' && brFeed.offset <= BR_PAGE) {
      const main = document.querySelector('main');
      if (!main || main.scrollTop < 400) loadBillReport().catch(() => {});
    }
    if (msg.type === 'till-sites.updated' && currentView === 'dashboard') sitesQueueRefresh();
    if (msg.type === 'till.refund' && currentView === 'dashboard') sitesQueueRefresh();
    if (msg.type === 'memberships' && currentView === 'memberships') loadMemberships().catch(() => {});
    if (msg.type === 'events' && currentView === 'events') evRefresh().catch(() => {});
    if (msg.type === 'card-transactions' && currentView === 'card_payments') loadCardLog().catch(() => {});
    if (msg.type === 'qrpay.updated' && typeof qrTestHeard === 'function') qrTestHeard(msg);
    if (msg.type === 'modules') applyModules().then(() => { if (currentView === 'modules') render(); });
    // The screen editor names its keys from the catalogue, so a product renamed
    // on another machine should relabel them here. Safe to reload now that
    // loadScreens keeps an unsaved layout rather than replacing it.
    if (msg.type === 'catalogue.updated' && ['products', 'stock', 'screens'].includes(currentView)) render();
    // A stock document completed on another screen, or a wastage rung on a
    // till, changes the levels page under whoever is looking at it. The
    // editors are left alone: a draft being typed must not be redrawn.
    if (String(msg.type).startsWith('stock.') && currentView === 'stock') render();
    if (msg.type === 'staff.updated' && currentView === 'staff') render();
    if (msg.type === 'users.updated' && currentView === 'users') render();
    if (msg.type === 'customers.updated' && currentView === 'customers') render();
    if (msg.type === 'offices.updated' && ['offices', 'billing'].includes(currentView)) render();
    if (msg.type === 'programming.updated') render();
    // The kitchen monitor polls, but a ticket firing while a manager is
    // watching should appear when it fires rather than up to ten seconds
    // later — that gap is exactly the one that makes somebody think the
    // screen is not working.
    if (msg.type === 'kitchen.ticket' && currentView === 'kitchen') {
      refreshKitchenBoard();
    }
    // Do NOT reload the plan mid-edit: it would throw away the manager's
    // unsaved drag work.
    if (msg.type === 'floor.updated' && currentView === 'tables' && !dirty) loadFloor();
  };
}

function setLive(on) {
  $('live-dot').className = `dot ${on ? 'online' : 'offline'}`;
  $('live-text').textContent = on ? 'Live' : 'Offline';
  $('live-text').style.color = on ? '#35d07f' : '';
  // The mobile top bar carries the same indicator, because the rail it normally
  // lives in is off-canvas there.
  const mobileDot = $('live-dot-m');
  if (mobileDot) mobileDot.className = `dot ${on ? 'online' : 'offline'}`;
}

// ---- Mobile navigation drawer ---------------------------------------------

/**
 * Below 960px the rail is a drawer over the page. Everything that dismisses it
 * routes through here so the button's aria-expanded and the scrim can never
 * disagree with what is on screen.
 */
function setRailOpen(open) {
  const app = $('app');
  if (!app) return;
  app.classList.toggle('rail-open', open);
  $('rail-scrim').hidden = !open;
  $('rail-toggle').setAttribute('aria-expanded', String(open));
  $('rail-toggle').setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  // Stop the page behind the drawer from scrolling under it.
  document.body.style.overflow = open ? 'hidden' : '';
}

document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') setRailOpen(false);
});

// Growing past the breakpoint puts the rail back in the layout; leaving the
// open class on would then also leave the scrim covering the page.
window.addEventListener('resize', () => {
  if (window.innerWidth > 960) setRailOpen(false);
});

function onNewSale(msg) {
  if (currentView !== 'dashboard') return;

  // Re-read the totals from the server rather than incrementing locally: two
  // tills can settle at once and a client-side counter would drift.
  loadDashboard();

  // The socket says only that a sale landed; loadDashboard has just read the
  // new sale from the server along with everything else.
}

// ---- Bars -----------------------------------------------------------------

/** A proportional bar list — a chart, without shipping a charting library. */
function bars(el, rows, color) {
  if (!rows?.length) {
    el.innerHTML = '<p class="muted small">No data yet.</p>';
    return;
  }
  const max = Math.max(...rows.map((r) => Number(r.amount_minor) || 0), 1);
  el.innerHTML = rows
    .map((r) => {
      const pct = Math.round(((Number(r.amount_minor) || 0) / max) * 100);
      return `<div class="bar-row">
        <span class="small">${esc(r.label)}</span>
        <span class="bar-track"><span class="bar-fill" style="width:${pct}%${color ? `;background:${color}` : ''}"></span></span>
        <span class="amount">${money(r.amount_minor)}</span>
      </div>`;
    })
    .join('');
}

// ---- Views ----------------------------------------------------------------

/**
 * Every section gets its own URL (/products, /reports/till, …) so the address
 * bar reflects where you are, the back button works, and a page can be
 * bookmarked or shared. Without this the whole back office sat on "/".
 */
const ROUTES = {
  dashboard: '/dashboard',
  guide: '/guide',
  settings_home: '/settings',
  features: '/features',
  vesopa_ai: '/vesopa-ai',
  report: '/report',
  sales_explorer: '/sales-explorer',
  till_report: '/till-report',
  bill_report: '/bill-report',
  timesheets: '/timesheets',
  products: '/products',
  stock: '/stock',
  stock_orders: '/stock/orders',
  stock_wastage: '/stock/wastage',
  stock_adjustments: '/stock/adjustments',
  stock_takes: '/stock/stock-takes',
  stock_spot_checks: '/stock/spot-checks',
  stock_recipes: '/stock/recipes',
  stock_suppliers: '/stock/suppliers',
  stock_pack_sizes: '/stock/pack-sizes',
  screens: '/screen-programming',
  program_departments: '/program-departments',
  program_groups: '/program-groups',
  printer_categories: '/printer-categories',
  import: '/import',
  run_report: '/reports/financial-summary',
  report_schedules: '/reports/schedules',
  modifiers: '/modifiers',
  mix_match: '/mix-match',
  finalise_keys: '/finalise-keys',
  error_reasons: '/error-reasons',
  tax: '/tax',
  idle: '/idle-screen',
  kitchen: '/kitchen-screens',
  tables: '/tables',
  dinein: '/dine-in',
  dinein_menu: '/dine-in/menu',
  dinein_qr: '/dine-in/table-codes',
  dinein_orders: '/dine-in/orders',
  express: '/vesopa-express',
  tap: '/vesopa-tap',
  users: '/users',
  user_roles: '/user-roles',
  staff: '/staff',
  permission_groups: '/permission-groups',
  customers: '/customers',
  vouchers: '/vouchers',
  receipt_designer: '/receipt-designer',
  card_payments: '/card-payments',
  accounting: '/accounting',
  vesopa_play: '/music',
  promotions: '/promotions',
  gift_cards: '/gift-cards',
  deposits: '/deposits',
  staff_drinks: '/staff-drinks',
  loyalty_schemes: '/loyalty-schemes',
  loyalty: '/loyalty',
  cards: '/cards',
  wallet: '/wallet',
  loyalty_app: '/loyalty-app',
  devices: '/devices',
  virtual_printers: '/virtual-printers',
  activity_log: '/activity-log',
  gym: '/gym',
  memberships: '/memberships',
  events: '/events',
  modules: '/modules',
  // Added when the reachability check above found it missing. Price Levels has
  // had a nav button, a section and a loader since 1.6.9.0 and no URL, so the
  // address bar said /dashboard while you were looking at it and a refresh
  // threw the page away. Nobody reported it, which is what a missing route
  // looks like: mildly annoying, every time, to whoever is using that page.
  price_levels: '/price-levels',
  tender: '/tender',
  rules: '/rules',
  templates: '/templates',
  subscriptions: '/subscriptions',
  feedback: '/feedback',
  offices: '/offices',
  licences: '/licences',
  admin_modules: '/admin-modules',
  support_staff: '/support-logins',
  billing: '/billing',
  backups: '/backups',
};

/*
 * admin.vesopa.com (2026-10-05) now pauses, resumes, adds and removes every
 * venue's licences and modules, for every Vesopa app at once. These pages keep
 * what has not moved yet (new offices, managers, keys, prices, promos,
 * invoices) and say where the rest went. The server names the address only
 * once it is live (ADMIN_CONSOLE_URL), so until then nothing here changes.
 */
const ADMIN_CONSOLE = document.querySelector('meta[name="vesopa-admin-console"]')?.content || '';
const ADMIN_CONSOLE_PAGES = {
  offices: ['/venues', 'Pausing, resuming, adding and removing a venue\'s apps and modules'],
  licences: ['/venues', 'Pausing and resuming licences, and setting how many a venue has'],
  admin_modules: ['/catalogue', 'Adding, pausing and removing modules for a venue'],
};
function adminConsoleNote(view) {
  const page = ADMIN_CONSOLE && ADMIN_CONSOLE_PAGES[view];
  const section = $(`view-${view}`);
  if (!page || !section || section.querySelector(':scope > .admin-console-note')) return;
  const note = document.createElement('div');
  note.className = 'callout warn admin-console-note';
  const link = document.createElement('a');
  link.href = ADMIN_CONSOLE + page[0];
  link.textContent = 'Open admin.vesopa.com';
  note.append(`${page[1]} has moved to admin.vesopa.com, with a grace day, an email to the venue and a record of who did it. `, link);
  const head = section.querySelector(':scope > .page-head');
  if (head) head.after(note);
  else section.prepend(note);
}

/*
 * The new back office (/v2/, 2026-12-09) is this same app in another shell:
 * server.js marks it with data-shell="v2" and every address gains /v2 in
 * front. Classic is '' and nothing changes there.
 */
const SHELL_BASE = document.documentElement.dataset.shell === 'v2' ? '/v2' : '';
const pathInShell = (path) =>
  (SHELL_BASE && (path === SHELL_BASE || path.startsWith(SHELL_BASE + '/'))
    ? path.slice(SHELL_BASE.length) || '/'
    : path);

// The classic back office is retired (owner, 2026-12-17): every page goes to
// the same page in the new one (the server redirects too). Not for sign-in and
// password links, which only the classic address handles.
// The screen editor's own window (?popup=1) stays classic: it has no frame.
let SHELL_LEAVING = false;
if (!SHELL_BASE) {
  try {
    if (/^\/[a-z0-9/-]*$/.test(location.pathname)
      && !/[?&]popup=1(&|$)/.test(location.search)
      && !/^\/(reset|auth|vesopa-ai\/invite)(\/|$)/.test(location.pathname)) {
      SHELL_LEAVING = true; // nothing loads for a page that is about to go
      location.replace(`/v2${location.pathname === '/' ? '/' : location.pathname}${location.search}`);
    }
  } catch { /* storage off: stay on classic */ }
}

const viewForPath = (path) =>
  Object.keys(ROUTES).find((v) => ROUTES[v] === pathInShell(path)) || 'dashboard';

function show(view, { push = true, userInitiated = false } = {}) {
  if (!$(`view-${view}`)) view = 'dashboard';
  // The first page asked for is on its way: the opening V (v2.js) may lift.
  document.documentElement.dataset.viewShown = '1';

  // The screen editor holds a whole layout in the browser, and leaving the view
  // is the one way out of it that used to throw the layout away without a word.
  // Asked here rather than in screens.js because this is the function that
  // actually leaves — including via the back button, which is why a refusal has
  // to put the address bar back where it was.
  if (
    currentView === 'screens' &&
    view !== 'screens' &&
    typeof spDirty === 'function' &&
    spDirty() &&
    // Not window.confirm: iOS lets a person switch those off for the session,
    // after which this returns false for ever and the editor cannot be left at
    // all. This is a synchronous decision — show() cannot await — so the guard
    // is a flag the dialog sets, and the dialog re-runs the navigation itself.
    !spLeaveConfirmed
  ) {
    confirmDialog(
      'This screen has changes that have not been saved.',
      { title: 'Leave without saving?', confirmLabel: 'Discard changes', danger: true }
    ).then((yes) => {
      if (!yes) return;
      spLeaveConfirmed = true;
      show(view, { push, userInitiated });
      spLeaveConfirmed = false;
    });
    if (!push) history.pushState({ view: 'screens' }, '', SHELL_BASE + ROUTES.screens);
    return;
  }

  // EVERYTHING VISIBLE HAPPENS BEFORE ANYTHING IS ASKED FOR.
  //
  // The address, the highlighted nav item, the heading, the progress bar and
  // the skeleton are all settled in this synchronous block, so the browser
  // paints the new page on the same frame as the press. The data arrives when
  // it arrives and drops into a page that is already there.
  //
  // Before this, a press changed nothing at all until the response landed —
  // which on a slow connection is a button that appears not to work, and which
  // is exactly what was reported.
  // The page being left keeps its place (v2.js reads the scroll position now,
  // before the views change and the position is lost).
  if (currentView && currentView !== view) {
    document.dispatchEvent(new CustomEvent('vesopa:leave', { detail: { view: currentView } }));
  }
  currentView = view;
  // For the Activity Log. In a try: this can run before the tracker's own
  // declarations further down have been evaluated.
  try { boTrack('screen', view); } catch { /* not ready yet */ }

  const path = SHELL_BASE + (ROUTES[view] || '/dashboard');
  if (push && location.pathname !== path) {
    history.pushState({ view }, '', path);
  }
  // Named by the rail rather than by the view key. The key is a variable name
  // — `run_report`, `dinein_qr` — and a browser tab reading "Vesopa EPOS —
  // dinein qr" is the internals leaking into the one place a manager keeps
  // several of these open at once.
  const tab = document.querySelector(`.nav[data-view="${view}"]`);
  document.title = `Vesopa EPOS — ${
    tab ? tab.textContent.trim() : view.replace(/_/g, ' ')
  }`;

  document.querySelectorAll('.view').forEach((v) => (v.hidden = true));
  $(`view-${view}`).hidden = false;
  adminConsoleNote(view);
  document.querySelectorAll('.nav').forEach((b) =>
    b.classList.toggle('active', b.dataset.view === view)
  );

  // Only where something is actually coming. A view that fetches nothing is
  // already complete, and a skeleton over it would be a lie that never
  // resolves.
  // The new back office (/v2/, owner 2026-12-10: "switch in milliseconds like
  // an app that cached everything"): a page already opened in this visit shows
  // what it had at once and is refreshed quietly, with no placeholder and no
  // bar; only a first visit waits under the placeholder. v2.js keeps each
  // page's scroll position, so the jump to the top is classic's alone.
  const v2Shell = document.documentElement.dataset.shell === 'v2';
  const seen = v2Shell && $(`view-${view}`).dataset.loaded === '1';
  if (VIEW_LOADERS[view] && !seen) {
    paintSkeleton(view);
    loadbar.start();
  }

  // The page starts at the top, as it would on a real navigation. Without this
  // a long list left the next view scrolled halfway down its own skeleton.
  if (!v2Shell) window.scrollTo({ top: 0, behavior: 'auto' });

  // The screen editor opens in a window of its own, and this tab draws a card
  // saying where it went. Asked here rather than inside loadScreens because it
  // has to happen on *entering* the view — loadScreens also runs on every save
  // and on every push from the server, and a window that reopened itself on
  // each of those would be unusable.
  if (view === 'screens' && typeof spEnterView === 'function') {
    spEnterView({ userInitiated });
  }

  render();
  // The /v2/ shell (v2.js) follows the page: its menu, tabs and feedback.
  document.dispatchEvent(new CustomEvent('vesopa:shown', { detail: { view } }));
}

// The browser's back and forward buttons drive the view, rather than leaving
// the page and losing the session.
window.addEventListener('popstate', () => {
  if (token) show(viewForPath(location.pathname), { push: false });
});

// ---- Collapsible nav groups ----------------------------------------------

/** The nav buttons that belong to a group heading: everything up to the next
    heading (or the end of that group's container). */
function navItemsFor(heading) {
  const items = [];
  let el = heading.nextElementSibling;
  while (el && !el.classList.contains('nav-group')) {
    if (el.classList.contains('nav')) items.push(el);
    el = el.nextElementSibling;
  }
  return items;
}

/**
 * Where the operator's own fold choices are kept.
 *
 * Version 2 of the key, deliberately. Until 1.6.8.0 three of the seven groups
 * started open, and every browser that has ever been used has a v1 preference
 * saved that says so. A saved choice wins over the default — which is right,
 * and which would also mean that "start every group closed" reached nobody who
 * had ever pressed a heading. A new key hands everybody the new behaviour once
 * and then remembers what they do next.
 */
const NAV_OPEN_KEY = 'vesopa_nav_open_v2';

/**
 * Fold or unfold one group.
 *
 * `remember` is false when the state is not the operator's decision — the
 * opening of whichever group holds the current page. Saving that would turn
 * "you are looking at Products" into "you always want Catalogue open", and a
 * week of ordinary use would leave every group open again, which is the thing
 * the venue asked to be rid of.
 */
function applyGroupState(heading, collapsed, { remember = true } = {}) {
  heading.classList.toggle('collapsed', collapsed);
  navItemsFor(heading).forEach((n) => n.classList.toggle('hidden-by-group', collapsed));
  heading.setAttribute('aria-expanded', String(!collapsed));
  if (!remember) return;
  const open = JSON.parse(localStorage.getItem(NAV_OPEN_KEY) || '{}');
  open[heading.dataset.group] = !collapsed;
  localStorage.setItem(NAV_OPEN_KEY, JSON.stringify(open));
}

function toggleGroup(heading) {
  applyGroupState(heading, !heading.classList.contains('collapsed'));
}

/**
 * Find a page by typing, whatever section it is filed under.
 *
 * The counterweight to folding every group. A manager who knows a page is
 * called "Timesheets" should not have to know it lives under Reports, and
 * before this they did not have to — every item was on screen.
 *
 * It hides rather than moves: the rail keeps its order, so the same word
 * always finds the same item in the same place, and clearing the box puts
 * everything back exactly as it was including each group's own fold state.
 * A heading survives only if something under it matched.
 */
function wireNavFind() {
  const box = document.getElementById('rail-find');
  const rail = document.getElementById('rail');
  if (!box || !rail) return;

  box.addEventListener('input', () => {
    const q = box.value.trim().toLowerCase();
    rail.classList.toggle('finding', q !== '');

    if (!q) {
      document.querySelectorAll('.hidden-by-find').forEach((el) =>
        el.classList.remove('hidden-by-find')
      );
      return;
    }

    document.querySelectorAll('.nav-group').forEach((heading) => {
      const items = navItemsFor(heading);
      let any = false;
      for (const item of items) {
        const hit = item.textContent.trim().toLowerCase().includes(q);
        item.classList.toggle('hidden-by-find', !hit);
        any = any || hit;
      }
      heading.classList.toggle('hidden-by-find', !any);
    });

    // Dashboard sits above every heading and belongs to no group, so it is
    // matched on its own rather than being missed by the loop above.
    document.querySelectorAll('.nav').forEach((item) => {
      if (item.closest('nav') && !item.classList.contains('nav-group')
          && !navGrouped(item)) {
        item.classList.toggle(
          'hidden-by-find',
          !item.textContent.trim().toLowerCase().includes(q)
        );
      }
    });
  });

  // Escape clears it, because a search box that can only be emptied by
  // selecting its contents is a search box people stop using.
  box.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      box.value = '';
      box.dispatchEvent(new Event('input'));
    }
  });
}

/** Whether this nav item sits under a group heading. */
function navGrouped(item) {
  let el = item.previousElementSibling;
  while (el) {
    if (el.classList.contains('nav-group')) return true;
    el = el.previousElementSibling;
  }
  return false;
}

/**
 * Set the initial fold state.
 *
 * **Every group starts closed**, at the venue's request: "default the back
 * office navigation so all the sub pages are hidden and only displaying the
 * header until clicked to show submenu". Seven headings fit on any screen
 * without scrolling, which forty-nine items never did — the rail used to run
 * off the bottom under the Hide menu footer, and the last two sections were
 * only reachable by scrolling a column nobody expects to scroll.
 *
 * Two things still override the default: an operator's own saved choices, and
 * the group holding the page they are looking at, which is never hidden.
 */
function initNavGroups() {
  const saved = JSON.parse(localStorage.getItem(NAV_OPEN_KEY) || '{}');

  document.querySelectorAll('.nav-group').forEach((heading) => {
    const g = heading.dataset.group;
    const chosen = g in saved ? !saved[g] : true;
    // Never hide the section the user is currently looking at — but do not
    // record that as a choice they made.
    const holdsCurrent = navItemsFor(heading)
      .some((n) => n.dataset.view === currentView);
    applyGroupState(heading, holdsCurrent ? false : chosen, {
      remember: !holdsCurrent,
    });
  });
}

/**
 * Programming screens are all the same shape: a draggable table, an add button,
 * inline edit and delete.
 *
 * Each field carries its own type so the modal renders a real control (number,
 * date, checkbox, select) rather than a bare text box, and so an edit form can
 * be prefilled from the row. `render` optionally formats a value for the table
 * cell (e.g. pence → £, 1/0 → Yes/No).
 */
const yesNo = (v) => (Number(v) ? 'Yes' : '—');

/**
 * What an error reason explains, in the words the manager chose it by.
 *
 * The column stores `no_sale`, which is right for a database and wrong for a
 * list somebody reads. Anything unrecognised is shown as it is stored rather
 * than blanked — a value this list has not caught up with is still a fact
 * about the row, and hiding it would make the row look broken.
 */
const REASON_ACTION_LABELS = {
  void: 'Void',
  cancel: 'Cancel',
  refund: 'Refund',
  no_sale: 'No Sale',
  discount: 'Discount',
};
const reasonAction = (v) => REASON_ACTION_LABELS[String(v)] || String(v || '—');

const CRUD = {
  departments: {
    path: 'departments', title: 'department', sortable: true,
    fields: [
      { name: 'department_name', label: 'Department', required: true },
      { name: 'group_name', label: 'Sub Department' },
      { name: 'accounting_code', label: 'Accounting code' },
      // The category button on the till, rendered square there — so unlike a
      // product's picture this one keeps the cropper's default square crop.
      { name: 'image_url', label: 'Button image', type: 'image' },
      { name: 'emoji', label: 'Emoji (used when there is no image)' },
      { name: 'button_color', label: 'Button colour', type: 'color' },
    ],
  },
  groups: {
    path: 'groups', title: 'sub department', sortable: true,
    fields: [
      { name: 'group_name', label: 'Sub Department', required: true },
      { name: 'accounting_code', label: 'Accounting code' },
    ],
  },
  /**
   * Printing categories: the order a kitchen ticket comes out in.
   *
   * One field, because one field is all it is — a name. The order is the row
   * order, dragged, which is why `sortable` matters more here than the form
   * does: a venue reorders Breakfast, Mains and Desserts by moving them, not by
   * typing numbers into a column and working out the gaps.
   */
  'print-categories': {
    path: 'print-categories', title: 'printer category', sortable: true,
    fields: [
      { name: 'name', label: 'Category', required: true },
    ],
  },
  /**
   * Modifier groups: the questions a product asks before it goes on the bill.
   *
   * The two numbers are the whole behaviour of the prompt on the till, so they
   * are labelled as what they *do* rather than as min_select and max_select —
   * a manager setting up a steak should not have to work out that "most they
   * may pick: 1" is what closes the box on the first tap.
   *
   * The answers themselves are not edited here. They are a grid of buttons, so
   * they are laid out in the screen editor like every other grid of buttons —
   * which is what the "Edit answers" key opens. See schema_screens_modifiers.sql.
   */
  modifiers: {
    path: 'modifier-groups', title: 'modifier group',
    fields: [
      { name: 'name', label: 'Question (e.g. Mixers, How is it cooked?)', required: true },
      {
        name: 'min_select',
        label: 'Fewest they may pick (0 lets the operator skip)',
        type: 'number',
      },
      {
        name: 'max_select',
        label: 'Most they may pick (1 closes the box on the first tap, 0 = no limit)',
        type: 'number',
      },
    ],
    extraColumns: [
      {
        // The number worth spotting is 0: a group nobody laid out asks nothing,
        // and the till skips it rather than opening an empty box.
        cell: (r) =>
          Number(r.option_count)
            ? `${r.option_count} answer${Number(r.option_count) === 1 ? '' : 's'}`
            : '<span class="badge archived" title="No answers laid out yet, so the till skips this question.">empty</span>',
      },
      {
        cell: (r) =>
          Number(r.product_count)
            ? `${r.product_count} product${Number(r.product_count) === 1 ? '' : 's'}`
            : '<span class="muted">unused</span>',
      },
    ],
    rowActions: (r) =>
      r.screen_id
        ? iconBtn('tune', 'Edit the answers', `data-edit-answers="${r.screen_id}"`)
        : '',
  },
  /**
   * Mix & Match deals, and — new in 1.6.8.0 — which products are in one.
   *
   * "Instead of using PLU numbers can this be set to select products from a
   * drop down list with a search function." Worth saying what was actually
   * there: `bo_mix_match_products` has existed since the first schema and the
   * till has always read it, but the back office has never written it. There
   * was no PLU box to replace — the deals on the live database were populated
   * by hand — so this is the first way a venue can say what a deal is *for*.
   *
   * `plu_ids` is not a column on `bo_mix_match`; it is a second table, saved
   * by `afterSave` once the deal has an id. That is also why it is hidden from
   * the table: `extraColumns` shows the count instead, which is the part
   * anybody scanning the list wants.
   */
  'mix-match': {
    path: 'mix-match', title: 'deal', sortable: true,
    fields: [
      { name: 'name', label: 'Deal name', required: true },
      { name: 'trigger_qty', label: 'Trigger quantity', type: 'number' },
      { name: 'deal_price_minor', label: 'Deal price (£)', type: 'money' },
      {
        name: 'plu_ids',
        label: 'Products in this deal',
        type: 'products',
        hideInTable: true,
        hint: 'Search by name or PLU. The deal fires when the trigger quantity '
          + 'of any of these is on one bill.',
      },
      { name: 'active', label: 'Active', type: 'checkbox', render: yesNo },
    ],
    extraColumns: [
      {
        // Zero is the number worth spotting: a deal with no products never
        // fires, and until 1.6.8.0 there was no way to see that from here.
        cell: (r) =>
          Number(r.product_count)
            ? `${r.product_count} product${Number(r.product_count) === 1 ? '' : 's'}`
            : '<span class="badge archived" title="No products chosen, so this deal never fires on the till.">no products</span>',
      },
    ],
    /**
     * The catalogue, fetched when the form opens rather than with the page.
     * The Mix & Match list itself has no use for four hundred products, and a
     * venue looking at four deals should not pay for them.
     */
    choices: async () => {
      crudProductChoices = await api('/products');
    },
    /** The deal's products, fetched when the form opens. */
    prefill: async (row) =>
      row?.id
        ? {
            plu_ids: (await api(`/mix-match/${row.id}/products`))
              .map((p) => String(p.plu_id)),
          }
        : { plu_ids: [] },
    /**
     * Asked before anything is saved: a live deal with no products never
     * fires on the till, and the server refuses one (1.16.66). Asked here as
     * well because the deal is created before its products are written, so a
     * refusal there would leave a new deal behind with none.
     */
    check: (d) =>
      ticked(d.active) && ![].concat(d.plu_ids || []).map(Number).some((n) => Number.isFinite(n) && n > 0)
        ? 'Choose at least one product for this deal, or untick Active. A deal with no products never fires on the till.'
        : null,
    /** The second table, written once the deal has an id. */
    afterSave: async (id, data) =>
      api(`/mix-match/${id}/products`, {
        method: 'PUT',
        body: JSON.stringify({
          plu_ids: [].concat(data.plu_ids || []).map(Number).filter(Number.isFinite),
        }),
      }),
  },
  'finalise-keys': {
    path: 'finalise-keys', title: 'finalise key', sortable: true,
    fields: [
      { name: 'name', label: 'Name', required: true },
      { name: 'kind', label: 'Kind', type: 'select', options: ['cash', 'card', 'voucher', 'other'] },
      { name: 'opens_drawer', label: 'Opens drawer', type: 'checkbox', render: yesNo },
    ],
  },
  'error-reasons': {
    path: 'error-reasons', title: 'error reason', sortable: true,
    fields: [
      { name: 'reason', label: 'Reason', required: true },
      {
        name: 'applies_to',
        label: 'Applies to',
        type: 'select',
        render: reasonAction,
        // Five actions, each with its own list on the till.
        //
        // "Can we have reasons for No Sale, Refunds, Voids and Cancel (Void
        // and Cancel is already done just need to split them off." Cancel was
        // not done — the till was showing the void list when a check was
        // cancelled, which is why it looked done. It has its own list now,
        // seeded from each venue's void reasons so nobody starts with an
        // empty dialog, and it is theirs to edit apart.
        //
        // Labelled, not raw: the stored value is `no_sale` and a manager
        // choosing from this box should read "No Sale".
        options: [
          { value: 'void', label: 'Void — an item off a bill' },
          { value: 'cancel', label: 'Cancel — a whole check abandoned' },
          { value: 'refund', label: 'Refund — money back out of the drawer' },
          { value: 'no_sale', label: 'No Sale — the drawer opened with nothing sold' },
          { value: 'discount', label: 'Discount — money off' },
          { value: 'expense', label: 'Paid Out — money paid out of the drawer' },
          { value: 'wastage', label: 'Wastage — stock thrown away at the till' },
        ],
      },
    ],
  },
  tax: {
    path: 'tax', title: 'tax rate', sortable: true,
    fields: [
      { name: 'name', label: 'Name', required: true },
      { name: 'percentage', label: 'Percentage', type: 'number' },
      { name: 'is_default', label: 'Default', type: 'checkbox', render: yesNo },
    ],
  },
  vouchers: {
    path: 'vouchers', title: 'voucher', sortable: true,
    // A voucher prints and a voucher does not go in a wallet, and both halves
    // of that are deliberate. A wallet pass is a card that belongs to one named
    // person and updates in their pocket; a voucher is a code anybody holding
    // it can spend once. Putting one on a phone as a "card" would promise a
    // relationship the voucher does not have -- an offer that should live on a
    // phone is a Promotion, which has a pass type of its own.
    rowActions: (r) => printOnlyAction({
      what: 'voucher', id: r.id, name: r.name || r.code,
      why: 'A voucher is a code, not a card. Use Promotions for an offer that '
        + 'goes on a phone.',
    }),
    fields: [
      { name: 'code', label: 'Code', required: true },
      { name: 'name', label: 'Name' },
      { name: 'discount_type', label: 'Discount type', type: 'select', options: ['percent', 'amount'] },
      // `value` means one of two things depending on the type above, and the
      // old "(% or £)" label was wrong for half of them: an amount voucher is
      // stored in PENCE, so "5" there is 5p off, not £5. Spelling it out beats
      // a silent order-of-magnitude error on every amount voucher issued.
      { name: 'value', label: 'Value — whole percent, or PENCE for an amount (£5 = 500)', type: 'number' },
      { name: 'expires_on', label: 'Expires', type: 'date', render: (v) => (v ? date(v) : '—') },
      { name: 'starts_on', label: 'Valid from', type: 'date', hideInTable: true },
      { name: 'min_spend_minor', label: 'Minimum spend (pence, 0 = none)', type: 'number', hideInTable: true },
      { name: 'reusable', label: 'Can be used more than once', type: 'checkbox', hideInTable: true },
      { name: 'max_uses', label: 'Maximum uses (0 = unlimited)', type: 'number', hideInTable: true },
      { name: 'free_product_pluid', label: 'Free product PLU (optional)', type: 'number', nullable: true, hideInTable: true },
      // Visual editor: how the voucher key looks on the till.
      { name: 'button_label', label: 'Button label (blank = name)', hideInTable: true },
      { name: 'button_colour', label: 'Button colour', type: 'color', hideInTable: true },
      { name: 'button_size', label: 'Button size', type: 'select',
        options: ['small', 'medium', 'large'], hideInTable: true },
      { name: 'icon', label: 'Icon (emoji)', hideInTable: true },
      { name: 'active', label: 'Active', type: 'checkbox', render: yesNo },
    ],
  },
};

/** How a field's stored value is shown in a table cell. */
function cellText(field, value) {
  if (field.render) return field.render(value);
  if (field.type === 'money') return money(value);
  // Show a picture as a picture and a colour as a swatch. A raw URL in a table
  // cell is unreadable and stretches the column past everything beside it.
  if (field.type === 'image') {
    return value ? `<img class="thumb" src="${esc(value)}" alt="" />` : '—';
  }
  if (field.type === 'color') {
    return value
      ? `<span class="swatch" style="background:${esc(value)}"></span>${esc(value)}`
      : '—';
  }
  return esc(String(value ?? '—'));
}

/**
 * Choose a picture: the preview, the button, and the value that gets saved.
 *
 * WHY THIS IS A FUNCTION AND NOT A TEXT BOX
 *
 * Half the picture fields in the back office were an input labelled "Image
 * URL", which asks a publican to go and find a web address for a photograph of
 * their own dining room. There is nowhere for them to get one: the photograph
 * is on their phone. The only people who could fill those boxes in were people
 * who had already uploaded the picture somewhere else.
 *
 * The upload path already existed — crop, resize, post to /api/product-image —
 * but only inside the modal form builder. This is that same path, extracted, so
 * a page that is not a modal can use it too.
 *
 * WHAT IT RENDERS
 *
 * A hidden input carrying the URL, which is what gets read on save, so an
 * untouched field keeps the picture it already had; a preview beside it,
 * because a filename is not a picture and the whole question here is whether it
 * looks right; and a button to remove one, because a venue that took the wrong
 * photograph has no other way back to none.
 *
 * `wireImagePickers` has to be called on whatever contains it.
 */
function imagePicker(name, value, {
  crop = 'square',
  label = 'Choose a picture',
  // Where the file goes. Product images and venue logos share one route;
  // a photograph of a person has its own, because a venue has to be able to
  // find, replace and delete those on request and the two should be separable
  // later without rewriting every URL in the database.
  endpoint = '/api/product-image',
} = {}) {
  const has = !!(value && String(value).trim());
  // One unit: the preview tile, and a single row of equal buttons under it
  // (owner, 2026-12-11: "picture image and button layout can be improved
  // properly"). The phone screenshots showed a dashed tile beside one huge
  // "Choose a picture" button, which read as two unrelated things. Both file
  // inputs go through the same editor and upload.
  //
  // The tile's own file input is for a tap on the picture. It is hidden from
  // the keyboard and screen readers so they meet one "Choose" control, not two
  // that do the same thing.
  const fileInput = (extra = '') => `<input type="file" accept="image/*"
                 data-upload-for="${esc(name)}" data-crop-shape="${esc(crop)}"
                 data-upload-to="${esc(endpoint)}" ${extra} />`;
  return `
    <input type="hidden" name="${esc(name)}" id="${esc(name)}" value="${esc(value ?? '')}" />
    <div class="img-field${has ? ' has-img' : ''}" data-img-for="${esc(name)}" data-crop-shape="${esc(crop)}" data-upload-to="${esc(endpoint)}">
      <label class="img-tile${has ? ' has' : ''}${crop === 'landscape' ? ' wide' : ''}" title="${esc(label)}">
        ${has ? `<img class="img-preview" src="${esc(value)}" alt="" />` : IMG_PLACEHOLDER}
        <span class="img-busy" aria-hidden="true"></span>
        ${fileInput('tabindex="-1" aria-hidden="true"')}
      </label>
      <div class="img-acts" role="group" aria-label="Picture">
        <label class="btn small filepick-btn">
          ${IMG_ICONS.choose}<span>${esc(has ? 'Replace' : label)}</span>
          ${fileInput(`aria-label="${esc(label)}"`)}
        </label>
        <button type="button" class="btn small ghost img-edit" data-img-edit="${esc(name)}"
                title="Crop, zoom and rotate" aria-label="Edit picture: crop, zoom and rotate" ${has ? '' : 'hidden'}>${IMG_ICONS.edit}<span>Edit</span></button>
        <button type="button" class="btn small ghost img-remove" data-img-clear="${esc(name)}"
                aria-label="Remove picture" ${has ? '' : 'hidden'}>${IMG_ICONS.remove}<span>Remove</span></button>
      </div>
    </div>`;
}

// Line icons for the picture buttons and the editor's tools. Drawn with the
// text colour so the quiet red of Remove and the lime of a primary button carry
// through without a second set of icons.
const IMG_ICON = (d) => `<svg class="img-ico" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false"><path d="${d}"/></svg>`;
const IMG_ICONS = {
  choose: IMG_ICON('M4 7h3l2-3h6l2 3h3a1 1 0 0 1 1 1v11a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1z M12 10.5a3.5 3.5 0 1 0 0 7a3.5 3.5 0 1 0 0-7z'),
  edit: IMG_ICON('M6 2v14a2 2 0 0 0 2 2h14 M2 6h14a2 2 0 0 1 2 2v14'),
  remove: IMG_ICON('M4 7h16 M10 11v6 M14 11v6 M6 7l1 13h10l1-13 M9 7V4h6v3'),
  rotL: IMG_ICON('M3 4v6h6 M3.5 15a9 9 0 1 0 2.1-9.4L3 10'),
  rotR: IMG_ICON('M21 4v6h-6 M20.5 15a9 9 0 1 1-2.1-9.4L21 10'),
  zoomIn: IMG_ICON('M11 4a7 7 0 1 0 0 14a7 7 0 1 0 0-14z M20 20l-4-4 M8 11h6 M11 8v6'),
  zoomOut: IMG_ICON('M11 4a7 7 0 1 0 0 14a7 7 0 1 0 0-14z M20 20l-4-4 M8 11h6'),
  fit: IMG_ICON('M4 9V4h5 M20 9V4h-5 M4 15v5h5 M20 15v5h-5 M9 9h6v6H9z'),
  fill: IMG_ICON('M3 3h18v18H3z M8 12h8 M12 8v8'),
  reset: IMG_ICON('M4 12a8 8 0 1 0 2.3-5.7 M4 4v4h4'),
};

const IMG_PLACEHOLDER = `<span class="img-ph"><svg viewBox="0 0 24 24" width="26" height="26" aria-hidden="true"><path d="M4 5h16a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z M3 16l5-5 4 4 3-3 6 6 M15.5 9.5h.01"/></svg><small>Add a picture</small></span>`;

/**
 * Make every picker inside `root` work.
 *
 * Idempotent: a page that redraws part of itself can call this again without
 * binding the same input twice, which would upload the same photograph twice
 * and race the two replies.
 */
const COLOUR_CHOICES = ['#a5c715', '#1e9e4a', '#14b8a6', '#2f7df6', '#5e35b1', '#ec4899', '#d92d20', '#f59e0b', '#8b5e3c', '#64748b', '#0b0e0a', '#ffffff'];
/** Ring the chip that matches the colour now chosen, in the field `el` is part of. */
function colourMark(el) {
  const label = el.closest('label, .form-bare, .colour-wrap') || el.parentElement.parentElement;
  const v = (label.querySelector('.colour-field input[type=text]') || {}).value || '';
  label.querySelectorAll('.colour-chip').forEach((c) => c.classList.toggle('on', c.dataset.colour === v.toLowerCase()));
}
document.addEventListener('click', (e) => {
  const chip = e.target.closest && e.target.closest('.colour-chip');
  if (!chip) return;
  e.preventDefault();
  const label = chip.closest('label, .form-bare') || chip.parentElement.parentElement;
  const field = label.querySelector('.colour-field');
  if (!field) return;
  field.querySelector('input[type=color]').value = chip.dataset.colour;
  const text = field.querySelector('input[type=text]');
  text.value = chip.dataset.colour;
  text.dispatchEvent(new Event('change', { bubbles: true }));
  colourMark(text);
});

function wireImagePickers(root) {
  if (!root) return;

  /** Crop, upload and show one picture; `src` is a File or Blob. */
  const place = async (wrap, name, src) => {
    let blob;
    try {
      // Zoom, pan and crop, so what is stored is the shape the page will draw
      // it in rather than whatever came off a camera.
      // People are seen in a circle; everything else as itself (2026-12-11).
      document.body.classList.toggle('crop-round', /photo/.test(name));
      blob = await openCropper(src, wrap.dataset.cropShape || 'square');
    } catch (err) {
      // Cancel is not a failure and says nothing. A file the browser cannot
      // draw (a PDF picked from Files, a camera format it does not know) used
      // to fail just as silently, which looked like the button was broken.
      if (err && err.message === 'Bad image') toast('That file could not be opened as a picture. Try a JPEG or PNG.', 'error');
      return;
    }
    if (!blob) return;
    // Keep the file as chosen, so a second Edit starts from the full-size
    // original rather than re-cropping the 512px copy and losing detail.
    if (src instanceof Blob && !wrap.dataset.editing) imgOriginals.set(wrap, src);
    const tile = wrap.querySelector('.img-tile');
    const say = wrap.querySelector('.filepick-btn span');
    const was = say?.textContent;
    if (say) say.textContent = 'Uploading…';
    tile?.classList.add('busy');
    wrap.setAttribute('aria-busy', 'true');
    wrap.querySelectorAll('.img-acts button').forEach((b) => { b.disabled = true; });
    const body = new FormData();
    body.append('image', blob, 'image.png');
    try {
      const res = await fetch(wrap.dataset.uploadTo || '/api/product-image', {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}` },
        body,
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Upload failed');
      const hidden = root.querySelector(`[name="${CSS.escape(name)}"]`) || document.getElementById(name);
      if (hidden) hidden.value = data.url;
      wrap.querySelectorAll('.img-preview, .img-ph').forEach((n) => n.remove());
      const img = document.createElement('img');
      img.className = 'img-preview';
      img.src = data.url;
      img.alt = '';
      if (tile) { tile.prepend(img); tile.classList.add('has'); } else wrap.prepend(img);
      wrap.querySelector('[data-img-clear]')?.removeAttribute('hidden');
      wrap.querySelector('[data-img-edit]')?.removeAttribute('hidden');
      wrap.classList.add('has-img');
      if (say) say.textContent = 'Replace';
    } catch (err) {
      toast(err.message, 'error');
      if (say) say.textContent = was || 'Choose a picture';
    } finally {
      tile?.classList.remove('busy');
      wrap.removeAttribute('aria-busy');
      wrap.querySelectorAll('.img-acts button').forEach((b) => { b.disabled = false; });
    }
  };

  root.querySelectorAll('[data-upload-for]').forEach((input) => {
    if (input.dataset.wired) return;
    input.dataset.wired = '1';
    input.addEventListener('change', async () => {
      const file = input.files[0];
      input.value = '';
      if (!file) return;
      const wrap = input.closest('.img-field');
      if (wrap) await place(wrap, input.dataset.uploadFor, file);
    });
  });

  // Edit the picture already there in the same editor, saved as a new
  // picture. The original file is used when this page still has it; a
  // picture saved on an earlier visit is fetched back instead.
  root.querySelectorAll('[data-img-edit]').forEach((btn) => {
    if (btn.dataset.wired) return;
    btn.dataset.wired = '1';
    btn.addEventListener('click', async () => {
      const wrap = btn.closest('.img-field');
      const src = wrap?.querySelector('.img-preview')?.src;
      if (!src) return;
      let blob = imgOriginals.get(wrap);
      try {
        if (!blob) blob = await (await fetch(src)).blob();
      } catch {
        toast('That picture could not be opened for editing. Choose it again instead.', 'error');
        return;
      }
      wrap.dataset.editing = '1';
      try { await place(wrap, btn.dataset.imgEdit, blob); } finally { delete wrap.dataset.editing; }
    });
  });

  root.querySelectorAll('[data-img-clear]').forEach((btn) => {
    if (btn.dataset.wired) return;
    btn.dataset.wired = '1';
    btn.addEventListener('click', () => {
      const name = btn.dataset.imgClear;
      const hidden = root.querySelector(`[name="${CSS.escape(name)}"]`)
        || document.getElementById(name);
      if (hidden) hidden.value = '';
      const wrap = btn.closest('.img-field');
      wrap?.querySelector('.img-preview')?.remove();
      const tile = wrap?.querySelector('.img-tile');
      if (tile && !tile.querySelector('.img-ph')) { tile.insertAdjacentHTML('afterbegin', IMG_PLACEHOLDER); tile.classList.remove('has'); }
      const say = wrap?.querySelector('.filepick-btn span');
      if (say) say.textContent = 'Choose a picture';
      wrap?.querySelector('[data-img-edit]')?.setAttribute('hidden', '');
      wrap?.classList.remove('has-img');
      if (wrap) imgOriginals.delete(wrap);
      btn.hidden = true;
      // Focus would otherwise fall to the page when the button hides itself.
      wrap?.querySelector('.filepick-btn input[type=file]')?.focus();
    });
  });
}

/** The file each picture field was last given, for Edit to start from. */
const imgOriginals = new WeakMap();

/**
 * Let a table become a stack of cards on a phone.
 *
 * Below 760px `.table-cards` drops the heading row, so every cell has to carry
 * its own heading — and it takes it from the very `<th>` it sits under rather
 * than from a second list written beside the row. A duplicate list is a list
 * that goes stale: a column renamed in the markup would go on being labelled
 * with the old word on every phone, and nothing on a desktop would ever show
 * it. Read it from the table and the two cannot disagree.
 *
 * An empty heading — the drag handle's column, the actions column on a
 * programming screen — labels nothing, which is what the CSS wants: those
 * cells show their contents alone.
 */
function cardsOnPhone(table) {
  if (!table) return;

  const headings = [...(table.tHead?.rows[0]?.cells || [])].map((th) =>
    th.textContent.trim()
  );
  // A table with no headings has nothing to label its cells with, and a card
  // of unlabelled values is worse than a row of them. It keeps scrolling.
  if (!headings.some(Boolean)) return;

  const body = table.tBodies[0];
  if (!body) return;

  table.classList.add('table-cards');
  labelRows(body, headings);

  // Rows are re-drawn by all sorts of things that never come back through
  // here: a save, a delete, a websocket nudge, a filter box. The class stays on
  // the table when they do, so without this the new rows would be cards whose
  // cells had lost their headings — labels that vanish on the second render
  // are worse than labels that were never there, because nobody can reproduce
  // it. Watching the tbody costs nothing and cannot get out of step.
  //
  // childList only, so writing the attributes below does not re-trigger it.
  if (!table.dataset.cardsWatched) {
    table.dataset.cardsWatched = '1';
    new MutationObserver(() => labelRows(body, headings)).observe(body, {
      childList: true,
    });
  }
}

/** Put each cell under the heading it belongs to. */
function labelRows(body, headings) {
  for (const row of body.rows) {
    // The "Nothing yet." row spans the lot and is under no column at all.
    if (row.cells.length === 1 && row.cells[0].hasAttribute('colspan')) continue;
    [...row.cells].forEach((cell, i) => {
      if (isActionsCell(cell)) cell.classList.add('row-actions-cell');
      else if (headings[i]) cell.setAttribute('data-label', headings[i]);
    });
  }
}

/**
 * Is this cell the row's buttons and nothing else?
 *
 * Asked rather than declared, because twenty screens put their Edit and Delete
 * in the last cell and not one of them marks it as anything. On a phone that
 * cell needs the full width of the card instead of being squeezed against the
 * right-hand edge — which, in a table being dragged sideways, is where it was
 * hiding in the first place.
 *
 * Deliberately strict: buttons, or a wrapper full of them, and no loose text.
 * A cell reading "£4.60 [Refund]" is a value with a button after it and should
 * stay a labelled row like any other.
 */
function isActionsCell(cell) {
  const kids = [...cell.children];
  if (!kids.length) return false;
  if (!kids.every((el) => el.matches('.btn, .icon-btn, .row-actions'))) return false;
  return ![...cell.childNodes].some(
    (node) => node.nodeType === Node.TEXT_NODE && node.textContent.trim()
  );
}

/**
 * Every table on the view that has just loaded becomes cards on a phone.
 *
 * Done once, here, rather than in each of the twenty loaders. Back office
 * users, Customers, Vouchers, Promotions, Gift cards, Deposits, Automation
 * rules, Tax, Mix and match, Error reasons — every one of them was a table
 * eight or ten columns wide that a phone could only be dragged sideways
 * through, with the row's own buttons off the right-hand edge. They are one
 * shape and they get one fix, and the next screen someone adds gets it without
 * having to know about it.
 *
 * `data-no-cards` opts a table out. Only the report sections do: they are read
 * column against column, and seven money columns stacked into label/value pairs
 * is a page nobody can total by eye. The catalogue, which is edited in place,
 * does become cards — its editable cells stack, label above control, which is a
 * better form on a phone than a row of squeezed inputs.
 */
function cardsInView() {
  document
    .querySelectorAll('.view:not([hidden]) table:not([data-no-cards])')
    .forEach(cardsOnPhone);
}

async function loadCrud(key) {
  const cfg = CRUD[key];
  const rows = await api(`/${cfg.path}`);
  const body = $(key);
  if (!body) return;

  // Some fields exist only to be edited (the voucher button styling, say) and
  // would make the table unreadable if every one got a column.
  const columns = cfg.fields.filter((f) => !f.hideInTable);
  // Columns the server computes and the form never edits — how many answers a
  // modifier group holds, how many products ask it. Read-only by construction:
  // they are not fields, so nothing tries to save them back.
  const extras = cfg.extraColumns || [];
  const span = columns.length + extras.length + 1 + (cfg.sortable ? 1 : 0);
  body.innerHTML = rows
    .map(
      (r) => `<tr data-row-id="${r.id}">
        ${cfg.sortable ? '<td class="drag-cell"><span class="drag-handle" title="Drag to reorder">⋮⋮</span></td>' : ''}
        ${columns
          .map((f, i) =>
            // The first column is the card's title on a phone rather than
            // another label/value pair: on Departments that is the department's
            // own name, which is what somebody scanning the list is looking
            // for. The rest are labelled by cardLabels() below.
            i === 0
              ? `<td class="card-title">${cellText(f, r[f.name])}</td>`
              : `<td>${cellText(f, r[f.name])}</td>`
          )
          .join('')}
        ${extras.map((c) => `<td>${c.cell(r)}</td>`).join('')}
        <td class="right nowrap row-actions-cell">
          ${cfg.rowActions ? cfg.rowActions(r) : ''}
          ${iconBtn('edit', 'Edit', `data-edit="${key}" data-id="${r.id}"`)}
          ${iconBtn('del', 'Delete', `data-del="${cfg.path}" data-id="${r.id}"`, 'danger')}
        </td>
      </tr>`
    )
    .join('') ||
    `<tr><td colspan="${span}" class="empty">Nothing yet.</td></tr>`;

  // Stated here rather than on nine <table>s in index.html, so a programming
  // screen added later gets the phone layout without anybody remembering to.
  cardsOnPhone(body.closest('table'));

  if (cfg.sortable) makeSortable(body, cfg.path);
}

/**
 * Build the modal fields for a CRUD row, prefilled from `row` on edit.
 * Money fields store pence but edit in pounds, so they convert both ways.
 */
/**
 * The catalogue, for a picker that chooses products inside a CRUD form.
 *
 * Module-level rather than passed through, because `fieldHtml` renders from a
 * field description alone and the alternative is threading a products array
 * through four call sites that have no other use for one. Filled by a config's
 * `choices()` hook immediately before the form is built.
 */
let crudProductChoices = [];

function crudModalFields(cfg, row = {}) {
  return cfg.fields.map((f) => {
    let value = row[f.name];
    if (f.type === 'money' && value != null) value = (Number(value) / 100).toFixed(2);
    if (f.type === 'checkbox') value = Number(value) ? 1 : 0;
    if (f.type === 'date' && value) value = String(value).slice(0, 10);
    if (f.type === 'products') {
      return { ...f, options: crudProductChoices, value: value ?? [] };
    }
    return { ...f, value: value ?? (f.type === 'checkbox' ? 0 : '') };
  });
}

/** Turn modal form data back into the API's expected shape (pence, 1/0). */
function crudPayload(cfg, data) {
  const out = { ...data };
  for (const f of cfg.fields) {
    if (f.type === 'money') out[f.name] = Math.round(parseFloat(out[f.name] || '0') * 100);
    if (f.type === 'checkbox') out[f.name] = out[f.name] ? 1 : 0;
    // The sentinel comes off and what is left is the answer — an array, which
    // may legitimately be empty. See the field renderer for why it is needed.
    if (f.type === 'allergens') {
      const raw = out[f.name];
      const values = raw === undefined ? [] : [].concat(raw).map(String);
      out[f.name] = values.filter((v) => v !== '__answered__');
    }
    // A blank number means "none", which for a NOT NULL DEFAULT 0 column is 0,
    // not NULL — MySQL rejects NULL there under strict mode, so leaving
    // "minimum spend" empty would fail the entire save with a 500. Columns that
    // are genuinely nullable opt in with `nullable: true`.
    if (f.type === 'number') {
      out[f.name] = out[f.name] === ''
        ? (f.nullable ? null : 0)
        : Number(out[f.name]);
    }
  }
  return out;
}

/**
 * Make a table body's rows drag-reorderable by their handle, then persist the
 * new order to `/{path}/reorder` on drop.
 *
 * Built on the native HTML5 drag API rather than a library — the whole back
 * office ships as three plain files with no build step, and pulling in a
 * sortable dependency would break that. The row being dragged is tracked in a
 * closure; on drop we read the DOM's row order and send just the id list.
 */
function makeSortable(tbody, path) {
  let dragging = null;

  tbody.querySelectorAll('tr[data-row-id]').forEach((tr) => {
    const handle = tr.querySelector('.drag-handle');
    if (!handle) return;

    // Only the handle starts a drag, so selecting text in a cell still works.
    handle.addEventListener('mousedown', () => (tr.draggable = true));
    tr.addEventListener('mouseup', () => (tr.draggable = false));

    tr.addEventListener('dragstart', (e) => {
      dragging = tr;
      tr.classList.add('dragging');
      e.dataTransfer.effectAllowed = 'move';
    });

    tr.addEventListener('dragend', async () => {
      tr.classList.remove('dragging');
      tr.draggable = false;
      dragging = null;
      // The order the rows now sit in is the order to save.
      const order = [...tbody.querySelectorAll('tr[data-row-id]')].map(
        (r) => Number(r.dataset.rowId)
      );
      try {
        await api(`/${path}/reorder`, {
          method: 'PUT',
          body: JSON.stringify({ order }),
        });
      } catch (err) {
        toast(err.message, 'error');
        render();
      }
    });

    tr.addEventListener('dragover', (e) => {
      e.preventDefault();
      if (!dragging || dragging === tr) return;
      const rect = tr.getBoundingClientRect();
      // Insert above or below the row under the cursor depending on which half
      // it is over, so the drop lands where the manager is aiming.
      const after = e.clientY - rect.top > rect.height / 2;
      tbody.insertBefore(dragging, after ? tr.nextSibling : tr);
    });
  });
}

/**
 * Which views fetch something when they open.
 *
 * Lifted out of render() so that show() can consult it as well. It has to know
 * whether the view it is about to display will be filled in later, because that
 * is the difference between drawing a skeleton and drawing nothing.
 */
const VIEW_LOADERS = {
    price_levels: loadPriceLevels,
    dashboard: loadDashboard,
    features: loadFeatures,
    vesopa_ai: loadVesopaAi,
    report: loadReports,
    sales_explorer: loadExplorer,
    till_report: loadTillReport,
    bill_report: loadBillReport,
    timesheets: loadTimesheets,
    products: loadProducts,
    // Stock Control: the loaders are in stock.js.
    stock: loadStockLevels,
    stock_orders: loadStockOrders,
    stock_wastage: () => loadStockDocs('wastage'),
    stock_adjustments: () => loadStockDocs('adjustment'),
    stock_takes: () => loadStockDocs('stocktake'),
    stock_spot_checks: () => loadStockDocs('spot_check'),
    stock_recipes: loadStockRecipes,
    stock_suppliers: loadStockSuppliers,
    stock_pack_sizes: loadStockPackSizes,
    users: loadUsers,
    user_roles: loadUserRoles,
    staff: loadStaff,
    permission_groups: loadPermissionGroups,
    customers: loadCustomers,
    offices: loadOffices,
    licences: loadAdminLicences,
    billing: loadBilling,
    backups: loadBackups,
    tables: loadFloor,
    dinein: loadDineIn,
    dinein_menu: loadDineInMenu,
    dinein_qr: loadDineInQr,
    dinein_orders: loadDineInOrders,
    express: loadExpress,
    tap: loadTap,
    program_departments: () => loadCrud('departments'),
    program_groups: () => loadCrud('groups'),
    printer_categories: () => loadCrud('print-categories'),
    import: () => { loadImport(); loadCustomerImport(); },
    run_report: loadRunReport,
    report_schedules: loadReportSchedules,
    modifiers: () => loadCrud('modifiers'),
    mix_match: () => loadCrud('mix-match'),
    finalise_keys: () => loadCrud('finalise-keys'),
    error_reasons: () => loadCrud('error-reasons'),
    tax: () => loadCrud('tax'),
    idle: loadIdle,
    kitchen: loadKitchen,
    screens: loadScreens,
    vouchers: () => loadCrud('vouchers'),
    receipt_designer: loadReceiptDesigner,
    card_payments: loadCardPayments,
    accounting: loadXero,
    vesopa_play: loadPlay,
    promotions: loadPromotions,
    gift_cards: loadGiftCards,
    deposits: loadDeposits,
    staff_drinks: loadStaffDrinks,
    loyalty_schemes: loadSchemes,
    loyalty: loadLoyalty,
    cards: loadCards,
    gym: loadGym,
    memberships: loadMemberships,
    events: loadEvents,
    modules: loadModules,
    admin_modules: loadAdminModules,
    support_staff: loadSupportStaff,
    wallet: loadWallet,
    loyalty_app: loadLoyaltyApp,
    devices: loadDevices,
    virtual_printers: loadVirtualPrinters,
    activity_log: loadActivity,
    tender: loadTender,
    rules: loadRules,
    templates: loadTemplates,
    subscriptions: loadSubscriptions,
    feedback: loadFeedback,
  };

/**
 * Nothing to look at, in the shape of what is coming.
 *
 * A view keeps its heading — that is already correct and switching it out for
 * a grey bar would be a step backwards — and everything below it is replaced
 * until the data lands. Done by adding a class rather than by emptying the
 * view, so no loader has to cooperate and nothing is destroyed: when the class
 * comes off, whatever the loader wrote is underneath.
 */
function paintSkeleton(view) {
  const section = $(`view-${view}`);
  if (!section) return;
  section.classList.add('is-loading');
  if (section.querySelector(':scope > .view-skeleton')) return;

  const sk = document.createElement('div');
  sk.className = 'view-skeleton';
  sk.setAttribute('aria-hidden', 'true');
  // Two shapes: pages that lead with figures, and pages that lead with a list.
  const figures = ['dashboard', 'report', 'financial', 'till_report', 'bill_report'];
  // The shape of what is coming, in the new back office too (owner,
  // 2026-12-11: "Skeleton loading was better than loading V inside"): the V
  // is for a fresh start only (v2_shell.js), never inside a page.
  sk.innerHTML = figures.includes(view) ? SKELETONS.stats : SKELETONS.list;

  const head = section.querySelector(':scope > .page-head');
  if (head && head.nextSibling) section.insertBefore(sk, head.nextSibling);
  else section.appendChild(sk);
}

/**
 * Long lists a part at a time (owner, 2026-12-17: "the products and other
 * pages where too many data is there, load few first and load lazy on scroll
 * before the scroll ends and skeleton first while loading").
 *
 * The first rows are drawn at once; grey rows in the list's own shape stand
 * at its end, and well before they scroll into sight (1500px early) the next
 * rows take their place. Drawing a thousand products with their dropdowns
 * took the iPad a long moment; drawing forty does not. Everything else about
 * the list (filters, counts, select-all) still works on all the rows: only
 * the drawing waits. `tbody.growAll()` draws the rest at once, for code that
 * needs every row in the page.
 */
const GROW_FIRST = 40;
const GROW_STEP = 60;
function growRows(tbody, rows, toHtml, empty = '', { first = GROW_FIRST, step = GROW_STEP } = {}) {
  if (!tbody) return;
  if (tbody.growStop) tbody.growStop();
  tbody.growStop = null;
  tbody.growAll = () => {};
  // Drawn again (a price changed on a till, a filter typed): as many rows as
  // were already there, so a manager far down the list keeps their place.
  let shown = Math.min(rows.length, Math.max(first, tbody.growShown || 0));
  tbody.growShown = shown;
  tbody.innerHTML = rows.slice(0, shown).map(toHtml).join('') || empty;
  if (shown >= rows.length || typeof IntersectionObserver !== 'function') {
    if (shown < rows.length) tbody.insertAdjacentHTML('beforeend', rows.slice(shown).map(toHtml).join(''));
    return;
  }
  const cols = Math.max(1, (tbody.closest('table')?.querySelector('thead tr')?.cells.length) || 1);
  const more = document.createElement('tr');
  more.className = 'grow-more';
  more.setAttribute('aria-hidden', 'true');
  more.innerHTML = `<td colspan="${cols}"><span class="grow-sk"></span><span class="grow-sk"></span><span class="grow-sk"></span></td>`;
  tbody.append(more);
  const add = (n) => {
    const next = rows.slice(shown, shown + n);
    shown += next.length;
    tbody.growShown = shown;
    more.insertAdjacentHTML('beforebegin', next.map(toHtml).join(''));
    if (shown >= rows.length) stop();
    tbody.dispatchEvent(new CustomEvent('rows-grown', { bubbles: true }));
  };
  // A phone's page scrolls in <main>, not the window: watch the right one.
  const main = tbody.closest('main');
  const root = main && /(auto|scroll)/.test(getComputedStyle(main).overflowY) ? main : null;
  const io = new IntersectionObserver((seen) => {
    if (seen.some((e) => e.isIntersecting)) add(step);
  }, { root, rootMargin: '0px 0px 1500px 0px' });
  io.observe(more);
  function stop() {
    io.disconnect();
    more.remove();
    tbody.growStop = null;
    tbody.growAll = () => {};
  }
  tbody.growStop = stop;
  tbody.growAll = () => { if (shown < rows.length) add(rows.length - shown); };
}

function clearSkeleton(view) {
  const section = $(`view-${view}`);
  if (!section) return;
  // What the loader drew comes in gently (the new back office styles it; v2.css).
  if (section.classList.contains('is-loading')) {
    section.classList.add('is-revealed');
    clearTimeout(section.revealTimer);
    section.revealTimer = setTimeout(() => section.classList.remove('is-revealed'), 400);
  }
  section.classList.remove('is-loading');
  section.querySelectorAll(':scope > .view-skeleton').forEach((el) => el.remove());
}

function render() {
  const view = currentView;
  const load = VIEW_LOADERS[view];

  if (load) {
    // Returned, so pull-to-refresh (v2.js) can spin until the figures are in.
    return Promise.resolve(load())
      .then(() => {
        const section = $(`view-${view}`);
        if (section) section.dataset.loaded = '1';
      })
      .then(cardsInView)
      .catch((e) => console.error(e))
      .finally(() => {
        clearSkeleton(view);
        loadbar.done();
      });
  } else {
    // A view with nothing to fetch still has to finish the bar, or it creeps
    // towards the end for ever on every page that is already drawn.
    clearSkeleton(view);
    loadbar.done();
  }
}
// ---- New reports ----------------------------------------------------------

/**
 * Sales Explorer: a page at a time, fetched before the scroll gets there.
 *
 * This page used to ask for five hundred lines and draw all of them. A venue
 * with a busy Saturday has five hundred lines by lunchtime, and on a phone —
 * where every one of them is a card of five fields — that is a wait, a scroll
 * bar that lies about how much is left, and a page that janks all the way
 * down.
 *
 * So it loads sixty, and the next sixty are already on their way by the time
 * the last of them comes into view: the sentinel below the table is watched
 * with 500px of margin, which at a normal scrolling speed is about a second of
 * warning. Done well this is invisible — the list simply never ends and never
 * stalls — which is the whole point.
 *
 * `token` guards against a race that is easy to hit here: change the date and
 * press Search while a page is still in flight, and the old request comes back
 * afterwards and appends yesterday's lines under today's heading. Each search
 * takes a number, and a reply carrying the wrong one is dropped.
 */
const EX_PAGE = 100;
let exFeed = { token: 0, offset: 0, done: false, loading: false, watcher: null };

async function loadExplorer() {
  exDepartments();
  exFeed.watcher?.disconnect();
  exFeed = { token: exFeed.token + 1, offset: 0, done: false, loading: false, watcher: null };

  $('explorer').innerHTML = '';
  exSay('');
  exWatch();
  await exFill();
}

/**
 * Sales Explorer's Department: the venue's departments, asked once a visit
 * (owner, 2026-12-15: "it should be like selection option. From the server,
 * it should fetch how many departments are there"). Choosing one searches.
 */
let exDeptsAsked = false;
async function exDepartments() {
  const sel = $('ex-dept');
  if (!sel || sel.tagName !== 'SELECT' || exDeptsAsked) return;
  exDeptsAsked = true;
  if (!sel.dataset.wired) {
    sel.dataset.wired = '1';
    sel.addEventListener('change', () => loadExplorer());
  }
  const rows = await api('/departments').catch(() => []);
  const names = [...new Set((Array.isArray(rows) ? rows : []).map((d) => d.department_name).filter(Boolean))];
  const keep = sel.value;
  sel.innerHTML = '<option value="">All departments</option>'
    + names.map((n) => `<option value="${esc(n)}">${esc(n)}</option>`).join('');
  if (names.includes(keep)) sel.value = keep;
}

/** The line under the table: loading, finished, or nothing at all. */
function exSay(text, spinning = false) {
  feedSay('ex-more', text, spinning);
}

/** Fetch and append the next page. */
async function exNextPage() {
  if (exFeed.loading || exFeed.done) return;
  const mine = exFeed.token;
  exFeed.loading = true;
  // Deliberately silent. A "Loading more…" line that appears and vanishes
  // under a list somebody is reading is the loading *becoming* visible; the
  // fetch runs far enough ahead (see FEED_MARGIN) that there is nothing to
  // wait for, and a message about it is only a chance to notice a wait that
  // did not happen. The first page still shows the skeleton, and the end of
  // the list still says how many there were.

  const params = new URLSearchParams();
  if ($('ex-from').value) params.set('from', $('ex-from').value);
  if ($('ex-to').value) params.set('to', $('ex-to').value);
  if ($('ex-dept').value) params.set('department', $('ex-dept').value);
  params.set('limit', String(EX_PAGE));
  params.set('offset', String(exFeed.offset));

  try {
    const rows = await api(`/sales-explorer?${params}`);
    // A reply to a search that has since been replaced.
    if (mine !== exFeed.token) return;

    $('explorer').insertAdjacentHTML(
      'beforeend',
      rows
        .map(
          (r) => `<tr class="clickable" data-receipt="${esc(r.id)}">
        <td>${date(r.closed_at)} ${time(r.closed_at)}</td>
        <td>${esc(r.name)}</td>
        <td>${esc(r.department)}</td>
        <td class="right">${r.quantity}</td>
        <td class="right">${money(r.line_total_minor)}</td>
      </tr>`
        )
        .join('')
    );

    exFeed.offset += rows.length;
    // A short page is the last page. Asking again to be told "none" costs a
    // round trip and a query to learn nothing.
    exFeed.done = rows.length < EX_PAGE;

    if (!exFeed.offset) {
      $('explorer').innerHTML =
        '<tr><td colspan="5" class="empty">No matching sales.</td></tr>';
      exSay('');
    } else if (exFeed.done) {
      exSay(`All ${exFeed.offset} lines.`);
    } else {
      exSay('');
    }
  } catch (e) {
    if (mine === exFeed.token) exSay(e.message);
  } finally {
    if (mine === exFeed.token) exFeed.loading = false;
  }
}

function exFill() {
  return feedFill('ex-more', exFeed, exNextPage);
}

function exWatch() {
  exFeed.watcher = feedWatch('ex-more', exFill);
}

/* ---------------------------------------------------------------------------
   A list that loads as it is scrolled

   Two tables in the back office are unbounded — every sale line in the Sales
   Explorer, every bill in the Bill Report — and both have to answer the same
   two questions: when is the next page wanted, and what stops it. Written once
   here; each page brings its own fetch, its own row, and a `feed` holding
   `{ token, offset, done, loading, watcher }`.
   --------------------------------------------------------------------------- */

/** How much warning the foot of a list gets, in pixels of scroll. */
// How far ahead of the fold the next page is fetched.
//
// 500 meant the request went out as the last row arrived on screen, so on a
// slow connection somebody scrolling steadily hit the bottom and waited. At
// 1400 the page after this one is usually already in hand by the time it is
// needed, and the list simply never ends — which is the whole point of loading
// as you scroll rather than paging.
const FEED_MARGIN = 1400;

/**
 * Load until the foot of the list is off the bottom of the screen.
 *
 * An IntersectionObserver reports *changes*, not states, and that is the whole
 * difficulty with a sentinel: if a page arrives and the sentinel is still in
 * view, nothing has changed, no callback runs, and the feed stalls with the
 * "load more" marker sitting in plain sight. That is guaranteed on the first
 * page of a short result and on any tall screen, and it is why the Sales
 * Explorer used to stop dead — on a phone, on a tablet and on a desktop alike.
 *
 * So the observer's job is only to notice that the foot has come into view; the
 * filling is done here, in a loop, until it is not. Bounded, so a server that
 * answers a full page for ever cannot spin the tab, and it stops the moment a
 * page adds nothing.
 */
async function feedFill(footId, feed, nextPage) {
  const sentinel = $(footId);
  if (!sentinel) return;

  for (let guard = 0; guard < 40; guard++) {
    if (feed.done) return;

    // A view that is still under its skeleton has `display: none` on everything
    // below the heading, so the sentinel has no box at all — and a box of no
    // size reports top 0, which reads here as "the foot of the list is at the
    // top of the screen, keep filling". It did: the Sales Explorer fetched
    // every line it had, a page at a time, before the skeleton came off. Three
    // hundred and seventy-seven rows on a first paint that should have drawn a
    // hundred.
    //
    // One page, then stop. The observer is already watching the sentinel, so
    // the moment the skeleton clears and the foot is genuinely in view, filling
    // resumes on its own with the real measurements.
    if (!sentinel.getClientRects().length) {
      if (!feed.offset) await nextPage();
      return;
    }

    const box = sentinel.getBoundingClientRect();
    // The same margin the observer is given, asked directly.
    const fold = window.innerHeight || document.documentElement.clientHeight;
    if (box.top > fold + FEED_MARGIN) return;

    const before = feed.offset;
    const token = feed.token;
    await nextPage();
    // A newer search replaced this one, or the page brought nothing back.
    if (token !== feed.token || feed.offset === before) return;
  }
}

/**
 * Watch the foot of a list.
 *
 * Against the viewport, not `main`. `#app` is `min-height: 100vh`, so it grows
 * with its content and `main` — a flex item in it with no height to be held to
 * — grows with it: `overflow: auto` on an element that never overflows makes no
 * scroll container. The document is what scrolls, at every width. Rooting the
 * observer on `main` therefore measured the sentinel against a box that always
 * contained it, so `isIntersecting` was true from the first frame and never
 * changed again: one extra page arrived and the feed stopped for ever.
 */
function feedWatch(footId, fill) {
  const sentinel = $(footId);
  if (!sentinel || typeof IntersectionObserver !== 'function') return null;

  const watcher = new IntersectionObserver(
    (entries) => {
      if (entries.some((entry) => entry.isIntersecting)) fill();
    },
    { root: null, rootMargin: `${FEED_MARGIN}px 0px` }
  );
  watcher.observe(sentinel);
  return watcher;
}

/** The line under a list: loading, finished, or nothing at all. */
function feedSay(footId, text, spinning = false) {
  const box = $(footId);
  if (!box) return;
  box.textContent = text;
  box.className = spinning ? 'ex-more loading' : 'ex-more';
}

/**
 * Shifts, newest first, with the hours already worked out.
 *
 * The minutes come from the server rather than being computed here, so an
 * export and the screen can never disagree -- and so an open shift counts to
 * the *server's* now rather than to whatever this browser's clock says, which
 * on a back-office machine nobody has restarted for a month is a real
 * difference.
 */
async function loadTimesheets() {
  const from = $('ts-from').value;
  const to = $('ts-to').value;
  const query = new URLSearchParams();
  if (from) query.set('from', from);
  if (to) query.set('to', to);

  const rows = await api('/timesheets' + (query.toString() ? '?' + query : ''));

  // Totalled per person, because "how many hours did Sam do" is the question
  // this page is opened for, and adding a column of shifts up by eye is how it
  // gets answered wrong.
  const byPerson = new Map();
  for (const r of rows) {
    const held = byPerson.get(r.staff_id) || {
      name: r.staff_name || '#' + r.staff_id,
      minutes: 0,
      shifts: 0,
      open: 0,
    };
    held.minutes += Number(r.minutes) || 0;
    held.shifts += 1;
    if (!r.clocked_out_at) held.open += 1;
    byPerson.set(r.staff_id, held);
  }

  $('ts-summary').innerHTML = byPerson.size
    ? [...byPerson.values()]
        .sort((a, b) => b.minutes - a.minutes)
        .map(
          (p) =>
            '<div class="card stat"><span class="label">' +
            esc(p.name) +
            (p.open ? ' <span class="badge active">on now</span>' : '') +
            '</span><strong>' +
            hours(p.minutes) +
            '</strong><span class="muted small">' +
            p.shifts +
            (p.shifts === 1 ? ' shift' : ' shifts') +
            '</span></div>'
        )
        .join('')
    : '';

  $('timesheets').innerHTML = rows.length
    ? rows
        .map(
          (r) =>
            '<tr>' +
            '<td>' + esc(r.staff_name || '#' + r.staff_id) + '</td>' +
            '<td>' + date(r.clocked_in_at) + ' ' + time(r.clocked_in_at) + '</td>' +
            '<td>' +
            (r.clocked_out_at
              ? date(r.clocked_out_at) + ' ' + time(r.clocked_out_at)
              : '<span class="badge active">still on</span>') +
            '</td>' +
            '<td class="right">' + hours(r.minutes) + '</td>' +
            '<td class="muted small">' +
            esc([r.in_terminal, r.out_terminal].filter(Boolean).join(' \u2192 ') || '\u2014') +
            '</td>' +
            '<td class="muted small">' +
            esc(r.note || '') +
            (r.adjusted_by
              ? ' <span class="badge archived" title="Edited by ' +
                esc(r.adjusted_by) +
                '">edited</span>'
              : '') +
            '</td>' +
            '<td class="right">' +
            '<button class="btn small ghost" data-edit-shift="' + r.id + '">Correct</button> ' +
            iconBtn('del', 'Delete this shift', 'data-del-shift="' + r.id + '"', 'danger') +
            '</td></tr>'
        )
        .join('')
    : '<tr><td colspan="7" class="muted">No shifts in that period. Staff clock in from the till &mdash; Functions &rsaquo; Clock In / Out.</td></tr>';
}

/** Minutes as a manager reads them off a rota. */
function hours(minutes) {
  const m = Math.max(0, Number(minutes) || 0);
  return Math.floor(m / 60) + 'h ' + String(m % 60).padStart(2, '0') + 'm';
}

async function loadTillReport() {
  const rows = await api('/till-report');
  $('tillreport').innerHTML = rows
    .map(
      (r) => `<tr>
        <td>${date(r.day)}</td>
        <td class="right">${r.orders}</td>
        <td class="right">${money(r.discount_minor)}</td>
        <td class="right">${money(r.tax_minor)}</td>
        <td class="right"><strong>${money(r.gross_minor)}</strong></td>
      </tr>`
    )
    .join('') || '<tr><td colspan="5" class="empty">No trading days yet.</td></tr>';
}

/**
 * Every bill, loaded as it is scrolled.
 *
 * The same feed as the Sales Explorer, on the same parts — see feedFill(). It
 * used to be one request for a flat `LIMIT 200`, which is not a first page but
 * a ceiling: a venue six months old had bills that could not be reached from
 * anywhere in the back office, and nothing on the screen said so. Nobody
 * scrolls two hundred rows to discover a limit.
 */
const BR_PAGE = 100;
let brFeed = { token: 0, offset: 0, done: false, loading: false, watcher: null };

// Bill Report's two tabs: the paid bills, and failed card payments.
document.addEventListener('click', (e) => {
  const btn = e.target.closest('#br-tabs .seg-btn');
  if (!btn) return;
  document.querySelectorAll('#br-tabs .seg-btn').forEach((b) => b.classList.toggle('active', b === btn));
  const failed = btn.dataset.br === 'failed';
  $('br-paid').hidden = failed;
  $('br-bar').hidden = failed;
  $('br-more').hidden = failed;
  $('br-failed').hidden = !failed;
  if (failed) loadFailedCards().catch((err) => toast(err.message));
});
document.addEventListener('change', (e) => {
  if (e.target && e.target.id === 'br-failed-days') loadFailedCards().catch((err) => toast(err.message));
  if (e.target && ['br-period', 'br-from', 'br-to', 'br-table', 'br-method'].includes(e.target.id)) {
    document.querySelectorAll('#br-bar .br-date').forEach((l) => { l.hidden = $('br-period').value !== 'custom'; });
    loadBillReport().catch((err) => toast(err.message));
  }
});

/*
 * Times as the venue keeps them, said the way people say them (owner,
 * 2026-12-11: "Time format can we show like month wise?"): "Today 11:59",
 * "Yesterday 11:59", "Tue 8 Dec, 11:59" this week, "10 Dec, 11:59" this
 * year, "10 Dec 2025, 11:59" before. In the venue's time zone, as on its
 * receipt, not the phone's.
 */
let brTz = 'Europe/London';
function tzParts(at, tz) {
  const p = {};
  new Intl.DateTimeFormat('en-GB', { timeZone: tz, year: 'numeric', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })
    .formatToParts(at).forEach((x) => { p[x.type] = x.value; });
  return { y: +p.year, m: +p.month, d: +p.day, hh: p.hour, mm: p.minute };
}
function brWhen(iso, tz = brTz) {
  if (!iso) return '—';
  const at = new Date(iso);
  if (Number.isNaN(at.getTime())) return '—';
  let t;
  try { t = tzParts(at, tz); } catch { tz = 'Europe/London'; t = tzParts(at, tz); }
  const n = tzParts(new Date(), tz);
  const dayNo = (x) => Date.UTC(x.y, x.m - 1, x.d) / 864e5;
  const ago = dayNo(n) - dayNo(t);
  const clock = `${t.hh}:${t.mm}`;
  const fmt = (o) => new Intl.DateTimeFormat('en-GB', { timeZone: tz, ...o }).format(at).replace(/,/g, '');
  if (ago === 0) return `Today ${clock}`;
  if (ago === 1) return `Yesterday ${clock}`;
  if (ago > 1 && ago < 7) return `${fmt({ weekday: 'short', day: 'numeric', month: 'short' })}, ${clock}`;
  if (t.y === n.y) return `${fmt({ day: 'numeric', month: 'short' })}, ${clock}`;
  return `${fmt({ day: 'numeric', month: 'short', year: 'numeric' })}, ${clock}`;
}
/** Midnight at the start of a venue-local day (y, m, d may roll over), as an instant. */
function tzMidnight(y, m, d, tz) {
  const guess = Date.UTC(y, m - 1, d);
  const off = (at) => { const p = tzParts(new Date(at), tz); return Date.UTC(p.y, p.m - 1, p.d, +p.hh, +p.mm) - at; };
  let at = guess - off(guess);
  at = guess - off(at);
  return new Date(at);
}
/** The chosen period as since/until instants, in the venue's own days. */
function brRange() {
  const v = $('br-period').value;
  if (!v) return {};
  const n = tzParts(new Date(), brTz);
  const day = (dy, dm = 0, dd = 0) => tzMidnight(n.y + dy, n.m + dm, n.d + dd, brTz);
  if (v === 'today') return { since: day(0) };
  if (v === 'yesterday') return { since: day(0, 0, -1), until: day(0) };
  if (v === '7' || v === '30') return { since: day(0, 0, -(Number(v) - 1)) };
  if (v === 'month') return { since: tzMidnight(n.y, n.m, 1, brTz) };
  if (v === 'lastmonth') return { since: tzMidnight(n.y, n.m - 1, 1, brTz), until: tzMidnight(n.y, n.m, 1, brTz) };
  const ymd = (s) => (/^\d{4}-\d{2}-\d{2}$/.test(s) ? s.split('-').map(Number) : null);
  const f = ymd($('br-from').value), t = ymd($('br-to').value);
  return { since: f ? tzMidnight(f[0], f[1], f[2], brTz) : undefined, until: t ? tzMidnight(t[0], t[1], t[2] + 1, brTz) : undefined };
}

/** Card payments and refunds that failed, with Dojo's reference and why. */
async function loadFailedCards() {
  const q = new URLSearchParams({ failed: '1', days: $('br-failed-days').value });
  const rows = await api('/card-transactions?' + q);
  const body = $('br-failed-rows');
  if (!rows.length) {
    body.innerHTML = '<tr><td colspan="8" class="empty">No failed card payments in this period.</td></tr>';
    return;
  }
  const when = (at) => new Date(at + (String(at).endsWith('Z') ? '' : 'Z')).toLocaleString('en-GB');
  body.innerHTML = rows.map((r) => {
    const [label, tone] = DOJO_OUTCOME[r.outcome] || [r.outcome, ''];
    const ref = [
      r.intent_id && '<code>' + esc(r.intent_id) + '</code>',
      r.session_id && '<code class="muted">' + esc(r.session_id) + '</code>',
      r.order_id && '<span class="muted small">Bill ' + esc(String(r.order_id).slice(0, 8)) + '</span>',
    ].filter(Boolean).join('<br>');
    const later = r.later
      ? (r.later.outcome === 'approved' || r.later.outcome === 'recorded_manually'
        ? '<span class="pill on" title="' + esc(r.later.message || '') + '">Taken after all · ' + esc(when(r.later.at)) + '</span>'
        : '<span class="pill" title="' + esc(r.later.message || '') + '">Checked: ' + esc(r.later.status || 'not taken') + '</span>')
      : '';
    return '<tr>'
      + '<td>' + esc(when(r.at)) + '</td>'
      + '<td>' + esc(DOJO_KIND[r.kind] || r.kind) + '</td>'
      + '<td class="right">' + money(r.amount_minor) + '</td>'
      + '<td><span class="pill ' + tone + '">' + esc(label) + '</span>' + (r.dojo_status ? '<div class="muted small">' + esc(r.dojo_status) + '</div>' : '') + '</td>'
      + '<td class="small">' + esc(r.message || '—') + '</td>'
      + '<td class="small">' + ref + '</td>'
      + '<td>' + later + '</td>'
      + '<td>' + esc(r.staff || '') + '</td>'
      + '</tr>';
  }).join('');
}

async function loadBillReport() {
  if (!$('br-failed').hidden) loadFailedCards().catch(() => {});
  brFeed.watcher?.disconnect();
  brFeed = { token: brFeed.token + 1, offset: 0, done: false, loading: false, watcher: null };

  $('billreport').innerHTML = '';
  feedSay('br-more', '');
  brWatch();
  await feedFill('br-more', brFeed, brNextPage);
}

async function brNextPage() {
  if (brFeed.loading || brFeed.done) return;
  const mine = brFeed.token;
  brFeed.loading = true;
  // Silent, for the same reason as the Sales Explorer above.

  const params = new URLSearchParams();
  params.set('limit', String(BR_PAGE));
  params.set('offset', String(brFeed.offset));
  const range = brRange();
  if (range.since) params.set('since', range.since.toISOString());
  if (range.until) params.set('until', range.until.toISOString());
  if ($('br-table').value.trim()) params.set('table', $('br-table').value.trim());
  if ($('br-method').value) params.set('method', $('br-method').value);

  try {
    const rows = await api(`/bill-report?${params}`);
    if (rows[0] && rows[0].tz) brTz = rows[0].tz;
    // A reload that has since been replaced — the view was left and reopened.
    if (mine !== brFeed.token) return;

    $('billreport').insertAdjacentHTML(
      'beforeend',
      rows
        .map(
          (r) => `<tr class="clickable" data-receipt="${esc(r.id)}">
        <td data-label="When">${esc(brWhen(r.closed_at, r.tz || brTz))}</td>
        <td data-label="Bill" class="muted small">${esc(String(r.id).slice(0, 8))}${r.table_number != null ? `<span class="br-t">T${esc(String(r.table_number))}</span>` : ''}</td>
        <td data-label="Table" class="br-table-cell v2-no-sum">${r.table_number ?? '—'}</td>
        <td>${r.covers ?? '—'}</td>
        <td>${esc((Array.isArray(r.methods) ? r.methods.join(', ') : r.methods) || '—')}</td>
        <td class="right">${money(r.total_minor)}</td>
        <td class="right">${receiptBadge(r)}</td>
      </tr>`
        )
        .join('')
    );

    brFeed.offset += rows.length;
    // A short page is the last page; asking again to be told "none" costs a
    // round trip and a query to learn nothing.
    brFeed.done = rows.length < BR_PAGE;

    if (!brFeed.offset) {
      $('billreport').innerHTML =
        `<tr><td colspan="7" class="empty">${$('br-period').value || $('br-table').value || $('br-method').value ? 'No bills match.' : 'No bills.'}</td></tr>`;
      feedSay('br-more', '');
    } else if (brFeed.done) {
      feedSay('br-more', `All ${brFeed.offset} bills.`);
    } else {
      feedSay('br-more', '');
    }
  } catch (e) {
    if (mine === brFeed.token) feedSay('br-more', e.message);
  } finally {
    if (mine === brFeed.token) brFeed.loading = false;
  }
}

function brFill() {
  return feedFill('br-more', brFeed, brNextPage);
}

function brWatch() {
  brFeed.watcher = feedWatch('br-more', brFill);
}

async function loadDashboard() {
  // The cards in this person's own order, widths and choice (dashboard.js).
  if (typeof dwApply === 'function') dwApply();
  // Each Home card shows its own placeholder until its own figures land
  // (owner, 2026-12-10: the page used to drop its skeleton when /live came
  // back and show empty boxes until the analytics did).
  homeSkeletons();
  // The analytics strip and charts come from the aggregate endpoint; the live
  // sales table below still comes from /live, which is what the WebSocket
  // prepends to as sales land. Waited for together, so the page's skeleton
  // stays until there is something to show.
  const [, , live] = await Promise.allSettled([
    loadDashboardAnalytics(),
    loadHomeSummary(),
    api('/live'),
  ]);
  if (live.status === 'rejected') throw live.reason;
  const d = live.value;

  // The same shape as the Bill Report, and a tap opens the receipt (owner,
  // 2026-12-11: "Live sales are not represented correctly like the receipt").
  $('recent').innerHTML = (d.recent || [])
    .map(
      (o) => `<tr class="clickable" data-receipt="${esc(o.id)}" title="Open the receipt">
        <td data-label="When">${esc(brWhen(o.closed_at))}</td>
        <td data-label="Bill" class="muted small">${esc(String(o.id).slice(0, 8))}${o.table_number != null ? `<span class="br-t">T${esc(String(o.table_number))}</span>` : ''}</td>
        <td data-label="Paid by">${esc(o.methods || '—')}</td>
        <td data-label="Total" class="right">${money(o.total_minor)}</td>
      </tr>`
    )
    .join('') || '<tr><td colspan="4" class="empty">No sales yet today.</td></tr>';
}

// A link that opens a page of the back office ("See all sales" under Live Sales).
document.addEventListener('click', (e) => {
  const a = e.target.closest && e.target.closest('[data-view-link]');
  if (!a) return;
  e.preventDefault();
  show(a.dataset.viewLink, { userInitiated: true });
});

async function loadReports() {
  const r = await api('/reports');
  bars($('r-groups'), r.groups);
  bars($('r-depts'), r.departments, '#4b8ef5');
  bars($('r-clerks'), r.clerks, '#f5a524');
  bars($('r-plu'), r.plu, '#e5484d');
}

async function loadSales() {
  const rows = await api('/sales');
  $('sales').innerHTML = rows
    .map(
      (o) => `<tr>
        <td>${date(o.closed_at)} ${time(o.closed_at)}</td>
        <td class="muted small">${esc(String(o.id).slice(0, 8))}</td>
        <td>${o.table_number ?? '—'}</td>
        <td class="right">${money(o.tax_minor)}</td>
        <td class="right">${money(o.total_minor)}</td>
      </tr>`
    )
    .join('') || '<tr><td colspan="5" class="empty">No sales recorded.</td></tr>';
}

/**
 * The venue's own name for a printer slot, or '' for the built-in label.
 *
 * Top level on purpose: both the catalogue table and the product editor read
 * it, and they live in different scopes.
 */
const printerSlotName = (slot) =>
  String(idleState?.[`printer_name_${slot}`] ?? '').trim();

/**
 * A product's printing, for the catalogue table.
 *
 * Every station is named rather than counted: a manager scanning this column
 * is checking one specific printer, and "3 printers" does not answer that.
 * "Not on receipt" is called out because it is the unusual setting and the one
 * that surprises somebody looking at a bill with an item missing from it.
 */
function routeChips(p) {
  const stations = String(p.printer_routes ?? p.printer_route ?? '')
    .split(',')
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean)
    .map((s) => (s === 'kitchen' ? 'kp1' : s === 'bar' ? 'kp2' : s))
    .map((s) => {
      // The venue's own name for the slot wins over the built-in label. A
      // kitchen that calls KP 3 "Fryer" should read "Fryer" here too, or this
      // column and the printer setup screen disagree about the same printer.
      const named = printerSlotName(s);
      if (named) return named;
      if (/^kp[1-6]$/.test(s)) return `KP ${s.slice(2)}`;
      return s === 'receipt' ? 'Receipt printer' : s;
    });

  const chips = stations.map((s) => `<span class="chip">${esc(s)}</span>`);
  if (Number(p.print_to_receipt) === 0) {
    chips.push('<span class="chip warn">Not on receipt</span>');
  }
  if (Number(p.is_modifier) === 1) {
    chips.push('<span class="chip">Attaches to an item</span>');
  }
  return chips.length ? chips.join(' ') : '<span class="muted">—</span>';
}

/**
 * Make sure the venue's printer names are in hand before anything renders one.
 *
 * They live on the till-settings row, which is only fetched when the Idle
 * screen view is opened — so a manager who goes straight to Products would
 * otherwise see "KP 3" for a station they have named "Fryer". Fetched once,
 * and merged *under* whatever is already in hand so an unsaved edit on the
 * settings form is not overwritten by this.
 */
let printerNamesLoaded = false;
async function ensurePrinterNames() {
  if (printerNamesLoaded) return;
  try {
    const row = await api('/till-settings');
    idleState = { ...row, ...idleState };
    printerNamesLoaded = true;
  } catch {
    // Not worth failing the catalogue over. Every slot falls back to its
    // built-in label, which is what the venue saw before naming existed.
  }
}

// ---- The catalogue --------------------------------------------------------
//
// The list as it came from the server, plus how the manager is looking at it.
// Held here rather than re-fetched, so a search, a sort or a socket push does
// not cost a round trip — and so a push does not throw away the filter somebody
// is halfway through typing.
let productRows = [];
let productQuery = '';
let productDept = '';
let productSubDept = '';
let productSort = { key: null, dir: 1 };
let productsBound = false;

/// Which products are picked for a bulk edit, by id. Held across a re-render
/// (a socket push, a sort) so a manager part-way through choosing ten drinks
/// does not lose them because somebody else saved a price.
let productPicks = new Set();

/// The last row whose box was clicked, which is where a shift-click measures
/// from. Null until something has been picked, and left alone by the header's
/// select-all — "everything" has no end to hold a range against.
let pickAnchor = null;

// What the product form's list boxes are built from: the departments, sub
// departments and VAT rates this venue has already set up. Fetched beside the
// catalogue rather than when the form opens, so picking a department is a
// choice from a list instead of a spelling test — and so the list is on screen
// the instant the modal is.
let productRefs = {
  departments: [],
  groups: [],
  tax: [],
  modifierGroups: [],
  printCategories: [],
  // The statutory fourteen, fetched once and shared by the product form and
  // the dine-in menu item form. Served from src/allergens.js so that no screen
  // spells them for itself — see the header of that file.
  allergens: [],
  dietary: [],
  salePages: [],
};

/** What this venue calls each level, or "Price 2" where it has not said. */
let priceLevelNames = null;

/**
 * Read the venue's level names, whatever shape they arrive in.
 *
 * Unreadable is "named nothing", which reads as "Price 2" on the form — the
 * state every venue is in until it names one. A product form that would not
 * open because a settings blob was malformed would be a much worse failure
 * than a field labelled with a number.
 */
function safeLevelNames(raw) {
  if (!raw) return null;
  try {
    const parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
    return parsed && typeof parsed === 'object' ? parsed : null;
  } catch {
    return null;
  }
}

/**
 * The five optional prices, as form fields.
 *
 * Named by the venue where it has named them — a till key labelled "Price 2"
 * tells a clerk nothing, and "Happy Hour" tells them everything. Set under
 * Programming › Till & printers.
 */
function priceLevelFields(p = {}) {
  const names = priceLevelNames || {};
  return [2, 3, 4, 5, 6].map((n) => ({
    label: `${names[n] || `Price ${n}`} (£) — blank uses Price 1`,
    name: `price_${n}`,
    type: 'money',
    value: p[`price_${n}`] ?? '',
  }));
}

async function loadProducts() {
  await ensurePrinterNames();
  // One round of requests, not four in series. The reference lists are small
  // and a failure in any of them must not leave the catalogue unreachable, so
  // each falls back to empty rather than rejecting the lot.
  const [
    rows, departments, groups, tax, modifierGroups, printCategories,
    allergenList, till, packs, suppliers, screens,
  ] = await Promise.all([
      api('/products'),
      api('/departments').catch(() => []),
      api('/groups').catch(() => []),
      api('/tax').catch(() => []),
      api('/modifier-groups').catch(() => []),
      api('/print-categories').catch(() => []),
      // Falls back to empty like the rest: a server that has not been
      // redeployed yet shows the form without the allergen block rather than
      // making the catalogue unreachable.
      api('/allergens').catch(() => ({})),
      // For the price-level labels. A venue that has named none, or a server
      // that has not run the migration, falls back to "Price 2" — which is
      // what the field says anyway.
      api('/till-settings').catch(() => null),
      // Case sizes and suppliers, for the stock columns and the product form's
      // stock section (2026-09-22). Empty on failure, like the rest.
      api('/stock/pack-sizes').catch(() => []),
      api('/stock/suppliers').catch(() => []),
      // Sale pages, for the product form's "Add to page" (2026-10-01).
      api('/screens').catch(() => []),
    ]);
  productRows = rows;
  productRefs = {
    departments, groups, tax, modifierGroups, printCategories,
    allergens: allergenList.allergens || [],
    dietary: allergenList.dietary || [],
    packs, suppliers,
    salePages: (Array.isArray(screens) ? screens : []).filter((x) => (x.surface || 'sale') === 'sale'),
  };
  priceLevelNames = safeLevelNames(till?.price_level_names);
  bindProducts();
  renderProducts();
}

function bindProducts() {
  if (productsBound) return;
  productsBound = true;

  const table = $('products');

  /**
   * Save one cell, the moment it is left.
   *
   * On `change` rather than on every keystroke: a manager typing a name should
   * not send eleven requests, and `change` fires on blur and on Enter, which is
   * exactly when they have finished. The row is re-read from `productRows`
   * rather than from the other cells, so an edit sends the product as it is
   * plus the one field that moved.
   */
  const saveCell = async (input) => {
    const tr = input.closest('tr');
    const id = tr?.dataset.product;
    const field = input.dataset.cell;
    if (!id || !field) return;

    const row = productRows.find((r) => String(r.id) === String(id));
    if (!row) return;

    const value = field === 'price' ? Number(input.value) : input.value.trim();
    if (field === 'price' && (!Number.isFinite(value) || value < 0)) {
      input.value = Number(row.price || 0).toFixed(2);
      return;
    }
    // Nothing actually moved — a click into a cell and back out again.
    if (String(row[field] ?? '') === String(value ?? '')) return;

    input.classList.add('saving');
    try {
      // The whole product, with the one field changed. PUT replaces the row, so
      // sending the field alone would blank everything it did not mention.
      const full = await api(`/products/${id}`);
      // Never the stock count: it is the ledger's, and re-sending the number
      // read a moment ago would overwrite a sale that landed in between.
      delete full.stock_quantity;
      await api(`/products/${id}`, {
        method: 'PUT',
        body: JSON.stringify({ ...full, [field]: value }),
      });
      row[field] = value;
      input.classList.remove('saving');
      input.classList.add('saved');
      setTimeout(() => input.classList.remove('saved'), 900);
    } catch (err) {
      input.classList.remove('saving');
      toast(err.message, 'error');
      // Put back what is actually stored, rather than leaving a value on screen
      // that the catalogue does not have.
      input.value = field === 'price'
        ? Number(row.price || 0).toFixed(2)
        : row[field] ?? '';
    }
  };

  // A case size chosen in the list: saved through the stock settings, then
  // the unit cost beside it redrawn, since a case can change what a unit costs.
  const saveStockCell = async (select) => {
    const tr = select.closest('tr');
    const row = productRows.find((r) => String(r.id) === String(tr?.dataset.product));
    if (!row) return;
    const field = select.dataset.stockCell;
    const value = select.value === '' ? null : Number(select.value);
    select.classList.add('saving');
    try {
      await api(`/stock/products/${row.id}`, { method: 'PATCH', body: JSON.stringify({ [field]: value }) });
      const fresh = await api(`/products/${row.id}`).catch(() => null);
      Object.assign(row, fresh || { [field]: value });
      const cost = tr.querySelector('[data-unit-cost]');
      if (cost) cost.innerHTML = unitCostText(row);
      select.classList.remove('saving');
      select.classList.add('saved');
      setTimeout(() => select.classList.remove('saved'), 900);
    } catch (err) {
      select.classList.remove('saving');
      select.value = row[field] ?? '';
      toast(err.message, 'error');
    }
  };

  table.addEventListener('change', (e) => {
    const stockCell = e.target.closest('.stock-cell');
    if (stockCell) return void saveStockCell(stockCell);
    const cell = e.target.closest('.cell-edit');
    if (cell) return void saveCell(cell);

    const pick = e.target.closest('[data-pick]');
    if (pick) {
      const id = String(pick.dataset.pick);
      if (pick.checked) productPicks.add(id);
      else productPicks.delete(id);
      pickAnchor = id;
      renderBulkBar();
    }
  });

  /**
   * Shift-click picks everything between the last box and this one.
   *
   * "Select the first and last product and everything in between" — the venue
   * asked for it because the alternative on a 400-product catalogue is 400
   * clicks, and because every other list they use works this way.
   *
   * Three things worth knowing:
   *
   * * It runs on `click`, not on `change`. A `change` event is not a mouse
   *   event and carries no `shiftKey`, so the modifier is simply not there to
   *   read by then.
   * * The range follows **what is on screen** — `visibleProducts()`, in the
   *   order it is drawn, after the search, the department filter and whatever
   *   column the manager has sorted by. Walking `productRows` instead would
   *   tick rows that are not in front of them, which they would find out about
   *   at the point of pressing Edit.
   * * The whole range takes the state of the box just clicked, so a shift-click
   *   on an unticked box de-selects a range as readily as it selects one.
   *
   * Selecting text is suppressed for the gesture: holding shift and clicking
   * twice in a table otherwise highlights every product name in between, and
   * the row of blue then survives the re-render.
   */
  table.addEventListener('click', (e) => {
    const pick = e.target.closest('[data-pick]');
    if (!pick) return;
    const id = String(pick.dataset.pick);

    if (e.shiftKey && pickAnchor && pickAnchor !== id) {
      const order = visibleProducts().map((r) => String(r.id));
      const from = order.indexOf(pickAnchor);
      const to = order.indexOf(id);
      // The anchor can have been filtered away since it was clicked. Falling
      // back to the single tick is right: there is no range to a row that is
      // not on the screen.
      if (from !== -1 && to !== -1) {
        const span = from < to ? order.slice(from, to + 1) : order.slice(to, from + 1);
        for (const rowId of span) {
          if (pick.checked) productPicks.add(rowId);
          else productPicks.delete(rowId);
        }
        window.getSelection?.()?.removeAllRanges();
        renderProducts();
        renderBulkBar();
      }
    }
    pickAnchor = id;
  });

  // Enter commits and moves on rather than submitting anything — there is no
  // form here, and a manager working down a column of prices should not have to
  // reach for the mouse between them.
  table.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && e.target.closest('.cell-edit')) {
      e.preventDefault();
      e.target.blur();
    }
  });

  $('prod-pick-all').addEventListener('change', (e) => {
    // Every product *shown*, not every product: a manager who has filtered to
    // "gin" and ticks the header means those, and a select-all that quietly
    // included the other four hundred would be found out later.
    for (const row of visibleProducts()) {
      if (e.target.checked) productPicks.add(String(row.id));
      else productPicks.delete(String(row.id));
    }
    renderProducts();
    renderBulkBar();
  });

  $('prod-bulk-clear').addEventListener('click', () => {
    productPicks.clear();
    pickAnchor = null;
    renderProducts();
    renderBulkBar();
  });

  $('prod-bulk-edit').addEventListener('click', bulkEditProducts);

  $('prod-q').addEventListener('input', (e) => {
    productQuery = e.target.value.trim().toLowerCase();
    renderProducts();
  });
  $('prod-dept').addEventListener('change', (e) => {
    productDept = e.target.value;
    // A sub department picked under the old department would leave the
    // table empty, so it is let go when the department changes.
    productSubDept = '';
    renderProducts();
  });
  $('prod-subdept').addEventListener('change', (e) => {
    productSubDept = e.target.value;
    renderProducts();
  });
  $('prod-clear').addEventListener('click', () => {
    productQuery = '';
    productDept = '';
    productSubDept = '';
    productSort = { key: null, dir: 1 };
    $('prod-q').value = '';
    renderProducts();
  });

  // Sorting by column, because "which of these has no button position" and
  // "what is dearest" are both questions a manager asks of this table and
  // neither could be asked of it before.
  document
    .querySelectorAll('#view-products th[data-sort]')
    .forEach((th) =>
      th.addEventListener('click', () => {
        const key = th.dataset.sort;
        productSort =
          productSort.key === key
            ? { key, dir: -productSort.dir }
            : { key, dir: 1 };
        renderProducts();
      })
    );
}

/**
 * The rows to draw: filtered, then sorted.
 *
 * The server's own order — department, then button position, then name — is
 * what a manager sees until they ask for something else, because it is the
 * order the till lays the products out in.
 */
function visibleProducts() {
  const rows = productRows.filter((p) => {
    if (productDept && (p.department_name || '') !== productDept) return false;
    if (productSubDept && (p.group_name || '') !== productSubDept) return false;
    if (!productQuery) return true;
    return (
      String(p.product_name || '').toLowerCase().includes(productQuery) ||
      String(p.department_name || '').toLowerCase().includes(productQuery) ||
      String(p.pluid).includes(productQuery)
    );
  });

  const { key, dir } = productSort;
  if (!key) return rows;
  const numeric = ['pluid', 'price', 'tax_percentage'];
  return rows.sort((a, b) => {
    if (numeric.includes(key)) {
      // A product with no button position sorts last either way round: it is
      // the absence that is being looked for, and it belongs together.
      const x = a[key] == null ? Infinity : Number(a[key]);
      const y = b[key] == null ? Infinity : Number(b[key]);
      return (x - y) * dir;
    }
    return String(a[key] ?? '').localeCompare(String(b[key] ?? '')) * dir;
  });
}

/**
 * A dropdown that edits its cell where it sits.
 *
 * The list is what the venue has already set up, plus whatever this product
 * currently holds — a department since renamed still shows, rather than the row
 * silently re-filing itself under the first option the moment anyone touches it.
 */
/**
 * The till's six kitchen slots, plus the receipt printer at the end.
 *
 * Six kitchen stations and no more: offering a seventh would let a manager
 * route food to a station no terminal can print to, and the failure would show
 * up in a kitchen at service rather than in the form.
 *
 * The receipt printer is a routing target too, because a counter often wants
 * its own ticket for an item — a coffee the barista behind the till makes —
 * and the alternative was a kitchen printer pointed at the counter.
 *
 * Top level because both the product form and the bulk editor offer it, and a
 * second copy of "which stations exist" is how the two drift apart.
 */
const printerStations = () => [
  ...[1, 2, 3, 4, 5, 6].map((n) => ({
    value: `kp${n}`,
    label: printerSlotName(`kp${n}`) || `KP ${n}`,
  })),
  {
    value: 'receipt',
    label: printerSlotName('receipt') || 'Receipt printer',
  },
];

/** The "3 selected" bar, shown only when there is a selection to act on. */
function renderBulkBar() {
  const bar = $('prod-bulk');
  if (!bar) return;
  const n = productPicks.size;
  bar.hidden = n === 0;
  $('prod-bulk-count').textContent = `${n} selected`;
}

/**
 * Change one thing about every picked product.
 *
 * Every field starts blank and blank means "leave alone", which is the only
 * safe default for a form that writes to ten rows at once: a manager who opens
 * this to set a printer route must not have to notice that the price box was
 * pre-filled with something.
 *
 * The one exception is spelled out on screen — clearing a department is said
 * with the explicit "— clear it —" option rather than by leaving a box empty,
 * because those two intentions cannot both be the empty string.
 */
async function bulkEditProducts() {
  const ids = [...productPicks];
  if (!ids.length) return;

  // A value no department could ever be called, so it cannot collide with a
  // real name. Says "clear this field" as distinct from "leave it alone",
  // which is what the empty string already means here.
  const CLEAR = '__clear__';
  const optional = (values) => [
    { value: '', label: 'Leave as they are' },
    { value: CLEAR, label: '— clear it —' },
    ...[...new Set(values.filter(Boolean))].map((v) => ({ value: v, label: v })),
  ];

  return modal(
    `Edit ${ids.length} product${ids.length === 1 ? '' : 's'}`,
    [
      {
        label: 'Department',
        name: 'department_name',
        type: 'select',
        options: optional(productRefs.departments.map((d) => d.department_name)),
        value: '',
      },
      {
        label: 'Sub Department',
        name: 'group_name',
        type: 'select',
        options: optional(productRefs.groups.map((g) => g.group_name)),
        value: '',
      },
      {
        label: 'VAT rate',
        name: 'tax_percentage',
        type: 'select',
        options: [
          { value: '', label: 'Leave as they are' },
          ...productRefs.tax.map((t) => ({
            value: String(Number(t.percentage)),
            label: t.name
              ? `${Number(t.percentage)}% ${t.name}`
              : `${Number(t.percentage)}%`,
          })),
        ],
        value: '',
      },
      { label: 'Price (£) — blank leaves them alone', name: 'price', type: 'money', value: '' },
      // Mass-apply a case size (2026-09-22), a supplier, or non-stock.
      {
        label: 'Case size',
        name: 'pack_size_id',
        type: 'select',
        options: [{ value: '', label: 'Leave as they are' }, { value: CLEAR, label: '— no case size —' }]
          .concat((productRefs.packs || []).map((k) => ({ value: String(k.id), label: `${k.name}${Number(k.units) > 1 ? ` — ${Number(k.units)} units` : ''}` }))),
        value: '',
      },
      {
        label: 'Supplier',
        name: 'supplier_id',
        type: 'select',
        options: [{ value: '', label: 'Leave as they are' }, { value: CLEAR, label: '— no supplier —' }]
          .concat((productRefs.suppliers || []).filter((s) => s.active).map((s) => ({ value: String(s.id), label: s.name }))),
        value: '',
      },
      {
        label: 'Stock',
        name: 'non_stock',
        type: 'select',
        options: [
          { value: '', label: 'Leave as they are' },
          { value: '0', label: 'Stock items (counted on a stock take)' },
          { value: '1', label: 'Non-stock (never counted)' },
        ],
        value: '',
      },
      {
        label: 'Printers — ticking any replaces what these products had',
        name: 'printer_routes',
        type: 'stations',
        options: printerStations(),
        value: '',
      },
      {
        label: 'Change the printers',
        name: 'routes_touched',
        type: 'checkbox',
        value: 0,
      },
      // Questions asked when the product is rung (mixers on spirits, how a
      // steak is cooked), for every picked product at once (2026-10-13).
      {
        label: 'Modifier questions',
        name: 'modifier_mode',
        type: 'select',
        options: [
          { value: '', label: 'Leave as they are' },
          { value: 'add', label: 'Add the questions ticked below' },
          { value: 'replace', label: 'Replace with the questions ticked below' },
          { value: 'remove', label: 'Remove the questions ticked below' },
        ],
        value: '',
      },
      {
        label: 'Questions',
        name: 'modifier_groups',
        // The multi-tick grid the printer stations use.
        type: 'stations',
        options: (productRefs.modifierGroups || []).map((g) => ({ value: String(g.id), label: g.name })),
        value: '',
      },
    ],
    async (d) => {
      const fields = {};
      for (const key of ['department_name', 'group_name']) {
        if (d[key] === CLEAR) fields[key] = '';
        else if (d[key]) fields[key] = d[key];
      }
      if (d.tax_percentage) fields.tax_percentage = d.tax_percentage;
      if (d.price !== '' && d.price !== undefined) fields.price = d.price;

      // Routing is opt-in through its own tick, because "no stations ticked" is
      // a real instruction — route these nowhere — and is indistinguishable
      // from "I did not touch this section" otherwise.
      if (ticked(d.routes_touched)) {
        fields.printer_routes = [].concat(d.printer_routes ?? []).filter(Boolean);
      }

      const stockFields = {};
      for (const key of ['pack_size_id', 'supplier_id']) {
        if (d[key] === CLEAR) stockFields[key] = null;
        else if (d[key]) stockFields[key] = Number(d[key]);
      }
      if (d.non_stock === '0' || d.non_stock === '1') stockFields.non_stock = Number(d.non_stock);

      const modifierMode = d.modifier_mode || '';
      const modifierGroups = [].concat(d.modifier_groups ?? []).filter(Boolean).map(Number);
      if (modifierMode && modifierMode !== 'replace' && !modifierGroups.length) {
        throw new Error('Tick the questions to add or remove.');
      }

      if (!Object.keys(fields).length && !Object.keys(stockFields).length && !modifierMode) {
        throw new Error('Nothing was chosen to change.');
      }
      if (modifierMode) {
        const res = await api('/products/bulk/modifiers', {
          method: 'PUT',
          body: JSON.stringify({ ids: ids.map(Number), group_ids: modifierGroups, mode: modifierMode }),
        });
        if (!Object.keys(fields).length && !Object.keys(stockFields).length) {
          productPicks.clear();
          renderBulkBar();
          toast(`Questions updated on ${res.updated} product${res.updated === 1 ? '' : 's'}.`);
          await loadProducts();
          return;
        }
      }

      let updated = 0;
      if (Object.keys(fields).length) {
        const res = await api('/products/bulk', {
          method: 'PATCH',
          body: JSON.stringify({ ids, fields }),
        });
        updated = res.updated;
      }
      let refusedNote = '';
      if (Object.keys(stockFields).length) {
        const res = await api('/stock/products', {
          method: 'PATCH',
          body: JSON.stringify({ ids: ids.map(Number), fields: stockFields }),
        });
        updated = Math.max(updated, res.updated);
        if (res.refused && res.refused.length) refusedNote = ` ${res.refused.length} could not be changed: ${res.refused[0].error}`;
      }
      productPicks.clear();
      renderBulkBar();
      toast(`Updated ${updated} product${updated === 1 ? '' : 's'}.${refusedNote}`, refusedNote ? 'error' : undefined);
      await loadProducts();
    }
  );
}

/**
 * What one unit costs, as the stock pages work it out: from the case when the
 * product has a case size and a case cost, from `cost_price` otherwise.
 * "Would be good if unit cost was displayed on the product list" (2026-09-22).
 */
function unitCostMinorOf(p) {
  const pack = (productRefs.packs || []).find((k) => String(k.id) === String(p.pack_size_id));
  const packCost = p.pack_cost === null || p.pack_cost === undefined || p.pack_cost === '' ? null : Number(p.pack_cost);
  if (packCost !== null && pack && Number(pack.units) > 0) return Math.round((packCost / Number(pack.units)) * 100);
  const cost = p.cost_price === null || p.cost_price === undefined || p.cost_price === '' ? null : Number(p.cost_price);
  return cost === null || !Number.isFinite(cost) ? null : Math.round(cost * 100);
}
function unitCostText(p) {
  const minor = unitCostMinorOf(p);
  return minor === null ? '<span class="muted">—</span>' : `£${(minor / 100).toFixed(2)}`;
}

/**
 * The case-size dropdown in the product list -- "changeable with a drop down
 * like department and sub-department" (2026-09-22). Saved on change through
 * the stock settings, which re-derives the unit cost.
 */
function caseSizeSelect(p) {
  const packs = productRefs.packs || [];
  const options = ['<option value="">No case size</option>'].concat(packs.map((k) =>
    `<option value="${k.id}"${String(k.id) === String(p.pack_size_id) ? ' selected' : ''}>${esc(k.name)}${Number(k.units) > 1 ? ` (${Number(k.units)})` : ''}</option>`));
  // `cell-edit` for the look only, so it sits like the department dropdowns;
  // it has no data-cell, so the product save ignores it and saveStockCell has it.
  return `<select class="cell-edit stock-cell" data-stock-cell="pack_size_id" title="${packs.length ? 'Case size' : 'Add case sizes under Stock Control → Case Sizes'}">${options.join('')}</select>`;
}

function cellSelect(field, values, current) {
  const options = ['<option value="">—</option>'];
  const seen = new Set();
  for (const v of values) {
    if (!v || seen.has(v)) continue;
    seen.add(v);
    options.push(
      `<option value="${esc(v)}"${v === current ? ' selected' : ''}>${esc(v)}</option>`
    );
  }
  if (current && !seen.has(current)) {
    options.push(`<option value="${esc(current)}" selected>${esc(current)}</option>`);
  }
  return `<select class="cell-edit" data-cell="${field}">${options.join('')}</select>`;
}

function renderProducts() {
  // A socket push can take away the sub department being filtered on (it was
  // renamed, or its last product moved). Let it go rather than show nothing.
  if (
    productSubDept &&
    !productRows.some(
      (p) =>
        p.group_name === productSubDept &&
        (!productDept || p.department_name === productDept)
    )
  ) {
    productSubDept = '';
  }
  const rows = visibleProducts();

  // Two products sharing a PLU is a real fault, not a curiosity: a screen
  // button carries a PLU, and the till indexes the catalogue by it — so one of
  // the two is unreachable and nobody finds out until a clerk rings up the
  // wrong thing. Flagged where the catalogue is edited.
  const plus = new Map();
  for (const p of productRows) {
    plus.set(String(p.pluid), (plus.get(String(p.pluid)) || 0) + 1);
  }

  const departments = [
    ...new Set(productRows.map((p) => p.department_name).filter(Boolean)),
  ].sort();
  $('prod-dept').innerHTML =
    '<option value="">All departments</option>' +
    departments
      .map(
        (d) =>
          `<option value="${esc(d)}"${d === productDept ? ' selected' : ''}>${esc(d)}</option>`
      )
      .join('');

  // The sub departments on offer are the ones under the chosen department,
  // so "Beers & Ciders" is not listed while Food is picked.
  const subDepartments = [
    ...new Set(
      productRows
        .filter((p) => !productDept || p.department_name === productDept)
        .map((p) => p.group_name)
        .filter(Boolean)
    ),
  ].sort();
  $('prod-subdept').innerHTML =
    '<option value="">All sub departments</option>' +
    subDepartments
      .map(
        (d) =>
          `<option value="${esc(d)}"${d === productSubDept ? ' selected' : ''}>${esc(d)}</option>`
      )
      .join('');

  // Picks for products that have since been deleted are dropped, so the bar
  // cannot offer to edit rows that are not there.
  const live = new Set(productRows.map((r) => String(r.id)));
  for (const id of [...productPicks]) {
    if (!live.has(id)) productPicks.delete(id);
  }
  renderBulkBar();

  $('prod-count').textContent =
    rows.length === productRows.length
      ? `${productRows.length} product${productRows.length === 1 ? '' : 's'}`
      : `${rows.length} of ${productRows.length} products`;

  document.querySelectorAll('#view-products th[data-sort]').forEach((th) => {
    th.classList.toggle('sorted', th.dataset.sort === productSort.key);
    th.dataset.dir = th.dataset.sort === productSort.key
      ? productSort.dir > 0 ? 'up' : 'down'
      : '';
  });

  growRows($('products'), rows,
      (p) => `<tr data-product="${p.id}">
        <td class="pick-col"><input type="checkbox" data-pick="${p.id}"${
          productPicks.has(String(p.id)) ? ' checked' : ''
        }></td>
        <td>${p.image_url
          ? `<img class="thumb" src="${esc(p.image_url)}" alt="" />`
          : p.emoji
          ? `<span class="emoji">${esc(p.emoji)}</span>`
          : ''}<input class="cell-edit" data-cell="product_name" value="${esc(p.product_name)}" />${
          plus.get(String(p.pluid)) > 1
          ? ' <span class="badge archived" title="Another product in this catalogue has the same PLU. The till can only reach one of them.">duplicate PLU</span>'
          : ''}</td>
        <td>${cellSelect('department_name', productRefs.departments.map((d) => d.department_name), p.department_name)}</td>
        <td>${cellSelect('group_name', productRefs.groups.map((g) => g.group_name), p.group_name)}</td>
        <td>${caseSizeSelect(p)}</td>
        <td class="right nowrap" data-unit-cost="${p.id}">${unitCostText(p)}</td>
        <td class="right" data-price-text="£${Number(p.price || 0).toFixed(2)}"><input class="cell-edit right" data-cell="price" type="number" step="0.01" min="0" value="${Number(p.price || 0).toFixed(2)}" /></td>
        <td class="right">${p.tax_percentage || 0}%</td>
        <td>${routeChips(p)}</td>
        <td class="right">
          ${iconBtn('edit', 'Edit', `data-edit-product="${p.id}"`)}
          ${iconBtn('topup', 'Stock info — supplier, case size, cost, GP, links', `data-stock-info="${p.id}"`)}
          ${iconBtn('copy', 'Duplicate', `data-dup-product="${p.id}"`)}
          ${iconBtn('del', 'Delete', `data-del-product="${p.id}"`, 'danger')}
        </td>
      </tr>`,
    `<tr><td colspan="10" class="empty">${
      productRows.length ? 'No products match that search.' : 'No products.'
    }</td></tr>`);
}

async function loadUsers() {
  const rows = await api('/users');
  $('users').innerHTML = rows
    .map(
      (u) => `<tr>
        <td>${esc(u.name)}</td>
        <td class="muted small">${esc(u.email)}</td>
        <td>${esc(u.office_name || '—')}</td>
        <td><span class="badge ${u.role === 'admin' ? 'active' : 'archived'}">${u.role}</span></td>
        <td>${
          u.role === 'admin'
            ? '<span class="muted">Platform admin</span>'
            : u.role_name
              ? `<span class="pill">${esc(u.role_name)}</span>`
              // Named, not blank. A login with no role sees everything, and a
              // column that says nothing for the most permissive state is the
              // one way this table could mislead somebody.
              : '<span class="muted">Everything</span>'
        }</td>
        <td class="right nowrap">
          ${u.staff_id
            // A back-office login and a till operator are two different records
            // that often describe one person: bo_clarks is who signs on at the
            // counter, and the staff pass belongs to that row. Where the two are
            // matched by email, this row can issue and print it; where they are
            // not, the icons say so rather than going missing.
            ? rowCardActions({ kind: 'staff', id: u.staff_id, name: u.name })
            : rowCardActions({ kind: 'staff', id: '', name: u.name, print: false,
                disabled: 'No staff record matches this email, so there is no '
                  + 'card to issue. Add them under Staff first.' })}
          ${u.role !== 'admin'
            ? `<button class="btn small ghost" data-role-user="${u.id}" data-role-current="${u.role_id ?? ''}">Role</button>` : ''}
          ${vesopaOnly
            // WITH VESOPA AS THE ONLY WAY IN, there is no password to reset —
            // the form is not on the sign-in page and no hash here can open
            // anything. Offering the button anyway would be a manager setting a
            // password, sending it to somebody, and both of them discovering
            // over the phone that it does nothing.
            //
            // What replaces it is the thing that DOES let somebody in: an
            // invitation to their Vesopa account.
            ? `<button class="btn small ghost" data-invite-user="${u.id}">Invite through Vesopa</button>`
            : `<button class="btn small ghost" data-pw-user="${u.id}">Reset password</button>`}
          ${u.role !== 'admin'
            ? iconBtn('del', 'Delete', `data-del-user="${u.id}"`, 'danger') : ''}
        </td>
      </tr>`
    )
    .join('') || '<tr><td colspan="6" class="empty">No users.</td></tr>';
}

/**
 * The Stock page moved to stock.js in 1.8.0.0 -- Stock Levels, with the
 * ledger behind it. `loadStockLevels` replaces `loadStock`; the two count
 * actions it had became a one-line delivery and a one-line stock take there,
 * which is the same thing done by a document that remembers it happened.
 */

/**
 * The permission-group picker for the staff form.
 *
 * "Every key" is the blank option and it is first, because it is what every
 * existing member of staff has and what a new one gets unless somebody says
 * otherwise. Naming it rather than leaving the option empty is the difference
 * between a manager knowing what they are choosing and guessing.
 *
 * A venue with no groups gets the picker anyway, pointing at Staff Permissions.
 * The alternative — hiding the field — leaves the feature invisible to exactly
 * the people who have not set it up yet.
 */
async function staffGroupField(value) {
  let groups = [];
  try {
    groups = await api('/permission-groups');
  } catch {
    // A half-migrated server. The field degrades to the only honest option.
  }
  return {
    label: groups.length
      ? 'Permissions'
      : 'Permissions (set groups up under Staff Permissions)',
    name: 'permission_group_id',
    type: 'select',
    value: value ?? '',
    options: [
      { value: '', label: 'Every key — no restrictions' },
      ...groups.map((g) => ({ value: g.id, label: g.name })),
    ],
  };
}

/**
 * The screen a member of staff starts on when they sign on at the till
 * (Nicki, Pontardawe RFC: Carys on Draughts, Abi on Food).
 */
async function staffScreenField(value) {
  let screens = [];
  try {
    const got = await api('/screens');
    screens = (Array.isArray(got) ? got : (got && got.screens) || []).filter((s) => !s.surface || s.surface === 'sale');
  } catch {
    // No programmed screens yet, or an older server: the field still shows.
  }
  return {
    label: screens.length
      ? 'Starts on (the till screen they go to when they sign on)'
      : 'Starts on (set screens up under Till Screens first)',
    name: 'default_screen_id',
    type: 'select',
    value: value ?? '',
    options: [
      { value: '', label: 'Wherever the till already is' },
      ...screens.map((s) => ({ value: s.id, label: s.name })),
    ],
  };
}

/** The role picker for the back-office user form. Same shape, same reasoning. */
async function userRoleField(value) {
  let roles = [];
  try {
    roles = await api('/user-roles');
  } catch {
    // As above.
  }
  return {
    label: roles.length ? 'Role' : 'Role (set roles up under Back Office User Roles)',
    name: 'role_id',
    type: 'select',
    value: value ?? '',
    options: [
      { value: '', label: 'Everything — no restrictions' },
      ...roles.map((r) => ({ value: r.id, label: r.display_name })),
    ],
  };
}

// The staff list as last loaded, for the PIN check in the Add/Edit forms.
let staffCache = [];

async function loadStaff() {
  const rows = await api('/staff');
  staffCache = Array.isArray(rows) ? rows : [];
  $('staff').innerHTML = rows
    .map((c) => {
      const active = Number(c.active ?? 1) === 1;
      const pin = String(c.pin_code ?? '');
      const payload = esc(
        JSON.stringify({
          id: c.id,
          clark_name: c.clark_name,
          pluid: c.pluid,
          pin_code: pin,
          active: active ? 1 : 0,
          permission_group_id: c.permission_group_id ?? '',
          training: c.training ? 1 : 0,
        })
      );
      // A PIN that is not 1 to 8 digits cannot be typed on the till's pad, so
      // any legacy row like that is called out rather than left silently broken.
      const badPin = !/^\d{1,8}$/.test(pin);
      // "Every key" and not a blank: a clerk in no group is unrestricted, and a
      // permissions column that says nothing for the most permissive state is
      // the one way this table could mislead somebody.
      const group = c.permission_group
        ? `<span class="pill">${esc(c.permission_group)}</span>`
        : '<span class="muted">Every key</span>';

      return `<tr>
        <td>${esc(c.clark_name)}</td>
        <td>${c.pluid}</td>
        <td class="staff-pin">${pin ? esc(pin) : '<span class="muted">not set</span>'}${
          badPin && pin
            ? ' <span class="pin-warn" title="The till pad only takes 1 to 8 digits, so this PIN can never sign on. Edit it.">needs fixing</span>'
            : ''
        }</td>
        <td>${group}</td>
        <td>${active ? 'Active' : '<span class="muted">Retired</span>'}${
          c.training
            ? ' <span class="pill training-pill" title="Practice only: sales are not recorded and do not count on the till">Training</span>'
            : ''
        }</td>
        <td class="right nowrap">
          <button type="button" class="btn btn-small" data-staff-cards="${esc(`${c.id}|${c.clark_name}`)}" title="Cards for the Vesopa Reader: clock in, sign in, approve">Cards</button>
          ${rowCardActions({ kind: 'staff', id: c.id, name: c.clark_name })}
          ${iconBtn('edit', 'Edit', `data-edit-staff='${payload}'`)}
          ${iconBtn('del', 'Delete', `data-del-staff="${c.id}"`, 'danger')}
        </td>
      </tr>`;
    })
    .join('') ||
    '<tr><td colspan="5" class="empty">No staff yet. Add someone so they can sign on at the till.</td></tr>';
}

/**
 * Client-side PIN check, so a typo is caught before a round trip.
 *
 * The server enforces the same two rules and is the authority — this only makes
 * the feedback immediate. Returns an error string, or null when the PIN is fine.
 */
function staffPinError(pin, { required, exceptId = null }) {
  const value = String(pin ?? '').trim();
  if (!value) return required ? 'A PIN is required.' : null;
  if (!/^\d{1,8}$/.test(value)) {
    return 'A PIN must be 1 to 8 digits, numbers only.';
  }
  // Checked against the staff already loaded, so a clash shows before saving.
  // The server checks again and is the authority.
  for (const c of staffCache) {
    if (exceptId != null && String(c.id) === String(exceptId)) continue;
    const theirs = String(c.pin_code ?? '').trim();
    if (!theirs) continue;
    if (theirs === value) return `That PIN is already in use by ${c.clark_name}. Choose a different PIN.`;
  }
  return null;
}

function discountLabel(c) {
  if (c.discount_type === 'percent') return `${c.discount_value}%`;
  if (c.discount_type === 'amount') return money(c.discount_value);
  return '—';
}

// ---- Customers -------------------------------------------------------------
//
// Held in the browser between renders, exactly as the catalogue is: the whole
// list is already in hand, so filtering and picking cost nothing, and a socket
// push does not throw away a selection somebody is halfway through making.

let customerRows = [];
let customerQuery = '';
let customerFilter = '';
// The venue's loyalty schemes, for the Scheme column, filter and form, and
// which one the list is narrowed to ('' = all, 'none' = in no scheme).
let customerSchemes = [];
let customerSchemeFilter = '';
let customerPicks = new Set();
let customerAnchor = null;
let customersBound = false;

/** Today, as the same YYYY-MM-DD text the server sends an expiry in. */
function todayText() {
  const d = new Date();
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/** The customers on screen, after the search box and the membership filter. */
function visibleCustomers() {
  const today = todayText();
  const soon = (() => {
    const d = new Date();
    d.setDate(d.getDate() + 30);
    const pad = (n) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
  })();

  return customerRows.filter((c) => {
    const expiry = c.membership_expiry ? String(c.membership_expiry).slice(0, 10) : null;
    if (customerFilter === 'member' && !expiry) return false;
    if (customerFilter === 'none' && expiry) return false;
    if (customerFilter === 'lapsed' && !(expiry && expiry < today)) return false;
    if (customerFilter === 'soon'
        && !(expiry && expiry >= today && expiry <= soon)) return false;

    if (customerSchemeFilter === 'none' && c.scheme_id != null) return false;
    if (customerSchemeFilter && customerSchemeFilter !== 'none'
        && String(c.scheme_id ?? '') !== customerSchemeFilter) return false;

    if (!customerQuery) return true;
    return [c.name, c.phone, c.email, c.card_number, c.member_no, c.member_number, c.scheme_name]
      .some((v) => String(v ?? '').toLowerCase().includes(customerQuery));
  });
}

/** The "N selected" bar, shown only when there is a selection to act on. */
function renderCustomerBulkBar() {
  const bar = $('cust-bulk');
  if (!bar) return;
  const n = customerPicks.size;
  bar.hidden = n === 0;
  $('cust-bulk-count').textContent = `${n} selected`;
}

/**
 * A face, or the initials to stand in for one.
 *
 * The initials are not decoration. A venue that has photographed half its
 * members needs to see at a glance which half, and an empty cell reads as a
 * column that is not working.
 */
function customerAvatar(c) {
  if (c.photo_url) {
    return `<img class="cust-face" src="${esc(c.photo_url)}" alt=""
                 title="Shown on the till when this member is scanned" />`;
  }
  const initials = String(c.name || '?')
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0].toUpperCase())
    .join('');
  return `<span class="cust-face cust-face-none" aria-hidden="true">${esc(initials || '?')}</span>`;
}

async function loadCustomers() {
  [customerRows, customerSchemes] = await Promise.all([
    api('/customers'),
    // A server without schemes yet answers nothing, and the page carries on.
    api('/loyalty/schemes').catch(() => []),
  ]);
  bindCustomers();
  const pick = $('cust-scheme');
  if (pick) {
    pick.innerHTML = `<option value="">All schemes</option>${customerSchemes
      .map((s) => `<option value="${esc(String(s.id))}">${esc(s.name)}</option>`).join('')}
      ${customerSchemes.length ? '<option value="none">In no scheme</option>' : ''}`;
    pick.value = customerSchemeFilter;
    pick.closest('label').hidden = !customerSchemes.length;
  }
  renderCustomers();
}

/** A scheme as a coloured pill, or a dash. */
function schemePill(c) {
  if (!c.scheme_name) return '<span class="muted">—</span>';
  return `<span class="cust-scheme" style="--sc:${esc(c.scheme_colour || '#a5c715')}">${esc(c.scheme_name)}</span>`;
}

/**
 * One customer, at a glance: their scheme, points and what they are worth,
 * and the history that explains the balance. Opened by clicking the name.
 */
/** A current member: in a scheme, or with a membership that has not run out. */
function custIsMember(c) {
  const expiry = c.membership_expiry ? String(c.membership_expiry).slice(0, 10) : null;
  return Boolean(c.scheme_id || c.scheme_name) || Boolean(expiry && expiry >= todayText());
}
/** "Deleting on 18 Dec." / "Waiting for our team." */
function custDeletionWords(d) {
  if (d.due_at) return `Their data is deleted on ${date(String(d.due_at).slice(0, 10))}.`;
  return d.mode === 'review' ? 'Our team deletes it, normally within two working days.' : 'It is being deleted.';
}

async function openCustomerProfile(id) {
  const c = customerRows.find((r) => String(r.id) === String(id));
  if (!c) return;
  const root = $('modal-root');
  const money = (m) => `£${((Number(m) || 0) / 100).toFixed(2)}`;
  const scheme = customerSchemes.find((s) => String(s.id) === String(c.scheme_id));
  const value = (Number(c.points_balance) || 0)
    * (scheme && scheme.point_value_minor != null ? scheme.point_value_minor : 1);
  root.innerHTML = `
    <div class="modal-back" data-profile-close>
      <div class="modal cust-profile" role="dialog" aria-label="${esc(c.name)}">
        <div class="cust-profile-head">
          ${customerAvatar(c)}
          <div>
            <h3>${esc(c.name)}</h3>
            <div>${c.scheme_name ? schemePill(c) : ''} ${custIsMember(c) ? '<span class="cust-club" title="A current club member"><svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true"><path d="M12 3l2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.4 6.8 19.1l1-5.8L3.5 9.2l5.9-.9z" fill="currentColor"/></svg>Club member</span>' : ''} ${c.member_number ? `<span class="muted small">Member ${esc(c.member_number)}</span>` : ''}</div>
          </div>
          <button type="button" class="btn ghost" data-profile-close aria-label="Close">Close</button>
        </div>
        ${c.deletion ? `<div class="cust-del-warn" role="alert"><b>Asked to delete their account</b><span>${esc(custDeletionWords(c.deletion))} Their name, contact details and card go then; their sales and points stay, anonymous, for the records. Do not contact them for marketing.</span></div>` : ''}
        <div class="cust-glance" id="cust-glance"><p class="muted small">Reading their visits…</p></div>
        <div class="cust-profile-kv">
          <div><span>Points</span><b>${Number(c.points_balance) || 0}</b></div>
          <div><span>Worth</span><b>${money(value)}</b></div>

        </div>
        <dl class="cust-profile-facts">
          <dt>Card</dt><dd>${c.card_number ? `<code>${esc(c.card_number)}</code>` : 'No card yet'}</dd>
          <dt>Phone</dt><dd>${c.phone ? `<a class="tel-link" href="tel:${esc(String(c.phone).replace(/[^\d+]/g, ''))}">${esc(c.phone)}</a>` : '—'}</dd>
          <dt>Email</dt><dd>${esc(c.email || '—')}${c.marketing_opt_in ? ' <span class="muted small">(happy to get offers)</span>' : ''}</dd>
          <dt>Address</dt><dd>${esc([c.address_line1, c.address_line2, c.town, c.postcode].filter(Boolean).join(', ') || '—')}</dd>
          <dt>Membership</dt><dd>${c.membership_expiry ? `Runs to ${date(String(c.membership_expiry).slice(0, 10))}` : 'None'}</dd>
          ${scheme ? `<dt>Scheme gives</dt><dd>${esc(scheme.summary || '')}</dd>` : ''}
        </dl>
        <h4>Cards</h4>
        <div class="cust-history" id="cust-cards"><p class="muted small">Loading…</p></div>
        <h4>Points history</h4>
        <div class="cust-history" id="cust-history"><p class="muted small">Loading…</p></div>
        <div class="cust-profile-foot">
          <button type="button" class="btn primary" data-edit-customer="${esc(String(c.id))}">Edit customer</button>
        </div>
      </div>
    </div>`;
  root.querySelectorAll('[data-profile-close]').forEach((el) => el.addEventListener('click', (e) => {
    if (e.target === el) root.innerHTML = '';
  }));
  root.querySelector('button[data-profile-close]').addEventListener('click', () => { root.innerHTML = ''; });
  // At a glance: how often, how much, when last, what they have (owner, 2026-12-11).
  api(`/customers/${encodeURIComponent(c.id)}/insights`).then((g) => {
    const box = $('cust-glance');
    if (!box) return;
    // Membership at a glance: when they joined, their scheme, when it runs to.
    const expiry = c.membership_expiry ? String(c.membership_expiry).slice(0, 10) : null;
    const lapsed = expiry && expiry < todayText();
    const memberHtml = `<div class="cust-member">
        <div><span>Member since</span><b>${g && g.joined_at ? esc(date(String(g.joined_at).slice(0, 10))) : '—'}</b></div>
        <div><span>Scheme</span><b>${esc(c.scheme_name || 'None')}</b></div>
        <div><span>Membership</span><b class="${lapsed ? 'lapsed' : ''}">${expiry ? `${lapsed ? 'Ended' : 'Runs to'} ${esc(date(expiry))}` : 'None'}</b></div>
      </div>`;
    if (!g || !g.bills) { box.innerHTML = `${memberHtml}<p class="muted small">No bills linked to them yet. Attach them to a sale on the till and their visits, last order and favourites show here.</p>`; return; }
    const ago = g.days_since === 0 ? 'Today' : g.days_since === 1 ? 'Yesterday' : `${g.days_since} days ago`;
    const tiles = [
      ['Visits', String(g.bills), g.bills_30d ? `${g.bills_30d} in the last 30 days` : 'None in the last 30 days'],
      ['Average order', money(g.average_minor), `${money(g.spend_minor)} in all`],
      ['Comes in', g.every_days ? (g.every_days <= 1 ? 'Every day' : `Every ${g.every_days} days`) : 'Once so far', g.first_at ? `Since ${date(String(g.first_at).slice(0, 10))}` : ''],
      ['Last visit', ago, g.last_at ? date(String(g.last_at).slice(0, 10)) : ''],
    ];
    box.innerHTML = `<div class="cust-glance-tiles">${tiles.map(([k, v, h]) => `<div><span>${esc(k)}</span><b>${esc(v)}</b><small>${esc(h)}</small></div>`).join('')}</div>
      ${(g.favourites || []).length ? `<div class="cust-favs"><span>Most ordered</span>${g.favourites.map((f) => `<em>${esc(f.name)} <small>×${esc(String(Math.round(f.qty)))}</small></em>`).join('')}</div>` : ''}
      ${g.last_order ? `<div class="cust-last"><div class="cust-last-head"><span>Last order</span><b>${esc(money(g.last_order.total_minor))}</b><small>${esc(new Date(g.last_order.at).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' }))}</small></div>
        <ul>${g.last_order.items.map((it) => `<li><span>${esc(it.name)}</span><small>×${esc(String(Math.round(it.qty * 100) / 100))}</small></li>`).join('')}</ul>
        <button type="button" class="btn ghost small" data-receipt="${esc(g.last_order.id)}">View receipt</button></div>` : ''}
      ${memberHtml}`;
  }).catch(() => { const box = $('cust-glance'); if (box) box.innerHTML = ''; });
  // Cards and tags for the Vesopa Reader (public/readers.js).
  if (typeof memberCards === 'function') memberCards(String(c.id));
  const KIND = { earn: 'Earned on a sale', redeem: 'Spent', adjust: 'Adjusted', expire: 'Expired' };
  try {
    const rows = await api(`/loyalty/customer/${encodeURIComponent(c.id)}/transactions`);
    const box = $('cust-history');
    if (!box) return;
    box.innerHTML = rows.length
      ? rows.slice(0, 50).map((r) => `
          <div class="cust-hist-row">
            <span>${esc(r.note || KIND[r.kind] || r.kind)}<em>${esc(new Date(r.created_at).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' }))}</em></span>
            <b class="${Number(r.points) < 0 ? 'minus' : 'plus'}">${Number(r.points) > 0 ? '+' : ''}${Number(r.points)}</b>
          </div>`).join('')
      : '<p class="muted small">No points earned or spent yet.</p>';
  } catch (e) {
    const box = $('cust-history');
    if (box) box.innerHTML = `<p class="muted small">${esc(e.message)}</p>`;
  }
}

function renderCustomers() {
  const rows = visibleCustomers();
  const today = todayText();

  // Picks for customers that have since been deleted are dropped, so the bar
  // cannot offer to edit rows that are not there.
  const live = new Set(customerRows.map((r) => String(r.id)));
  for (const id of [...customerPicks]) {
    if (!live.has(id)) customerPicks.delete(id);
  }
  renderCustomerBulkBar();

  const count = $('cust-count');
  if (count) {
    count.textContent = rows.length === customerRows.length
      ? `${customerRows.length} customer${customerRows.length === 1 ? '' : 's'}`
      : `${rows.length} of ${customerRows.length} customers`;
  }

  growRows($('customers'), rows,
    (c) => {
      const expiry = c.membership_expiry ? String(c.membership_expiry).slice(0, 10) : null;
      const lapsed = expiry && expiry < today;
      return `<tr data-customer="${esc(String(c.id))}">
        <td class="pick-col"><input type="checkbox" data-cust-pick="${esc(String(c.id))}"${
          customerPicks.has(String(c.id)) ? ' checked' : ''
        }></td>
        <td class="cust-face-cell v2-no-sum">${customerAvatar(c)}</td>
        <td><button type="button" class="cust-name" data-cust-profile="${esc(String(c.id))}">${esc(c.name)}</button>${c.deletion ? ' <span class="cust-del-flag" title="This member asked to delete their account">Deleting</span>' : ''}</td>
        <td>${c.member_number || c.card_number
          // The membership number, big, and the card it came from under it.
          // "If the card number is 999800001, the customer's membership number
          // should be shown as 00001" -- the prefix says what kind of card it
          // is, and the rest is who holds it. See src/loyalty_schemes.js.
          ? `<span class="cust-no">${esc(c.member_number || '—')}</span>${c.card_number
              ? `<code class="cust-card">${esc(c.card_number)}</code>` : '<span class="cust-card muted">no card yet</span>'}`
          : '<span class="muted">—</span>'}</td>
        <td>${schemePill(c)}</td>
        <td class="muted small">${c.phone ? `<a class="tel-link" href="tel:${esc(String(c.phone).replace(/[^\d+]/g, ''))}">${esc(c.phone)}</a>` : '—'}</td>
        <td class="muted small">${esc(c.email || '—')}</td>
        <td>${discountLabel(c)}</td>
        <td class="right">${Number(c.points_balance || 0).toLocaleString('en-GB', { maximumFractionDigits: 2 })}</td>
        <td>${expiry
          ? `<span class="badge ${lapsed ? 'overdue' : 'active'}">${date(expiry)}</span>`
          : '<span class="muted">—</span>'}</td>
        <td class="right nowrap">
          ${rowCardActions({ kind: 'loyalty', id: c.id, name: c.name })}
          ${iconBtn('edit', 'Edit', `data-edit-customer="${c.id}"`)}
          ${iconBtn('del', 'Delete', `data-del-customer="${c.id}"`, 'danger')}
        </td>
      </tr>`;
    },
    `<tr><td colspan="11" class="empty">${
      customerRows.length ? 'No customers match that.' : 'No customers yet.'
    }</td></tr>`);
}

/**
 * Wire the customers page once. The table is redrawn on every filter and every
 * socket push, so the listeners live on the containers rather than the rows.
 */
function bindCustomers() {
  if (customersBound) return;
  customersBound = true;

  const table = $('customers');

  table.addEventListener('change', (e) => {
    const pick = e.target.closest('[data-cust-pick]');
    if (!pick) return;
    const id = String(pick.dataset.custPick);
    if (pick.checked) customerPicks.add(id);
    else customerPicks.delete(id);
    customerAnchor = id;
    renderCustomerBulkBar();
  });

  // Shift-click picks a range, the same gesture and the same rules as the
  // catalogue: measured over what is on screen, and taking the state of the
  // box just clicked. See the note on the Products table.
  table.addEventListener('click', (e) => {
    const pick = e.target.closest('[data-cust-pick]');
    if (!pick) return;
    const id = String(pick.dataset.custPick);
    if (e.shiftKey && customerAnchor && customerAnchor !== id) {
      const order = visibleCustomers().map((r) => String(r.id));
      const from = order.indexOf(customerAnchor);
      const to = order.indexOf(id);
      if (from !== -1 && to !== -1) {
        const span = from < to ? order.slice(from, to + 1) : order.slice(to, from + 1);
        for (const rowId of span) {
          if (pick.checked) customerPicks.add(rowId);
          else customerPicks.delete(rowId);
        }
        window.getSelection?.()?.removeAllRanges();
        renderCustomers();
      }
    }
    customerAnchor = id;
  });

  $('cust-pick-all')?.addEventListener('change', (e) => {
    // Every customer *shown*, not every customer. A manager who has filtered
    // to "Expired" and ticks the header means those, and a select-all that
    // quietly included everybody else would be found out at renewal time.
    for (const row of visibleCustomers()) {
      if (e.target.checked) customerPicks.add(String(row.id));
      else customerPicks.delete(String(row.id));
    }
    renderCustomers();
  });

  $('cust-q')?.addEventListener('input', (e) => {
    customerQuery = e.target.value.trim().toLowerCase();
    renderCustomers();
  });
  $('cust-filter')?.addEventListener('change', (e) => {
    customerFilter = e.target.value;
    renderCustomers();
  });
  $('cust-scheme')?.addEventListener('change', (e) => {
    customerSchemeFilter = e.target.value;
    renderCustomers();
  });
  table.addEventListener('click', (e) => {
    const name = e.target.closest('[data-cust-profile]');
    if (name) openCustomerProfile(name.dataset.custProfile);
  });
  $('cust-clear')?.addEventListener('click', () => {
    customerQuery = '';
    customerFilter = '';
    customerSchemeFilter = '';
    $('cust-q').value = '';
    $('cust-filter').value = '';
    if ($('cust-scheme')) $('cust-scheme').value = '';
    renderCustomers();
  });

  $('cust-bulk-clear')?.addEventListener('click', () => {
    customerPicks.clear();
    customerAnchor = null;
    renderCustomers();
  });

  $('cust-bulk-expiry')?.addEventListener('click', bulkCustomerExpiry);
}

/**
 * Put one expiry date on every picked customer.
 *
 * "Please allow a mass edit of customers so we can set expiry dates easier."
 * A blank date is a real answer and clears the membership — which is the other
 * half of what a venue does at renewal time, to the people who did not renew —
 * so it asks for confirmation rather than treating an empty box as a mistake.
 */
async function bulkCustomerExpiry() {
  const ids = [...customerPicks];
  if (!ids.length) return;

  const names = customerRows
    .filter((c) => ids.includes(String(c.id)))
    .map((c) => c.name);
  const listed = names.slice(0, 3).join(', ')
    + (names.length > 3 ? ` and ${names.length - 3} more` : '');

  return modal(
    `Membership for ${ids.length} customer${ids.length === 1 ? '' : 's'}`,
    [
      {
        name: 'membership_expiry',
        label: 'Expires on',
        type: 'date',
        value: '',
        hint: `${listed}. Leave the date empty to take the membership off all `
          + 'of them.',
      },
    ],
    async (d) => {
      const expiry = d.membership_expiry || '';
      if (!expiry && !(await confirmDialog(
        `This takes the membership off ${ids.length} customer`
          + `${ids.length === 1 ? '' : 's'}. Their cards stop working at the till.`,
        { title: 'Clear the expiry?', confirmLabel: 'Clear it', danger: true }
      ))) return;

      const res = await api('/customers/bulk', {
        method: 'PATCH',
        body: JSON.stringify({ ids, fields: { membership_expiry: expiry || null } }),
      });
      // The rows in hand are updated rather than re-fetched, so the badges move
      // on the same frame and a filtered view does not jump.
      for (const c of customerRows) {
        if (ids.includes(String(c.id))) c.membership_expiry = expiry || null;
      }
      renderCustomers();
      toast(
        expiry
          ? `${res.updated} customer${res.updated === 1 ? '' : 's'} now expire on ${date(expiry)}.`
          : `${res.updated} membership${res.updated === 1 ? '' : 's'} cleared.`
      );
    }
  );
}

// ---- Admin ----------------------------------------------------------------


// ---- Licences & pricing (admin) -------------------------------------------
//
// Every venue, what it is entitled to and what it is running. The quantities
// are the venue's SUBSCRIPTIONS, read from auth.vesopa.com and cached here --
// see src/entitlements.js. They are changed where they are sold, not here.

async function loadAdminLicences() {
  const host = $('licences-table');
  const state = $('licences-state');
  if (!host) return;

  let data;
  try {
    data = await api('/admin/licences');
  } catch (e) {
    host.innerHTML = `<p class="muted">${esc(e.message)}</p>`;
    return;
  }

  const linked = data.venues.filter((v) => v.auth_organisation_id).length;
  if (state) {
    state.textContent =
      `${data.venues.length} venue${data.venues.length === 1 ? '' : 's'}, ` +
      `${linked} linked to a Vesopa organisation. ` +
      'An unlinked venue has no limits — nothing is refused until it is linked.';
  }

  const cell = (p) => {
    if (p.limit == null) {
      return `<td class="nowrap">${p.in_use} <span class="muted small">of ∞</span></td>`;
    }
    // Over its limit, or paid up but expired: both are worth seeing at a
    // glance, and they mean different things to whoever is looking.
    const flag = p.over
      ? ' <span class="pill" style="background:#fde8ea;color:#b3261e">over</span>'
      : (p.status && p.status !== 'active'
        ? ` <span class="pill" style="background:#fff4e5;color:#8a5200">${esc(p.status)}</span>`
        : '');
    // An override is worth seeing next to the number: it is a decision somebody
    // made, not what the customer is paying for, and a refresh will not undo it.
    const held = p.source === 'override'
      ? ' <span class="pill" title="Set by hand here; refreshes leave it alone">override</span>'
      : '';
    return `<td class="nowrap">${p.in_use} <span class="muted small">of ${p.limit}</span>${flag}${held}</td>`;
  };

  const head = data.kinds.map((k) => `<th>${esc(k.label)}</th>`).join('')
    + '<th title="When on, this venue’s apps stop opening once a subscription is past its grace">Lock when lapsed</th>';
  const rows = data.venues.map((v) => `<tr>
      <td>${esc(v.name)}<br><span class="muted small">${esc(v.email)}</span></td>
      <td class="nowrap">${v.auth_organisation_id
        ? `#${v.auth_organisation_id}`
        : '<span class="muted">not linked</span>'}
        <button class="btn small ghost" data-link-org="${v.id}"
                data-link-org-name="${esc(v.name)}"
                data-link-org-now="${v.auth_organisation_id || ''}">Link</button></td>
      ${v.products.map(cell).join('')}
      <td class="nowrap">
        <label class="check"><input type="checkbox" data-lock-venue="${v.id}"
               ${v.licence_lock_enabled ? 'checked' : ''}>
          <span>${v.licence_lock_enabled ? 'On' : 'Off'}</span></label>
      </td>
    </tr>`).join('');

  host.innerHTML =
    `<table><thead><tr><th>Venue</th><th>Vesopa organisation</th>${head}</tr></thead>`
    + `<tbody>${rows}</tbody></table>`;
}

document.addEventListener('click', async (e) => {
  const refresh = e.target.closest && e.target.closest('#licences-refresh');
  if (refresh) {
    refresh.disabled = true;
    try {
      const r = await api('/admin/entitlements/refresh', { method: 'POST' });
      toast(`Asked Vesopa about ${r.linked} venue${r.linked === 1 ? '' : 's'}; ${r.refreshed} answered.`);
      await loadAdminLicences();
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      refresh.disabled = false;
    }
    return;
  }

  const lock = e.target.closest && e.target.closest('[data-lock-venue]');
  if (lock) {
    const on = lock.checked;
    /*
     * Asked before it is switched ON, never before it is switched off.
     *
     * Turning this on means that venue's apps STOP OPENING once a subscription
     * is past its grace -- not a warning, not read-only. That is worth a
     * sentence and a deliberate press. Turning it off only ever gives somebody
     * their software back, and nobody should have to confirm that.
     */
    if (on) {
      const ok = await confirmDialog(
        'While this is on, every app at this venue will STOP OPENING once its '
          + 'subscription is more than 14 days past its end date. Staff will see a '
          + 'renew screen instead of the till. Switch it on?',
        { title: 'Lock this venue when it lapses', confirmLabel: 'Switch it on', danger: true },
      );
      if (!ok) { lock.checked = false; return; }
    }
    try {
      await api(`/admin/offices/${lock.dataset.lockVenue}/licence-lock`, {
        method: 'PUT',
        body: JSON.stringify({ enabled: on }),
      });
      toast(on ? 'Locking is on for this venue.' : 'Locking is off for this venue.');
      await loadAdminLicences();
    } catch (err) {
      toast(err.message, 'error');
      lock.checked = !on;
    }
    return;
  }

  const link = e.target.closest && e.target.closest('[data-link-org]');
  if (!link) return;
  const office = link.dataset.linkOrg;
  return modal(
    `Link ${link.dataset.linkOrgName || 'this venue'} to Vesopa`,
    [{
      name: 'organisation_id',
      label: 'Vesopa organisation id (blank to unlink)',
      type: 'number',
      value: link.dataset.linkOrgNow || '',
      hint: 'Its licences are then read from that organisation\u2019s subscriptions. '
        + 'Unlinked means no limits.',
    }],
    async (d) => {
      const r = await api(`/admin/offices/${office}/auth-organisation`, {
        method: 'PUT',
        body: JSON.stringify({ organisation_id: d.organisation_id === '' ? null : d.organisation_id }),
      });
      toast(r.organisation_id ? 'Linked, and its licences read.' : 'Unlinked.');
      await loadAdminLicences();
    },
  );
});
async function loadOffices() {
  const rows = await api('/admin/offices');
  $('offices').innerHTML = rows
    .map(
      (o) => `<tr>
        <td><strong>${esc(o.name)}</strong></td>
        <td class="muted small">${esc(o.contact_email)}</td>
        <td><span class="badge ${o.status}">${o.status}</span></td>
        <td>${o.user_count}</td>
        <td class="nowrap">${
          o.till_licences === undefined
            ? '<span class="muted">—</span>'
            : `${Number(o.tills_in_use || 0)}${o.till_licences == null ? ' <span class="muted small">no limit</span>' : ` of ${o.till_licences}`}
               <button class="btn small ghost" data-licences="${o.id}" data-licences-now="${o.till_licences ?? ''}"
                       data-licences-name="${esc(o.name)}">Licences</button>
               <button class="btn small ghost" data-licence-key="${o.id}"
                       title="Issue a key that activates on one machine and is then locked to it">Key</button>`
        }</td>
        <td class="right">${o.amount_minor ? money(o.amount_minor) + ' / ' + o.interval_unit : '—'}</td>
        <td>${o.next_due_on ? date(o.next_due_on) : '—'}</td>
        <td class="right nowrap">
          <button class="btn small ghost" data-office-modules="${o.id}" data-office-modules-name="${esc(o.name)}"
                  title="Which modules this venue has, and what each costs it">Modules</button>
          <button class="btn small ghost" data-partner-keys="${o.id}" data-partner-keys-name="${esc(o.name)}"
                  title="Keys that let another system, such as Metric Membership, read and update this venue's members">Partner keys</button>
          <button class="btn small ghost" data-managers="${o.id}" data-managers-name="${esc(o.name)}"
                  title="Logins from another office that can also manage this site">Managed by</button>
          ${o.status === 'active'
            ? `<button class="btn small danger" data-pause="${o.id}">Pause</button>`
            : `<button class="btn small primary" data-resume="${o.id}">Resume</button>`}
        </td>
      </tr>`
    )
    .join('') || '<tr><td colspan="8" class="empty">No offices.</td></tr>';
}

// ---- Backups (platform admin, 2026-10-19) ---------------------------------------

const bkSize = (b) => (b >= 1048576 ? (b / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round(b / 1024)) + ' KB');
const bkWhen = (iso) => (iso ? new Date(iso).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : '—');
let bkPoll = null;

/** Download a backup behind the session token. */
async function bkDownload(path, name) {
  const res = await fetch('/api' + path, { headers: { Authorization: `Bearer ${token}` } });
  if (!res.ok) { toast((await res.json().catch(() => ({}))).error || 'Download failed'); return; }
  const url = URL.createObjectURL(await res.blob());
  const a = document.createElement('a');
  a.href = url; a.download = name; document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}

// ---- Feedback on the new back office (platform admin) ---------------------

let fbRows = [];
async function loadFeedback() {
  const d = await api('/admin/feedback');
  fbRows = d.rows || [];
  const name = (v) => {
    const b = v && document.querySelector(`#rail .nav[data-view="${v}"]`);
    return b ? b.textContent.trim() : (v || 'The whole back office');
  };
  $('fb-pages').innerHTML = (d.pages || []).map((p) => `<tr><td>${esc(name(p.view))}</td>
    <td class="right">${p.answers}</td><td class="right">${p.average == null ? '—' : Number(p.average).toFixed(1)}</td>
    <td class="right">${p.comments}</td></tr>`).join('') || '<tr><td colspan="4" class="empty">No feedback yet.</td></tr>';
  $('fb-rows').innerHTML = fbRows.map((r) => `<tr><td class="nowrap">${date(r.created_at)} ${time(r.created_at)}</td>
    <td>${esc(r.office_name || r.office || '')}</td><td>${esc(r.person || '')}</td><td>${esc(name(r.view))}</td>
    <td>${esc({ button: 'Feedback button', saved: 'After a save', time: 'After 2 minutes' }[r.trigger_by] || '')}</td>
    <td class="right">${r.rating ?? '—'}</td><td>${esc(r.comment || '')}</td></tr>`).join('')
    || '<tr><td colspan="7" class="empty">No feedback yet.</td></tr>';
}
$('fb-csv')?.addEventListener('click', () => downloadCsv('vesopa-feedback.csv',
  [['When', 'Venue', 'Person', 'Shell', 'Page', 'Asked', 'Rating', 'Comment']].concat(fbRows.map((r) => [
    new Date(r.created_at).toISOString(), r.office_name || r.office, r.person, r.shell, r.view, r.trigger_by, r.rating, r.comment,
  ].map((c) => (/^[=+\-@\t\r]/.test(String(c ?? '')) ? `'${c}` : c))))));

// The classic menu's "Try the new back office": the same page, at /v2/.
$('try-v2')?.addEventListener('click', (e) => {
  e.preventDefault();
  try { localStorage.setItem('vesopa.shell', 'v2'); } catch { /* private mode */ }
  location.href = `/v2${ROUTES[currentView] || '/dashboard'}`;
});

async function loadBackups() {
  clearTimeout(bkPoll);
  const d = await api('/admin/backups');
  const last = d.last_run;
  const stale = !last || (Date.now() - new Date(last.started_at)) > 36 * 3600 * 1000;
  const failed = last && last.failed ? last.failed.length : 0;
  $('bk-strip').innerHTML = [
    `<div class="bk-tile ${stale || failed ? 'bad' : 'ok'}"><b>${last ? bkWhen(last.started_at) : 'Not yet'}</b><span>Last nightly run${last && last.seconds != null ? ` · ${last.seconds}s` : ''}</span></div>`,
    `<div class="bk-tile"><b>${d.venues.filter((v) => v.latest).length} of ${d.venues.length}</b><span>Venues with a backup</span></div>`,
    `<div class="bk-tile ${failed ? 'bad' : ''}"><b>${failed}</b><span>Failed last night</span></div>`,
    `<div class="bk-tile"><b>${d.running ? 'Running…' : 'Idle'}</b><span>Backup job</span></div>`,
  ].join('');
  $('bk-venues').innerHTML = d.venues.map((v) => {
    const old = v.latest && (Date.now() - new Date(v.latest.taken_at)) > 36 * 3600 * 1000;
    return `<tr>
      <td><strong>${esc(v.name)}</strong><br><span class="muted small">${esc(v.email)}</span></td>
      <td class="${old || !v.latest ? 'bk-old' : ''}">${v.latest ? bkWhen(v.latest.taken_at) + (v.latest.reason === 'manual' ? ' <span class="pill">manual</span>' : '') : 'None yet'}</td>
      <td class="right">${v.latest ? Number(v.latest.rows).toLocaleString('en-GB') : '—'}</td>
      <td class="right">${v.latest ? bkSize(v.latest.bytes) : '—'}</td>
      <td class="right">${v.count}</td>
      <td class="right nowrap">
        <button class="btn small ghost" data-bk-list="${v.id}" data-bk-name="${esc(v.name)}">Backups</button>
        <button class="btn small" data-bk-now="${v.id}" data-bk-name="${esc(v.name)}">Back up now</button>
      </td></tr>`;
  }).join('') || '<tr><td colspan="6" class="empty">No venues.</td></tr>';
  $('bk-full').innerHTML = d.full.map((f) => `<tr><td class="small">${esc(f.file)}</td><td>${f.kind === 'schema' ? 'Schema only' : 'Everything'}</td>
    <td class="right">${bkSize(f.bytes)}</td><td class="right"><button class="btn small ghost" data-bk-full="${esc(f.file)}">Download</button></td></tr>`).join('')
    || '<tr><td colspan="4" class="empty">The first full backup runs tonight, or press Back up every venue now.</td></tr>';

  $('bk-run').disabled = d.running;
  $('bk-run').onclick = async () => {
    if (!(await confirmDialog('Back up every venue and the whole database now? It runs in the background and takes a minute or two.', { title: 'Back up now', confirmLabel: 'Back up' }))) return;
    try { const r = await api('/admin/backups/run', { method: 'POST' }); toast(r.message); loadBackups(); } catch (e) { toast(e.message); }
  };
  document.querySelectorAll('[data-bk-now]').forEach((b) => {
    b.onclick = async () => {
      b.disabled = true; b.textContent = 'Backing up…';
      try { const r = await api(`/admin/offices/${b.dataset.bkNow}/backups`, { method: 'POST' }); toast(r.message); await loadBackups(); }
      catch (e) { toast(e.message); b.disabled = false; b.textContent = 'Back up now'; }
    };
  });
  document.querySelectorAll('[data-bk-list]').forEach((b) => { b.onclick = () => bkShow(b.dataset.bkList, b.dataset.bkName); });
  document.querySelectorAll('[data-bk-full]').forEach((b) => { b.onclick = () => bkDownload(`/admin/backups/full/${encodeURIComponent(b.dataset.bkFull)}`, b.dataset.bkFull); });
  $('bk-detail-close').onclick = () => { $('bk-detail').hidden = true; };
  if (d.running && currentView === 'backups') bkPoll = setTimeout(() => loadBackups().catch(() => {}), 5000);
}

async function bkShow(id, name) {
  const d = await api(`/admin/offices/${id}/backups`);
  $('bk-detail-title').textContent = `${name}: ${d.backups.length} backup(s)`;
  $('bk-detail-rows').innerHTML = d.backups.map((b) => `<tr>
    <td>${bkWhen(b.taken_at)}</td><td>${b.reason === 'manual' ? 'Manual' + (b.by ? `, ${esc(b.by)}` : '') : 'Nightly'}</td>
    <td class="right">${Number(b.rows).toLocaleString('en-GB')}</td><td class="right">${bkSize(b.bytes)}</td>
    <td class="small muted" title="${esc(b.sha256)}">${esc(b.sha256.slice(0, 16))}…</td>
    <td class="right"><button class="btn small ghost" data-bk-file="${esc(b.file)}">Download</button></td></tr>`).join('')
    || '<tr><td colspan="6" class="empty">No backups yet.</td></tr>';
  $('bk-detail-rows').querySelectorAll('[data-bk-file]').forEach((x) => {
    x.onclick = () => bkDownload(`/admin/offices/${id}/backups/${encodeURIComponent(x.dataset.bkFile)}`, `${name.replace(/[^A-Za-z0-9]+/g, '-')}-${x.dataset.bkFile}`);
  });
  $('bk-detail').hidden = false;
  $('bk-detail').scrollIntoView({ behavior: 'smooth', block: 'start' });
}

async function loadBilling() {
  const offices = await api('/admin/offices');
  const all = [];
  for (const o of offices) {
    const invoices = await api(`/admin/offices/${o.id}/invoices`);
    invoices.forEach((i) => all.push({ ...i, office: o.name }));
  }
  all.sort((a, b) => new Date(b.due_on) - new Date(a.due_on));

  $('invoices').innerHTML = all
    .map(
      (i) => `<tr>
        <td>${esc(i.office)}</td>
        <td>${date(i.due_on)}</td>
        <td class="right">${money(i.amount_minor)}</td>
        <td><span class="badge ${i.status}">${i.status}</span></td>
        <td class="right">${i.status !== 'paid'
          ? `<button class="btn small primary" data-paid="${i.id}">Mark paid</button>` : ''}</td>
      </tr>`
    )
    .join('') || '<tr><td colspan="5" class="empty">Nothing billed yet.</td></tr>';
}

// ---- Floor designer -------------------------------------------------------

const GRID = 40; // px per grid unit — tables snap to this

/**
 * How big a room is, in grid units.
 *
 * A floor plan describes a floor. It cannot mean one thing on the laptop it was
 * drawn on and another on the tablet it is opened on, which is what happened
 * while the room was "however wide the browser is": a plan arranged on a
 * desktop had tables sitting outside the room on an iPad, painted and then
 * clipped, unreachable — and the drag clamp below, which measured
 * `canvas.clientWidth`, would not let anything be dragged back into view.
 *
 * 24 x 15 at 40px is 960 x 600, which is a generous dining room and fits a
 * laptop without scrolling. A venue that has already saved something wider
 * keeps it: `roomSize` stretches to hold whatever is there.
 */
const ROOM_COLS = 24;
const ROOM_ROWS = 15;

/**
 * The room this plan needs, never smaller than the plan already in it.
 *
 * The stretch is not a nicety. Without it, opening a plan drawn on a wide
 * screen would clamp every table outside 24 columns back into the room the
 * moment somebody dragged one — silently rearranging a layout a venue had
 * already agreed with its staff.
 */
function roomSize(room) {
  // The room's own dimensions win, so a manager who has drawn a 20x14 room gets
  // 20x14 of floor to work on rather than a box that shrinks to whatever is
  // currently in it. The tables still push it outwards — a table dragged past
  // the edge must stay reachable — but they can no longer pull it in.
  let cols = Math.max(ROOM_COLS, (room && room.cols) || 0);
  let rows = Math.max(ROOM_ROWS, (room && room.rows) || 0);
  for (const t of (room && room.tables) || []) {
    cols = Math.max(cols, (t.pos_x || 0) + (t.width || 1));
    rows = Math.max(rows, (t.pos_y || 0) + (t.height || 1));
  }
  return { cols, rows };
}

/**
 * A room's outline as a list of grid points, or null for a plain rectangle.
 *
 * The server stores this as JSON text and hands it straight back, so it is
 * parsed here rather than trusted: a room saved by an older build, or one whose
 * shape was cleared, comes through as null and must draw as the rectangle every
 * room used to be.
 */
function roomOutline(room) {
  if (!room || !room.outline) return null;
  try {
    const points = JSON.parse(room.outline);
    return Array.isArray(points) && points.length >= 3 ? points : null;
  } catch {
    return null;
  }
}
/** Set for the length of one re-entry into show() — see the note there. */
let spLeaveConfirmed = false;

let floor = [];
let activeRoom = null;
let selected = null;
let dirty = false;

/**
 * The furniture.
 *
 * A room is not made of "tables": it is made of two-tops along the window,
 * four-tops in the middle, a long six for the party, a couple of high stools at
 * the bar. Adding one used to be a form asking for a number and a seat count,
 * after which a 2x2 rectangle appeared in the corner and had to be dragged and
 * resized into whatever was meant — so every table on every floor started as
 * the same square, and most of them stayed that way.
 *
 * Sizes are in grid squares, and they are the proportions of the real thing: a
 * two-top is square, a six is long, a round table is round. Dropping one is a
 * drag from this strip onto the spot it goes.
 */
const TABLE_PRESETS = [
  { key: 'two',    label: 'Two',    seats: 2, w: 2, h: 2, shape: 'rect' },
  { key: 'round2', label: 'Round 2', seats: 2, w: 2, h: 2, shape: 'circle' },
  { key: 'four',   label: 'Four',   seats: 4, w: 3, h: 2, shape: 'rect' },
  { key: 'round4', label: 'Round 4', seats: 4, w: 3, h: 3, shape: 'circle' },
  { key: 'six',    label: 'Six',    seats: 6, w: 4, h: 2, shape: 'rect' },
  { key: 'round6', label: 'Round 6', seats: 6, w: 4, h: 4, shape: 'circle' },
  { key: 'eight',  label: 'Eight',  seats: 8, w: 5, h: 3, shape: 'rect' },
  { key: 'booth',  label: 'Booth',  seats: 4, w: 4, h: 3, shape: 'rect' },
  { key: 'stool',  label: 'Stool',  seats: 1, w: 1, h: 1, shape: 'circle' },
];

/** The lowest table number this venue is not already using. */
function nextTableNumber() {
  const used = new Set();
  floor.forEach((r) => (r.tables || []).forEach((t) => used.add(Number(t.table_number))));
  let n = 1;
  while (used.has(n)) n += 1;
  return n;
}

/**
 * Put one of the presets down.
 *
 * Saved immediately rather than held in the layout: adding a table mints the
 * code that goes on the card sitting on it, and that has to come from the
 * server. Everything after — where it sits, how big it is — is a drag, and
 * drags are saved together when the manager presses Save.
 */
async function dropPreset(preset, gridX, gridY) {
  if (!activeRoom) return toast('Create a room first.', 'warn');
  const room = floor.find((r) => r.id === activeRoom);
  const size = roomSize(room);

  try {
    await api('/floor/tables', {
      method: 'POST',
      body: JSON.stringify({
        room_id: activeRoom,
        table_number: nextTableNumber(),
        seats: preset.seats,
        width: preset.w,
        height: preset.h,
        shape: preset.shape,
        // Clamped so a table dropped near the edge lands whole inside the room
        // rather than half outside it, where it cannot be dragged back.
        pos_x: Math.max(0, Math.min(size.cols - preset.w, gridX)),
        pos_y: Math.max(0, Math.min(size.rows - preset.h, gridY)),
      }),
    });
    await loadFloor();
  } catch (e) {
    toast(e.message, 'error');
  }
}

// =========================================================================
// DRAWING THE ROOM
// =========================================================================
//
// A real room is an L round a corner, a bar cutting across, a bay at the front.
// The shape panel offers four presets and, for everything else, a box to type
// x,y pairs into — which is asking a publican to describe their own dining room
// in coordinates. This draws it instead: click each corner, click the first one
// again to close it, drag any corner afterwards to nudge it.
//
// It writes the same array of grid points the presets do, so nothing downstream
// knows the difference and a room drawn today can still be edited as a preset
// tomorrow.

/*
 * Is Vesopa the only way into this back office?
 *
 * Answered by the server — see /api/public/backoffice/sign-in-options — because
 * this page is static HTML read into a constant at start-up, so a flag baked in
 * here could never follow the environment. It is read on the sign-in screen and
 * used again on the users page, where it decides whether "Reset password" is a
 * real thing or a button that does nothing.
 */
let vesopaOnly = false;

let lasso = null;   // { points: [[x,y], …] } while drawing, else null

/**
 * Where a pointer is, in grid squares.
 *
 * THE PLAN SCROLLS. #canvas is `overflow: auto` and a room is routinely wider
 * and taller than the box it is shown in, so `getBoundingClientRect()` gives
 * the *window's* view of the canvas and not the plan's own origin. Every corner
 * dropped on a scrolled plan therefore landed short by exactly however far it
 * had been scrolled — which on a tablet, where the plan almost never fits, is
 * every corner. It looked like the tool ignoring where you tapped.
 *
 * Adding the scroll offsets is the whole fix, and it belongs in one function
 * because three separate places were computing this and all three were wrong
 * in the same way.
 */
function canvasPoint(e, size) {
  const canvas = $('canvas');
  const box = canvas.getBoundingClientRect();
  const x = (e.clientX - box.left + canvas.scrollLeft) / GRID;
  const y = (e.clientY - box.top + canvas.scrollTop) / GRID;
  return [
    Math.max(0, Math.min(size.cols, Math.round(x))),
    Math.max(0, Math.min(size.rows, Math.round(y))),
  ];
}

/** Is the plan currently being drawn on rather than arranged? */
function drawing() {
  return !!lasso;
}

function startLasso() {
  const room = floor.find((r) => r.id === activeRoom);
  if (!room) return toast('Create a room first.', 'warn');
  // Opens on whatever shape the room already has, so adjusting an L is moving
  // six corners rather than drawing it again from nothing.
  lasso = { points: (roomOutline(room) || []).map(([x, y]) => [x, y]) };
  $('canvas').classList.add('drawing');
  $('draw-bar').hidden = false;
  $('draw-room').textContent = 'Done drawing';
  drawRoom();
}

function stopLasso(save) {
  const room = floor.find((r) => r.id === activeRoom);
  const points = lasso ? lasso.points : null;
  lasso = null;
  $('canvas').classList.remove('drawing');
  $('draw-bar').hidden = true;
  $('draw-room').textContent = 'Draw the room';

  if (!save || !room) return drawRoom();
  // Fewer than three corners is not a room. Cleared rather than refused: a
  // manager who drew two points and pressed done meant "no custom shape", and
  // that is a rectangle.
  const outline = points && points.length >= 3 ? points : null;
  api('/floor/rooms/' + room.id, {
    method: 'PUT',
    body: JSON.stringify({ outline }),
  })
    .then(() => loadFloor())
    .then(() => toast(outline ? 'Room shape saved.' : 'Back to a plain rectangle.'))
    .catch((e) => toast(e.message, 'error'));
}

/**
 * A click on the plan while drawing.
 *
 * Snapped to the grid, because a wall between two grid squares is a wall no
 * table can be aligned to — and everything else in this designer is on the
 * grid already.
 */
function lassoClick(e) {
  const room = floor.find((r) => r.id === activeRoom);
  const size = roomSize(room);
  const [x, y] = canvasPoint(e, size);

  // Back on the first corner closes the shape — which is what the instruction
  // says to do and what every drawing tool this resembles does.
  //
  // Two squares of slack, not none. The first corner is a 14px dot and a
  // fingertip is nearer 40px across, so demanding the exact square would mean
  // a shape that cannot be closed by the person it was drawn by. Two squares
  // is generous enough to hit and still far short of the next corner.
  const first = lasso.points[0];
  if (first && lasso.points.length >= 3
      && Math.abs(first[0] - x) <= 2 && Math.abs(first[1] - y) <= 2) {
    return stopLasso(true);
  }

  // Tapping the same square twice is a double tap, not two corners in one
  // place — and a repeated point makes a polygon the server refuses to store.
  const last = lasso.points[lasso.points.length - 1];
  if (last && last[0] === x && last[1] === y) return;

  lasso.points.push([x, y]);
  drawRoom();
}

/** What the drawing bar says, which changes with every corner. */
function lassoSay() {
  const bar = $('draw-say');
  if (!bar || !lasso) return;
  const n = lasso.points.length;
  bar.textContent =
    n === 0 ? 'Tap the first corner of the room.'
      : n < 3 ? `Corner ${n} down. Keep tapping round the walls.`
        : `${n} corners. Tap the first one again — the ✓ — to close the room.`;
}

/**
 * The shape as it stands.
 *
 * Three things have to be visible at once: the wall drawn so far, every corner
 * so it can be moved, and — once there are three — which corner closes the
 * shape. Without the last of those the instruction "click the first corner
 * again" is asking somebody to remember where they started, on a plan they may
 * have scrolled twice since.
 */
function lassoLayer(size) {
  const w = size.cols * GRID;
  const h = size.rows * GRID;
  const pts = lasso.points;
  const closable = pts.length >= 3;

  const line = pts.map(([x, y]) => `${x * GRID},${y * GRID}`).join(' ');

  const handles = pts.map(([x, y], i) => {
    const first = i === 0;
    // The first corner grows into a target once closing is possible, and says
    // so. Everything else is a small dot to be dragged.
    return `
      <g class="lasso-pt ${first && closable ? 'first' : ''}" data-pt="${i}">
        <circle cx="${x * GRID}" cy="${y * GRID}"
                r="${first && closable ? 14 : 8}" />
        ${first && closable
          ? `<text x="${x * GRID}" y="${y * GRID + 4}" text-anchor="middle">✓</text>`
          : `<text x="${x * GRID}" y="${y * GRID + 3}" text-anchor="middle">${i + 1}</text>`}
      </g>`;
  }).join('');

  // The wall back to the start, dashed, so a shape three corners in already
  // reads as the room it is about to become.
  const closing = closable
    ? `<line x1="${pts[pts.length - 1][0] * GRID}" y1="${pts[pts.length - 1][1] * GRID}"
             x2="${pts[0][0] * GRID}" y2="${pts[0][1] * GRID}"
             stroke="#A5C715" stroke-width="2" stroke-dasharray="6 5" />`
    : '';

  return `
    <svg class="lasso" width="${w}" height="${h}"
         style="position:absolute;left:0;top:0">
      ${closable
        ? `<polygon points="${line}" fill="rgba(165,199,21,.16)"
                    stroke="none" />`
        : ''}
      <polyline points="${line}" fill="none"
                stroke="#A5C715" stroke-width="2.5"
                stroke-linejoin="round" stroke-linecap="round" />
      ${closing}
      ${handles}
    </svg>`;
}

/**
 * Set for one tick after a corner is dragged.
 *
 * A drag that ends over the plan also produces a click, and that click would
 * be read as "drop another corner" — so nudging a corner added one beside it
 * every time.
 */
let movedAPoint = false;

/** Drag a corner. */
function wireLassoHandles() {
  $('canvas').querySelectorAll('.lasso-pt').forEach((dot) => {
    dot.addEventListener('pointerdown', (e) => {
      // Not a new corner: this is moving one that is already there.
      e.stopPropagation();
      e.preventDefault();
      const index = Number(dot.dataset.pt);
      const room = floor.find((r) => r.id === activeRoom);
      const size = roomSize(room);
      dot.setPointerCapture(e.pointerId);
      // A finger dragging a corner must not also scroll the plan under it.
      dot.style.touchAction = 'none';

      const move = (ev) => {
        ev.preventDefault();
        lasso.points[index] = canvasPoint(ev, size);
        drawRoom();
      };
      const up = () => {
        window.removeEventListener('pointermove', move);
        window.removeEventListener('pointerup', up);
        window.removeEventListener('pointercancel', up);
        // The corner has moved; a click would otherwise land as a new one.
        movedAPoint = true;
        setTimeout(() => { movedAPoint = false; }, 0);
      };
      window.addEventListener('pointermove', move, { passive: false });
      window.addEventListener('pointerup', up);
      window.addEventListener('pointercancel', up);
    });
  });
}

/** The strip of presets, and the drag that carries one onto the plan. */
function paintPalette() {
  const strip = $('table-palette');
  if (!strip) return;

  strip.innerHTML = TABLE_PRESETS.map((t) => `
    <button type="button" class="preset" draggable="true" data-preset="${t.key}"
            title="Drag onto the plan, or click to drop one in">
      <span class="preset-art ${t.shape}"
            style="--pw:${t.w};--ph:${t.h}"></span>
      <span class="preset-name">${esc(t.label)}</span>
    </button>`).join('');

  strip.querySelectorAll('[data-preset]').forEach((btn) => {
    const preset = TABLE_PRESETS.find((t) => t.key === btn.dataset.preset);

    btn.addEventListener('dragstart', (e) => {
      e.dataTransfer.setData('text/plain', preset.key);
      e.dataTransfer.effectAllowed = 'copy';
    });

    // Clicking drops one in the middle, because a click is what a finger does
    // and dragging on a touchscreen fights the page's own scrolling.
    btn.addEventListener('click', () => {
      const room = floor.find((r) => r.id === activeRoom);
      if (!room) return toast('Create a room first.', 'warn');
      const size = roomSize(room);
      dropPreset(preset,
        Math.max(0, Math.round(size.cols / 2 - preset.w / 2)),
        Math.max(0, Math.round(size.rows / 2 - preset.h / 2)));
    });
  });
}

/** Let the canvas take one. */
function wireCanvasDrop() {
  const canvas = $('canvas');
  if (!canvas || canvas.dataset.dropWired) return;
  canvas.dataset.dropWired = '1';

  // Corners, while the room is being drawn. Bound once here rather than added
  // and removed with the mode, because a listener added on every redraw is a
  // listener added a hundred times over an afternoon.
  canvas.addEventListener('click', (e) => {
    if (!drawing()) return;
    if (movedAPoint) return;   // that was a corner being moved, not a new one

    const onHandle = e.target.closest('.lasso-pt');
    if (onHandle) {
      // The first corner is the way out of the mode — "tap the first point
      // again and the room is drawn" — and it is also a handle you can drag.
      // The handle guard was swallowing the tap that closes the shape, so the
      // one gesture the whole tool is built around did nothing at all. A clean
      // tap on it closes; a drag moves it, and sets movedAPoint so the click
      // that follows a drag is not read as closing.
      if (Number(onHandle.dataset.pt) === 0 && lasso.points.length >= 3) {
        return stopLasso(true);
      }
      return;   // any other corner: it is being aimed at, not added to
    }

    lassoClick(e);
  });

  canvas.addEventListener('dragover', (e) => {
    if (!activeRoom) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'copy';
  });

  canvas.addEventListener('drop', (e) => {
    e.preventDefault();
    const preset = TABLE_PRESETS.find((t) => t.key === e.dataTransfer.getData('text/plain'));
    if (!preset) return;
    // Dropped by its middle, which is where the pointer is and where somebody
    // aiming at a spot on the floor thinks the table is going. Through
    // canvasPoint, so a drop onto a scrolled plan lands where it was aimed.
    const room = floor.find((r) => r.id === activeRoom);
    const [gx, gy] = canvasPoint(e, roomSize(room));
    dropPreset(preset,
      Math.round(gx - preset.w / 2),
      Math.round(gy - preset.h / 2));
  });
}

// Undo and redo for the layout (owner, 2026-12-11): every change is a
// snapshot of the rooms; undo steps back through them, redo forward again.
let floorHist = [];
let floorAt = -1;
const floorSnap = () => JSON.stringify(floor);
function floorHistReset() {
  floorHist = [floorSnap()];
  floorAt = 0;
  floorHistButtons();
}
function floorHistButtons() {
  if ($('floor-undo')) $('floor-undo').disabled = floorAt <= 0;
  if ($('floor-redo')) $('floor-redo').disabled = floorAt >= floorHist.length - 1;
  if ($('floor-discard')) $('floor-discard').disabled = !dirty;
}
function floorHistGo(step) {
  const to = floorAt + step;
  if (to < 0 || to >= floorHist.length) return;
  floorAt = to;
  floor = JSON.parse(floorHist[floorAt]);
  selected = null;
  drawRoom();
  dirty = floorAt > 0;
  $('dirty').innerHTML = dirty ? '<span class="unsaved">Unsaved changes</span>' : '';
  floorHistButtons();
}

function markDirty(on) {
  dirty = on;
  $('dirty').innerHTML = on ? '<span class="unsaved">Unsaved changes</span>' : '';
  if (on) {
    const now = floorSnap();
    if (now !== floorHist[floorAt]) {
      floorHist = floorHist.slice(0, floorAt + 1);
      floorHist.push(now);
      if (floorHist.length > 80) floorHist.shift();
      floorAt = floorHist.length - 1;
    }
  }
  floorHistButtons();
}

async function loadFloor() {
  floor = await api('/floor');

  if (!floor.length) {
    $('canvas').innerHTML =
      '<div class="empty">No rooms yet — create one to start laying out tables.</div>';
    $('room-tabs').innerHTML = '';
    return;
  }

  if (!floor.some((r) => r.id === activeRoom)) activeRoom = floor[0].id;
  floorHistReset();

  $('room-tabs').innerHTML = floor
    .map(
      (r) => `<button class="room-tab ${r.id === activeRoom ? 'active' : ''}"
        data-room="${r.id}">${esc(r.name)}</button>`
    )
    .join('');

  drawRoom();
}

function drawRoom() {
  const room = floor.find((r) => r.id === activeRoom);
  const canvas = $('canvas');
  if (!room) return;

  // The room's own size, handed to the CSS spacer that gives #canvas something
  // to scroll to. Set before the tables are drawn so the box is the right shape
  // on the first paint rather than a frame later.
  const { cols, rows } = roomSize(room);
  canvas.style.setProperty('--room-w', `${cols * GRID}px`);
  canvas.style.setProperty('--room-h', `${rows * GRID}px`);

  // The venue's own floor, if it has chosen one. Set as properties rather than
  // written into the SVG so the same two values also tint the grid behind a
  // plain rectangular room, which has no polygon to fill.
  if (room.floor_colour) canvas.style.setProperty('--room-fill', room.floor_colour);
  else canvas.style.removeProperty('--room-fill');
  if (room.wall_colour) canvas.style.setProperty('--room-line', room.wall_colour);
  else canvas.style.removeProperty('--room-line');

  // The walls, under the tables.
  //
  // Real rooms are not boxes: an L wrapping a corner is the commonest floor in
  // the trade, and a venue forced to draw it as a rectangle either loses the
  // corner or gains a quarter of the room that is actually the kitchen. The
  // polygon is drawn as an SVG behind everything and takes no pointer events,
  // so dragging a table over it is unaffected.
  const outline = roomOutline(room);
  const walls = outline
    ? `<svg class="room-walls" width="${cols * GRID}" height="${rows * GRID}"
            style="position:absolute;left:0;top:0;pointer-events:none">
         <polygon points="${outline
           .map(([x, y]) => `${x * GRID},${y * GRID}`)
           .join(' ')}"
           fill="var(--room-fill, rgba(127,127,127,.08))"
           stroke="var(--room-line, rgba(127,127,127,.55))"
           stroke-width="2" stroke-linejoin="round" />
       </svg>`
    : '';

  canvas.innerHTML = walls + room.tables
    .map(
      (t) => `<div class="tbl ${t.shape === 'circle' ? 'circle' : ''}"
        data-table="${t.id}"
        style="left:${t.pos_x * GRID}px; top:${t.pos_y * GRID}px;
               width:${t.width * GRID}px; height:${t.height * GRID}px;
               ${t.colour ? `--tbl-colour:${esc(t.colour)}` : ''}">
        <span class="num">${esc(t.name || t.label || String(t.table_number))}</span>
        <span class="seats">${t.seats} seats</span>
      </div>`
    )
    .join('') + (drawing() ? lassoLayer({ cols, rows }) : '');

  // Not while the room is being drawn. A pointerdown on a table would start a
  // drag instead of dropping a corner, and the corner somebody was aiming at is
  // usually the one a table is sitting on.
  if (!drawing()) canvas.querySelectorAll('.tbl').forEach(makeDraggable);
  else { wireLassoHandles(); lassoSay(); }

  wireCanvasDrop();
  paintPalette();
  showInspector();
}

/**
 * Drag with the pointer, snapped to the grid.
 *
 * Position is written back to the in-memory model on drop, not to the server —
 * the manager may be rearranging a dozen tables, and a write per pixel would
 * hammer the API and push half-finished layouts to the tills.
 */
function makeDraggable(el) {
  const id = Number(el.dataset.table);

  el.addEventListener('pointerdown', (e) => {
    const room = floor.find((r) => r.id === activeRoom);
    const table = room.tables.find((t) => t.id === id);

    selected = id;
    showInspector();
    drawSelection();

    const startX = e.clientX;
    const startY = e.clientY;
    const originX = table.pos_x;
    const originY = table.pos_y;
    // Measured once. The room cannot change mid-drag, and walking every table
    // on every pointermove is work done while a finger is moving.
    const size = roomSize(room);

    el.classList.add('dragging');
    el.setPointerCapture(e.pointerId);

    const onMove = (ev) => {
      const dx = Math.round((ev.clientX - startX) / GRID);
      const dy = Math.round((ev.clientY - startY) / GRID);

      // Keep the table in the room: one dragged past the edge would be
      // invisible on the till and unreachable here.
      //
      // Measured against the ROOM, not against `canvas.clientWidth`. The
      // element is as wide as the browser window happens to be, so clamping to
      // it meant the same drag stopped in a different place on a laptop and on
      // a tablet — and on the tablet it stopped a third of the way across a
      // plan the venue had already arranged.
      const maxX = size.cols - table.width;
      const maxY = size.rows - table.height;

      table.pos_x = Math.max(0, Math.min(originX + dx, maxX));
      table.pos_y = Math.max(0, Math.min(originY + dy, maxY));

      el.style.left = `${table.pos_x * GRID}px`;
      el.style.top = `${table.pos_y * GRID}px`;
    };

    const onUp = () => {
      el.classList.remove('dragging');
      el.removeEventListener('pointermove', onMove);
      el.removeEventListener('pointerup', onUp);
      if (table.pos_x !== originX || table.pos_y !== originY) markDirty(true);
    };

    el.addEventListener('pointermove', onMove);
    el.addEventListener('pointerup', onUp);
  });
}

function drawSelection() {
  document.querySelectorAll('.tbl').forEach((el) =>
    el.classList.toggle('selected', Number(el.dataset.table) === selected)
  );
}

/**
 * The shapes a room is actually the shape of.
 *
 * Offered as a handful of presets rather than a polygon editor, because the
 * shape of a room is a fact somebody already knows when they sit down to draw
 * it — and clicking corners onto a grid to describe a rectangle with a bite out
 * of it is slower and worse than saying "L, twelve by ten, cut six by five".
 *
 * Each preset is a function of the room's size and the size of the cut, so the
 * same four entries cover every L a venue will ever have. Anything genuinely
 * odd — a bay window, a curved bar — falls through to the points box, which
 * takes the polygon directly.
 *
 * Walked clockwise from the top left in every case, because the fill rule and
 * the till's renderer both assume one winding.
 */
const ROOM_SHAPES = {
  rect: {
    label: 'Rectangle',
    points: (w, h) => [[0, 0], [w, 0], [w, h], [0, h]],
  },
  l: {
    label: 'L — corner cut from the bottom right',
    points: (w, h, cw, ch) => [
      [0, 0], [w, 0], [w, h - ch], [w - cw, h - ch], [w - cw, h], [0, h],
    ],
  },
  l_flipped: {
    label: 'L — corner cut from the bottom left',
    points: (w, h, cw, ch) => [
      [0, 0], [w, 0], [w, h], [cw, h], [cw, h - ch], [0, h - ch],
    ],
  },
  t: {
    label: 'T — narrower at the bottom',
    points: (w, h, cw, ch) => [
      [0, 0], [w, 0], [w, h - ch], [w - cw, h - ch], [w - cw, h],
      [cw, h], [cw, h - ch], [0, h - ch],
    ],
  },
  u: {
    label: 'U — a gap up the middle',
    points: (w, h, cw, ch) => [
      [0, 0], [w, 0], [w, h], [w - cw, h], [w - cw, ch],
      [cw, ch], [cw, h], [0, h],
    ],
  },
};

/** Which preset a stored outline came from, so reopening the panel is not a
    blank form. Falls back to the points box for anything hand-edited. */
function shapeOf(room) {
  const outline = roomOutline(room);
  if (!outline) return 'rect';
  const w = room.cols || ROOM_COLS;
  const h = room.rows || ROOM_ROWS;
  for (const [key, shape] of Object.entries(ROOM_SHAPES)) {
    for (let cw = 1; cw < w; cw++) {
      for (let ch = 1; ch < h; ch++) {
        const made = shape.points(w, h, cw, ch);
        if (JSON.stringify(made) === JSON.stringify(outline)) {
          return key + ':' + cw + ':' + ch;
        }
      }
    }
  }
  return 'custom';
}

function editRoomShape() {
  const room = floor.find((r) => r.id === activeRoom);
  if (!room) return;

  const current = shapeOf(room);
  const [kind, curCw, curCh] = current.split(':');
  const w = room.cols || ROOM_COLS;
  const h = room.rows || ROOM_ROWS;

  showPanel('Room shape — ' + room.name, `
    <div class="grid-2">
      <label>Room name<input id="shape-name" value="${esc(room.name || '')}"></label>
      <label>Shape
        <select id="shape-kind">
          ${Object.entries(ROOM_SHAPES).map(([k, v]) =>
            `<option value="${k}" ${k === kind ? 'selected' : ''}>${esc(v.label)}</option>`
          ).join('')}
          <option value="custom" ${kind === 'custom' ? 'selected' : ''}>
            Custom — give me the corners
          </option>
        </select>
      </label>
      <label>Width (grid squares)<input id="shape-w" type="number" min="4" max="60" value="${w}"></label>
      <label>Depth (grid squares)<input id="shape-h" type="number" min="4" max="60" value="${h}"></label>
      <label>Cut across<input id="shape-cw" type="number" min="1" max="59" value="${curCw || Math.round(w / 2)}"></label>
      <label>Cut back<input id="shape-ch" type="number" min="1" max="59" value="${curCh || Math.round(h / 2)}"></label>
      <label>The floor
        <input id="shape-fill" type="color" value="${esc(room.floor_colour || '#F4F5F1')}">
        <span class="muted small">The carpet, behind the tables.</span>
      </label>
      <label>The walls
        <input id="shape-line" type="color" value="${esc(room.wall_colour || '#8A8F98')}">
        <span class="muted small">The line drawn round it.</span>
      </label>
    </div>
    <label class="check">
      <input type="checkbox" id="shape-plain" ${room.floor_colour ? '' : 'checked'}>
      <span>Use the theme's own colours instead</span>
    </label>

    <label id="shape-points-wrap" ${kind === 'custom' ? '' : 'hidden'}>
      Corners, as x,y pairs — one per line, walked round the room
      <textarea id="shape-points" rows="6"
        style="font-family:ui-monospace,Consolas,monospace">${
          esc((roomOutline(room) || []).map((p) => p.join(',')).join('\n'))
        }</textarea>
    </label>

    <p class="hint">Preview</p>
    <div id="shape-preview" style="margin-bottom:10px"></div>

    <div class="row" style="gap:8px">
      <button class="btn primary" id="shape-save" type="button">Save the room</button>
      <button class="btn danger" id="shape-del" type="button">Delete this room</button>
    </div>
  `);

  const readPoints = () => {
    const kind = $('shape-kind').value;
    const w = Math.max(4, Number($('shape-w').value) || ROOM_COLS);
    const h = Math.max(4, Number($('shape-h').value) || ROOM_ROWS);
    if (kind === 'rect') return { w, h, points: null };
    if (kind === 'custom') {
      const points = $('shape-points').value
        .split(/[\n;]+/)
        .map((line) => line.split(',').map((n) => Number(n.trim())))
        .filter((p) => p.length === 2 && p.every(Number.isFinite));
      return { w, h, points: points.length >= 3 ? points : null };
    }
    // Clamped so a cut can never be the whole room, which would leave a
    // polygon with no area and a designer with nothing to drop tables onto.
    const cw = Math.min(w - 1, Math.max(1, Number($('shape-cw').value) || 1));
    const ch = Math.min(h - 1, Math.max(1, Number($('shape-ch').value) || 1));
    return { w, h, points: ROOM_SHAPES[kind].points(w, h, cw, ch) };
  };

  const preview = () => {
    const { w, h, points } = readPoints();
    const scale = Math.min(320 / w, 200 / h);
    const shape = points || [[0, 0], [w, 0], [w, h], [0, h]];
    $('shape-preview').innerHTML = `
      <svg width="${w * scale}" height="${h * scale}"
           style="border:1px solid var(--line);border-radius:6px;background:var(--bg)">
        <polygon points="${shape.map(([x, y]) => `${x * scale},${y * scale}`).join(' ')}"
                 fill="rgba(165,199,21,.18)" stroke="#A5C715" stroke-width="2"
                 stroke-linejoin="round" />
      </svg>`;
    $('shape-points-wrap').hidden = $('shape-kind').value !== 'custom';
  };

  ['shape-kind', 'shape-w', 'shape-h', 'shape-cw', 'shape-ch', 'shape-points'].forEach((id) => {
    const el = $(id);
    if (el) el.addEventListener('input', preview);
  });
  preview();

  $('shape-save').onclick = async () => {
    const { w, h, points } = readPoints();
    try {
      await api('/floor/rooms/' + room.id, {
        method: 'PUT',
        body: JSON.stringify({
          name: $('shape-name').value.trim() || room.name,
          cols: w,
          rows: h,
          outline: points,
          // Empty means "no colour of its own", which the server stores as
          // null and the designer reads as the theme's — a real choice, and one
          // a venue makes by ticking the box rather than by hunting for the
          // grey it started with.
          floor_colour: $('shape-plain').checked ? '' : $('shape-fill').value,
          wall_colour: $('shape-plain').checked ? '' : $('shape-line').value,
        }),
      });
      $('modal-root').innerHTML = '';
      await loadFloor();
    } catch (e) {
      toast(e.message, 'error');
    }
  };

  $('shape-del').onclick = async () => {
    const count = room.tables.length;
    if (!await confirmDialog(
      count
        ? `Delete "${room.name}" and its ${count} table${count === 1 ? '' : 's'}?`
        : `Delete "${room.name}"?`
    )) return;
    try {
      await api('/floor/rooms/' + room.id, { method: 'DELETE' });
      $('modal-root').innerHTML = '';
      activeRoom = null;
      await loadFloor();
    } catch (e) {
      toast(e.message, 'error');
    }
  };
}

function showInspector() {
  const body = $('inspector-body');
  const room = floor.find((r) => r.id === activeRoom);
  const table = room?.tables.find((t) => t.id === selected);

  if (!table) {
    body.innerHTML = '<p class="muted small">Select a table to edit it.</p>';
    return;
  }

  body.innerHTML = `
    <label>Number<input id="i-num" type="number" value="${table.table_number}" disabled /></label>
    <label>Name a customer sees
      <input id="i-name" value="${esc(table.name || '')}"
             placeholder="Table ${table.table_number}" />
      <span class="muted small">
        Shown on the phone that scans this table's code. Must be different from
        every other table in the venue. Changing it does not change the code.
      </span>
    </label>
    <label>Label<input id="i-label" value="${esc(table.label || '')}" /></label>
    <label>Seats<input id="i-seats" type="number" value="${table.seats}" /></label>
    <div class="row">
      <label>Width<input id="i-w" type="number" min="1" max="8" value="${table.width}" /></label>
      <label>Height<input id="i-h" type="number" min="1" max="8" value="${table.height}" /></label>
    </div>
    <label>Shape
      <select id="i-shape">
        <option value="rect" ${table.shape === 'rect' ? 'selected' : ''}>Rectangle</option>
        <option value="circle" ${table.shape === 'circle' ? 'selected' : ''}>Circle</option>
      </select>
    </label>
    <label>Colour
      <span class="i-colour">
        <input id="i-colour" type="color" value="${esc(table.colour || '#A5C715')}" />
        <button type="button" class="btn small ghost" id="i-colour-clear"
                ${table.colour ? '' : 'hidden'}>Use the default</button>
      </span>
      <span class="muted small">
        For the tables worth picking out — the window seats, the booths.
      </span>
    </label>

    <div class="i-code">
      <b>Its code</b>
      <p class="muted small">
        Minted when the table was added and never changed since, so a card
        printed today keeps working through every rename and every move. Print
        the set under <b>Table codes</b>.
      </p>
      <label class="check">
        <input type="checkbox" id="i-qr" ${table.qr_enabled ? 'checked' : ''}>
        <span>Phones can order from this table</span>
      </label>
    </div>

    <button class="btn danger small" id="i-del" style="margin-top:16px">Delete table</button>`;

  const apply = () => {
    table.name = $('i-name').value.trim() || null;
    table.label = $('i-label').value || null;
    table.seats = Number($('i-seats').value) || 4;
    table.width = Math.max(1, Number($('i-w').value) || 2);
    table.height = Math.max(1, Number($('i-h').value) || 2);
    table.shape = $('i-shape').value;
    table.qr_enabled = $('i-qr').checked ? 1 : 0;
    markDirty(true);
    drawRoom();
    drawSelection();
  };

  ['i-name', 'i-label', 'i-seats', 'i-w', 'i-h', 'i-shape', 'i-qr'].forEach((id) =>
    $(id).addEventListener('change', apply)
  );

  // The colour is live: picking one and having to guess until Save is picking
  // blind, and the whole point of a colour is what it looks like on the plan.
  $('i-colour').addEventListener('input', () => {
    table.colour = $('i-colour').value.toUpperCase();
    $('i-colour-clear').hidden = false;
    markDirty(true);
    drawRoom();
    drawSelection();
  });
  $('i-colour-clear').onclick = () => {
    table.colour = null;
    markDirty(true);
    drawRoom();
    drawSelection();
  };

  $('i-del').onclick = async () => {
    if (!await confirmDialog(`Delete table ${table.table_number}?`)) return;
    await api(`/floor/tables/${table.id}`, { method: 'DELETE' });
    selected = null;
    loadFloor();
  };
}

/** Push the whole room in one request, so the tills never see a partial plan. */
async function saveFloor() {
  const room = floor.find((r) => r.id === activeRoom);
  if (!room) return;

  await api('/floor/tables', {
    method: 'PUT',
    body: JSON.stringify({ tables: room.tables }),
  });
  markDirty(false);
}

// ---- Modal ----------------------------------------------------------------

/**
 * Whether a checkbox in a `modal()` form was ticked.
 *
 * Not `!!value`, and this is not a nicety. The checkbox field submits a hidden
 * input carrying the *string* "0" when it is clear (see fieldHtml), and "0" is
 * truthy in JavaScript — so `!!data.whatever` is true whether the box was
 * ticked or not, and every one of these was reading as ticked.
 *
 * It was found through "creating a new page still copies the page", which is
 * the harmless end of it. The dangerous end was "Replace the existing catalogue
 * first" on the starter-template dialog, which wiped a venue's catalogue
 * whether or not anybody asked it to.
 */
const ticked = (value) => Number(value) === 1;

function fieldHtml(f) {
  if (f.type === 'gp') return '<div class="gp-calc" data-gp-panel></div>';
  if (f.type === 'children') return '<div class="child-products" data-children-field></div><input type="hidden" name="_children" value="">';
  if (f.type === 'color') {
    // Paired with a text box: a colour picker alone hides the hex value, and
    // a venue matching a brand colour needs to read and paste it.
    // And a row of the brand's colours to tap (owner, 2026-12-11: "proper
    // colour picker"); the chosen one is ringed.
    const now = String(f.value || '#5e35b1').toLowerCase();
    return `<span class="colour-field">
      <input type="color" class="colour-swatch" value="${esc(now)}" aria-label="Pick a colour"
             oninput="this.nextElementSibling.value = this.value; colourMark(this)" />
      <input type="text" name="${f.name}" value="${esc(now)}" maxlength="7" spellcheck="false" autocapitalize="off"
             oninput="if (/^#[0-9a-f]{6}$/i.test(this.value)) { this.previousElementSibling.value = this.value; colourMark(this); }" />
    </span>
    <span class="colour-chips" role="group" aria-label="Colours">${COLOUR_CHOICES.map((c) =>
      `<button type="button" class="colour-chip${c === now ? ' on' : ''}" data-colour="${c}" style="--c:${c}" aria-label="${c}"></button>`).join('')}</span>`;
  }
  if (f.type === 'select') {
    // Options are either plain strings or {value,label} pairs — the commerce
    // editors need labels that read differently from the stored value. An
    // option with a `group` sits under an <optgroup> of that name, in the
    // order the groups first appear: the report picker has thirty-eight
    // entries and a flat list of them is a list nobody can find anything in.
    const option = (o) => {
      const value = typeof o === 'object' ? o.value : o;
      const label = typeof o === 'object' ? o.label : o;
      return `<option value="${esc(value)}"${
        String(value) === String(f.value) ? ' selected' : ''
      }>${esc(label)}</option>`;
    };
    const grouped = f.options.some((o) => typeof o === 'object' && o.group);
    if (!grouped) return `<select name="${f.name}">${f.options.map(option).join('')}</select>`;
    const groups = new Map();
    for (const o of f.options) {
      const g = (typeof o === 'object' && o.group) || '';
      if (!groups.has(g)) groups.set(g, []);
      groups.get(g).push(o);
    }
    return `<select name="${f.name}">${[...groups.entries()]
      .map(([g, list]) =>
        g ? `<optgroup label="${esc(g)}">${list.map(option).join('')}</optgroup>` : list.map(option).join('')
      )
      .join('')}</select>`;
  }
  if (f.type === 'checkbox') {
    // A hidden input carries the value so an unchecked box submits 0 rather
    // than dropping out of the form entirely. It starts at the box's own state:
    // it used to start at 0 whatever the box showed, so a box that was already
    // ticked and left alone saved as OFF -- "Show on the customer receipt" was
    // lost every time somebody edited only the price (2026-10-08, Pontardawe).
    // The submit handler re-reads every box as well, see syncCheckFields.
    const on = Number(f.value) ? 1 : 0;
    return `<span class="check-field">
      <input type="hidden" name="${f.name}" value="${on}" />
      <input type="checkbox" value="1" ${on ? 'checked' : ''}
             onchange="this.previousElementSibling.value = this.checked ? 1 : 0" />
    </span>`;
  }
  if (f.type === 'image') {
    return imagePicker(f.name, f.value, {
      crop: f.crop || 'square',
      endpoint: f.endpoint || '/api/product-image',
    });
  }
  if (f.type === 'modifiers') {
    // An ordered list, not a set of tick boxes, because the order is the
    // meaning: a bar asks "single or double" before it asks "which mixer", and
    // a product that asks them the other way round is wrong in a way no amount
    // of correct membership fixes.
    //
    // The chosen list carries one hidden input per group, written in list
    // order. That is what the form submits, so the order on screen and the
    // order stored are the same thing rather than two things kept in step.
    const chosen = Array.isArray(f.value) ? f.value : [];
    const byId = new Map(f.options.map((o) => [String(o.id), o]));
    const rowFor = (id) => {
      const g = byId.get(String(id));
      if (!g) return '';
      const rule = Number(g.max_select) === 1
        ? 'pick one'
        : Number(g.max_select) === 0
        ? `pick ${g.min_select || 0}+`
        : `pick ${g.min_select || 0}–${g.max_select}`;
      return `<li class="mod-row" data-mod-id="${g.id}">
        <input type="hidden" name="${f.name}" value="${g.id}" />
        <span class="mod-text"><span class="mod-name">${esc(g.name)}</span>
        <span class="muted small mod-rule">${esc(rule)}${Number(g.min_select) ? '' : ', skippable'}</span></span>
        <span class="mod-keys">
          <button type="button" class="btn small ghost mod-key" data-mod-up aria-label="Ask earlier" title="Ask earlier"><svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M12 19V5 M6 11l6-6 6 6"/></svg></button>
          <button type="button" class="btn small ghost mod-key" data-mod-down aria-label="Ask later" title="Ask later"><svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M12 5v14 M6 13l6 6 6-6"/></svg></button>
          <button type="button" class="btn small ghost mod-key mod-del" data-mod-remove aria-label="Remove this question" title="Remove"><svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3"/></svg></button>
        </span>
      </li>`;
    };
    // An empty marker that is always sent, so a product whose last question
    // was removed saves as "no questions" rather than "not touched" (Nicky,
    // 2026-11-16: "I need to be able to delete a modifier off the product").
    return `<div class="mod-field" data-mod-field>
      <input type="hidden" name="${f.name}" value="" />
      <ol class="mod-list">${chosen.map(rowFor).join('')}</ol>
      <div class="mod-add">
        <select data-mod-pick>
          <option value="">Add a question…</option>
          ${f.options
            .map((o) => `<option value="${o.id}">${esc(o.name)}</option>`)
            .join('')}
        </select>
        <button type="button" class="btn small" data-mod-add>Add</button>
      </div>
      ${f.options.length
        ? ''
        : '<p class="muted small">No modifier groups yet — make one under Programming › Modifiers.</p>'}
      <template data-mod-template>${f.options.map((o) => rowFor(o.id)).join('')}</template>
    </div>`;
  }
  if (f.type === 'days') {
    // The seven days as one row of chips, on or off; the value is "1111100".
    const mask = /^[01]{7}$/.test(f.value || '') ? f.value : '1111111';
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return `<div class="day-chips" data-days>
      <input type="hidden" name="${esc(f.name)}" value="${mask}" />
      ${names.map((n, i) => `<button type="button" data-day="${i}" aria-pressed="${mask[i] === '1'}">${n}</button>`).join('')}
    </div>`;
  }
  if (f.type === 'products') {
    // Pick products by searching for them.
    //
    // "Instead of using PLU numbers can this be set to select products from a
    // drop down list with a search function." Not a <select>, deliberately: a
    // venue has several hundred products and the answer is a *set* of them, so
    // a multiple-select would be a scrolling box in which the operator has to
    // hold ctrl to keep what they already chose. A search box over a filtered
    // list of tick boxes is the control people actually mean when they say
    // "drop down with a search".
    //
    // The value is carried by one hidden input per chosen PLU, exactly as the
    // modifier picker does, so the form submits the list without anything
    // having to be kept in step with the DOM. Everything the search does is
    // hide and show rows; nothing about the value moves when a filter changes,
    // which is what stops a search wiping the choices made before it.
    const chosen = new Set([].concat(f.value || []).map(String));
    const all = f.options || [];
    return `<div class="pp-field" data-product-field data-name="${esc(f.name)}">
      <input type="search" class="pp-search" data-pp-search
             placeholder="Search by name or PLU" autocomplete="off" />
      <div class="pp-chosen" data-pp-chosen>
        ${[...chosen].map((plu) => {
          const p = all.find((o) => String(o.pluid) === plu);
          return `<span class="pp-chip" data-pp-chip="${esc(plu)}">
            <input type="hidden" name="${esc(f.name)}" value="${esc(plu)}" />
            ${esc(p ? p.product_name : `PLU ${plu}`)}
            <button type="button" class="pp-x" data-pp-remove="${esc(plu)}"
                    aria-label="Remove">✕</button>
          </span>`;
        }).join('')}
      </div>
      <p class="pp-empty muted small"${chosen.size ? ' hidden' : ''}>
        Nothing chosen yet — this deal will never fire on the till.
      </p>
      <ul class="pp-list" data-pp-list>
        ${all.map((p) => `<li class="pp-row" data-pp-plu="${esc(String(p.pluid))}"
              data-pp-hay="${esc(`${p.product_name || ''} ${p.pluid}`.toLowerCase())}"
              ${chosen.has(String(p.pluid)) ? 'data-pp-on' : ''}>
          <label>
            <input type="checkbox" ${chosen.has(String(p.pluid)) ? 'checked' : ''} />
            <span class="pp-name">${esc(p.product_name || `PLU ${p.pluid}`)}</span>
            <span class="pp-meta muted small">${esc(String(p.pluid))}${
              p.department_name ? ` · ${esc(p.department_name)}` : ''
            }</span>
          </label>
        </li>`).join('')}
      </ul>
      ${all.length ? '' : '<p class="muted small">No products in the catalogue yet.</p>'}
    </div>`;
  }
  if (f.type === 'allergens') {
    // The statutory fourteen, ticked.
    //
    // THE HIDDEN SENTINEL IS THE WHOLE TRICK, so it is worth explaining. The
    // modal collects repeated names with FormData.getAll, and a set of tick
    // boxes with none ticked submits *nothing at all* — the key is simply
    // absent. Every other field here treats absent as "the caller did not
    // mention it, leave it alone", which is exactly the guard that stops an
    // import wiping a venue's allergens.
    //
    // But "none of the fourteen" is a real answer and has to be storable, and
    // it looks identical to "not mentioned" over the wire. So the field always
    // submits one marker value; crudPayload strips it and hands the server a
    // real array, empty or not. Absent still means untouched; present-and-empty
    // means somebody looked and said none.
    //
    // See src/allergens.js — the NULL / [] distinction is the point of it.
    const chosen = new Set(
      Array.isArray(f.value)
        ? f.value.map(String)
        : (() => {
            try {
              const parsed = JSON.parse(f.value || 'null');
              return Array.isArray(parsed) ? parsed.map(String) : [];
            } catch {
              return [];
            }
          })()
    );
    const list = Array.isArray(f.options) ? f.options : [];
    if (!list.length) {
      return '<p class="muted small">Allergen list unavailable — reload the page.</p>';
    }
    return `<div class="allergen-field${f.tiles ? ' tick-tiles' : ''}">
      <input type="hidden" name="${f.name}" value="__answered__" />
      ${list
        .map(
          (a) => `<label class="check allergen-tick">
            <input type="checkbox" name="${f.name}" value="${esc(a.code)}"
                   ${chosen.has(a.code) ? 'checked' : ''} />
            <span>${esc(a.label)}</span>
          </label>`
        )
        .join('')}
    </div>`;
  }
  if (f.type === 'richtext') {
    // The Information step (2026-10-01): formatted text for the QR menu and
    // the kiosk. Stored as a little HTML, cleaned on the server to a short
    // list of tags (src/product_info.js), so what is drawn here is already
    // safe to draw.
    const tools = [
      ['bold', '<b>B</b>', 'Bold'], ['italic', '<i>I</i>', 'Italic'],
      ['underline', '<u>U</u>', 'Underline'], ['strikeThrough', '<s>S</s>', 'Strike through'],
      ['insertUnorderedList', '•&nbsp;List', 'Bulleted list'],
      ['insertOrderedList', '1.&nbsp;List', 'Numbered list'],
      ['createLink', 'Link', 'Add a link'], ['removeFormat', 'Clear', 'Clear formatting'],
    ];
    return `<div class="rt-field">
      <div class="rt-tools" role="toolbar" aria-label="Formatting">${tools
        .map(([cmd, face, title]) => `<button type="button" data-rt="${cmd}" title="${title}" aria-label="${title}">${face}</button>`)
        .join('')}</div>
      <div class="rt-edit" contenteditable="true" role="textbox" aria-multiline="true"
           data-placeholder="${esc(f.placeholder || '')}">${f.value || ''}</div>
      <input type="hidden" name="${f.name}" value="${esc(f.value || '')}" />
    </div>`;
  }
  if (f.type === 'barcode') {
    return `<span class="barcode-field">
      <input name="${f.name}" value="${esc(f.value ?? '')}" inputmode="numeric" autocomplete="off" />
      <button type="button" class="btn small ghost" data-make-ean title="Make an in-store EAN-13 barcode">Generate</button>
    </span>`;
  }
  if (f.type === 'stations') {
    // Every station gets a box, including the ones this venue has not set up:
    // the back office does not know which printers are plugged into which
    // till, and a station hidden here would be a station no product could ever
    // be routed to. Several may be ticked — a dish the grill cooks and the
    // pass plates belongs on both.
    const on = new Set(
      String(f.value ?? '')
        .split(',')
        .map((s) => s.trim().toLowerCase())
        .filter(Boolean)
    );
    return `<div class="station-grid">
      ${f.options
        .map(
          (o) => `<label class="station${on.has(o.value) ? ' on' : ''}">
            <input type="checkbox" name="${f.name}" value="${esc(o.value)}"
                   ${on.has(o.value) ? 'checked' : ''}
                   onchange="this.closest('.station').classList.toggle('on', this.checked)" />
            <span>${esc(o.label)}</span>
          </label>`
        )
        .join('')}
    </div>`;
  }
  // `money` is a pounds amount entered as a decimal number.
  const htmlType = f.type === 'money' ? 'number' : (f.type || 'text');
  // The phone's own keypad for the kind of value (2026-12-10: decimal pad for
  // money, number pad for counts), and money shown in pence, "5.20" not "5.2".
  const step = f.type === 'money' ? ' step="0.01" min="0" inputmode="decimal"'
    : htmlType === 'number' ? ` inputmode="decimal"${f.step ? ` step="${esc(f.step)}"` : ''}${f.min != null ? ` min="${esc(f.min)}"` : ''}${f.max != null ? ` max="${esc(f.max)}"` : ''}`
    : htmlType === 'email' ? ' inputmode="email" autocapitalize="off"'
    : htmlType === 'tel' ? ' inputmode="tel"' : '';
  if (f.type === 'money' && f.value !== '' && f.value !== null && f.value !== undefined && Number.isFinite(Number(f.value))) {
    f = { ...f, value: Number(f.value).toFixed(2) };
  }
  const placeholder = f.placeholder
    ? ` placeholder="${esc(f.placeholder)}"`
    : '';
  // Readable but not editable, and selected as soon as it appears. For the one
  // case that needs it: a licence key is shown once, because only a hash of it
  // is kept, so the value has to be easy to copy and impossible to mangle.
  const readonly = f.readonly ? ' readonly onfocus="this.select()"' : '';
  return `<input name="${f.name}" type="${htmlType}"${step}${placeholder}${readonly} ${
    f.required ? 'required' : ''
  } value="${esc(String(f.value ?? ''))}" />`;
}

// ---------------------------------------------------------------------------
// Saying something, and asking something, without the browser's own dialogs
// ---------------------------------------------------------------------------
//
// WHY THESE EXIST
//
// iOS Safari adds a third button — "Suppress dialogs" — as soon as a page puts
// up two dialogs in a row. Once anybody presses it, every `alert`, `confirm`
// and `prompt` on that origin is dead for the rest of the browsing session:
// `alert` shows nothing, `confirm` returns false, `prompt` returns null. No
// error, nothing in the console, and it survives a reload.
//
// So on an iPad the Add table button silently did nothing, Delete silently did
// nothing, and every error message this application reports was swallowed. It
// was reported as "I cannot add any tables from my iPad", which is the only
// symptom a person can see.
//
// A dialog drawn in the page cannot be suppressed by the browser, works the
// same everywhere, and can say more than one line.

/**
 * A short message that appears, waits, and leaves. Never blocks.
 *
 * @param {string} message
 * @param {'ok'|'warn'|'error'} [kind]
 */
function toast(message, kind) {
  let host = document.getElementById('toast-host');
  if (!host) {
    host = document.createElement('div');
    host.id = 'toast-host';
    document.body.appendChild(host);
  }
  const el = document.createElement('div');
  el.className = 'toast toast-' + (kind || 'ok');
  el.setAttribute('role', kind === 'error' ? 'alert' : 'status');
  el.textContent = String(message == null ? '' : message);
  host.appendChild(el);
  // Next frame, so the browser has a start state to animate away from.
  requestAnimationFrame(() => el.classList.add('in'));

  // An error stays long enough to be read twice; an acknowledgement does not
  // need to be read at all.
  const life = kind === 'error' ? 6000 : 3200;
  const close = () => {
    el.classList.remove('in');
    el.addEventListener('transitionend', () => el.remove(), { once: true });
    // A transition that never runs — reduced motion, a backgrounded tab —
    // must not leave the message on screen for ever.
    setTimeout(() => el.remove(), 500);
  };
  const timer = setTimeout(close, life);
  el.addEventListener('click', () => { clearTimeout(timer); close(); });
  return el;
}

/**
 * Ask a yes/no question. Resolves true only if the person pressed the
 * confirming button.
 *
 * @returns {Promise<boolean>}
 */
function confirmDialog(message, { title, confirmLabel, danger } = {}) {
  return new Promise((resolve) => {
    const back = document.createElement('div');
    back.className = 'modal-back confirm-back';
    back.innerHTML = `
      <div class="modal confirm-modal" role="alertdialog" aria-modal="true">
        <h3>${esc(title || 'Are you sure?')}</h3>
        <p class="confirm-body">${esc(message)}</p>
        <div class="modal-actions">
          <button type="button" class="btn ghost" data-no>Cancel</button>
          <button type="button" class="btn ${danger ? 'danger' : 'primary'}" data-yes>
            ${esc(confirmLabel || 'Yes')}
          </button>
        </div>
      </div>`;
    document.body.appendChild(back);
    requestAnimationFrame(() => back.classList.add('in'));

    const done = (answer) => {
      back.classList.remove('in');
      setTimeout(() => back.remove(), 220);
      document.removeEventListener('keydown', onKey);
      resolve(answer);
    };
    const onKey = (e) => {
      if (e.key === 'Escape') done(false);
      if (e.key === 'Enter') done(true);
    };
    document.addEventListener('keydown', onKey);
    back.querySelector('[data-no]').onclick = () => done(false);
    back.querySelector('[data-yes]').onclick = () => done(true);
    // The backdrop is a Cancel, which is what every other dialog in this
    // application does and what a thumb expects.
    back.onclick = (e) => { if (e.target === back) done(false); };
    back.querySelector('[data-yes]').focus();
  });
}

/**
 * Ask for one line of text, in the page rather than with the browser's own
 * prompt(), for the same reason as confirmDialog. Resolves the trimmed text,
 * or null if the person cancelled.
 *
 * @returns {Promise<string|null>}
 */
function textDialog(message, { title, value = '', placeholder = '', confirmLabel, maxLength = 200, type = 'text' } = {}) {
  return new Promise((resolve) => {
    const back = document.createElement('div');
    back.className = 'modal-back confirm-back';
    back.innerHTML = `
      <div class="modal confirm-modal" role="dialog" aria-modal="true" aria-labelledby="text-dialog-title">
        <form class="text-dialog-form">
          <h3 id="text-dialog-title">${esc(title || 'Enter a value')}</h3>
          <label class="confirm-body">${esc(message)}
            <input type="${esc(type)}" maxlength="${Number(maxLength) || 200}" data-text
                   value="${esc(value)}" placeholder="${esc(placeholder)}" autocomplete="off" />
          </label>
          <div class="modal-actions">
            <button type="button" class="btn ghost" data-no>Cancel</button>
            <button type="submit" class="btn primary" data-yes>${esc(confirmLabel || 'OK')}</button>
          </div>
        </form>
      </div>`;
    document.body.appendChild(back);
    requestAnimationFrame(() => back.classList.add('in'));
    const input = back.querySelector('[data-text]');

    const done = (answer) => {
      back.classList.remove('in');
      setTimeout(() => back.remove(), 220);
      document.removeEventListener('keydown', onKey);
      resolve(answer);
    };
    const onKey = (e) => { if (e.key === 'Escape') done(null); };
    document.addEventListener('keydown', onKey);
    back.querySelector('form').onsubmit = (e) => {
      e.preventDefault();
      const text = input.value.trim();
      done(text || null);
    };
    back.querySelector('[data-no]').onclick = () => done(null);
    back.onclick = (e) => { if (e.target === back) done(null); };
    input.focus();
    input.select();
  });
}

// Crop-frame shapes, matched to how each picture actually renders on the
// till: a department's category button is a square (_CategoryThumb in
// vesopa_epos/lib/ui/sale_page.dart), a product's sale-grid tile gives the
// picture a wide 16:9-ish band under the name instead (_image(), same file).
// Both use BoxFit.cover on the till, so a mismatched crop shape just gets
// re-cropped unpredictably there — this is what keeps the two in sync.
const CROP_SHAPES = {
  square: { OUT_W: 512, OUT_H: 512, VIEW_W: 320, VIEW_H: 320 },
  landscape: { OUT_W: 512, OUT_H: 288, VIEW_W: 320, VIEW_H: 180 },
};

/**
 * The two reference scales for fitting a picture into a crop frame, and the
 * floor the zoom slider is allowed to reach.
 *
 *   cover   — the shortest side fills the frame; the long side is cropped off.
 *   contain — the longest side fits inside it, so the whole picture is visible
 *             with clear space around it.
 *
 * `minZoom` is contain expressed as a multiple of cover, because that is what
 * the slider speaks in. It is always <= 1, and exactly 1 for a picture already
 * the frame's shape — there is nothing to zoom out to.
 *
 * At module scope rather than inside openCropper so it can be tested without a
 * canvas: everything below this line is DOM, and everything in here is
 * arithmetic. See test/backoffice-cropper.test.js.
 */
function cropGeometry(imgW, imgH, viewW, viewH) {
  const cover = Math.max(viewW / imgW, viewH / imgH);
  const contain = Math.min(viewW / imgW, viewH / imgH);
  return { cover, contain, minZoom: Math.min(1, contain / cover) };
}

/**
 * Where the drawn picture sits along one axis.
 *
 * Pinned to the frame while it still covers it, centred once it no longer does.
 * The second half is what zooming out needs: a gap is a legitimate thing to ask
 * for now, and a fitted picture shoved into a corner by the old "never show a
 * gap" rule looks like a bug rather than a choice.
 */
function clampCropOffset(drawn, view, off) {
  if (drawn <= view) return (view - drawn) / 2;
  return Math.min(0, Math.max(view - drawn, off));
}

/**
 * The picture's size once it has been turned a number of quarter turns.
 *
 * A quarter or three-quarter turn swaps the sides, and everything downstream
 * (cover, contain, where it may sit) is worked out on the turned picture, so
 * the frame never has to know a picture was rotated at all.
 */
function cropRotatedSize(w, h, turns) {
  return ((turns % 4) + 4) % 2 ? { w: h, h: w } : { w, h };
}

/**
 * Where a drawn edge moves to when the picture is scaled by `ratio` about a
 * fixed point, along one axis.
 *
 * Used for every kind of zoom — the slider and Fit/Fill about the middle of
 * the frame, the mouse wheel about the pointer, a pinch about the point
 * between the two fingers — so the bit of the picture under the fingers stays
 * under the fingers instead of sliding away as it grows.
 */
function cropZoomAt(off, focus, ratio) {
  return focus - (focus - off) * ratio;
}

/**
 * Where a point of the picture ends up after a quarter turn, as fractions of
 * the turned picture's width and height (0 to 1).
 *
 * `dir` is +1 for clockwise and -1 for anticlockwise. Rotating keeps whatever
 * was in the middle of the frame in the middle, rather than throwing the
 * framing away and starting again.
 */
function cropRotatePoint(u, v, dir) {
  return dir > 0 ? { u: 1 - v, v: u } : { u: v, v: 1 - u };
}

/**
 * What a key does in the picture editor, or null for a key it leaves alone.
 *
 * Arrows move the picture (further with Shift), + and - zoom, R turns it
 * clockwise and Shift+R anticlockwise, 0 puts everything back. Kept apart from
 * the editor so the mapping can be tested without a browser.
 */
function cropKeyAction(key, shift) {
  const step = shift ? 40 : 10;
  if (key === 'ArrowLeft') return { pan: [step, 0] };
  if (key === 'ArrowRight') return { pan: [-step, 0] };
  if (key === 'ArrowUp') return { pan: [0, step] };
  if (key === 'ArrowDown') return { pan: [0, -step] };
  if (key === '+' || key === '=') return { zoom: 1.1 };
  if (key === '-' || key === '_') return { zoom: 1 / 1.1 };
  if (key === 'r') return { rotate: 1 };
  if (key === 'R') return { rotate: shift ? -1 : 1 };
  if (key === '0') return { reset: true };
  return null;
}

/**
 * How much one wheel event zooms by, as a ratio.
 *
 * A trackpad pinch arrives as a wheel event with ctrlKey set and small deltas;
 * a mouse wheel arrives in larger steps, sometimes counted in lines rather than
 * pixels. Both are turned into the same smooth exponential scale, so a notch of
 * the wheel and a little pinch feel alike and zooming in then out by the same
 * amount comes back to where it started.
 */
function cropWheelFactor(deltaY, deltaMode, ctrlKey) {
  const px = deltaMode === 1 ? deltaY * 16 : deltaMode === 2 ? deltaY * 400 : deltaY;
  const clamped = Math.max(-120, Math.min(120, px));
  return Math.exp(-clamped * (ctrlKey ? 0.01 : 0.0015));
}

/**
 * Draw the picture, turned and scaled, with its turned box's top-left corner
 * at (offX, offY) in frame units, onto a context whose units are `k` pixels.
 * The editor's screen and the exported file both use this, so what is framed
 * on screen and what uploads cannot drift apart.
 */
function drawCropped(ctx, img, turns, scale, offX, offY, k) {
  const { w, h } = cropRotatedSize(img.width, img.height, turns);
  ctx.setTransform(k, 0, 0, k, 0, 0);
  ctx.translate(offX + (w * scale) / 2, offY + (h * scale) / 2);
  ctx.rotate((turns * Math.PI) / 2);
  ctx.imageSmoothingEnabled = true;
  ctx.imageSmoothingQuality = 'high';
  ctx.drawImage(img, (-img.width * scale) / 2, (-img.height * scale) / 2, img.width * scale, img.height * scale);
  ctx.setTransform(1, 0, 0, 1, 0, 0);
}

/**
 * Edit a chosen picture before it is uploaded: see it first, then move, zoom,
 * turn and frame it (owner, 2026-12-11: "preview before showing zoom, pinch,
 * rotate, crop or other options possible for the image").
 *
 * Returns a Promise that resolves with a PNG Blob sized per `shape` (see
 * CROP_SHAPES), or rejects if the manager cancels ('cancelled') or the file is
 * not a picture the browser can draw ('Bad image'). Hand-rolled on a <canvas>
 * rather than pulling in a cropper library, to keep the back office a
 * dependency-free set of static files.
 *
 * The editor opens with the picture already framed the way it would be saved,
 * so the first thing seen is a preview; the tools sit underneath it. Drag to
 * move; pinch with two fingers, scroll or use the slider to zoom; turn it a
 * quarter at a time; Fit shows the whole picture, Fill fills the frame. All of
 * it is worked in "frame units" (VIEW_W by VIEW_H), whatever size the frame is
 * drawn on screen, and on Done the same drawing is made again at the output
 * size, turn included, so what was framed is exactly what uploads.
 */
function openCropper(file, shape = 'square') {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => start();
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('Bad image')); };
    img.src = url;

    const { OUT_W, OUT_H, VIEW_W, VIEW_H } = CROP_SHAPES[shape] || CROP_SHAPES.square;
    const MAX_ZOOM = 4;
    const calm = () => !!(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches);
    const touchFirst = !!(window.matchMedia && matchMedia('(pointer: coarse)').matches);

    function start() {
      const root = $('cropper-root');
      const opener = document.activeElement;
      const tool = (id, icon, text, title) =>
        `<button type="button" class="btn ghost small crop-tool" id="${id}" title="${esc(title)}" aria-label="${esc(title)}">${icon}<span>${esc(text)}</span></button>`;
      root.innerHTML = `
        <div class="modal-back crop-back">
          <div class="modal cropper" role="dialog" aria-modal="true" aria-labelledby="crop-title" aria-describedby="crop-help">
            <h3 id="crop-title">Edit picture</h3>
            <div class="crop-stage" id="crop-stage" tabindex="0" role="application" data-shape="${esc(shape)}"
                 aria-roledescription="picture framer"
                 aria-label="Picture in its frame. Arrow keys move it, plus and minus zoom, R rotates."
                 style="--crop-w:${VIEW_W};--crop-h:${VIEW_H}">
              <canvas id="crop-canvas" width="${VIEW_W}" height="${VIEW_H}" aria-hidden="true"></canvas>
              <div class="crop-frame" aria-hidden="true"><i></i><i></i><i></i><i></i></div>
            </div>
            <p class="crop-help muted small" id="crop-help">${touchFirst
              ? 'Drag to move, pinch to zoom. The frame is what is saved.'
              : 'Drag to move, scroll or pinch to zoom. The frame is what is saved.'}</p>
            <div class="crop-zoom">
              <button type="button" class="btn ghost small crop-icon" id="crop-zoom-out" aria-label="Zoom out" title="Zoom out (−)">${IMG_ICONS.zoomOut}</button>
              <input type="range" id="crop-zoom" min="1" max="${MAX_ZOOM}" step="0.01" value="1" aria-label="Zoom" />
              <button type="button" class="btn ghost small crop-icon" id="crop-zoom-in" aria-label="Zoom in" title="Zoom in (+)">${IMG_ICONS.zoomIn}</button>
            </div>
            <div class="crop-tools" role="toolbar" aria-label="Picture tools">
              ${tool('crop-rot-l', IMG_ICONS.rotL, 'Left', 'Rotate left 90°')}
              ${tool('crop-rot-r', IMG_ICONS.rotR, 'Right', 'Rotate right 90° (R)')}
              ${tool('crop-fit', IMG_ICONS.fit, 'Fit', 'Fit the whole picture in the frame')}
              ${tool('crop-fill', IMG_ICONS.fill, 'Fill', 'Fill the frame')}
              ${tool('crop-reset', IMG_ICONS.reset, 'Reset', 'Reset: undo every change (0)')}
            </div>
            <div class="modal-actions crop-actions">
              <button type="button" class="btn ghost" id="crop-cancel" data-no>Cancel</button>
              <button type="button" class="btn primary" id="crop-save">Done</button>
            </div>
          </div>
        </div>`;

      const back = root.querySelector('.crop-back');
      const modal = root.querySelector('.cropper');
      const stage = $('crop-stage');
      const canvas = $('crop-canvas');
      const ctx = canvas.getContext('2d');
      const zoomEl = $('crop-zoom');

      // Two reference scales, and the difference between them is the whole of
      // the zoom control (see cropGeometry):
      //   cover   — the shortest side fills the frame; where it starts, because
      //             it is what a till tile wants most of the time.
      //   contain — the longest side fits, so the whole picture shows with
      //             clear space around it. The slider's floor.
      // Both are worked on the picture as turned, and again after each turn.
      let turns = 0;
      let geo;
      let zoom = 1;
      let offX = 0;
      let offY = 0;
      const size = () => cropRotatedSize(img.width, img.height, turns);
      const scale = () => geo.cover * zoom;
      const drawnW = () => size().w * scale();
      const drawnH = () => size().h * scale();

      function measure() {
        const { w, h } = size();
        geo = cropGeometry(w, h, VIEW_W, VIEW_H);
        zoomEl.min = geo.minZoom.toFixed(4);
      }
      function centre() {
        offX = (VIEW_W - drawnW()) / 2;
        offY = (VIEW_H - drawnH()) / 2;
      }

      // The canvas is drawn at the size it is shown, times the screen's pixel
      // density, so a picture on a phone is sharp rather than a stretched
      // 320px bitmap. Its sums stay in frame units throughout.
      let px = 1;
      function fitCanvas() {
        const shown = stage.getBoundingClientRect().width || VIEW_W;
        px = (shown / VIEW_W) * (window.devicePixelRatio || 1);
        const w = Math.round(VIEW_W * px);
        const h = Math.round(VIEW_H * px);
        if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
      }

      let queued = false;
      function paint() {
        queued = false;
        // Pinned to the frame while the picture covers it, centred once it no
        // longer does (see clampCropOffset).
        offX = clampCropOffset(drawnW(), VIEW_W, offX);
        offY = clampCropOffset(drawnH(), VIEW_H, offY);
        ctx.setTransform(1, 0, 0, 1, 0, 0);
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        drawCropped(ctx, img, turns, scale(), offX, offY, px);
        zoomEl.value = zoom;
        zoomEl.setAttribute('aria-valuetext', `${Math.round(zoom * 100)}%`);
      }
      // A pinch or a wheel can fire far faster than the screen redraws; one
      // paint per frame is all that can be seen anyway.
      const draw = () => { if (!queued) { queued = true; requestAnimationFrame(paint); } };

      /** Zoom to `next`, keeping the point (fx, fy) of the frame still. */
      function zoomAt(next, fx = VIEW_W / 2, fy = VIEW_H / 2) {
        const wanted = Math.min(MAX_ZOOM, Math.max(geo.minZoom, next));
        const ratio = wanted / zoom;
        offX = cropZoomAt(offX, fx, ratio);
        offY = cropZoomAt(offY, fy, ratio);
        zoom = wanted;
        draw();
      }

      // Fit, Fill, Reset and the zoom buttons glide rather than jump, so the
      // eye can follow what changed; not for anybody who has asked their
      // device for less motion.
      let glide = 0;
      function zoomSmooth(target) {
        cancelAnimationFrame(glide);
        target = Math.min(MAX_ZOOM, Math.max(geo.minZoom, target));
        if (calm()) return zoomAt(target);
        const from = zoom;
        const t0 = performance.now();
        const step = (now) => {
          const t = Math.min(1, (now - t0) / 180);
          zoomAt(from + (target - from) * (1 - Math.pow(1 - t, 3)));
          if (t < 1) glide = requestAnimationFrame(step);
        };
        glide = requestAnimationFrame(step);
      }

      /** A quarter turn; +1 clockwise, -1 anticlockwise. */
      function rotate(dir) {
        cancelAnimationFrame(glide);
        // The point in the middle of the frame, as a fraction of the picture.
        const u = (VIEW_W / 2 - offX) / drawnW();
        const v = (VIEW_H / 2 - offY) / drawnH();
        const p = cropRotatePoint(u, v, dir);
        turns = (turns + dir + 4) % 4;
        measure();
        zoom = Math.min(MAX_ZOOM, Math.max(geo.minZoom, zoom));
        offX = VIEW_W / 2 - p.u * drawnW();
        offY = VIEW_H / 2 - p.v * drawnH();
        paint();
      }

      function reset() {
        cancelAnimationFrame(glide);
        turns = 0;
        measure();
        zoom = 1;
        centre();
        paint();
      }

      fitCanvas();
      reset();

      // ---- Pointer: one finger or the mouse moves, two fingers pinch ------
      const pointers = new Map();
      let pinch = null;
      const toFrame = (x, y) => {
        const r = stage.getBoundingClientRect();
        return { x: ((x - r.left) / r.width) * VIEW_W, y: ((y - r.top) / r.height) * VIEW_H };
      };
      const unitsPerPx = () => VIEW_W / (stage.getBoundingClientRect().width || VIEW_W);
      const pair = () => {
        const [a, b] = [...pointers.values()];
        return {
          dist: Math.hypot(a.x - b.x, a.y - b.y) || 1,
          mid: toFrame((a.x + b.x) / 2, (a.y + b.y) / 2),
        };
      };
      stage.addEventListener('pointerdown', (e) => {
        if (e.button > 0) return;
        cancelAnimationFrame(glide);
        pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
        try { stage.setPointerCapture(e.pointerId); } catch { /* a synthetic event has nothing to capture */ }
        stage.classList.add('moving');
        if (pointers.size === 2) { const p = pair(); pinch = { ...p, zoom }; }
        e.preventDefault();
      });
      stage.addEventListener('pointermove', (e) => {
        const was = pointers.get(e.pointerId);
        if (!was) return;
        const now = { x: e.clientX, y: e.clientY };
        pointers.set(e.pointerId, now);
        if (pointers.size >= 2 && pinch) {
          const p = pair();
          // Zoom about where the fingers are now, then follow them as they
          // slide, so a pinch can move and resize in one gesture.
          zoomAt(pinch.zoom * (p.dist / pinch.dist), p.mid.x, p.mid.y);
          offX += p.mid.x - pinch.mid.x;
          offY += p.mid.y - pinch.mid.y;
          pinch.mid = p.mid;
          draw();
        } else if (pointers.size === 1) {
          const k = unitsPerPx();
          offX += (now.x - was.x) * k;
          offY += (now.y - was.y) * k;
          draw();
        }
      });
      const lift = (e) => {
        pointers.delete(e.pointerId);
        // Lifting one finger of a pinch carries on as a drag with the other,
        // from where it is now, rather than jumping.
        pinch = null;
        if (pointers.size === 2) { const p = pair(); pinch = { ...p, zoom }; }
        if (!pointers.size) stage.classList.remove('moving');
      };
      stage.addEventListener('pointerup', lift);
      stage.addEventListener('pointercancel', lift);
      stage.addEventListener('lostpointercapture', lift);

      // Mouse wheel, and a trackpad pinch (which a browser reports as a wheel
      // with Ctrl held), zoom about the pointer. Not passive, because the page
      // behind must not scroll at the same time.
      stage.addEventListener('wheel', (e) => {
        e.preventDefault();
        cancelAnimationFrame(glide);
        const f = toFrame(e.clientX, e.clientY);
        zoomAt(zoom * cropWheelFactor(e.deltaY, e.deltaMode, e.ctrlKey), f.x, f.y);
      }, { passive: false });

      zoomEl.addEventListener('input', (e) => { cancelAnimationFrame(glide); zoomAt(parseFloat(e.target.value)); });
      $('crop-zoom-in').onclick = () => zoomSmooth(zoom * 1.25);
      $('crop-zoom-out').onclick = () => zoomSmooth(zoom / 1.25);
      // The two ends of the slider, as buttons: "the whole bottle" is a thing
      // a manager wants by name, not a place on a scale to find by dragging.
      $('crop-fit').onclick = () => zoomSmooth(geo.minZoom);
      $('crop-fill').onclick = () => zoomSmooth(1);
      $('crop-rot-l').onclick = () => rotate(-1);
      $('crop-rot-r').onclick = () => rotate(1);
      $('crop-reset').onclick = reset;

      // ---- Keyboard ---------------------------------------------------------
      const onKey = (e) => {
        if (e.key === 'Escape') { e.preventDefault(); e.stopImmediatePropagation(); done(null); return; }
        if (e.key === 'Tab') {
          // Keep Tab inside the editor; the form behind it is not reachable
          // until the editor closes.
          const stops = [...modal.querySelectorAll('button:not([disabled]), input, [tabindex="0"]')];
          const i = stops.indexOf(document.activeElement);
          if (e.shiftKey && i <= 0) { e.preventDefault(); stops[stops.length - 1].focus(); }
          else if (!e.shiftKey && i === stops.length - 1) { e.preventDefault(); stops[0].focus(); }
          return;
        }
        if (e.ctrlKey || e.metaKey || e.altKey) return;
        // The slider keeps its own arrow keys.
        if (e.target === zoomEl && e.key.startsWith('Arrow')) return;
        if (e.key === 'Enter' && e.target === stage) { e.preventDefault(); save(); return; }
        const act = cropKeyAction(e.key, e.shiftKey);
        if (!act) return;
        e.preventDefault();
        if (act.pan) { offX += act.pan[0]; offY += act.pan[1]; draw(); }
        else if (act.zoom) zoomSmooth(zoom * act.zoom);
        else if (act.rotate) rotate(act.rotate);
        else if (act.reset) reset();
      };
      document.addEventListener('keydown', onKey, true);

      // A phone turned on its side, or a window resized, changes how big the
      // frame is drawn; the framing itself, in frame units, does not change.
      const onResize = () => { fitCanvas(); paint(); };
      window.addEventListener('resize', onResize);

      const done = (blob) => {
        cancelAnimationFrame(glide);
        document.removeEventListener('keydown', onKey, true);
        window.removeEventListener('resize', onResize);
        URL.revokeObjectURL(url);
        root.innerHTML = '';
        if (opener && opener.isConnected && typeof opener.focus === 'function') opener.focus();
        blob ? resolve(blob) : reject(new Error('cancelled'));
      };
      $('crop-cancel').onclick = () => done(null);
      // A tap on the dimmed page closes a phone sheet (v2.js); on a desktop a
      // stray click outside would throw the framing away, so it does nothing.
      back.addEventListener('click', (e) => {
        if (e.target === back && window.matchMedia && matchMedia('(max-width: 760px)').matches) done(null);
      });

      function save() {
        // Redraw the framed region at output resolution, turn and all, so the
        // stored file is upright and the till never has to know it was turned.
        const out = document.createElement('canvas');
        out.width = OUT_W; out.height = OUT_H;
        const octx = out.getContext('2d');
        // Transparent, not white. A zoomed-out picture has space around it,
        // and on the till that space should let the tile's own colour through —
        // a white box on a coloured button reads as a broken image. PNG carries
        // the alpha; the upload is already PNG.
        octx.clearRect(0, 0, OUT_W, OUT_H);
        drawCropped(octx, img, turns, scale(), offX, offY, OUT_W / VIEW_W);
        const btn = $('crop-save');
        btn.disabled = true;
        btn.textContent = 'Saving…';
        out.toBlob((b) => done(b), 'image/png');
      }
      $('crop-save').onclick = save;

      // Focus the picture, so the keys work at once and a screen reader
      // announces the editor.
      stage.focus({ preventScroll: true });
    }
  });
}

/**
 * The GP calculator in the product form (2026-09-22: "when the product has a
 * cost price attached, it will generate you a recommended selling price").
 *
 * GP is worked on the price without VAT, the way a stock controller reads it:
 *   GP% = (net - cost) / net,  net = price / (1 + VAT)
 * and the recommended price is the one that hits the target, VAT back on,
 * rounded UP to the next 5p. Recomputed as the price, VAT, cost, case or
 * target change; "Use this price" puts it in the price box.
 */
function mountGpCalculator(root) {
  const panel = root.querySelector('[data-gp-panel]');
  if (!panel) return;
  const val = (name) => root.querySelector(`[name="${name}"]`);
  const numOf = (name) => {
    const el = val(name);
    if (!el || el.value === '') return null;
    const n = Number(el.value);
    return Number.isFinite(n) ? n : null;
  };
  let drawn = null;
  const draw = () => {
    const pack = (productRefs.packs || []).find((k) => String(k.id) === String(val('pack_size_id')?.value));
    const packCost = numOf('pack_cost');
    // Nothing moved, nothing redrawn. Leaving the cost box fires 'change' on
    // the mousedown of a click on "Use this price"; redrawing then replaced
    // the button under the pointer and the first click did nothing.
    const sig = JSON.stringify([val('pack_size_id')?.value, packCost, numOf('cost_price'), numOf('price'), numOf('tax_percentage'), numOf('target_gp')]);
    if (sig === drawn) return;
    drawn = sig;
    const unit = packCost !== null && pack && Number(pack.units) > 0 ? packCost / Number(pack.units) : numOf('cost_price');
    const price = numOf('price') || 0;
    const vat = 1 + (numOf('tax_percentage') || 0) / 100;
    const target = numOf('target_gp') ?? 70;
    if (!unit) {
      panel.innerHTML = '<span class="muted small">Add a unit cost (or a case cost and case size) to see the GP and a recommended price.</span>';
      return;
    }
    const net = price / vat;
    const gp = net > 0 ? ((net - unit) / net) * 100 : null;
    const t = Math.min(Math.max(target, 0), 99) / 100;
    const rec = Math.ceil(((unit / (1 - t)) * vat * 100) / 5) * 5 / 100;
    panel.innerHTML = `
      <div style="display:flex;flex-wrap:wrap;gap:14px;align-items:center">
        <span>Unit cost <strong>£${unit.toFixed(2)}</strong></span>
        <span>GP now <strong class="${gp !== null && gp < target ? 'sk-neg' : ''}">${gp === null ? '—' : `${gp.toFixed(1)}%`}</strong></span>
        <span>At ${target}% charge <strong>£${rec.toFixed(2)}</strong> <span class="muted small">incl. VAT</span></span>
        <button type="button" class="btn small ghost" data-gp-use="${rec.toFixed(2)}">Use this price</button>
      </div>`;
  };
  panel.addEventListener('click', (e) => {
    const use = e.target.closest('[data-gp-use]');
    if (!use) return;
    const price = val('price');
    if (price) {
      price.value = use.dataset.gpUse;
      price.dispatchEvent(new Event('input', { bubbles: true }));
    }
  });
  ['price', 'tax_percentage', 'cost_price', 'pack_cost', 'pack_size_id', 'target_gp'].forEach((n) => {
    const el = val(n);
    if (el) {
      el.addEventListener('input', draw);
      el.addEventListener('change', draw);
    }
  });
  draw();
}

/**
 * Save the product form's stock section through the stock settings, and only
 * if something in it changed -- so somebody who may edit products but not
 * stock can still fix a price without being refused over fields they did not
 * touch.
 */
async function saveProductStock(id, d, before) {
  const fields = [
    'pack_size_id', 'supplier_id', 'pack_cost', 'cost_price', 'target_gp', 'non_stock',
    // From the step-by-step form's Stock control step (2026-10-01).
    'supplier_code', 'min_stock', 'max_stock',
  ];
  const norm = (v) => (v === null || v === undefined || v === '' ? '' : String(Number(v)));
  const change = {};
  for (const f of fields) {
    if (d[f] === undefined) continue;
    const text = f === 'supplier_code';
    const now = f === 'non_stock' ? String(Number(d[f]) ? 1 : 0) : text ? String(d[f] ?? '').trim() : norm(d[f]);
    const was = f === 'non_stock' ? String(Number(before[f]) ? 1 : 0) : text ? String(before[f] ?? '').trim() : norm(before[f]);
    if (now !== was) change[f] = d[f] === '' ? null : d[f];
  }
  if (!Object.keys(change).length) return;
  try {
    await api(`/stock/products/${id}`, { method: 'PATCH', body: JSON.stringify(change) });
  } catch (err) {
    toast(`Product saved, but its stock info was not: ${err.message}`, 'error');
  }
}

/**
 * CHILD PRODUCTS, in the product form (2026-09-24).
 *
 * "Parent and child products -- I still don't see a way where you can link
 * 1/2 pints to pints or wine glasses to the bottle?" The link existed (a
 * product's Stock info: "sells from another product") but it was set from the
 * child's side, in a popup behind an icon. Here it is set from the parent,
 * where a manager thinks of it: the pint has a half; the bottle has glasses.
 *
 * Newbridge lets you create new children only. This does that AND links
 * products that already exist, and shows what each child costs from the
 * parent's unit cost as the form stands. Nothing is written until the product
 * saves (saveChildProducts); the panel's value is one JSON hidden input.
 */
function mountChildProducts(root, parent = {}) {
  const host = root.querySelector('[data-children-field]');
  const out = root.querySelector('input[name="_children"]');
  if (!host || !out) return;
  const state = { rows: [], unlink: [], catalogue: [], loaded: false, sellsFrom: null };
  const money = (n) => `£${(Number(n) || 0).toFixed(2)}`;
  const val = (name) => root.querySelector(`[name="${name}"]`);

  /** The parent's unit cost in £, from the form as it is now. */
  const unitCost = () => {
    const pack = (productRefs.packs || []).find((k) => String(k.id) === String(val('pack_size_id')?.value));
    const pc = val('pack_cost');
    const packCost = Number(pc?.value);
    if (pc && pc.value !== '' && Number.isFinite(packCost) && pack && Number(pack.units) > 0) return packCost / Number(pack.units);
    const cp = val('cost_price');
    const c = Number(cp?.value);
    return cp && cp.value !== '' && Number.isFinite(c) ? c : null;
  };

  const write = () => {
    out.value = JSON.stringify({
      add: state.rows
        .filter((r) => r.kind === 'new' && (String(r.name).trim() || String(r.ratio).trim() || String(r.price).trim()))
        .map((r) => ({ name: String(r.name).trim(), price: r.price, ratio: r.ratio })),
      link: state.rows
        .filter((r) => r.kind === 'link' || (r.kind === 'linked' && String(r.ratio) !== String(r.was)))
        .map((r) => ({ id: r.id, label: r.label, ratio: r.ratio })),
      unlink: state.unlink,
    });
  };

  /** What may be linked: not this product, not linked elsewhere, not itself a parent. */
  const candidates = () => {
    const taken = new Set(state.rows.filter((r) => r.id).map((r) => String(r.id)));
    const parents = new Set(state.catalogue.filter((x) => x.stock_parent_pluid).map((x) => String(x.stock_parent_pluid)));
    return state.catalogue.filter((x) => String(x.id) !== String(parent.id) && !taken.has(String(x.id))
      && (!x.stock_parent_pluid || String(x.stock_parent_pluid) === String(parent.pluid))
      && !parents.has(String(x.pluid)));
  };

  const costText = (r, cost) => (cost !== null && Number(r.ratio) > 0 ? money(cost * Number(r.ratio)) : '—');

  const draw = () => {
    if (state.sellsFrom) {
      host.innerHTML = `<p class="muted small">This product sells from <strong>${esc(state.sellsFrom)}</strong>, so it cannot have children of its own. Link them to ${esc(state.sellsFrom)} instead.</p>`;
      write();
      return;
    }
    const cost = unitCost();
    host.innerHTML = `
      ${state.rows.length ? `<div class="cp-rows">
        <div class="cp-row cp-head"><span>Product</span><span>Price £</span><span>Uses of this</span><span>Cost</span><span></span></div>
        ${state.rows.map((r, i) => `<div class="cp-row" data-cp-row="${i}">
          ${r.kind === 'new'
            ? `<input type="text" class="cp-cell cp-cell-name" data-cp-name="${i}" value="${esc(r.name)}" placeholder="e.g. Carling Half" aria-label="New child product name">`
            : `<span class="cp-name cp-cell cp-cell-name"><strong>${esc(r.label)}</strong><small>PLU ${esc(r.pluid)}${r.kind === 'link' ? ' · links on save' : ''}</small></span>`}
          <span class="cp-cell" data-label="Price">${r.kind === 'new'
            ? `<input type="number" step="0.01" min="0" data-cp-price="${i}" value="${esc(r.price)}" placeholder="0.00" aria-label="Price">`
            : `<span class="muted">${r.price === null || r.price === undefined || r.price === '' ? '—' : money(r.price)}</span>`}</span>
          <span class="cp-cell" data-label="Uses of this"><input type="number" step="any" min="0" inputmode="decimal" data-cp-ratio="${i}" value="${esc(r.ratio)}" placeholder="0.5" aria-label="How much of this product one uses"></span>
          <span class="cp-cell muted" data-label="Cost" data-cp-cost="${i}">${costText(r, cost)}</span>
          <button type="button" class="cp-del" data-cp-del="${i}" aria-label="Remove ${esc(r.label || r.name || 'this child product')}" title="Remove"><svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button>
        </div>`).join('')}
      </div>` : `<p class="muted small cp-empty">${state.loaded ? 'None yet. A pint might have a half; a bottle of wine, its glasses.' : 'Loading…'}</p>`}
      <div class="cp-actions">
        <button type="button" class="btn small" data-cp-new>+ New child</button>
        <select data-cp-link aria-label="Link an existing product"><option value="">Link existing</option>${candidates()
          .map((x) => `<option value="${x.id}">${esc(x.product_name)} — PLU ${x.pluid}</option>`).join('')}</select>
        <button type="button" class="cp-info" data-cp-info aria-label="About child products" title="About child products"><svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="M12 16v-4 M12 8h.01 M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18z"/></svg></button>
      </div>
      <p class="field-hint cp-hint">“Uses of this” is in this product’s units: 0.5 for a half of a pint; 0.25 for a 175ml glass when the unit is a 70cl bottle. A new child copies this product’s department, VAT and printers.</p>`;
    write();
  };

  host.addEventListener('input', (e) => {
    const d = e.target.dataset;
    const i = Number(d.cpName ?? d.cpPrice ?? d.cpRatio);
    const r = state.rows[i];
    if (!r) return;
    if (d.cpName !== undefined) r.name = e.target.value;
    if (d.cpPrice !== undefined) r.price = e.target.value;
    if (d.cpRatio !== undefined) {
      r.ratio = e.target.value;
      const cell = host.querySelector(`[data-cp-cost="${i}"]`);
      if (cell) cell.textContent = costText(r, unitCost());
    }
    write();
  });
  host.addEventListener('click', (e) => {
    // On a phone the explanation sits behind ⓘ (owner, 2026-12-11), in the tip card.
    if (e.target.closest('[data-cp-info]')) {
      const hint = host.querySelector('.cp-hint');
      if (hint && typeof window.v2ShowTip === 'function') window.v2ShowTip('Child products', hint);
      return;
    }
    if (e.target.closest('[data-cp-new]')) {
      state.rows.push({ kind: 'new', name: '', price: '', ratio: '' });
      draw();
      const box = host.querySelector(`[data-cp-name="${state.rows.length - 1}"]`);
      if (box) box.focus();
      return;
    }
    const del = e.target.closest('[data-cp-del]');
    if (del) {
      const [r] = state.rows.splice(Number(del.dataset.cpDel), 1);
      if (r && r.kind === 'linked') state.unlink.push(r.id);
      draw();
    }
  });
  host.addEventListener('change', (e) => {
    if (!e.target.matches('[data-cp-link]') || !e.target.value) return;
    const x = state.catalogue.find((c) => String(c.id) === e.target.value);
    if (!x) return;
    state.unlink = state.unlink.filter((id) => String(id) !== String(x.id));
    state.rows.push({ kind: 'link', id: x.id, pluid: x.pluid, label: x.product_name, price: x.price, ratio: x.stock_ratio ?? '', was: null });
    draw();
  });
  // The cost column follows the parent's own cost fields as they are typed.
  ['pack_cost', 'cost_price', 'pack_size_id'].forEach((n) => {
    const el = val(n);
    if (!el) return;
    const redraw = () => {
      const cost = unitCost();
      state.rows.forEach((r, i) => {
        const cell = host.querySelector(`[data-cp-cost="${i}"]`);
        if (cell) cell.textContent = costText(r, cost);
      });
    };
    el.addEventListener('input', redraw);
    el.addEventListener('change', redraw);
  });

  draw();
  api('/stock/products').then((rows) => {
    state.catalogue = rows || [];
    state.loaded = true;
    if (parent.stock_parent_pluid) {
      const up = state.catalogue.find((x) => String(x.pluid) === String(parent.stock_parent_pluid));
      state.sellsFrom = up ? up.product_name : `PLU ${parent.stock_parent_pluid}`;
    }
    if (parent.pluid) {
      for (const x of state.catalogue.filter((c) => String(c.stock_parent_pluid) === String(parent.pluid))) {
        state.rows.push({ kind: 'linked', id: x.id, pluid: x.pluid, label: x.product_name, price: x.price, ratio: x.stock_ratio ?? '', was: x.stock_ratio ?? '' });
      }
    }
    draw();
  }).catch(() => {
    state.loaded = true;
    host.innerHTML = '<p class="muted small">Child products need the Stock Control permission.</p>';
  });
}

/**
 * Write what the child products panel asked for, once the parent is saved
 * and has a PLU. Each child is its own call; one refusing (say a ratio left
 * blank) is reported and does not stop the rest.
 */
/**
 * Refuse a child products plan that would make something unlinked: a new
 * child with no name or no measure, or a link with no measure. Checked BEFORE
 * the product saves, so nothing half-happens (found 2026-09-27: a new child
 * with a blank "uses of this" was created anyway, as a £0.00 product selling
 * from nothing).
 */
function checkChildPlan(raw) {
  let plan;
  try {
    plan = JSON.parse(raw || '{}');
  } catch {
    return;
  }
  const bad = (r) => !(Number(r.ratio) > 0);
  for (const c of plan.add || []) {
    if (!String(c.name || '').trim()) throw new Error('Give each new child product a name, or remove it.');
    if (bad(c)) throw new Error(`${c.name}: say how much of this product one uses — for example 0.5 for a half.`);
  }
  for (const c of plan.link || []) {
    if (bad(c)) throw new Error(`${c.label || 'A linked product'}: say how much of this product one uses.`);
  }
}

async function saveChildProducts(parent, d, raw) {
  let plan;
  try {
    plan = JSON.parse(raw || '{}');
  } catch {
    return;
  }
  const add = plan.add || [];
  const link = plan.link || [];
  const unlink = plan.unlink || [];
  if (!add.length && !link.length && !unlink.length) return;
  const failed = [];
  const linkTo = async (id, ratio, label) => {
    try {
      await api(`/stock/products/${id}`, {
        method: 'PATCH',
        body: JSON.stringify({ stock_parent_pluid: parent.pluid, stock_ratio: ratio === '' || ratio === null ? null : Number(ratio) }),
      });
      return true;
    } catch (err) {
      failed.push(`${label}: ${err.message}`);
      return false;
    }
  };
  for (const id of unlink) {
    try {
      // eslint-disable-next-line no-await-in-loop -- a handful at most
      await api(`/stock/products/${id}`, { method: 'PATCH', body: JSON.stringify({ stock_parent_pluid: null, stock_ratio: null }) });
    } catch (err) {
      failed.push(err.message);
    }
  }
  for (const c of link) {
    // eslint-disable-next-line no-await-in-loop
    await linkTo(c.id, c.ratio, c.label || `Product ${c.id}`);
  }
  let made = 0;
  for (const c of add) {
    try {
      // eslint-disable-next-line no-await-in-loop
      const row = await api('/products', {
        method: 'POST',
        body: JSON.stringify({
          product_name: c.name,
          price: c.price === '' ? 0 : Number(c.price),
          department_name: d.department_name || '',
          group_name: d.group_name || '',
          tax_percentage: d.tax_percentage,
          print_category_id: d.print_category_id || '',
          printer_routes: d.printer_routes,
          print_to_receipt: d.print_to_receipt ?? 1,
        }),
      });
      made += 1;
      // eslint-disable-next-line no-await-in-loop
      await linkTo(row.id, c.ratio, c.name);
    } catch (err) {
      failed.push(`${c.name}: ${err.message}`);
    }
  }
  if (failed.length) {
    toast(`Product saved, but not all of its child products: ${failed.join(' · ')}`, 'error');
    return;
  }
  const said = [made && `${made} made`, link.length && `${link.length} linked`, unlink.length && `${unlink.length} unlinked`].filter(Boolean);
  toast(`Child products: ${said.join(', ')}.`);
}

/**
 * Each tick box's hidden value, set from what the box shows right now.
 *
 * The hidden input is what the form submits; the box only shows it. They are
 * kept in step on change, and again here before anything is read, so a box
 * that was ticked by a script, restored by the browser, or never touched still
 * saves what the manager can see.
 */
function syncCheckFields(form) {
  form.querySelectorAll('.check-field').forEach((wrap) => {
    const box = wrap.querySelector('input[type=checkbox]');
    const hidden = wrap.querySelector('input[type=hidden]');
    if (box && hidden && !box.name) hidden.value = box.checked ? '1' : '0';
  });
}

/**
 * The fields of a form, in order. A field can say:
 *   pair: true      it and the next sit side by side (owner, 2026-12-11);
 *   showIf: {name: [values]}  shown only while that choice is made;
 *   hint            a sentence under it -- on a phone, behind an ⓘ after its label.
 */
function formBlocks(fields, sectionHtml) {
  const attrs = (f) => {
    const cls = [f.cls || ''];
    let data = '';
    if (f.showIf) {
      const [[name, values]] = Object.entries(f.showIf);
      data += ` data-show-name="${esc(name)}" data-show-values="${esc(values.join(' '))}"`;
    }
    return ` class="${cls.join(' ').trim()}"${data}`;
  };
  const info = (f) => (f.hint ? `<button type="button" class="field-info" aria-label="About ${esc(f.label)}" aria-expanded="false" tabindex="0"><svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true"><circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M12 11v6 M12 7.5v.5" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg></button>` : '');
  const one = (f) =>
    f.type === 'section' ? sectionHtml(f)
    // A field that is a panel of its own controls (child products) is not
    // wrapped in a <label>: a label hands every click inside it to its first input.
    : f.type === 'children' ? `<div class="form-bare"${attrs(f).replace(' class="', ' class="form-bare ').replace('class="form-bare form-bare', 'class="form-bare')}><span class="form-bare-label">${esc(f.label)}${info(f)}</span>${fieldHtml(f)}${f.hint ? `<span class="field-hint">${esc(f.hint)}</span>` : ''}</div>`
    : f.type === 'days' ? `<div${attrs(f).replace('class="', 'class="form-bare ')}><span class="form-bare-label">${esc(f.label)}${info(f)}</span>${fieldHtml(f)}${f.hint ? `<span class="field-hint">${esc(f.hint)}</span>` : ''}</div>`
    // A line under the control, for the fields whose label cannot carry the
    // whole answer on its own.
    : `<label${attrs(f)}><span class="field-label">${esc(f.label)}${info(f)}</span>${fieldHtml(f)}` +
      (f.hint ? `<span class="field-hint">${esc(f.hint)}</span>` : '') +
      `</label>`;
  const out = [];
  for (let i = 0; i < fields.length; i += 1) {
    const f = fields[i];
    if (f.pair && fields[i + 1]) {
      out.push(`<div class="form-pair">${one(f)}${one(fields[i + 1])}</div>`);
      i += 1;
    } else out.push(one(f));
  }
  return out.join('');
}

/** Show and hide the fields that depend on a choice (data-show-name). */
function formShowIf(form) {
  if (!form) return;
  const apply = () => form.querySelectorAll('[data-show-name]').forEach((el) => {
    const ctl = form.querySelector(`[name="${CSS.escape(el.dataset.showName)}"]`);
    const on = ctl ? el.dataset.showValues.split(' ').includes(ctl.value) : true;
    el.hidden = !on;
    el.querySelectorAll('input, select, textarea').forEach((x) => { x.disabled = !on; });
  });
  apply();
  form.addEventListener('change', apply);
}

// The ⓘ after a label opens its sentence; the days row toggles.
document.addEventListener('click', (e) => {
  const b = e.target.closest && e.target.closest('.field-info');
  if (b) {
    e.preventDefault();
    const box = b.closest('label, .form-bare');
    const open = !box.classList.contains('hint-open');
    box.classList.toggle('hint-open', open);
    b.setAttribute('aria-expanded', String(open));
    return;
  }
  const d = e.target.closest && e.target.closest('[data-days] [data-day]');
  if (d) {
    e.preventDefault();
    const wrap = d.closest('[data-days]');
    d.setAttribute('aria-pressed', String(d.getAttribute('aria-pressed') !== 'true'));
    wrap.querySelector('input[type=hidden]').value = [...wrap.querySelectorAll('[data-day]')].map((x) => (x.getAttribute('aria-pressed') === 'true' ? '1' : '0')).join('');
  }
});

function modal(title, fields, onSubmit, opts = {}) {
  const root = $('modal-root');
  /*
   * SECTIONS (2026-09-24, "headers for product details - stock - modifiers -
   * printing - images ... easier on the eye"). A field of type 'section' is a
   * heading, not an input; a form with any gets a strip of section buttons
   * that stays at the top while it scrolls and lights up the section in view.
   * One form, one Save -- sections are never hidden, so a required field on
   * another section can still be found and focused by the browser.
   */
  const sections = fields.filter((f) => f.type === 'section');
  const sectionHtml = (f) => `<div class="form-section" id="form-sec-${esc(f.key)}" data-form-section="${esc(f.key)}">
      <h4>${esc(f.label)}</h4>${f.hint ? `<p class="field-hint">${esc(f.hint)}</p>` : ''}
    </div>`;
  root.innerHTML = `
    <div class="modal-back">
      <form class="modal${sections.length ? ' modal-sectioned' : ''}${opts.wizard && sections.length ? ' modal-wizard' : ''}" id="modal-form">
        <h3>${esc(title)}</h3>
        ${opts.extra ? `<div class="modal-extra">${opts.extra}</div>` : ''}
        ${sections.length ? `<nav class="form-section-nav" aria-label="Sections">${sections
          .map((f, i) => `<button type="button" class="${i === 0 ? 'on' : ''}" data-form-jump="${esc(f.key)}">${esc(f.label)}</button>`)
          .join('')}</nav>` : ''}
        ${formBlocks(fields, sectionHtml)}
        <div class="modal-actions">
          <button type="button" class="btn ghost" id="modal-cancel">Cancel</button>
          <button type="submit" class="btn primary">Save</button>
        </div>
      </form>
    </div>`;

  // Crop, upload, preview — the same component the rest of the back office
  // uses. It used to be written out here, which is why nothing outside a modal
  // form could offer a picture and half the pages asked for a URL instead.
  wireImagePickers(root);
  wireRichFields(root);

  // A field that needs behaviour once it is on screen -- the GP calculator,
  // which recomputes as the price and cost change -- supplies mount().
  fields.forEach((f) => { if (typeof f.mount === 'function') f.mount(root); });

  // STEPS (2026-10-01): the same sections, one at a time, with Back, Save
  // and Continue. See setupWizard.
  if (opts.wizard && sections.length) setupWizard(root, opts);
  else if (sections.length) {
    const form = root.querySelector('#modal-form');
    const nav = form.querySelector('.form-section-nav');
    const heads = [...form.querySelectorAll('[data-form-section]')];
    const light = (key) => nav.querySelectorAll('[data-form-jump]').forEach((x) => x.classList.toggle('on', x.dataset.formJump === key));
    // While a jump's smooth scroll runs, the button pressed stays lit: the
    // last sections are short, and a form scrolled to its end would otherwise
    // light the final one whichever was asked for.
    let jumping = null;
    let jumpTimer = null;
    const release = () => { jumping = null; };
    nav.addEventListener('click', (e) => {
      const b = e.target.closest('[data-form-jump]');
      if (!b) return;
      const head = form.querySelector(`[data-form-section="${CSS.escape(b.dataset.formJump)}"]`);
      if (!head) return;
      jumping = b.dataset.formJump;
      light(jumping);
      clearTimeout(jumpTimer);
      jumpTimer = setTimeout(release, 900);
      form.scrollTo({ top: head.offsetTop - nav.offsetHeight - 8, behavior: 'smooth' });
    });
    form.addEventListener('wheel', release, { passive: true });
    form.addEventListener('touchstart', release, { passive: true });
    const spy = () => {
      if (jumping) return;
      const line = form.scrollTop + nav.offsetHeight + 24;
      let current = heads[0];
      for (const h of heads) if (h.offsetTop <= line) current = h;
      // At the very bottom the last section is the one in view, however short.
      if (form.scrollTop + form.clientHeight >= form.scrollHeight - 2) current = heads[heads.length - 1];
      light(current.dataset.formSection);
    };
    form.addEventListener('scroll', spy, { passive: true });
  }

  // The ordered modifier picker: add, reorder, remove. Everything it does is a
  // move of one <li>, because the list *is* the value — each row carries the
  // hidden input that gets submitted, so re-ordering the rows re-orders what is
  // saved without anything having to be kept in step.
  root.querySelectorAll('[data-mod-field]').forEach((field) => {
    const list = field.querySelector('.mod-list');
    const template = field.querySelector('[data-mod-template]');

    const has = (id) => !!list.querySelector(`[data-mod-id="${CSS.escape(String(id))}"]`);

    field.querySelector('[data-mod-add]')?.addEventListener('click', () => {
      const pick = field.querySelector('[data-mod-pick]');
      const id = pick.value;
      // Asking the same question twice about one product is always a mistake,
      // and the database refuses it anyway — so it is refused here quietly
      // rather than saved and rejected.
      if (!id || has(id)) return;
      const row = template.content
        ? template.content.querySelector(`[data-mod-id="${CSS.escape(id)}"]`)
        : null;
      // The template is inert markup in some browsers and parsed content in
      // others; fall back to re-parsing rather than depending on which.
      if (row) {
        list.appendChild(row.cloneNode(true));
      } else {
        const holder = document.createElement('div');
        holder.innerHTML = template.innerHTML;
        const found = holder.querySelector(`[data-mod-id="${CSS.escape(id)}"]`);
        if (found) list.appendChild(found);
      }
      pick.value = '';
    });

    list.addEventListener('click', (e) => {
      const row = e.target.closest('.mod-row');
      if (!row) return;
      if (e.target.closest('[data-mod-remove]')) row.remove();
      else if (e.target.closest('[data-mod-up]')) {
        if (row.previousElementSibling) {
          list.insertBefore(row, row.previousElementSibling);
        }
      } else if (e.target.closest('[data-mod-down]')) {
        if (row.nextElementSibling) {
          list.insertBefore(row.nextElementSibling, row);
        }
      }
    });
  });

  // The product picker: search, tick, chip. Everything it does is add or
  // remove one hidden input, because those inputs *are* the value — see the
  // note in fieldHtml.
  root.querySelectorAll('[data-product-field]').forEach((field) => {
    const name = field.dataset.name;
    const chips = field.querySelector('[data-pp-chosen]');
    const list = field.querySelector('[data-pp-list]');
    const empty = field.querySelector('.pp-empty');

    const refreshEmpty = () => {
      if (empty) empty.hidden = chips.children.length > 0;
    };

    const label = (plu) => {
      const row = list.querySelector(`[data-pp-plu="${CSS.escape(plu)}"] .pp-name`);
      return row ? row.textContent : `PLU ${plu}`;
    };

    const add = (plu) => {
      if (chips.querySelector(`[data-pp-chip="${CSS.escape(plu)}"]`)) return;
      const chip = document.createElement('span');
      chip.className = 'pp-chip';
      chip.dataset.ppChip = plu;
      chip.innerHTML =
        `<input type="hidden" name="${esc(name)}" value="${esc(plu)}" />` +
        `${esc(label(plu))}<button type="button" class="pp-x" ` +
        `data-pp-remove="${esc(plu)}" aria-label="Remove">✕</button>`;
      chips.appendChild(chip);
      refreshEmpty();
    };

    const remove = (plu) => {
      chips.querySelector(`[data-pp-chip="${CSS.escape(plu)}"]`)?.remove();
      const box = list.querySelector(`[data-pp-plu="${CSS.escape(plu)}"] input`);
      if (box) box.checked = false;
      refreshEmpty();
    };

    list.addEventListener('change', (e) => {
      const row = e.target.closest('[data-pp-plu]');
      if (!row) return;
      if (e.target.checked) add(row.dataset.ppPlu);
      else remove(row.dataset.ppPlu);
    });

    chips.addEventListener('click', (e) => {
      const plu = e.target.closest('[data-pp-remove]')?.dataset.ppRemove;
      if (plu) remove(plu);
    });

    field.querySelector('[data-pp-search]')?.addEventListener('input', (e) => {
      const q = e.target.value.trim().toLowerCase();
      for (const row of list.children) {
        row.hidden = q ? !row.dataset.ppHay.includes(q) : false;
      }
    });
  });

  $('modal-cancel').onclick = () => (root.innerHTML = '');
  $('modal-form').onsubmit = async (e) => {
    e.preventDefault();
    syncCheckFields(e.target);
    // Not Object.fromEntries: that keeps only the last value for a repeated
    // name, which would reduce a product ticked for KP 1, KP 3 and KP 5 to
    // KP 5 alone — silently, and only discoverable in a kitchen at service.
    const form = new FormData(e.target);
    const data = {};
    for (const key of new Set(form.keys())) {
      const values = form.getAll(key);
      data[key] = values.length > 1 ? values : values[0];
    }
    try {
      await onSubmit(data);
      root.innerHTML = '';
      render();
    } catch (err) {
      // In the dialog, not behind it: a message about the form belongs where
      // the form is, and on iOS an alert here would not have appeared at all.
      toast(err.message, 'error');
    }
  };
}

/**
 * The formatted-text box and the barcode generator, made to work.
 *
 * The text box keeps a hidden input in step with what is typed, because that
 * input is what the form submits. Pasting is taken as plain text: a menu
 * description pasted from a supplier's web page would otherwise bring its
 * fonts, colours and tables with it.
 */
function wireRichFields(root) {
  root.querySelectorAll('.rt-field').forEach((field) => {
    const edit = field.querySelector('.rt-edit');
    const out = field.querySelector('input[type=hidden]');
    const sync = () => {
      out.value = edit.textContent.trim() ? edit.innerHTML : '';
      edit.classList.toggle('empty', !edit.textContent.trim());
    };
    sync();
    edit.addEventListener('input', sync);
    edit.addEventListener('paste', (e) => {
      e.preventDefault();
      const text = (e.clipboardData || window.clipboardData).getData('text/plain');
      document.execCommand('insertText', false, text);
    });
    field.querySelector('.rt-tools').addEventListener('mousedown', (e) => {
      // Keep the selection in the text while a button is pressed.
      if (e.target.closest('[data-rt]')) e.preventDefault();
    });
    field.querySelector('.rt-tools').addEventListener('click', (e) => {
      const b = e.target.closest('[data-rt]');
      if (!b) return;
      edit.focus();
      if (b.dataset.rt === 'createLink') {
        // The dialog takes the focus, so the selection the link goes on is
        // kept and put back once an address is given.
        const sel = window.getSelection();
        const range = sel && sel.rangeCount ? sel.getRangeAt(0).cloneRange() : null;
        textDialog('Link address (https://…)', { title: 'Add a link', value: 'https://', type: 'url', confirmLabel: 'Add link' })
          .then((url) => {
            if (!url || !/^(https?:|mailto:)/i.test(url)) return;
            edit.focus();
            if (range) { sel.removeAllRanges(); sel.addRange(range); }
            document.execCommand('createLink', false, url);
            sync();
          });
        return;
      }
      document.execCommand(b.dataset.rt, false, null);
      sync();
    });
  });

  root.querySelectorAll('[data-make-ean]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const input = btn.parentElement.querySelector('input');
      if (input.value.trim() && !(await confirmDialog('Replace the barcode that is there?', {
        title: 'New barcode', confirmLabel: 'Replace',
      }))) return;
      input.value = makeStoreEan13();
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
  });
}

/**
 * An EAN-13 for a venue's own labels: starts with 2, which GS1 keeps for
 * in-store numbers so it can never clash with a manufacturer's barcode, and
 * ends in the proper check digit so any scanner reads it.
 */
function makeStoreEan13() {
  const digits = [2];
  const random = new Uint8Array(11);
  crypto.getRandomValues(random);
  for (const r of random) digits.push(r % 10);
  const sum = digits.reduce((acc, d, i) => acc + d * (i % 2 ? 3 : 1), 0);
  digits.push((10 - (sum % 10)) % 10);
  return digits.join('');
}

/*
 * STEP BY STEP (2026-10-01).
 *
 * "When creating a product can we copy Newbridge where it is in stages and
 * all fits on the screen instead of scrolling down." A sectioned form, shown
 * one section at a time: a row of numbered steps across the top, a bar that
 * fills as you go, and Back / Save / Continue at the bottom. Every step can
 * be clicked straight to, and Save works from any step, the same as
 * Newbridge. Unlike Newbridge it checks each step before moving on, and ends
 * on a Review page that lists what is about to be saved, each line with a
 * way back to the step it came from.
 *
 * It rearranges the form the modal already drew rather than drawing its own,
 * so every field type, picker and mount() behaves exactly as it does in the
 * long form, and the data submitted is the same.
 */
function setupWizard(root, opts = {}) {
  const form = root.querySelector('#modal-form');
  form.noValidate = true;
  form.querySelector('.form-section-nav')?.remove();
  const actions = form.querySelector('.modal-actions');

  // Group everything between one section heading and the next into a step.
  const body = document.createElement('div');
  body.className = 'wiz-body';
  const steps = [];
  let grid = null;
  for (const el of [...form.children]) {
    if (el.tagName === 'H3' || el === actions) continue;
    if (el.classList.contains('form-section')) {
      const step = document.createElement('section');
      step.className = 'wiz-step';
      step.dataset.step = el.dataset.formSection;
      const head = el.querySelector('h4');
      step.dataset.label = head ? head.textContent : el.dataset.formSection;
      el.classList.add('wiz-head');
      step.appendChild(el);
      grid = document.createElement('div');
      grid.className = 'wiz-grid';
      step.appendChild(grid);
      body.appendChild(step);
      steps.push(step);
      continue;
    }
    if (!grid) continue;
    // Panels, lists and tick grids take the whole row; plain fields share it.
    if (el.matches('.form-bare') || el.querySelector(
      '.allergen-field, .station-grid, .mod-field, .img-field, .image-picker, .rt-field, '
      + '.gp-calc, .child-products, .tick-tiles, [data-product-field]'
    )) el.classList.add('wiz-wide');
    if (el.querySelector('.check-field')) el.classList.add('wiz-check');
    grid.appendChild(el);
  }

  if (opts.review !== false) {
    const review = document.createElement('section');
    review.className = 'wiz-step wiz-review';
    review.dataset.step = 'review';
    review.dataset.label = 'Review';
    review.innerHTML = '<div class="form-section wiz-head"><h4>Review</h4>'
      + '<p class="field-hint">Check everything before you save. Press any step to change it.</p></div>'
      + '<div class="wiz-summary"></div>';
    body.appendChild(review);
    steps.push(review);
  }

  const stepper = document.createElement('div');
  stepper.className = 'wiz-stepper';
  stepper.innerHTML = `<ol class="wiz-steps">${steps
    .map((st, i) => `<li><button type="button" data-wiz-go="${i}">
        <span class="wiz-num">${i + 1}</span><span class="wiz-name">${esc(st.dataset.label)}</span>
      </button></li>`)
    .join('')}</ol><div class="wiz-bar"><span></span></div>`;
  form.insertBefore(stepper, form.querySelector('h3').nextSibling);
  form.insertBefore(body, actions);

  actions.innerHTML = `
    <button type="button" class="btn ghost" id="modal-cancel">Cancel</button>
    <span class="wiz-spacer"></span>
    <button type="button" class="btn ghost" data-wiz-back>← Back</button>
    <button type="submit" class="btn wiz-save">Save</button>
    <button type="button" class="btn primary" data-wiz-next>Continue →</button>`;

  let at = 0;
  const seen = new Set([0]);

  const invalidIn = (step) => [...step.querySelectorAll('input, select, textarea')]
    .find((el) => !el.disabled && !el.checkValidity());

  const show = (i) => {
    at = Math.max(0, Math.min(steps.length - 1, i));
    seen.add(at);
    steps.forEach((st, n) => { st.hidden = n !== at; });
    stepper.querySelectorAll('[data-wiz-go]').forEach((b, n) => {
      b.classList.toggle('on', n === at);
      b.classList.toggle('done', seen.has(n) && n !== at);
      b.setAttribute('aria-current', n === at ? 'step' : 'false');
    });
    stepper.querySelector('.wiz-bar span').style.width = `${((at + 1) / steps.length) * 100}%`;
    actions.querySelector('[data-wiz-back]').disabled = at === 0;
    const last = at === steps.length - 1;
    actions.querySelector('[data-wiz-next]').hidden = last;
    actions.querySelector('.wiz-save').classList.toggle('primary', last);
    if (steps[at].dataset.step === 'review') drawReview();
    // The step row alone slides to centre the current step. scrollIntoView
    // scrolled every scrolling box around it too, and shifted the whole form
    // sideways on a phone (owner, 2026-12-11: "maintain the spacing").
    const onStep = stepper.querySelector('.on');
    const row = onStep && onStep.closest('.wiz-steps');
    if (onStep && row) {
      const left = onStep.offsetLeft - row.offsetLeft - (row.clientWidth - onStep.offsetWidth) / 2;
      row.scrollTo({ left: Math.max(0, left), behavior: 'smooth' });
    }
    body.scrollTop = 0;
    // The first box on the step, ready to type into — not on a phone, where
    // it would throw the keyboard up over the step it is meant to show.
    if (window.matchMedia('(min-width: 760px)').matches) {
      steps[at].querySelector('.wiz-grid input:not([type=hidden]):not([type=checkbox]), .wiz-grid select')?.focus({ preventScroll: true });
    }
  };

  /** Leave the step only once what is on it is valid. */
  const next = () => {
    const bad = invalidIn(steps[at]);
    if (bad) { bad.reportValidity(); return; }
    show(at + 1);
  };

  stepper.addEventListener('click', (e) => {
    const b = e.target.closest('[data-wiz-go]');
    if (b) show(Number(b.dataset.wizGo));
  });
  actions.querySelector('[data-wiz-back]').addEventListener('click', () => show(at - 1));
  actions.querySelector('[data-wiz-next]').addEventListener('click', next);

  // Enter in a box moves on, the way it does on a till, rather than saving a
  // product half filled in.
  // Field by field first (2026-12-10, "proper user flow"): Enter goes to the
  // next box on this step, and only from the last one to the next step.
  form.addEventListener('keydown', (e) => {
    if (e.key !== 'Enter' || e.shiftKey || e.isComposing) return;
    const t = e.target;
    if (t.matches('textarea, [contenteditable], button, [type=submit]')) return;
    if (!t.matches('input, select')) return;
    e.preventDefault();
    const boxes = [...steps[at].querySelectorAll(
      'input:not([type=hidden]):not([type=checkbox]):not([type=radio]):not([type=file]):not([type=color]):not([disabled]):not([readonly]), select:not([disabled])'
    )].filter((b) => b.offsetParent !== null);
    const i = boxes.indexOf(t);
    if (i >= 0 && i < boxes.length - 1) { boxes[i + 1].focus(); return; }
    if (at < steps.length - 1) next();
  });

  // Save from any step. A required field somewhere else is found and shown
  // rather than refused with nothing to see.
  root.addEventListener('submit', (e) => {
    for (const [n, st] of steps.entries()) {
      const bad = invalidIn(st);
      if (bad) {
        e.preventDefault();
        e.stopImmediatePropagation();
        show(n);
        bad.reportValidity();
        return;
      }
    }
  }, true);

  /** What each field on a step currently says, in words. */
  const describe = (el) => {
    const title = (el.querySelector(':scope > .form-bare-label, :scope > .field-label')?.textContent
      || [...el.childNodes].filter((n) => n.nodeType === 3).map((n) => n.textContent).join(' ')
    ).replace(/\s+/g, ' ').trim().replace(/\s+—.*$/, '').replace(/\s*\(£\).*$/, '');
    if (!title) return null;
    let value = '';
    const rt = el.querySelector('.rt-edit');
    const img = el.querySelector('input[type=hidden][name="image_url"], .image-picker input[type=hidden]');
    const ticks = [...el.querySelectorAll('input[type=checkbox]')];
    if (rt) {
      value = rt.textContent.trim().slice(0, 140) + (rt.textContent.trim().length > 140 ? '…' : '');
    } else if (el.querySelector('.mod-list')) {
      value = [...el.querySelectorAll('.mod-row .mod-name')].map((n) => n.textContent).join(', ');
    } else if (el.querySelector('.child-products')) {
      value = [...el.querySelectorAll('.cp-row:not(.cp-head) .cp-name, .cp-row:not(.cp-head) input[data-cp-name]')]
        .map((n) => (n.value ?? n.textContent).trim()).filter(Boolean).join(', ');
    } else if (el.querySelector('.check-field')) {
      value = el.querySelector('.check-field input[type=checkbox]').checked ? 'Yes' : '';
    } else if (ticks.length) {
      value = ticks.filter((t) => t.checked)
        .map((t) => (t.closest('label')?.textContent || t.value).trim()).join(', ');
      if (!value && el.querySelector('input[value="__answered__"]')) value = 'None';
    } else if (img) {
      value = img.value ? 'Picture added' : '';
    } else if (el.querySelector('select')) {
      const sel = el.querySelector('select');
      value = sel.value === '' ? '' : sel.options[sel.selectedIndex]?.text || '';
    } else {
      const input = el.querySelector('input:not([type=hidden]), textarea');
      value = input ? input.value.trim() : '';
    }
    return { title, value };
  };

  const drawReview = () => {
    const out = steps.find((st) => st.dataset.step === 'review').querySelector('.wiz-summary');
    out.innerHTML = steps
      .filter((st) => st.dataset.step !== 'review')
      .map((st) => {
        const rows = [...st.querySelectorAll('.wiz-grid > *')]
          .map(describe)
          .filter((r) => r && r.value);
        const n = steps.indexOf(st);
        return `<div class="wiz-card">
          <div class="wiz-card-head"><strong>${esc(st.dataset.label)}</strong>
            <button type="button" class="btn small ghost" data-wiz-go="${n}">Change</button></div>
          ${rows.length
            ? `<dl>${rows.map((r) => `<dt>${esc(r.title)}</dt><dd>${esc(r.value)}</dd>`).join('')}</dl>`
            : '<p class="muted small">Nothing set.</p>'}
        </div>`;
      })
      .join('');
  };
  steps.find((st) => st.dataset.step === 'review')
    ?.addEventListener('click', (e) => {
      const b = e.target.closest('[data-wiz-go]');
      if (b) show(Number(b.dataset.wizGo));
    });

  show(Number(opts.startAt) || 0);
}

// ---------------------------------------------------------------------------
// The shell: folding the rail, and the theme corner
// ---------------------------------------------------------------------------

const RAIL_FOLD_KEY = 'vesopa.rail.folded';

/**
 * Hide the rail, or slide it back.
 *
 * Collapsed means gone, not narrow. The point of collapsing is to give the page
 * its width back, and a strip of unlabelled icons charges 68px for a menu you
 * still have to decode — so it leaves entirely and one press on the corner
 * brings the whole thing back with its words on.
 *
 * Remembered per browser, like the theme. A manager who hides it is telling us
 * something about their screen, and that is still true tomorrow.
 *
 * Desktop only. Below 960px the rail is already a drawer over the page.
 */
function setRailFolded(folded) {
  const app = document.getElementById('app');
  const btn = document.getElementById('rail-fold');
  if (!app) return;
  app.classList.toggle('rail-folded', !!folded);
  const opener = document.getElementById('rail-show');
  if (opener) opener.setAttribute('aria-expanded', String(!folded));
  if (btn) {
    btn.setAttribute('aria-expanded', String(!folded));
    btn.setAttribute('aria-label', folded ? 'Show the menu' : 'Hide the menu');
    btn.title = folded ? 'Show the menu' : 'Hide the menu';
  }
  try { localStorage.setItem(RAIL_FOLD_KEY, folded ? '1' : '0'); } catch { /* private mode */ }
}

/*
 * `labelNavForFolding` used to live here.
 *
 * It wrapped each nav button's text in a <span> so the words could be hidden
 * while the icon stayed, for the version of collapsing that kept a 68px strip
 * of icons. That design was replaced by hiding the rail outright, so the span
 * had no job left — and it had quietly broken the nav, because the click
 * handler read data-view off the clicked element and the span does not carry
 * it. Removed rather than left in place unused.
 */


function closeThemeMenu() {
  document.querySelectorAll('.theme-corner').forEach((corner) => {
    const menu = corner.querySelector('.theme-menu');
    const btn = corner.querySelector('.theme-btn');
    if (menu) menu.hidden = true;
    if (btn) btn.setAttribute('aria-expanded', 'false');
  });
}

function wireShell() {
  const fold = document.getElementById('rail-fold');
  if (fold) {
    let folded = false;
    try { folded = localStorage.getItem(RAIL_FOLD_KEY) === '1'; } catch { /* private mode */ }
    setRailFolded(folded);
    fold.addEventListener('click', () => {
      setRailFolded(!document.getElementById('app').classList.contains('rail-folded'));
    });
  }
  wireTips();

  const opener = document.getElementById('rail-show');
  if (opener) opener.addEventListener('click', () => setRailFolded(false));

  // Two of these now: one on the sign-in page and one in the application. They
  // behave identically, so they are wired identically rather than by id.
  document.querySelectorAll('.theme-corner').forEach((corner) => {
    const btn = corner.querySelector('.theme-btn');
    const menu = corner.querySelector('.theme-menu');
    if (!btn || !menu) return;
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const open = menu.hidden;
      menu.hidden = !open;
      btn.setAttribute('aria-expanded', String(open));
    });
  });

  // Anywhere else, and Escape. A popover that can only be closed by the button
  // that opened it is a trap on a touchscreen.
  document.addEventListener('click', (e) => {
    if (!e.target.closest('.theme-corner')) closeThemeMenu();
  });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') closeThemeMenu();
  });
}

// ---------------------------------------------------------------------------
// Saying that something is happening
// ---------------------------------------------------------------------------

/**
 * The line across the top.
 *
 * It creeps rather than reporting a percentage, because there is no percentage
 * to report — the server has not said how much there is. What it is actually
 * for is the first 200ms: the gap between a press and anything changing, which
 * is the whole of "it did not respond" on a slow connection.
 */
const loadbar = {
  el: null,
  timer: null,
  at: 0,

  node() {
    if (!this.el) {
      this.el = document.getElementById('loadbar');
      if (!this.el) {
        this.el = document.createElement('div');
        this.el.id = 'loadbar';
        document.body.appendChild(this.el);
      }
    }
    return this.el;
  },

  start() {
    const el = this.node();
    clearInterval(this.timer);
    this.at = 8;
    el.classList.add('on');
    el.style.width = '8%';
    // Slower the further it gets, so it never reaches the end on its own and
    // never has to go backwards.
    this.timer = setInterval(() => {
      this.at += Math.max(0.4, (92 - this.at) / 14);
      if (this.at > 92) this.at = 92;
      el.style.width = this.at + '%';
    }, 220);
  },

  done() {
    const el = this.node();
    clearInterval(this.timer);
    el.style.width = '100%';
    setTimeout(() => {
      el.classList.remove('on');
      // Reset only once it has faded, or the next start jumps from the right.
      setTimeout(() => { el.style.width = '0'; }, 260);
    }, 160);
  },
};

/** The shape of what is coming, in the place it will come. */
const SKELETONS = {
  stats: '<div class="sk"><div class="sk-row">' +
    '<div class="sk-stat"></div><div class="sk-stat"></div>' +
    '<div class="sk-stat"></div><div class="sk-stat"></div></div>' +
    '<div class="sk-card"></div></div>',
  list: '<div class="sk">' +
    '<div class="sk-line w40"></div><div class="sk-card"></div>' +
    '<div class="sk-line w70"></div><div class="sk-card"></div></div>',
  // The new back office (/v2/): a list page's placeholder is a table, a row
  // of controls over a card of rows, the shape most of those pages land as.
  table: '<div class="sk sk-table"><div class="sk-toolbar"><div class="sk-line w30"></div><div class="sk-line w15"></div></div>' +
    '<div class="sk-panel">' +
    '<div class="sk-tr"><div class="sk-line w30"></div><div class="sk-line w20"></div><div class="sk-line w10"></div></div>'.repeat(7) +
    '</div></div>',
};

function showSkeleton(hostId, kind) {
  const host = document.getElementById(hostId);
  if (host) host.innerHTML = SKELETONS[kind] || SKELETONS.list;
}

// ---------------------------------------------------------------------------
// Icon buttons
// ---------------------------------------------------------------------------
//
// One place for the marks, so that Delete is the same shape on every page. A
// second copy of a bin somewhere else is how two pages end up disagreeing about
// what a bin means.

/**
 * Material Symbols, from fonts.google.com/icons.
 *
 * WHY A LIBRARY AND NOT HAND-DRAWN PATHS
 *
 * The first version of this file drew its own bin, its own pencil and its own
 * printer. They were legible but they were not a set: different stroke weights,
 * different optical sizes, and a printer nobody recognised as one. An icon has
 * one job — to be recognised before it is read — and a mark somebody has seen
 * ten thousand times in other software does that job better than anything
 * drawn here.
 *
 * These are the filled 24dp Material Symbols, taken as paths rather than loaded
 * as a font: the font is 200KB for the dozen marks used here, it arrives after
 * the first paint, and until it does every button shows the ligature's text.
 *
 * The viewBox is Google's own `0 -960 960 960`, kept exactly as exported so a
 * replacement can be pasted in from the site without re-drawing anything. They
 * are filled shapes, so they take `fill: currentColor` and no stroke.
 */
const ICONS = {
  // edit
  edit: '<path d="M200-200h57l391-391-57-57-391 391v57Zm-80 80v-170l528-527q12-11 26.5-17t30.5-6q16 0 31 6t26 18l55 56q12 11 17.5 26t5.5 30q0 16-5.5 30.5T817-647L290-120H120Zm640-584-56-56 56 56Zm-141 85-28-29 57 57-29-28Z"/>',
  // delete
  del: '<path d="M280-120q-33 0-56.5-23.5T200-200v-520h-40v-80h200v-40h240v40h200v80h-40v520q0 33-23.5 56.5T680-120H280Zm400-600H280v520h400v-520ZM360-280h80v-360h-80v360Zm160 0h80v-360h-80v360ZM280-720v520-520Z"/>',
  // content_copy
  copy: '<path d="M360-240q-33 0-56.5-23.5T280-320v-480q0-33 23.5-56.5T360-880h360q33 0 56.5 23.5T800-800v480q0 33-23.5 56.5T720-240H360Zm0-80h360v-480H360v480ZM200-80q-33 0-56.5-23.5T120-160v-560h80v560h440v80H200Zm160-240v-480 480Z"/>',
  // save
  save: '<path d="M840-680v480q0 33-23.5 56.5T760-120H200q-33 0-56.5-23.5T120-200v-560q0-33 23.5-56.5T200-840h480l160 160Zm-80 34L646-760H200v560h560v-446ZM480-240q50 0 85-35t35-85q0-50-35-85t-85-35q-50 0-85 35t-35 85q0 50 35 85t85 35ZM240-560h360v-160H240v160Zm-40-86v446-560 114Z"/>',
  // add
  add: '<path d="M440-440H200v-80h240v-240h80v240h240v80H520v240h-80v-240Z"/>',
  // print — the file supplied for this
  print: '<path d="M640-640v-120H320v120h-80v-200h480v200h-80Zm-480 80h640-640Zm560 100q17 0 28.5-11.5T760-500q0-17-11.5-28.5T720-540q-17 0-28.5 11.5T680-500q0 17 11.5 28.5T720-460Zm-80 260v-160H320v160h320Zm80 80H240v-160H80v-240q0-51 35-85.5t85-34.5h560q51 0 85.5 34.5T880-520v240H720v160Zm80-240v-160q0-17-11.5-28.5T760-560H200q-17 0-28.5 11.5T160-520v160h80v-80h480v80h80Z"/>',
  // visibility
  eye: '<path d="M480-320q75 0 127.5-52.5T660-500q0-75-52.5-127.5T480-680q-75 0-127.5 52.5T300-500q0 75 52.5 127.5T480-320Zm0-72q-45 0-76.5-31.5T372-500q0-45 31.5-76.5T480-608q45 0 76.5 31.5T588-500q0 45-31.5 76.5T480-392Zm0 192q-146 0-266-81.5T40-500q54-137 174-218.5T480-800q146 0 266 81.5T920-500q-54 137-174 218.5T480-200Zm0-300Zm0 220q113 0 207.5-59.5T832-500q-50-101-144.5-160.5T480-720q-113 0-207.5 59.5T128-500q50 101 144.5 160.5T480-280Z"/>',
  // link
  link: '<path d="M440-280H280q-83 0-141.5-58.5T80-480q0-83 58.5-141.5T280-680h160v80H280q-50 0-85 35t-35 85q0 50 35 85t85 35h160v80ZM320-440v-80h320v80H320Zm200 160v-80h160q50 0 85-35t35-85q0-50-35-85t-85-35H520v-80h160q83 0 141.5 58.5T880-480q0 83-58.5 141.5T680-280H520Z"/>',
  // keyboard_arrow_up
  up: '<path d="M480-528 296-344l-56-56 240-240 240 240-56 56-184-184Z"/>',
  // keyboard_arrow_down
  down: '<path d="M480-344 240-584l56-56 184 184 184-184 56 56-240 240Z"/>',
  // payments — topping a gift card up
  topup: '<path d="M560-440q-50 0-85-35t-35-85q0-50 35-85t85-35q50 0 85 35t35 85q0 50-35 85t-85 35ZM280-320q-33 0-56.5-23.5T200-400v-320q0-33 23.5-56.5T280-800h560q33 0 56.5 23.5T920-720v320q0 33-23.5 56.5T840-320H280Zm80-80h400q0-33 23.5-56.5T840-480v-160q-33 0-56.5-23.5T760-720H360q0 33-23.5 56.5T280-640v160q33 0 56.5 23.5T360-400Zm440 240H120q-33 0-56.5-23.5T40-240v-440h80v440h680v80ZM280-400v-320 320Z"/>',
  // history
  history: '<path d="M480-120q-138 0-240.5-91.5T122-440h82q14 104 92.5 172T480-200q117 0 198.5-81.5T760-480q0-117-81.5-198.5T480-760q-69 0-129 32t-101 88h110v80H120v-240h80v94q51-64 124.5-99T480-840q75 0 140.5 28.5t114 77q48.5 48.5 77 114T840-480q0 75-28.5 140.5t-77 114q-48.5 48.5-114 77T480-120Zm112-192L440-464v-216h80v184l128 128-56 56Z"/>',
  // block — voiding a card
  block: '<path d="M480-80q-83 0-156-31.5T197-197q-54-54-85.5-127T80-480q0-83 31.5-156T197-763q54-54 127-85.5T480-880q83 0 156 31.5T763-763q54 54 85.5 127T880-480q0 83-31.5 156T763-197q-54 54-127 85.5T480-80Zm0-80q54 0 104-17.5t92-50.5L228-676q-33 42-50.5 92T160-480q0 134 93 227t227 93Zm252-124q33-42 50.5-92T800-480q0-134-93-227t-227-93q-54 0-104 17.5T284-732l448 448Z"/>',
  // tune — editing the answers on a modifier group
  tune: '<path d="M440-120v-240h80v80h320v80H520v80h-80Zm-320-80v-80h240v80H120Zm160-160v-80H120v-80h160v-80h80v240h-80Zm160-80v-80h400v80H440Zm160-160v-240h80v80h160v80H680v80h-80Zm-480-80v-80h400v80H120Z"/>',
  // check_circle
  check: '<path d="m424-296 282-282-56-56-226 226-114-114-56 56 170 170Zm56 216q-83 0-156-31.5T197-197q-54-54-85.5-127T80-480q0-83 31.5-156T197-763q54-54 127-85.5T480-880q83 0 156 31.5T763-763q54 54 85.5 127T880-480q0 83-31.5 156T763-197q-54 54-127 85.5T480-80Zm0-80q134 0 227-93t93-227q0-134-93-227t-227-93q-134 0-227 93t-93 227q0 134 93 227t227 93Zm0-320Z"/>',
  // download
  download: '<path d="M480-320 280-520l56-58 104 104v-326h80v326l104-104 56 58-200 200ZM240-160q-33 0-56.5-23.5T160-240v-120h80v120h480v-120h80v120q0 33-23.5 56.5T720-160H240Z"/>',
  // send
  send: '<path d="M120-160v-640l760 320-760 320Zm80-120 474-200-474-200v140l240 60-240 60v140Zm0 0v-400 400Z"/>',
  // wallet — putting a card on a phone
  wallet: '<path d="M200-160q-33 0-56.5-23.5T120-240v-480q0-33 23.5-56.5T200-800h560q33 0 56.5 23.5T840-720v480q0 33-23.5 56.5T760-160H200Zm0-80h560v-480H200v480Zm0 0v-480 480Zm360-120h120q17 0 28.5-11.5T720-400v-160q0-17-11.5-28.5T680-600H560q-17 0-28.5 11.5T520-560v160q0 17 11.5 28.5T560-360Zm40-60v-120h40v120h-40Z"/>',
  // person_remove / delete for a user row uses `del`; groups use `folder`
  folder: '<path d="M160-160q-33 0-56.5-23.5T80-240v-480q0-33 23.5-56.5T160-800h240l80 80h320q33 0 56.5 23.5T880-640v400q0 33-23.5 56.5T800-160H160Zm0-80h640v-400H447l-80-80H160v480Zm0 0v-480 480Z"/>',
};

/**
 * One icon button.
 *
 * `tip` is both the tooltip and the accessible name, so there is one string to
 * write and no way for the two to fall out of step.
 */
function iconBtn(icon, tip, attrs = '', kind = '') {
  return `<button type="button" class="ibtn${kind ? ' ' + kind : ''}" ` +
    `data-tip="${esc(tip)}" aria-label="${esc(tip)}" title="${esc(tip)}" ${attrs}>` +
    `<svg viewBox="0 -960 960 960" aria-hidden="true">${ICONS[icon] || ''}</svg></button>`;
}

/** The legend that goes under a table of them. */
function iconKey(pairs) {
  return '<div class="ibtn-key">' + pairs.map(([icon, label]) =>
    `<span><svg viewBox="0 -960 960 960" aria-hidden="true">${ICONS[icon] || ''}</svg>` +
    `${esc(label)}</span>`).join('') + '</div>';
}

/**
 * Press and hold to see what a button does.
 *
 * On a touchscreen :hover either never fires or fires and then sticks on after
 * the finger has gone, so the tooltip would either never appear or never leave.
 * A long press is the gesture people already use to interrogate something they
 * are not sure about.
 *
 * The press must not also activate the button, so a press that has opened a
 * tooltip swallows the click that follows it.
 */
function wireTips() {
  let timer = null;
  let opened = null;

  const close = () => {
    if (opened) opened.classList.remove('tip-open');
    opened = null;
  };

  document.addEventListener('pointerdown', (e) => {
    const btn = e.target.closest?.('.ibtn');
    if (!btn || e.pointerType === 'mouse') return;
    timer = setTimeout(() => {
      close();
      btn.classList.add('tip-open');
      opened = btn;
      timer = null;
    }, 450);
  }, { passive: true });

  const cancel = () => { if (timer) { clearTimeout(timer); timer = null; } };
  document.addEventListener('pointerup', cancel, { passive: true });
  document.addEventListener('pointercancel', cancel, { passive: true });
  document.addEventListener('pointermove', cancel, { passive: true });

  // A press that opened a tooltip has answered the question; it must not also
  // delete the row.
  document.addEventListener('click', (e) => {
    if (opened && e.target.closest?.('.ibtn') === opened) {
      e.stopPropagation();
      e.preventDefault();
      close();
    } else if (opened) {
      close();
    }
  }, true);

  document.addEventListener('scroll', close, { passive: true, capture: true });
}

// ---- Receipt viewer -------------------------------------------------------

/**
 * One order's receipt, in a window: the Vesopa EPOS till's own receipt.
 *
 * Owner, 2026-12-10: "I want the exact pdf receipt to be shown here rendering
 * inline in the browsers. Exact receipt from the Vesopa EPOS." The server draws
 * it as the till does (src/receipt_pdf.js, in the venue's receipt design) and
 * it is drawn here with pdf.js (public/vendor/pdfjs), because Chrome on Android
 * has no PDF viewer of its own: a PDF in a frame there is a download or a blank.
 * The same file is what Open PDF, Download PDF and Print use. If the viewer
 * cannot draw it, the receipt is shown as before, in HTML, so it is never lost.
 */
async function showReceipt(id) {
  let data;
  try {
    data = await api(`/receipts/${id}`);
  } catch (err) {
    return toast(err.message, 'error');
  }
  const { order, lines, payments, status } = data;

  const linesHtml = lines
    .map(
      (l) => `<tr>
        <td class="r-qty">${l.quantity}×</td>
        <td>${esc(l.name)}</td>
        <td class="r-line-tot">${money(l.unit_price_minor * l.quantity)}</td>
      </tr>`
    )
    .join('');

  const paysHtml = payments
    .map(
      (p) => `<tr><td colspan="2">${esc(receiptMethod(p))}</td>
        <td class="r-line-tot">${money(p.amount_minor)}</td></tr>`
    )
    .join('');

  // Paid, part refunded or refunded, with every refund behind it (EPOS 1.17).
  const st = status || { status: 'paid', refunds: [], methods: [] };
  const refundsHtml = (st.refunds || [])
    .map(
      (f) => `<tr class="r-refund"><td colspan="2">Refund ${date(f.at)} ${time(f.at)}${
        f.staff_name ? ` · ${esc(f.staff_name)}` : ''}${f.reason ? ` · ${esc(f.reason)}` : ''}</td>
        <td class="r-line-tot">−${money(f.amount_minor)}</td></tr>`
    )
    .join('');

  const number = String(order.id).replace(/-/g, '').slice(0, 8).toUpperCase();
  const root = $('modal-root');
  root.innerHTML = `
    <div class="modal-back receipt-back">
      <div class="modal receipt-modal" role="dialog" aria-modal="true" aria-label="Receipt ${esc(number)}">
        <div class="receipt-top">
          <strong>Receipt ${esc(number)}</strong>
          <button type="button" class="receipt-x" id="receipt-x" aria-label="Close the receipt">×</button>
        </div>
        <div class="receipt-status st-${esc(st.status)}">
          ${receiptBadge({ ...st, total_minor: order.total_minor })}
        </div>
        <div class="receipt-paper" id="receipt-paper" aria-busy="true">
          <div class="receipt-sk" aria-hidden="true">
            <i class="sk-line w40"></i><i class="sk-line w70"></i><i class="sk-line w60"></i>
            <i class="sk-line"></i><i class="sk-line w80"></i><i class="sk-line w70"></i><i class="sk-line w50"></i>
            <i class="sk-line big"></i><i class="sk-line w60"></i><i class="sk-line w40"></i>
          </div>
        </div>
        <div id="receipt-print" class="receipt-view" hidden>
          <h3>${esc(me?.officeName || 'Vesopa EPOS')}</h3>
          <p class="r-sub">
            ${date(order.closed_at)} ${time(order.closed_at)}<br/>
            Receipt ${esc(String(order.id).slice(0, 8))}
            ${order.table_number ? ` · Table ${order.table_number}` : ''}
          </p>
          <table>${linesHtml}</table>
          <table>
            <tr><td colspan="2">Subtotal</td><td class="r-line-tot">${money(order.subtotal_minor)}</td></tr>
            ${order.discount_minor ? `<tr><td colspan="2">Discount</td><td class="r-line-tot">−${money(order.discount_minor)}</td></tr>` : ''}
            <tr><td colspan="2">VAT</td><td class="r-line-tot">${money(order.tax_minor)}</td></tr>
            <tr class="r-tot"><td colspan="2">Total</td><td class="r-line-tot">${money(order.total_minor)}</td></tr>
            ${paysHtml}
            ${refundsHtml}
          </table>
          <p class="r-sub" style="margin-top:14px">Thank you</p>
        </div>
        <div class="modal-actions receipt-actions">
          <!-- Icon and one word each (owner, 2026-12-11: "bottom icon buttons single word buttons"). -->
          <button type="button" class="btn ghost" id="receipt-close" aria-label="Close"><svg class="ra-ico" viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg><span>Close</span></button>
          <button type="button" class="btn ghost" id="receipt-print-btn" aria-label="Print"><svg class="ra-ico" viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M7 9V3h10v6 M7 18H5a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2 M7 14h10v7H7z"/></svg><span>Print</span></button>
          <button type="button" class="btn ghost" id="receipt-download-btn" aria-label="Download PDF"><svg class="ra-ico" viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M12 3v12 M7 10l5 5 5-5 M5 21h14"/></svg><span>Download</span></button>
          <button type="button" class="btn primary" id="receipt-pdf-btn" aria-label="Open PDF"><svg class="ra-ico" viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M14 3h7v7 M21 3l-9 9 M19 14v5a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2h5"/></svg><span>Open</span></button>
        </div>
      </div>
    </div>`;

  // One fetch of the file, for the picture and the three buttons.
  let file = null;
  const pdf = () => (file ||= receiptPdfBlob(id).catch((err) => { file = null; throw err; }));

  const back = root.querySelector('.receipt-back');
  const close = () => {
    root.innerHTML = '';
    document.removeEventListener('keydown', onKey);
  };
  const onKey = (e) => { if (e.key === 'Escape') close(); };
  document.addEventListener('keydown', onKey);
  back.addEventListener('click', (e) => { if (e.target === back) close(); });
  $('receipt-close').onclick = close;
  $('receipt-x').onclick = close;
  $('receipt-print-btn').onclick = () => printReceiptPdf(id, pdf);
  $('receipt-pdf-btn').onclick = () => openReceiptPdf(id, false, pdf);
  $('receipt-download-btn').onclick = () => openReceiptPdf(id, true, pdf);

  const paper = $('receipt-paper');
  try {
    await drawReceiptPdf(await pdf(), paper, `Receipt ${number}`);
  } catch (err) {
    console.warn('Receipt viewer fell back to the HTML receipt:', err);
    if (!document.contains(paper)) return;
    paper.hidden = true;
    $('receipt-print').hidden = false;
  }
}

/** The receipt's PDF, fetched with the session: the till's receipt, drawn by the server. */
async function receiptPdfBlob(id) {
  const res = await fetch(`/api/receipts/${encodeURIComponent(id)}/pdf`, {
    headers: token ? { Authorization: `Bearer ${token}` } : {},
  });
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || res.statusText);
  return res.blob();
}

// pdf.js, loaded the first time a receipt is opened. Versioned addresses, so
// the new back office keeps them on the device (sw-v2.js).
const PDFJS = '/vendor/pdfjs/pdf.min.mjs?v=4.4.168';
const PDFJS_WORKER = '/vendor/pdfjs/pdf.worker.min.mjs?v=4.4.168';
let pdfjsReady = null;
function loadPdfjs() {
  pdfjsReady ||= import(PDFJS).then((lib) => {
    lib.GlobalWorkerOptions.workerSrc = PDFJS_WORKER;
    return lib;
  }).catch((err) => {
    pdfjsReady = null;
    throw err;
  });
  return pdfjsReady;
}

/**
 * Draw the first page of a PDF into `host`, as wide as the window allows and
 * sharp at the screen's own pixel density. The receipt is one page, as tall as
 * the roll.
 */
async function drawReceiptPdf(blob, host, label) {
  const pdfjs = await loadPdfjs();
  const doc = await pdfjs.getDocument({
    data: new Uint8Array(await blob.arrayBuffer()),
    // Helvetica, which the receipt uses and does not embed, drawn with Liberation Sans
    // (the same widths), so it reads the same on every device.
    standardFontDataUrl: '/vendor/pdfjs/standard_fonts/',
    useSystemFonts: false,
    isEvalSupported: false,
  }).promise;
  try {
    const page = await doc.getPage(1);
    const one = page.getViewport({ scale: 1 });
    const room = Math.max(220, (host.clientWidth || 340) - 24);
    const cssWidth = Math.min(room, 380);
    const dpr = Math.min(window.devicePixelRatio || 1, 3);
    const view = page.getViewport({ scale: (cssWidth / one.width) * dpr });
    const canvas = document.createElement('canvas');
    canvas.width = Math.ceil(view.width);
    canvas.height = Math.ceil(view.height);
    canvas.style.width = `${cssWidth}px`;
    canvas.style.height = `${Math.round(view.height / dpr)}px`;
    canvas.setAttribute('role', 'img');
    canvas.setAttribute('aria-label', label);
    await page.render({ canvasContext: canvas.getContext('2d'), viewport: view }).promise;
    if (!document.contains(host)) return;
    host.replaceChildren(canvas);
    host.removeAttribute('aria-busy');
    host.classList.add('drawn');
  } finally {
    doc.destroy();
  }
}

/** Open the receipt PDF in a tab, or save it. */
async function openReceiptPdf(id, download, pdf = () => receiptPdfBlob(id)) {
  // Opened before the fetch, so the browser treats it as the click's own
  // window rather than a pop-up to block.
  const win = download ? null : window.open('', '_blank');
  try {
    const blob = await pdf();
    const url = URL.createObjectURL(blob);
    const name = `receipt-${String(id).slice(0, 8)}.pdf`;
    if (win) {
      win.location.href = url;
    } else {
      const a = document.createElement('a');
      a.href = url;
      a.download = name;
      document.body.appendChild(a);
      a.click();
      a.remove();
    }
    setTimeout(() => URL.revokeObjectURL(url), 60000);
  } catch (err) {
    if (win) win.close();
    toast(`Could not open the receipt PDF: ${err.message}`, 'error');
  }
}

/**
 * Print the receipt PDF itself. On a computer, through a hidden frame and the
 * browser's print dialog; on a phone or tablet, where a frame cannot print a
 * PDF, it opens in the phone's own viewer, which prints and shares.
 */
async function printReceiptPdf(id, pdf) {
  const touch = window.matchMedia && window.matchMedia('(pointer: coarse)').matches;
  if (touch) return openReceiptPdf(id, false, pdf);
  try {
    const url = URL.createObjectURL(await pdf());
    const frame = document.createElement('iframe');
    frame.className = 'receipt-print-frame';
    frame.setAttribute('aria-hidden', 'true');
    frame.src = url;
    frame.onload = () => {
      try {
        frame.contentWindow.focus();
        frame.contentWindow.print();
      } catch {
        openReceiptPdf(id, false, pdf);
      }
      setTimeout(() => { frame.remove(); URL.revokeObjectURL(url); }, 60000);
    };
    document.body.appendChild(frame);
  } catch (err) {
    toast(`Could not print the receipt: ${err.message}`, 'error');
  }
}

/** "Card (Dojo)", "Cash", "Gift card". */
function receiptMethod(p) {
  const names = { cash: 'Cash', card: 'Card', giftcard: 'Gift card', voucher: 'Voucher', account: 'Account' };
  const base = names[String(p.method || '').toLowerCase()] || p.method || 'Payment';
  return p.reference && String(p.reference).startsWith('pi_') ? `${base} (Dojo)` : base;
}

const RECEIPT_STATUS = { paid: 'Paid', part_refunded: 'Part refunded', refunded: 'Refunded' };

/**
 * The right-hand side of a bill: an icon for each way it was paid (a card for
 * Dojo, notes for cash) and a pill saying Paid, Part refunded or Refunded.
 */
function receiptBadge(r) {
  const status = r.status || 'paid';
  const methods = Array.isArray(r.methods)
    ? r.methods
    : String(r.methods || '').split(',').filter(Boolean);
  const icon = (m) => {
    const card = m === 'card';
    const label = card ? (r.has_card ? 'Card on Dojo' : 'Card') : (RECEIPT_METHOD_LABEL[m] || m);
    const svg = card
      ? '<rect x="2.5" y="5" width="19" height="14" rx="2.5"/><path d="M2.5 9.5h19"/><path d="M6 15h4"/>'
      : m === 'cash'
      ? '<rect x="2.5" y="6" width="19" height="12" rx="2"/><circle cx="12" cy="12" r="2.6"/>'
      : '<path d="M5 3h14v18l-3-2-2 2-2-2-2 2-2-2-3 2z"/>';
    return `<span class="pay-ico${card && r.has_card ? ' dojo' : ''}" title="${esc(label)}" aria-label="${esc(label)}">` +
      `<svg viewBox="0 0 24 24" aria-hidden="true">${svg}</svg></span>`;
  };
  const pill = status === 'part_refunded' && r.refunded_minor
    ? `Part refunded · ${money(r.refunded_minor)}`
    : RECEIPT_STATUS[status] || 'Paid';
  return `<span class="r-badges">${methods.map(icon).join('')}` +
    `<span class="r-pill ${esc(status)}" title="${esc(receiptStatusLine(r))}">${esc(pill)}</span></span>`;
}
const RECEIPT_METHOD_LABEL = { cash: 'Cash', giftcard: 'Gift card', voucher: 'Voucher', account: 'Account' };

/**
 * What happened to this bill, short (owner, 2026-12-10: "a full refund means all
 * understand we cannot refund more, always try to use short forms"). The when,
 * who and why are on the receipt itself.
 */
function receiptStatusLine(r) {
  const status = r.status || 'paid';
  if (status === 'part_refunded' && r.refunded_minor) return `Part refunded · ${money(r.refunded_minor)}`;
  return RECEIPT_STATUS[status] || 'Paid';
}

// ---- Actions --------------------------------------------------------------

document.addEventListener('click', async (e) => {
  const t = e.target;

  // A clickable receipt row (Sales Explorer, Bill Report) opens the viewer.
  const receiptRow = t.closest?.('[data-receipt]');
  if (receiptRow) return showReceipt(receiptRow.dataset.receipt);

  // Export the current report to PDF via the print dialog.
  if (t.hasAttribute?.('data-print-report')) {
    document.body.classList.add('printing-report');
    window.print();
    document.body.classList.remove('printing-report');
    return;
  }

  // ---- Mobile drawer ----
  if (t.closest?.('#rail-toggle')) {
    return setRailOpen(!$('app').classList.contains('rail-open'));
  }
  if (t.id === 'rail-scrim') return setRailOpen(false);

  // A group heading (or its caret) folds its section. Deliberately does NOT
  // close the drawer — folding a section is how you find the view you want.
  const group = t.closest?.('.nav-group');
  if (group) return toggleGroup(group);

  // `closest`, not `t` itself.
  //
  // This read `t.dataset.view` off the clicked element, which worked only while
  // a nav button contained nothing but a bare text node. The moment anything
  // was put inside one — a span, an icon — clicking the words hit the child,
  // which has no data-view, and the press did nothing; clicking the padding
  // around them still worked. That is a nav that responds about one press in
  // three, which is exactly how it was reported.
  const navBtn = t.closest?.('[data-view]');
  if (navBtn) {
    // Picking a view is the end of the errand the drawer was opened for.
    setRailOpen(false);
    // This is a press, which is what lets the screen editor open a window of
    // its own — see spEnterView. A deep link or the back button is not.
    return show(navBtn.dataset.view, { userInitiated: true });
  }

  // ---- Floor designer ----
  if (t.dataset.room) {
    if (dirty && !(await confirmDialog(
      'This room has changes that have not been saved.',
      { title: 'Leave without saving?', confirmLabel: 'Discard changes', danger: true }
    ))) return;
    activeRoom = Number(t.dataset.room);
    selected = null;
    markDirty(false);
    return loadFloor();
  }
  if (t.id === 'save-floor') return saveFloor();
  if (t.closest && t.closest('#floor-undo')) return floorHistGo(-1);
  if (t.closest && t.closest('#floor-redo')) return floorHistGo(1);
  if (t.closest && t.closest('#floor-discard')) {
    if (!(await confirmDialog('Every change since the last save goes.', { title: 'Discard changes?', confirmLabel: 'Discard', danger: true }))) return;
    markDirty(false);
    return loadFloor();
  }
  if (t.id === 'add-room') {
    return modal(
      'New room',
      [{ name: 'name', label: 'Room name', placeholder: 'Main Floor, Terrace, Snug' }],
      async (d) => {
        const name = String(d.name || '').trim();
        if (!name) throw new Error('A room needs a name.');
        await api('/floor/rooms', { method: 'POST', body: JSON.stringify({ name }) });
        await loadFloor();
        toast('Room added.');
      }
    );
  }
  // Rename or delete the room on screen (Pontardawe RFC, 2026-11-30: "ability
  // to delete locations on the table designer, or update location name"). Both
  // were only reachable inside Size & colours before.
  if (t.id === 'rename-room') {
    const room = floor.find((r) => r.id === activeRoom);
    if (!room) return toast('Create a room first.', 'warn');
    return modal(
      'Rename room',
      [{ name: 'name', label: 'Room name', value: room.name, placeholder: 'Bar, Lounge, Function room' }],
      async (d) => {
        const name = String(d.name || '').trim();
        if (!name) throw new Error('A room needs a name.');
        if (name === room.name) return;
        await api('/floor/rooms/' + room.id, { method: 'PUT', body: JSON.stringify({ name }) });
        await loadFloor();
        toast('Room renamed.');
      }
    );
  }
  if (t.id === 'delete-room') {
    const room = floor.find((r) => r.id === activeRoom);
    if (!room) return toast('Create a room first.', 'warn');
    const count = room.tables.length;
    if (!(await confirmDialog(
      count
        ? `Delete "${room.name}" and its ${count} table${count === 1 ? '' : 's'}? Bills already paid are kept in your reports.`
        : `Delete "${room.name}"?`,
      { title: 'Delete room', confirmLabel: 'Delete room', danger: true }
    ))) return;
    try {
      await api('/floor/rooms/' + room.id, { method: 'DELETE' });
      activeRoom = null;
      selected = null;
      markDirty(false);
      await loadFloor();
      toast('Room deleted.');
    } catch (e) {
      toast(e.message, 'error');
    }
    return;
  }
  if (t.id === 'draw-room') {
    if (drawing()) return stopLasso(true);
    return startLasso();
  }

  if (t.id === 'draw-room-done') return stopLasso(true);
  if (t.id === 'draw-cancel') return stopLasso(false);

  if (t.id === 'draw-undo') {
    if (!drawing() || !lasso.points.length) return;
    lasso.points.pop();
    return drawRoom();
  }

  if (t.id === 'room-shape') {
    if (!activeRoom) return toast('Create a room first.', 'warn');
    return editRoomShape();
  }
  if (t.id === 'add-table') {
    if (!activeRoom) return toast('Create a room first.', 'warn');

    // The next free number across the whole venue, not just this room: table
    // numbers are unique per venue, so suggesting "1" in a second room only
    // produces a rejection.
    const used = new Set();
    floor.forEach((r) => (r.tables || []).forEach((tb) => used.add(Number(tb.table_number))));
    let suggested = 1;
    while (used.has(suggested)) suggested += 1;

    return modal(
      'Add a table',
      [
        { name: 'table_number', label: 'Table number', type: 'number', value: suggested },
        {
          name: 'name',
          label: 'Name a customer sees (optional)',
          placeholder: 'Window, Snug 2, Booth A',
        },
        { name: 'seats', label: 'Seats', type: 'number', value: 4 },
      ],
      async (d) => {
        const num = parseInt(d.table_number, 10);
        if (!num || num < 1) throw new Error('Give the table a number.');
        const name = String(d.name || '').trim();
        await api('/floor/tables', {
          method: 'POST',
          body: JSON.stringify({
            room_id: activeRoom,
            table_number: num,
            name: name || null,
            pos_x: 1, pos_y: 1, width: 2, height: 2,
            seats: Math.max(1, parseInt(d.seats, 10) || 4),
            shape: 'rect',
          }),
        });
        await loadFloor();
        toast('Table ' + num + ' added.');
      }
    );
  }

  // ---- Generic programming CRUD ----
  if (t.dataset.del && t.dataset.id) {
    if (!(await confirmDialog('This cannot be undone.',
      { title: 'Delete this?', confirmLabel: 'Delete', danger: true }))) return;
    await api(`/${t.dataset.del}/${t.dataset.id}`, { method: 'DELETE' });
    return render();
  }
  if (t.dataset.add) {
    const cfg = CRUD[t.dataset.add];
    if (cfg.choices) await cfg.choices();
    const seed = cfg.prefill ? await cfg.prefill(null) : {};
    return modal(`Add ${cfg.title}`, crudModalFields(cfg, seed), async (d) => {
      const problem = cfg.check ? cfg.check(d) : null;
      if (problem) throw new Error(problem);
      const created = await api(`/${cfg.path}`, {
        method: 'POST',
        body: JSON.stringify(crudPayload(cfg, d)),
      });
      // Anything kept in a second table is written after the row exists,
      // because it is keyed by the id the insert has just handed back. A deal
      // and its products cannot be saved in one request without the CRUD
      // factory knowing about join tables, which is a much larger change for
      // one screen.
      if (cfg.afterSave && created?.id) await cfg.afterSave(created.id, d);
      return created;
    });
  }
  // A modifier group's answers are a grid of buttons, so they are laid out in
  // the screen editor rather than in a form of their own. The editor cannot be
  // pointed at a screen until it has loaded, so the id is left for it to pick
  // up — see spOpenScreen in screens.js.
  if (t.dataset.editAnswers) {
    // Straight into the editor window, rather than into the tab and then out
    // to the window: a manager who presses "Edit answers" wants the grid, and
    // the two-step version put the Modifiers page behind them for no reason.
    // `spPopOut` returns false when the browser blocked it, and then the
    // ordinary in-tab route is exactly what it always was.
    // Never a second window on a phone or in the new back office's phone
    // layout: it opened the classic shell there.
    const phone = window.matchMedia && window.matchMedia('(max-width: 760px), (pointer: coarse) and (max-width: 1194px)').matches;
    if (!phone && typeof spPopOut === 'function' && spWantsOwnWindow()) {
      if (spPopOut(t.dataset.editAnswers)) return;
    }
    spOpenScreen(t.dataset.editAnswers);
    show('screens');
    return;
  }

  if (t.dataset.edit && CRUD[t.dataset.edit]) {
    const cfg = CRUD[t.dataset.edit];
    // Re-fetch the list and pick the row rather than adding a per-row GET the
    // server does not have — these tables are small.
    const rows = await api(`/${cfg.path}`);
    const row = rows.find((r) => String(r.id) === String(t.dataset.id));
    if (!row) return;
    if (cfg.choices) await cfg.choices();
    const full = cfg.prefill ? { ...row, ...(await cfg.prefill(row)) } : row;
    return modal(`Edit ${cfg.title}`, crudModalFields(cfg, full), async (d) => {
      const problem = cfg.check ? cfg.check(d) : null;
      if (problem) throw new Error(problem);
      const saved = await api(`/${cfg.path}/${row.id}`, {
        method: 'PUT',
        body: JSON.stringify(crudPayload(cfg, d)),
      });
      if (cfg.afterSave) await cfg.afterSave(row.id, d);
      return saved;
    });
  }
  if (t.id === 'ex-run') return loadExplorer();

  if (t.id === 'ts-run') return loadTimesheets();

  // Somebody forgets to clock out and goes home; without this the row runs for
  // ever and the week's total is nonsense. Every edit is stamped by the server,
  // and an edited row says so on the page.
  if (t.dataset.editShift) {
    const rows = await api('/timesheets');
    const row = rows.find((r) => String(r.id) === String(t.dataset.editShift));
    if (!row) return;
    // <input type="datetime-local"> wants local wall-clock time with no zone.
    const local = (iso) => {
      if (!iso) return '';
      const d = new Date(iso);
      const pad = (n) => String(n).padStart(2, '0');
      return (
        d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
        'T' + pad(d.getHours()) + ':' + pad(d.getMinutes())
      );
    };
    return modal(
      'Correct ' + (row.staff_name || 'this shift'),
      [
        {
          name: 'clocked_in_at',
          label: 'Clocked in',
          type: 'datetime-local',
          value: local(row.clocked_in_at),
        },
        {
          name: 'clocked_out_at',
          label: 'Clocked out \u2014 leave empty to reopen the shift',
          type: 'datetime-local',
          value: local(row.clocked_out_at),
        },
        { name: 'note', label: 'Why it was corrected', value: row.note || '' },
      ],
      (d) =>
        api('/timesheets/' + row.id, {
          method: 'PUT',
          body: JSON.stringify({
            clocked_in_at: d.clocked_in_at ? d.clocked_in_at.replace('T', ' ') : null,
            clocked_out_at: d.clocked_out_at ? d.clocked_out_at.replace('T', ' ') : null,
            note: d.note || null,
          }),
        })
    );
  }

  if (t.dataset.delShift && await confirmDialog('Delete this shift? The hours go with it.')) {
    await api('/timesheets/' + t.dataset.delShift, { method: 'DELETE' });
    return loadTimesheets();
  }

  if (t.dataset.delProduct && await confirmDialog('Delete this product?')) {
    await api(`/products/${t.dataset.delProduct}`, { method: 'DELETE' });
    // Asked from inside the product's own sheet: that sheet is for nothing now.
    if (t.closest('#modal-root')) $('modal-root').innerHTML = '';
    return loadProducts();
  }
  // Deleting removes the person; their past sales keep the name that was
  // printed on them. "Retire" (the Active switch) is the softer option, and the
  // prompt says so, because this is the button a manager reaches for first.
  if (
    t.dataset.delStaff &&
    await confirmDialog(
      'Delete this staff member?\n\n' +
        'Their PIN stops working immediately. Sales they have already rung up ' +
        'keep their name. To stop them signing on but keep the record tidy, ' +
        'edit them and clear "Active" instead.'
    )
  ) {
    await api(`/staff/${t.dataset.delStaff}`, { method: 'DELETE' });
    return loadStaff();
  }

  if (t.dataset.pause) {
    const office = t.dataset.pause;
    return modal(
      'Pause this office',
      [{ name: 'reason', label: 'Reason (shown to the office)', value: 'Non-payment' }],
      async (d) => {
        const reason = String(d.reason || '').trim();
        if (!reason) throw new Error('Say why, so the office can be told.');
        await api(`/admin/offices/${office}/status`, {
          method: 'POST',
          body: JSON.stringify({ status: 'paused', reason }),
        });
        await loadOffices();
      }
    );
  }
  if (t.dataset.managers) {
    const office = t.dataset.managers;
    const people = await api(`/admin/offices/${office}/managers`);
    const home = people.filter((p) => p.home);
    const linked = people.filter((p) => !p.home);
    return modal(
      `Who manages ${t.dataset.managersName || 'this site'}`,
      [
        ...linked.map((p) => ({
          name: `keep_${p.user_id}`,
          type: 'checkbox',
          value: 1,
          label: `${p.name} <${p.email}>${p.home_office ? ` — from ${p.home_office}` : ''}`,
          hint: 'Untick to stop this login managing this site. Its own office is not affected.',
        })),
        {
          name: 'add_email',
          label: 'Also let this login manage this site (its email)',
          type: 'email',
          hint: home.length
            ? `This site's own logins: ${home.map((p) => p.name).join(', ')}. `
              + 'A linked login gets a Site drop-down in the back office.'
            : 'A linked login gets a Site drop-down in the back office.',
        },
      ],
      async (d) => {
        for (const p of linked) {
          if (!Number(d[`keep_${p.user_id}`])) {
            await api(`/admin/offices/${office}/managers/${p.user_id}`, { method: 'DELETE' });
          }
        }
        const email = String(d.add_email || '').trim();
        if (email) {
          await api(`/admin/offices/${office}/managers`, {
            method: 'POST',
            body: JSON.stringify({ email }),
          });
        }
        await loadOffices();
      }
    );
  }
  if (t.dataset.licences) {
    const office = t.dataset.licences;
    const name = t.dataset.licencesName || 'this office';

    // Every app, not just tills. Fetched first so the boxes show what the venue
    // actually has rather than blanks that would wipe the other three on save.
    let current = { limits: {}, kinds: ['till', 'kitchen', 'display', 'express'], labels: {} };
    try {
      current = await api(`/admin/offices/${office}/licence-limits`);
    } catch {
      // A server without the migration: fall back to the till-only box, which
      // is what it can still honour.
    }

    const labels = current.labels || {};
    const fields = (current.kinds || []).map((kind) => ({
      name: kind,
      // Vesopa Go is offered, not assumed: blank there is none at all.
      label: kind === 'go'
        ? `${labels[kind] || kind}s at once (blank = not licensed)`
        : `${labels[kind] || kind}s at once (blank for no limit)`,
      type: 'number',
      value: current.limits?.[kind] ?? '',
    }));

    return modal(
      `Licences — ${name}`,
      fields,
      async (d) => {
        const body = {};
        // '' is "no limit" and is sent as null, which DELETES the row. Zero is
        // a different thing entirely -- it means the venue may run none.
        for (const kind of current.kinds) body[kind] = d[kind] === '' ? null : d[kind];
        await api(`/admin/offices/${office}/licence-limits`, {
          method: 'PUT',
          body: JSON.stringify(body),
        });
        await loadOffices();
      }
    );
  }

  if (t.dataset.licenceKey) {
    const office = t.dataset.licenceKey;
    return modal(
      'Issue a licence key',
      [
        {
          name: 'kind',
          label: 'Which app',
          type: 'select',
          options: [
            { value: 'till', label: 'Till' },
            { value: 'kitchen', label: 'Kitchen screen' },
            { value: 'display', label: 'Customer display' },
            { value: 'express', label: 'Express kiosk' },
            { value: 'go', label: 'Vesopa Go' },
          ],
          value: 'till',
        },
        { name: 'label', label: 'What it is for (e.g. "Bar till")', value: '' },
      ],
      async (d) => {
        const r = await api(`/admin/offices/${office}/licence-keys`, {
          method: 'POST',
          body: JSON.stringify({ kind: d.kind, label: d.label || null }),
        });
        // Shown once and never again: only a hash is kept, so there is nothing
        // to look it up from later. Saying so here is the whole warning.
        await modal(
          'Copy this key now',
          [{ name: 'key', label: 'It cannot be shown again', value: r.key, readonly: true }],
          async () => {}
        );
        await loadOffices();
      }
    );
  }
  if (t.dataset.resume) {
    await api(`/admin/offices/${t.dataset.resume}/status`, {
      method: 'POST',
      body: JSON.stringify({ status: 'active' }),
    });
    return loadOffices();
  }
  if (t.dataset.paid) {
    await api(`/admin/invoices/${t.dataset.paid}/paid`, { method: 'POST' });
    return loadBilling();
  }

  if (t.id === 'sweep') {
    const r = await api('/admin/invoices/sweep-overdue', { method: 'POST' });
    toast(`${r.marked_overdue} invoice(s) flagged overdue.`);
    return loadBilling();
  }

  if (t.id === 'add-office') {
    // Modules are ticked here so a venue starts with what it was sold. A
    // server without modules yet just offers none.
    const catalogue = await api('/admin/modules').catch(() => []);
    return modal('New office', [
      { label: 'Office name', name: 'name', required: true },
      { label: 'Contact email (their sign-in)', name: 'contact_email', type: 'email', required: true },
      { label: 'Password', name: 'password', type: 'password', required: true },
      { label: 'Plan', name: 'plan' },
      { label: 'Recurring charge (£)', name: 'amount', type: 'number', value: '0' },
      { label: 'Billed', name: 'interval_unit', type: 'select', options: ['month', 'year'] },
      ...catalogue.map((m) => ({
        label: `${m.label}${m.price_minor ? ` (+${money(m.price_minor)} a month)` : ''}`,
        name: `module_${m.key}`,
        type: 'checkbox',
        value: 0,
        hint: m.summary,
      })),
    ], async (d) => {
      const made = await api('/admin/offices', {
        method: 'POST',
        body: JSON.stringify({
          ...d,
          amount_minor: Math.round(parseFloat(d.amount || '0') * 100),
          modules: catalogue.filter((m) => Number(d[`module_${m.key}`])).map((m) => m.key),
        }),
      });
      // Back office sign-in needs auth.vesopa.com to let the owner in: say
      // whether that worked, so a failure is not found by the venue first.
      if (made?.access?.ok) {
        toast(`Office created. ${d.contact_email} can sign in to the back office and every Vesopa app.`);
      } else if (made?.access) {
        toast(`Office created, but auth.vesopa.com did not let ${d.contact_email} into the back office (${made.access.message}). Press Let in on the venue in admin.vesopa.com.`, 'error');
      }
      return made;
    });
  }

  if (t.dataset.officeModules) {
    const office = t.dataset.officeModules;
    const list = await api(`/admin/offices/${office}/modules`);
    const fields = [];
    for (const m of list) {
      fields.push({ type: 'section', key: m.key, label: m.label, hint: m.summary });
      fields.push({ label: 'Part of this venue\'s system', name: `allowed_${m.key}`, type: 'checkbox', value: m.allowed ? 1 : 0,
        hint: m.allowed && !m.enabled ? 'Added, but the venue has switched it off.' : '' });
      fields.push({ label: 'Monthly price (£)', name: `price_${m.key}`, type: 'number',
        value: m.own_price ? (m.price_minor / 100).toFixed(2) : '',
        hint: `Blank charges the default, ${money(m.default_price_minor)}. 0 is free. Added to the venue's invoice while the module is part of its system.` });
      fields.push({ label: 'Promo code', name: `promo_${m.key}`, value: m.promo ? m.promo.code : '',
        hint: m.promo ? `${m.promo.label}${m.promo.applies ? '' : ' (finished)'}. Clear it to remove.` : 'Optional.' });
    }
    return modal(`Modules — ${t.dataset.officeModulesName || 'venue'}`, fields, async (d) => {
      const modules = {};
      for (const m of list) {
        const pounds = String(d[`price_${m.key}`] ?? '').trim();
        modules[m.key] = {
          allowed: !!Number(d[`allowed_${m.key}`]),
          price_minor: pounds === '' ? null : Math.round(parseFloat(pounds) * 100),
        };
        const code = String(d[`promo_${m.key}`] ?? '').trim();
        if (code !== (m.promo ? m.promo.code : '')) modules[m.key].promo_code = code;
      }
      await api(`/admin/offices/${office}/modules`, { method: 'PUT', body: JSON.stringify({ modules }) });
      toast('Modules saved.');
      if (currentView === 'admin_modules') await loadAdminModules();
      else await loadOffices();
    });
  }

  if (t.id === 'module-promo-add') {
    const catalogue = await api('/admin/modules');
    return modal('New promo code', [
      { label: 'Code (what you give the venue)', name: 'code', required: true },
      { label: 'Description (for you)', name: 'description' },
      { label: 'Which module', name: 'module', type: 'select',
        options: [{ value: '', label: 'Any module' }, ...catalogue.map((m) => ({ value: m.key, label: m.label }))] },
      { label: 'Percent off', name: 'percent_off', type: 'number', hint: 'Fill this or Amount off, not both. 100 makes it free.' },
      { label: 'Amount off (£ a month)', name: 'amount_off', type: 'number' },
      { label: 'For how many months', name: 'months', type: 'number', hint: 'Blank keeps the discount for ever.' },
      { label: 'Last day it can be used', name: 'expires_on', type: 'date', hint: 'Venues that already have it keep it after this date.' },
      { label: 'How many venues can use it', name: 'max_uses', type: 'number', hint: 'Blank for no limit.' },
    ], async (d) => {
      await api('/admin/module-promos', {
        method: 'POST',
        body: JSON.stringify({
          ...d,
          amount_off_minor: String(d.amount_off || '').trim() === '' ? null : Math.round(parseFloat(d.amount_off) * 100),
        }),
      });
      toast('Promo code created.');
      if (currentView === 'admin_modules') await loadAdminModules();
    });
  }


  // Shared customer form, used by both add and edit. Discount value is a whole
  // percent for `percent`, or pence for `amount` — matching the till.
  const customerFields = (c = {}) => [
    { label: 'Name', name: 'name', required: true, value: c.name ?? '' },
    { label: 'Phone', name: 'phone', value: c.phone ?? '' },
    { label: 'Email', name: 'email', type: 'email', value: c.email ?? '' },
    // The scheme is the customer's group and their rewards. Offered only when
    // the venue has schemes; "None" prices them by the Loyalty settings.
    ...(customerSchemes.length ? [{
      label: 'Loyalty scheme',
      name: 'scheme_id',
      type: 'select',
      options: [{ value: '', label: 'None' }, ...customerSchemes
        .filter((s) => s.active || String(s.id) === String(c.scheme_id))
        .map((s) => ({ value: String(s.id), label: `${s.name}${s.summary ? ` (${s.summary})` : ''}` }))],
      value: c.id
        ? (c.scheme_id == null ? '' : String(c.scheme_id))
        : String((customerSchemes.find((s) => s.is_default && s.active) || {}).id ?? ''),
    }] : []),
    {
      label: 'Loyalty card number',
      name: 'card_number',
      value: c.card_number ?? '',
      hint: 'The whole number on the card, prefix and all. The membership number is the rest: 999800001 is member 00001.',
    },
    { label: 'Discount type', name: 'discount_type', type: 'select', options: ['none', 'percent', 'amount'], value: c.discount_type ?? 'none' },
    { label: 'Discount value (% or pence)', name: 'discount_value', type: 'number', value: c.discount_value ?? 0 },
    { label: 'Loyalty points', name: 'points_balance', type: 'number', value: c.points_balance ?? 0 },
    { label: 'Membership expires (blank = none)', name: 'membership_expiry', type: 'date', value: c.membership_expiry ? String(c.membership_expiry).slice(0, 10) : '' },
    // A face, cropped round, shown on the till the moment the card is scanned.
    // "To confirm it's the right person" — a membership card is a bearer
    // token, and without this the only check a venue has is whether somebody
    // knows the name on it.
    {
      label: 'Photo',
      name: 'photo_url',
      type: 'image',
      // Square, and rounded off by whatever draws it. `CROP_SHAPES` has no
      // circle — a circular crop would only mean storing a square with the
      // corners thrown away, which is worse for anything that later wants the
      // whole face.
      crop: 'square',
      endpoint: '/api/customer-photo',
      value: c.photo_url ?? '',
      hint: 'Shown on the till when this member is scanned, so staff can see '
        + 'they are serving the right person.',
    },
    { label: 'Happy to get offers by email', name: 'marketing_opt_in', type: 'checkbox', value: c.marketing_opt_in ? 1 : 0 },
    { label: 'Address line 1', name: 'address_line1', value: c.address_line1 ?? '' },
    { label: 'Address line 2', name: 'address_line2', value: c.address_line2 ?? '' },
    { label: 'Town', name: 'town', value: c.town ?? '' },
    { label: 'Postcode', name: 'postcode', value: c.postcode ?? '' },
    { label: 'Notes', name: 'notes', value: c.notes ?? '' },
  ];
  const customerPayload = (d) => ({
    ...d,
    discount_value: parseInt(d.discount_value || '0', 10),
    points_balance: parseInt(d.points_balance || '0', 10),
    // An empty date field must clear the membership, not send "".
    membership_expiry: d.membership_expiry || null,
  });

  // The till's six kitchen slots, plus the receipt printer at the end.
  //
  // Six kitchen stations and no more: offering a seventh would let a manager
  // route food to a station no terminal can print to, and the failure would
  // show up in a kitchen at service rather than in this form.
  //
  // The receipt printer is a routing target too, because a counter often wants
  // its own ticket for an item — a coffee the barista behind the till makes —
  // and the alternative was a kitchen printer pointed at the counter.

  /** The pre-numbering routing names, as the station they now mean. */
  const legacyStation = (route) => {
    const key = String(route ?? '').trim().toLowerCase();
    return key === 'kitchen' ? 'kp1' : key === 'bar' ? 'kp2' : key;
  };

  /**
   * The choices for a list box, as {value,label} pairs, with a blank first
   * entry so "not set yet" stays sayable. Anything the product already holds
   * that is no longer in the list is added back on the end: a department that
   * was renamed or deleted must not silently re-file every product under it
   * the next time somebody opens the form to change a price.
   */
  /**
   * The list's own spelling of a name the product holds, when they differ only
   * in case or spacing ("Beers " against "Beers"): that is the same
   * department, and showing it as "(no longer listed)" on a phone was the
   * owner's screenshot, 2026-12-10.
   */
  const fold = (v) => String(v ?? '').trim().replace(/\s+/g, ' ').toLowerCase();
  const listed = (values, current) => {
    if (current === undefined || current === null || current === '') return current;
    const hit = values.find((v) => v !== undefined && v !== null && fold(v) === fold(current));
    return hit === undefined ? current : hit;
  };

  const pickList = (values, current, blank = 'Please select…') => {
    const options = [{ value: '', label: blank }];
    const seen = new Set();
    for (const v of values) {
      if (v === undefined || v === null || v === '' || seen.has(String(v))) continue;
      seen.add(String(v));
      options.push({ value: v, label: v });
    }
    if (current && !seen.has(String(current))) {
      // Kept, and named plainly: "(no longer listed)" read as a fault on a
      // phone (owner's recordings, 2026-12-10). It is the product's own value.
      options.push({ value: current, label: String(current) });
    }
    return options;
  };

  /*
   * THE PRODUCT FORM, IN STEPS (2026-10-01).
   *
   * "When creating a product can we copy Newbridge where it is in stages and
   * all fits on the screen instead of scrolling down." Newbridge's six tabs
   * (Product Details, Stock Control, Modifiers, Printing, Child Products,
   * Information) with an Allergens step before Information, as the owner
   * asked, and a Review step at the end. Each section below is one step; see
   * setupWizard for how they are shown.
   */
  const productFields = (p = {}) => [
    { type: 'section', key: 'details', label: 'Product details', hint: 'What it is called, where it is filed and what it costs.' },
    // No PLU field. The number still exists and still matters — the till
    // indexes by it and order lines reference it — but it is the server's job
    // to allocate, not a question to ask somebody adding a bottle of coke.
    // See POST /products, which fills in the next free one.
    { label: 'Name', name: 'product_name', required: true, value: p.product_name ?? '' },
    {
      label: 'Short description',
      name: 'short_description',
      placeholder: 'e.g. Crisp Italian lager, 5%',
      value: p.short_description ?? '',
    },
    {
      label: 'Department',
      name: 'department_name',
      type: 'select',
      options: pickList(
        productRefs.departments.map((d) => d.department_name),
        listed(productRefs.departments.map((d) => d.department_name), p.department_name)
      ),
      value: listed(productRefs.departments.map((d) => d.department_name), p.department_name) ?? '',
    },
    {
      label: 'Sub Department',
      name: 'group_name',
      type: 'select',
      options: pickList(
        productRefs.groups.map((g) => g.group_name),
        listed(productRefs.groups.map((g) => g.group_name), p.group_name)
      ),
      value: listed(productRefs.groups.map((g) => g.group_name), p.group_name) ?? '',
    },
    // `money`, not `number`: a bare number input steps in whole units, so the
    // browser rejected £2.05 and offered the two "nearest valid values", 2 and
    // 3. Every price with pence in it was unenterable.
    { label: 'Price 1 (£)', name: 'price', type: 'money', value: p.price ?? 0 },
    {
      label: 'VAT rate',
      name: 'tax_percentage',
      type: 'select',
      // Built from the rates set up under Programming › Tax, so a venue picks
      // "20% Standard Rate" rather than typing a number that has to match one.
      options: (() => {
        const rates = productRefs.tax.map((t) => ({
          value: String(Number(t.percentage)),
          label: t.name ? `${Number(t.percentage)}% ${t.name}` : `${Number(t.percentage)}%`,
        }));
        const current = p.tax_percentage ?? '';
        if (!rates.length) return pickList(['0', '5', '20'], String(Number(current || 0)));
        if (current !== '' && !rates.some((r) => r.value === String(Number(current)))) {
          rates.push({
            value: String(Number(current)),
            label: `${Number(current)}% (no longer listed)`,
          });
        }
        return rates;
      })(),
      value: String(Number(p.tax_percentage ?? 20)),
    },
    {
      label: 'Barcode',
      name: 'barcode',
      type: 'barcode',
      hint: 'Scan it in, type it, or Generate a store barcode for your own labels.',
      value: p.barcode || '',
    },
    // Blank is not zero. A level left empty means "this product has no special
    // price here, charge Price 1", and the till falls back — so a venue can put
    // a happy-hour price on the six drinks it applies to and leave the other
    // four hundred products alone.
    ...priceLevelFields(p),
    {
      label: 'Sold by weight — the price is per kg',
      name: 'is_weighted',
      type: 'checkbox',
      value: p.is_weighted ?? 0,
    },
    {
      label: 'Type the weight in at the till',
      name: 'manual_weight',
      type: 'checkbox',
      hint: 'For a weighed product: the till asks for the weight when it is rung up.',
      value: p.manual_weight ?? 0,
    },
    /*
     * "Set a check box on a product (Renews membership)."
     *
     * Which lines on a bill move a member's expiry forward when the bill is
     * paid. Any number of products may carry it, which is the whole reason it
     * lives here rather than as one PLU named in the loyalty settings: a club
     * sells full, concession, junior and social memberships, and those are
     * four products with four prices and one meaning.
     *
     * The date it renews TO is the club's, not the product's — set once under
     * Loyalty › Membership, because a season ends on one night for everybody
     * and four products disagreeing about which night is a support call.
     *
     * The fee is an ordinary line and goes through tendering with the rest of
     * the bill, so it carries this product's VAT rate and department and lands
     * in the Z report. Nothing is renewed until the bill is actually settled:
     * a renewal recorded when the key is pressed is a renewal a voided bill
     * leaves behind.
     */
    // "A product setting to enable price input box. For example Open Food, a
    // box pops up asking how much to sell for and staff will leave a note for
    // what it's for." The price above is then only a suggestion the box opens
    // with; zero opens it empty.
    {
      label: 'Ask the price at the till (open price)',
      name: 'open_price',
      type: 'checkbox',
      hint: 'For things like “Open Food”: the till asks how much to charge each time it is rung up.',
      value: p.open_price ?? 0,
    },
    {
      label: 'Ask what it was for',
      name: 'open_price_note',
      type: 'checkbox',
      hint: 'For an open price product: staff type a short note, which is kept on the bill and the receipt.',
      value: p.open_price_note ?? 1,
    },
    // Nicky (2026-10-30): drinks bought for staff "off customers" were a scam
    // nobody could check. A staff item prints a slip with a code when it is
    // paid for, and the drink is poured when that code is scanned, once.
    {
      label: 'Staff item — print a slip with a code to redeem later',
      name: 'staff_item',
      type: 'checkbox',
      hint: 'For drinks bought for staff: paying for it prints a slip with a barcode and code. The member of staff scans or types the code at the till to have their drink, and it can only be used once.',
      value: p.staff_item ?? 0,
    },
    {
      label: 'Renews membership — paying for this moves the member’s expiry on',
      name: 'renews_membership',
      type: 'checkbox',
      value: p.renews_membership ?? 0,
    },
    {
      // Deliberately worded as what it *does* rather than what it is called.
      // "Is a modifier" is the venue's phrase and means nothing to the person
      // who has to tick it eighteen months from now, and the field above it is
      // the other, different modifier feature — the questions a product asks.
      // Two things called "modifier" on one form need the sentence.
      label: 'Can only be sold attached to another item',
      name: 'is_modifier',
      type: 'checkbox',
      hint:
        'For things like “No ice” or “Extra shot”. On the till, pick the item ' +
        'on the bill first, then tap this — it goes underneath it. It cannot ' +
        'be rung up on its own.',
      value: p.is_modifier === undefined ? 0 : p.is_modifier,
    },
    { type: 'section', key: 'stock', label: 'Stock control', hint: 'How it is bought, what it costs and what it earns. Counts change in Stock Control, never here.' },
    // STOCK. It used to be a bare "Stock" number that saved straight onto the
    // product -- skipping the ledger, and turning an untracked product into a
    // tracked 0 every time it was opened and saved. Counts change in Stock
    // Levels now; this is how the product is BOUGHT and what it COSTS
    // (2026-09-22: "can't attach a supplier", "add stock info from the list").
    {
      label: 'Case size',
      name: 'pack_size_id',
      type: 'select',
      value: p.pack_size_id ?? '',
      options: [{ value: '', label: 'No case size' }].concat((productRefs.packs || []).map((k) => ({
        value: k.id, label: `${k.name}${Number(k.units) > 1 ? ` — ${Number(k.units)} units` : ''}`,
      }))),
      hint: 'Only products with a case size appear on a stock take.',
    },
    {
      label: 'Supplier',
      name: 'supplier_id',
      type: 'select',
      value: p.supplier_id ?? '',
      options: [{ value: '', label: 'None' }].concat((productRefs.suppliers || [])
        .filter((s) => s.active || String(s.id) === String(p.supplier_id))
        .map((s) => ({ value: s.id, label: s.name }))),
      hint: (productRefs.suppliers || []).length ? '' : 'No suppliers yet — add them under Stock Control → Suppliers.',
    },
    { label: 'Cost of one case (£)', name: 'pack_cost', type: 'money', value: p.pack_cost ?? '', hint: 'Sets the unit cost from the case. Leave blank to type the unit cost.' },
    { label: 'Unit cost (£)', name: 'cost_price', type: 'money', value: p.cost_price ?? '' },
    { label: 'Target GP %', name: 'target_gp', type: 'number', value: p.target_gp ?? '', placeholder: '70' },
    { label: 'GP calculator', name: '_gp', type: 'gp', mount: mountGpCalculator },
    { label: 'Supplier code', name: 'supplier_code', value: p.supplier_code ?? '', placeholder: 'Their product code' },
    { label: 'Min stock — reorder below this', name: 'min_stock', type: 'number', value: p.min_stock ?? '' },
    { label: 'Max stock — order up to this', name: 'max_stock', type: 'number', value: p.max_stock ?? '' },
    {
      label: 'Non-stock item — never counted on a stock take',
      name: 'non_stock',
      type: 'checkbox',
      value: p.non_stock ? 1 : 0,
      hint: 'Recipes are built under Stock Control → Recipes.',
    },
    { type: 'section', key: 'modifiers', label: 'Modifiers', hint: 'The questions the till asks when this is rung up, in order.' },
    {
      label: 'Modifiers — the questions this product asks, in order',
      name: 'modifier_group_ids',
      type: 'modifiers',
      options: productRefs.modifierGroups,
      hint:
        'These are the QR menu’s Add Ons too, asked before the item goes ' +
        'in the basket. Prices come from the products on the modifier screen, ' +
        'so one setup serves the till and the menu.',
      value: p.modifier_group_ids || [],
    },
    { type: 'section', key: 'printing', label: 'Printing', hint: 'Which kitchen printers it goes to, and how it shows on the receipt.' },
    {
      label: 'Printer category — blank prints last, under no heading',
      name: 'print_category_id',
      type: 'select',
      value: p.print_category_id ?? '',
      options: [
        { value: '', label: 'No category' },
        ...(productRefs.printCategories || []).map((c) => ({
          value: c.id,
          label: c.name,
        })),
      ],
    },
    {
      label: 'Printers — prints when sold and when saved to a table',
      name: 'printer_routes',
      type: 'stations',
      options: printerStations(),
      // Falls back to the pre-numbering column so a product that has never
      // been re-saved still shows its routing rather than looking unrouted.
      value: p.printer_routes ?? legacyStation(p.printer_route),
    },
    {
      label: 'Show on the customer receipt',
      name: 'print_to_receipt',
      type: 'checkbox',
      // New products default to on. Only an explicit 0 turns it off, so a
      // catalogue imported without the field is not hidden from every bill.
      value: p.print_to_receipt === undefined ? 1 : p.print_to_receipt,
    },
    { type: 'section', key: 'children', label: 'Child products', hint: 'Halves, glasses and singles sold from this product\u2019s stock.' },
    // CHILD PRODUCTS (2026-09-24): "In Newbridge when you create a product and
    // add a stock unit to it, you get another header called child products ...
    // It would be cool if you could add existing products from a list." Both:
    // make new ones here, or link ones that exist. Saved after the product.
    { label: 'Child products — sold from this product’s stock', name: '_children', type: 'children', mount: (root) => mountChildProducts(root, p) },
    { type: 'section', key: 'allergens', label: 'Allergens', hint: 'Shown on the QR menu, the kiosk, kitchen tickets and the customer display.' },
    {
      label: 'Contains',
      name: 'allergens',
      type: 'allergens',
      tiles: true,
      options: productRefs.allergens,
      hint:
        'The fourteen a UK venue has to declare. Leave every box clear and ' +
        'save to record that it contains none of them — a different answer ' +
        'from never having been asked.',
      value: p.allergens || null,
    },
    {
      label: 'May contain traces of',
      name: 'may_contain',
      type: 'allergens',
      tiles: true,
      options: productRefs.allergens,
      value: p.may_contain || null,
    },
    {
      label: 'Suitable for',
      name: 'dietary',
      type: 'allergens',
      tiles: true,
      options: productRefs.dietary,
      value: p.dietary || null,
    },
    { type: 'section', key: 'information', label: 'Information', hint: 'The description, picture and calories customers see on the QR menu and the kiosk.' },
    {
      label: 'Description',
      name: 'description',
      type: 'richtext',
      placeholder: 'Ingredients, serving suggestions, what makes it special…',
      value: p.description || '',
    },
    // No button colour, no button position, no emoji. All three belong to the
    // screen editor now — that is where the layout, the colour, the size, the
    // lettering and the face of every key are set. Two places to style one
    // button meant the one you did not use won, and "button position" was a
    // number a manager had to hold in their head to arrange a grid they could
    // not see.
    //
    // The columns are not gone and are not cleared: a save that does not
    // mention a field leaves it alone (see PUT /products/:id). button_position
    // still orders the built-in Default screen for venues that have programmed
    // nothing, and a product's emoji is still the face a key falls back to.
    // The sale-grid button gives a product picture a wide band under the name
    // (see _image() in vesopa_epos/lib/ui/sale_page.dart), unlike a department's
    // square category button — so this one crops to 16:9, not square.
    { label: 'Image', name: 'image_url', type: 'image', crop: 'landscape', value: p.image_url ?? '' },
    { label: 'Calories (kcal)', name: 'calories', type: 'number', value: p.calories ?? '', placeholder: 'e.g. 450' },
    {
      label: 'Add to a till page',
      name: '_place_screen',
      type: 'select',
      value: '',
      options: [{ value: '', label: productRefs.salePages.length ? 'Not now' : 'No sale pages yet' }]
        .concat(productRefs.salePages.map((x) => ({ value: x.id, label: x.name }))),
      hint: 'Puts a key for it in the first free space on that page, so it is ready to sell.',
    },
  ];

  /**
   * The questions, saved after the product itself.
   *
   * A separate call because it is a separate table with its own ordering, and
   * because a product must be saved before it can be keyed off — a new one has
   * no PLU until the server allocates it.
   *
   * A failure here is reported rather than swallowed: silently keeping the
   * price change and dropping the modifier wiring is exactly the false success
   * the reference back office shows, where "updated successfully" appears over
   * a modifier that was never attached.
   */
  const saveModifiers = async (plu, data) => {
    if (!plu || data.modifier_group_ids === undefined) return;
    const ids = []
      .concat(data.modifier_group_ids)
      .filter((n) => String(n ?? '').trim() !== '')
      .map((n) => Number(n))
      .filter(Number.isFinite);
    await api(`/products/${plu}/modifiers`, {
      method: 'PUT',
      body: JSON.stringify({ group_ids: ids }),
    });
  };

  /**
   * "Add to a till page", the form's last question. After everything else, so
   * a product that failed to save is never put on a till. A full page is said
   * rather than thrown: the product itself saved, and that must not read as a
   * failure.
   */
  const placeOnPage = async (plu, d) => {
    const screen = d._place_screen;
    delete d._place_screen;
    if (!screen || plu == null) return;
    try {
      const r = await api(`/screens/${screen}/place-product`, {
        method: 'POST',
        body: JSON.stringify({ plu_id: Number(plu) }),
      });
      toast(r.already ? `Already on ${r.name}.` : `Added to ${r.name}.`);
    } catch (err) {
      toast(`Product saved, but not added to the page: ${err.message}`, 'error');
    }
  };

  if (t.id === 'add-product') {
    return modal('Add product', productFields(), async (d) => {
      const kids = d._children;
      delete d._children;
      const place = d._place_screen;
      delete d._place_screen;
      checkChildPlan(kids);
      const made = await api('/products', { method: 'POST', body: JSON.stringify(d) });
      await saveModifiers(made.pluid, d);
      await saveProductStock(made.id, d, {});
      await saveChildProducts(made, d, kids);
      await placeOnPage(made.pluid, { _place_screen: place });
    }, { wizard: true });
  }
  if (t.dataset.stockInfo) return skOpenStockInfo(t.dataset.stockInfo);
  if (t.dataset.editProduct) {
    const p = await api(`/products/${t.dataset.editProduct}`);
    const attached = await api(`/products/${p.pluid}/modifiers`).catch(() => []);
    p.modifier_group_ids = attached.map((g) => g.id);
    return modal('Edit product', productFields(p), async (d) => {
      const kids = d._children;
      delete d._children;
      const place = d._place_screen;
      delete d._place_screen;
      checkChildPlan(kids);
      await api(`/products/${p.id}`, { method: 'PUT', body: JSON.stringify(d) });
      await saveModifiers(p.pluid, d);
      await saveProductStock(p.id, d, p);
      await saveChildProducts(p, d, kids);
      await placeOnPage(p.pluid, { _place_screen: place });
    }, {
      wizard: true,
      // The row's other buttons, here too: on a phone the card has only Edit
      // (owner, 2026-12-10: "edit button may be one button and once tapped
      // then it might open a new sheet from the bottom").
      // Icon and word on a computer; on a phone the icons alone, beside the
      // title (owner, 2026-12-10: "no space at the top of ... stock info,
      // duplicate, delete ... taking too much of mobile space").
      extra: [['topup', 'Stock info', `data-stock-info="${p.id}"`, ''],
        ['copy', 'Duplicate', `data-dup-product="${p.id}"`, ''],
        ['del', 'Delete', `data-del-product="${p.id}"`, ' danger-text']]
        .map(([icon, word, attr, kind]) => `<button type="button" class="btn small ghost modal-extra-btn${kind}" ${attr} title="${word}" aria-label="${word}">`
          + `<svg viewBox="0 -960 960 960" aria-hidden="true">${ICONS[icon]}</svg><span>${word}</span></button>`).join(''),
    });
  }
  // Half a catalogue is a variant of the other half — the same burger with
  // cheese, the same wine by the glass. This opens the add form with everything
  // already filled in, including a PLU that is free, because "which numbers am I
  // not using" is not a question this form should send somebody away to answer.
  if (t.dataset.dupProduct) {
    const p = await api(`/products/${t.dataset.dupProduct}`);
    const attached = await api(`/products/${p.pluid}/modifiers`).catch(() => []);
    p.modifier_group_ids = attached.map((g) => g.id);
    // No longer hunts for a free PLU before opening the form — the server
    // allocates one on save, which is the only place that can do it without
    // racing another manager doing the same thing.
    return modal(
      'Duplicate product',
      // A copy starts with no children of its own: they belong to the original.
      productFields({ ...p, id: undefined, pluid: undefined, product_name: `${p.product_name} (copy)` }),
      async (d) => {
        delete d._children;
        const made = await api('/products', { method: 'POST', body: JSON.stringify(d) });
        await saveModifiers(made.pluid, d);
        await saveProductStock(made.id, d, {});
      }
    );
  }

  if (t.id === 'add-user') {
    const offices = me?.role === 'admin' ? await api('/admin/offices') : [];
    return modal('Add back office user', [
      { label: 'Name', name: 'name', required: true },
      { label: 'Email (their sign-in)', name: 'email', type: 'email', required: true },
      /*
       * NO PASSWORD FIELD WHERE THERE IS NO PASSWORD FORM.
       *
       * With Vesopa as the only way in, asking a manager to invent a password
       * means them typing a secret, sending it to a colleague over WhatsApp,
       * and discovering together that it opens nothing — a real credential in a
       * chat log, for a door that is not there. The server fills the column
       * with random bytes nobody ever sees.
       */
      ...(vesopaOnly
        ? []
        : [{ label: 'Password', name: 'password', type: 'password', required: true }]),
      ...(me?.role === 'admin'
        ? [{ label: 'Office', name: 'office_id', type: 'select',
             options: offices.map((o) => `${o.id} — ${o.name}`) }]
        : []),
    ], async (d) => {
      // The select carries "12 — Name"; the API wants the id.
      if (d.office_id) d.office_id = parseInt(d.office_id, 10);
      const made = await api('/users', { method: 'POST', body: JSON.stringify(d) });

      /*
       * Say whether the invitation went, because from the manager's side
       * "added the user" and "the user can get in" are the same act and they
       * have no reason to think otherwise. A row with no invitation is a
       * colleague who cannot sign in and has been told nothing.
       */
      if (made && made.invited === true) toast(`Invitation sent to ${d.email}.`);
      else if (made && made.invited === false) {
        toast(made.invite_error || 'The user was added, but the invitation did not send.', 'error');
      }
      return made;
    });
  }

  if (t.dataset.inviteUser) {
    const button = t;
    button.disabled = true;
    try {
      const sent = await api(`/users/${button.dataset.inviteUser}/vesopa-invite`, { method: 'POST' });
      toast(`Invitation sent. The link works for ${sent.expires_in_days || 7} days.`);
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      button.disabled = false;
    }
    return undefined;
  }
  if (t.dataset.pwUser) {
    const who = t.dataset.pwUser;
    return modal(
      'Set a new password',
      [{ name: 'password', label: 'New password', type: 'password' }],
      async (d) => {
        const pw = String(d.password || '');
        if (pw.length < 6) throw new Error('Use at least six characters.');
        await api(`/users/${who}/password`, {
          method: 'POST',
          body: JSON.stringify({ password: pw }),
        });
        // The modal reports its own failures, so a thrown error from api()
        // lands in the dialog rather than behind it.
        toast('Password reset.');
      }
    );
  }
  if (t.dataset.delUser && await confirmDialog('Delete this user?')) {
    try {
      await api(`/users/${t.dataset.delUser}`, { method: 'DELETE' });
    } catch (err) {
      toast(err.message, 'error');
    }
    return loadUsers();
  }

  if (t.dataset.roleUser) {
    return modal(
      'Role',
      [await userRoleField(t.dataset.roleCurrent)],
      async (d) => {
        await api(`/users/${t.dataset.roleUser}/role`, {
          method: 'PUT',
          body: JSON.stringify({ role_id: d.role_id }),
        });
        return loadUsers();
      }
    );
  }

  if (t.id === 'add-training-staff') {
    return modal('Add a training account', [
      { label: 'Name (shown on the till while practising)', name: 'clark_name', required: true, value: 'Training' },
      { label: 'PIN (1 to 8 digits)', name: 'pin_code', required: true },
      { label: 'Staff ID', name: 'pluid', type: 'number', value: '0' },
      await staffGroupField(''),
    ], (d) => {
      const bad = staffPinError(d.pin_code, { required: true });
      if (bad) throw new Error(bad);
      return api('/staff', {
        method: 'POST',
        body: JSON.stringify({ ...d, active: 1, training: 1 }),
      });
    });
  }
  if (t.id === 'add-staff') {
    return modal('Add staff', [
      { label: 'Staff name', name: 'clark_name', required: true },
      { label: 'Staff PIN (1 to 8 digits)', name: 'pin_code', required: true },
      { label: 'Staff ID', name: 'pluid', type: 'number', value: '0' },
      await staffGroupField(''),
      await staffScreenField(''),
      { label: 'Hourly rate £ (for the wage reports; leave blank if not paid by the hour)', name: 'hourly_rate', type: 'money', value: '' },
      { label: 'Photo (shown when they sign on, on the till and in Vesopa Go)', name: 'photo_url', type: 'image', crop: 'square', value: '' },
      { label: 'Active (can sign on at the till)', name: 'active', type: 'checkbox', value: 1 },
    ], (d) => {
      const bad = staffPinError(d.pin_code, { required: true });
      if (bad) throw new Error(bad);
      return api('/staff', { method: 'POST', body: JSON.stringify(d) });
    });
  }
  if (t.dataset.editStaff) {
    const c = JSON.parse(t.dataset.editStaff);
    return modal('Edit staff', [
      { label: 'Staff name', name: 'clark_name', required: true, value: c.clark_name },
      // Pre-filled now that the list shows PINs anyway: a manager editing a name
      // should not have to retype a PIN, and a blank box that silently means
      // "keep the old one" is a worse thing to explain than the PIN itself.
      { label: 'Staff PIN (1 to 8 digits)', name: 'pin_code', value: c.pin_code ?? '' },
      { label: 'Staff ID', name: 'pluid', type: 'number', value: c.pluid },
      await staffGroupField(c.permission_group_id ?? ''),
      await staffScreenField(c.default_screen_id ?? ''),
      { label: 'Hourly rate £ (for the wage reports; leave blank if not paid by the hour)', name: 'hourly_rate', type: 'money', value: c.hourly_rate ?? '' },
      { label: 'Photo (shown when they sign on, on the till and in Vesopa Go)', name: 'photo_url', type: 'image', crop: 'square', value: c.photo_url ?? '' },
      { label: 'Active (can sign on at the till)', name: 'active', type: 'checkbox', value: c.active },
      { label: 'Training account (practice only: sales are not recorded or counted)', name: 'training', type: 'checkbox', value: c.training ?? 0 },
    ], (d) => {
      // Blank still means "leave it alone" server-side, so it is only validated
      // when something was actually typed.
      const bad = staffPinError(d.pin_code, { required: false, exceptId: c.id });
      if (bad) throw new Error(bad);
      return api(`/staff/${c.id}`, { method: 'PUT', body: JSON.stringify(d) });
    });
  }

  if (t.dataset.delCustomer && await confirmDialog('Delete this customer?')) {
    await api(`/customers/${t.dataset.delCustomer}`, { method: 'DELETE' });
    return loadCustomers();
  }
  if (t.id === 'add-customer') {
    return modal('Add customer', customerFields(), (d) =>
      api('/customers', { method: 'POST', body: JSON.stringify(customerPayload(d)) })
    );
  }
  if (t.dataset.editCustomer) {
    const rows = await api('/customers');
    const c = rows.find((r) => String(r.id) === String(t.dataset.editCustomer));
    if (!c) return;
    return modal('Edit customer', customerFields(c), (d) =>
      api(`/customers/${c.id}`, { method: 'PUT', body: JSON.stringify(customerPayload(d)) })
    );
  }

  if (t.id === 'logout') signOut();
  if (t.id === 'switch-account') { signOut(); location.href = '/auth/vesopa/start?switch=1'; }
});

$('login-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('login-error').textContent = '';
  const remember = $('remember').checked;

  // The form carries `novalidate` so the browser's bubbles don't fight the
  // error line below the button; the same checks happen here instead.
  if (!$('email').value.trim() || !$('password').value) {
    $('login-error').textContent = 'Enter your email and password.';
    return;
  }

  try {
    const res = await fetch('/api/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Vesopa-Request': '1' },
      body: JSON.stringify({
        email: $('email').value.trim(),
        password: $('password').value,
        remember,
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Sign-in failed');

    token = data.token;
    me = data.user;
    saveSession(remember);
    start();
  } catch (err) {
    $('login-error').textContent = err.message;
  }
});

/*
 * Ask the server whether to offer signing in with a Vesopa account.
 *
 * The flag lives in the environment on the server, and this page is static —
 * so the button cannot be baked in. Asking is also what keeps a rollback
 * instant: the flag goes off, the next person to open the page does not see the
 * button, and nobody has to deploy anything.
 *
 * Failure is silent and means "no". A sign-in page must not break because an
 * optional extra could not be reached.
 */
(async function offerVesopaSignIn() {
  try {
    const res = await fetch('/api/public/backoffice/sign-in-options', { cache: 'no-store' });
    if (!res.ok) return;
    const options = await res.json();
    if (!options || !options.vesopa) return;

    const panel = document.getElementById('vesopa-sso');
    if (panel) panel.hidden = false;
    const sw = document.getElementById('switch-account');
    if (sw) sw.hidden = false;

    /*
     * "Continue as …": the account this browser last came in with, from
     * localStorage, on the button -- and its address goes along as
     * login_hint, so Auth picks that one of several without asking. "Use
     * another account" asks Auth for its chooser instead. Google's button,
     * the same way round.
     */
    try {
      const last = JSON.parse(localStorage.getItem('vesopa_last') || 'null');
      const link = document.getElementById('vesopa-sso-link');
      const word = document.getElementById('vesopa-sso-word');
      const other = document.getElementById('vesopa-sso-other');
      if (last && last.e && link && word) {
        word.textContent = `Continue as ${last.n || last.e}`;
        link.href = `/auth/vesopa/start?hint=${encodeURIComponent(last.e)}`;
        link.title = last.e;
        if (other) other.hidden = false;
      }
    } catch (e) { /* the plain button stays */ }

    /*
     * "Vesopa only" — the owner's instruction for the back office: no other
     * options.
     *
     * The class goes on <body> rather than the fields being hidden one by one,
     * so a field added to this form later is covered by the same rule instead
     * of quietly reappearing on a page that is supposed to have one way in.
     *
     * The rule between the two ways in is only shown when there ARE two.
     */
    const rule = document.getElementById('vesopa-or');
    if (options.only) {
      vesopaOnly = true;
      document.body.classList.add('vesopa-only');
      if (rule) rule.hidden = true;
    } else if (rule) {
      rule.hidden = false;
    }
  } catch (e) {
    /* the password form is unaffected */
  }
})();

/*
 * The session lives in an HttpOnly cookie the page cannot read (owner,
 * 2026-12-11: "Local browser shouldn't keep any sensitive information to
 * interact with servers"); the page keeps only the word "cookie". A browser
 * still holding a real token from before is moved over once, here.
 */
(async function adoptCookieSession() {
  if (!token || token === 'cookie' || String(token).split('.').length !== 3) return;
  try {
    const res = await fetch('/api/session/adopt', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}`, 'X-Vesopa-Request': '1' },
      body: '{}',
    });
    if (!res.ok) return;
    token = 'cookie';
    const remember = localStorage.getItem(SESSION_KEYS.token) !== null;
    saveSession(remember);
  } catch { /* offline: the real token keeps working until next time */ }
})();

function signOut() {
  // Already signed out and showing the sign-in form: the other requests that
  // fail with 401 at the same moment change nothing (a cold open with an
  // expired session rewrote the address a dozen times, owner 2026-12-11).
  if (!token && !$('login').hidden && $('app').hidden) return;
  // Ends the cookie too (best effort: an offline browser keeps it until it expires).
  try { fetch('/api/session/end', { method: 'POST', headers: { 'X-Vesopa-Request': '1' } }).catch(() => {}); } catch { /* old browser */ }
  token = null;
  me = null;
  clearSession();
  if (socket) socket.close();
  $('app').hidden = true;
  $('login').hidden = false;
  $('theme-corner-login').hidden = false;
  $('login-note').hidden = true;
  showLoginPanel('login-form');
  history.replaceState({}, '', SHELL_BASE + '/');
  document.title = 'Vesopa EPOS — Back Office';
}

// ---- Forgot / reset password ---------------------------------------------

/** The sign-in column holds three cards; exactly one of them is ever visible. */
function showLoginPanel(id) {
  for (const panel of ['login-form', 'forgot-form', 'reset-form']) {
    $(panel).hidden = panel !== id;
  }
  $(id).querySelector('input:not([type=checkbox])')?.focus();
}

$('forgot').addEventListener('click', () => {
  // Carry whatever they already typed, so nobody retypes their address. Also
  // undoes the "sent" state, or a second visit would find a dead form.
  $('forgot-email').value = $('email').value.trim();
  $('forgot-email').disabled = false;
  $('forgot-submit').hidden = false;
  $('forgot-note').hidden = true;
  $('forgot-error').textContent = '';
  showLoginPanel('forgot-form');
});

$('forgot-back').addEventListener('click', () => {
  $('login-note').hidden = true;
  showLoginPanel('login-form');
});
$('reset-back').addEventListener('click', () => {
  history.replaceState({}, '', SHELL_BASE + '/');
  $('login-note').hidden = true;
  showLoginPanel('login-form');
});

$('forgot-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const email = $('forgot-email').value.trim();
  $('forgot-error').textContent = '';
  if (!email.includes('@')) {
    $('forgot-error').textContent = 'Enter the email address you sign in with.';
    return;
  }

  const btn = $('forgot-submit');
  btn.disabled = true;
  btn.textContent = 'Sending…';
  try {
    const res = await fetch('/api/password/forgot', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Could not send the reset link.');

    // The server answers the same whether or not the account exists, so this
    // message must not promise an email actually went out.
    const note = $('forgot-note');
    note.textContent = data.message;
    note.hidden = false;
    // Nothing more to do on this screen — a second press only burns throttle.
    btn.hidden = true;
    $('forgot-email').disabled = true;
  } catch (err) {
    $('forgot-error').textContent = err.message;
  } finally {
    btn.disabled = false;
    btn.textContent = 'Send reset link';
  }
});

$('reset-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const password = $('reset-password').value;
  const confirm = $('reset-confirm').value;
  $('reset-error').textContent = '';

  if (password.length < 8) {
    $('reset-error').textContent = 'Choose a password of at least 8 characters.';
    return;
  }
  if (password !== confirm) {
    $('reset-error').textContent = 'The two passwords do not match.';
    return;
  }

  const btn = $('reset-submit');
  btn.disabled = true;
  btn.textContent = 'Saving…';
  try {
    const res = await fetch('/api/password/reset', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token: resetToken, password }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Could not save the new password.');

    // Straight back to sign-in rather than auto-signing them in: the token
    // came from an email, and a link in an inbox should not be a session.
    history.replaceState({}, '', SHELL_BASE + '/');
    $('login-error').textContent = '';
    $('password').value = '';
    $('login-note').textContent = 'Password updated. Sign in with your new password.';
    $('login-note').hidden = false;
    showLoginPanel('login-form');
  } catch (err) {
    $('reset-error').textContent = err.message;
  } finally {
    btn.disabled = false;
    btn.textContent = 'Save new password';
  }
});

// Both password fields get the same show/hide behaviour.
for (const [toggleId, inputId] of [
  ['pw-toggle', 'password'],
  ['reset-pw-toggle', 'reset-password'],
]) {
  $(toggleId).addEventListener('click', () => {
    const input = $(inputId);
    const show = input.type === 'password';
    input.type = show ? 'text' : 'password';
    $(toggleId).textContent = show ? 'Hide' : 'Show';
    $(toggleId).setAttribute('aria-pressed', String(show));
    $(toggleId).setAttribute('aria-label', show ? 'Hide password' : 'Show password');
    input.focus();
  });
}

/**
 * Landing on /reset?token=… opens the new-password card. The token is checked
 * before the form is shown, so a stale link says so immediately instead of
 * after someone has typed a password twice.
 */
let resetToken = null;

/**
 * Synchronous on purpose. The boot line branches on the return value, and an
 * `async` function hands back a Promise — always truthy — which would stop
 * `start()` running for everyone. The token check that follows is a courtesy
 * and runs on its own.
 */
function openResetIfLinked() {
  const raw = new URLSearchParams(location.search).get('token');
  if (!raw || location.pathname !== '/reset') return false;

  resetToken = raw;
  showLoginPanel('reset-form');
  verifyResetToken(raw);
  return true;
}

async function verifyResetToken(raw) {
  let valid = false;
  try {
    const res = await fetch(`/api/password/reset?token=${encodeURIComponent(raw)}`);
    valid = (await res.json()).valid === true;
  } catch {
    // Offline. Leave the form usable — submitting is the only way to find out,
    // and the POST re-checks the token anyway.
    return;
  }
  if (valid) return;

  for (const el of $('reset-form').querySelectorAll('input, button[type=submit]')) {
    el.disabled = true;
  }
  $('reset-error').textContent =
    'This reset link has expired or has already been used. Request a new one.';
}

async function start() {
  $('login').hidden = true;
  $('app').hidden = false;
  // The sign-in page has a theme control of its own, outside #login so that it
  // is reachable on a white page before anybody has signed in. It was never put
  // away afterwards: it is `position: fixed` with a higher z-index than the
  // application's, so on a phone it sat directly on top of the real one, two
  // pixels off and with a solid white background the real one does not have.
  // Two controls, one visible, and the visible one was the wrong one.
  $('theme-corner-login').hidden = true;

  // Administration is only shown to the platform admin. The server enforces
  // this too — hiding the buttons alone would not stop anyone.
  $('admin-group').hidden = me?.role !== 'admin';
  $('who').textContent = me?.role === 'admin'
    ? `Signed in as ${me.name} — platform administrator`
    : `${me?.officeName || ''}`;

  // The site drop-down, for a login that manages more than one. Not awaited:
  // the rest of the page does not depend on it.
  loadSites();

  // Whether this session is inside the practice venue. Also not awaited, but it
  // is the first thing asked for: a manager must never read practice takings as
  // the day's because a banner arrived late.
  loadDemoVenue();

  connectSocket();

  // What this login's role allows, and the menu trimmed to match. Awaited
  // before the first view is shown so that a restricted user never sees a
  // section flash up and vanish — and the server refuses anyway, so a failure
  // here costs a tidy menu and nothing else.
  await applyAccess();

  // Modules this venue has (src/modules.js): a section for one Vesopa has not
  // added is taken off the menu. After applyAccess so it only ever hides more.
  await applyModules();

  // A Bangladesh venue's QR starter set: what it has not asked for is off the
  // menu (src/venue_features.js). After applyModules, so it only hides more.
  await applyFeatures();

  // Land on whatever the URL asks for, so a refresh or a bookmarked page
  // reopens where the user left off.
  // Somebody invited to Vesopa AI holds nothing else (2026-11-16): they land
  // on it rather than on a dashboard they cannot read.
  let landing = viewForPath(location.pathname);
  if (landing === 'dashboard' && typeof may === 'function' && !may('dashboard.view') && may('ai.advisor')) landing = 'vesopa_ai';
  show(landing, { push: false });

  // Fold the rail once the current view is known, so the group holding it is
  // the one section left open — and give it a way to be searched, which is
  // what folding it costs.
  initNavGroups();
  wireNavFind();
}


// ---- Sites ----------------------------------------------------------------
//
// One login, more than one venue. Choosing a site asks the server for a session
// in that site (it checks this login may manage it) and reloads into it -- every
// page then reads and writes that site alone, because every page always did
// read and write "the office in the session".

async function loadSites() {
  const box = $('site-switch');
  if (!box) return;
  let data;
  try {
    data = await api('/sites');
  } catch {
    box.hidden = true;
    return;
  }
  // Practice venues are not in the drop-down (Nicky, Pontardawe RFC,
  // 2026-11-24: "Remove Demo sites from drop down from back office"). They are
  // opened from Settings > Practice venue, and left from the banner inside one.
  // The one this session is in stays listed, so the menu says where it is.
  const sites = (data.sites || []).filter((s) => !s.demo || Number(s.id) === Number(data.current));
  if (sites.length < 2) {
    box.hidden = true;
    return;
  }
  $('site-select').innerHTML = sites
    .map((s) => `<option value="${s.id}"${Number(s.id) === Number(data.current) ? ' selected' : ''}>${
      esc(s.name)}${s.status !== 'active' ? ` (${esc(s.status)})` : ''}</option>`)
    .join('');
  // Vesopa support has every company: a plain menu of fifty names is no way
  // to find one, so they get a list with a search box instead.
  supportSites = data.support ? sites : null;
  $('site-select').hidden = !!supportSites;
  $('site-open').hidden = !supportSites;
  if (supportSites) {
    const here = sites.find((s) => Number(s.id) === Number(data.current));
    $('site-label').textContent = 'Company (Vesopa support)';
    $('site-open-name').textContent = here ? here.name : 'Choose a company';
    supportCurrent = Number(data.current);
  }
  box.hidden = false;
}

/** Support's company list, narrowed by what is typed. */
let supportSites = null;
let supportCurrent = null;
function siteListDraw() {
  const needle = ($('site-find').value || '').trim().toLowerCase();
  const list = (supportSites || []).filter(
    (s) => !needle || s.name.toLowerCase().includes(needle) || String(s.email || '').toLowerCase().includes(needle)
  );
  $('site-list').innerHTML = list.length
    ? list
        .map((s) => `<button type="button" class="site-row" role="option" data-site="${s.id}" aria-selected="${
          Number(s.id) === supportCurrent}"><span class="site-row-name">${esc(s.name)}${
          s.demo ? ' <i>demo</i>' : ''}${s.status !== 'active' ? ` <i>${esc(s.status)}</i>` : ''}</span><small>${
          esc(s.email || '')}</small></button>`)
        .join('')
    : '<p class="site-none">No company matches.</p>';
}
function sitePopOpen(open) {
  $('site-pop').hidden = !open;
  $('site-open').setAttribute('aria-expanded', String(open));
  if (open) {
    $('site-find').value = '';
    siteListDraw();
    $('site-find').focus();
  }
}
async function siteSwitchTo(officeId) {
  try {
    const r = await api('/sites/switch', {
      method: 'POST',
      body: JSON.stringify({ office_id: officeId }),
    });
    token = r.token;
    me = { ...me, officeId: r.site.id, officeName: r.site.name, officeEmail: r.site.email };
    saveSession(localStorage.getItem(SESSION_KEYS.token) != null);
    location.reload();
  } catch (err) {
    toast(err.message, 'error');
    loadSites();
  }
}
document.addEventListener('click', (e) => {
  if (!supportSites) return;
  if (e.target.closest('#site-open')) return sitePopOpen($('site-pop').hidden);
  const row = e.target.closest('.site-row');
  if (row) return siteSwitchTo(Number(row.dataset.site));
  if (!e.target.closest('#site-pop')) sitePopOpen(false);
});
document.addEventListener('input', (e) => {
  if (e.target.id === 'site-find') siteListDraw();
});
document.addEventListener('keydown', (e) => {
  if (!supportSites || $('site-pop').hidden) return;
  if (e.key === 'Escape') {
    sitePopOpen(false);
    $('site-open').focus();
  } else if (e.key === 'Enter' && e.target.id === 'site-find') {
    const first = $('site-list').querySelector('.site-row');
    if (first) siteSwitchTo(Number(first.dataset.site));
  }
});

document.addEventListener('change', async (e) => {
  if (e.target.id !== 'site-select') return;
  const officeId = Number(e.target.value);
  try {
    const r = await api('/sites/switch', {
      method: 'POST',
      body: JSON.stringify({ office_id: officeId }),
    });
    token = r.token;
    me = { ...me, officeId: r.site.id, officeName: r.site.name, officeEmail: r.site.email };
    // The same store the session is already in, so "keep me signed in" keeps
    // meaning what it meant.
    saveSession(localStorage.getItem(SESSION_KEYS.token) != null);
    location.reload();
  } catch (err) {
    toast(err.message, 'error');
    loadSites();
  }
});


// ---- The practice venue ---------------------------------------------------
//
// A copy of the venue for training, which is itself a venue (src/demo_venue.js).
// Two jobs here: say loudly when this session is inside one, and let a manager
// set one up, refresh it from live, or throw the practice data away.

/** Switch this session to a given site, the way the Site menu does. */
async function switchToSite(officeId) {
  const r = await api('/sites/switch', {
    method: 'POST',
    body: JSON.stringify({ office_id: officeId }),
  });
  token = r.token;
  me = { ...me, officeId: r.site.id, officeName: r.site.name, officeEmail: r.site.email };
  saveSession(localStorage.getItem(SESSION_KEYS.token) != null);
  location.reload();
}

async function loadDemoVenue() {
  const banner = $('demo-banner');
  const state = $('demo-venue-state');
  const card = $('demo-venue-card');
  let data;
  try {
    data = await api('/demo');
  } catch {
    if (banner) banner.hidden = true;
    if (card) card.hidden = true;
    return;
  }

  // Inside the practice venue: the banner goes up, and the card that offers to
  // rebuild it goes away -- rebuilding is done from the live venue, where the
  // products being copied actually are.
  if (banner) banner.hidden = !data.is_demo;
  if (data.is_demo) {
    if (card) card.hidden = true;
    const leave = $('demo-leave');
    if (leave && data.live) leave.dataset.officeId = data.live.id;
    return;
  }

  if (card) card.hidden = false;
  const open = $('demo-open');
  if (open) {
    open.hidden = !data.demo;
    if (data.demo) open.dataset.officeId = data.demo.id;
  }
  if (!state) return;
  if (!data.demo) {
    state.textContent =
      'No practice venue yet. “Set up / refresh from live” makes one from this venue as it is now.';
    return;
  }
  const when = (v) => (v ? new Date(v).toLocaleString('en-GB') : 'never');
  state.textContent =
    `Practice venue ready. Last copied from live: ${when(data.demo.refreshed_at)}. ` +
    `Practice data last cleared: ${when(data.demo.reset_at)}.`;
}

document.addEventListener('click', async (e) => {
  const leave = e.target.closest && (e.target.closest('#demo-leave') || e.target.closest('#demo-open'));
  if (leave) {
    const officeId = Number(leave.dataset.officeId);
    if (!officeId) return;
    try {
      await switchToSite(officeId);
    } catch (err) {
      toast(err.message, 'error');
    }
    return;
  }

  const refresh = e.target.closest && e.target.closest('#demo-refresh');
  if (refresh) {
    const ok = await confirmDialog(
      'Copy this venue’s products, screens, prices and tables into the practice venue? ' +
        'Anything already set up there is replaced. Practice sales are not affected.',
      { title: 'Refresh the practice venue', confirmLabel: 'Copy from live' }
    );
    if (!ok) return;
    refresh.disabled = true;
    try {
      await api('/demo/refresh', { method: 'POST' });
      toast('The practice venue now matches this one.');
      loadDemoVenue();
      loadSites();
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      refresh.disabled = false;
    }
    return;
  }

  const reset = e.target.closest && e.target.closest('#demo-reset');
  if (reset) {
    const ok = await confirmDialog(
      'Delete every practice sale, bill, ticket and customer in the practice venue? ' +
        'Its products, screens and prices stay. Nothing in this venue is touched.',
      { title: 'Clear the practice data', confirmLabel: 'Clear it', danger: true }
    );
    if (!ok) return;
    reset.disabled = true;
    try {
      await api('/demo/reset', { method: 'POST' });
      toast('The practice data has gone.');
      loadDemoVenue();
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      reset.disabled = false;
    }
  }
});


// ---- Receipt designer -----------------------------------------------------
//
// Edits the venue's printed receipt: logo, address, wording and layout. The
// preview mirrors what the till's PDF builder produces, so what is approved
// here is what a customer is handed. Saving broadcasts, and the tills pick the
// change up without being restarted.

/** Defaults must match the server's, or an unsaved venue previews wrongly. */
const RD_DEFAULTS = {
  venue_name: '', logo_url: null, address_line1: '', address_line2: '',
  city: '', postcode: '', phone: '', website: '', vat_number: '',
  company_number: '', header_note: '',
  footer_message: 'Thank you for your custom', footer_note: '', social_line: '',
  paper_width_mm: 80, show_logo: 1, show_vat_breakdown: 1, show_barcode: 1,
  show_qr: 0, qr_url: '', show_served_by: 1, show_powered_by: 1,
  print_cut: 'full', print_feed_lines: 5, kitchen_beep: 0,
};

let rdState = { ...RD_DEFAULTS };
let rdSaved = { ...RD_DEFAULTS };
let rdBound = false;

/** Venue-supplied text goes into innerHTML, so it must be escaped. */
function rdEsc(value) {
  return String(value ?? '').replace(/[&<>"']/g, (c) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  })[c]);
}

async function loadReceiptDesigner() {
  try {
    const row = await api('/branding');
    rdState = { ...RD_DEFAULTS, ...row };
  } catch (err) {
    // A venue that has never saved still gets a usable editor.
    rdState = { ...RD_DEFAULTS };
  }
  rdSaved = { ...rdState };
  rdBind();
  rdFillForm();
  rdRenderPreview();
}

/** Wired once: the view is re-rendered on every navigation. */
function rdBind() {
  if (rdBound) return;
  rdBound = true;

  document.querySelectorAll('[data-rd]').forEach((el) => {
    const key = el.dataset.rd;
    const event = el.type === 'checkbox' || el.tagName === 'SELECT' ? 'change' : 'input';
    el.addEventListener(event, () => {
      if (el.type === 'checkbox') rdState[key] = el.checked ? 1 : 0;
      else if (key === 'paper_width_mm' || key === 'print_feed_lines') rdState[key] = Number(el.value);
      else rdState[key] = el.value;
      rdRenderPreview();
    });
  });

  $('rd-save').addEventListener('click', rdSave);
  $('rd-reset').addEventListener('click', () => {
    rdState = { ...rdSaved };
    rdFillForm();
    rdRenderPreview();
  });

  $('rd-logo-pick').addEventListener('click', () => $('rd-logo-file').click());
  $('rd-logo-file').addEventListener('change', rdUploadLogo);
  $('rd-logo-clear').addEventListener('click', () => {
    rdState.logo_url = null;
    rdFillForm();
    rdRenderPreview();
  });

  // Printing the preview is how a venue checks the layout on its real roll
  // before a customer ever sees it.
  $('rd-print').addEventListener('click', () => window.print());
}

function rdFillForm() {
  document.querySelectorAll('[data-rd]').forEach((el) => {
    const value = rdState[el.dataset.rd];
    if (el.type === 'checkbox') el.checked = !!Number(value);
    else el.value = value ?? '';
  });

  const preview = $('rd-logo-preview');
  preview.innerHTML = rdState.logo_url
    ? `<img src="${rdEsc(rdState.logo_url)}" alt="Venue logo">`
    : '<span class="muted small">No logo</span>';
}

async function rdUploadLogo(event) {
  const file = event.target.files?.[0];
  if (!file) return;

  const body = new FormData();
  body.append('image', file);
  try {
    // FormData sets its own multipart boundary, so the JSON content-type the
    // api() helper adds must not be used here.
    const res = await fetch('/api/branding/logo', {
      method: 'POST',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body,
    });
    if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || 'Upload failed');
    const { url } = await res.json();
    rdState.logo_url = url;
    rdFillForm();
    rdRenderPreview();
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    // Let the same file be picked again after a failure.
    event.target.value = '';
  }
}

async function rdSave() {
  const button = $('rd-save');
  button.disabled = true;
  button.textContent = 'Saving…';
  try {
    const row = await api('/branding', {
      method: 'PUT',
      body: JSON.stringify(rdState),
    });
    rdState = { ...RD_DEFAULTS, ...row };
    rdSaved = { ...rdState };
    rdFillForm();
    rdRenderPreview();
    button.textContent = 'Saved ✓';
    setTimeout(() => { button.textContent = 'Save receipt'; }, 1600);
  } catch (err) {
    toast(err.message, 'error');
    button.textContent = 'Save receipt';
  } finally {
    button.disabled = false;
  }
}

/**
 * A representative sale, so the preview exercises the parts that are easy to
 * get wrong: a discount, a voucher, mixed VAT rates and a line note.
 */
const RD_SAMPLE = {
  lines: [
    { name: 'Chicken Biryani', qty: 2, unit: 895, tax: 20, note: 'extra spicy' },
    { name: 'Mango Lassi', qty: 1, unit: 360, tax: 0 },
    { name: 'Garlic Naan', qty: 2, unit: 320, tax: 20 },
  ],
  discount: 200,
  voucher: 500,
  voucherCode: 'WELCOME5',
  table: 12,
  covers: 4,
  clerk: 'Sam',
  customer: 'A. Khan',
};

function rdRenderPreview() {
  const s = rdState;
  const paper = $('rd-paper');
  paper.classList.toggle('narrow', Number(s.paper_width_mm) === 58);

  const lines = RD_SAMPLE.lines;
  const gross = lines.reduce((sum, l) => sum + l.unit * l.qty, 0);
  const total = gross - RD_SAMPLE.discount - RD_SAMPLE.voucher;

  // VAT is backed out of the gross, matching the till's calculation.
  const vat = {};
  lines.forEach((l) => {
    if (!l.tax) return;
    const lineGross = l.unit * l.qty;
    const net = Math.round(lineGross / (1 + l.tax / 100));
    vat[l.tax] = vat[l.tax] || { net: 0, vat: 0 };
    vat[l.tax].net += net;
    vat[l.tax].vat += lineGross - net;
  });

  const now = new Date();
  const row = (left, right, cls = '') =>
    `<div class="rp-row ${cls}"><span>${rdEsc(left)}</span><span>${rdEsc(right)}</span></div>`;

  const address = [s.address_line1, s.address_line2,
    [s.city, s.postcode].filter(Boolean).join(' ')].filter((v) => v && v.trim());

  let html = '';

  if (Number(s.show_logo) && s.logo_url) {
    html += `<div class="rp-logo"><img src="${rdEsc(s.logo_url)}" alt=""></div>`;
  }
  html += `<div class="rp-name">${rdEsc((s.venue_name || 'Your venue').toUpperCase())}</div>`;
  address.forEach((l) => { html += `<div class="rp-centre">${rdEsc(l)}</div>`; });
  if (s.phone) html += `<div class="rp-centre">Tel ${rdEsc(s.phone)}</div>`;
  if (s.website) html += `<div class="rp-centre">${rdEsc(s.website)}</div>`;
  if (s.vat_number) html += `<div class="rp-centre">VAT No ${rdEsc(s.vat_number)}</div>`;
  if (s.header_note) html += `<div class="rp-centre rp-note">${rdEsc(s.header_note)}</div>`;

  html += '<div class="rp-rule"></div>';
  html += row('Date', now.toLocaleDateString('en-GB',
    { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }));
  html += row('Time', now.toLocaleTimeString('en-GB',
    { hour: '2-digit', minute: '2-digit' }));
  html += row('Table', String(RD_SAMPLE.table));
  html += row('Covers', String(RD_SAMPLE.covers));
  if (Number(s.show_served_by)) html += row('Served by', RD_SAMPLE.clerk);
  html += row('Customer', RD_SAMPLE.customer);
  html += '<div class="rp-rule"></div>';

  lines.forEach((l) => {
    html += row(`${l.qty}  ${l.name}`, money(l.unit * l.qty));
    if (l.qty !== 1) html += `<div class="rp-sub">@ ${money(l.unit)} each</div>`;
    if (l.note) html += `<div class="rp-sub rp-italic">* ${rdEsc(l.note)}</div>`;
  });

  html += '<div class="rp-rule"></div>';
  html += row('Subtotal', money(gross));
  html += row('Discount', `-${money(RD_SAMPLE.discount)}`);
  html += row(`Voucher ${RD_SAMPLE.voucherCode}`, `-${money(RD_SAMPLE.voucher)}`);
  html += `<div class="rp-total"><span>TOTAL</span><span>${money(total)}</span></div>`;
  html += row('Card', money(total));

  if (Number(s.show_vat_breakdown) && Object.keys(vat).length) {
    html += '<div class="rp-rule"></div><div class="rp-sub">VAT ANALYSIS</div>';
    html += '<div class="rp-row rp-sub"><span>Rate</span><span>Net / VAT</span></div>';
    Object.keys(vat).sort().forEach((rate) => {
      html += `<div class="rp-row rp-sub"><span>${rdEsc(rate)}%</span>` +
        `<span>${money(vat[rate].net)} / ${money(vat[rate].vat)}</span></div>`;
    });
  }

  html += '<div class="rp-rule heavy"></div>';
  if (s.footer_message) html += `<div class="rp-footer">${rdEsc(s.footer_message)}</div>`;
  if (s.footer_note) html += `<div class="rp-centre rp-note">${rdEsc(s.footer_note)}</div>`;
  if (s.social_line) html += `<div class="rp-centre rp-note">${rdEsc(s.social_line)}</div>`;
  if (Number(s.show_barcode)) html += '<div class="rp-barcode"></div>';
  if (Number(s.show_qr) && s.qr_url) html += '<div class="rp-qr">QR</div>';
  html += '<div class="rp-centre rp-note">Receipt 3F2A91B4</div>';
  if (s.company_number) {
    html += `<div class="rp-centre rp-note">Co. No ${rdEsc(s.company_number)}</div>`;
  }
  if (Number(s.show_powered_by)) {
    html += '<div class="rp-centre rp-note">Powered by VESOPA EPOS</div>';
  }

  // Where the paper ends: the blank lines fed past the blade, then the cut the
  // venue chose under Paper and cutting.
  const feed = Number(s.print_feed_lines ?? 5);
  html += `<div class="rp-feed" style="height:${Math.max(0, feed) * 0.9}em"></div>`;
  html += s.print_cut === 'none'
    ? '<div class="rp-cut rp-tear">tear off here</div>'
    : `<div class="rp-cut${s.print_cut === 'partial' ? ' rp-partial' : ''}">&#9986; ${s.print_cut === 'partial' ? 'partial cut' : 'cut'}</div>`;

  paper.innerHTML = html;
}

// ---- Commerce: promotions, gift cards, deposits, loyalty, tender, rules ----
//
// These share a shape: a stats strip, a table, and a chart where the numbers
// mean something over time. Money is always handled in minor units and only
// formatted at the edge, so no rounding creeps in through the UI.

const pence = (v) => Math.round((Number(v) || 0) * 100);
const pounds = (minor) => ((Number(minor) || 0) / 100).toFixed(2);

/// MySQL sends SUM()/AVG() as strings; adding them without coercion
/// concatenates. Every aggregate goes through this before arithmetic.
const num = (v) => Number(v) || 0;

/** Renders the small headline cards above a table. */
function statCards(el, cards) {
  el.innerHTML = cards
    .map((c) => `<div class="card stat-card ${c.tone || ''}">
      <span class="stat-label">${esc(c.label)}</span>
      <span class="stat-value">${esc(c.value)}</span>
      ${c.hint ? `<span class="stat-hint">${esc(c.hint)}</span>` : ''}
    </div>`)
    .join('');
}

// ---- Dashboard analytics --------------------------------------------------

// Today, matching the button marked active in the markup. The two have to
// agree or the dashboard opens showing one range with another highlighted.
let dashDays = 1;
// What the range buttons ask the server for: days=N, range=yesterday, or a
// custom from/to (2026-10-16, Pontardawe's committee).
// ---- Sites within a venue (2026-10-19) ---------------------------------------
//
// The whole venue, one site or one till, and the live board. The socket only
// says a sale landed (scoped to this venue); the figures are re-read here.

let siteFilter = '';       // '', 'site=<id>', 'site=none' or 'till=<name>'
let sitesData = null;
let sitesTimer = null;
const sitesLast = new Map();

const siteAgo = (iso) => {
  if (!iso) return 'no sales yet';
  const m = Math.round((Date.now() - new Date(iso)) / 60000);
  if (m < 1) return 'just now';
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  return h < 24 ? `${h} h ago` : new Date(iso).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
};
const siteTillName = (t) => t.label || t.terminal;

function sitesQueueRefresh() {
  clearTimeout(sitesTimer);
  sitesTimer = setTimeout(() => { if (currentView === 'dashboard') loadSitesBoard().catch(() => {}); }, 600);
}

async function loadSitesBoard() {
  let d;
  try {
    d = await api(`/analytics/sites?${dashQuery}`);
  } catch (e) {
    $('sites-board').innerHTML = `<p class="small" style="color:#b42318">${esc(e.message)}</p>`;
    return;
  }
  sitesData = d;
  const tills = d.sites.flatMap((s) => s.tills);
  // The site bar: only worth showing with more than one till.
  const many = tills.length > 1 || d.has_sites;
  $('site-bar').hidden = !many;
  const chip = (q, label, colour) => `<button type="button" class="site-chip" role="tab" data-site-q="${esc(q)}" aria-selected="${siteFilter === q}">${colour ? `<i style="background:${esc(colour)}"></i>` : ''}${esc(label)}</button>`;
  $('site-chips').innerHTML = chip('', 'All sites') + (d.has_sites ? d.sites.map((s) => chip(`site=${s.id}`, s.name, s.colour)).join('') : '');
  $('site-till').innerHTML = '<option value="">One till…</option>' + tills
    .map((t) => `<option value="${esc(t.terminal)}"${siteFilter === `till=${encodeURIComponent(t.terminal)}` ? ' selected' : ''}>${esc(siteTillName(t))}</option>`).join('');
  document.querySelectorAll('[data-site-q]').forEach((b) => { b.onclick = () => setSiteFilter(b.dataset.siteQ); });
  $('site-till').onchange = () => setSiteFilter($('site-till').value ? `till=${encodeURIComponent($('site-till').value)}` : '');
  $('site-manage').onclick = openSitesManager;

  $('sites-window').textContent = `${d.window} · £${pounds(d.total.gross_minor)} from ${d.total.sales} sale${d.total.sales === 1 ? '' : 's'}`;
  $('sites-venues').innerHTML = d.venues && d.venues.length
    ? `<div class="sites-venues">${d.venues.map((v) => `<div class="sites-venue${v.current ? ' current' : ''}" title="${v.current ? 'This venue' : 'Another venue you manage. Switch to it from the venue menu.'}"><span>${esc(v.name)}</span><b>£${pounds(v.gross_minor)}</b><small>${v.sales} sales · ${siteAgo(v.last_sale)}</small></div>`).join('')}
        <div class="sites-venue"><span>All your venues</span><b>£${pounds(d.venues_total.gross_minor)}</b><small>${d.venues_total.sales} sales</small></div></div>`
    : '';
  $('sites-board').innerHTML = d.sites.length ? d.sites.map((s) => {
    const avg = s.sales ? Math.round(s.gross_minor / s.sales) : 0;
    return `<div class="site-card" style="--site:${esc(s.colour)}" data-site-card="${esc(String(s.id))}">
      <div class="sn"><span>${esc(s.name)}</span><small class="muted">${s.tills.length} till${s.tills.length === 1 ? '' : 's'}</small></div>
      <div class="sg">£${pounds(s.gross_minor)}</div>
      <div class="ss">${s.sales} sale${s.sales === 1 ? '' : 's'}${s.sales ? ` · average £${pounds(avg)}` : ''}${s.covers ? ` · ${s.covers} covers` : ''}</div>
      ${s.tills.map((t) => `<div class="site-till" data-site-till="${esc(t.terminal)}"><span>${esc(siteTillName(t))} <small>${siteAgo(t.last_sale)}</small></span><b>£${pounds(t.gross_minor)}</b></div>`).join('')}
    </div>`;
  }).join('') : '<p class="muted small">No sales in this period yet.</p>';
  document.querySelectorAll('[data-site-card]').forEach((c) => {
    c.onclick = (e) => {
      const till = e.target.closest('[data-site-till]');
      if (till) return setSiteFilter(`till=${encodeURIComponent(till.dataset.siteTill)}`);
      const id = c.dataset.siteCard;
      if (d.has_sites) setSiteFilter(id === 'none' ? 'site=none' : `site=${id}`);
    };
    // A sale just landed here: the card flashes.
    const key = c.dataset.siteCard;
    const site = d.sites.find((x) => String(x.id) === key);
    if (site && sitesLast.has(key) && sitesLast.get(key) !== site.gross_minor) {
      c.classList.remove('flash'); void c.offsetWidth; c.classList.add('flash');
    }
    if (site) sitesLast.set(key, site.gross_minor);
  });
  $('sites-live').classList.toggle('off', !(socket && socket.readyState === 1));
}

function setSiteFilter(q) {
  siteFilter = q;
  document.querySelectorAll('[data-site-q]').forEach((b) => b.setAttribute('aria-selected', String(b.dataset.siteQ === q)));
  if (!q.startsWith('till=')) $('site-till').value = '';
  loadDashboardAnalytics();
}

// ---- The manager ------------------------------------------------------------------

async function openSitesManager() {
  $('sm').hidden = false;
  $('sm-close').onclick = () => { $('sm').hidden = true; sitesQueueRefresh(); };
  $('sm').onclick = (e) => { if (e.target.id === 'sm') $('sm-close').click(); };
  $('sm-add').onsubmit = async (e) => {
    e.preventDefault();
    try {
      smRender(await api('/till-sites', { method: 'POST', body: JSON.stringify({ name: $('sm-add-name').value, address: $('sm-add-address').value }) }));
      $('sm-add-name').value = ''; $('sm-add-address').value = '';
      smSay('Site added. Now put its tills in it below.', true);
    } catch (err) { smSay(err.message, false); }
  };
  try { smRender(await api('/till-sites')); } catch (err) { smSay(err.message, false); }
}

function smSay(t, ok) {
  const el = $('sm-msg');
  el.textContent = t || '';
  el.style.color = ok ? '#06784f' : '#b42318';
}

function smRender(d) {
  // Each site and till is a row that opens to edit, one at a time (owner,
  // 2026-12-11: "design improvements per box with proper icons, input box
  // styles, icon buttons ... or expandable"). The row says what it is; the
  // fields and buttons are under it. Same inputs, same order, same handlers.
  const SM_ICON = {
    chev: '<svg class="sm-chev" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>',
    save: '<svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg>',
    del: '<svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3"/></svg>',
  };
  const tillsIn = (id) => d.tills.filter((t) => t.site_id === id).length;
  $('sm-sites').innerHTML = d.sites.length ? d.sites.map((s) => `<div class="sm-site" data-sm-site="${s.id}">
      <button type="button" class="sm-sum" aria-expanded="false">
        <i class="sm-dot" style="background:${esc(s.colour)}"></i>
        <span class="sm-sum-main"><b>${esc(s.name)}</b><small>${tillsIn(s.id)} till${tillsIn(s.id) === 1 ? '' : 's'}${s.address ? ` · ${esc(s.address)}` : ''}</small></span>
        ${SM_ICON.chev}</button>
      <div class="sm-edit">
        <label class="sm-field sm-colour"><span>Colour</span><input type="color" value="${esc(s.colour)}" aria-label="Colour"></label>
        <label class="sm-field"><span>Name</span><input type="text" value="${esc(s.name)}" maxlength="80" aria-label="Site name"></label>
        <label class="sm-field"><span>Where</span><input type="text" value="${esc(s.address || '')}" maxlength="160" placeholder="Optional" aria-label="Where"></label>
        <div class="sm-acts">
          <button class="btn small danger sm-del" type="button" data-sm-del aria-label="Remove ${esc(s.name)}">${SM_ICON.del}<span>Remove</span></button>
          <button class="btn small primary" type="button" data-sm-save>${SM_ICON.save}<span>Save</span></button>
        </div>
      </div></div>`).join('')
    : '<p class="muted small">No sites yet. Add one below, such as Bar or Lounge.</p>';
  const opts = (sel) => '<option value="">No site</option>' + d.sites.map((s) => `<option value="${s.id}"${s.id === sel ? ' selected' : ''}>${esc(s.name)}</option>`).join('');
  const siteOf = (id) => d.sites.find((x) => x.id === id);
  $('sm-tills').innerHTML = d.tills.length ? d.tills.map((t) => `<tr data-sm-till="${esc(t.terminal)}">
      <td class="sm-tsum"><button type="button" class="sm-sum" aria-expanded="false">
        <i class="sm-dot" style="background:${esc((siteOf(t.site_id) || {}).colour || '#9AA0A6')}"></i>
        <span class="sm-sum-main"><b>${esc(t.label || t.suggested || t.terminal)}</b><small>${esc((siteOf(t.site_id) || {}).name || 'No site')}${t.hidden ? ' · not in reports' : ''} · ${t.last_sale ? siteAgo(t.last_sale) : 'no sales yet'}</small></span>
        ${SM_ICON.chev}</button></td>
      <td class="small">${esc(t.terminal)}</td>
      <td><input type="text" value="${esc(t.label || '')}" maxlength="80" placeholder="${esc(t.suggested || 'e.g. Bar till 1')}" aria-label="Name for ${esc(t.terminal)}"></td>
      <td><select aria-label="Site for ${esc(t.terminal)}">${opts(t.site_id)}</select></td>
      <td><input type="checkbox" class="v2-switch" role="switch" data-sm-shown${t.hidden ? '' : ' checked'} aria-label="Show ${esc(t.terminal)} in reports"></td>
      <td class="small">${t.last_sale ? siteAgo(t.last_sale) : '—'}</td>
      <td class="right">${t.sales_30d || 0}</td></tr>`).join('')
    : '<tr><td colspan="7" class="empty">No till has taken a sale yet.</td></tr>';
  $('sm-sites').querySelectorAll('[data-sm-site]').forEach((row) => {
    const id = row.dataset.smSite;
    const [colour, name, address] = row.querySelectorAll('input');
    row.querySelector('[data-sm-save]').onclick = async () => {
      try { smRender(await api(`/till-sites/${id}`, { method: 'PUT', body: JSON.stringify({ name: name.value, address: address.value, colour: colour.value }) })); smSay('Saved.', true); }
      catch (err) { smSay(err.message, false); }
    };
    row.querySelector('[data-sm-del]').onclick = async () => {
      if (!(await confirmDialog(`Remove the site "${name.value}"? Its tills and their sales are kept; they are just in no site.`, { title: 'Remove site', confirmLabel: 'Remove', danger: true }))) return;
      try { const r = await api(`/till-sites/${id}`, { method: 'DELETE' }); smRender(r); smSay(r.message, true); }
      catch (err) { smSay(err.message, false); }
    };
  });
  // One open at a time, in each list.
  document.querySelectorAll('#sm .sm-sum').forEach((b) => {
    b.onclick = () => {
      const item = b.closest('[data-sm-site], [data-sm-till]');
      const open = !item.classList.contains('open');
      item.parentElement.querySelectorAll(':scope > .open').forEach((x) => { x.classList.remove('open'); x.querySelector('.sm-sum')?.setAttribute('aria-expanded', 'false'); });
      item.classList.toggle('open', open);
      b.setAttribute('aria-expanded', String(open));
    };
  });
  $('sm-tills').querySelectorAll('[data-sm-till]').forEach((row) => {
    const input = row.querySelector('input[type="text"]');
    const select = row.querySelector('select');
    const shown = row.querySelector('[data-sm-shown]');
    const save = async () => {
      try {
        await api('/till-names', { method: 'PUT', body: JSON.stringify({
          terminal: row.dataset.smTill, label: input.value, site_id: select.value || null, hidden: !shown.checked,
        }) });
        smSay(`Saved ${input.value || input.placeholder || row.dataset.smTill}.`, true);
      } catch (err) { smSay(err.message, false); }
    };
    input.onchange = save;
    select.onchange = save;
    shown.onchange = save;
  });
}

let dashQuery = 'days=1';

async function loadDashboardAnalytics() {
  // The sites board follows the same period.
  loadSitesBoard().catch(() => {});
  let data;
  try {
    data = await api(`/analytics/overview?${dashQuery}${siteFilter ? `&${siteFilter}` : ''}`);
  } catch (err) {
    // The dashboard must still render its live-sales table if analytics fail —
    // but the failure has to be visible, not swallowed. A silent catch here
    // once hid a load-order bug that left every chart blank.
    console.error('Dashboard analytics failed:', err);
    const strip = $('dash-stats');
    if (strip) {
      strip.innerHTML =
        '<p class="muted small">Could not load analytics. ' +
        'The live sales table below is unaffected.</p>';
    }
    homeCardFailed('home-today-body', loadDashboardAnalytics);
    return;
  }

  const t = data.totals || {};
  const p = data.previous || {};
  const net = num(t.gross_minor) - num(t.tax_minor);

  statCards($('dash-stats'), [
    { label: 'Gross takings', value: `£${pounds(t.gross_minor)}`,
      hint: trendHint(t.gross_minor, p.gross_minor), tone: 'primary' },
    { label: 'Net of VAT', value: `£${pounds(net)}` },
    // Three accents across eight tiles, not five.
    //
    // Every figure used to carry one — a royal blue on Sales, a mint on
    // Gratuity — and a row where everything is highlighted is a row where
    // nothing is. The stripe means something now: green is the takings, amber
    // is money owed to somebody else, red is money given away. The rest are
    // plain, which is what lets the three that are not stand out.
    { label: 'VAT', value: `£${pounds(t.tax_minor)}`, tone: 'amber' },
    { label: 'Sales', value: String(t.sales || 0),
      hint: trendHint(t.sales, p.sales) },
    { label: 'Average sale', value: `£${pounds(t.average_minor)}` },
    { label: 'Gratuity', value: `£${pounds(t.gratuity_minor)}` },
    { label: 'Discounts',
      value: `£${pounds(num(t.discount_minor) + num(t.promo_minor) + num(t.voucher_minor))}`,
      tone: 'red' },
    { label: 'Covers', value: String(t.covers || 0) },
  ]);

  // Named the way the range button is, so the figure on screen and the button
  // that produced it agree. "Last 1 days" was the giveaway that they did not.
  $('dash-window').textContent = data.window_kind === 'yesterday'
    ? 'Yesterday'
    : data.window_kind === 'custom' && data.window_custom
      ? `${dashStamp(data.window_custom.from)} to ${dashStamp(data.window_custom.to)}`
      : data.window_days === 1
        ? 'Today'
        : `Last ${data.window_days} days`;
  // Which part of the venue the figures are for.
  if (siteFilter && sitesData) {
    const q = decodeURIComponent(siteFilter.split('=')[1] || '');
    const site = siteFilter.startsWith('site=') ? sitesData.sites.find((x) => String(x.id) === q) : null;
    const till = siteFilter.startsWith('till=') ? sitesData.sites.flatMap((x) => x.tills).find((t) => t.terminal === q) : null;
    const name = site ? site.name : till ? siteTillName(till) : q === 'none' ? 'Not in a site' : q;
    $('dash-window').textContent += ` · ${name}`;
  }

  Charts.line($('dash-line'), (data.daily || []).map((d) => ({
    label: shortDate(d.day),
    value: d.gross_minor,
  })));

  Charts.bar($('dash-hourly'), (data.hourly || []).map((h) => ({
    label: `${String(h.hour).padStart(2, '0')}`,
    value: h.gross_minor,
  })));

  Charts.donut($('dash-tenders'), (data.tenders || []).map((x) => ({
    label: tenderLabel(x.method),
    value: x.total_minor,
  })));

  Charts.ranked($('dash-products'), (data.top_products || []).map((x) => ({
    label: x.name,
    value: x.gross_minor,
    meta: `${Number(x.qty || 0)} sold`,
  })));

  Charts.ranked($('dash-departments'), (data.departments || []).map((x) => ({
    label: x.department,
    value: x.gross_minor,
  })));

  // MySQL DAYOFWEEK is 1=Sunday.
  const DOW = ['', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  Charts.bar($('dash-weekday'), (data.weekday || []).map((w) => ({
    label: DOW[w.dow] || String(w.dow),
    value: w.gross_minor,
  })));

  const l = data.liabilities || {};
  const s = data.stock || {};
  const c = data.customers || {};
  $('dash-liabilities').innerHTML = `
    <div class="mini-list">
      <div><span>Gift card balances outstanding</span><b>£${pounds(l.gift_card_minor)}</b></div>
      <div><span>Deposits held</span><b>£${pounds(l.deposit_minor)}</b></div>
      <div><span>Loyalty points outstanding</span><b>${Number(c.points_outstanding || 0)}</b></div>
      <div><span>Customers active (30d)</span><b>${Number(c.active_30d || 0)} of ${Number(c.total || 0)}</b></div>
      <div class="${Number(s.out_of_stock) ? 'warn' : ''}"><span>Out of stock</span><b>${Number(s.out_of_stock || 0)}</b></div>
      <div class="${Number(s.low_stock) ? 'warn' : ''}"><span>Low stock</span><b>${Number(s.low_stock || 0)}</b></div>
    </div>`;
  // The new back office's Today card, last: it reads the window named above.
  homeToday(data);
}

// ---- Home cards (the new back office, /v2/, 2026-12-10) ----------------------
//
// Today and Needs your attention: the two cards a first visit to /v2/ shows
// beside Top products (dashboard.js, data-v2-default). Classic hides them, so
// these only draw into cards that are there.

const HOME_SK = {
  'home-today-body': '<div class="home-sk" aria-hidden="true"><i class="sk-line w40"></i><i class="sk-line big w60"></i><i class="sk-line w30"></i><i class="sk-block"></i><div class="home-sk-row"><i class="sk-line"></i><i class="sk-line"></i><i class="sk-line"></i></div></div>',
  'home-attention': '<div class="home-sk" aria-hidden="true"><i class="sk-line w80"></i><i class="sk-line w60"></i><i class="sk-line w70"></i></div>',
  'dash-products': '<div class="home-sk" aria-hidden="true"><i class="sk-line w80"></i><i class="sk-line w70"></i><i class="sk-line w60"></i><i class="sk-line w50"></i></div>',
};

/** Placeholders shaped like each Home card, until its figures arrive. */
function homeSkeletons() {
  for (const [id, html] of Object.entries(HOME_SK)) {
    const el = $(id);
    if (el && !el.dataset.filled) el.innerHTML = html;
  }
}

/** One card could not load: say so in that card only, with a way to try again. */
function homeCardFailed(id, retry) {
  const el = $(id);
  if (!el) return;
  el.innerHTML = '<div class="home-failed"><span>Couldn’t load this.</span> <button type="button" class="btn ghost small">Try again</button></div>';
  el.querySelector('button').onclick = () => {
    el.innerHTML = HOME_SK[id] || '';
    Promise.resolve(retry()).catch(() => {});
  };
}

/** "vs ..." for the comparison, named for the window the server compared with. */
function homeVersus(data) {
  if (data.window_kind === 'yesterday') return 'vs the day before';
  if (data.window_kind === 'custom') return 'vs the same length before';
  return data.window_days === 1 ? 'vs all of yesterday' : `vs the ${data.window_days} days before`;
}

/**
 * A small line under the big figure: by hour for a day, by day for longer.
 * Touch it, or slide a finger along it, and the hour or day and its takings
 * show (owner's recording, 2026-12-15: "why touching the graph is not
 * working?"): one strip per point carries charts.js's data-tip.
 */
function homeSpark(points, labels = []) {
  const vals = points.map((p) => Number(p) || 0);
  if (vals.length < 2 || !vals.some((v) => v > 0)) return '';
  const w = 300;
  const h = 56;
  const max = Math.max(...vals);
  const step = w / (vals.length - 1);
  const xy = vals.map((v, i) => [Math.round(i * step * 10) / 10, Math.round((h - 4 - (v / max) * (h - 8)) * 10) / 10]);
  const line = xy.map(([x, y], i) => `${i ? 'L' : 'M'}${x} ${y}`).join(' ');
  const strips = xy.map(([x], i) => {
    const from = Math.max(0, x - step / 2);
    const to = Math.min(w, x + step / 2);
    return `<rect class="chart-hit home-spark-hit" data-i="${i}" x="${from}" y="0" width="${Math.max(1, to - from)}" height="${h}"
      data-tip="${esc(labels[i] || '')}&#10;£${homeMoney(vals[i])}"/>`;
  }).join('');
  return `<svg class="home-spark" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none" role="img" aria-label="Takings over the period">
      <path class="home-spark-area" d="${line} L${w} ${h} L0 ${h} Z"/>
      <path class="home-spark-line" d="${line}"/>
      ${xy.map(([x, y], i) => `<line class="home-spark-mark" data-i="${i}" x1="${x}" x2="${x}" y1="0" y2="${h}"/>`).join('')}
      ${strips}
    </svg>`;
}

const homeMoney = (minor) => (num(minor) / 100).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

function homeToday(data) {
  const body = $('home-today-body');
  if (!body) return;
  const t = data.totals || {};
  const p = data.previous || {};
  const gross = num(t.gross_minor);
  const before = num(p.gross_minor);
  const change = before ? ((gross - before) / before) * 100 : null;
  const label = data.window_kind === 'yesterday' ? 'Yesterday'
    : data.window_kind === 'custom' ? 'Chosen period'
      : data.window_days === 1 ? 'Today' : `Last ${data.window_days} days`;
  $('home-today-title').textContent = label;
  // The window is the title; beside it only which site or till, if one is picked.
  const win = $('dash-window') ? $('dash-window').textContent : '';
  $('home-today-window').textContent = win.includes(' · ') ? win.split(' · ').slice(1).join(' · ') : '';
  const byHour = data.window_days === 1 && data.window_kind !== 'custom';
  const rows = byHour ? (data.hourly || []) : (data.daily || []);
  const series = rows.map((x) => x.gross_minor);
  const pad = (n) => String(n).padStart(2, '0');
  const seriesLabels = rows.map((x) => (byHour
    ? `${pad(Number(x.hour))}:00 to ${pad((Number(x.hour) + 1) % 24)}:00`
    : (() => { const d = new Date(String(x.day).slice(0, 10) + 'T12:00:00'); return isNaN(d) ? String(x.day) : d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' }); })()));
  body.dataset.filled = '1';
  body.innerHTML = `
    <div class="home-overline">Takings</div>
    <div class="home-figure">£${homeMoney(gross)}</div>
    ${change === null
      ? `<div class="home-trend">Nothing to compare with yet</div>`
      : `<div class="home-trend ${change >= 0 ? 'up' : 'down'}">${change >= 0 ? '▲' : '▼'} ${Math.abs(change).toFixed(1)}% <span>${esc(homeVersus(data))}</span></div>`}
    ${homeSpark(series, seriesLabels)}
    <div class="home-mini">
      <div><span>Sales</span><b>${Number(t.sales || 0).toLocaleString('en-GB')}</b></div>
      <div><span>Average sale</span><b>£${homeMoney(t.average_minor)}</b></div>
      <div><span>Covers</span><b>${Number(t.covers || 0).toLocaleString('en-GB')}</b></div>
      <div><span>Net of VAT</span><b>£${homeMoney(gross - num(t.tax_minor))}</b></div>
    </div>`;
}

const HOME_ATTENTION = {
  out_of_stock: (n) => `${n} ${n === 1 ? 'product is' : 'products are'} out of stock`,
  low_stock: (n) => `${n} ${n === 1 ? 'product is' : 'products are'} running low`,
  tills_offline: (n) => `${n} ${n === 1 ? 'till has' : 'tills have'} gone quiet`,
};

let homeSummary = null;

/** Set-up steps and what needs attention, in one call (src/home_summary.js). */
async function loadHomeSummary() {
  const box = $('home-attention');
  const v2 = document.documentElement.dataset.shell === 'v2';
  if (!v2 && (!box || box.closest('[hidden]'))) return;
  try {
    homeSummary = await api('/home/summary');
  } catch (err) {
    homeCardFailed('home-attention', loadHomeSummary);
    return;
  }
  if (box) {
    const items = (homeSummary.attention || []).filter((a) => HOME_ATTENTION[a.kind]);
    box.dataset.filled = '1';
    box.innerHTML = items.length
      ? `<ul class="home-list">${items.map((a) => `
          <li class="home-item ${a.kind === 'low_stock' ? 'warn' : 'bad'}">
            <span class="home-dot" aria-hidden="true"></span>
            <span class="home-item-text">${esc(HOME_ATTENTION[a.kind](Number(a.count) || 0))}</span>
            <button type="button" class="v2-pill soft small" data-view="${esc(a.view)}">View</button>
          </li>`).join('')}</ul>`
      : '<div class="home-allgood"><span class="home-tick" aria-hidden="true">✓</span><div><b>All good</b><span class="muted small">Nothing needs you right now.</span></div></div>';
  }
  document.dispatchEvent(new CustomEvent('vesopa:home-summary', { detail: homeSummary }));
}

function trendHint(now, before) {
  const a = Number(now) || 0;
  const b = Number(before) || 0;
  if (!b) return '';
  const change = ((a - b) / b) * 100;
  return `${change >= 0 ? '▲' : '▼'} ${Math.abs(change).toFixed(1)}% vs previous`;
}

function shortDate(value) {
  const d = new Date(value);
  return Number.isNaN(d.getTime())
    ? String(value).slice(5)
    : d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
}

function tenderLabel(method) {
  const m = String(method || '').toLowerCase();
  return {
    cash: 'Cash', card: 'Card', voucher: 'Voucher', giftcard: 'Gift card',
    gift_card: 'Gift card', deposit: 'Deposit', account: 'On account',
    points: 'Loyalty points',
  }[m] || (m ? m[0].toUpperCase() + m.slice(1) : 'Other');
}

/** '2026-10-16 18:30:00' as '16 Oct 18:30'. */
function dashStamp(text) {
  const m = /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})/.exec(String(text || ''));
  if (!m) return String(text || '');
  const d = new Date(+m[1], +m[2] - 1, +m[3]);
  const day = d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
  return `${day} ${m[4]}:${m[5]}`;
}

/** A Date as the value a datetime-local input takes, in local time. */
function dashLocal(d) {
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

// Range switcher on the dashboard.
document.addEventListener('click', (e) => {
  const btn = e.target.closest('#dash-range .seg-btn');
  if (!btn) return;
  document.querySelectorAll('#dash-range .seg-btn')
    .forEach((b) => b.classList.toggle('active', b === btn));
  const form = $('dash-custom');
  if (btn.dataset.range === 'custom') {
    // Opens on today from midnight to now; the manager changes either end.
    if (!$('dash-custom-from').value) {
      const now = new Date();
      const midnight = new Date(now.getFullYear(), now.getMonth(), now.getDate());
      $('dash-custom-from').value = dashLocal(midnight);
      $('dash-custom-to').value = dashLocal(now);
    }
    form.hidden = false;
    $('dash-custom-from').focus();
    return;
  }
  form.hidden = true;
  if (btn.dataset.range === 'yesterday') {
    dashQuery = 'range=yesterday';
  } else {
    dashDays = Number(btn.dataset.days) || 1;
    dashQuery = `days=${dashDays}`;
  }
  loadDashboardAnalytics();
});

document.addEventListener('submit', (e) => {
  if (e.target.id !== 'dash-custom') return;
  e.preventDefault();
  const from = $('dash-custom-from').value;
  const to = $('dash-custom-to').value;
  const msg = $('dash-custom-msg');
  if (!from || !to || to <= from) {
    msg.textContent = 'The end has to be after the start.';
    return;
  }
  if (new Date(to) - new Date(from) > 730 * 86400000) {
    msg.textContent = 'Up to two years at a time.';
    return;
  }
  msg.textContent = '';
  dashQuery = `from=${encodeURIComponent(from)}&to=${encodeURIComponent(to)}`;
  loadDashboardAnalytics();
});

// ---- Promotions -----------------------------------------------------------

const PROMO_KINDS = {
  percent: 'Percentage off',
  amount: 'Amount off',
  fixed_price: 'Fixed price',
  multibuy: 'Multi-buy',
  bogof: 'Buy one get one',
};

async function loadPromotions() {
  const rows = await api('/promotions');
  const live = rows.filter((r) => r.active).length;

  statCards($('promo-stats'), [
    { label: 'Promotions', value: String(rows.length), tone: 'primary' },
    { label: 'Live now', value: String(live), tone: 'green' },
    { label: 'Multi-buy deals', value: String(rows.filter((r) => r.kind === 'multibuy').length) },
    { label: 'Scheduled', value: String(rows.filter((r) => r.starts_on).length), tone: 'blue' },
  ]);

  $('promotions').innerHTML = rows.map((r) => `
    <tr>
      <td><b>${esc(r.name)}</b></td>
      <td>${esc(PROMO_KINDS[r.kind] || r.kind)}</td>
      <td class="small">${esc(promoScope(r))}</td>
      <td>${esc(promoValue(r))}</td>
      <td class="small muted">${esc(promoWindow(r))}</td>
      <td>${r.badge_text
        ? `<span class="promo-badge" style="background:${esc(r.badge_colour || '#d81b60')}">${esc(r.badge_text)}</span>`
        : '<span class="muted small">—</span>'}</td>
      <td>${r.active ? '<span class="pill on">Live</span>' : '<span class="pill">Off</span>'}</td>
      <td class="right nowrap">
        ${rowCardActions({ kind: 'promo', id: r.id, name: r.name })}
        ${iconBtn('edit', 'Edit', `data-promo-edit="${r.id}"`)}
        ${iconBtn('del', 'Delete', `data-promo-del="${r.id}"`, 'danger')}
      </td>
    </tr>`).join('') || '<tr><td colspan="8" class="muted">No promotions yet.</td></tr>';

  // Performance, when there is any.
  try {
    const perf = await api(`/analytics/promotions?days=90`);
    Charts.ranked($('promo-chart'), (perf.promotions || []).map((p) => ({
      label: p.name,
      value: p.discount_minor,
      meta: `${p.uses} uses`,
    })));
  } catch { /* chart is a nicety; the table is the page */ }
}

function promoScope(r) {
  if (r.scope === 'order') return 'Whole sale';
  if (r.scope === 'department') return `Department: ${r.scope_value || 'any'}`;
  if (r.scope === 'group') return `Group: ${r.scope_value || 'any'}`;
  const count = (r.products || []).length;
  return count ? `${count} product${count === 1 ? '' : 's'}` : 'No products yet';
}

function promoValue(r) {
  switch (r.kind) {
    case 'percent': return `${(r.value / 10).toFixed(1)}%`;
    case 'amount': return `£${pounds(r.value)} off`;
    case 'fixed_price': return `£${pounds(r.value)}`;
    case 'multibuy': return `${r.buy_qty} for £${pounds(r.deal_price_minor)}`;
    case 'bogof': return `Buy ${r.buy_qty} get ${r.free_qty} free`;
    default: return '—';
  }
}

function promoWindow(r) {
  const from = r.starts_on ? new Date(r.starts_on).toLocaleDateString('en-GB') : null;
  const to = r.ends_on ? new Date(r.ends_on).toLocaleDateString('en-GB') : null;
  const parts = [];
  if (from || to) parts.push(`${from || '…'} → ${to || '…'}`);
  const days = promoDays(r.days_of_week);
  if (days) parts.push(days);
  if (r.start_time && r.end_time) {
    parts.push(`${String(r.start_time).slice(0, 5)}–${String(r.end_time).slice(0, 5)}`);
  }
  return parts.length ? parts.join(', ') : 'Always';
}

const PROMO_DAY_NAMES = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/** "Mon–Fri" style words for a days mask, or '' when it is every day. */
function promoDays(mask) {
  const m = /^[01]{7}$/.test(mask || '') ? mask : '1111111';
  if (m === '1111111') return '';
  if (m === '1111100') return 'Mon–Fri';
  if (m === '0000011') return 'Sat–Sun';
  return PROMO_DAY_NAMES.filter((_, i) => m[i] === '1').join(' ') || 'No days';
}

/**
 * The promotion form in plain words (owner, 2026-12-11: "I'm not understanding
 * the fields ... info icons ... two fields side by side ... user friendly").
 * Amounts are typed in pounds and percentages as percentages; promoPayload
 * turns them into what the till reads (pence, and percent x 10). Fields show
 * only for the kind of offer they belong to.
 */
const PROMO_MONEY = ['amount', 'fixed_price'];
function promoFields(row = {}) {
  const pounds = (m) => (m ? (Number(m) / 100).toFixed(2) : '');
  const kind = row.kind || 'percent';
  const valueShown = kind === 'percent' ? (row.value ? String(Number(row.value) / 10) : '')
    : PROMO_MONEY.includes(kind) ? pounds(row.value) : '';
  return [
    { type: 'section', key: 'offer', label: 'The offer' },
    { name: 'name', label: 'Name', value: row.name || '', required: true, placeholder: 'Happy hour, Two for £10 …',
      hint: 'What staff and customers see on the till and on the receipt.' },
    { name: 'kind', label: 'Type of offer', type: 'select', value: kind,
      options: Object.entries(PROMO_KINDS).map(([v, l]) => ({ value: v, label: l })),
      hint: 'Percentage off: 10% off. Amount off: £1 off each. Fixed price: each one sells at £3. Multi-buy: 3 for £10. Buy one get one: buy 2, get 1 free.' },
    { name: 'value', label: 'Percentage off (%)', type: 'number', value: kind === 'percent' ? valueShown : '', step: '0.1', min: '0', max: '100',
      placeholder: '10', showIf: { kind: ['percent'] }, hint: 'Taken off the price of each item it applies to. 12.5 works.' },
    { name: 'value_money', label: kind === 'fixed_price' ? 'Price each (£)' : 'Amount off each (£)', type: 'money', value: PROMO_MONEY.includes(kind) ? valueShown : '',
      placeholder: '1.00', showIf: { kind: PROMO_MONEY }, hint: 'Amount off: taken off each item. Fixed price: what each item sells for while the offer runs.' },
    { name: 'buy_qty', label: 'Buy', type: 'number', value: row.buy_qty || '', min: '0', placeholder: '3', pair: true,
      showIf: { kind: ['multibuy', 'bogof'] }, hint: 'How many go in one deal. "3 for £10" is 3; "Buy 2 get 1 free" is 2.' },
    { name: 'free_qty', label: 'Get free', type: 'number', value: row.free_qty || '', min: '0', placeholder: '1',
      showIf: { kind: ['bogof'] }, hint: 'How many of the cheapest in each group are free.' },
    { name: 'deal_price', label: 'For (£)', type: 'money', value: pounds(row.deal_price_minor), placeholder: '10.00',
      showIf: { kind: ['multibuy'] }, hint: 'What the whole group costs, e.g. £10 for 3.' },

    { type: 'section', key: 'where', label: 'What it applies to' },
    { name: 'scope', label: 'Applies to', type: 'select', value: row.scope || 'product',
      options: [
        { value: 'product', label: 'Chosen products' },
        { value: 'department', label: 'A department' },
        { value: 'group', label: 'A group' },
        { value: 'order', label: 'The whole sale' },
      ], hint: 'The whole sale takes the offer off the bill total.' },
    { name: 'scope_value', label: 'Department or group', value: row.scope_value || '', showIf: { scope: ['department', 'group'] },
      placeholder: 'Beers', hint: 'Its name exactly as it is in Departments or Groups.' },
    { name: 'products', label: 'Products', type: 'products', options: promoProductChoices, value: (row.products || []).map(String),
      showIf: { scope: ['product'] } },
    { name: 'min_spend', label: 'Minimum spend (£)', type: 'money', value: pounds(row.min_spend_minor), placeholder: 'None',
      hint: 'The bill must reach this before the offer applies. Leave empty for none.' },

    { type: 'section', key: 'when', label: 'When it runs' },
    { name: 'starts_on', label: 'Starts', type: 'date', value: dateVal(row.starts_on), pair: true, hint: 'Empty: from now.' },
    { name: 'ends_on', label: 'Ends', type: 'date', value: dateVal(row.ends_on), hint: 'Empty: until you turn it off.' },
    { name: 'days_of_week', label: 'Days', type: 'days', value: /^[01]{7}$/.test(row.days_of_week || '') ? row.days_of_week : '1111111',
      hint: 'Tap a day to turn it off or on.' },
    { name: 'start_time', label: 'From', type: 'time', value: row.start_time ? String(row.start_time).slice(0, 5) : '', pair: true,
      hint: 'Empty: all day. Needs Until as well.' },
    { name: 'end_time', label: 'Until', type: 'time', value: row.end_time ? String(row.end_time).slice(0, 5) : '',
      hint: 'Stops at this time. Earlier than From runs past midnight.' },

    { type: 'section', key: 'till', label: 'On the till' },
    { name: 'badge_text', label: 'Badge', value: row.badge_text || '', placeholder: 'OFFER', pair: true,
      hint: 'A word shown on the product’s button while the offer runs.' },
    { name: 'badge_colour', label: 'Badge colour', type: 'color', value: row.badge_colour || '#d81b60' },
    { name: 'priority', label: 'Priority', type: 'number', value: row.priority ?? 0, min: '0',
      hint: 'When two offers fit the same item, the higher number wins.' },
    { name: 'stackable', label: 'Can combine with other offers', type: 'checkbox', value: !!row.stackable },
    { name: 'active', label: 'Active', type: 'checkbox', value: row.active !== 0 },
  ];
}

/** The catalogue for the promotion's product picker, filled before the form opens. */
let promoProductChoices = [];
async function promoOpen(title, row, save) {
  try { promoProductChoices = (await api('/products')).filter((p) => !Number(p.is_modifier)); } catch { promoProductChoices = []; }
  modal(title, promoFields(row), save, { wizard: true });
  formShowIf($('modal-form'));
}

function dateVal(v) {
  if (!v) return '';
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? '' : d.toISOString().slice(0, 10);
}

function promoPayload(data) {
  const pence = (v) => Math.round((parseFloat(String(v ?? '').replace(/[£,\s]/g, '')) || 0) * 100);
  const kind = data.kind || 'percent';
  // A window needs both ends; one on its own is dropped rather than half-kept.
  const timed = data.start_time && data.end_time;
  const rest = { ...data };
  delete rest.value_money; delete rest.deal_price; delete rest.min_spend;
  return {
    ...rest,
    kind,
    days_of_week: /^[01]{7}$/.test(data.days_of_week || '') ? data.days_of_week : '1111111',
    start_time: timed ? data.start_time : '',
    end_time: timed ? data.end_time : '',
    // What the till reads: percent x 10, and pence.
    value: kind === 'percent' ? Math.round((parseFloat(data.value) || 0) * 10)
      : PROMO_MONEY.includes(kind) ? pence(data.value_money) : 0,
    buy_qty: Number(data.buy_qty) || 0,
    free_qty: kind === 'bogof' ? Number(data.free_qty) || 0 : 0,
    deal_price_minor: kind === 'multibuy' ? pence(data.deal_price) : 0,
    min_spend_minor: pence(data.min_spend),
    priority: Number(data.priority) || 0,
    stackable: ticked(data.stackable),
    active: ticked(data.active),
    scope_value: ['department', 'group'].includes(data.scope) ? (data.scope_value || '') : '',
    products: data.scope === 'product'
      ? [].concat(data.products ?? []).map(Number).filter((n) => Number.isFinite(n) && n > 0)
      : [],
  };
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'promo-add') {
    promoOpen('New promotion', {}, async (data) => {
      await api('/promotions', { method: 'POST', body: JSON.stringify(promoPayload(data)) });
      loadPromotions();
    });
  }
  const edit = e.target.dataset?.promoEdit;
  if (edit) {
    const rows = await api('/promotions');
    const row = rows.find((r) => String(r.id) === edit);
    if (row) {
      promoOpen('Edit promotion', row, async (data) => {
        await api(`/promotions/${edit}`, { method: 'PUT', body: JSON.stringify(promoPayload(data)) });
        loadPromotions();
      });
    }
  }
  const del = e.target.dataset?.promoDel;
  if (del && await confirmDialog('Delete this promotion?')) {
    await api(`/promotions/${del}`, { method: 'DELETE' });
    loadPromotions();
  }
});

// ---- Gift cards -----------------------------------------------------------

async function loadGiftCards() {
  const rows = await api('/gift-cards');
  const active = rows.filter((r) => r.status === 'active');
  const outstanding = active.reduce((s, r) => s + (r.balance_minor || 0), 0);
  const issued = rows.reduce((s, r) => s + (r.initial_minor || 0), 0);

  statCards($('gift-stats'), [
    { label: 'Cards issued', value: String(rows.length), tone: 'primary' },
    { label: 'Active', value: String(active.length), tone: 'green' },
    { label: 'Balance outstanding', value: `£${pounds(outstanding)}`, tone: 'amber',
      hint: 'Money owed in goods' },
    { label: 'Total issued', value: `£${pounds(issued)}` },
  ]);

  $('gift-cards').innerHTML = rows.map((r) => `
    <tr>
      <td><code>${esc(r.code)}</code></td>
      <td>${r.kind === 'paper' ? 'Paper' : 'Smart'}</td>
      <td>${esc(r.recipient_name || '—')}</td>
      <td class="right">£${pounds(r.initial_minor)}</td>
      <td class="right"><b>£${pounds(r.balance_minor)}</b></td>
      <td class="small muted">${r.expires_on ? new Date(r.expires_on).toLocaleDateString('en-GB') : '—'}</td>
      <td><span class="pill ${r.status === 'active' ? 'on' : ''}">${esc(r.status)}</span></td>
      <td class="right nowrap">
        ${rowCardActions({
          kind: 'giftcard', id: r.id, name: r.recipient_name || r.code,
          // A voided or spent card still prints and still opens: the holder has
          // to be able to see that the card was theirs and is empty, which is
          // the same reason loadSubject() keeps returning it.
        })}
        ${r.reloadable && r.status === 'active'
          ? iconBtn('topup', 'Top up', `data-gift-reload="${r.id}"`) : ''}
        ${iconBtn('history', 'History', `data-gift-history="${r.id}"`)}
        ${r.status === 'active'
          ? iconBtn('block', 'Void this card', `data-gift-void="${r.id}"`, 'danger') : ''}
      </td>
    </tr>`).join('') || '<tr><td colspan="8" class="muted">No gift cards issued yet.</td></tr>';
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'gift-add') {
    modal('Issue gift card', [
      { name: 'amount', label: 'Value (£)', type: 'number', value: '25' },
      { name: 'kind', label: 'Type', type: 'select', value: 'smart', options: [
        { value: 'smart', label: 'Smart — keeps a balance, reloadable' },
        { value: 'paper', label: 'Paper — redeemed once for its face value' },
      ] },
      { name: 'recipient_name', label: 'Recipient', value: '' },
      { name: 'expires_on', label: 'Expires', type: 'date', value: '' },
      { name: 'code', label: 'Code (blank to generate)', value: '' },
    ], async (data) => {
      await api('/gift-cards', {
        method: 'POST',
        body: JSON.stringify({
          initial_minor: pence(data.amount),
          kind: data.kind,
          recipient_name: data.recipient_name || null,
          expires_on: data.expires_on || null,
          code: data.code || undefined,
        }),
      });
      loadGiftCards();
    });
  }

  const reload = e.target.dataset?.giftReload;
  if (reload) {
    modal('Top up gift card', [
      { name: 'amount', label: 'Add (£)', type: 'number', value: '10' },
    ], async (data) => {
      await api(`/gift-cards/${reload}/reload`, {
        method: 'POST',
        body: JSON.stringify({ amount_minor: pence(data.amount) }),
      });
      loadGiftCards();
    });
  }

  const history = e.target.dataset?.giftHistory;
  if (history) {
    const txns = await api(`/gift-cards/${history}/transactions`);
    showPanel('Gift card history', `
      <table class="plain"><thead>
        <tr><th>When</th><th>Type</th><th class="right">Amount</th><th class="right">Balance</th><th>Note</th></tr>
      </thead><tbody>
        ${txns.map((t) => `<tr>
          <td class="small">${new Date(t.created_at).toLocaleString('en-GB')}</td>
          <td>${esc(t.kind)}</td>
          <td class="right ${t.amount_minor < 0 ? 'neg' : 'pos'}">£${pounds(Math.abs(t.amount_minor))}</td>
          <td class="right">£${pounds(t.balance_after)}</td>
          <td class="small muted">${esc(t.note || '')}</td>
        </tr>`).join('') || '<tr><td colspan="5" class="muted">No movements.</td></tr>'}
      </tbody></table>`);
  }

  const voidId = e.target.dataset?.giftVoid;
  if (voidId && await confirmDialog('Void this gift card? Its balance will no longer be redeemable.')) {
    await api(`/gift-cards/${voidId}/void`, { method: 'PUT' });
    loadGiftCards();
  }
});

// ---- Deposits -------------------------------------------------------------

/** Staff drink slips (2026-10-30, src/staff_drinks.js): the last 90 days. */
async function loadStaffDrinks() {
  const rows = await api('/staff-drinks?days=90');
  const used = rows.filter((r) => r.redeemed_at);
  const when = (v) => (v ? new Date(v).toLocaleString('en-GB', { dateStyle: 'short', timeStyle: 'short' }) : '');
  statCards($('staff-drink-stats'), [
    { label: 'Slips printed', value: String(rows.length), tone: 'primary', hint: 'Last 90 days' },
    { label: 'Redeemed', value: String(used.length), tone: 'green' },
    { label: 'Not yet used', value: String(rows.length - used.length), tone: 'amber' },
    { label: 'Value', value: `£${pounds(rows.reduce((s, r) => s + (r.price_minor || 0), 0))}`, tone: 'blue' },
  ]);
  $('staff-drinks').innerHTML = rows.map((r) => `
    <tr>
      <td><code>${esc(r.code)}</code></td>
      <td>${esc(r.product_name)}</td>
      <td class="right">£${pounds(r.price_minor || 0)}</td>
      <td class="small">${esc(when(r.issued_at))}${r.terminal ? `<br><span class="muted">${esc(r.terminal)}</span>` : ''}</td>
      <td class="small">${esc(r.sold_by || '—')}</td>
      <td class="small">${r.redeemed_at
        ? `${esc(when(r.redeemed_at))}<br><span class="muted">${esc([r.redeemed_by, r.redeemed_terminal].filter(Boolean).join(' · '))}</span>`
        : '<span class="pill">not used</span>'}</td>
    </tr>`).join('') || '<tr><td colspan="6" class="muted">No staff drink slips yet. Tick <b>Staff item</b> on a product to start.</td></tr>';
}

async function loadDeposits() {
  const rows = await api('/deposits');
  const held = rows.filter((r) => r.status === 'held');
  const outstanding = held.reduce((s, r) => s + (r.amount_minor - r.redeemed_minor), 0);

  statCards($('deposit-stats'), [
    { label: 'Deposits', value: String(rows.length), tone: 'primary' },
    { label: 'Currently held', value: String(held.length), tone: 'blue' },
    { label: 'Value held', value: `£${pounds(outstanding)}`, tone: 'amber',
      hint: 'Owed against future bills' },
    { label: 'Redeemed', value: String(rows.filter((r) => r.status === 'redeemed').length),
      tone: 'green' },
  ]);

  $('deposits').innerHTML = rows.map((r) => `
    <tr>
      <td><code>${esc(r.reference)}</code></td>
      <td>${esc(r.customer_name || '—')}<br><span class="muted small">${esc(r.customer_phone || '')}</span></td>
      <td class="small">${esc(r.description || '—')}</td>
      <td class="right">£${pounds(r.amount_minor)}</td>
      <td class="right">£${pounds(r.redeemed_minor)}</td>
      <td class="small muted">${r.due_on ? new Date(r.due_on).toLocaleDateString('en-GB') : '—'}</td>
      <td><span class="pill ${r.status === 'held' ? 'on' : ''}">${esc(r.status)}</span></td>
      <td class="right nowrap">
        ${printOnlyAction({
          what: 'deposit', id: r.id, name: r.customer_name || r.reference,
          why: 'A deposit is money held against a bill, not a card. It prints as '
            + 'a receipt.',
        })}
        ${iconBtn('edit', 'Edit', `data-deposit-edit="${r.id}"`)}
      </td>
    </tr>`).join('') || '<tr><td colspan="8" class="muted">No deposits taken yet.</td></tr>';
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'deposit-add') {
    modal('Take deposit', [
      { name: 'amount', label: 'Deposit (£)', type: 'number', value: '50' },
      { name: 'customer_name', label: 'Customer', value: '' },
      { name: 'customer_phone', label: 'Phone', value: '' },
      { name: 'description', label: 'What it is for', value: '' },
      { name: 'order_total', label: 'Expected total (£)', type: 'number', value: '' },
      { name: 'due_on', label: 'Due date', type: 'date', value: '' },
      { name: 'reference', label: 'Reference (blank to generate)', value: '' },
    ], async (data) => {
      await api('/deposits', {
        method: 'POST',
        body: JSON.stringify({
          amount_minor: pence(data.amount),
          customer_name: data.customer_name || null,
          customer_phone: data.customer_phone || null,
          description: data.description || null,
          order_total_minor: data.order_total ? pence(data.order_total) : null,
          due_on: data.due_on || null,
          reference: data.reference || undefined,
        }),
      });
      loadDeposits();
    });
  }

  const edit = e.target.dataset?.depositEdit;
  if (edit) {
    const rows = await api('/deposits');
    const row = rows.find((r) => r.id === edit);
    if (!row) return;
    modal('Edit deposit', [
      { name: 'customer_name', label: 'Customer', value: row.customer_name || '' },
      { name: 'customer_phone', label: 'Phone', value: row.customer_phone || '' },
      { name: 'description', label: 'What it is for', value: row.description || '' },
      { name: 'due_on', label: 'Due date', type: 'date', value: dateVal(row.due_on) },
      { name: 'status', label: 'Status', type: 'select', value: row.status, options: [
        { value: 'held', label: 'Held' },
        { value: 'redeemed', label: 'Redeemed' },
        { value: 'refunded', label: 'Refunded' },
        { value: 'forfeited', label: 'Forfeited' },
      ] },
      { name: 'notes', label: 'Notes', value: row.notes || '' },
    ], async (data) => {
      await api(`/deposits/${edit}`, { method: 'PUT', body: JSON.stringify(data) });
      loadDeposits();
    });
  }
});

// ---- Loyalty --------------------------------------------------------------

let loyaltyState = null;

async function loadLoyalty() {
  loyaltyState = await api('/loyalty');

  // The catalogue, so the membership note can name the product a renewal is
  // rung up as rather than quoting a number back. Without it the note said
  // "no product with that PLU" about a product that exists, because it was
  // looking in a list only the Products page fills.
  //
  // Awaited but not required: a venue that cannot load its catalogue should
  // still be able to set its points rules, so a failure here costs the
  // product's name and nothing else.
  try {
    crudProductChoices = await api('/products');
  } catch {
    crudProductChoices = [];
  }

  fillLoyaltyForm();
  renderTiers();
  loyaltyExample();

  try {
    const stats = await api('/analytics/loyalty?days=90');
    const byDay = {};
    (stats.movement || []).forEach((m) => {
      byDay[m.day] = byDay[m.day] || { earn: 0, redeem: 0 };
      byDay[m.day][m.kind] = Number(m.points) || 0;
    });
    Charts.line($('loyalty-chart'),
      Object.entries(byDay).map(([day, v]) => ({
        label: shortDate(day), value: v.earn,
      })),
      { format: (v) => `${v} pts` });

    Charts.ranked($('loyalty-top'), (stats.top_customers || []).map((c) => ({
      label: c.name || 'Guest',
      value: c.lifetime_spend_minor,
      meta: `${c.points_balance} pts${c.tier_name ? ` · ${c.tier_name}` : ''}`,
    })), { limit: 8 });

    const totals = (stats.tiers || []).reduce((s, t) => s + Number(t.customers || 0), 0);
    const points = (stats.tiers || []).reduce((s, t) => s + Number(t.points || 0), 0);
    statCards($('loyalty-stats'), [
      { label: 'Members', value: String(totals), tone: 'primary' },
      { label: 'Points outstanding', value: String(points), tone: 'amber',
        hint: `Worth £${pounds(points * (loyaltyState.point_value_minor || 1))}` },
      { label: 'Tiers', value: String((loyaltyState.tiers || []).length), tone: 'blue' },
      { label: 'Programme', value: loyaltyState.enabled ? 'On' : 'Off',
        tone: loyaltyState.enabled ? 'green' : 'red' },
    ]);
  } catch { /* stats are supplementary */ }
}

function fillLoyaltyForm() {
  document.querySelectorAll('[data-loy]').forEach((el) => {
    const v = loyaltyState[el.dataset.loy];
    if (el.type === 'checkbox') el.checked = !!Number(v);
    // Blank is a real answer for the membership product, and it is not the
    // same answer as zero: empty means "no product, ring a plain line", and 0
    // would be a PLU no venue has, which the till would look up, fail to find,
    // and fall back from silently for ever.
    else if (el.dataset.loy === 'membership_plu') el.value = v ?? '';
    // A day, not a number. `?? 0` on a date input would put "0" into a field
    // that only accepts YYYY-MM-DD, which browsers answer by showing an empty
    // box — so the setting would look unset every time the page was opened
    // and be silently cleared the next time it was saved.
    else if (el.dataset.loy === 'membership_renewal_date') el.value = v ?? '';
    else if (el.dataset.loy === 'earn_mode') el.value = v === 'stamps' ? 'stamps' : 'points';
    else el.value = v ?? 0;
  });
  membershipNote();
}

/// Say in words what the till will actually do, because the fields do not say
/// it on their own — and warn about the one setting that goes stale.
function membershipNote() {
  const el = $('loyalty-membership-note');
  if (!el || !loyaltyState) return;
  const months = Number(loyaltyState.membership_term_months) || 12;
  const fee = Number(loyaltyState.membership_fee_minor) || 0;
  const season = loyaltyState.membership_renewal_date || '';

  // Today in the same shape the server compares in: a plain calendar day.
  // Not `new Date(season) < new Date()`, which compares a UTC midnight against
  // a local moment and calls today's date yesterday all summer.
  const now = new Date();
  const today = [
    now.getFullYear(),
    String(now.getMonth() + 1).padStart(2, '0'),
    String(now.getDate()).padStart(2, '0'),
  ].join('-');
  const stale = season && season < today;

  /*
   * The stale-season warning.
   *
   * A season end is typed in months ahead, so there will be a morning after it
   * when nobody has moved it forward. The till does not renew to a date that
   * has passed — it falls back to the term, so nobody is handed an
   * already-expired card at the counter — but the venue has to be told, here,
   * where they can fix it.
   */
  const warn = $('loyalty-season-warning');
  if (warn) {
    warn.hidden = !stale;
    if (stale) {
      warn.textContent = `That date has passed. Until it is moved forward, `
        + `renewals at the till fall back to ${months} month`
        + `${months === 1 ? '' : 's'} from the day the fee is taken.`;
    }
  }

  const runsTo = season && !stale
    ? `moves the expiry to ${season}`
    : `moves the expiry on ${months} month${months === 1 ? '' : 's'}`;

  el.textContent = fee > 0
    ? `Renewing at the till puts £${pounds(fee)} on the bill and, once it is `
      + `paid, ${runsTo}. Which product the fee is rung up as is whichever `
      + `product you have ticked as renewing a membership; if none is on the `
      + `bill the till rings a plain “Membership renewal” line with no VAT on it.`
    : `No fee is set, so renewing adds nothing to the bill and simply `
      + `${runsTo} once the sale is settled.`;
}

function renderTiers() {
  const tiers = loyaltyState.tiers || [];
  $('loyalty-tiers').innerHTML = tiers.map((t, i) => `
    <div class="tier-row" data-tier="${i}">
      <input class="tier-name" value="${esc(t.name)}" placeholder="Tier name">
      <label class="tier-field">From £<input type="number" class="tier-spend"
        value="${((t.min_spend_minor || 0) / 100).toFixed(0)}"></label>
      <label class="tier-field">Disc %<input type="number" step="0.1" class="tier-disc"
        value="${Number(t.discount_percent || 0)}"></label>
      <label class="tier-field">×pts<input type="number" step="0.1" class="tier-mult"
        value="${Number(t.points_multiplier || 1)}"></label>
      <input type="color" class="tier-colour" value="${esc(t.colour || '#8e8e93')}">
      ${iconBtn('del', 'Remove this tier', `data-tier-del="${i}"`, 'danger')}
    </div>`).join('') || '<p class="muted small">No tiers. Everyone earns at the base rate.</p>';
}

function loyaltyExample() {
  const perPound = Number($('loyalty-tiers') && loyaltyState.points_per_pound) || 0;
  const value = Number(loyaltyState.point_value_minor) || 0;
  const minRedeem = Number(loyaltyState.min_redeem_points) || 0;
  const el = $('loyalty-example');
  if (!el) return;
  el.textContent = `A £25 sale earns ${Math.floor(25) * perPound} points. ` +
    `${minRedeem} points is worth £${pounds(minRedeem * value)}.`;
}

document.addEventListener('input', (e) => {
  if (!loyaltyState || !e.target.dataset?.loy) return;
  const key = e.target.dataset.loy;
  if (key === 'earn_mode') {
    loyaltyState[key] = e.target.value === 'stamps' ? 'stamps' : 'points';
  } else if (key === 'membership_plu') {
    const raw = e.target.value.trim();
    loyaltyState[key] = raw === '' ? null : Number(raw) || null;
  } else if (key === 'membership_renewal_date') {
    // A day, kept as the string the date input gives us. Everything else on
    // this form is a number and falls through to `Number(value) || 0` below —
    // which would turn "2027-08-31" into 0 and silently save a season of
    // nothing. Emptying the box is a real instruction and means "no season,
    // use the term", so it is stored as null rather than as ''.
    const raw = e.target.value.trim();
    loyaltyState[key] = raw === '' ? null : raw;
  } else {
    loyaltyState[key] = e.target.type === 'checkbox'
      ? (e.target.checked ? 1 : 0)
      : Number(e.target.value) || 0;
  }
  loyaltyExample();
  membershipNote();
});

document.addEventListener('click', async (e) => {
  if (e.target.id === 'tier-add') {
    loyaltyState.tiers = loyaltyState.tiers || [];
    loyaltyState.tiers.push({
      name: `Tier ${loyaltyState.tiers.length + 1}`,
      min_spend_minor: 0, discount_percent: 0, points_multiplier: 1,
      colour: (() => {
        // A tier's colour is stored, so it is resolved to a real value
        // here rather than kept as a `var()` — the swatch beside it is
        // an <input type="color">, which cannot hold one.
        const series = Charts.palette();
        return series[loyaltyState.tiers.length % series.length];
      })(),
    });
    renderTiers();
  }
  const del = e.target.dataset?.tierDel;
  if (del != null && loyaltyState) {
    loyaltyState.tiers.splice(Number(del), 1);
    renderTiers();
  }
  if (e.target.id === 'loyalty-save') {
    // Read the tier rows back out of the DOM: they are edited in place.
    const tiers = [...document.querySelectorAll('.tier-row')].map((row) => ({
      name: row.querySelector('.tier-name').value,
      min_spend_minor: pence(row.querySelector('.tier-spend').value),
      discount_percent: Number(row.querySelector('.tier-disc').value) || 0,
      points_multiplier: Number(row.querySelector('.tier-mult').value) || 1,
      colour: row.querySelector('.tier-colour').value,
    }));
    await api('/loyalty', {
      method: 'PUT',
      body: JSON.stringify({ ...loyaltyState, tiers }),
    });
    e.target.textContent = 'Saved ✓';
    setTimeout(() => { e.target.textContent = 'Save loyalty'; }, 1500);
    loadLoyalty();
  }
});

// ---- Wallet passes --------------------------------------------------------
//
// One set of branding, two platforms. The venue fills this in once and both an
// iPhone and an Android phone get a card that looks like the venue rather than
// like a default.
//
// The preview is the point of the page. A pass is a thing a customer looks at,
// and a form of colour pickers with no picture beside it is a form nobody can
// tell they have got right.

let walletState = null;
let walletApple = null;

const WALLET_KINDS = [
  { key: 'loyalty', label: 'Loyalty', field: 'Points', value: '240' },
  { key: 'customer', label: 'Membership', field: 'Member', value: 'S. Jones' },
  { key: 'giftcard', label: 'Gift card', field: 'Balance', value: '£25.50' },
  { key: 'staff', label: 'Staff', field: 'Staff', value: 'O. Price' },
  { key: 'promo', label: 'Offer', field: 'Offer', value: '2 for 1' },
];

async function loadWallet() {
  walletState = await api('/wallet/settings');

  for (const el of document.querySelectorAll('[data-wal]')) {
    const value = walletState[el.dataset.wal];
    if (el.type === 'checkbox') el.checked = !!Number(value);
    else if (el.type === 'color') el.value = normaliseHex(value, el.defaultValue);
    else el.value = value ?? '';
  }

  const live = WALLET_KINDS.filter((k) => Number(walletState[`${k.key}_enabled`]));
  statCards($('wallet-stats'), [
    {
      label: 'Passes',
      value: Number(walletState.enabled) ? 'On' : 'Off',
      tone: Number(walletState.enabled) ? 'green' : 'red',
    },
    { label: 'Cards offered', value: String(live.length), tone: 'primary',
      hint: live.map((k) => k.label).join(', ') || 'None' },
    // Filled in by loadWalletApple once it has asked. Not guessed from the
    // settings row: whether a pass can be *signed* is a property of the
    // deployment, not of what the venue has typed.
    { label: 'Apple Wallet', value: '…', tone: '' },
    { label: 'Cards issued', value: '…', tone: '' },
  ]);

  renderWalletArt();
  walletSaveButton('design');
  walletPreview();
  await Promise.all([
    loadWalletDesign(), loadWalletApple(), loadWalletPasses(), walletJoinCode(),
  ]);
  // The designer inherits from the form above, which is only filled in once
  // the settings have arrived -- so the first draw has to come after both.
  renderWalletKinds();
  walletDesignPreview();
}

/** A colour input will not accept an empty value, so blank means "the brand". */
function normaliseHex(value, fallback) {
  const hex = String(value || '').trim();
  return /^#?[0-9a-f]{6}$/i.test(hex) ? (hex.startsWith('#') ? hex : `#${hex}`) : fallback;
}

/**
 * The venue's initials, exactly as memberNumber() builds them in
 * src/wallet_apple.js: articles dropped, capped at three. Shown in the preview
 * so a venue can see what their members' numbers will actually read as before
 * anybody is handed one.
 */
const WAL_NOISE = ['the', 'a', 'an', 'of', 'and', 'at', 'on', '&'];
function walletInitials(venue) {
  return String(venue || '')
    .split(/[\s-]+/)
    .map((w) => w.replace(/[^A-Za-z]/g, ''))
    .filter((w) => w && !WAL_NOISE.includes(w.toLowerCase()))
    .slice(0, 3)
    .map((w) => w[0].toUpperCase())
    .join('') || 'V';
}

// The header field, top right of the card. Every kind but staff has one, and it
// is the field the push notification speaks through.
const WAL_HEADER = {
  loyalty: ['NEXT REWARD', '40 to go'],
  customer: ['TIER', 'Gold'],
  giftcard: ['GIFT CARD', '···· 0001'],
  promo: ['ENDS IN', '3 days'],
  staff: null,
};

// The loyalty strip carries a progress bar, and it is baked into the image
// rather than drawn by Wallet — PassKit has fields and images and nothing in
// between, so tools/wallet_art renders eleven states and the server picks one.
// The preview shows the 40% band so the bar is visible at all; a real card
// picks the step nearest that customer's balance.
const WAL_STRIP = { loyalty: 'strip_loyalty_p040' };

/** One row of "label / value" under the strip, per kind. */
function walletDetails(kind, venue) {
  const initials = walletInitials(venue);
  return ({
    loyalty: [['MEMBER', 'Sarah Jones'], ['TIER', 'Gold · 10% off'],
              ['MEMBER NO.', `${initials} · 0241`]],
    customer: [['YOUR DISCOUNT', '10% off'], ['MEMBER SINCE', 'March 2024'],
               ['MEMBER NO.', `${initials} · 0241`]],
    giftcard: [['FOR', 'Owen Price'], ['LOADED', 'of £50.00'], ['EXPIRES', '2027-01-14']],
    staff: [['ROLE', 'Manager'], ['SITE', venue], ['CARD', '999900007']],
    promo: [['WHEN', 'Mon–Fri, 5pm–7pm'], ['ENDS', '2026-12-31']],
  })[kind] || [];
}

/**
 * One card, drawn.
 *
 * Not a mock-up of Apple's chrome — that would be a promise this page cannot
 * keep, because iOS draws the card and its rendering is not ours. It is the
 * four things the venue actually controls: the artwork, the colours, the words
 * and which fields carry them, in the arrangement the pass puts them in.
 *
 * Apple lays a pass out at 375pt wide and this is capped to match. It used to
 * render at whatever width the panel happened to be, which made a loyalty card
 * look like a poster and hid how little room the fields actually have. A design
 * that only works at 600px wide is a design that does not work.
 *
 * The fields shown are the ones buildPassJson() actually writes, in the same
 * order and the same three tiers, so this stops being decoration and starts
 * being a rehearsal.
 */
function walletCardHtml(kind, d) {
  const meta = WALLET_KINDS.find((k) => k.key === kind) || WALLET_KINDS[0];
  const background = d.hex_background || '#111111';
  const foreground = d.hex_foreground || '#F2F4F0';
  const label = d.hex_label || '#A5C715';
  const programme = d.program_name || 'Your Rewards';
  const venue = d.issuer_name || 'Your venue';

  const details = walletDetails(kind, venue)
    .map(([l, v]) => `
      <div class="wal-pass-field">
        <span class="wal-pass-label" style="color:${esc(label)}">${esc(l)}</span>
        <span class="wal-pass-small">${esc(v)}</span>
      </div>`)
    .join('');

  const header = WAL_HEADER[kind];

  // The venue's own band when they have uploaded one, otherwise the artwork
  // generated for this kind. Same order of preference as artworkFor() on the
  // server, so the preview and the card agree about which picture wins.
  const strip = d.strip_url
    ? esc(d.strip_url)
    : `/assets/wallet/${esc(WAL_STRIP[kind] || `strip_${kind}`)}.png`;

  return `
    <figure class="wal-pass" style="background:${esc(background)};color:${esc(foreground)}">
      <div class="wal-pass-head">
        <img class="wal-pass-mark" src="${d.logo_url ? esc(d.logo_url) : '/assets/wallet/logo@2x.png'}" alt="">
        <span class="wal-pass-logo">${esc(venue)}</span>
        ${header ? `
        <span class="wal-pass-header">
          <span class="wal-pass-label" style="color:${esc(label)}">${esc(header[0])}</span>
          <span class="wal-pass-small">${esc(header[1])}</span>
        </span>` : ''}
      </div>
      <div class="wal-pass-strip" style="background-image:url('${strip}')">
        <div class="wal-pass-primary">
          <span class="wal-pass-label" style="color:${esc(label)}">${esc(meta.field)}</span>
          <span class="wal-pass-value">${esc(meta.value)}</span>
        </div>
      </div>
      ${details ? `<div class="wal-pass-fields">${details}</div>` : ''}
      <div class="wal-pass-foot">
        <span class="wal-pass-code"></span>
        <span class="wal-pass-venue" style="color:${esc(label)}">${esc(programme)}</span>
      </div>
    </figure>`;
}

/**
 * The venue-wide preview: every card they have switched on, in their colours.
 *
 * Reads the form rather than the saved row, so it moves while a colour is being
 * dragged. Per-card overrides are deliberately not applied here — this tab is
 * the look everything starts from, and showing five already-overridden cards
 * would hide the thing being edited.
 */
function walletPreview() {
  const read = (name) => {
    const el = document.querySelector(`[data-wal="${name}"]`);
    return el ? el.value : '';
  };
  const base = {
    hex_background: read('hex_background'),
    hex_foreground: read('hex_foreground'),
    hex_label: read('hex_label'),
    program_name: read('program_name'),
    issuer_name: read('issuer_name'),
    // The two pictures live on walletState rather than in an input, so they are
    // taken from there — and the venue's band is `photo_url`, which is what a
    // card with no design of its own falls back to.
    strip_url: (walletState && walletState.photo_url) || '',
    logo_url: (walletState && walletState.logo_url) || '',
  };

  const cards = WALLET_KINDS.filter((k) =>
    document.querySelector(`[data-wal="${k.key}_enabled"]`)?.checked
  );

  const box = $('wallet-preview');
  if (box) {
    box.innerHTML = (cards.length ? cards : [WALLET_KINDS[0]])
      .map((k) => walletCardHtml(k.key, base)).join('');
  }

  // The designer's card sits on another tab and shows the same venue defaults
  // under whatever that card overrides, so it has to move too.
  walletDesignPreview();
}


// ---------------------------------------------------------------------------
// The pass designer
// ---------------------------------------------------------------------------
//
// Five cards, designed one at a time, each against a live drawing of itself.
//
// WHAT WAS WRONG WITH WHAT THIS REPLACED
//
// One set of colours for all five cards, and a column of free-text boxes. A
// venue whose gift card should look nothing like its staff card had no way to
// say so -- and epos_wallet_programs, which exists precisely to hold that, had
// no route pointing at it. So the answer to "where do I design the cards" was
// "you cannot", given by a screen that looked as though you could.
//
// THE RULE THE WHOLE SCREEN RESTS ON
//
// Blank means inherit. A venue sets its look once on the Programme tab, opens
// one card, changes the two things that should differ, and the other four stay
// in step with the venue's brand for ever after. That is why every box here
// shows the inherited value as its placeholder and why "Use the venue's look"
// clears rather than copies: copying would freeze today's brand into a card
// nobody remembers overriding.

/** The five designs as the server resolved them, and which one is open. */
let walletPrograms = null;
let walletDesignKind = 'loyalty';
/** Edits not yet saved, per kind. Cleared when a card is saved or reset. */
let walletDesignDraft = {};

/**
 * Apple's own pixel sizes. The browser is the codec; see POST /wallet/artwork.
 *
 * OUT_* is @1x and the upload sends @2x alongside it. These are Apple's
 * published sizes for a storeCard: 375x123 for the strip, 160x50 for the logo.
 * Google accepts anything and crops to its own ratio, so matching Apple exactly
 * is the constraint that satisfies both.
 */
const WAL_ART = {
  strip: { OUT_W: 375, OUT_H: 123, VIEW_W: 330, VIEW_H: 108 },
  logo: { OUT_W: 160, OUT_H: 50, VIEW_W: 288, VIEW_H: 90 },
};

async function loadWalletDesign() {
  try {
    walletPrograms = await api('/wallet/programs');
  } catch {
    // A server without the migration. The rest of the Wallet screen works, and
    // saying so beats an empty panel that reads as a card with no design.
    $('wal-design-editor').innerHTML =
      '<p class="muted small">The pass designer is not available on this server yet.</p>';
    return;
  }
  walletDesignDraft = {};
  renderWalletKinds();
  renderWalletDesignEditor();
}

/** The design currently on screen: what was saved, plus anything unsaved. */
function walletDesignOf(kind) {
  const saved = (walletPrograms || []).find((p) => p.kind === kind) || { kind };
  return { ...saved, ...(walletDesignDraft[kind] || {}) };
}

/**
 * What the card will actually look like: the venue's own branding with this
 * card's overrides laid on top.
 *
 * The same merge readProgramBrand() does on the server, and it has to stay the
 * same one — a preview that resolves inheritance differently from the thing
 * that builds the pass is worse than no preview, because it is believed.
 */
function walletResolved(kind) {
  const design = walletDesignOf(kind);
  const venue = (name) => {
    const el = document.querySelector(`[data-wal="${name}"]`);
    return el ? el.value : (walletState ? walletState[name] : '') || '';
  };
  const pick = (field) => {
    const own = String(design[field] ?? '').trim();
    return own || venue(field);
  };
  return {
    hex_background: pick('hex_background'),
    hex_foreground: pick('hex_foreground'),
    hex_label: pick('hex_label'),
    program_name: pick('program_name'),
    issuer_name: venue('issuer_name'),
    logo_url: venue('logo_url'),
    // This card's own band, then the venue's. Same order artworkFor() uses on
    // the server, so the preview and the issued card agree about which picture
    // wins.
    strip_url: String(design.strip_url ?? '').trim() || venue('photo_url'),
  };
}

function renderWalletKinds() {
  const nav = $('wal-kinds');
  if (!nav) return;

  nav.innerHTML = WALLET_KINDS.map((k) => {
    const design = walletDesignOf(k.key);
    const on = document.querySelector(`[data-wal="${k.key}_enabled"]`)?.checked;
    // "Own look" is the honest word for it: the row exists in the table either
    // way, and what a manager wants to know at a glance is which of the five
    // they have actually changed.
    const own = ['program_name', 'hex_background', 'hex_foreground', 'hex_label',
      'strip_url', 'terms', 'change_message']
      .some((f) => String(design[f] ?? '').trim());
    const dirty = Boolean(walletDesignDraft[k.key]);
    return `
      <button class="wal-kind${k.key === walletDesignKind ? ' on' : ''}"
              data-walkind="${esc(k.key)}" role="tab">
        <span class="wal-kind-name">${esc(k.label)}</span>
        <span class="wal-kind-meta">
          ${on ? '' : '<span class="pill">not issued</span>'}
          ${own ? '<span class="pill on">own look</span>' : ''}
          ${dirty ? '<span class="pill amber">unsaved</span>' : ''}
        </span>
      </button>`;
  }).join('');
}

function renderWalletDesignEditor() {
  const box = $('wal-design-editor');
  if (!box || !walletPrograms) return;

  const kind = walletDesignKind;
  const design = walletDesignOf(kind);
  const meta = WALLET_KINDS.find((k) => k.key === kind) || WALLET_KINDS[0];
  const venue = (name) => {
    const el = document.querySelector(`[data-wal="${name}"]`);
    return el ? el.value : '';
  };

  // Every colour input needs a value -- a browser will not accept an empty one
  // -- so an inherited colour shows the venue's, and the switch beside it is
  // what says whether this card owns it. Without that switch there would be no
  // way to tell "the same as the venue" from "deliberately this colour", and no
  // way back to inheriting once anything was touched.
  const colour = (field, label) => {
    const own = String(design[field] ?? '').trim();
    return `
      <div class="wal-colour">
        <label>${esc(label)}
          <input type="color" data-design="${esc(field)}"
                 value="${esc(normaliseHex(own || venue(field), '#111111'))}">
        </label>
        <label class="check small">
          <input type="checkbox" data-design-own="${esc(field)}" ${own ? 'checked' : ''}>
          Own colour
        </label>
      </div>`;
  };

  box.innerHTML = `
    <div class="card rd-card">
      <h3>${esc(meta.label)} card</h3>
      <p class="muted small">
        Anything left alone here follows the venue's own look, so changing the
        brand later changes this card with it. Fill something in and this card
        keeps it.
      </p>

      <label>Name on the card
        <input type="text" maxlength="120" data-design="program_name"
               value="${esc(design.program_name || '')}"
               placeholder="${esc(venue('program_name') || 'Your Rewards')}">
      </label>

      <h4>Colours</h4>
      <div class="wal-colours-grid">
        ${colour('hex_background', 'Background')}
        ${colour('hex_foreground', 'Text')}
        ${colour('hex_label', 'Labels')}
      </div>

      <h4>Artwork</h4>
      <p class="muted small">
        The band across the card. Choose a picture and you get a frame to move
        and zoom it in — what you frame is what is saved, at the two sizes Apple
        needs and the one Google fetches. Both phones show the same band.
      </p>
      <div class="wal-art">
        <div class="wal-art-preview">
          ${design.strip_url
            ? `<img src="${esc(design.strip_url)}" alt="Card artwork">`
            : '<span class="muted small">Using the generated artwork</span>'}
        </div>
        <div class="wal-art-actions">
          <label class="btn small">Choose a picture
            <input type="file" accept="image/*" id="wal-art-file" hidden>
          </label>
          ${design.strip_url
            ? '<button class="btn small ghost" id="wal-art-clear">Use the generated artwork</button>'
            : ''}
        </div>
      </div>

      <h4>Words</h4>
      <label>What the phone says when this card changes
        <input type="text" maxlength="255" data-design="change_message"
               value="${esc(design.change_message || '')}"
               placeholder="Your balance is now %@">
      </label>
      <p class="muted small">
        <code>%@</code> is replaced by the new value. Leave it blank and the
        card updates silently.
      </p>
      <label>Terms for this card
        <textarea rows="3" data-design="terms"
                  placeholder="${esc(venue('terms') || 'Follows the venue’s terms')}">${esc(design.terms || '')}</textarea>
      </label>

      <div class="wal-design-actions">
        <button class="btn primary" id="wal-design-save">Save this card</button>
        <button class="btn ghost" id="wal-design-reset">Use the venue's look</button>
        <span class="muted small" id="wal-design-note"></span>
      </div>
    </div>`;

  walletDesignPreview();
}

/**
 * Whether the page's own Save button applies to what is on screen.
 *
 * "Save branding" saves the venue's settings, and the Design tab does not have
 * any: each card has its own Save this card, and pressing the wrong one is the
 * kind of thing that teaches somebody their changes are not being kept. So the
 * header button is hidden on the tab it cannot save.
 */
function walletSaveButton(tab) {
  const save = $('wallet-save');
  if (save) save.hidden = tab === 'design';
}

function walletDesignPreview() {
  const box = $('wal-design-card');
  if (!box || !walletPrograms) return;
  box.innerHTML = walletCardHtml(walletDesignKind, walletResolved(walletDesignKind));
}

/** Record one edit without redrawing the editor out from under the cursor. */
function walletDesignEdit(field, value) {
  const kind = walletDesignKind;
  walletDesignDraft[kind] = { ...(walletDesignDraft[kind] || {}), [field]: value };
  walletDesignPreview();
  renderWalletKinds();
}

document.addEventListener('click', async (e) => {
  // ---- Tabs ----
  const tab = e.target.closest && e.target.closest('[data-waltab]');
  if (tab) {
    const want = tab.dataset.waltab;
    document.querySelectorAll('[data-waltab]').forEach((t) =>
      t.classList.toggle('on', t === tab));
    document.querySelectorAll('[data-walpanel]').forEach((p) => {
      p.hidden = p.dataset.walpanel !== want;
    });
    // The join code draws into a panel that was display:none when it was first
    // asked for, and an SVG measured at zero stays at zero. Redrawn on arrival.
    if (want === 'programme') walletJoinCode();
    walletSaveButton(want);
    return;
  }

  // ---- Which card ----
  const kindBtn = e.target.closest && e.target.closest('[data-walkind]');
  if (kindBtn) {
    walletDesignKind = kindBtn.dataset.walkind;
    renderWalletKinds();
    renderWalletDesignEditor();
    return;
  }

  // ---- Clear the artwork ----
  if (e.target.id === 'wal-art-clear') {
    walletDesignEdit('strip_url', '');
    renderWalletDesignEditor();
    return;
  }

  // ---- Save one card ----
  if (e.target.id === 'wal-design-save') {
    const kind = walletDesignKind;
    const body = {};
    for (const el of document.querySelectorAll('#wal-design-editor [data-design]')) {
      body[el.dataset.design] = el.value;
    }
    // A colour whose "Own colour" box is clear is stored as '' — which the
    // server and readProgramBrand() both read as "inherit". This is the only
    // way back to the venue's look once a colour has been picked, because the
    // input itself can never be empty.
    for (const el of document.querySelectorAll('#wal-design-editor [data-design-own]')) {
      if (!el.checked) body[el.dataset.designOwn] = '';
    }
    body.strip_url = walletDesignOf(kind).strip_url || '';

    e.target.disabled = true;
    try {
      const saved = await api(`/wallet/programs/${encodeURIComponent(kind)}`, {
        method: 'PUT', body: JSON.stringify(body),
      });
      walletPrograms = (walletPrograms || []).map((p) => (p.kind === kind ? saved : p));
      delete walletDesignDraft[kind];
      renderWalletKinds();
      renderWalletDesignEditor();
      $('wal-design-note').textContent = 'Saved ✓';
      setTimeout(() => {
        const note = $('wal-design-note');
        if (note) note.textContent = '';
      }, 1500);
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    } finally {
      e.target.disabled = false;
    }
    return;
  }

  // ---- Back to the venue's look ----
  if (e.target.id === 'wal-design-reset') {
    if (!await confirmDialog(
      'Put this card back to the venue’s own look?\n\n'
      + 'Its name, colours, artwork and words are cleared, and it follows the '
      + 'Programme tab again from now on.'
    )) return;
    const kind = walletDesignKind;
    try {
      const saved = await api(`/wallet/programs/${encodeURIComponent(kind)}`, {
        method: 'PUT',
        body: JSON.stringify({
          program_name: '', hex_background: '', hex_foreground: '', hex_label: '',
          strip_url: '', terms: '', change_message: '',
        }),
      });
      walletPrograms = (walletPrograms || []).map((p) => (p.kind === kind ? saved : p));
      delete walletDesignDraft[kind];
      renderWalletKinds();
      renderWalletDesignEditor();
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
  }
});

document.addEventListener('input', (e) => {
  if (e.target.matches('#wal-design-editor [data-design]')) {
    walletDesignEdit(e.target.dataset.design, e.target.value);
  }
});

document.addEventListener('change', async (e) => {
  // "Own colour" off means inherit; on means keep what the swatch is showing.
  if (e.target.matches('#wal-design-editor [data-design-own]')) {
    const field = e.target.dataset.designOwn;
    const swatch = document.querySelector(`#wal-design-editor [data-design="${field}"]`);
    walletDesignEdit(field, e.target.checked && swatch ? swatch.value : '');
    return;
  }

  // ---- The artwork ----
  if (e.target.id === 'wal-art-file') {
    const file = e.target.files && e.target.files[0];
    e.target.value = '';
    if (!file) return;

    let blobs;
    try {
      blobs = await cropWalletArt(file);
    } catch {
      return; // cancelled, or not an image
    }

    try {
      walletDesignEdit('strip_url', await uploadWalletArt(blobs));
      renderWalletDesignEditor();
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    return;
  }

  // ---- The venue's own band and mark, on the Programme tab ----
  const field = e.target.closest && e.target.closest('.wal-art[data-artfield]');
  if (field && e.target.type === 'file') {
    const file = e.target.files && e.target.files[0];
    e.target.value = '';
    if (!file) return;

    let blobs;
    try {
      blobs = await cropWalletArt(file, field.dataset.artshape);
    } catch {
      return; // cancelled, or not an image
    }
    try {
      walletSetArt(field.dataset.artfield, await uploadWalletArt(blobs));
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
  }
});

/** Send both scales, and hand back the address they are served at. */
async function uploadWalletArt(blobs) {
  const body = new FormData();
  body.append('x1', blobs.x1, 'art.png');
  body.append('x2', blobs.x2, 'art@2x.png');
  const res = await fetch('/api/wallet/artwork', {
    method: 'POST',
    headers: token ? { Authorization: `Bearer ${token}` } : {},
    body,
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || 'Upload failed');
  return data.url;
}

/**
 * Hold one of the venue's two pictures.
 *
 * Kept on walletState rather than in a hidden input, because there is no input
 * to keep it in — the control is a thumbnail and two buttons. The Save branding
 * button reads walletState for exactly these two fields, so an upload is not
 * live until it is saved, which matches every other field on the tab.
 */
function walletSetArt(fieldName, url) {
  if (!walletState) return;
  walletState[fieldName] = url || '';
  renderWalletArt();
  walletPreview();
}

/** Draw both venue pictures from whatever walletState currently holds. */
function renderWalletArt() {
  for (const box of document.querySelectorAll('.wal-art[data-artfield]')) {
    const url = walletState ? walletState[box.dataset.artfield] || '' : '';
    const preview = box.querySelector('.wal-art-preview');
    preview.innerHTML = url
      ? `<img src="${esc(url)}" alt="">`
      : '<span class="muted small">Vesopa artwork</span>';
    const clear = box.querySelector('[data-artclear]');
    if (clear) clear.hidden = !url;
  }
}

document.addEventListener('click', (e) => {
  const clear = e.target.closest && e.target.closest('.wal-art [data-artclear]');
  if (clear) walletSetArt(clear.closest('.wal-art').dataset.artfield, '');
});

/**
 * Frame one picture, and hand back the two sizes Apple wants.
 *
 * openCropper() is the back office's existing zoom/pan/crop frame, already used
 * for product pictures and already tested. It returns one PNG at the shape it
 * was given, so this asks it once at @2x -- the larger of the two, so nothing
 * is upscaled -- and halves that on a canvas for the @1x. Downscaling a picture
 * the browser has already decoded is the one image operation that needs no
 * library and cannot go wrong.
 */
async function cropWalletArt(file, which = 'strip') {
  const shape = WAL_ART[which] || WAL_ART.strip;
  CROP_SHAPES.wallet_strip = {
    OUT_W: shape.OUT_W * 2, OUT_H: shape.OUT_H * 2,
    VIEW_W: shape.VIEW_W, VIEW_H: shape.VIEW_H,
  };
  const x2 = await openCropper(file, 'wallet_strip');
  if (!x2) throw new Error('cancelled');
  return { x2, x1: await halveBlob(x2, shape.OUT_W, shape.OUT_H) };
}

/** The same picture at half the size, as a PNG blob. */
function halveBlob(blob, width, height) {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(blob);
    const img = new Image();
    img.onload = () => {
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const ctx = canvas.getContext('2d');
      ctx.imageSmoothingQuality = 'high';
      ctx.drawImage(img, 0, 0, width, height);
      URL.revokeObjectURL(url);
      canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('resize failed'))), 'image/png');
    };
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('bad image')); };
    img.src = url;
  });
}

/**
 * Whether this deployment can actually sign an Apple pass, and what is missing.
 *
 * Every problem is named. The whole failure mode of a `.pkpass` is that a bad
 * one produces no diagnostic anywhere — iOS says "Safari cannot download this
 * file" whatever is wrong — so this screen is the only place the reason is ever
 * visible.
 */
async function loadWalletApple() {
  try {
    walletApple = await api('/wallet/apple/status');
  } catch (e) {
    $('wallet-apple-status').innerHTML =
      '<p class="muted small">Apple Wallet is not available on this server.</p>';
    return;
  }

  const stat = document.querySelectorAll('#wallet-stats .stat-card')[2];
  if (stat) {
    stat.querySelector('.stat-value').textContent =
      walletApple.configured ? 'Ready' : 'Not set up';
    stat.classList.add(walletApple.configured ? 'green' : 'amber');
  }

  // The third cell names the file that will actually sign, not the file this
  // page once expected to find. One shared bundle covering all five is the
  // documented arrangement, and the old wording called that "missing".
  const certs = (walletApple.certificates || [])
    .map(
      (c) => `<tr>
        <td>${esc(c.label)}</td>
        <td class="small muted"><code>${esc(c.pass_type_id)}</code></td>
        <td>${c.present
          ? `<span class="pill on">signing</span>
             <span class="muted small">${esc(c.file)}${c.shared ? ' (shared)' : ''}</span>`
          : `<span class="pill">${esc(c.expected_file || c.file)} missing</span>`}</td>
      </tr>`
    )
    .join('');

  $('wallet-apple-status').innerHTML = `
    ${walletApple.configured
      ? `<p class="muted small">Signing as team <code>${esc(walletApple.team_id)}</code>
           using ${esc(walletApple.openssl)}.</p>`
      : `<div class="callout warn"><b>Apple passes cannot be signed yet.</b><ul>${
          (walletApple.problems || []).map((p) => `<li>${esc(p)}</li>`).join('')
        }</ul>
        <p class="small">The five public certificates are in
        <code>passes_and_oauth/</code>. The private keys are not, and must never
        be — they are supplied to the server as <code>.p12</code> files.</p></div>`}
    <table class="table"><tbody>${certs}</tbody></table>
    <p class="muted small">${walletApple.push_updates
      ? 'Passes update themselves in the customer’s wallet.'
      : 'Passes are correct when issued and refresh when the code is scanned again. Automatic updates need a web service URL.'}</p>`;

  // The history sits under the same tab, so a venue looking at "can we issue
  // passes" also sees whether anybody has one.
  loadWalletEvents();

  const refresh = $('wallet-events-refresh');
  if (refresh && !refresh.dataset.wired) {
    refresh.dataset.wired = '1';
    refresh.addEventListener('click', loadWalletEvents);
    $('wallet-events-trouble').addEventListener('change', loadWalletEvents);
    $('wallet-events-serial').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') loadWalletEvents();
    });
  }
}

/**
 * What has actually happened to this venue's passes.
 *
 * WHY THIS SCREEN EXISTS
 *
 * Everything a pass does after it leaves the server happens on somebody else's
 * phone. There is no app to instrument and no crash report to read, so when a
 * customer says "it never updated" the only evidence is what the server saw:
 * the card was built, a phone registered, a push went out, Apple refused it.
 * That story was previously spread across one overwritable error column and a
 * log file on the server that no venue can reach.
 */
async function loadWalletEvents() {
  const box = $('wallet-events');
  const summaryBox = $('wallet-events-summary');
  if (!box) return;

  const params = new URLSearchParams({ limit: '150' });
  if ($('wallet-events-trouble') && $('wallet-events-trouble').checked) params.set('trouble', '1');
  const serial = $('wallet-events-serial') && $('wallet-events-serial').value.trim();
  if (serial) params.set('serial', serial);

  let data;
  try {
    data = await api(`/wallet/apple/events?${params}`);
  } catch (e) {
    box.innerHTML = '<p class="muted small">No wallet activity is recorded on this server yet.</p>';
    if (summaryBox) summaryBox.innerHTML = '';
    return;
  }

  const s = data.summary || {};
  if (summaryBox) {
    /*
     * Built and downloaded side by side on purpose.
     *
     * A column of successful builds looks healthy until you notice none were
     * downloaded — which is what a broken QR code looks like from here, and it
     * is invisible if you only count the thing that worked.
     */
    summaryBox.innerHTML = `
      <p class="muted small">Last ${s.days || 7} days:
        <b>${s.built || 0}</b> built,
        <b>${s.downloaded || 0}</b> added to a phone,
        <b>${s.registered || 0}</b> registered for updates,
        <b>${s.refreshed || 0}</b> refreshed,
        <b>${s.pushed || 0}</b> pushed${s.push_failed ? `, <b>${s.push_failed}</b> pushes failed` : ''}${
          s.unregistered ? `, <b>${s.unregistered}</b> removed` : ''}.
        ${s.avg_build_ms ? `A card takes about ${s.avg_build_ms}ms to sign.` : ''}
        ${s.failures ? `<span class="pill warn">${s.failures} problem${s.failures === 1 ? '' : 's'}</span>` : ''}
      </p>`;
  }

  const rows = data.events || [];
  if (!rows.length) {
    box.innerHTML = '<p class="muted small">Nothing yet. Hand out a card and it will appear here.</p>';
    return;
  }

  const WORDS = {
    built: 'Card built',
    downloaded: 'Added to a phone',
    registered: 'Registered for updates',
    unregistered: 'Removed from a phone',
    refreshed: 'Refreshed on a phone',
    pushed: 'Update pushed',
    push_failed: 'Update failed',
    device_log: 'Reported by Apple',
    error: 'Failed',
  };

  box.innerHTML = `<table class="table"><thead><tr>
      <th>When</th><th>What</th><th>Card</th><th>Detail</th>
    </tr></thead><tbody>${rows
      .map((r) => {
        const when = new Date(r.created_at);
        /*
         * Joined, not concatenated.
         *
         * Each part carried its own leading separator, so a row with a size and
         * no detail — which is every download — rendered as "· 341KB" with a
         * dot floating in front of it.
         */
        const detail = [
          r.detail,
          r.bytes ? `${Math.round(r.bytes / 1024)}KB` : null,
          r.ms ? `${r.ms}ms` : null,
        ]
          .filter(Boolean)
          .map((part) => esc(part))
          .join(' · ');
        return `<tr${r.ok ? '' : ' class="warn-row"'}>
          <td class="small muted" title="${esc(when.toISOString())}">${esc(
            when.toLocaleString('en-GB', { dateStyle: 'short', timeStyle: 'short' }),
          )}</td>
          <td>${r.ok ? '' : '<span class="pill warn">!</span> '}${esc(WORDS[r.event] || r.event)}</td>
          <td class="small muted">${esc(r.kind || '')}${
            r.serial_number ? `<br><code>${esc(String(r.serial_number).slice(0, 8))}…</code>` : ''
          }</td>
          <td class="small muted">${detail}</td>
        </tr>`;
      })
      .join('')}</tbody></table>
    <p class="muted small">Kept for ${data.retain_days || 90} days.</p>`;
}

/**
 * Every card handed out, and when.
 *
 * WHY THE DATES AND THE VENUE ARE ON IT
 *
 * This list is per venue, and it said "No passes issued yet" for a venue that
 * had issued none — while another venue on the same server had. Both are the
 * same sentence on screen, so the honest reading of an empty list was
 * ambiguous: nobody has been given a card, or you are looking at the wrong
 * venue. Naming the venue costs one line and settles it.
 *
 * The dates are here for the same reason. "It is issuing passes but I cannot
 * see them" is answered by a row with a time on it, and by an error column that
 * says when Google refused one — a pass can exist, be recorded, and still never
 * have reached anybody, and nothing else in the system would say so.
 */
async function loadWalletPasses() {
  let rows = [];
  const box = $('wallet-passes');
  const where = walletState && walletState.office
    ? `<p class="muted small">This is ${esc(walletState.office)}. Cards issued by another venue on this server are not listed here.</p>`
    : '';

  try {
    rows = await api('/wallet/passes');
    const stat = document.querySelectorAll('#wallet-stats .stat-card')[3];
    if (stat) stat.querySelector('.stat-value').textContent = String(rows.length);
  } catch (e) {
    box.innerHTML =
      '<p class="muted small">No pass record is available on this server yet.</p>';
    return;
  }

  if (!rows.length) {
    box.innerHTML =
      '<p class="muted small">No passes issued yet. One is created the first time '
      + 'a customer scans a sign-up code, when somebody joins through your sign-up '
      + 'link, or when you press the wallet button on a customer, a member of '
      + 'staff, a gift card or an offer.</p>' + where;
    return;
  }

  const when = (v) => (v ? new Date(v).toLocaleString('en-GB') : '—');

  box.innerHTML =
    '<table class="table"><thead><tr><th>Card</th><th>Kind</th>' +
    '<th>Number</th><th>Issued</th><th>State</th><th></th></tr></thead><tbody>' +
    rows.map((r) => `<tr>
        <td>${esc(r.subject_name || r.subject_id)}</td>
        <td>${esc(walletKindLabel(r.kind))}</td>
        <td class="small muted"><code>${esc(r.card_number || '—')}</code></td>
        <td class="small muted">${esc(when(r.apple_issued_at || r.created_at))}</td>
        <td>${r.apple_issued_at
          ? '<span class="pill on">Apple</span> '
          : ''}${r.state === 'active'
            ? '<span class="pill on">Google</span>'
            : `<span class="pill">${esc(r.state || 'pending')}</span>`}
          ${r.last_error
            // The failure a venue would otherwise never see. A row can exist,
            // look issued, and have been refused by Google on the way out.
            ? `<br><span class="pill" title="${esc(r.last_error)}">refused</span>`
            : ''}</td>
        <td class="right">
          <button class="btn small" data-wallet-qr="${esc(r.kind)}|${esc(r.subject_id)}|${esc(r.subject_name || '')}">Show code</button>
        </td>
      </tr>`).join('') +
    '</tbody></table>' + where;
}

const walletKindLabel = (kind) => ({
  loyalty: 'Loyalty', customer: 'Membership', giftcard: 'Gift card',
  staff: 'Staff', promo: 'Offer',
}[kind] || kind);

/**
 * The poster code: one link that enrols a customer and hands them a card.
 *
 * The SVG is fetched rather than dropped into an <img src>, which is what this
 * did and why no code ever appeared. /api/qr.svg is behind the session, the
 * session is a bearer token in a header, and an <img> cannot send a header —
 * so every one of those requests came back 401 and rendered as a broken image
 * with no error anywhere but the network tab.
 *
 * The link carries the venue's own sign-up code. It falls back to the office
 * email only for a venue whose settings have not been saved since codes
 * existed, which is the same address the old posters already carry.
 */
async function walletJoinCode() {
  const box = $('wallet-join-qr');
  if (!box || !walletState) return;

  const handle = walletState.join_slug || walletState.office;
  if (!handle) return;
  const url = `${location.origin}/wallet/join/${encodeURIComponent(handle)}`;

  box.innerHTML = `<p class="small muted">${esc(url)}</p>`;
  try {
    const res = await fetch(`/api/qr.svg?size=220&text=${encodeURIComponent(url)}`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (!res.ok) throw new Error(await res.text());
    box.innerHTML =
      `<div class="wal-qr-img">${await res.text()}</div>
       <p class="small muted">${esc(url)}</p>
       <p class="small"><a href="${esc(url)}" target="_blank" rel="noopener">Open the sign-up page</a></p>`;
  } catch (e) {
    // Said out loud rather than left blank: a missing code on this screen is
    // the venue's poster not existing.
    box.innerHTML =
      `<p class="small muted">${esc(url)}</p>
       <p class="small err">The code could not be drawn: ${esc(e.message || 'unknown error')}</p>`;
  }
}

document.addEventListener('input', (e) => {
  // Live, because the preview is the whole reason the colours are on this page
  // rather than in a config file.
  if (e.target.matches('[data-wal]') && walletState) walletPreview();
});

document.addEventListener('change', (e) => {
  if (e.target.matches('[data-wal]') && walletState) walletPreview();
});

document.addEventListener('click', async (e) => {
  if (e.target.id === 'wallet-save') {
    const body = {};
    for (const el of document.querySelectorAll('[data-wal]')) {
      body[el.dataset.wal] = el.type === 'checkbox' ? el.checked : el.value;
    }
    // The two pictures have no input to be read out of — the control is a
    // thumbnail and two buttons — so they come off walletState, which is where
    // an upload or a Remove put them.
    for (const field of ['photo_url', 'logo_url']) {
      body[field] = (walletState && walletState[field]) || '';
    }
    await api('/wallet/settings', { method: 'PUT', body: JSON.stringify(body) });
    e.target.textContent = 'Saved ✓';
    setTimeout(() => { e.target.textContent = 'Save branding'; }, 1500);
    loadWallet();
  }

  const show = e.target.dataset && e.target.dataset.walletQr;
  if (show) {
    const [kind, subjectId, name] = show.split('|');
    e.target.disabled = true;
    try {
      // Issuing and showing are the same action on purpose: a code that pointed
      // at a pass which had never been built would fail in the customer's hand
      // rather than here.
      const out = await api(
        `/wallet/apple/${encodeURIComponent(kind)}/${encodeURIComponent(subjectId)}`,
        { method: 'POST' }
      );
      walletShowCode(name || subjectId, out.scan_url, out.card_number, { ...out, kind, id: subjectId });
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    } finally {
      e.target.disabled = false;
    }
  }
});

/** For a member who has changed Apple Account: the next iPhone to add the card links it. */
async function unlinkAppleAccount(button, { kind, id }) {
  if (!(await confirmDialog('The card stops working on the iPhone that has it now. The next iPhone to add it will be linked instead.',
    { title: 'Unlink this card from its Apple Account?', confirmLabel: 'Unlink' }))) return;
  button.disabled = true;
  try {
    await api(`/wallet/apple/${encodeURIComponent(kind)}/${encodeURIComponent(id)}/lock`, { method: 'DELETE' });
    const box = button.closest('[data-wal-lock]');
    if (box) box.innerHTML = '<p class="small muted">Unlinked. Scan the code with the new iPhone to link it.</p>';
  } catch (err) {
    button.disabled = false;
    toast(String(err && err.message ? err.message : err), 'error');
  }
}

/** The code, big enough to scan off the screen. */
async function walletShowCode(name, url, cardNumber, card = {}) {
  const lock = card.account_lock;
  const wrap = document.createElement('div');
  wrap.className = 'wal-modal';
  wrap.innerHTML = `
    <div class="wal-modal-card">
      <h3>${esc(name)}</h3>
      <div class="wal-qr-box">Drawing the code…</div>
      <p class="small muted">Point a phone at this. An iPhone gets an Apple
        pass, anything else gets a Google one.</p>
      ${cardNumber ? `<p class="small"><code>${esc(cardNumber)}</code></p>` : ''}
      ${lock ? `<div data-wal-lock><p class="small muted">${lock.linked
        ? 'This card is linked to one Apple Account.'
        : 'Not linked to an Apple Account yet. The iPhone that adds it will link it.'}</p>
        ${lock.linked ? '<p><button class="btn" data-wal-unlink>Unlink Apple Account</button></p>' : ''}</div>` : ''}
      <button class="btn" data-wal-close>Close</button>
    </div>`;
  wrap.addEventListener('click', (ev) => {
    if (ev.target === wrap || ev.target.hasAttribute('data-wal-close')) wrap.remove();
    if (ev.target.hasAttribute('data-wal-unlink')) unlinkAppleAccount(ev.target, card);
  });
  document.body.appendChild(wrap);

  // Fetched, not dropped into an <img src>. /api/qr.svg is behind the session,
  // the session is a bearer token in a header, and an <img> cannot send a
  // header — so every one of those requests came back 401 and rendered as a
  // broken image with no error anywhere but the network tab. walletJoinCode()
  // already learned this; this call site had not.
  wrap.querySelector('.wal-qr-box').innerHTML =
    (await qrSvg(url, 260)) || '<p class="small muted">The code could not be drawn.</p>';
}

// ---------------------------------------------------------------------------
// Cards and passes, from wherever the person is
// ---------------------------------------------------------------------------
//
// The two things a venue does with a named person, a gift card or an offer are
// hand them a card and put that card on their phone. Both used to live on one
// screen each — Swipe cards for the plastic, Wallet passes for the phone — so
// doing either for the customer in front of you meant leaving the page you
// found them on, finding them again somewhere else, and coming back.
//
// So the two actions travel to the rows instead. Every list that holds a pass
// subject carries the same pair of icons, they do the same thing everywhere,
// and they are the same two actions the till offers at the counter — which is
// what makes them learnable in one place and usable in six.

/** Which pass kind each list issues, and what to call it. */
const ROW_PASS = {
  loyalty: { label: 'loyalty card' },
  customer: { label: 'membership card' },
  giftcard: { label: 'gift card' },
  staff: { label: 'staff card' },
  promo: { label: 'offer' },
};

/**
 * A QR code as inline SVG.
 *
 * Returns '' rather than throwing: a code that cannot be drawn should leave the
 * rest of the panel — the number, the link, the print button — perfectly
 * usable, because the number under the code is the fallback the whole system
 * already depends on.
 */
async function qrSvg(text, size = 240) {
  try {
    const res = await fetch(
      `/api/qr.svg?size=${encodeURIComponent(size)}&text=${encodeURIComponent(text)}`,
      { headers: token ? { Authorization: `Bearer ${token}` } : {} }
    );
    return res.ok ? await res.text() : '';
  } catch {
    return '';
  }
}

/**
 * The pair of icon buttons for one row.
 *
 * `kind` and `id` name the pass subject. `disabled` carries the reason a row
 * cannot do this — a back-office user with no staff record, say — and it is put
 * in the tooltip rather than hidden, because a button that is missing on some
 * rows and present on others reads as a rendering fault.
 */
function rowCardActions({ kind, id, name = '', print = true, disabled = '' }) {
  const key = esc(`${kind}|${id}|${name}`);
  const off = disabled ? ' disabled' : '';
  const why = disabled ? ` title="${esc(disabled)}"` : '';

  return iconBtn(
    'wallet',
    disabled ? disabled : 'Put this card on a phone',
    `data-row-pass="${key}"${off}${why}`
  ) + (print
    ? iconBtn('print', 'Print the card', `data-row-print="${key}"`)
    : '');
}

/**
 * Put a card on somebody's phone.
 *
 * Issuing and showing are one action, deliberately. A code that pointed at a
 * pass which had never been built would fail in the customer's hand rather than
 * here, and the customer is the worst possible place to find that out.
 */
async function openRowPass(kind, id, name) {
  const out = await api(
    `/wallet/apple/${encodeURIComponent(kind)}/${encodeURIComponent(id)}`,
    { method: 'POST' }
  );
  await walletShowCode(name || (ROW_PASS[kind] || {}).label || 'Card',
    out.scan_url, out.card_number, { ...out, kind, id });
}

/**
 * The printed card.
 *
 * A sheet, not a receipt. The till prints the track to encode on a stripe
 * because that is what a card writer needs; this is the other half — something
 * to hand over, or to hold against a blank while it is written — so it shows
 * the card at card size with the code on it, and the track underneath where the
 * scissors go rather than in the middle of the artwork.
 *
 * Printed through a hidden iframe rather than a new window: a pop-up blocker
 * silently eating the print is indistinguishable from a printer that is off.
 */
async function openRowPrint(kind, id, name) {
  const data = await api(
    `/wallet/card/${encodeURIComponent(kind)}/${encodeURIComponent(id)}`
  );

  const svg = await qrSvg(data.scan_url || data.card_number || String(id), 320);

  showPanel(`Print — ${name || data.name || 'card'}`, `
    <div class="print-card-wrap">
      <div class="print-card" id="print-card">
        <div class="pc-head">
          <span class="pc-venue">${esc(data.issuer_name || '')}</span>
          <span class="pc-prog">${esc(data.program_name || '')}</span>
        </div>
        <div class="pc-body">
          <div class="pc-qr">${svg || ''}</div>
          <div class="pc-who">
            <span class="pc-name">${esc(data.name || name || '')}</span>
            ${data.member_no ? `<span class="pc-line">Member no. ${esc(data.member_no)}</span>` : ''}
            ${data.card_number && data.has_plastic
              ? `<span class="pc-num">${esc(data.card_number)}</span>` : ''}
          </div>
        </div>
      </div>
      ${data.track ? `
        <p class="small muted">Encode on track 2: <code>${esc(data.track)}</code><br>
        The <code>;</code> and <code>?</code> belong to the reader and must be on
        the stripe, but they are never stored and never appear in the code above.</p>`
        : `<p class="small muted">This one has no card number yet, so there is
           nothing to encode on a stripe — the code above identifies them on its
           own. Issue a card at the till, or from the Cards screen, to give them
           a number a reader can send.</p>`}
      <div class="print-card-actions">
        <button class="btn primary" id="print-card-go">Print</button>
      </div>
    </div>`);

  $('print-card-go').addEventListener('click', () => printNode($('print-card')));
}

/** Print one element on its own page, without leaving this one. */
function printNode(node) {
  const frame = document.createElement('iframe');
  frame.setAttribute('aria-hidden', 'true');
  frame.style.cssText = 'position:fixed;right:0;bottom:0;width:0;height:0;border:0';
  document.body.appendChild(frame);

  const doc = frame.contentDocument;
  doc.open();
  doc.write(`<!doctype html><html><head><meta charset="utf-8">
    <title>Card</title>
    <link rel="stylesheet" href="/style.css">
    <style>
      @page { margin: 12mm; }
      body { background:#fff; margin:0; display:flex; justify-content:center; }
    </style></head><body></body></html>`);
  doc.close();

  const go = () => {
    doc.body.appendChild(doc.importNode(node, true));
    // The stylesheet is fetched by the frame and the card is laid out against
    // it; printing before it lands produces an unstyled rectangle. One frame's
    // grace after load is enough and costs nothing anybody notices.
    setTimeout(() => {
      frame.contentWindow.focus();
      frame.contentWindow.print();
      setTimeout(() => frame.remove(), 1000);
    }, 250);
  };

  if (doc.readyState === 'complete') go();
  else frame.addEventListener('load', go, { once: true });
}

/**
 * The same pair of icons for a row that prints but has no card on a phone.
 *
 * The wallet icon is drawn and disabled rather than left out. A control that is
 * present on four lists and absent on two reads as a rendering fault and gets
 * reported as one; a disabled control with the reason in its tooltip answers
 * the question instead of raising it.
 */
function printOnlyAction({ what, id, name = '', why = '' }) {
  const key = esc(`${what}|${id}|${name}`);
  return iconBtn('wallet', why, 'disabled')
    + iconBtn('print', 'Print this ' + what, `data-row-slip="${key}"`);
}

/**
 * A voucher or a deposit, on paper.
 *
 * Both are a code somebody carries back to the counter, so both print the same
 * shape: the code as something scannable, the code as something readable under
 * it, and the two or three facts that decide whether it is still good. The
 * readable line is not decoration — it is what gets used when the print is
 * creased, and it is why the code is never only a barcode.
 */
async function openRowSlip(what, id, name) {
  const rows = await api(what === 'voucher' ? '/vouchers' : '/deposits');
  const row = rows.find((r) => String(r.id) === String(id));
  if (!row) throw new Error('That row is no longer there.');

  const code = String(row.code || row.reference || '');
  const svg = await qrSvg(code, 280);

  const lines = what === 'voucher'
    ? [
        ['Voucher', row.name || ''],
        ['Worth', row.discount_type === 'percent'
          ? `${row.value}% off`
          : `£${pounds(row.value)} off`],
        ['Minimum spend', row.min_spend_minor ? `£${pounds(row.min_spend_minor)}` : 'None'],
        ['Valid from', row.starts_on ? date(row.starts_on) : 'Now'],
        ['Expires', row.expires_on ? date(row.expires_on) : 'No end date'],
      ]
    : [
        ['Customer', row.customer_name || ''],
        ['For', row.description || ''],
        ['Deposit paid', `£${pounds(row.amount_minor)}`],
        ['Already redeemed', `£${pounds(row.redeemed_minor || 0)}`],
        ['Still held', `£${pounds((row.amount_minor || 0) - (row.redeemed_minor || 0))}`],
        ['Due', row.due_on ? date(row.due_on) : '—'],
      ];

  showPanel(`Print — ${name || code}`, `
    <div class="print-card-wrap">
      <div class="print-slip" id="print-card">
        <h4>${what === 'voucher' ? 'Voucher' : 'Deposit receipt'}</h4>
        <div class="ps-qr">${svg || ''}</div>
        <div class="ps-code">${esc(code)}</div>
        <dl class="ps-lines">
          ${lines.filter(([, v]) => String(v).trim())
            .map(([l, v]) => `<dt>${esc(l)}</dt><dd>${esc(String(v))}</dd>`)
            .join('')}
        </dl>
      </div>
      <div class="print-card-actions">
        <button class="btn primary" id="print-card-go">Print</button>
      </div>
    </div>`);

  $('print-card-go').addEventListener('click', () => printNode($('print-card')));
}

document.addEventListener('click', async (e) => {
  const slipBtn = e.target.closest && e.target.closest('[data-row-slip]');
  if (slipBtn && !slipBtn.disabled) {
    const [what, id, ...rest] = slipBtn.dataset.rowSlip.split('|');
    slipBtn.disabled = true;
    try {
      await openRowSlip(what, id, rest.join('|'));
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    } finally {
      slipBtn.disabled = false;
    }
    return;
  }

  const passBtn = e.target.closest && e.target.closest('[data-row-pass]');
  if (passBtn && !passBtn.disabled) {
    const [kind, id, ...rest] = passBtn.dataset.rowPass.split('|');
    passBtn.disabled = true;
    try {
      await openRowPass(kind, id, rest.join('|'));
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    } finally {
      passBtn.disabled = false;
    }
    return;
  }

  const printBtn = e.target.closest && e.target.closest('[data-row-print]');
  if (printBtn && !printBtn.disabled) {
    const [kind, id, ...rest] = printBtn.dataset.rowPrint.split('|');
    printBtn.disabled = true;
    try {
      await openRowPrint(kind, id, rest.join('|'));
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    } finally {
      printBtn.disabled = false;
    }
  }
});

// ---- Swipe cards ----------------------------------------------------------
//
// A card reader on a till counter is a keyboard: swipe a card and it types
// `;999800001?`. The prefix on the front is what tells the till which programme
// the card belongs to before anything is looked up, which is why this page is
// four numbers and not much else.
//
// The prefixes live here, for the venue, rather than on each till. Cards are
// programmed once and then carried around in customers' wallets, so two tills
// that disagreed about what 9998 means would be two tills where the same card
// does different things depending on which end of the bar somebody is standing
// at — and the one that is wrong fails silently, by finding no member and
// offering to enrol a customer who has been with the venue for years.

let cardsState = null;

const CARD_KINDS = [
  { key: 'clerk_prefix', label: 'Staff' },
  { key: 'loyalty_prefix', label: 'Loyalty' },
  { key: 'gift_prefix', label: 'Gift' },
  { key: 'membership_prefix', label: 'Membership' },
  // Only for a venue that runs a gym. `gym` on the list unconditionally would
  // put a fifth programme in front of every pub in the estate, which is the
  // one thing switching the gym off is supposed to prevent.
  { key: 'gym_prefix', label: 'Gym', gymOnly: true },
];

const cardKindLabel = (kind) => ({
  clerk: 'Staff', loyalty: 'Loyalty', gift: 'Gift', membership: 'Membership',
  gym: 'Gym',
}[kind] || kind);

/**
 * The prefixes this venue is actually offered.
 *
 * The gym one appears only where there is a gym -- this page belongs to every
 * venue, and a fifth prefix on it would be a fifth thing for a pub to wonder
 * about.
 *
 * `gymState` is filled in by loadGym, so on a browser that has not opened the
 * Gym page yet it is null. That is why the prefix itself is the second half of
 * the test: a venue that has set one has a gym whether or not this tab has been
 * there, and hiding a prefix somebody has already set would leave them with a
 * field they cannot clear.
 */
function cardKindsHere() {
  const gym = !!Number(gymState && gymState.enabled)
    || String((cardsState && cardsState.gym_prefix) || '').length > 0;
  return CARD_KINDS.filter((k) => !k.gymOnly || gym);
}

async function loadCards() {
  cardsState = await api('/cards/settings');

  for (const el of document.querySelectorAll('[data-card]')) {
    const value = cardsState[el.dataset.card];
    if (el.type === 'checkbox') el.checked = !!Number(value);
    else el.value = value ?? '';
  }

  const kinds = cardKindsHere();
  const gymRow = $('cards-gym-row');
  if (gymRow) gymRow.hidden = !kinds.some((k) => k.gymOnly);

  const running = kinds.filter((k) => String(cardsState[k.key] || '').length);
  statCards($('cards-stats'), [
    { label: 'Reading cards', value: cardsState.enabled ? 'On' : 'Off',
      tone: cardsState.enabled ? 'green' : 'red' },
    { label: 'Programmes', value: String(running.length), tone: 'primary',
      hint: running.map((k) => k.label).join(', ') || 'None set' },
    { label: 'Digits after prefix', value: String(cardsState.number_digits || 5) },
    { label: 'Enrol at the till', value: cardsState.auto_enrol ? 'Yes' : 'No',
      tone: cardsState.auto_enrol ? 'green' : '' },
  ]);

  cardsPreview();
  await loadCardIssues();
}

/**
 * What a card of each kind will actually look like.
 *
 * Worth showing rather than describing. The one thing a venue has to get right
 * on this page is that these numbers match the cards already in their
 * customers' wallets, and a worked example is how somebody checks that in two
 * seconds instead of reasoning about it.
 */
function cardsPreview() {
  const digits = document.querySelector('[data-card="number_digits"]');
  const width = Math.min(Math.max(Number(digits && digits.value) || 5, 4), 12);

  const rows = cardKindsHere().map((kind) => {
    const field = document.querySelector('[data-card="' + kind.key + '"]');
    const prefix = String((field && field.value) || '').replace(/\D/g, '');

    if (!prefix) {
      return '<div class="card-eg off">'
        + '<span class="card-eg-label">' + esc(kind.label) + '</span> '
        + '<span class="muted small">not used — nothing will match</span>'
        + '</div>';
    }

    const number = prefix + '1'.padStart(width, '0');
    return '<div class="card-eg">'
      + '<span class="card-eg-label">' + esc(kind.label) + '</span> '
      + '<code class="card-eg-track">;' + esc(number) + '?</code> '
      + '<span class="muted small">card ' + esc(number) + ' — member 1</span>'
      + '</div>';
  });

  $('cards-preview').innerHTML = rows.join('')
    + '<p class="muted small">The <code>;</code> and <code>?</code> belong to '
    + 'the reader, not to the card. They are typed by the reader and must be '
    + 'encoded on the stripe, but they are never stored and never appear in a '
    + 'barcode or a wallet pass.</p>';
}

async function loadCardIssues() {
  let rows = [];
  try {
    rows = await api('/cards/issues?limit=200');
  } catch (e) {
    // A server that has not had schema_swipe_cards.sql applied yet. The
    // prefixes above still save; only the record is missing, and saying so is
    // better than an empty list that reads as "no cards have been issued".
    $('cards-issues').innerHTML =
      '<p class="muted small">The card record is not available on this server yet.</p>';
    return;
  }

  if (!rows.length) {
    $('cards-issues').innerHTML = '<p class="muted small">No cards issued yet.</p>';
    return;
  }

  $('cards-issues').innerHTML = '<table class="table"><thead><tr>'
    + '<th>Card</th><th>Kind</th><th>Who</th><th>Issued</th><th>By</th><th></th>'
    + '</tr></thead><tbody>'
    + rows.map((r) => '<tr class="' + (r.voided_at ? 'muted' : '') + '">'
      + '<td><code>' + esc(r.card_number) + '</code></td>'
      + '<td>' + esc(cardKindLabel(r.kind)) + '</td>'
      + '<td>' + esc(r.subject_name || '—') + '</td>'
      + '<td class="small muted">' + new Date(r.at).toLocaleString('en-GB') + '</td>'
      + '<td class="small muted">' + esc(r.issued_by || '—') + '</td>'
      + '<td class="right">' + (r.voided_at
        ? '<span class="pill">cancelled</span>'
        : '<button class="btn small danger-ghost" data-card-void="' + r.id + '">Cancel</button>')
      + '</td></tr>').join('')
    + '</tbody></table>';
}

document.addEventListener('input', (e) => {
  // Live, because the preview is the check: somebody typing a prefix here is
  // comparing it against a card in their hand.
  if (e.target.matches('[data-card]') && cardsState) cardsPreview();
});

document.addEventListener('click', async (e) => {
  if (e.target.id === 'cards-save') {
    const body = {};
    for (const el of document.querySelectorAll('[data-card]')) {
      body[el.dataset.card] = el.type === 'checkbox' ? el.checked : el.value;
    }
    await api('/cards/settings', { method: 'PUT', body: JSON.stringify(body) });
    e.target.textContent = 'Saved ✓';
    setTimeout(() => { e.target.textContent = 'Save cards'; }, 1500);
    loadCards();
  }

  const voidId = e.target.dataset && e.target.dataset.cardVoid;
  if (voidId) {
    // Spelled out, because this is the one destructive thing on the page and
    // what it does to the person holding the card is not obvious from "cancel".
    if (!await confirmDialog(
      'Cancel this card?\n\n'
      + 'It stops working at the till immediately and is detached from whoever '
      + 'held it. The number is never reissued — the card itself is still out '
      + 'there.'
    )) return;
    return modal(
      'Void this card',
      [{ name: 'reason', label: 'Why? (kept on the record)', value: 'Lost' }],
      async (d) => {
        await api('/cards/issues/' + voidId + '/void', {
          method: 'POST',
          body: JSON.stringify({ reason: String(d.reason || '').trim() || 'Cancelled' }),
        });
        await loadCards();
      }
    );
  }
});

// ---- The gym --------------------------------------------------------------
//
// A member swipes a card on the way in and the same card on the way out. The
// till this happens at has nobody standing behind it, which is the fact that
// shapes every decision on this page and in gym.js: a door that asked a
// question would be a door that stayed shut until somebody walked over.
//
// OFF FOR EVERY VENUE UNTIL SOMEBODY TURNS IT ON
//
// Most venues on this platform are pubs. `enabled` defaults to 0, and while it
// is 0 there is no Gym button in the rail here, no Gym page on any till in the
// venue, no gym options in a till's settings, and a gym card is not a kind of
// card a till recognises. That was asked for twice and in those words, and it
// is worth being literal about: switching the gym off has to take the whole
// thing away, not grey it out.

let gymState = null;
let gymTab = 'board';
let gymBoardTimer = null;
let gymAttendance = null;
let gymExpiries = null;

/*
 * WHY THE GYM IS IN THE RAIL EVEN WHERE THERE IS NO GYM
 *
 * It was hidden until `enabled` was 1, which read as the obvious way to honour
 * "disabled by default". It was not: the only switch that turns the gym on is
 * on this page, so hiding the page hid the switch, and the feature could not be
 * reached at all. There was no URL either -- `gym` was missing from ROUTES, so
 * /gym fell through to the dashboard.
 *
 * The requirement is about the till. "If disabled nothing of gym options
 * appears in the till" -- and that half is enforced strictly, in three places
 * at once: the Gym section, the gym block in a till's Settings, and whether a
 * gym card is a kind of card the till has heard of at all.
 *
 * The back office is where a venue switches it on, so it has to be able to see
 * it -- and it now behaves like every other optional feature in this rail:
 * Wallet Passes, Deposits, Vouchers and Mix & Match are all there whether or
 * not the venue uses them. A pub that opens this page is told in one sentence
 * that the gym is off and what the switch does.
 */

/**
 * The gym page.
 *
 * Loads the settings first and stops there if the venue has the gym switched
 * off — every other route answers 404 while it is off, and four failed requests
 * would paint four error messages on a page whose real answer is one sentence.
 */
async function loadGym() {
  try {
    gymState = await api('/gym/settings');
  } catch (e) {
    $('gym-stats').innerHTML = '';
    $('gym-board').innerHTML =
      '<p class="muted small">The gym is not available on this server yet.</p>';
    return;
  }

  for (const el of document.querySelectorAll('[data-gym]')) {
    const value = gymState[el.dataset.gym];
    if (el.type === 'checkbox') el.checked = !!Number(value);
    else el.value = value ?? '';
  }

  $('gym-save').hidden = false;
  gymPreview();

  if (!Number(gymState.enabled)) {
    // Not an error and not an empty page. The one thing to do here is the one
    // thing offered.
    statCards($('gym-stats'), [
      { label: 'The gym', value: 'Off', tone: 'red',
        hint: 'Nothing gym-shaped appears on a till' },
    ]);
    const off = '<p class="muted small">The gym is switched off for this venue. '
      + 'Turn it on under <b>Settings</b> and give gym cards a prefix of their '
      + 'own, and this page fills in.</p>';
    $('gym-board').innerHTML = off;
    $('gym-attendance').innerHTML = off;
    $('gym-expired').innerHTML = off;
    $('gym-soon').innerHTML = '';
    $('gym-hours').innerHTML = '';
    gymStopBoardTimer();
    return;
  }

  await gymLoadBoard();
  gymStartBoardTimer();
}

/**
 * The board refreshes itself, because it is meant to be left on a screen.
 *
 * Twenty seconds: fast enough that somebody walking in appears while they are
 * still taking their coat off, slow enough to be nothing on a server. Stopped
 * whenever the page is left, or a back office abandoned on a tab in an office
 * polls a venue's door all night.
 */
function gymStartBoardTimer() {
  gymStopBoardTimer();
  gymBoardTimer = setInterval(() => {
    if (currentView !== 'gym' || gymTab !== 'board' || document.hidden) return;
    gymLoadBoard().catch(() => {});
  }, 20000);
}

function gymStopBoardTimer() {
  if (gymBoardTimer) clearInterval(gymBoardTimer);
  gymBoardTimer = null;
}

/** Local YYYY-MM-DD. `toISOString` is UTC and gets yesterday wrong after 11pm. */
function gymDay(date) {
  const d = date || new Date();
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

function gymClock(value) {
  if (!value) return '—';
  return new Date(value).toLocaleTimeString('en-GB',
    { hour: '2-digit', minute: '2-digit' });
}

function gymSpell(minutes) {
  const n = Number(minutes);
  if (!Number.isFinite(n) || n < 0) return '—';
  if (n < 60) return `${n} min`;
  const h = Math.floor(n / 60);
  const m = n % 60;
  return m ? `${h}h ${m}m` : `${h}h`;
}

/** "1 day" / "12 days" — because "in 12" is not a length of time. */
function gymDaysWord(n) {
  return n === 1 ? '1 day' : `${n} days`;
}

async function gymLoadBoard() {
  const date = ($('gym-board-date') && $('gym-board-date').value) || '';
  let rows = [];
  try {
    rows = await api('/gym/board' + (date ? `?date=${encodeURIComponent(date)}` : ''));
  } catch (e) {
    $('gym-board').innerHTML =
      '<p class="muted small">Could not read the door just now.</p>';
    return;
  }

  const inNow = rows.filter((r) => Number(r.in_now));
  const been = rows.filter((r) => !Number(r.in_now));
  const expired = rows.filter((r) => Number(r.expired));

  statCards($('gym-stats'), [
    { label: 'In the gym now', value: String(inNow.length),
      tone: inNow.length ? 'green' : '', hint: inNow.length ? '' : 'Nobody at the moment' },
    { label: 'Been and gone', value: String(been.length) },
    { label: 'Visits', value: String(rows.length), tone: 'primary',
      hint: date ? `on ${date}` : 'today' },
    { label: 'Expired cards used', value: String(expired.length),
      tone: expired.length ? 'red' : '' },
  ]);

  if (!rows.length) {
    $('gym-board').innerHTML =
      '<p class="muted small">Nobody has swiped in ' + (date ? 'that day' : 'today') + '.</p>';
    return;
  }

  // Green in, red been-and-gone. The venue's own words, and the colour carries
  // a word beside it as well — a board read at a glance from across a room is
  // exactly where colour alone leaves somebody out.
  $('gym-board').innerHTML = '<table class="table"><thead><tr>'
    + '<th></th><th>Member</th><th>In</th><th>Out</th><th>For</th>'
    + '<th>Card</th><th></th></tr></thead><tbody>'
    + rows.map((r) => {
      const here = !!Number(r.in_now);
      const auto = r.closed_by === 'auto';
      return '<tr class="gym-row ' + (here ? 'is-in' : 'is-out') + '">'
        + '<td><span class="gym-dot ' + (here ? 'in' : 'out') + '"></span></td>'
        + '<td><b>' + esc(r.member_name || 'Unknown card') + '</b>'
        + (r.member_no ? ' <span class="muted small">#' + esc(r.member_no) + '</span>' : '')
        + (Number(r.expired)
          ? ' <span class="pill danger">expired</span>' : '')
        + '</td>'
        + '<td>' + gymClock(r.entered_at) + '</td>'
        + '<td>' + (here ? '<span class="pill green">in the gym</span>' : gymClock(r.left_at))
        + (auto ? ' <span class="muted small">(not swiped out)</span>' : '')
        + '</td>'
        + '<td>' + gymSpell(r.minutes) + '</td>'
        + '<td class="small muted"><code>' + esc(r.card_number) + '</code></td>'
        + '<td class="right">' + (here
          ? '<button class="btn small" data-gym-close="' + esc(r.id) + '">Sign out</button>'
          : '') + '</td>'
        + '</tr>';
    }).join('')
    + '</tbody></table>';
}

// ---- How often ------------------------------------------------------------

async function gymLoadAttendance() {
  const from = $('gym-from').value || '';
  const to = $('gym-to').value || '';
  const query = [];
  if (from) query.push(`from=${encodeURIComponent(from)}`);
  if (to) query.push(`to=${encodeURIComponent(to)}`);

  try {
    gymAttendance = await api('/gym/attendance' + (query.length ? `?${query.join('&')}` : ''));
  } catch (e) {
    $('gym-attendance').innerHTML =
      '<p class="muted small">Could not read attendance just now.</p>';
    return;
  }

  // The server decides the period when the boxes are empty; showing what it
  // decided is how somebody knows what they are looking at.
  $('gym-from').value = gymAttendance.from;
  $('gym-to').value = gymAttendance.to;

  const members = gymAttendance.members || [];
  if (!members.length) {
    $('gym-attendance').innerHTML =
      '<p class="muted small">No visits in that period.</p>';
    $('gym-hours').innerHTML = '';
    return;
  }

  $('gym-attendance').innerHTML = '<table class="table"><thead><tr>'
    + '<th>Member</th><th class="right">Visits</th><th class="right">Times a week</th>'
    + '<th class="right">Days</th><th class="right">Typical stay</th>'
    + '<th>Last seen</th><th>Membership</th></tr></thead><tbody>'
    + members.map((m) => {
      const expiry = m.membership_expiry;
      const gone = expiry && Date.parse(expiry + 'T23:59:59') < Date.now();
      return '<tr>'
        + '<td><b>' + esc(m.member_name || 'Unknown') + '</b>'
        + (m.member_no ? ' <span class="muted small">#' + esc(m.member_no) + '</span>' : '')
        + '</td>'
        + '<td class="right">' + esc(m.visits) + '</td>'
        + '<td class="right"><b>' + esc(m.per_week) + '</b></td>'
        + '<td class="right">' + esc(m.days_attended) + '</td>'
        + '<td class="right">' + (m.avg_minutes == null
          ? '<span class="muted">—</span>' : gymSpell(m.avg_minutes)) + '</td>'
        + '<td class="small muted">' + (m.last_visit
          ? new Date(m.last_visit).toLocaleString('en-GB') : '—') + '</td>'
        + '<td class="small">' + (expiry
          ? (gone ? '<span class="pill danger">expired ' + esc(expiry) + '</span>'
                  : esc(expiry))
          : '<span class="muted">no date</span>') + '</td>'
        + '</tr>';
    }).join('')
    + '</tbody></table>'
    + '<p class="muted small">Typical stay is worked out only from visits where '
    + 'the member swiped out. Anybody signed out automatically had their length '
    + 'guessed, and a guess averaged into a measurement is a number nobody can '
    + 'use.</p>';

  gymRenderHours();
}

/**
 * When the room is busy, as bars.
 *
 * Drawn as div widths rather than through charts.js, because this is one series
 * of twenty-four small numbers and pulling in a chart for it would be more code
 * than the thing it draws. Percentages go on a class-free inline width, which is
 * the one styling this back office does inline — see the note in charts.js.
 */
function gymRenderHours() {
  const hours = (gymAttendance && gymAttendance.by_hour) || [];
  if (!hours.length) { $('gym-hours').innerHTML = ''; return; }

  const counts = new Array(24).fill(0);
  for (const h of hours) counts[Number(h.hour)] = Number(h.visits);
  const peak = Math.max(...counts, 1);

  $('gym-hours').innerHTML = '<div class="gym-hours">'
    + counts.map((n, hour) => '<div class="gym-hour">'
      // No bar at all for an hour nobody came, rather than the 2px minimum the
      // rule gives every other bar. A sliver at six in the morning reads as
      // "a couple of people" from across the room, which is the opposite of
      // what it means.
      + '<div class="gym-hour-bar">' + (n > 0
        ? '<i style="height:' + Math.round((n / peak) * 100) + '%"></i>'
        : '') + '</div>'
      + '<span class="gym-hour-label">' + String(hour).padStart(2, '0') + '</span>'
      + '<span class="gym-hour-count">' + (n || '') + '</span>'
      + '</div>').join('')
    + '</div>';
}

/**
 * The attendance report as a file.
 *
 * Built from what is already on screen rather than fetched again, so the file
 * and the page can never disagree about the period.
 */
function gymCsv() {
  if (!gymAttendance) return;
  const rows = [
    ['Member', 'Number', 'Card', 'Visits', 'Times a week', 'Days attended',
     'Typical stay (min)', 'First visit', 'Last visit', 'Expired visits',
     'Membership expiry'],
    ...(gymAttendance.members || []).map((m) => [
      m.member_name || '', m.member_no || '', m.card_number || '',
      m.visits, m.per_week, m.days_attended,
      m.avg_minutes == null ? '' : m.avg_minutes,
      m.first_visit || '', m.last_visit || '', m.expired_visits || 0,
      m.membership_expiry || '',
    ]),
  ];
  downloadCsv(
    `gym-attendance-${gymAttendance.from}-to-${gymAttendance.to}.csv`, rows);
}

/**
 * A CSV, quoted the one way that survives a member called O'Brien-Jones and a
 * venue that uses commas in names.
 */
function downloadCsv(filename, rows) {
  const body = rows
    .map((r) => r.map((cell) => {
      const text = String(cell ?? '');
      return /[",\n]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
    }).join(','))
    .join('\r\n');
  // The BOM is not decoration: without it Excel opens a UTF-8 CSV as Windows
  // 1252 and every accented name in the venue arrives mangled.
  const blob = new Blob(['﻿' + body], { type: 'text/csv;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

// ---- Expiries -------------------------------------------------------------

async function gymLoadExpiries() {
  try {
    gymExpiries = await api('/gym/expiries');
  } catch (e) {
    $('gym-expired').innerHTML =
      '<p class="muted small">Could not read memberships just now.</p>';
    return;
  }

  const table = (rows, empty) => rows.length
    ? '<table class="table"><thead><tr>'
      + '<th>Member</th><th>Expiry</th><th class="right">Days</th>'
      + '<th>Last seen</th><th class="right">Visits (90 days)</th>'
      + '<th>Contact</th></tr></thead><tbody>'
      + rows.map((r) => '<tr>'
        + '<td><b>' + esc(r.name || '') + '</b>'
        + (r.member_no ? ' <span class="muted small">#' + esc(r.member_no) + '</span>' : '')
        + '</td>'
        + '<td>' + esc(r.membership_expiry || '—') + '</td>'
        + '<td class="right">' + (Number(r.days) < 0
          ? '<span class="pill danger">' + gymDaysWord(Math.abs(Number(r.days)))
            + ' ago</span>'
          : '<span class="pill">in ' + gymDaysWord(Number(r.days)) + '</span>') + '</td>'
        + '<td class="small muted">' + (r.last_visit
          ? new Date(r.last_visit).toLocaleDateString('en-GB') : 'never') + '</td>'
        + '<td class="right">' + esc(r.visits_90d) + '</td>'
        + '<td class="small muted">' + esc(r.phone || r.email || '—') + '</td>'
        + '</tr>').join('')
      + '</tbody></table>'
    : '<p class="muted small">' + empty + '</p>';

  $('gym-expired').innerHTML = table(
    gymExpiries.expired || [], 'Nobody has expired.');
  $('gym-soon').innerHTML = table(
    gymExpiries.soon || [],
    'Nobody is due to expire in the next ' + (gymExpiries.soon_days || 0) + ' days.');
}

// ---- Settings -------------------------------------------------------------

/**
 * What the door will actually do, spelled out from the boxes above it.
 *
 * The same idea as the card preview beside it: the one thing a venue has to get
 * right here is the prefix, and a worked example is how somebody checks it
 * against a card in their hand in two seconds rather than reasoning about it.
 */
function gymPreview() {
  const read = (key) => {
    const el = document.querySelector('[data-gym="' + key + '"]');
    if (!el) return '';
    return el.type === 'checkbox' ? el.checked : el.value;
  };

  const prefix = String(read('gym_prefix') || '').replace(/\D/g, '');
  const on = !!read('enabled');

  const lines = [];

  if (!on) {
    lines.push('<div class="card-eg off"><span class="card-eg-label">Off</span> '
      + '<span class="muted small">no Gym page on any till, and a gym card is '
      + 'not a card the till knows</span></div>');
  } else if (!prefix) {
    lines.push('<div class="card-eg off"><span class="card-eg-label">No prefix</span> '
      + '<span class="muted small">nothing will match — set one, or the door '
      + 'reads every gym card as an unknown card</span></div>');
  } else {
    const digits = (cardsState && Number(cardsState.number_digits)) || 5;
    const number = prefix + '1'.padStart(Math.min(Math.max(digits, 4), 12), '0');
    lines.push('<div class="card-eg"><span class="card-eg-label">Gym</span> '
      + '<code class="card-eg-track">;' + esc(number) + '?</code> '
      + '<span class="muted small">card ' + esc(number) + ' — member 1</span></div>');
  }

  if (on) {
    const grace = Number(read('grace_days')) || 0;
    lines.push('<ul class="gym-rules">'
      + '<li>Swipe in, and the same card swipes out.</li>'
      + '<li>A second swipe within <b>' + (Number(read('debounce_seconds')) || 0)
      + ' seconds</b> is ignored as a double read.</li>'
      + '<li>Still in after <b>' + (Number(read('auto_close_hours')) || 0)
      + ' hours</b> and they are signed out automatically, and the visit marked.</li>'
      + '<li>An expired card ' + (read('refuse_expired')
        ? '<b>is refused</b>' : 'still lets them in, and the visit is flagged')
      + (read('expiry_slip') ? ', and <b>a slip prints</b> saying who and when.'
        : ', and no slip prints.') + '</li>'
      + (grace ? '<li>A membership keeps working for <b>' + grace
        + ' days</b> after its expiry date.</li>' : '')
      + '<li>The greeting clears itself after <b>'
      + (Number(read('greeting_seconds')) || 0) + ' seconds</b>. Nothing waits '
      + 'for a tap.</li>'
      + '</ul>');
  }

  $('gym-preview').innerHTML = lines.join('');
}

// ---- Wiring ---------------------------------------------------------------

document.addEventListener('input', (e) => {
  if (e.target.matches && e.target.matches('[data-gym]') && gymState) gymPreview();
});

document.addEventListener('change', (e) => {
  if (e.target && e.target.id === 'gym-board-date') gymLoadBoard();
});

document.addEventListener('click', async (e) => {
  // ---- Tabs ----
  const tab = e.target.closest && e.target.closest('[data-gymtab]');
  if (tab) {
    gymTab = tab.dataset.gymtab;
    document.querySelectorAll('[data-gymtab]').forEach((t) =>
      t.classList.toggle('on', t === tab));
    document.querySelectorAll('[data-gympanel]').forEach((panel) => {
      panel.hidden = panel.dataset.gympanel !== gymTab;
    });
    // Fetched when the tab is opened rather than all four at load. Attendance
    // groups a year of visits; a manager who only ever looks at the board
    // should not be paying for it every time the page opens.
    if (gymTab === 'attendance' && !gymAttendance && Number(gymState?.enabled)) {
      await gymLoadAttendance();
    }
    if (gymTab === 'expiries' && !gymExpiries && Number(gymState?.enabled)) {
      await gymLoadExpiries();
    }
    if (gymTab === 'board') await gymLoadBoard();
    return;
  }

  if (e.target.id === 'gym-run') { gymAttendance = null; await gymLoadAttendance(); return; }
  if (e.target.id === 'gym-csv') { gymCsv(); return; }

  if (e.target.id === 'gym-expired-csv') {
    if (!gymExpiries) return;
    downloadCsv('gym-expired-' + gymDay() + '.csv', [
      ['Member', 'Number', 'Card', 'Expiry', 'Days ago', 'Last seen',
       'Visits (90 days)', 'Phone', 'Email'],
      ...(gymExpiries.expired || []).map((r) => [
        r.name || '', r.member_no || '', r.card_number || '',
        r.membership_expiry || '', Math.abs(Number(r.days) || 0),
        r.last_visit || '', r.visits_90d || 0, r.phone || '', r.email || '',
      ]),
    ]);
    return;
  }

  const closeId = e.target.dataset && e.target.dataset.gymClose;
  if (closeId) {
    // No confirmation. This corrects a visit somebody forgot to swipe out of,
    // it takes nothing away, and the row stays on the board with the correction
    // marked on it.
    try {
      await api('/gym/visits/' + closeId + '/close', { method: 'POST' });
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await gymLoadBoard();
    return;
  }

  if (e.target.id === 'gym-save') {
    const body = {};
    for (const el of document.querySelectorAll('[data-gym]')) {
      body[el.dataset.gym] = el.type === 'checkbox' ? el.checked : el.value;
    }
    await api('/gym/settings', { method: 'PUT', body: JSON.stringify(body) });
    e.target.textContent = 'Saved ✓';
    setTimeout(() => { e.target.textContent = 'Save gym'; }, 1500);
    gymAttendance = null;
    gymExpiries = null;
    await loadGym();
  }
});

// ---- Vesopa Express -------------------------------------------------------
//
// The self-service kiosk. Customers order on a touchscreen, pay on the Dojo
// card machine beside it, and collect when their number comes up. The server
// half is src/express_kiosk.js; the kiosk is vesopa_express/.
//
// IN THE RAIL WHETHER OR NOT THE VENUE USES IT
//
// Off by default, like the gym -- and like the gym, the only switch that turns
// it on is on this page, so the page is always reachable. The gym first shipped
// with its page hidden behind its own switch and nobody could turn it on; see
// backoffice-routing.test.js. A venue with Express off is told so in one
// sentence and offered the switch.

let expState = null;
let expTab = 'orders';
let expTimer = null;
let expKiosks = null;
let expTerminals = null;
let expMenu = null;
let expMeals = null;
let expProducts = null;

/** Where a kitchen ticket's paper got to, in words a manager can act on. */
const EXP_PRINT = {
  waiting: ['waiting for a till', 'amber'],
  claimed: ['printing', 'amber'],
  printed: ['printed', 'green'],
  failed: ['not printed', 'danger'],
  expired: ['not printed', 'danger'],
};

/** The order states, in the words a manager uses, and the pill each wears. */
const EXP_STATUS = {
  awaiting_payment: ['Paying', 'amber'],
  paid: ['Preparing', 'on'],
  ready: ['Ready', 'green'],
  collected: ['Collected', ''],
  counter: ['Pay at counter', 'amber'],
  demo: ['Demo', ''],
  cancelled: ['Cancelled', ''],
  failed: ['Not paid', 'danger'],
};

function expMoney(minor) {
  return '£' + (Number(minor || 0) / 100).toFixed(2);
}

const expOn = () => !!Number(expState && expState.enabled);

/**
 * The Vesopa Express page.
 *
 * Settings first, because everything else depends on whether the venue has it
 * switched on, and a venue that has not should see one sentence rather than
 * three empty tables.
 */
// ---- Vesopa Tap -------------------------------------------------------------
//
// Phones that are tills (src/tap.js): the venue's switch, tips and service
// charge choices, the phones signed in, and the card payments taken on them.

/**
 * Vesopa Go's options, grouped as the manager thinks of them. Each line is one
 * key of GO_DEFAULTS in src/go_options.js: a check box for true/false, a number
 * box, a choice, or a text box. A new option is a line here and a line there.
 */
const GO_FIELDS = [
  ['Orders', [
    ['order_mode', 'When an order is finished', [['pay_on_go', 'Take payment on Go'], ['send_to_till', 'Send it to the till to pay']]],
    ['stack_lines', 'Same item tapped again', [['till', 'Follow the till (Consolidate lines)'], ['on', 'Raise the quantity'], ['off', 'A new line each time']]],
    ['floor_view', 'Tables open as', [['plan', 'The floor plan'], ['list', 'A list']]],
    ['product_images', 'Show product photos on the buttons'],
    ['allergen_alerts', 'Warn when an item with allergens goes on'],
    ['note_long_press', 'Long-press a button for choices and notes'],
    ['note_order', 'A note on the whole order'],
    ['note_chips', 'Quick notes (comma separated)', 'text'],
  ]],
  ['Card payments', [
    ['card_ios', 'iPhone and iPad take cards by', [['tap', 'Tap to Pay on the device'], ['machine', 'The Dojo card machine']]],
    ['card_android', 'Android takes cards by', [['machine', 'The Dojo card machine'], ['pocket', 'A Dojo Pocket'], ['tap', 'Tap to Pay on the device']]],
    ['google_pay_gateway', 'Google Pay button on the pay page (Android)', [['off', 'Off'], ['stripe', 'Through Stripe'], ['dojo', 'Through Dojo (not ready: needs a gateway ID from Dojo)']]],
  ]],
  ['Splitting a bill (till and Go)', [
    ['split_default', 'The split screen opens on', [['items', 'By item'], ['equally', 'Equally'], ['amount', 'By amount']]],
    ['split_next_prompt', 'After a share is paid, ask "Pay the next share?"'],
    ['split_print_all', 'A Print All key for every share\'s bill'],
    ['split_names', 'Shares can be given a name, such as Carys'],
    ['split_by_amount', 'Offer split by amount ("this one pays £20")'],
  ]],
  ['Customer hand-over', [
    ['customer_handover', 'Pass the device from person to person to pay a split'],
    ['customer_tip', 'The customer chooses the tip'],
    ['customer_receipt_choice', 'The customer chooses print, email or no receipt'],
    ['customer_loyalty', 'Offer loyalty: scan a member or join by phone number'],
  ]],
  ['Signing in', [
    ['login_pin', 'PIN'],
    ['login_photos', 'Staff photos on the sign-in screen'],
    ['login_nfc', 'Staff card or fob (NFC)'],
    ['login_biometrics', 'Face ID or fingerprint after the first PIN'],
    ['login_clock_in', 'Signing in clocks the staff member in'],
  ]],
  ['Idle', [
    ['idle_enabled', 'Show the till\'s idle screen and wallpaper when nobody touches it'],
    ['idle_seconds', 'After (seconds)', 'number'],
    ['idle_require_pin', 'A PIN to come back'],
  ]],
  ['Look', [
    ['mark_radius', 'Corner radius of the venue logo on the idle and PIN screens (4 to 9 px)', 'number'],
  ]],
  ['Sounds (volume 0-100, 0 is off)', [
    ['sound_add', 'Item added', 'number'],
    ['sound_approved', 'Payment approved', 'number'],
    ['sound_declined', 'Payment declined', 'number'],
    ['sound_kitchen_ready', 'Kitchen says food is ready', 'number'],
    ['sound_allergen', 'Allergen warning', 'number'],
    ['haptics', 'Vibrate with the sounds'],
  ]],
  ['Scanning', [
    ['scan_table_qr', 'Table QR codes open the table'],
    ['scan_barcode', 'Product barcodes and PLUs add the item'],
    ['scan_gift_member', 'Gift cards and member cards'],
    ['scan_nfc_table', 'NFC tags on tables'],
  ]],
  ['Printing', [
    ['print_receipt_auto', 'Print a receipt after every sale'],
    ['print_airprint_fallback', 'Use AirPrint or Android printing when no receipt printer is set'],
    ['print_kitchen', 'Send kitchen tickets to the kitchen printers and screens'],
  ]],
  ['Reports', [
    ['reports_clerks', 'Clerks can open reports (managers always can)'],
    ['reports_z', 'X and Z reports'],
    ['reports_hourly', 'Sales by the hour'],
    ['reports_staff', 'Sales, tips, voids and refunds by staff'],
    ['reports_products', 'Product mix'],
  ]],
  ['Memberships, events and tickets', [
    ['memberships_access', 'Memberships on Go (join, renew, freeze)', [['managers', 'Managers (or a manager PIN)'], ['staff', 'Every member of staff'], ['off', 'Not on Go']]],
    ['memberships_cancel', 'Cancelling and reinstating a membership', [['managers', 'Managers only'], ['staff', 'Every member of staff']]],
    ['events_access', 'Events and tickets on Go (sell, check in)', [['staff', 'Every member of staff'], ['managers', 'Managers (or a manager PIN)'], ['off', 'Not on Go']]],
  ]],
  ['Screens', [
    ['screens_phone', 'Phones show', [['till', "The till's programmed screens, a few keys to a row"], ['photos', 'Photo buttons by section']]],
    ['screens_tablet', 'iPads and tablets show', [['till', "The till's programmed screens"], ['photos', 'Photo buttons by section']]],
    ['allow_rearrange', 'Managers can rearrange the buttons on the device (long-press)'],
  ]],
];

function goOptionsHtml(go) {
  const field = ([key, label, kind]) => {
    const v = go[key];
    if (Array.isArray(kind)) {
      return `<label>${esc(label)}<select data-go="${key}">${
        kind.map(([value, text]) => `<option value="${value}"${v === value ? ' selected' : ''}>${esc(text)}</option>`).join('')}</select></label>`;
    }
    if (kind === 'number') {
      const range = key === 'mark_radius' ? 'min="4" max="9"' : 'min="0"';
      return `<label>${esc(label)}<input type="number" ${range} data-go="${key}" value="${esc(String(v ?? ''))}"></label>`;
    }
    if (kind === 'text') return `<label>${esc(label)}<input type="text" data-go="${key}" value="${esc(String(v ?? '').split(',').join(', '))}"></label>`;
    return `<label class="check"><input type="checkbox" data-go="${key}"${v ? ' checked' : ''}> ${esc(label)}</label>`;
  };
  return `<h3>Vesopa Go options</h3>
    <p class="muted small">Every device picks these up the next time it opens or comes back to the front.
    The buttons come from your till's screens; each device can be rearranged for iPad or phone.</p>
    ${GO_FIELDS.map(([title, fields]) => `<h4>${esc(title)}</h4>${fields.map(field).join('')}`).join('')}`;
}

async function loadTap() {
  let s;
  try {
    s = await api('/tap/settings');
  } catch (e) {
    $('tap-stats').innerHTML = '';
    $('tap-phones').innerHTML = '<p class="muted small">Vesopa Tap is not available on this server yet.</p>';
    return;
  }
  for (const el of document.querySelectorAll('[data-tap]')) {
    const v = s[el.dataset.tap];
    if (el.type === 'checkbox') el.checked = !!Number(v);
    else el.value = String(v ?? '').split(',').join(', ');
  }
  $('go-options').innerHTML = goOptionsHtml(s.go || {});
  $('go-licence').innerHTML = s.go_licensed
    ? '<span class="pill green">Licensed</span> This venue has Vesopa Go.'
    : '<span class="pill amber">Not licensed</span> Vesopa Go is not on the licence for this venue yet. Ask Vesopa to add it.';
  $('tap-env').innerHTML = s.environment === 'live'
    ? '<span class="pill green">Live</span> Card payments go to your own Dojo account.'
    : '<span class="pill amber">Sandbox</span> Card payments go to the Dojo sandbox: no real money moves. '
      + 'Save your live Dojo key under <b>Card payments</b> to take real money.';
  if (!$('tap-date').value) $('tap-date').value = new Date().toISOString().slice(0, 10);

  const [phones, pays] = await Promise.all([
    api('/tap/phones').catch(() => ({ phones: [] })),
    api(`/tap/payments?date=${encodeURIComponent($('tap-date').value)}`).catch(() => ({ payments: [], totals: {} })),
  ]);
  const live = phones.phones.filter((p) => !p.released_at);
  statCards($('tap-stats'), [
    { label: 'Vesopa Tap', value: Number(s.enabled) ? 'On' : 'Off', tone: Number(s.enabled) ? 'green' : 'red' },
    { label: 'Phones', value: String(live.length), hint: 'Each one is a till' },
    { label: 'Taken on phones', value: money(pays.totals.amount_minor || 0), hint: `${pays.totals.count || 0} payments` },
    { label: 'Tips', value: money(pays.totals.tip_minor || 0), hint: 'On card payments' },
  ]);
  $('tap-phones').innerHTML = phones.phones.length
    ? `<table class="data"><thead><tr><th>Phone</th><th>Signed in by</th><th>Last seen</th><th></th></tr></thead><tbody>${
      phones.phones.map((p) => `<tr>
        <td>${esc(p.device_name)}</td><td>${esc(p.signed_in_by || '')}</td>
        <td>${p.last_seen_at ? esc(new Date(p.last_seen_at).toLocaleString('en-GB')) : ''}</td>
        <td>${p.released_at ? '<span class="pill">Signed out</span>' : '<span class="pill green">In use</span>'}</td>
      </tr>`).join('')}</tbody></table>`
    : '<p class="muted small">No phones yet.</p>';
  renderGoDevices();
  const states = { paid: 'green', waiting: 'amber', failed: 'danger', cancelled: '', refunded: '' };
  $('tap-payments').innerHTML = pays.payments.length
    ? `<table class="data"><thead><tr><th>Time</th><th>Bill</th><th>Clerk</th><th>Amount</th><th>Tip</th><th></th></tr></thead><tbody>${
      pays.payments.map((p) => `<tr>
        <td>${esc(new Date(p.created_at).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }))}</td>
        <td>${esc(p.bill_ref || '')}</td><td>${esc(p.clerk || '')}</td>
        <td>${money(p.amount_minor)}</td><td>${p.tip_minor ? money(p.tip_minor) : ''}</td>
        <td><span class="pill ${states[p.state] || ''}">${esc(p.state)}</span>${p.environment === 'sandbox' ? ' <span class="pill amber">sandbox</span>' : ''}</td>
      </tr>`).join('')}</tbody></table>`
    : '<p class="muted small">No card payments on phones on this day.</p>';
}

// ---- Vesopa Go's devices: their screens, and a screen saver each -------------

let goDeviceFor = null;

async function renderGoDevices() {
  const box = $('go-devices');
  if (!box) return;
  const { devices } = await api('/tap/devices').catch(() => ({ devices: [] }));
  if (!devices.length) {
    box.innerHTML = '<p class="muted small">No Vesopa Go device has reported its screen yet. It does on its next sync.</p>';
    return;
  }
  const screen = (d) => {
    if (!d.width_pt || !d.height_pt) return '';
    const r = Number(d.pixel_ratio) || 1;
    return `${d.width_pt} × ${d.height_pt} pt<br><span class="muted small">${Math.round(d.width_pt * r)} × ${Math.round(d.height_pt * r)} px</span>`;
  };
  const kind = (d) => `${d.platform === 'ios' ? (d.form === 'tablet' ? 'iPad' : 'iPhone') : (d.form === 'tablet' ? 'Android tablet' : 'Android phone')}`;
  box.innerHTML = `<table class="data"><thead><tr><th>Device</th><th>Screen</th><th>Version</th><th>Last seen</th><th>Screen saver</th><th></th></tr></thead><tbody>${
    devices.map((d) => `<tr>
      <td><b>${esc(d.name || d.device_id)}</b><br><span class="muted small">${esc(kind(d))}</span></td>
      <td>${screen(d)}</td>
      <td>${esc(d.app_version || '')}</td>
      <td>${d.last_seen_at ? esc(new Date(d.last_seen_at).toLocaleString('en-GB')) : ''}</td>
      <td>${d.idle_image_url
        ? `<img src="${esc(d.idle_image_url)}" alt="" style="width:96px;height:54px;object-fit:cover;border-radius:6px">`
        : '<span class="muted small">The venue’s idle picture</span>'}</td>
      <td style="white-space:nowrap">
        <button class="btn small" data-go-device-pick="${esc(d.device_id)}">Choose picture</button>
        ${d.idle_image_url ? `<button class="btn small ghost" data-go-device-clear="${esc(d.device_id)}">Use the venue's</button>` : ''}
      </td>
    </tr>`).join('')}</tbody></table>`;
}

async function setGoDeviceIdle(id, url) {
  await api(`/tap/devices/${encodeURIComponent(id)}/idle`, { method: 'PUT', body: JSON.stringify({ idle_image_url: url }) });
  toast(url ? 'Screen saver set for this device.' : 'Back to the venue’s idle picture.');
  renderGoDevices();
}

document.addEventListener('click', (e) => {
  const pick = e.target.closest?.('[data-go-device-pick]');
  if (pick) {
    goDeviceFor = pick.dataset.goDevicePick;
    $('go-device-image').click();
    return;
  }
  const clear = e.target.closest?.('[data-go-device-clear]');
  if (clear) setGoDeviceIdle(clear.dataset.goDeviceClear, null).catch((err) => toast(err.message, 'error'));
});

document.addEventListener('change', async (e) => {
  if (e.target.id !== 'go-device-image' || !goDeviceFor) return;
  const file = e.target.files && e.target.files[0];
  if (!file) return;
  const body = new FormData();
  body.append('image', file);
  try {
    // The till settings' picture upload, which answers the picture's address.
    const res = await fetch('/api/till-settings/idle-image', {
      method: 'POST',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body,
    });
    if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || 'Upload failed');
    const { url } = await res.json();
    await setGoDeviceIdle(goDeviceFor, url);
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    e.target.value = '';
  }
});

document.addEventListener('DOMContentLoaded', () => {
  $('tap-date')?.addEventListener('change', () => loadTap());
  $('tap-save')?.addEventListener('click', async () => {
    const body = {};
    for (const el of document.querySelectorAll('[data-tap]')) {
      body[el.dataset.tap] = el.type === 'checkbox' ? el.checked : el.value;
    }
    body.go = {};
    for (const el of document.querySelectorAll('[data-go]')) {
      body.go[el.dataset.go] = el.type === 'checkbox' ? el.checked : el.type === 'number' ? Number(el.value) : el.value;
    }
    try {
      await api('/tap/settings', { method: 'PUT', body: JSON.stringify(body) });
      toast('Vesopa Go settings saved');
      loadTap();
    } catch (e) {
      toast(e.message, 'error');
    }
  });
});

async function loadExpress() {
  try {
    expState = await api('/express/settings');
  } catch (e) {
    $('exp-stats').innerHTML = '';
    $('exp-orders').innerHTML =
      '<p class="muted small">Vesopa Express is not available on this server yet.</p>';
    return;
  }
  expFill();
  $('exp-save').hidden = expTab !== 'settings';

  if (!expOn()) {
    statCards($('exp-stats'), [
      { label: 'Vesopa Express', value: 'Off', tone: 'red',
        hint: 'No kiosk can be set up or take an order' },
    ]);
    $('exp-orders').innerHTML = '<p class="muted small">Vesopa Express is switched off '
      + 'for this venue. Turn it on under <b>Settings</b>, then open Vesopa Express on '
      + 'the kiosk and press <b>Continue with Vesopa</b> to set it up.</p>';
    expStopTimer();
  }

  if (expTab === 'kiosks') await expLoadKiosks();
  else if (expTab === 'settings') await expLoadMenuPicks();
  else if (expTab === 'meals') await expLoadMeals();
  else if (expOn()) {
    await expLoadOrders();
    expStartTimer();
  }
}

/** Put the settings into the form, and say what each secret-ish thing is. */
function expFill() {
  for (const el of document.querySelectorAll('[data-exp]')) {
    const value = expState[el.dataset.exp];
    if (el.type === 'checkbox') el.checked = !!Number(value);
    else el.value = value ?? '';
  }

  // Never filled from the server: the server never sends either of them back.
  $('exp-passcode').value = '';
  $('exp-dojo-key').value = '';

  $('exp-passcode-state').innerHTML = expState.passcode_set
    ? '<span class="pill green">A passcode is set</span> Type a new one to change it.'
    : '<span class="pill danger">No passcode yet</span> The first manager to set up a '
      + 'kiosk chooses one there, or set it here.';
  $('exp-pass-clear').hidden = !expState.passcode_set;

  const source = expState.dojo_key_source;
  $('exp-key-state').innerHTML = source === 'venue'
    ? '<span class="pill green">Your Dojo key</span> ending <code>'
      + esc(expState.dojo_key_hint || '') + '</code>'
      + (expState.dojo_sandbox ? ' <span class="pill amber">sandbox</span>' : '')
    : source === 'platform'
      ? '<span class="pill amber">Vesopa test key</span> '
        + (expState.dojo_sandbox
          ? 'Card payments go to the Dojo sandbox: no real money moves.'
          : 'Card payments use the Vesopa platform key.')
      : '<span class="pill danger">No Dojo key</span> Card payments are unavailable until one is added.';
  $('exp-key-clear').hidden = source !== 'venue';
  $('exp-dojo-key').disabled = !expState.can_store_key;

  const url = expState.board_url;
  $('exp-board').innerHTML = url
    ? '<code class="exp-url">' + esc(url) + '</code>'
      + '<div class="exp-actions">'
      + '<button class="btn small" id="exp-board-copy">Copy address</button>'
      + '<a class="btn small" href="' + esc(url) + '" target="_blank" rel="noopener">Open the board</a>'
      + '<button class="btn small" id="exp-board-rotate">Give it a new address</button>'
      + '</div>'
    : '<p class="muted small">Tick the board and save, and its address appears here.</p>';

  expPreview();
}

/** What the kiosk will do with these settings, in sentences. */
function expPreview() {
  const s = expState || {};
  const on = (k) => !!Number(s[k]);
  const out = [];
  if (!on('enabled')) {
    out.push('<p><b>Off.</b> A kiosk cannot be set up here, and one already set up '
      + 'says it is switched off instead of showing the menu.</p>');
  } else {
    const types = [on('eat_in') && 'eat in', on('take_away') && 'take away']
      .filter(Boolean).join(' or ');
    out.push('<p>Customers choose <b>' + esc(types || 'nothing') + '</b>'
      + (on('ask_name') ? ', give a first name,' : '')
      + ' and build a basket from your <b>Dine-in menu</b>.</p>');
    if (on('demo_mode')) {
      out.push('<p><b>Demo mode.</b> No money is taken, nothing reaches the kitchen, '
        + 'and every screen says DEMO.</p>');
    } else {
      const pay = [on('pay_card') && 'by card on the Dojo machine',
        on('pay_counter') && 'at the counter'].filter(Boolean).join(' or ');
      out.push('<p>They pay <b>' + esc(pay || 'nowhere') + '</b>.</p>');
    }
    const to = [on('notify_kitchen') && 'kitchen screens', on('notify_till') && 'tills',
      on('board_enabled') && 'the collection board'].filter(Boolean).join(', ');
    out.push('<p>A paid order is announced to <b>' + esc(to || 'nobody') + '</b> with a '
      + 'number from ' + esc(s.number_start) + ' to ' + esc(s.number_end) + '.</p>');
    out.push('<p>' + ({
      always: 'Every customer gets a <b>printed ticket</b> with their number.',
      never: 'The kiosk prints <b>no ticket</b>: the number is on the screen and the board.',
    }[s.receipt_mode] || 'The kiosk <b>offers a printed ticket</b> with the number.')
      + ' (Only on a kiosk with a printer chosen in its Settings.)</p>');
    out.push('<p>A basket nobody touches for ' + esc(s.idle_seconds)
      + ' seconds is cleared for the next customer.</p>');
  }
  $('exp-preview').innerHTML = out.join('');
}

function expStartTimer() {
  expStopTimer();
  expTimer = setInterval(() => {
    if (currentView !== 'express' || expTab !== 'orders' || document.hidden) return;
    expLoadOrders().catch(() => {});
  }, 15000);
}

function expStopTimer() {
  if (expTimer) clearInterval(expTimer);
  expTimer = null;
}

async function expLoadOrders() {
  const date = ($('exp-date') && $('exp-date').value) || '';
  let data;
  try {
    data = await api('/express/orders' + (date ? '?date=' + encodeURIComponent(date) : ''));
  } catch (e) {
    $('exp-orders').innerHTML = '<p class="muted small">Could not read the kiosk orders just now.</p>';
    return;
  }
  if (!$('exp-date').value) $('exp-date').value = data.date;

  const orders = data.orders || [];
  const paid = orders.filter((o) => ['paid', 'ready', 'collected'].includes(o.status));
  const preparing = orders.filter((o) => o.status === 'paid');
  statCards($('exp-stats'), [
    { label: 'Vesopa Express', value: 'On', tone: 'green' },
    { label: 'Paid orders', value: String(paid.length), tone: 'primary',
      hint: date ? 'on ' + date : 'today' },
    { label: 'Taken at the kiosk',
      value: expMoney(paid.reduce((n, o) => n + Number(o.total_minor || 0), 0)) },
    { label: 'Being prepared', value: String(preparing.length) },
  ]);

  if (!orders.length) {
    $('exp-orders').innerHTML = '<p class="muted small">No kiosk orders '
      + (date ? 'that day' : 'yet today') + '.</p>';
    return;
  }

  $('exp-orders').innerHTML = '<table class="table"><thead><tr>'
    + '<th>No.</th><th>Time</th><th>Kiosk</th><th>Order</th><th class="right">Items</th>'
    + '<th class="right">Total</th><th>Status</th><th></th></tr></thead><tbody>'
    + orders.map((o) => {
      const [label, tone] = EXP_STATUS[o.status] || [o.status, ''];
      return '<tr>'
        + '<td><b class="exp-no">' + esc(o.number) + '</b></td>'
        + '<td>' + new Date(o.created_at).toLocaleTimeString('en-GB',
          { hour: '2-digit', minute: '2-digit' }) + '</td>'
        + '<td class="small">' + esc(o.kiosk_name || '—') + '</td>'
        + '<td class="small">' + (o.order_type === 'eat_in' ? 'Eat in' : 'Take away')
        + (o.customer_name ? ' · ' + esc(o.customer_name) : '') + '</td>'
        + '<td class="right">' + esc(o.items) + '</td>'
        + '<td class="right">' + expMoney(o.total_minor) + '</td>'
        + '<td><span class="pill ' + tone + '">' + esc(label) + '</span>'
        + (o.status_note ? ' <span class="muted small">' + esc(o.status_note) + '</span>' : '')
        + (o.prints && o.prints.length
          ? '<div class="exp-prints">' + o.prints.map((p) => {
            const [said, ptone] = EXP_PRINT[p.status] || [p.status, ''];
            const why = p.status === 'expired'
              ? 'no till printed it within 30 minutes'
              : p.error || (p.status === 'printed' && p.by ? 'by ' + p.by : '');
            return '<span class="pill ' + ptone + '">' + esc(p.name) + ': ' + esc(said) + '</span>'
              + (why ? ' <span class="muted small">' + esc(why) + '</span>' : '');
          }).join('<br>') + '</div>'
          : '')
        + '</td>'
        + '<td class="right">'
        + (o.status === 'paid'
          ? '<button class="btn small" data-exp-move="ready" data-exp-order="' + esc(o.id) + '">Ready</button> '
          : '')
        + (['paid', 'ready'].includes(o.status)
          ? '<button class="btn small" data-exp-move="collected" data-exp-order="' + esc(o.id) + '">Collected</button>'
          : '')
        + '</td></tr>';
    }).join('')
    + '</tbody></table>';
}

async function expLoadKiosks() {
  try {
    expKiosks = await api('/express/kiosks');
  } catch (e) {
    $('exp-kiosks').innerHTML = '<p class="muted small">Could not read the kiosks just now.</p>';
    return;
  }
  // Asked once per visit: it goes to Dojo, and the list of card machines a
  // venue owns does not change while somebody is looking at it.
  if (!expTerminals) {
    try {
      expTerminals = await api('/express/terminals');
    } catch (e) {
      expTerminals = { terminals: [], error: e.message };
    }
  }

  const live = expKiosks.filter((k) => !k.revoked_at);
  statCards($('exp-stats'), [
    { label: 'Vesopa Express', value: expOn() ? 'On' : 'Off', tone: expOn() ? 'green' : 'red' },
    { label: 'Kiosks', value: String(live.length), tone: 'primary' },
    { label: 'With a card machine', value: String(live.filter((k) => k.dojo_terminal_id).length) },
  ]);

  if (!expKiosks.length) {
    $('exp-kiosks').innerHTML = '<p class="muted small">No kiosks yet. ' + (expOn()
      ? 'Open Vesopa Express on the kiosk and press <b>Continue with Vesopa</b>.'
      : 'Switch Vesopa Express on under Settings first.') + '</p>';
    return;
  }

  const terms = expTerminals.terminals || [];
  const options = (current) => '<option value="">No card machine</option>'
    + terms.map((t) => '<option value="' + esc(t.id) + '"' + (t.id === current ? ' selected' : '') + '>'
      + esc(t.tid || t.id) + (t.status ? ' (' + esc(String(t.status).toLowerCase()) + ')' : '')
      + '</option>').join('')
    // A machine Dojo did not list just now (switched off, busy) is still the
    // one this kiosk is paired with, and must not silently become "none".
    + (current && !terms.some((t) => t.id === current)
      ? '<option value="' + esc(current) + '" selected>' + esc(current) + '</option>' : '');

  $('exp-kiosks').innerHTML = '<table class="table"><thead><tr>'
    + '<th>Kiosk</th><th>Card machine</th><th>Last seen</th><th>Version</th>'
    + '<th>Set up by</th><th></th></tr></thead><tbody>'
    + expKiosks.map((k) => (k.revoked_at
      ? '<tr class="exp-gone"><td>' + esc(k.name) + '</td><td colspan="4" class="small muted">Removed '
        + new Date(k.revoked_at).toLocaleString('en-GB') + '</td><td></td></tr>'
      : '<tr>'
        + '<td><input type="text" maxlength="80" value="' + esc(k.name) + '" data-exp-kiosk-name="' + esc(k.id) + '"></td>'
        + '<td><select data-exp-kiosk-tid="' + esc(k.id) + '">' + options(k.dojo_terminal_id) + '</select></td>'
        + '<td class="small">' + (k.last_seen_at
          ? new Date(k.last_seen_at).toLocaleString('en-GB') : '<span class="muted">never</span>') + '</td>'
        + '<td class="small muted">' + esc(k.app_version || '—') + '</td>'
        + '<td class="small muted">' + esc(k.commissioned_by || '—') + '</td>'
        + '<td class="right"><button class="btn small" data-exp-kiosk-save="' + esc(k.id) + '">Save</button> '
        + '<button class="btn small" data-exp-kiosk-remove="' + esc(k.id) + '">Remove</button></td>'
        + '</tr>')).join('')
    + '</tbody></table>'
    + (expTerminals.error ? '<p class="muted small">' + esc(expTerminals.error) + '</p>' : '')
    + (expTerminals.sandbox
      ? '<p class="muted small">These are Dojo <b>sandbox</b> card machines: no real money moves.</p>'
      : '');
}

/** The dishes a manager can put on "May we suggest", from the Dine-in menu. */
async function expLoadMenuPicks() {
  if (!expMenu) {
    try {
      expMenu = await api('/dinein/menu');
    } catch (e) {
      expMenu = null;
      $('exp-upsell').innerHTML = '<p class="muted small">Could not read your menu just now.</p>';
      $('exp-upsell').dataset.loaded = '';
      return;
    }
  }
  const picks = new Set((expState && expState.upsell_items) || []);
  const items = expMenu.flatMap((s) => (s.items || []).map((i) => ({ ...i, section: s.name })));
  $('exp-upsell').dataset.loaded = '1';
  $('exp-upsell').innerHTML = items.length
    ? '<div class="exp-picks">' + items.map((i) => '<label class="check">'
      + '<input type="checkbox" data-exp-pick="' + esc(i.id) + '"' + (picks.has(i.id) ? ' checked' : '') + '> '
      + esc(i.name || i.catalogue_name || 'Dish') + ' <span class="muted small">' + esc(i.section) + '</span>'
      + '</label>').join('') + '</div>'
    : '<p class="muted small">Your Dine-in menu has no dishes yet. The kiosk sells from that '
      + 'menu, so build it under <b>Dine-in &amp; QR</b> &rsaquo; <b>Menu</b> first.</p>';
}

/**
 * The Meals tab: which dishes offer "make it a meal", and what each meal will
 * walk a customer through.
 *
 * Every meal shows its steps as the kiosk will ask them, and says plainly when
 * one asks nothing -- a meal product with no questions on it is a burger at a
 * meal price, which is the mistake this page exists to make visible.
 */
async function expLoadMeals() {
  try {
    [expMeals, expProducts] = await Promise.all([
      api('/express/meals'),
      expProducts ? Promise.resolve(expProducts) : api('/products'),
    ]);
  } catch (e) {
    $('exp-meals').innerHTML = '<p class="muted small">Could not read your meals just now.</p>';
    return;
  }
  const items = expMeals.items || [];

  const dish = $('exp-meal-dish');
  const kept = dish.value;
  dish.innerHTML = items.length
    ? items.map((i) => '<option value="' + esc(i.id) + '">' + esc(i.name) + ' (' + esc(i.section) + ')</option>').join('')
    : '<option value="">Your Dine-in menu has no dishes yet</option>';
  if (kept && items.some((i) => String(i.id) === kept)) dish.value = kept;

  // Products with "meal" in the name first: the one being looked for is almost
  // always called something-Meal, and a catalogue can run to hundreds.
  const products = [...(expProducts || [])].sort((a, b) => {
    const am = /meal/i.test(a.product_name || '') ? 0 : 1;
    const bm = /meal/i.test(b.product_name || '') ? 0 : 1;
    return am - bm || String(a.product_name || '').localeCompare(String(b.product_name || ''));
  });
  const plu = $('exp-meal-plu');
  const keptPlu = plu.value;
  plu.innerHTML = '<option value="">Choose the meal product</option>'
    + products.map((p) => '<option value="' + esc(p.pluid) + '">' + esc(p.product_name || 'PLU ' + p.pluid)
      + ' &mdash; ' + expMoney(Math.round(Number(p.price || 0) * 100)) + ' (PLU ' + esc(p.pluid) + ')</option>').join('');
  if (keptPlu) plu.value = keptPlu;

  const withMeals = items.filter((i) => i.meals && i.meals.length);
  statCards($('exp-stats'), [
    { label: 'Vesopa Express', value: expOn() ? 'On' : 'Off', tone: expOn() ? 'green' : 'red' },
    { label: 'Dishes with a meal', value: String(withMeals.length), tone: 'primary' },
    { label: 'Meals', value: String(withMeals.reduce((n, i) => n + i.meals.length, 0)) },
  ]);

  if (!withMeals.length) {
    $('exp-meals').innerHTML = '<p class="muted small">No dish offers a meal yet. Add one above.</p>';
    return;
  }
  const steps = (m) => (m.steps.length
    ? m.steps.map((s) => esc(s.name) + ' <span class="muted">(' + (s.min_select
      ? (s.max_select > s.min_select ? s.min_select + ' to ' + s.max_select : s.min_select)
      : 'up to ' + s.max_select) + ' of ' + s.options.length + ')</span>').join(' &rarr; ')
    : '<span class="pill danger">Asks nothing</span> <span class="muted small">Give this product its questions '
      + 'under <b>Modifiers</b>, or the kiosk sells it as a burger at a meal price.</span>');
  $('exp-meals').innerHTML = '<table class="table"><thead><tr>'
    + '<th>Dish</th><th>Meal</th><th>Size</th><th class="right">Price</th><th>Steps on the kiosk</th><th></th>'
    + '</tr></thead><tbody>'
    + withMeals.flatMap((i) => i.meals.map((m, n) => '<tr>'
      + '<td>' + (n === 0 ? '<b>' + esc(i.name) + '</b><div class="muted small">' + expMoney(i.price_minor) + ' on its own</div>' : '') + '</td>'
      + '<td>' + esc(m.name) + '</td>'
      + '<td><input type="text" maxlength="40" value="' + esc(m.label || '') + '" placeholder="&mdash;" data-exp-meal-label="' + esc(m.id) + '"></td>'
      + '<td class="right">' + expMoney(m.price_minor) + '</td>'
      + '<td class="small">' + steps(m) + '</td>'
      + '<td class="right"><button class="btn small" data-exp-meal-save="' + esc(m.id) + '">Save</button> '
      + '<button class="btn small" data-exp-meal-remove="' + esc(m.id) + '">Remove</button></td>'
      + '</tr>')).join('')
    + '</tbody></table>';
}

async function expSave(button) {
  const body = {};
  for (const el of document.querySelectorAll('[data-exp]')) {
    body[el.dataset.exp] = el.type === 'checkbox' ? el.checked : el.value;
  }
  // Only when the list was actually drawn: saving an unread list would clear
  // every pick the venue had made.
  if ($('exp-upsell').dataset.loaded === '1') {
    body.upsell_items = [...document.querySelectorAll('[data-exp-pick]:checked')]
      .map((c) => Number(c.dataset.expPick));
  }
  const passcode = $('exp-passcode').value.trim();
  if (passcode) body.passcode = passcode;
  const key = $('exp-dojo-key').value.trim();
  if (key) body.dojo_key = key;

  try {
    expState = await api('/express/settings', { method: 'PUT', body: JSON.stringify(body) });
  } catch (err) {
    toast(String(err && err.message ? err.message : err), 'error');
    return;
  }
  // A new key may reach a different set of card machines.
  if (key) expTerminals = null;
  button.textContent = 'Saved ✓';
  setTimeout(() => { button.textContent = 'Save'; }, 1500);
  expFill();
}

async function expPut(body, done) {
  try {
    expState = await api('/express/settings', { method: 'PUT', body: JSON.stringify(body) });
    expFill();
    if (done) toast(done, 'ok');
  } catch (err) {
    toast(String(err && err.message ? err.message : err), 'error');
  }
}

document.addEventListener('click', async (e) => {
  const t = e.target;

  const tab = t.closest && t.closest('[data-exptab]');
  if (tab) {
    expTab = tab.dataset.exptab;
    document.querySelectorAll('[data-exptab]').forEach((b) => b.classList.toggle('on', b === tab));
    document.querySelectorAll('[data-exppanel]').forEach((panel) => {
      panel.hidden = panel.dataset.exppanel !== expTab;
    });
    $('exp-save').hidden = expTab !== 'settings';
    if (expTab === 'orders' && expOn()) {
      await expLoadOrders();
      expStartTimer();
    } else {
      expStopTimer();
    }
    if (expTab === 'kiosks') await expLoadKiosks();
    if (expTab === 'settings') await expLoadMenuPicks();
    if (expTab === 'meals') await expLoadMeals();
    return;
  }

  if (t.id === 'exp-save') { await expSave(t); return; }

  if (t.id === 'exp-meal-add') {
    const body = {
      item_id: Number($('exp-meal-dish').value),
      plu_id: Number($('exp-meal-plu').value),
      label: $('exp-meal-label').value.trim(),
    };
    if (!body.item_id || !body.plu_id) {
      toast('Choose the dish and the product that is its meal.', 'warn');
      return;
    }
    try {
      await api('/express/meals', { method: 'POST', body: JSON.stringify(body) });
      $('exp-meal-label').value = '';
      toast('Meal added', 'ok');
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await expLoadMeals();
    return;
  }

  const mealSave = t.dataset && t.dataset.expMealSave;
  if (mealSave) {
    const label = document.querySelector('[data-exp-meal-label="' + mealSave + '"]').value;
    try {
      await api('/express/meals/' + mealSave, { method: 'PUT', body: JSON.stringify({ label }) });
      toast('Saved', 'ok');
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await expLoadMeals();
    return;
  }

  const mealRemove = t.dataset && t.dataset.expMealRemove;
  if (mealRemove) {
    const yes = await confirmDialog(
      'The dish stays on the menu; the kiosk just stops offering this meal. The product itself is not touched.',
      { title: 'Stop offering this meal?', confirmLabel: 'Remove meal', danger: true }
    );
    if (!yes) return;
    try {
      await api('/express/meals/' + mealRemove, { method: 'DELETE' });
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await expLoadMeals();
    return;
  }

  if (t.id === 'exp-board-copy') {
    try {
      await navigator.clipboard.writeText(expState.board_url);
      toast('Board address copied', 'ok');
    } catch (err) {
      toast('Copying is not allowed here: select the address and copy it instead.', 'warn');
    }
    return;
  }

  if (t.id === 'exp-board-rotate') {
    const yes = await confirmDialog(
      'The current address stops working straight away, so any TV showing the board will need the new one.',
      { title: 'Give the board a new address?', confirmLabel: 'New address' }
    );
    if (yes) await expPut({ rotate_board: true }, 'The board has a new address');
    return;
  }

  if (t.id === 'exp-key-clear') {
    const yes = await confirmDialog(
      'Card payments will go through the Vesopa key instead of yours.',
      { title: 'Stop using your Dojo key?', confirmLabel: 'Stop using it', danger: true }
    );
    if (yes) await expPut({ clear_dojo_key: true }, 'Your Dojo key has been removed');
    return;
  }

  if (t.id === 'exp-pass-clear') {
    const yes = await confirmDialog(
      'Until a new one is set, nobody can leave kiosk mode from a kiosk. The next kiosk set up chooses a new one.',
      { title: 'Remove the kiosk passcode?', confirmLabel: 'Remove it', danger: true }
    );
    if (yes) await expPut({ clear_passcode: true }, 'The passcode has been removed');
    return;
  }

  const move = t.dataset && t.dataset.expMove;
  if (move) {
    try {
      await api('/express/orders/' + t.dataset.expOrder + '/' + move, { method: 'POST' });
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await expLoadOrders();
    return;
  }

  const saveId = t.dataset && t.dataset.expKioskSave;
  if (saveId) {
    const name = document.querySelector('[data-exp-kiosk-name="' + saveId + '"]').value;
    const tid = document.querySelector('[data-exp-kiosk-tid="' + saveId + '"]').value;
    try {
      await api('/express/kiosks/' + saveId, {
        method: 'PUT', body: JSON.stringify({ name, dojo_terminal_id: tid }),
      });
      toast('Kiosk saved', 'ok');
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await expLoadKiosks();
    return;
  }

  const removeId = t.dataset && t.dataset.expKioskRemove;
  if (removeId) {
    const yes = await confirmDialog(
      'It stops taking orders at once, and has to be set up again with Continue with Vesopa to come back.',
      { title: 'Remove this kiosk?', confirmLabel: 'Remove kiosk', danger: true }
    );
    if (!yes) return;
    try {
      await api('/express/kiosks/' + removeId, { method: 'DELETE' });
    } catch (err) {
      toast(String(err && err.message ? err.message : err), 'error');
    }
    await expLoadKiosks();
  }
});

document.addEventListener('change', (e) => {
  const el = e.target;
  if (el.id === 'exp-date') { expLoadOrders(); return; }
  // The sentences on the right follow the boxes as they are ticked, before
  // anything is saved -- that is what they are for.
  if (el.dataset && el.dataset.exp && expState) {
    expState = {
      ...expState,
      [el.dataset.exp]: el.type === 'checkbox' ? (el.checked ? 1 : 0) : el.value,
    };
    expPreview();
  }
});

// ---- Loyalty app ------------------------------------------------------------
//
// The venue's own app for its members (src/loyalty_app.js). Held as one object
// and saved in one go, like the tender settings; the preview on the right
// follows every field as it is typed, before anything is saved.

let laState = null;

const LA_LINKS = ['website', 'phone', 'email', 'facebook', 'instagram', 'booking'];

function laValue(id) {
  const el = $(id);
  return el ? el.value : '';
}

/** The form as the API wants it. */
function laForm() {
  const links = {};
  for (const k of LA_LINKS) {
    const v = laValue(`la-link-${k}`).trim();
    if (v) links[k] = v;
  }
  const body = {
    enabled: $('la-enabled').checked ? 1 : 0,
    slug: laValue('la-slug').trim().toLowerCase(),
    app_name: laValue('la-app_name'),
    welcome_text: laValue('la-welcome_text'),
    logo_url: (document.querySelector('[name="la_logo_url"]') || {}).value || '',
    icon_url: (document.querySelector('[name="la_icon_url"]') || {}).value || '',
    colour_primary: laValue('la-colour_primary'),
    colour_accent: laValue('la-colour_accent'),
    colour_background: laValue('la-colour_background'),
    colour_text: laValue('la-colour_text'),
    colour_icon: laValue('la-colour_icon'),
    font_scale: laValue('la-font_scale') || '1',
    font_heading: laValue('la-font_heading'),
    font_body: laValue('la-font_body'),
    inbox_mode: laValue('la-inbox_mode') || 'limit',
    inbox_limit: laValue('la-inbox_limit') || '12',
    links,
    latitude: laValue('la-latitude'),
    longitude: laValue('la-longitude'),
    radius_m: laValue('la-radius_m'),
    wns_package_sid: laValue('la-wns-sid'),
    auth_policy: laValue('la-auth_policy') || 'code_first',
    self_service: $('la-self_service') && $('la-self_service').checked ? 1 : 0,
    members_only: $('la-members_only') && $('la-members_only').checked ? 1 : 0,
    // Every method, on or off. Sending only the ones that are ON would mean
    // switching one off left no trace and the default crept back in.
    signin_methods: Object.fromEntries(
      Array.from(document.querySelectorAll('[data-la-method]'))
        .map((el) => [el.dataset.laMethod, el.checked ? 1 : 0])
    ),
  };
  const secret = laValue('la-wns-secret');
  if (secret) body.wns_secret = secret;
  return body;
}

async function loadLoyaltyApp() {
  let data;
  try {
    data = await api('/loyalty-app');
  } catch (e) {
    $('la-stats').innerHTML = `<p class="muted small">${esc(e.message)}</p>`;
    return;
  }
  laState = data;
  const s = data.settings;
  const b = data.brand;

  statCards($('la-stats'), [
    { label: 'Members with the app', value: String(data.stats.members), tone: data.stats.members ? 'primary' : '' },
    { label: 'Phones & browsers for notifications', value: String(data.stats.web + (data.stats.phones || 0)) },
    { label: 'Windows PCs for notifications', value: String(data.stats.windows) },
    { label: 'Near you now', value: String(data.stats.located) },
  ]);

  $('la-enabled').checked = !!s.enabled;
  $('la-slug').value = s.slug || data.suggested_slug || '';
  $('la-app_name').value = s.app_name || '';
  $('la-welcome_text').value = s.welcome_text || '';
  $('la-logo-picker').innerHTML = imagePicker('la_logo_url', s.logo_url || '', { crop: 'square' });
  $('la-icon-picker').innerHTML = imagePicker('la_icon_url', s.icon_url || '', { crop: 'square' });
  wireImagePickers($('la-logo-picker'));
  wireImagePickers($('la-icon-picker'));
  $('la-colour_primary').value = s.colour_primary || b.colours.primary;
  $('la-colour_accent').value = s.colour_accent || b.colours.accent;
  $('la-colour_background').value = s.colour_background || b.colours.background;
  $('la-colour_text').value = s.colour_text || b.colours.text;
  // Icons follow the main colour until the venue says otherwise.
  $('la-colour_icon').value = s.colour_icon || b.colours.icon || s.colour_primary || b.colours.primary;
  $('la-font_scale').value = String(Number(s.font_scale) || 1);
  if (!$('la-font_scale').value) $('la-font_scale').value = '1';
  $('la-inbox_mode').value = s.inbox_mode === 'scroll' ? 'scroll' : 'limit';
  $('la-inbox_limit').value = s.inbox_limit || 12;

  const fontOptions = ['<option value="">The app\'s own (Montserrat)</option>']
    .concat((data.fonts || []).map((f) => `<option value="${esc(f.slug)}">${esc(f.family)}${f.built_in ? '' : ' (yours)'}</option>`))
    .join('');
  $('la-font_heading').innerHTML = fontOptions;
  $('la-font_body').innerHTML = fontOptions;
  $('la-font_heading').value = s.font_heading || '';
  $('la-font_body').value = s.font_body || '';

  for (const k of LA_LINKS) $(`la-link-${k}`).value = (s.links && s.links[k]) || '';
  $('la-latitude').value = s.latitude ?? (b.location ? b.location.latitude : '');
  $('la-longitude').value = s.longitude ?? (b.location ? b.location.longitude : '');
  $('la-radius_m').value = s.radius_m || 400;
  $('la-wns-sid').value = s.wns_package_sid || '';
  $('la-wns-secret').value = '';
  $('la-wns-state').innerHTML = s.wns_configured
    ? '<span class="pill on">Connected</span> Windows notifications will be sent.'
    : '<span class="muted">Not connected: Windows notifications are skipped until these are filled in.</span>';

  $('la-link').innerHTML = data.url
    ? `<a href="${esc(data.url)}" target="_blank" rel="noopener">${esc(data.url)}</a>${
      s.enabled ? '' : ' <span class="muted">— switched off, so it answers "no app here" until you switch it on</span>'}`
      + (data.web_build_ready ? '' : '<br><span class="pin-warn">The app itself is still being installed on the server.</span>')
    : 'Choose an address, save, and the link appears here.';
  $('la-poster').hidden = !data.qr_svg;
  $('la-qr').innerHTML = data.qr_svg || '';

  laSignin(data.signin);
  // A notification's picture uses the same picker as the logo and icon, so a
  // venue uploads and crops it the way it already knows.
  $('la-n-image-picker').innerHTML = imagePicker('la_n_image_url', '', { crop: 'landscape' });
  wireImagePickers($('la-n-image-picker'));

  $('la-push-note').textContent = !data.web_push_ready
    ? 'Notifications land in the app\'s inbox. Phone notifications are not switched on for this server yet.'
    : data.android_push_ready
      ? 'Reaches members who allowed notifications (phones, browsers and the Windows app), and always lands in the app\'s inbox.'
      : 'Reaches members who allowed notifications in a browser or the Windows app, and always lands in the app\'s inbox. The Android app\'s notifications are not switched on for this server yet.';

  laPreview();
  laAudienceFields();
  await laLoadMessages();
}

/**
 * The ways in, one switch each.
 *
 * An emailed code has no switch: it is the fallback the server falls back TO
 * when everything else is off or unavailable, so a switch for it would be a
 * switch that does not always do what it says.
 *
 * A method this SERVER cannot do is shown disabled with the reason, rather
 * than hidden. Hiding it makes a venue think Vesopa does not offer texted
 * codes at all; saying "needs an SMS account" tells them what to ask for.
 */
const LA_METHOD_LABELS = {
  code_email: ['A code emailed to the member', 'Always available. This is what members use today.'],
  password: ['An email address and a password', 'Members set their own in the app, under Account.'],
  passkey: ['A passkey', 'Face, fingerprint or device PIN. Web browsers only — the Windows app falls back.'],
  code_sms: ['A code texted to the member', 'Only to a mobile number the member has confirmed in the app.'],
  vesopa: ['Continue with Vesopa', 'For venues whose members already have a Vesopa account.'],
};

const LA_METHOD_MISSING = {
  code_sms: 'Not available: this server has no SMS account configured.',
  vesopa: 'Not available: this server has no Vesopa sign-in configured.',
};

function laSignin(signin) {
  if (!signin) return;
  const box = $('la-signin-methods');
  if (box) {
    box.innerHTML = Object.keys(LA_METHOD_LABELS).map((m) => {
      const [label, hint] = LA_METHOD_LABELS[m];
      const can = signin.available[m] !== false;
      const always = m === 'code_email';
      const on = always || !!signin.methods[m];
      return `<label class="la-check la-method">`
        + `<input type="checkbox" data-la-method="${esc(m)}"${on ? ' checked' : ''}`
        + `${(always || !can) ? ' disabled' : ''} />`
        + `<span><b>${esc(label)}</b><br><span class="muted small">`
        + `${esc(can ? hint : (LA_METHOD_MISSING[m] || hint))}</span></span></label>`;
    }).join('');
  }
  if ($('la-auth_policy')) $('la-auth_policy').value = signin.policy || 'code_first';
  if ($('la-self_service')) $('la-self_service').checked = signin.self_service !== false;
  if ($('la-members_only')) $('la-members_only').checked = !!signin.members_only;
}

/** The phone on the right: the member's card, in the venue's colours. */
function laPreview() {
  const f = laForm();
  const name = f.app_name || (laState && laState.brand.name) || 'Your app';
  const logo = f.logo_url || (laState && laState.brand.logo);
  $('la-preview').innerHTML = `
    <div class="la-screen" style="background:${esc(f.colour_background)};color:${esc(f.colour_text)};font-size:${Number(f.font_scale) || 1}em">
      <div class="la-top" style="background:${esc(f.colour_primary)}">
        ${logo ? `<img src="${esc(logo)}" alt="" />` : ''}
        <b>${esc(name)}</b>
      </div>
      <div class="la-card" style="border-color:${esc(f.colour_accent)}">
        <div class="la-card-name">Sam Member</div>
        <div class="la-qr-fake" aria-hidden="true"></div>
        <div class="small muted">9998 00042</div>
        <div class="la-points"><b style="color:${esc(f.colour_primary)}">1,250</b> points</div>
      </div>
      <p class="small">${esc(f.welcome_text || (laState && laState.brand.welcome) || '')}</p>
      <div class="la-tabs"><span style="color:${esc(f.colour_icon || f.colour_primary)}">Card</span><span>History</span><span>News</span><span>Venue</span></div>
    </div>`;
}

function laAudienceFields() {
  const kind = laValue('la-n-audience');
  $('la-n-tier-wrap').hidden = kind !== 'tier';
  $('la-n-days-wrap').hidden = kind !== 'lapsed';
  $('la-n-at-wrap').hidden = laValue('la-n-when') !== 'later';
}

function laAudience() {
  const kind = laValue('la-n-audience');
  if (kind === 'tier') return { kind, tier: laValue('la-n-tier') };
  if (kind === 'lapsed') return { kind, days: Number(laValue('la-n-days')) || 30 };
  return { kind };
}

const LA_AUDIENCE_LABEL = (a) => ({
  all: 'Every member',
  near: 'Near the venue',
  tier: `Tier: ${a.tier || ''}`,
  lapsed: `Not visited for ${a.days || 30} days`,
}[a.kind] || a.kind);

async function laLoadMessages() {
  let rows = [];
  try {
    rows = await api('/loyalty-app/messages');
  } catch {
    return;
  }
  $('la-messages').innerHTML = rows.length
    ? '<table class="table"><thead><tr><th>Notification</th><th>Who</th><th>When</th><th>Reached</th><th></th></tr></thead><tbody>'
      + rows.map((m) => `<tr>
          <td><b>${esc(m.title)}</b><br><span class="small muted">${esc(m.body)}</span></td>
          <td class="small">${esc(LA_AUDIENCE_LABEL(m.audience))}</td>
          <td class="small">${m.status === 'sent'
            ? new Date(m.sent_at).toLocaleString('en-GB')
            : m.status === 'scheduled'
              ? `Scheduled for ${new Date(m.send_at).toLocaleString('en-GB')}`
              : esc(m.status)}</td>
          <td class="small">${m.status === 'sent'
            ? `${m.recipients} member${m.recipients === 1 ? '' : 's'}`
              + ` <span class="muted">(${m.reached_web + m.reached_wns} notified${m.failed ? `, ${m.failed} not reached` : ''})</span>`
            : '—'}</td>
          <td class="right">${m.status === 'scheduled'
            ? `<button class="btn small danger-ghost" data-la-cancel="${esc(m.id)}">Cancel</button>`
            : ''}</td>
        </tr>`).join('')
      + '</tbody></table>'
    : '<p class="muted small">Nothing sent yet.</p>';
}

async function laCount() {
  const r = await api('/loyalty-app/audience', {
    method: 'POST',
    body: JSON.stringify({ audience: laAudience() }),
  });
  $('la-n-reach').innerHTML = r.needs_location
    ? '<span class="pin-warn">Set where you are (above) first.</span>'
    : `Reaches <b>${r.members}</b> member${r.members === 1 ? '' : 's'} in the app `
      + `<span class="muted">(${r.web + r.windows} with notifications on)</span>.`;
  return r;
}

document.addEventListener('input', (e) => {
  if (e.target.closest && e.target.closest('#view-loyalty_app .la-form') && laState) laPreview();
});

document.addEventListener('change', (e) => {
  const id = e.target.id;
  if (id === 'la-n-audience' || id === 'la-n-when') {
    laAudienceFields();
    $('la-n-reach').textContent = '';
  }
  if (e.target.closest && e.target.closest('#view-loyalty_app .la-form') && laState) laPreview();
});

document.addEventListener('click', async (e) => {
  const t = e.target;
  if (t.id === 'la-save') {
    try {
      await api('/loyalty-app', { method: 'PUT', body: JSON.stringify(laForm()) });
      toast('Saved.');
      return loadLoyaltyApp();
    } catch (err) {
      return toast(err.message, 'error');
    }
  }
  if (t.id === 'la-here') {
    if (!navigator.geolocation) return toast('This browser cannot tell where it is.', 'error');
    navigator.geolocation.getCurrentPosition(
      (p) => {
        $('la-latitude').value = p.coords.latitude.toFixed(6);
        $('la-longitude').value = p.coords.longitude.toFixed(6);
        toast('Position filled in. Save to keep it.');
      },
      () => toast('The browser did not share its position.', 'error'),
      { enableHighAccuracy: true, timeout: 10000 }
    );
    return;
  }
  if (t.id === 'la-n-count') {
    try { await laCount(); } catch (err) { toast(err.message, 'error'); }
    return;
  }
  if (t.id === 'la-n-send') {
    const title = laValue('la-n-title').trim();
    const body = laValue('la-n-body').trim();
    if (!title || !body) return toast('A notification needs a title and a message.', 'error');
    const later = laValue('la-n-when') === 'later';
    const at = laValue('la-n-at');
    if (later && !at) return toast('Choose when to send it.', 'error');
    let reach;
    try { reach = await laCount(); } catch (err) { return toast(err.message, 'error'); }
    if (!await confirmDialog(
      `${later ? 'Schedule' : 'Send'} "${title}" to ${reach.members} member${reach.members === 1 ? '' : 's'}?`
    )) return;
    try {
      await api('/loyalty-app/messages', {
        method: 'POST',
        body: JSON.stringify({
          title,
          body,
          link_url: laValue('la-n-link').trim() || null,
          image_url: (document.querySelector('[name="la_n_image_url"]') || {}).value || null,
          video_url: laValue('la-n-video').trim() || null,
          audience: laAudience(),
          send_at: later ? new Date(at).toISOString() : null,
        }),
      });
      toast(later ? 'Scheduled.' : 'Sent.');
      $('la-n-title').value = '';
      $('la-n-body').value = '';
      $('la-n-link').value = '';
      $('la-n-video').value = '';
      const pic = document.querySelector('[name="la_n_image_url"]');
      if (pic) { pic.value = ''; $('la-n-image-picker').innerHTML = imagePicker('la_n_image_url', '', { crop: 'landscape' }); wireImagePickers($('la-n-image-picker')); }
      setTimeout(laLoadMessages, 1500);
      return laLoadMessages();
    } catch (err) {
      return toast(err.message, 'error');
    }
  }
  if (t.dataset && t.dataset.laCancel) {
    try {
      await api(`/loyalty-app/messages/${encodeURIComponent(t.dataset.laCancel)}/cancel`, { method: 'POST' });
      toast('Cancelled.');
    } catch (err) {
      toast(err.message, 'error');
    }
    return laLoadMessages();
  }
});

// ---- Devices --------------------------------------------------------------
//
// Which machines a venue has. A till registers itself and every customer
// display paired to it — the display ships with no network capability at all,
// deliberately, so the till speaks for it.

const deviceKindLabel = (kind) => ({
  till: 'Till', display: 'Customer display', kitchen: 'Kitchen screen',
}[kind] || kind);

/**
 * The venue's modules (src/modules.js), as last fetched.
 *
 * A menu section that belongs to a module Vesopa has not added to this venue
 * is hidden. Switched off by the manager is NOT hidden: the page is where they
 * switch it back on, and it says so. Admin sees everything.
 */
let venueModules = [];
const MODULE_VIEWS = { gym: 'gym_door', memberships: 'memberships', events: 'events' };

async function applyModules() {
  try {
    const list = await api('/modules');
    // start() awaits this before it shows the first view, so an answer that
    // is not a list (an older server, a proxy's error page read as {}) must
    // not throw below: venueModules.filter would leave the whole back office
    // on a blank page. Treat it like a failed request: the menu stays whole,
    // as applyAccess does for an unreadable role.
    if (!Array.isArray(list)) throw new Error('modules: not a list');
    venueModules = list;
  } catch {
    venueModules = [];
    return;
  }
  if (me?.role === 'admin') return;
  const allowed = new Set(venueModules.filter((m) => m.allowed).map((m) => m.key));
  for (const [view, key] of Object.entries(MODULE_VIEWS)) {
    const nav = document.querySelector(`.nav[data-view="${view}"]`);
    if (nav && !allowed.has(key)) nav.hidden = true;
    else if (nav && nav.dataset.moduleHidden) nav.hidden = false;
    if (nav) nav.dataset.moduleHidden = allowed.has(key) ? '' : '1';
  }
}

/**
 * A Bangladesh venue's QR starter set (src/venue_features.js, 2026-12-10):
 * the features it has not asked for yet are off the menu, and Features &
 * payouts is on it. A UK venue, and Vesopa's admin, see no change.
 */
let venueFeatures = null;
async function applyFeatures() {
  try {
    const r = await api('/venue/features');
    venueFeatures = r && r.starter ? r : null;
  } catch {
    venueFeatures = null;
  }
  const nav = document.querySelector('.nav[data-view="features"]');
  if (nav) nav.hidden = !venueFeatures;
  const banner = $('bd-plan-banner');
  if (!venueFeatures || me?.role === 'admin') {
    if (banner) banner.hidden = true;
    return;
  }
  for (const view of venueFeatures.locked_views || []) {
    const item = document.querySelector(`.nav[data-view="${view}"]`);
    if (item) { item.hidden = true; item.dataset.featureHidden = '1'; }
  }
  for (const f of venueFeatures.features || []) {
    if (f.status !== 'on') continue;
    for (const view of f.views || []) {
      const item = document.querySelector(`.nav[data-view="${view}"]`);
      if (item && item.dataset.featureHidden) { item.hidden = false; item.dataset.featureHidden = ''; }
    }
  }
  if (banner) {
    const waiting = (venueFeatures.features || []).filter((f) => f.status === 'requested').length;
    banner.hidden = false;
    banner.innerHTML = `<strong>QR Pay with BosheBoshe</strong> <span class="muted small">Your plan has QR Pay and everything to sell.
      ${waiting ? `${waiting} request${waiting === 1 ? '' : 's'} waiting for Vesopa.` : 'Need tables, stock, loyalty or more?'}</span>
      <button class="btn ghost" type="button" data-go-features>Features &amp; payouts</button>`;
    banner.querySelector('[data-go-features]').onclick = () => document.querySelector('.nav[data-view="features"]')?.click();
  }
}

const taka = (minor) => `৳${((Number(minor) || 0) / 100).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

async function loadFeatures() {
  await applyFeatures();
  if (!venueFeatures) {
    $('feat-list').innerHTML = '<p class="muted small">Every feature is already open to this venue.</p>';
    return;
  }
  $('feat-core').textContent = (venueFeatures.core || []).join(' · ');
  const label = { on: 'On', requested: 'Asked: waiting for Vesopa', declined: 'Declined: ask again', locked: '' };
  $('feat-list').innerHTML = (venueFeatures.features || []).map((f) => `
    <article class="module-card ${f.status === 'on' ? '' : 'not-added'}">
      <h3>${esc(f.label)}</h3>
      <p>${esc(f.summary)}</p>
      ${f.status === 'on' || f.status === 'requested'
        ? `<p class="muted small">${esc(label[f.status])}</p>`
        : `<button class="btn" type="button" data-request-feature="${esc(f.key)}">Request</button>${f.status === 'declined' ? `<p class="muted small">${esc(label.declined)}</p>` : ''}`}
    </article>`).join('');
  $('feat-list').querySelectorAll('[data-request-feature]').forEach((b) => {
    b.onclick = async () => {
      const note = await textDialog('Anything Vesopa should know? (optional)', { title: 'Request this feature', confirmLabel: 'Request', maxLength: 500 });
      if (note === null) return;
      b.disabled = true;
      try {
        await api(`/venue/features/${encodeURIComponent(b.dataset.requestFeature)}/request`, { method: 'POST', body: JSON.stringify({ note }) });
        toast('Asked. Vesopa will let you know.');
        await loadFeatures();
      } catch (e) { toast(e.message, 'error'); b.disabled = false; }
    };
  });
  try {
    const p = await api('/venue/payouts');
    const pct = (bps) => `${(Number(bps) / 100).toFixed(bps % 100 ? 1 : 0)}%`;
    $('feat-payout-terms').textContent = `Vesopa's fee is ${pct(p.fees.domestic_bps)} of each payment (${pct(p.fees.international_bps)} on a card from outside Bangladesh), BosheBoshe's charge included. What is yours is paid every day at ${p.payout_at.replace(', every day', '')}.`;
    $('feat-payouts').innerHTML = p.payouts.length ? p.payouts.map((x) => `<tr>
      <td>${esc(new Date(x.created_at).toLocaleString())}</td><td class="right">${taka(x.amount_minor)}</td><td class="right">${Number(x.payments)}</td>
      <td>${esc(x.payout_hint || '')}</td><td>${x.status === 'paid' ? 'Paid' : 'Sending'}</td><td>${esc(x.reference || '')}</td></tr>`).join('')
      : '<tr><td colspan="6" class="muted small">No payouts yet.</td></tr>';
    $('feat-entries').innerHTML = p.entries.length ? p.entries.map((e) => `<tr>
      <td>${esc(new Date(e.created_at).toLocaleString())}</td><td class="right">${taka(e.gross_minor)}</td><td class="right">${taka(e.vesopa_fee_minor)}</td>
      <td class="right">${taka(e.net_minor)}</td><td>${esc(e.kind === 'adjustment' ? 'Vesopa correction' : (e.method || 'QR'))}${e.environment !== 'live' ? ' (practice)' : ''}</td>
      <td>${e.verification === 'held' ? 'Being checked' : 'Checked'}</td><td>${e.payout_id ? 'Yes' : e.environment === 'live' ? 'Next payout' : '—'}</td></tr>`).join('')
      : '<tr><td colspan="7" class="muted small">No QR payments yet.</td></tr>';
  } catch (e) {
    $('feat-payouts').innerHTML = `<tr><td colspan="6" class="muted small">${esc(e.message)}</td></tr>`;
  }
}

async function loadModules() {
  await applyModules();
  const box = $('modules-list');
  if (!venueModules.length) {
    box.innerHTML = '<p class="muted small">No modules are available on this server yet.</p>';
    return;
  }
  box.innerHTML = venueModules.map((m) => `
    <article class="module-card ${m.allowed ? '' : 'not-added'}">
      <h3>${esc(m.label)}
        ${m.allowed
          ? `<label class="check-field" title="Switch ${esc(m.label)} on or off for this venue">
               <input type="checkbox" data-module-toggle="${esc(m.key)}" ${m.enabled ? 'checked' : ''}>
             </label>`
          : ''}
      </h3>
      <p>${esc(m.summary)}</p>
      <span class="module-state ${m.on ? 'on' : 'off'}">${
        m.on ? 'On' : m.allowed ? 'Switched off' : 'Not part of your system. Ask Vesopa to add it.'
      }</span>
    </article>`).join('');
}

document.addEventListener('change', async (e) => {
  const key = e.target?.dataset?.moduleToggle;
  if (!key) return;
  const box = e.target;
  box.disabled = true;
  try {
    venueModules = await api(`/modules/${key}`, {
      method: 'PUT',
      body: JSON.stringify({ enabled: box.checked }),
    });
    const m = venueModules.find((x) => x.key === key);
    toast(`${m ? m.label : 'Module'} switched ${box.checked ? 'on' : 'off'}.`);
    await loadModules();
  } catch (err) {
    box.checked = !box.checked;
    toast(err.message, 'error');
  } finally {
    box.disabled = false;
  }
});

// ---- Memberships ----------------------------------------------------------
//
// The Memberships module (src/memberships.js): members, the plans they are on,
// classes and what was paid online. Hidden from the menu for a venue that has
// not been given the module; see MODULE_VIEWS.

let msTab = 'members';
let msPlans = [];
let msMembers = [];
let msSchemes = [];

const MS_STATE = {
  active: ['Active', 'green'],
  pending: ['Waiting for approval', 'amber'],
  frozen: ['Frozen', 'blue'],
  expired: ['Expired', 'red'],
  cancelled: ['Cancelled', 'grey'],
  none: ['Not a member', 'grey'],
};

const msBadge = (state) => {
  const [label, tone] = MS_STATE[state] || [state, 'grey'];
  return `<span class="ms-badge ${tone}">${esc(label)}</span>`;
};
const msDate = (d) => (d ? new Date(`${d}T12:00:00`).toLocaleDateString('en-GB') : '—');

async function loadMemberships() {
  let summary;
  try {
    [summary, msPlans] = await Promise.all([api('/memberships/summary'), api('/memberships/plans')]);
  } catch (e) {
    $('ms-stats').innerHTML = '';
    $('ms-members').innerHTML = `<p class="muted small">${esc(e.message || 'Memberships are not switched on for this venue.')} `
      + 'Switch Memberships on under <b>Programming &gt; Modules</b>.</p>';
    return;
  }
  statCards($('ms-stats'), [
    { label: 'Active members', value: String(summary.active), tone: 'green' },
    { label: 'Run out in 2 weeks', value: String(summary.expiring_soon), tone: summary.expiring_soon ? 'amber' : '' },
    { label: 'Waiting for approval', value: String(summary.pending), tone: summary.pending ? 'amber' : '' },
    { label: 'Frozen', value: String(summary.frozen) },
    { label: 'Expired', value: String(summary.expired), tone: summary.expired ? 'red' : '' },
    { label: 'Joined this month', value: String(summary.joined_this_month) },
    { label: 'Paid online this month', value: money(summary.paid_online_this_month_minor) },
  ]);
  const planSel = $('ms-plan');
  const keep = planSel.value;
  planSel.innerHTML = '<option value="">Every plan</option>'
    + msPlans.map((p) => `<option value="${p.id}">${esc(p.name)}</option>`).join('');
  planSel.value = keep;
  if (!$('ms-class-from').value) $('ms-class-from').value = gymDay();
  await msShowTab();
}

async function msShowTab() {
  document.querySelectorAll('[data-mstab]').forEach((t) => t.classList.toggle('on', t.dataset.mstab === msTab));
  document.querySelectorAll('[data-mspanel]').forEach((p) => { p.hidden = p.dataset.mspanel !== msTab; });
  if (msTab === 'members') return msLoadMembers();
  if (msTab === 'plans') return msRenderPlans();
  if (msTab === 'classes') return msLoadClasses();
  if (msTab === 'payments') return msLoadPayments();
}

async function msLoadMembers() {
  const q = new URLSearchParams();
  if ($('ms-search').value.trim()) q.set('q', $('ms-search').value.trim());
  if ($('ms-state').value) q.set('state', $('ms-state').value);
  if ($('ms-plan').value) q.set('plan', $('ms-plan').value);
  msMembers = await api(`/memberships/members?${q}`);
  $('ms-members').innerHTML = msMembers.length ? `
    <table class="table">
      <thead><tr><th>Member</th><th>No.</th><th>Plan</th><th>State</th><th>Runs to</th><th></th></tr></thead>
      <tbody>${msMembers.map((m) => `
        <tr>
          <td><b>${esc(m.name)}</b>${m.family_head_id ? ' <span class="muted small">family</span>' : ''}
            <div class="muted small">${esc(m.email || m.phone || '')}</div></td>
          <td>${esc(m.member_number || m.member_no || '')}</td>
          <td>${esc(m.plan ? m.plan.name : '—')}</td>
          <td>${msBadge(m.state)}</td>
          <td>${msDate(m.membership_expiry)}${m.state === 'active' && m.days_left != null && m.days_left <= 14
            ? ` <span class="muted small">(${m.days_left} days)</span>` : ''}</td>
          <td><button class="btn small" data-ms-open="${esc(m.id)}">Open</button></td>
        </tr>`).join('')}</tbody>
    </table>` : '<p class="muted small">No members match. <b>Add member</b> puts somebody on a plan.</p>';
}

async function msOpenMember(id) {
  const m = await api(`/memberships/members/${encodeURIComponent(id)}`);
  const plan = m.plan;
  const payer = !m.family_head_id;
  const act = (key, label, cls = '') => `<button type="button" class="btn ${cls}" data-ms-act="${key}">${label}</button>`;
  const actions = [];
  if (payer && m.state !== 'cancelled') actions.push(act('renew', 'Renew', 'primary'));
  if (m.state === 'pending') actions.push(act('reinstate', 'Approve', 'primary'));
  if (m.state === 'cancelled') actions.push(act('reinstate', 'Reinstate', 'primary'));
  if (payer && m.membership_status === 'frozen') actions.push(act('unfreeze', 'Unfreeze'));
  else if (payer && ['active', 'expired'].includes(m.state) && plan && plan.freeze_days_per_year) actions.push(act('freeze', 'Freeze'));
  if (payer && msPlans.length > 1) actions.push(act('plan', 'Change plan'));
  if (payer && plan && plan.family_size > 1 && m.family.length < plan.family_size) actions.push(act('family', 'Add family member'));
  if (!payer) actions.push(act('leave', 'Take off family plan'));
  if (payer && m.state !== 'cancelled') actions.push(act('cancel', 'Cancel', 'danger'));

  const root = $('modal-root');
  root.innerHTML = `
    <div class="modal-back">
      <div class="modal ms-member">
        <h3>${esc(m.name)} ${msBadge(m.state)}</h3>
        <dl class="ms-facts">
          <dt>Plan</dt><dd>${esc(plan ? plan.name : '—')}${plan ? ` · ${money(plan.fee_minor)} for ${plan.term_months} month${plan.term_months === 1 ? '' : 's'}` : ''}</dd>
          <dt>Member number</dt><dd>${esc(m.member_number || m.member_no || '—')}</dd>
          <dt>Joined</dt><dd>${msDate(m.joined_on)}</dd>
          <dt>Runs to</dt><dd>${msDate(m.membership_expiry)}</dd>
          ${m.membership_status === 'frozen' ? `<dt>Frozen</dt><dd>${msDate(m.frozen_from)} to ${msDate(m.frozen_until)}</dd>` : ''}
          ${plan && plan.freeze_days_per_year ? `<dt>Freeze days used</dt><dd>${m.freeze_days_used} of ${plan.freeze_days_per_year} this year</dd>` : ''}
          <dt>Contact</dt><dd>${esc([m.email, m.phone].filter(Boolean).join(' · ') || '—')}</dd>
          <dt>Reminders</dt><dd><label class="check"><input type="checkbox" data-ms-reminders ${Number(m.renewal_reminders) ? 'checked' : ''}> Email a week before it runs out</label></dd>
        </dl>
        ${m.family.length > 1 ? `<h4>Family</h4><ul class="ms-list">${m.family.map((f) => `
          <li><a href="#" data-ms-open="${esc(f.id)}">${esc(f.name)}</a> ${f.payer ? '<span class="muted small">pays</span>' : ''} ${msBadge(f.state)}</li>`).join('')}</ul>` : ''}
        ${m.bookings.length ? `<h4>Classes</h4><ul class="ms-list">${m.bookings.slice(0, 8).map((b) => `
          <li>${esc(b.class_name)} · ${new Date(b.starts_at).toLocaleString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })} · ${esc(b.status)}</li>`).join('')}</ul>` : ''}
        ${m.history.length ? `<h4>History</h4><ul class="ms-list ms-history">${m.history.slice(0, 12).map((h) => `
          <li><b>${esc(h.kind)}</b> ${new Date(h.created_at).toLocaleDateString('en-GB')}
            ${h.expiry_after ? ` · to ${msDate(h.expiry_after)}` : ''}${h.amount_minor != null ? ` · ${money(h.amount_minor)}` : ''}
            · ${esc(h.via)}${h.note ? ` · ${esc(h.note)}` : ''}</li>`).join('')}</ul>` : ''}
        <div class="modal-actions ms-member-actions">
          ${actions.join('')}
          <button type="button" class="btn ghost" id="ms-close">Close</button>
        </div>
      </div>
    </div>`;
  $('ms-close').onclick = () => { root.innerHTML = ''; };
  root.querySelector('[data-ms-reminders]').onchange = async (e) => {
    await api(`/memberships/members/${encodeURIComponent(m.id)}/reminders`, { method: 'PUT', body: JSON.stringify({ on: e.target.checked }) });
    toast(e.target.checked ? 'Reminders on.' : 'Reminders off.');
  };
  root.querySelectorAll('[data-ms-act]').forEach((b) => {
    b.onclick = () => msAction(m, b.dataset.msAct).catch((err) => toast(err.message, 'error'));
  });
}

async function msAction(m, kind) {
  const url = (a) => `/memberships/members/${encodeURIComponent(m.id)}/${a}`;
  const done = async (said, id = m.id) => {
    toast(said);
    await msOpenMember(id);
    msLoadMembers().catch(() => {});
  };
  if (kind === 'renew') {
    const p = m.plan;
    if (!(await confirmDialog(`Renew ${m.name}${p ? ` on ${p.name} for ${money(p.fee_minor)}` : ''}? Take the payment at the till.`, { title: 'Renew membership', confirmLabel: 'Renew' }))) return;
    await api(url('renew'), { method: 'POST', body: JSON.stringify({ amount_minor: p ? p.fee_minor : null }) });
    return done('Renewed.');
  }
  if (kind === 'reinstate') {
    await api(url('reinstate'), { method: 'POST', body: '{}' });
    return done(m.state === 'pending' ? 'Approved.' : 'Reinstated.');
  }
  if (kind === 'unfreeze') {
    await api(url('unfreeze'), { method: 'POST', body: '{}' });
    return done('Unfrozen.');
  }
  if (kind === 'freeze') {
    return modal(`Freeze ${m.name}`, [
      { label: 'From', name: 'from', type: 'date', value: gymDay(), required: true },
      { label: 'Until', name: 'until', type: 'date', required: true,
        hint: 'The days are added to the end of the membership. Unfreezing early takes back the days not used.' },
      { label: 'Why (optional)', name: 'note' },
    ], async (d) => {
      await api(url('freeze'), { method: 'POST', body: JSON.stringify(d) });
      await done('Frozen.');
    });
  }
  if (kind === 'cancel') {
    return modal(`Cancel ${m.name}`, [
      { label: 'End it today', name: 'now', type: 'checkbox', value: 0,
        hint: `Unticked, ${m.name} keeps what they paid for until ${msDate(m.membership_expiry)}.` },
      { label: 'Why (optional)', name: 'note' },
    ], async (d) => {
      await api(url('cancel'), { method: 'POST', body: JSON.stringify({ now: Number(d.now) === 1, note: d.note }) });
      await done('Cancelled.');
    });
  }
  if (kind === 'plan') {
    return modal(`Change ${m.name}'s plan`, [
      { label: 'Plan', name: 'scheme_id', type: 'select', value: String(m.scheme_id ?? ''),
        options: msPlans.map((p) => ({ value: String(p.id), label: `${p.name} (${money(p.fee_minor)})` })),
        hint: 'Takes effect now; the date it runs to stays the same.' },
    ], async (d) => {
      await api(url('plan'), { method: 'POST', body: JSON.stringify(d) });
      await done('Plan changed.');
    });
  }
  if (kind === 'leave') {
    if (!(await confirmDialog(`Take ${m.name} off the family plan? They stay a customer, with no membership.`, { title: 'Leave the family plan', confirmLabel: 'Take off', danger: true }))) return;
    await api(url('leave-family'), { method: 'POST', body: '{}' });
    return done('Taken off the family plan.', m.family_head_id);
  }
  if (kind === 'family') return msJoin({ head: m });
}

async function msJoin({ head = null } = {}) {
  if (!msPlans.length && !head) {
    toast('Make a plan first: Memberships > New plan.', 'error');
    return;
  }
  const customers = await api('/customers').catch(() => []);
  const free = customers.filter((c) => !c.membership_status || c.membership_status === 'cancelled');
  modal(head ? `Add to ${head.name}'s family plan` : 'Add member', [
    ...(head ? [] : [{ label: 'Plan', name: 'scheme_id', type: 'select', required: true,
      options: msPlans.filter((p) => p.active).map((p) => ({ value: String(p.id),
        label: `${p.name}: ${money(p.fee_minor)} for ${p.term_months} month${p.term_months === 1 ? '' : 's'}${p.joining_fee_minor ? ` + ${money(p.joining_fee_minor)} to join` : ''}` })) }]),
    { label: 'Existing customer', name: 'customer_id', type: 'select', value: '',
      options: [{ value: '', label: 'Somebody new (fill in below)' },
        ...free.slice(0, 2000).map((c) => ({ value: String(c.id), label: `${c.name}${c.card_number ? ` · ${c.card_number}` : ''}${c.email ? ` · ${c.email}` : ''}` }))] },
    { label: 'Name', name: 'name' },
    { label: 'Email', name: 'email', type: 'email' },
    { label: 'Phone', name: 'phone' },
    { label: 'Card number', name: 'card_number', hint: 'Optional. The card they will swipe at the till or the gym door.' },
    ...(head ? [] : [{ label: 'Wait for approval', name: 'pending', type: 'checkbox', value: 0,
      hint: 'Ticked, they are added but cannot use the membership until somebody approves them.' }]),
  ], async (d) => {
    const body = head ? { family_head_id: head.id } : { scheme_id: d.scheme_id, status: Number(d.pending) ? 'pending' : 'active' };
    if (d.customer_id) body.customer_id = d.customer_id;
    else {
      if (!String(d.name || '').trim()) throw new Error('Pick a customer or give a name.');
      body.customer = { name: d.name, email: d.email, phone: d.phone, card_number: d.card_number };
    }
    if (!head) {
      const p = msPlans.find((x) => String(x.id) === String(d.scheme_id));
      if (p) body.amount_minor = p.fee_minor + (p.joining_fee_minor || 0);
    }
    const m = await api('/memberships/members', { method: 'POST', body: JSON.stringify(body) });
    toast(`${m.name} added.`);
    await loadMemberships();
    setTimeout(() => msOpenMember(m.id).catch(() => {}), 0);
  });
}

function msRenderPlans() {
  $('ms-plans').innerHTML = msPlans.length ? `
    <table class="table">
      <thead><tr><th>Plan</th><th>Price</th><th>To join</th><th>People</th><th>Includes</th><th>Freeze days</th><th>Members</th><th></th></tr></thead>
      <tbody>${msPlans.map((p) => `
        <tr class="${p.active ? '' : 'muted'}">
          <td><span class="ms-dot" style="background:${esc(p.colour || '#a5c715')}"></span><b>${esc(p.name)}</b>
            ${p.sell_online ? ' <span class="muted small">sold in the app</span>' : ''}${p.active ? '' : ' <span class="muted small">not taking members</span>'}</td>
          <td>${money(p.fee_minor)} / ${p.term_months} mo</td>
          <td>${p.joining_fee_minor ? money(p.joining_fee_minor) : '—'}</td>
          <td>${p.family_size}</td>
          <td>${[p.includes_gym && 'Gym', p.includes_classes && (p.class_credits_per_month != null ? `${p.class_credits_per_month} classes a month` : 'Classes')].filter(Boolean).join(', ') || '—'}</td>
          <td>${p.freeze_days_per_year || '—'}</td>
          <td>${p.members ?? '—'}</td>
          <td><button class="btn small" data-ms-plan-edit="${p.id}">Edit</button></td>
        </tr>`).join('')}</tbody>
    </table>` : '<p class="muted small">No plans yet. <b>New plan</b> makes the first one.</p>';
}

async function msEditPlan(id) {
  msSchemes = await api('/loyalty/schemes').catch(() => []);
  const s = id ? msSchemes.find((x) => x.id === Number(id)) : null;
  const p = id ? msPlans.find((x) => x.id === Number(id)) : null;
  const pounds = (minor) => (minor == null ? '' : (minor / 100).toFixed(2));
  const v = (k, d = '') => (s && s[k] != null ? s[k] : d);
  modal(s ? `Edit ${s.name}` : 'New membership plan', [
    { type: 'section', key: 'basics', label: 'The plan' },
    { label: 'Name', name: 'name', required: true, value: v('name') },
    { label: 'What it includes (shown in the member app)', name: 'description', value: v('description') },
    { label: 'Price (£)', name: 'fee', type: 'number', value: pounds(p ? p.fee_minor : null), required: true },
    { label: 'Lasts (months)', name: 'membership_term_months', type: 'number', value: v('membership_term_months', 1) },
    { label: 'Joining fee (£)', name: 'joining_fee', type: 'number', value: pounds(v('joining_fee_minor', null)), hint: 'Charged once, when somebody joins. Blank for none.' },
    { label: 'People on one membership', name: 'family_size', type: 'number', value: v('family_size', 1), hint: 'More than 1 makes it a family or couples plan: one person pays, everybody on it gets in.' },
    { type: 'section', key: 'includes', label: 'What it includes' },
    { label: 'The gym', name: 'includes_gym', type: 'checkbox', value: v('includes_gym', 1) },
    { label: 'Classes', name: 'includes_classes', type: 'checkbox', value: v('includes_classes', 1) },
    { label: 'Classes a month', name: 'class_credits_per_month', type: 'number', value: v('class_credits_per_month'), hint: 'Blank for as many as they like.' },
    { label: 'Freeze days a year', name: 'freeze_days_per_year', type: 'number', value: v('freeze_days_per_year', 0), hint: '0 means the plan cannot be frozen.' },
    { label: 'Cars per member (vehicle access)', name: 'max_vehicles', type: 'number', value: v('max_vehicles') },
    { type: 'section', key: 'selling', label: 'Selling' },
    { label: 'Sell in the member app (paid by card)', name: 'sell_online', type: 'checkbox', value: v('sell_online', 0) },
    { label: 'Taking new members', name: 'active', type: 'checkbox', value: v('active', 1) },
  ], async (d) => {
    const minor = (x) => (String(x ?? '').trim() === '' ? null : Math.round(parseFloat(x) * 100));
    const body = {
      ...(s || { reward_type: 'none', offer_at_till: 1 }),
      name: d.name,
      description: d.description,
      is_membership: 1,
      membership_fee_minor: minor(d.fee),
      membership_term_months: d.membership_term_months,
      joining_fee_minor: minor(d.joining_fee),
      family_size: d.family_size,
      includes_gym: Number(d.includes_gym),
      includes_classes: Number(d.includes_classes),
      class_credits_per_month: d.class_credits_per_month,
      freeze_days_per_year: d.freeze_days_per_year,
      max_vehicles: d.max_vehicles,
      sell_online: Number(d.sell_online),
      active: Number(d.active),
    };
    await api(s ? `/loyalty/schemes/${s.id}` : '/loyalty/schemes', { method: s ? 'PUT' : 'POST', body: JSON.stringify(body) });
    toast(s ? 'Plan saved.' : 'Plan made.');
    msTab = 'plans';
    await loadMemberships();
  });
}

const MS_DAYS = ['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
let msClasses = { classes: [], timetable: [] };

async function msLoadClasses() {
  const from = $('ms-class-from').value || gymDay();
  const end = new Date(`${from}T12:00:00`);
  end.setDate(end.getDate() + 6);
  const [sessions, classes] = await Promise.all([
    api(`/classes/sessions?from=${from}&to=${gymDay(end)}`),
    api('/classes'),
  ]);
  msClasses = classes;
  const byDay = new Map();
  for (const s of sessions) {
    const day = String(s.starts_at).slice(0, 10);
    if (!byDay.has(day)) byDay.set(day, []);
    byDay.get(day).push(s);
  }
  $('ms-sessions').innerHTML = sessions.length ? [...byDay.entries()].map(([day, list]) => `
    <h4>${new Date(`${day}T12:00:00`).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' })}</h4>
    <div class="ms-sessions">${list.map((s) => `
      <button class="ms-session ${Number(s.cancelled) ? 'cancelled' : ''}" data-ms-session="${s.id}" style="border-left-color:${esc(s.colour || '#a5c715')}">
        <b>${esc(String(s.starts_at).slice(11, 16))} ${esc(s.name)}</b>
        <span class="muted small">${Number(s.cancelled) ? 'Cancelled' : `${s.booked}/${s.capacity} booked${Number(s.waiting) ? ` · ${s.waiting} waiting` : ''}`}${s.instructor ? ` · ${esc(s.instructor)}` : ''}</span>
      </button>`).join('')}</div>`).join('')
    : '<p class="muted small">No classes this week. Make a class, then add it to the timetable.</p>';

  $('ms-timetable').innerHTML = classes.classes.length ? `
    <table class="table">
      <thead><tr><th>Class</th><th>Places</th><th>Minutes</th><th>Drop-in</th><th>When</th><th></th></tr></thead>
      <tbody>${classes.classes.map((k) => `
        <tr class="${k.active ? '' : 'muted'}">
          <td><span class="ms-dot" style="background:${esc(k.colour)}"></span><b>${esc(k.name)}</b>${k.instructor ? `<div class="muted small">${esc(k.instructor)}</div>` : ''}</td>
          <td>${k.capacity}</td><td>${k.duration_min}</td>
          <td>${k.drop_in_minor != null ? money(k.drop_in_minor) : 'Members only'}</td>
          <td>${classes.timetable.filter((t) => t.class_id === k.id).map((t) => `
            <span class="ms-slot ${t.active ? '' : 'off'}">${MS_DAYS[t.weekday].slice(0, 3)} ${esc(t.start_time)}
              <button class="link" data-ms-slot-off="${t.id}" title="${t.active ? 'Take off the timetable' : 'Put back'}">${t.active ? '×' : '+'}</button></span>`).join(' ') || '—'}</td>
          <td><button class="btn small" data-ms-class-edit="${k.id}">Edit</button></td>
        </tr>`).join('')}</tbody>
    </table>` : '<p class="muted small">No classes yet.</p>';
}

function msEditClass(id) {
  const k = id ? msClasses.classes.find((x) => x.id === Number(id)) : null;
  const v = (key, d = '') => (k && k[key] != null ? k[key] : d);
  modal(k ? `Edit ${k.name}` : 'New class', [
    { label: 'Name', name: 'name', required: true, value: v('name') },
    { label: 'Description', name: 'description', value: v('description') },
    { label: 'Colour', name: 'colour', type: 'color', value: v('colour', '#a5c715') },
    { label: 'Minutes', name: 'duration_min', type: 'number', value: v('duration_min', 60) },
    { label: 'Places', name: 'capacity', type: 'number', value: v('capacity', 20) },
    { label: 'Instructor', name: 'instructor', value: v('instructor') },
    { label: 'Room', name: 'room', value: v('room') },
    { label: 'Drop-in price (£)', name: 'drop_in', type: 'number', value: k && k.drop_in_minor != null ? (k.drop_in_minor / 100).toFixed(2) : '', hint: 'Blank keeps it for members only.' },
    { label: 'Running', name: 'active', type: 'checkbox', value: v('active', 1) },
  ], async (d) => {
    const body = { ...d, active: Number(d.active), drop_in_minor: String(d.drop_in || '').trim() === '' ? null : Math.round(parseFloat(d.drop_in) * 100) };
    await api(k ? `/classes/${k.id}` : '/classes', { method: k ? 'PUT' : 'POST', body: JSON.stringify(body) });
    toast('Class saved.');
    await msLoadClasses();
  });
}

function msAddSlot() {
  if (!msClasses.classes.length) {
    toast('Make a class first.', 'error');
    return;
  }
  modal('Add to the weekly timetable', [
    { label: 'Class', name: 'class_id', type: 'select', options: msClasses.classes.filter((k) => k.active).map((k) => ({ value: String(k.id), label: k.name })) },
    { label: 'Day', name: 'weekday', type: 'select', options: MS_DAYS.slice(1).map((d, i) => ({ value: String(i + 1), label: d })) },
    { label: 'Starts at', name: 'start_time', type: 'time', value: '18:00', required: true },
    { label: 'Instructor (if not the usual)', name: 'instructor' },
    { label: 'From', name: 'starts_on', type: 'date', hint: 'Blank starts this week.' },
    { label: 'Until', name: 'ends_on', type: 'date', hint: 'Blank keeps it going.' },
  ], async (d) => {
    await api('/classes/timetable', { method: 'POST', body: JSON.stringify(d) });
    toast('Added to the timetable.');
    await msLoadClasses();
  });
}

async function msOpenSession(id) {
  const s = await api(`/classes/sessions/${id}`);
  const root = $('modal-root');
  const when = new Date(String(s.starts_at).replace(' ', 'T'));
  root.innerHTML = `
    <div class="modal-back">
      <div class="modal ms-member">
        <h3>${esc(s.name)}</h3>
        <p class="muted">${when.toLocaleString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' })}
          · ${s.bookings.filter((b) => ['booked', 'attended'].includes(b.status)).length}/${s.capacity} booked${s.instructor ? ` · ${esc(s.instructor)}` : ''}</p>
        ${s.bookings.length ? `<table class="table"><tbody>${s.bookings.map((b) => `
          <tr><td>${esc(b.name)}</td><td>${esc(b.status)}</td><td class="muted small">${esc(b.via || '')}</td>
          <td>${['booked', 'waitlist'].includes(b.status) ? `
            <button class="btn small" data-ms-checkin="${esc(b.customer_id)}">Here</button>
            <button class="btn small ghost" data-ms-unbook="${esc(b.customer_id)}">Cancel</button>` : ''}</td></tr>`).join('')}</tbody></table>`
          : '<p class="muted small">Nobody booked yet.</p>'}
        <div class="modal-actions">
          <select id="ms-book-who"><option value="">Book a member…</option>${msMembers.filter((m) => m.state === 'active')
            .map((m) => `<option value="${esc(m.id)}">${esc(m.name)}</option>`).join('')}</select>
          <button type="button" class="btn" id="ms-book">Book</button>
          ${Number(s.cancelled) ? '' : '<button type="button" class="btn danger" id="ms-session-cancel">Cancel class</button>'}
          <button type="button" class="btn ghost" id="ms-close">Close</button>
        </div>
      </div>
    </div>`;
  const again = async (said) => { toast(said); await msOpenSession(id); msLoadClasses().catch(() => {}); };
  const post = (path, body) => api(`/classes/sessions/${id}/${path}`, { method: 'POST', body: JSON.stringify(body || {}) });
  $('ms-close').onclick = () => { root.innerHTML = ''; };
  $('ms-book').onclick = async () => {
    const who = $('ms-book-who').value;
    if (!who) return;
    try { const r = await post('book', { customer_id: who }); await again(r.status === 'waitlist' ? 'Full: on the waiting list.' : 'Booked.'); } catch (e) { toast(e.message, 'error'); }
  };
  const cancelBtn = $('ms-session-cancel');
  if (cancelBtn) cancelBtn.onclick = async () => {
    if (!(await confirmDialog('Cancel this class? Everybody booked sees it cancelled in the app.', { title: 'Cancel class', confirmLabel: 'Yes, cancel it', danger: true }))) return;
    try { await post('cancel'); await again('Class cancelled.'); } catch (e) { toast(e.message, 'error'); }
  };
  root.querySelectorAll('[data-ms-checkin]').forEach((b) => { b.onclick = async () => {
    try { await post('checkin', { customer_id: b.dataset.msCheckin }); await again('Checked in.'); } catch (e) { toast(e.message, 'error'); }
  }; });
  root.querySelectorAll('[data-ms-unbook]').forEach((b) => { b.onclick = async () => {
    try { await post('unbook', { customer_id: b.dataset.msUnbook }); await again('Booking cancelled.'); } catch (e) { toast(e.message, 'error'); }
  }; });
}

async function msLoadPayments() {
  const rows = await api('/memberships/payments');
  $('ms-payments').innerHTML = rows.length ? `
    <table class="table">
      <thead><tr><th>When</th><th>Member</th><th>Plan</th><th>For</th><th>Amount</th><th>State</th></tr></thead>
      <tbody>${rows.map((r) => `
        <tr><td>${new Date(r.paid_at || r.created_at).toLocaleString('en-GB')}</td><td>${esc(r.name || '—')}</td>
          <td>${esc(r.plan_name || '—')}</td><td>${r.kind === 'join' ? 'Joining' : 'Renewal'}</td>
          <td>${money(r.amount_minor)}</td><td>${esc(r.status)}</td></tr>`).join('')}</tbody>
    </table>` : '<p class="muted small">Nothing paid online yet. Tick <b>Sell in the member app</b> on a plan to offer it there.</p>';
}

function msCsv() {
  const head = ['Name', 'Email', 'Phone', 'Member number', 'Plan', 'State', 'Joined', 'Runs to'];
  const rows = msMembers.map((m) => [m.name, m.email, m.phone, m.member_number || m.member_no, m.plan ? m.plan.name : '',
    (MS_STATE[m.state] || [m.state])[0], m.joined_on, m.membership_expiry]);
  const csv = [head, ...rows].map((r) => r.map((c) => `"${String(c ?? '').replace(/"/g, '""')}"`).join(',')).join('\r\n');
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv' }));
  a.download = `members-${gymDay()}.csv`;
  a.click();
  URL.revokeObjectURL(a.href);
}

document.addEventListener('click', (e) => {
  const t = e.target.closest ? e.target : null;
  if (!t) return;
  const run = (p) => Promise.resolve(p).catch((err) => toast(err.message, 'error'));
  const tab = t.closest('[data-mstab]');
  if (tab) { msTab = tab.dataset.mstab; return run(msShowTab()); }
  const open = t.closest('[data-ms-open]');
  if (open) { e.preventDefault(); return run(msOpenMember(open.dataset.msOpen)); }
  const planEdit = t.closest('[data-ms-plan-edit]');
  if (planEdit) return run(msEditPlan(planEdit.dataset.msPlanEdit));
  const classEdit = t.closest('[data-ms-class-edit]');
  if (classEdit) return run(msEditClass(classEdit.dataset.msClassEdit));
  const session = t.closest('[data-ms-session]');
  if (session) return run(msOpenSession(session.dataset.msSession));
  const slotOff = t.closest('[data-ms-slot-off]');
  if (slotOff) {
    const slot = msClasses.timetable.find((x) => x.id === Number(slotOff.dataset.msSlotOff));
    if (!slot) return;
    return run(api(`/classes/timetable/${slot.id}`, { method: 'PUT', body: JSON.stringify({ ...slot, active: slot.active ? 0 : 1 }) })
      .then(() => { toast(slot.active ? 'Taken off the timetable.' : 'Back on the timetable.'); return msLoadClasses(); }));
  }
  if (t.id === 'ms-join') return run(msJoin());
  if (t.id === 'ms-plan-add') return run(msEditPlan(null));
  if (t.id === 'ms-class-add') return run(msEditClass(null));
  if (t.id === 'ms-slot-add') return run(msAddSlot());
  if (t.id === 'ms-csv') return msCsv();
});

let msSearchTimer = null;
document.addEventListener('input', (e) => {
  if (e.target?.id !== 'ms-search') return;
  clearTimeout(msSearchTimer);
  msSearchTimer = setTimeout(() => msLoadMembers().catch(() => {}), 250);
});
document.addEventListener('change', (e) => {
  const id = e.target?.id;
  if (id === 'ms-state' || id === 'ms-plan') msLoadMembers().catch((err) => toast(err.message, 'error'));
  if (id === 'ms-class-from') msLoadClasses().catch((err) => toast(err.message, 'error'));
});

// ---- Events & tickets -----------------------------------------------------
//
// The Events & tickets module (src/events.js): matches and events, their
// ticket types, what has been sold, and the gate. Hidden from the menu for a
// venue that has not been given the module; see MODULE_VIEWS.

let evTab = 'upcoming';
let evEvents = [];
let evOpenId = null;

const evWhen = (t) => (t
  ? new Date(`${t}:00`).toLocaleString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
  : '—');
const evTime = (t) => (t ? String(t).slice(11, 16) : '');
const evPounds = (minor) => (minor == null || minor === '' ? '' : (Number(minor) / 100).toFixed(2));
const evPence = (pounds) => Math.round(Number(String(pounds ?? '').replace(/[£,\s]/g, '') || 0) * 100);
const evBadges = (e) => [
  e.kind === 'match' ? '<span class="ms-badge blue">Match</span>' : '',
  e.published ? '' : '<span class="ms-badge grey">Not published</span>',
  e.published && e.on_sale ? '<span class="ms-badge green">On sale</span>' : '',
  e.published && !e.on_sale ? '<span class="ms-badge amber">Not on sale</span>' : '',
].join(' ');

async function loadEvents() {
  try {
    evEvents = await api(`/events?when=${evTab}`);
  } catch (e) {
    $('ev-stats').innerHTML = '';
    $('ev-list').innerHTML = `<p class="muted small">${esc(e.message || 'Events & tickets are not switched on for this venue.')} `
      + 'Switch Events &amp; tickets on under <b>Programming &gt; Modules</b>.</p>';
    return;
  }
  document.querySelectorAll('[data-evtab]').forEach((t) => t.classList.toggle('on', t.dataset.evtab === evTab));
  if (evTab === 'upcoming') {
    statCards($('ev-stats'), [
      { label: 'Upcoming events', value: String(evEvents.length) },
      { label: 'On sale', value: String(evEvents.filter((e) => e.published && e.on_sale).length), tone: 'green' },
      { label: 'Tickets sold', value: String(evEvents.reduce((n, e) => n + e.sold, 0)) },
      { label: 'Taken', value: money(evEvents.reduce((n, e) => n + e.revenue_minor, 0)) },
    ]);
  }
  $('ev-list').innerHTML = evEvents.length ? `
    <table class="table">
      <thead><tr><th>When</th><th>Event</th><th class="right">Sold</th><th class="right">In</th><th class="right">Taken</th><th></th></tr></thead>
      <tbody>${evEvents.map((e) => `
        <tr>
          <td>${esc(evWhen(e.starts_at))}</td>
          <td><b>${esc(e.title)}</b> ${evBadges(e)}
            <div class="muted small">${esc(e.ticket_types.map((t) => `${t.name} ${money(t.price_minor)}${t.remaining != null ? ` (${t.remaining} left)` : ''}`).join(' · ') || 'No tickets yet')}</div></td>
          <td class="right">${e.sold}</td>
          <td class="right">${e.checked_in}</td>
          <td class="right">${money(e.revenue_minor)}</td>
          <td><button class="btn small" data-ev-open="${e.id}">Open</button></td>
        </tr>`).join('')}</tbody>
    </table>`
    : `<p class="muted small">${evTab === 'past' ? 'No past events.' : 'Nothing coming up. <b>New event</b> adds one; <b>Import home matches from the WRU</b> brings in the fixture list.'}</p>`;
}

/** After a change somewhere else (a till at the gate): the list, and the event open here. */
async function evRefresh() {
  await loadEvents();
  if (evOpenId && document.querySelector(`[data-ev-modal="${evOpenId}"]`)) await evOpen(evOpenId);
}

function evEventFields(e = {}) {
  return [
    { label: 'Title', name: 'title', value: e.title || '', required: true },
    { label: 'Kind', name: 'kind', type: 'select', value: e.kind || 'event',
      options: [{ value: 'event', label: 'Event' }, { value: 'match', label: 'Match' }] },
    { label: 'Starts', name: 'starts_at', type: 'datetime-local', value: e.starts_at || '', required: true },
    { label: 'Finishes (optional)', name: 'ends_at', type: 'datetime-local', value: e.ends_at || '' },
    { label: 'Where', name: 'location', value: e.location || '' },
    { label: 'Description', name: 'description', value: e.description || '' },
    { label: 'Picture address (optional)', name: 'image_url', type: 'url', value: e.image_url || '',
      hint: 'An https:// link to a picture, shown on your website.' },
    { label: 'Published', name: 'published', type: 'checkbox', value: e.published ? 1 : 0,
      hint: 'Shown on your website.' },
    { label: 'On sale', name: 'on_sale', type: 'checkbox', value: e.on_sale ? 1 : 0,
      hint: 'Tickets can be bought online. Published as well, or nobody sees it.' },
  ];
}

const evEventBody = (d) => ({
  title: d.title, kind: d.kind, starts_at: d.starts_at, ends_at: d.ends_at || null,
  location: d.location, description: d.description, image_url: d.image_url,
  published: ticked(d.published), on_sale: ticked(d.on_sale),
});

/** Opens the event again once the form that changed it has closed. */
const evReopen = (id) => {
  evOpenId = id;
  setTimeout(() => evOpen(id).then(loadEvents).catch((err) => toast(err.message, 'error')), 0);
};

function evEdit(e = null) {
  modal(e ? `Edit ${e.title}` : 'New event', [
    ...evEventFields(e || {}),
    ...(e ? [] : [{ label: 'First ticket (optional)', name: 't_name', value: 'Adult', hint: 'More ticket types can be added once it is saved.' },
      { label: 'Its price (£)', name: 't_price', type: 'money', value: '' },
      { label: 'How many can be sold (blank for no limit)', name: 't_capacity', type: 'number', value: '' }]),
  ], async (d) => {
    const body = evEventBody(d);
    if (e) {
      await api(`/events/${e.id}`, { method: 'PUT', body: JSON.stringify(body) });
      toast('Saved.');
      return evReopen(e.id);
    }
    if (String(d.t_name || '').trim()) {
      body.ticket_types = [{ name: d.t_name, price_minor: evPence(d.t_price), capacity: d.t_capacity === '' ? null : d.t_capacity }];
    }
    const made = await api('/events', { method: 'POST', body: JSON.stringify(body) });
    toast('Event added.');
    return evReopen(made.id);
  });
}

function evEditType(eventId, t = null) {
  modal(t ? `Edit ${t.name}` : 'Add a ticket type', [
    { label: 'Name', name: 'name', value: t ? t.name : '', required: true, hint: 'Adult, Junior, Member, Concession...' },
    { label: 'Price (£)', name: 'price', type: 'money', value: t ? evPounds(t.price_minor) : '' },
    { label: 'How many can be sold', name: 'capacity', type: 'number', value: t && t.capacity != null ? t.capacity : '',
      hint: 'Blank for no limit.' },
    { label: 'Most in one order', name: 'max_per_order', type: 'number', value: t ? t.max_per_order : 10 },
    { label: 'Order on the page', name: 'sort', type: 'number', value: t ? t.sort : 0 },
  ], async (d) => {
    const body = { name: d.name, price_minor: evPence(d.price), capacity: d.capacity === '' ? null : d.capacity,
      max_per_order: d.max_per_order, sort: d.sort };
    await api(t ? `/events/ticket-types/${t.id}` : `/events/${eventId}/ticket-types`,
      { method: t ? 'PUT' : 'POST', body: JSON.stringify(body) });
    toast(t ? 'Ticket saved.' : 'Ticket added.');
    evReopen(eventId);
  });
}

function evIssue(e) {
  if (!e.ticket_types.length) {
    toast('Add a ticket type first.', 'error');
    return;
  }
  modal(`Issue tickets for ${e.title}`, [
    { label: 'Name', name: 'name', required: true },
    { label: 'Email (optional)', name: 'email', type: 'email', hint: 'The tickets are emailed here, with their QR codes.' },
    { label: 'Phone (optional)', name: 'phone' },
    ...e.ticket_types.map((t) => ({ label: `${t.name} (${money(t.price_minor)})`, name: `qty_${t.id}`, type: 'number', value: 0 })),
    { label: 'Paid at the bar (£)', name: 'paid', type: 'money', value: '',
      hint: 'Leave empty for complimentary tickets.' },
    { label: 'Email the tickets', name: 'send_email', type: 'checkbox', value: 1 },
  ], async (d) => {
    const items = e.ticket_types.map((t) => ({ ticket_type_id: t.id, qty: Number(d[`qty_${t.id}`]) || 0 })).filter((i) => i.qty > 0);
    if (!items.length) throw new Error('How many tickets?');
    const r = await api(`/events/${e.id}/issue`, { method: 'POST', body: JSON.stringify({
      name: d.name, email: d.email, phone: d.phone, items,
      amount_minor: String(d.paid || '').trim() ? evPence(d.paid) : 0, send_email: ticked(d.send_email),
    }) });
    toast(`${r.tickets.length} ticket${r.tickets.length === 1 ? '' : 's'} issued.`);
    evReopen(e.id);
  });
}

const EV_STATUS = {
  paid: ['Paid', 'green'], pending: ['Not paid yet', 'amber'], failed: ['Not paid', 'grey'], refunded: ['Refunded', 'red'],
};

async function evOpen(id) {
  evOpenId = Number(id);
  const { event: e, orders, totals } = await api(`/events/${id}/orders`);
  const root = $('modal-root');
  root.innerHTML = `
    <div class="modal-back">
      <div class="modal ms-member ev-modal" data-ev-modal="${e.id}">
        <h3>${esc(e.title)} ${evBadges(e)}</h3>
        <dl class="ms-facts">
          <dt>When</dt><dd>${esc(evWhen(e.starts_at))}${e.ends_at ? ` to ${esc(evWhen(e.ends_at))}` : ''}</dd>
          ${e.location ? `<dt>Where</dt><dd>${esc(e.location)}</dd>` : ''}
          ${e.wru_fixture_id ? `<dt>WRU fixture</dt><dd>${esc(e.wru_fixture_id)}</dd>` : ''}
          <dt>Sold</dt><dd>${totals.tickets} ticket${totals.tickets === 1 ? '' : 's'} in ${totals.orders} order${totals.orders === 1 ? '' : 's'} · ${money(totals.revenue_minor)} (${money(totals.online_minor)} online)</dd>
          <dt>Through the gate</dt><dd>${totals.checked_in} of ${totals.tickets}</dd>
        </dl>
        <h4>Tickets</h4>
        ${e.ticket_types.length ? `<table class="table"><thead><tr><th>Ticket</th><th class="right">Price</th><th class="right">Sold</th><th class="right">Left</th><th></th></tr></thead>
          <tbody>${e.ticket_types.map((t) => `<tr>
            <td>${esc(t.name)}<div class="muted small">Up to ${t.max_per_order} an order</div></td>
            <td class="right">${money(t.price_minor)}</td>
            <td class="right">${t.sold}</td>
            <td class="right">${t.remaining == null ? 'No limit' : t.remaining}</td>
            <td class="right"><button class="btn small" data-ev-type-edit="${t.id}">Edit</button>
              <button class="btn small ghost" data-ev-type-del="${t.id}">Remove</button></td></tr>`).join('')}</tbody></table>`
          : '<p class="muted small">No ticket types yet. Add one before putting it on sale.</p>'}
        <p><button class="btn small" data-ev-type-add>Add a ticket type</button></p>
        <h4>Sales</h4>
        ${orders.length ? `<table class="table ev-orders"><thead><tr><th>Who</th><th>Tickets</th><th class="right">Paid</th><th></th></tr></thead>
          <tbody>${orders.map((o) => {
            const [label, tone] = EV_STATUS[o.status] || [o.status, 'grey'];
            return `<tr class="${o.status === 'paid' ? '' : 'muted'}">
              <td><b>${esc(o.name)}</b> <span class="ms-badge ${tone}">${esc(label)}</span>
                <div class="muted small">${esc([o.email, o.phone].filter(Boolean).join(' · '))}</div>
                <div class="muted small">${o.source === 'backoffice' ? `Issued by ${esc(o.issued_by || 'the back office')}` : 'Online'} · ${esc(evWhen(o.created_at))}</div></td>
              <td>${o.tickets.length ? o.tickets.map((t) => `<div class="ev-ticket">
                  <code>${esc(t.code)}</code> ${esc(t.type)}
                  ${t.checked_in_at
                    ? `<span class="ms-badge green">In ${esc(evTime(t.checked_in_at))}</span> <button class="btn small ghost" data-ev-undo="${esc(t.code)}">Undo</button>`
                    : `<button class="btn small" data-ev-checkin="${esc(t.code)}">Check in</button>`}
                </div>`).join('')
                : `<span class="muted small">${esc(o.items.map((i) => `${i.qty} × ${i.name}`).join(', '))}</span>`}</td>
              <td class="right">${money(o.total_minor)}</td>
              <td class="right">${o.status === 'paid' ? `<button class="btn small ghost" data-ev-resend="${o.id}" data-ev-email="${esc(o.email || '')}">Email tickets</button>` : ''}</td>
            </tr>`;
          }).join('')}</tbody></table>` : '<p class="muted small">Nothing sold yet.</p>'}
        <div class="modal-actions ms-member-actions">
          <button type="button" class="btn" data-ev-edit>Edit event</button>
          <button type="button" class="btn" data-ev-issue>Issue tickets</button>
          <button type="button" class="btn danger" data-ev-delete>Delete</button>
          <button type="button" class="btn ghost" id="ev-close">Close</button>
        </div>
      </div>
    </div>`;
  const box = root.querySelector('[data-ev-modal]');
  const again = () => evOpen(e.id).then(loadEvents);
  const run = (p) => Promise.resolve(p).catch((err) => toast(err.message, 'error'));
  $('ev-close').onclick = () => { root.innerHTML = ''; evOpenId = null; };
  box.querySelector('[data-ev-edit]').onclick = () => evEdit(e);
  box.querySelector('[data-ev-issue]').onclick = () => evIssue(e);
  box.querySelector('[data-ev-type-add]').onclick = () => evEditType(e.id);
  box.querySelector('[data-ev-delete]').onclick = () => run((async () => {
    if (!(await confirmDialog(`Delete ${e.title}? This cannot be undone.`, { title: 'Delete event', confirmLabel: 'Delete', danger: true }))) return;
    await api(`/events/${e.id}`, { method: 'DELETE' });
    root.innerHTML = '';
    evOpenId = null;
    toast('Deleted.');
    await loadEvents();
  })());
  box.querySelectorAll('[data-ev-type-edit]').forEach((b) => {
    b.onclick = () => evEditType(e.id, e.ticket_types.find((t) => t.id === Number(b.dataset.evTypeEdit)));
  });
  box.querySelectorAll('[data-ev-type-del]').forEach((b) => {
    b.onclick = () => run((async () => {
      if (!(await confirmDialog('Remove this ticket type from the event?', { title: 'Remove ticket', confirmLabel: 'Remove', danger: true }))) return;
      await api(`/events/ticket-types/${b.dataset.evTypeDel}`, { method: 'DELETE' });
      await again();
    })());
  });
  box.querySelectorAll('[data-ev-checkin]').forEach((b) => {
    b.onclick = () => run(api('/events/checkin', { method: 'POST', body: JSON.stringify({ code: b.dataset.evCheckin }) })
      .then((r) => { toast(r.ok ? 'Checked in.' : r.message); return again(); }));
  });
  box.querySelectorAll('[data-ev-undo]').forEach((b) => {
    b.onclick = () => run(api(`/events/tickets/${encodeURIComponent(b.dataset.evUndo)}/undo`, { method: 'POST', body: '{}' })
      .then(() => { toast('Check-in undone.'); return again(); }));
  });
  box.querySelectorAll('[data-ev-resend]').forEach((b) => {
    b.onclick = () => modal('Email the tickets', [
      { label: 'Send them to', name: 'email', type: 'email', value: b.dataset.evEmail || '', required: true },
    ], async (d) => {
      await api(`/events/orders/${b.dataset.evResend}/resend`, { method: 'POST', body: JSON.stringify({ email: d.email }) });
      toast(`Tickets sent to ${d.email}.`);
      evReopen(e.id);
    });
  });
}

async function evSettings() {
  const s = await api('/events/settings');
  modal('Events & tickets settings', [
    { label: 'Your WRU club number', name: 'wru_org_id', type: 'number', value: s.wru_org_id ?? '',
      hint: 'The organisation id on wru.wales, for importing your home fixtures. Pontardawe RFC is 165.' },
    { label: 'Your team, in match titles', name: 'home_name', value: s.home_name || '',
      hint: 'Matches are called "<this> v <opponent>". Blank uses the club name from the WRU.' },
    { label: 'Where home matches are', name: 'location', value: s.location || '' },
    { label: 'Your websites', name: 'site_origins', value: (s.site_origins || []).join(', '),
      hint: 'After paying, buyers are only ever sent back to these: https:// addresses, separated by commas.' },
  ], async (d) => {
    await api('/events/settings', { method: 'PUT', body: JSON.stringify(d) });
    toast('Settings saved.');
  });
}

async function evImport() {
  const b = $('ev-import');
  b.disabled = true;
  try {
    const r = await api('/events/import-wru', { method: 'POST', body: '{}' });
    toast(r.created || r.updated
      ? `${r.created} new match${r.created === 1 ? '' : 'es'}, ${r.updated} updated. New matches are published but not on sale until you say.`
      : `All ${r.fixtures} upcoming home match${r.fixtures === 1 ? ' is' : 'es are'} already here.`);
    await loadEvents();
  } finally {
    b.disabled = false;
  }
}

/**
 * The gate box. Not api(): a ticket that is not valid is a 404 with an answer
 * to show, not an error to throw.
 */
async function evGate(e) {
  e.preventDefault();
  const input = $('ev-gate-code');
  const out = $('ev-gate-result');
  const code = input.value.trim();
  if (!code) return;
  const res = await fetch('/api/events/checkin', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ code }),
  });
  if (res.status === 401) { signOut(); return; }
  const r = await res.json().catch(() => ({}));
  const t = r.ticket;
  out.className = `ev-gate-result ${r.ok ? 'ok' : 'bad'}`;
  out.textContent = r.ok
    ? `In: ${t.type} · ${t.holder || ''} · ${t.event_title} (${evWhen(t.starts_at)})`
    : `${r.message || r.error || 'Not a valid ticket'}${t ? ` · ${t.type} · ${t.holder || ''} · ${t.event_title}` : ''}`;
  input.value = '';
  input.focus();
  if (r.ok) loadEvents().catch(() => {});
}

document.addEventListener('click', (e) => {
  const t = e.target.closest ? e.target : null;
  if (!t) return;
  const run = (p) => Promise.resolve(p).catch((err) => toast(err.message, 'error'));
  const tab = t.closest('[data-evtab]');
  if (tab) { evTab = tab.dataset.evtab; return run(loadEvents()); }
  const open = t.closest('[data-ev-open]');
  if (open) return run(evOpen(open.dataset.evOpen));
  if (t.id === 'ev-add') return evEdit(null);
  if (t.id === 'ev-import') return run(evImport());
  if (t.id === 'ev-settings') return run(evSettings());
});
document.addEventListener('submit', (e) => {
  if (e.target?.id !== 'ev-gate-form') return;
  evGate(e).catch((err) => toast(err.message, 'error'));
});

// ---- Admin: partner keys --------------------------------------------------
//
// A key lets another system -- Metric Membership's server -- read this venue's
// membership plans and members and approve or suspend them (the partner API in
// src/memberships.js). Shown once when issued; only its hash is kept.
async function openPartnerKeys(officeId, name) {
  const keys = await api(`/admin/offices/${officeId}/partner-keys`);
  const root = $('modal-root');
  root.innerHTML = `
    <div class="modal-back">
      <div class="modal ms-member">
        <h3>Partner keys — ${esc(name)}</h3>
        <p class="muted small">For Metric Membership's server (EPOS_PARTNER_KEY). It can read and update this
          venue's membership plans and members only, and only while the venue has Memberships.</p>
        ${keys.length ? `<table class="table"><tbody>${keys.map((k) => `
          <tr class="${k.revoked_at ? 'muted' : ''}"><td><b>${esc(k.label)}</b><div class="muted small">by ${esc(k.created_by || '—')} · ${date(k.created_at)}</div></td>
            <td class="muted small">${k.revoked_at ? `Revoked ${date(k.revoked_at)}` : k.last_used_at ? `Last used ${new Date(k.last_used_at).toLocaleString('en-GB')}` : 'Not used yet'}</td>
            <td>${k.revoked_at ? '' : `<button class="btn small danger" data-partner-revoke="${k.id}">Revoke</button>`}</td></tr>`).join('')}</tbody></table>`
          : '<p class="muted small">No keys yet.</p>'}
        <div id="partner-new-key"></div>
        <div class="modal-actions">
          <button type="button" class="btn primary" id="partner-issue">Issue a key</button>
          <button type="button" class="btn ghost" id="partner-close">Close</button>
        </div>
      </div>
    </div>`;
  $('partner-close').onclick = () => { root.innerHTML = ''; };
  $('partner-issue').onclick = async () => {
    try {
      const label = await textDialog('What is the key for?', { title: 'New partner key', value: 'Metric Membership', confirmLabel: 'Issue key' });
      if (label === null) return;
      const { key } = await api(`/admin/offices/${officeId}/partner-keys`, { method: 'POST', body: JSON.stringify({ label }) });
      await openPartnerKeys(officeId, name);
      $('partner-new-key').innerHTML = `<div class="card rd-card"><b>Copy this key now. It is not shown again.</b>
        <input type="text" readonly value="${esc(key)}" style="width:100%;font-family:monospace" onclick="this.select()"></div>`;
    } catch (e) { toast(e.message, 'error'); }
  };
  root.querySelectorAll('[data-partner-revoke]').forEach((b) => { b.onclick = async () => {
    if (!(await confirmDialog('Revoke this key? Whatever uses it stops working at once.', { title: 'Revoke key', confirmLabel: 'Revoke', danger: true }))) return;
    try {
      await api(`/admin/partner-keys/${b.dataset.partnerRevoke}/revoke`, { method: 'POST', body: '{}' });
      toast('Key revoked.');
      await openPartnerKeys(officeId, name);
    } catch (e) { toast(e.message, 'error'); }
  }; });
}

document.addEventListener('click', (e) => {
  const b = e.target.closest && e.target.closest('[data-partner-keys]');
  if (!b) return;
  openPartnerKeys(b.dataset.partnerKeys, b.dataset.partnerKeysName || 'venue').catch((err) => toast(err.message, 'error'));
});

/** Admin > Modules: prices, platform switches, every venue, promo codes. */
function moduleChargeText(m) {
  if (!m.allowed) return '';
  if (m.charge_minor === 0) return 'Free';
  const promo = m.promo && m.promo.applies ? ` (${m.promo.code})` : '';
  return `${money(m.charge_minor)} a month${promo}`;
}

// ---- Support logins (Administration, 2026-11-25) -------------------------
//
// Nicky: "Create a super user for tech support with access to all sites (This
// may be done but can't find how to enable it)." The list of logins that see
// every company, kept by the platform admin.

async function loadSupportStaff() {
  const rows = $('support-staff-rows');
  if (!rows) return;
  let data;
  try {
    data = await api('/admin/support-staff');
  } catch (err) {
    rows.innerHTML = `<tr><td colspan="5" class="muted">${esc(err.message)}</td></tr>`;
    return;
  }
  const when = (v) => (v ? new Date(v).toLocaleString('en-GB') : '—');
  rows.innerHTML = data.staff.length
    ? data.staff
        .map(
          (s) => `<tr><td>${esc(s.name || '')}</td><td>${esc(s.email)}</td>
            <td>${s.has_login ? 'Yes' : '<span class="muted">No login with this email yet</span>'}</td>
            <td>${when(s.last_visit)}</td>
            <td><button class="btn small danger" data-support-remove="${esc(s.email)}">Remove</button></td></tr>`
        )
        .join('')
    : '<tr><td colspan="5" class="muted">Nobody yet.</td></tr>';
  $('support-visit-rows').innerHTML = data.visits.length
    ? data.visits
        .map((v) => `<tr><td>${when(v.at)}</td><td>${esc(v.email)}</td><td>${esc(v.office_name || `#${v.office_id}`)}</td></tr>`)
        .join('')
    : '<tr><td colspan="3" class="muted">No company opened yet.</td></tr>';
}

document.addEventListener('submit', async (e) => {
  if (e.target.id !== 'support-add') return;
  e.preventDefault();
  try {
    const r = await api('/admin/support-staff', {
      method: 'POST',
      body: JSON.stringify({ email: $('support-email').value, name: $('support-name').value }),
    });
    toast(r.has_login
      ? `${r.email} can now open every company.`
      : `${r.email} is on the list. They need a back office login with this email.`);
    $('support-email').value = '';
    $('support-name').value = '';
    loadSupportStaff();
  } catch (err) {
    toast(err.message, 'error');
  }
});

document.addEventListener('click', async (e) => {
  const btn = e.target.closest && e.target.closest('[data-support-remove]');
  if (!btn) return;
  const email = btn.dataset.supportRemove;
  const ok = await confirmDialog(`${email} will no longer see every company.`, {
    title: 'Remove support login', confirmLabel: 'Remove', danger: true,
  });
  if (!ok) return;
  try {
    await api(`/admin/support-staff/${encodeURIComponent(email)}`, { method: 'DELETE' });
    loadSupportStaff();
  } catch (err) {
    toast(err.message, 'error');
  }
});

async function loadAdminModules() {
  const [catalogue, venues, promos] = await Promise.all([
    api('/admin/modules'),
    api('/admin/modules-venues'),
    api('/admin/module-promos').catch(() => []),
  ]);

  $('admin-modules-catalogue').innerHTML = catalogue.map((m) => `
    <article class="module-card ${m.active ? '' : 'not-added'}">
      <h3>${esc(m.label)}
        <label class="check-field" title="${m.active ? 'Turn off at every venue' : 'Turn back on at every venue'}">
          <input type="checkbox" data-module-active="${esc(m.key)}" ${m.active ? 'checked' : ''}>
        </label>
      </h3>
      <p>${esc(m.summary)}</p>
      <div class="module-price">
        <span>£</span><input type="number" min="0" step="0.01" value="${(m.price_minor / 100).toFixed(2)}" data-module-price-input="${esc(m.key)}">
        <span class="muted small">a month by default</span>
        <button class="btn small" data-module-price-save="${esc(m.key)}">Save</button>
        <button class="btn small ghost" data-module-price-free="${esc(m.key)}">Make free</button>
      </div>
      <span class="module-state ${m.active ? 'on' : 'off'}">${
        m.active ? `On; ${m.venues} venue${m.venues === 1 ? '' : 's'}` : 'Off at every venue'
      }</span>
    </article>`).join('');

  $('admin-modules-head').innerHTML = `<tr><th>Venue</th>${catalogue
    .map((m) => `<th>${esc(m.label)}</th>`).join('')}<th></th></tr>`;
  $('admin-modules-venues').innerHTML = venues.map((o) => `<tr>
      <td><strong>${esc(o.name)}</strong><span class="muted small" style="display:block">${esc(o.contact_email)}</span></td>
      ${o.modules.map((m) => `<td class="module-cell">
        <label class="check-field" title="${m.allowed ? 'Take it away from this venue' : 'Add it to this venue'}">
          <input type="checkbox" data-venue-module="${o.id}" data-venue-module-key="${esc(m.key)}"
                 ${m.allowed ? 'checked' : ''} ${m.retired ? 'disabled' : ''}>
        </label>
        <span class="muted">${m.retired ? 'Off everywhere' : m.allowed
          ? `${m.enabled ? 'On' : 'Switched off by venue'}; ${esc(moduleChargeText(m))}` : ''}</span>
      </td>`).join('')}
      <td class="right"><button class="btn small ghost" data-office-modules="${o.id}" data-office-modules-name="${esc(o.name)}">Prices &amp; promos</button></td>
    </tr>`).join('') || `<tr><td colspan="${catalogue.length + 2}" class="empty">No venues.</td></tr>`;

  $('admin-modules-promos').innerHTML = promos.map((p) => `<tr>
      <td><strong>${esc(p.code)}</strong>${p.description ? `<span class="muted small" style="display:block">${esc(p.description)}</span>` : ''}</td>
      <td>${esc(p.label.replace(/^[^:]*: /, ''))}</td>
      <td>${esc((catalogue.find((m) => m.key === p.module) || {}).label || 'Any')}</td>
      <td>${p.expires_on ? date(p.expires_on) : 'Never'}</td>
      <td>${Number(p.uses || 0)}${p.max_uses ? ` of ${p.max_uses}` : ''}</td>
      <td class="right">${Number(p.active)
        ? `<button class="btn small danger" data-promo-active="${p.id}" data-promo-to="0">Stop</button>`
        : `<button class="btn small" data-promo-active="${p.id}" data-promo-to="1">Restart</button>`}</td>
    </tr>`).join('') || '<tr><td colspan="6" class="empty">No promo codes yet.</td></tr>';
}

document.addEventListener('change', async (e) => {
  const el = e.target;
  const venue = el?.dataset?.venueModule;
  const key = el?.dataset?.moduleActive;
  if (!venue && !key) return;
  el.disabled = true;
  try {
    if (venue) {
      await api(`/admin/offices/${venue}/modules`, {
        method: 'PUT',
        body: JSON.stringify({ modules: { [el.dataset.venueModuleKey]: { allowed: el.checked } } }),
      });
      toast(el.checked ? 'Added to the venue.' : 'Taken away from the venue. Its data is kept.');
    } else {
      if (!el.checked && !(await confirmDialog('Turn this module off at every venue? Their data is kept and it comes back as it was when you turn it on again.'))) {
        el.checked = true;
        return;
      }
      await api(`/admin/modules/${key}`, { method: 'PUT', body: JSON.stringify({ active: el.checked }) });
      toast(el.checked ? 'Module on.' : 'Module off at every venue.');
    }
    await loadAdminModules();
  } catch (err) {
    el.checked = !el.checked;
    toast(err.message, 'error');
  } finally {
    el.disabled = false;
  }
});

document.addEventListener('click', async (e) => {
  const t = e.target;
  const save = t.dataset?.modulePriceSave || t.dataset?.modulePriceFree;
  if (save) {
    const input = document.querySelector(`[data-module-price-input="${save}"]`);
    const pounds = t.dataset.modulePriceFree ? 0 : parseFloat(input.value || '0');
    try {
      await api(`/admin/modules/${save}`, { method: 'PUT', body: JSON.stringify({ price_minor: Math.round(pounds * 100) }) });
      toast(pounds ? 'Default price saved.' : 'Free by default now.');
      await loadAdminModules();
    } catch (err) { toast(err.message, 'error'); }
    return;
  }
  if (t.dataset?.promoActive) {
    try {
      await api(`/admin/module-promos/${t.dataset.promoActive}`, {
        method: 'PUT', body: JSON.stringify({ active: t.dataset.promoTo === '1' }),
      });
      await loadAdminModules();
    } catch (err) { toast(err.message, 'error'); }
  }
});

const APP_NAMES = { till: 'Vesopa EPOS', kitchen: 'Kitchen screen', display: 'Customer display', express: 'Express kiosk', go: 'Vesopa Go', loyalty: 'Loyalty' };

async function loadAppInstalls() {
  const box = $('app-installs');
  if (!box) return;
  let d;
  try { d = await api('/app-installs'); } catch (e) { box.innerHTML = '<p class="muted small">' + esc(e.message) + '</p>'; return; }
  const when = (x) => {
    if (x.status === 'up_to_date') return '<span class="pill on">Up to date</span>';
    if (x.status === 'no_version_set') return '<span class="pill">No version set</span>';
    if (x.status === 'updates_off') return '<span class="pill amber">Update to ' + esc(x.target) + ' waiting</span>';
    const t = x.mode === 'at' && x.install_at ? ' at ' + new Date(x.install_at).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })
      : x.mode === 'now' ? ' now' : ' (asks on screen)';
    return '<span class="pill amber">Updating to ' + esc(x.target) + t + (x.force ? ', forced' : '') + '</span>';
  };
  box.innerHTML = d.devices.length
    ? '<div class="table-scroll"><table class="table"><thead><tr><th>App</th><th>Machine</th><th>Version</th><th>Installed from</th><th>Last check-in</th><th>Status</th></tr></thead><tbody>'
      + d.devices.map((x) => '<tr><td><b>' + esc(APP_NAMES[x.app] || x.app) + '</b></td><td>' + esc(x.device_name || '—') + '</td>'
        + '<td>' + esc(x.version || '?') + '</td><td class="small muted">' + (x.install === 'store' ? 'Microsoft Store' : x.install === 'direct' ? 'Vesopa installer' : esc(x.install || '—')) + '</td>'
        + '<td class="small muted">' + (x.last_seen_at ? esc(new Date(x.last_seen_at).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })) : '—') + '</td>'
        + '<td>' + when(x) + '</td></tr>').join('') + '</tbody></table></div>'
    : '<p class="muted small">No Vesopa app has checked in from this venue in the last 60 days.</p>';
}

/**
 * Hardware and network health from each machine (POST /till/health), and the
 * venue's own "update the tills" when Vesopa allows it (device_health.js).
 */
async function loadDeviceHealth() {
  const box = $('devices-health');
  if (!box) return;
  let d;
  try { d = await api('/devices/health'); } catch (e) { box.innerHTML = '<p class="muted small">' + esc(e.message) + '</p>'; return; }
  const self = $('app-update-self');
  if (self) {
    self.hidden = !d.can_update;
    if (d.can_update) {
      self.innerHTML = '<div class="row" style="gap:8px;flex-wrap:wrap;align-items:center;margin-top:12px">'
        + '<b>Update to Vesopa\'s latest version</b>'
        + '<select id="self-app"><option value="till">Vesopa EPOS tills</option><option value="kitchen">Kitchen screens</option><option value="display">Customer displays</option><option value="express">Express kiosks</option></select>'
        + '<select id="self-when"><option value="ask">Ask on each machine</option><option value="now">Now, between sales</option><option value="at">At a time</option></select>'
        + '<input type="datetime-local" id="self-at" hidden>'
        + '<button class="btn primary" id="self-go">Update</button></div>'
        + '<p class="muted small">Each machine downloads Vesopa\'s approved version and installs it as chosen. Sales on the machine are never interrupted.</p>';
      $('self-when').onchange = () => { $('self-at').hidden = $('self-when').value !== 'at'; };
      $('self-go').onclick = async () => {
        const mode = $('self-when').value;
        const at = $('self-at').value;
        if (mode === 'at' && !at) return toast('Choose when to install', 'error');
        if (!(await confirmDialog('Update every ' + $('self-app').selectedOptions[0].textContent.toLowerCase() + ' to Vesopa\'s latest version?', { title: 'Update', confirmLabel: 'Update' }))) return;
        try {
          const r = await api('/app-installs/update', { method: 'POST', body: JSON.stringify({ app: $('self-app').value, mode, install_at: mode === 'at' ? new Date(at).toISOString() : null }) });
          toast('Moving to ' + r.version + (mode === 'now' ? ' now' : mode === 'at' ? ' at the time chosen' : ': each machine asks'), 'success');
          loadAppInstalls().catch(() => {});
        } catch (e) { toast(e.message, 'error'); }
      };
    }
  }
  if (!d.devices.length) {
    box.innerHTML = '<p class="muted small">No machine has sent its hardware report yet. Tills from version 1.16.39 send one every ten minutes.</p>';
    return;
  }
  const when = (x) => new Date(x).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
  box.innerHTML = d.devices.map((x) => {
    const h = x.snapshot || {};
    const warn = (h.warnings || []).map((w) => '<li>' + esc(w) + '</li>').join('');
    const adapters = (h.adapters || []).map((a) => esc(a.name) + ' &middot; ' + esc(a.status || '') + (a.ipv4 ? ' &middot; ' + esc(a.ipv4) : '') + (a.category ? ' &middot; ' + esc(a.category) : '')).join('<br>');
    const hot = h.hotspot ? (h.hotspot.supported === false ? 'No hotspot on this PC' : h.hotspot.on ? 'On' + (h.hotspot.ssid ? ' (' + esc(h.hotspot.ssid) + ')' : '') + ' &middot; ' + (h.hotspot.clients || 0) + ' joined' : 'Off') : '&mdash;';
    const usb = [...(h.printers || []), ...(h.devices || [])].slice(0, 12).map((u) => esc(u.name) + (u.problem ? ' <span class="pill amber">' + esc(u.problem) + '</span>' : '')).join('<br>');
    return '<details class="hw-row"' + (x.warnings ? ' open' : '') + '><summary><b>' + esc(x.device_name || x.device_id) + '</b> <span class="muted small">'
      + esc(APP_NAMES[x.app] || x.app || '') + ' ' + esc(x.app_version || '') + ' &middot; ' + esc(when(x.updated_at)) + '</span> '
      + (x.warnings ? '<span class="pill amber">' + x.warnings + ' to look at</span>' : '<span class="pill on">All fine</span>') + '</summary>'
      + '<div class="hw-grid">'
      + '<div><b>This PC</b>' + esc(h.os || '—') + (h.memory_mb ? ' &middot; ' + Math.round(h.memory_mb / 1024) + ' GB' : '') + (h.disk_free_gb != null ? ' &middot; ' + h.disk_free_gb + ' GB free' : '') + '</div>'
      + '<div><b>Online through</b>' + esc(h.online_via || '—') + (h.local_link ? '<br>Local link: ' + esc(h.local_link) : '') + '</div>'
      + '<div><b>Adapters</b>' + (adapters || '&mdash;') + '</div>'
      + '<div><b>Hotspot</b>' + hot + '<br><b style="margin-top:6px">Bluetooth</b>' + esc(h.bluetooth || '—') + '</div>'
      + '<div><b>USB, serial and printers</b>' + (usb || '&mdash;') + '</div>'
      + '</div>' + (warn ? '<ul class="hw-warn">' + warn + '</ul>' : '') + '</details>';
  }).join('');
}

async function loadDevices() {
  loadAppInstalls().catch(() => {});
  loadDeviceHealth().catch(() => {});
  if (typeof loadLan === 'function') loadLan().catch(() => {});
  if (typeof loadTerminals === 'function') {
    bindTerminals();
    loadTerminals().catch(() => {});
  }
  if (typeof loadReaders === 'function') {
    bindReaders();
    loadReaders().catch(() => {});
  }
  let rows = [];
  try {
    rows = await api('/devices');
  } catch (e) {
    $('devices-list').innerHTML =
      '<p class="muted small">Device registration is not available on this server yet.</p>';
    return;
  }

  const online = rows.filter((d) => d.online && !d.stale);
  statCards($('devices-stats'), [
    { label: 'Machines', value: String(rows.length), tone: 'primary' },
    { label: 'On now', value: String(online.length), tone: online.length ? 'green' : '' },
    { label: 'Tills', value: String(rows.filter((d) => d.kind === 'till').length) },
    { label: 'Customer displays',
      value: String(rows.filter((d) => d.kind === 'display').length) },
  ]);

  $('devices-list').innerHTML = rows.length
    ? '<table class="table"><thead><tr>'
      + '<th>Machine</th><th>Kind</th><th>Version</th><th>Signed in as</th>'
      + '<th>Last seen</th><th></th></tr></thead><tbody>'
      + rows.map((d) => '<tr>'
        + '<td><b>' + esc(d.name || d.device_id) + '</b></td>'
        + '<td>' + esc(deviceKindLabel(d.kind)) + '</td>'
        + '<td class="small muted">' + esc(d.app_version || '—') + '</td>'
        + '<td class="small muted">' + esc(d.signed_in_as || '—') + '</td>'
        + '<td>' + (d.online && !d.stale
          ? '<span class="pill on">on now</span>'
          : '<span class="small muted">'
            + new Date(d.last_seen_at).toLocaleString('en-GB') + '</span>')
        + '</td>'
        + '<td class="right"><button class="btn small danger-ghost" '
        + 'data-device-forget="' + esc(d.device_id) + '">Forget</button></td>'
        + '</tr>').join('')
      + '</tbody></table>'
    : '<p class="muted small">No machines have registered yet. A till registers '
      + 'itself when it starts, so this fills in the next time one is switched '
      + 'on.</p>';

  loadGoModes().catch(() => {});
  loadDisplayAdverts().catch(() => {});
  await loadSeats();
  // The whole licence picture, beside the till-only card above.
  await loadLicences();
  await loadDeviceLog();
}

/**
 * The venue's till licences: "2 of 3 in use", and which tills hold them.
 *
 * A till signed in before licences existed is listed too -- it was given a
 * seat the first time it called in -- so the count is the truth rather than
 * "tills that happened to sign in again since".
 */
/**
 * Every app's licences, not just the till's.
 *
 * The till has its own card above (which tills hold which seat, and the button
 * to sign one out). This one is the whole picture: how many of each app the
 * venue pays for, how many are signed in, and which keys exist.
 */
async function loadLicences() {
  let data;
  try {
    data = await api('/licences');
  } catch {
    $('licences-card').hidden = true;
    $('licence-keys-card').hidden = true;
    return;
  }
  $('licences-card').hidden = false;

  const rows = (data.kinds || []).map((k) => {
    const over = k.limit != null && k.in_use > k.limit;
    const limit = k.limit == null
      ? '<span class="muted">no limit</span>'
      : `${k.in_use} of ${k.limit}`;
    const flag = over
      ? ' <span class="pill" style="background:#fde8ea;color:#b3261e">over the limit</span>'
      : '';
    const full = k.limit != null && k.in_use >= k.limit && !over
      ? ' <span class="pill" style="background:#fff4e5;color:#8a5200">all in use</span>'
      : '';
    const when = k.policy === 'evict-oldest'
      ? 'newest wins; the oldest is signed out'
      : 'the next one is refused';
    return `<tr>
        <td>${esc(k.label)}</td>
        <td>${limit}${flag}${full}</td>
        <td class="muted small">${esc(when)}</td>
      </tr>`;
  }).join('');

  $('licences-list').innerHTML =
    `<table><thead><tr><th>App</th><th>In use</th><th>When they are all in use</th></tr></thead>`
    + `<tbody>${rows}</tbody></table>`;

  // Keys are opt-in per venue. A venue that has never been issued one should
  // not be shown an empty table implying it is missing something.
  const keys = data.keys || [];
  $('licence-keys-card').hidden = keys.length === 0;
  if (!keys.length) return;

  const when = (v) => (v ? new Date(v).toLocaleDateString('en-GB') : '—');
  $('licence-keys-list').innerHTML =
    '<table><thead><tr><th>Key</th><th>App</th><th>On</th><th>Activated</th><th>Status</th></tr></thead><tbody>'
    + keys.map((k) => `<tr>
        <td><code>${esc(k.key_prefix)}…</code>${k.label ? `<br><span class="muted small">${esc(k.label)}</span>` : ''}</td>
        <td>${esc(k.kind)}</td>
        <td>${k.device_name ? esc(k.device_name) : '<span class="muted">not yet used</span>'}</td>
        <td>${when(k.activated_at)}</td>
        <td>${k.revoked_at
          ? '<span class="pill" style="background:#fde8ea;color:#b3261e">withdrawn</span>'
          : (k.activated_at ? 'in use' : '<span class="muted">unused</span>')}</td>
      </tr>`).join('')
    + '</tbody></table>';
}

/** Pictures and films for Go customer displays (src/display_adverts.js). */
let displayAdverts = [];
// An advert by its address (a network drive, a media box, the web).
document.addEventListener('submit', async (e) => {
  if (e.target.id !== 'display-advert-link') return;
  e.preventDefault();
  const url = ($('display-advert-url').value || '').trim();
  if (!url) return toast('Type the address of a picture or a film first.', 'error');
  try {
    await api('/display-adverts/link', {
      method: 'POST',
      body: JSON.stringify({
        url,
        kind: $('display-advert-kind').value || undefined,
        seconds: $('display-advert-seconds').value || '10',
      }),
    });
    $('display-advert-url').value = '';
    toast('Added. Go customer displays play it from their next round.');
  } catch (err) {
    toast(err.message, 'error');
  }
  loadDisplayAdverts();
});

async function loadDisplayAdverts() {
  let data;
  try {
    data = await api('/display-adverts');
  } catch {
    $('display-adverts-card').hidden = true;
    return;
  }
  $('display-adverts-card').hidden = false;
  displayAdverts = data.adverts || [];
  $('display-adverts-list').innerHTML = displayAdverts.length
    ? '<div style="display:flex;flex-wrap:wrap;gap:12px">' + displayAdverts.map((a, i) => (
      '<figure style="margin:0;width:180px">'
      + (a.kind === 'video'
        ? '<video src="' + esc(a.url) + '" muted playsinline preload="metadata" style="width:180px;height:101px;object-fit:cover;border-radius:10px;background:#000"></video>'
        : '<img src="' + esc(a.url) + '" alt="" style="width:180px;height:101px;object-fit:cover;border-radius:10px;background:#eee">')
      + '<figcaption class="small" style="margin-top:4px">' + esc(a.title || (a.kind === 'video' ? 'Film' : 'Picture'))
      + '<br><span class="muted">' + (a.kind === 'video' ? 'film' : a.seconds + ' s') + ' · ' + (a.link ? 'by address' : Math.max(1, Math.round(a.bytes / 1024 / 1024)) + ' MB') + '</span>'
      + '<br><button class="btn small ghost" data-advert-move="' + i + '" data-dir="-1"' + (i === 0 ? ' disabled' : '') + ' aria-label="Earlier">&larr;</button>'
      + '<button class="btn small ghost" data-advert-move="' + i + '" data-dir="1"' + (i === displayAdverts.length - 1 ? ' disabled' : '') + ' aria-label="Later">&rarr;</button>'
      + '<button class="btn small danger-ghost" data-advert-delete="' + esc(a.id) + '">Delete</button></figcaption></figure>'
    )).join('') + '</div>'
    : '<p class="muted small">No adverts yet. A display with none shows the venue name and the time.</p>';
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'display-advert-upload') {
    const input = $('display-advert-file');
    const file = input.files && input.files[0];
    if (!file) return toast('Choose a picture or a film first.', 'error');
    const form = new FormData();
    form.append('file', file);
    form.append('title', file.name);
    form.append('seconds', $('display-advert-seconds').value || '10');
    e.target.disabled = true;
    e.target.textContent = 'Uploading…';
    try {
      const res = await fetch('/api/display-adverts', { method: 'POST', headers: token ? { Authorization: `Bearer ${token}` } : {}, body: form });
      if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || res.statusText);
      input.value = '';
      toast('Uploaded. Go customer displays play it from their next round.');
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      e.target.disabled = false;
      e.target.textContent = 'Upload';
    }
    return loadDisplayAdverts();
  }
  const del = e.target.dataset && e.target.dataset.advertDelete;
  if (del) {
    if (!await confirmDialog('Delete this advert?\n\nIt stops playing on every customer display.')) return;
    try {
      await api('/display-adverts/' + encodeURIComponent(del), { method: 'DELETE' });
    } catch (err) {
      toast(err.message, 'error');
    }
    return loadDisplayAdverts();
  }
  const move = e.target.dataset && e.target.dataset.advertMove;
  if (move !== undefined && move !== null && move !== '') {
    const i = Number(move);
    const j = i + Number(e.target.dataset.dir);
    if (j < 0 || j >= displayAdverts.length) return;
    const ids = displayAdverts.map((a) => a.id);
    [ids[i], ids[j]] = [ids[j], ids[i]];
    try {
      await api('/display-adverts/order', { method: 'PUT', body: JSON.stringify({ ids }) });
    } catch (err) {
      toast(err.message, 'error');
    }
    return loadDisplayAdverts();
  }
});

// Connect a screen or TV by the code it shows (Devices, Terminals).
document.addEventListener('submit', async (e) => {
  if (e.target.id !== 'link-screen') return;
  e.preventDefault();
  const code = ($('link-code').value || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (code.length !== 8) return toast('The code is eight letters and numbers, as the screen shows it.', 'error');
  $('link-go').disabled = true;
  try {
    const r = await api('/device/link/approve', {
      method: 'POST',
      body: JSON.stringify({ code, mode: $('link-mode').value }),
    });
    $('link-code').value = '';
    toast(`${r.name || 'The screen'} is connected as terminal ${r.terminal_number}. It opens in a few seconds.`);
    if (typeof loadTerminals === 'function') loadTerminals();
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    $('link-go').disabled = false;
  }
});

/** What each Vesopa Go device runs as (src/go_modes.js): the venue decides. */
async function loadGoModes() {
  let data;
  try {
    data = await api('/go/device-modes');
  } catch {
    $('go-modes-card').hidden = true;
    return;
  }
  const devices = data.devices || [];
  $('go-modes-card').hidden = devices.length === 0;
  if (!devices.length) return;
  loadGoTerminals(devices);
  const label = (id) => ((data.modes || []).find((m) => m.id === id) || {}).label || id;
  $('go-modes-list').innerHTML = '<table class="table"><thead><tr><th>Device</th><th>Runs as</th>'
    + '<th>Showing now</th><th>Last called in</th></tr></thead><tbody>'
    + devices.map((d) => '<tr>'
      + '<td><b>' + esc(d.name) + '</b></td>'
      + '<td><select data-go-mode="' + esc(d.device_id) + '" aria-label="What ' + esc(d.name) + ' runs as">'
      // A venue registered through Vesopa Go: Kitchen and Customer display
      // listed but locked (src/go_plan.js), "Needs a till plan".
      + (data.modes || []).map((m) => '<option value="' + esc(m.id) + '"' + (m.id === d.mode ? ' selected' : '')
        + (m.locked ? ' disabled' : '') + '>'
        + esc(m.label) + (m.locked ? ' (locked: ' + esc(m.note || 'Needs a till plan') + ')' : '') + '</option>').join('')
      + '</select></td>'
      + '<td class="small muted">' + (d.running ? esc(label(d.running)) : '—') + '</td>'
      + '<td class="small muted">' + (d.last_seen_at ? new Date(d.last_seen_at).toLocaleString('en-GB') : '—') + '</td>'
      + '</tr>').join('')
    + '</tbody></table>'
    + ((data.modes || []).some((m) => m.locked)
      ? '<p class="muted small">Vesopa Kitchen and customer displays need a till plan. Ask Vesopa to add one.</p>'
      : '');
}

/** Card terminals (src/go_terminal.js, 2026-12-15): mode, tills, tips, receipt. */
async function loadGoTerminals(devices) {
  const terms = (devices || []).filter((d) => d.mode === 'terminal' || d.running === 'terminal');
  $('go-terminals').hidden = terms.length === 0;
  if (!terms.length) return;
  let data;
  try {
    data = await api('/go/terminal-links');
  } catch (err) {
    $('go-terminals-list').innerHTML = '<p class="muted small">' + esc(err.message) + '</p>';
    return;
  }
  const linkOf = (id) => (data.links || []).find((l) => l.device_id === id)
    || { device_id: id, mode: 'integrated', tills: [], tips: false, receipt: 'ask' };
  const awake = new Map((data.awake || []).map((a) => [a.device_id, a]));
  const modeLabel = { integrated: 'Integrated (amount from a till)', standalone: 'Standalone (keypad on the terminal)', both: 'Both' };
  const receiptLabel = { ask: 'Ask the customer', none: 'No receipt', email: 'Email', print: 'Print' };
  const tills = (data.tills || []).filter((t) => !terms.some((d) => d.device_id === t.device_id));
  $('go-terminals-list').innerHTML = terms.map((d) => {
    const l = linkOf(d.device_id);
    const a = awake.get(d.device_id);
    const state = !a ? 'Asleep or off' : (a.ready === false ? (a.why || 'Not ready') : 'Ready');
    const id = esc(d.device_id);
    return '<div class="card" style="margin:8px 0;padding:12px" data-go-term="' + id + '">'
      + '<b>' + esc(d.name) + '</b> <span class="small muted">· ' + esc(state) + '</span>'
      + '<div style="display:flex;gap:14px;flex-wrap:wrap;margin-top:8px">'
      + '<label class="small">Works as <select data-term-field="mode">'
      + (data.modes || ['integrated', 'standalone', 'both']).map((m) => '<option value="' + esc(m) + '"'
        + (m === l.mode ? ' selected' : '') + '>' + esc(modeLabel[m] || m) + '</option>').join('')
      + '</select></label>'
      + '<label class="small">Receipt <select data-term-field="receipt">'
      + (data.receipts || ['ask', 'none', 'email', 'print']).map((m) => '<option value="' + esc(m) + '"'
        + (m === l.receipt ? ' selected' : '') + '>' + esc(receiptLabel[m] || m) + '</option>').join('')
      + '</select></label>'
      + '<label class="small"><input type="checkbox" data-term-field="tips"' + (l.tips ? ' checked' : '') + '> Ask for a tip (standalone)</label>'
      + '</div>'
      + (l.mode === 'standalone' ? '' : '<div class="small" style="margin-top:8px">Tills that use it: '
        + (tills.length
          ? tills.map((t) => '<label style="margin-right:12px"><input type="checkbox" data-term-till="' + esc(t.device_id) + '"'
            + (l.tills.includes(t.device_id) ? ' checked' : '') + '> ' + esc(t.name) + '</label>').join('')
          : '<span class="muted">No tills signed in yet.</span>')
        + '</div>')
      + '</div>';
  }).join('');
}

document.addEventListener('change', async (e) => {
  const box = e.target.closest && e.target.closest('[data-go-term]');
  if (!box) return;
  const device = box.dataset.goTerm;
  const body = {
    mode: box.querySelector('[data-term-field="mode"]').value,
    receipt: box.querySelector('[data-term-field="receipt"]').value,
    tips: box.querySelector('[data-term-field="tips"]').checked,
  };
  const tillBoxes = box.querySelectorAll('[data-term-till]');
  if (tillBoxes.length) body.tills = [...tillBoxes].filter((x) => x.checked).map((x) => x.dataset.termTill);
  try {
    await api('/go/terminal-links/' + encodeURIComponent(device), { method: 'PUT', body: JSON.stringify(body) });
    toast('Saved. The terminal and its tills pick it up within a few seconds.');
  } catch (err) {
    toast(err.message, 'error');
  }
  loadGoModes();
});

document.addEventListener('change', async (e) => {
  const id = e.target.dataset && e.target.dataset.goMode;
  if (!id) return;
  try {
    await api('/go/device-modes/' + encodeURIComponent(id), { method: 'PUT', body: JSON.stringify({ mode: e.target.value }) });
    toast('Saved. The device switches the next time it opens or comes back online.');
  } catch (err) {
    toast(err.message, 'error');
    loadGoModes();
  }
});

async function loadSeats() {
  let data;
  try {
    data = await api('/devices/seats');
  } catch (e) {
    $('seats-card').hidden = true;
    return;
  }
  $('seats-card').hidden = false;
  const { limit, in_use: inUse, seats } = data;
  const over = limit != null && inUse > limit;
  const head = limit == null
    ? `<p><b>${inUse}</b> ${inUse === 1 ? 'till is' : 'tills are'} signed in. `
      + '<span class="muted small">No licence limit is set for this venue.</span></p>'
    : `<p><b>${inUse} of ${limit}</b> till licence${limit === 1 ? '' : 's'} in use`
      + (over
        ? ' <span class="pill" style="background:#fde8ea;color:#b3261e">over the limit</span>'
          + '<br><span class="small muted">No more tills can sign in until one is signed out.</span>'
        : (inUse >= limit ? ' <span class="small muted">— all in use</span>' : ''))
      + '</p>';
  const ago = (t) => (t ? new Date(t).toLocaleString('en-GB') : '—');
  $('seats-list').innerHTML = head + (seats.length
    ? '<table class="table"><thead><tr><th>Till</th><th>Signed in by</th>'
      + '<th>Signed in</th><th>Last called in</th><th></th></tr></thead><tbody>'
      + seats.map((s) => '<tr>'
        + '<td><b>' + esc(s.device_name || 'A till') + '</b>'
        + (s.legacy ? ' <span class="small muted" title="Signed in before licences were counted">(earlier sign-in)</span>' : '')
        + '</td>'
        + '<td class="small muted">' + esc(s.signed_in_by || '—') + '</td>'
        + '<td class="small muted">' + ago(s.signed_in_at) + '</td>'
        + '<td class="small muted">' + ago(s.last_seen_at) + '</td>'
        + '<td class="right"><button class="btn small danger-ghost" data-seat-release="'
        + esc(s.id) + '" data-seat-name="' + esc(s.device_name || 'this till') + '">Sign out</button></td>'
        + '</tr>').join('')
      + '</tbody></table>'
    : '<p class="muted small">No tills are signed in.</p>');
}

async function loadDeviceLog() {
  let rows = [];
  try {
    rows = await api('/devices/log?limit=100');
  } catch (e) {
    return;
  }
  $('devices-log').innerHTML = rows.length
    ? '<table class="table"><thead><tr><th>When</th><th>Machine</th>'
      + '<th>What</th><th>Who</th></tr></thead><tbody>'
      + rows.map((r) => '<tr>'
        + '<td class="small muted">' + new Date(r.at).toLocaleString('en-GB') + '</td>'
        + '<td>' + esc(r.device_name || r.device_id) + '</td>'
        + '<td>' + esc(r.event) + '</td>'
        + '<td class="small muted">' + esc(r.actor || '—') + '</td>'
        + '</tr>').join('')
      + '</tbody></table>'
    : '<p class="muted small">Nothing recorded yet.</p>';
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'devices-refresh') return loadDevices();

  const seat = e.target.dataset && e.target.dataset.seatRelease;
  if (seat) {
    const name = e.target.dataset.seatName || 'this till';
    if (!await confirmDialog(
      `Sign ${name} out?

`
      + 'Its till licence is freed straight away. The till asks to be signed in '
      + 'again the next time it calls in; a sale already on its screen is not lost.'
    )) return;
    try {
      await api('/devices/seats/' + encodeURIComponent(seat) + '/release', { method: 'POST' });
      toast('Signed out. Its licence is free.');
    } catch (err) {
      toast(err.message, 'error');
    }
    return loadDevices();
  }

  const forget = e.target.dataset && e.target.dataset.deviceForget;
  if (forget) {
    if (!await confirmDialog(
      'Forget this machine?\n\n'
      + 'It disappears from this list. If it is still running it will register '
      + 'again the next time it starts — this is for a screen that has been '
      + 'taken off the wall, not a way to stop one reporting.\n\n'
      + 'What it did stays in the log below.'
    )) return;
    await api('/devices/' + encodeURIComponent(forget), { method: 'DELETE' });
    loadDevices();
  }
});

// ---- Activity Log ---------------------------------------------------------
//
// Every tap, screen and change from every app, for fault finding. The rows come
// from /api/activity (src/activity.js), already scoped to this venue; the
// Vesopa admin also gets a venue picker. Nothing secret is in them: the server
// redacts passwords, PINs, tokens and card numbers before they are stored.

let activityRows = [];
let activityFacetsFor = null;
let activityFacets = null;
let activityRange = 'all';
let activityLiveTimer = null;
let activitySummarySeq = 0;

const ACTIVITY_APPS = {
  epos: 'Till', kitchen: 'Kitchen', display: 'Display', express: 'Kiosk',
  loyalty: 'Loyalty app', backoffice: 'Back office', server: 'Server',
};

/** What each kind of line is called on screen, and the colour it wears. */
const ACTIVITY_ACTIONS = {
  tap: { label: 'Tap', tone: 'blue' },
  screen: { label: 'Screen', tone: 'grey' },
  change: { label: 'Change', tone: 'lime' },
  request: { label: 'Request', tone: 'grey' },
  signin: { label: 'Sign-in', tone: 'violet' },
  signout: { label: 'Sign-out', tone: 'violet' },
  error: { label: 'Error', tone: 'red' },
  start: { label: 'App start', tone: 'amber' },
};

const ACTIVITY_DAYS = { 1: 'Sun', 2: 'Mon', 3: 'Tue', 4: 'Wed', 5: 'Thu', 6: 'Fri', 7: 'Sat' };
const ACTIVITY_VIEWS_KEY = 'vesopa.activity.views';

/**
 * Every filter on the page: the field, the query parameter it becomes, and
 * the name it goes by on the chip that shows it is on. One list drives the
 * query, the count on the Filters button, the chips and the saved sets, so a
 * new filter is one line here and one field in index.html.
 */
const ACTIVITY_FIELDS = [
  { id: 'activity-office', param: 'office', label: 'Venue' },
  { id: 'activity-app', param: 'app', label: 'App' },
  { id: 'activity-version', param: 'app_version', label: 'Version' },
  { id: 'activity-device', param: 'device_id', label: 'Device' },
  { id: 'activity-actor', param: 'actor', label: 'Person' },
  { id: 'activity-actor-type', param: 'actor_type', label: 'Kind of person' },
  { id: 'activity-customer', param: 'customer_id', label: 'Customer' },
  { id: 'activity-ip', param: 'ip', label: 'IP' },
  { id: 'activity-action', param: 'action', label: 'Kind' },
  { id: 'activity-target', param: 'target', label: 'Button or page' },
  { id: 'activity-q', param: 'q', label: 'Search' },
  { id: 'activity-result', param: 'result', label: 'Result' },
  { id: 'activity-status', param: 'status', label: 'Status' },
  { id: 'activity-slow', param: 'min_ms', label: 'Slower than' },
  { id: 'activity-method', param: 'method', label: 'Method' },
  { id: 'activity-from', param: 'from', label: 'From', time: true },
  { id: 'activity-to', param: 'to', label: 'To', time: true },
  { id: 'activity-hour-from', param: 'hour_from', label: 'From', hour: true },
  { id: 'activity-hour-to', param: 'hour_to', label: 'Until', hour: true },
  { id: 'activity-session', param: 'session_id', label: 'Session' },
];

/** A datetime-local value as an ISO instant, so the server reads the
 *  manager's clock rather than its own time zone. A bare date is passed as it
 *  is: the server reads "To 2026-10-01" as the whole of that day. */
function activityInstant(v) {
  if (!v) return '';
  if (/^\d{4}-\d{2}-\d{2}$/.test(v)) return v;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? '' : d.toISOString();
}

const activityValue = (id) => ($(id) ? String($(id).value).trim() : '');

/** The toggles pressed in a group: the kinds hidden, the weekdays picked. */
function activityToggled(groupId, key) {
  return [...document.querySelectorAll(`#${groupId} .act-toggle[aria-pressed="true"]`)].map((b) => b.dataset[key]);
}

function activitySetToggles(groupId, key, values) {
  document.querySelectorAll(`#${groupId} .act-toggle`).forEach((b) => {
    b.setAttribute('aria-pressed', String(values.includes(b.dataset[key])));
  });
}

function activityQuery(extra = {}) {
  const params = new URLSearchParams();
  const put = (k, val) => { if (val !== '' && val !== null && val !== undefined) params.set(k, val); };
  for (const f of ACTIVITY_FIELDS) {
    const v = activityValue(f.id);
    put(f.param, f.time ? activityInstant(v) : v);
  }
  put('not_action', activityToggled('activity-hide', 'hide').join(','));
  const days = activityToggled('activity-days', 'day');
  if (days.length && days.length < 7) params.set('days', days.join(','));
  put('order', activityValue('activity-order'));
  // The manager's clock, for the time-of-day filter and the by-hour chart.
  params.set('tz', String(new Date().getTimezoneOffset()));
  for (const [k, val] of Object.entries(extra)) put(k, String(val));
  return params.toString();
}

/** What a filter's value reads as on its chip: the option's words, not its code. */
function activityShown(f) {
  const el = $(f.id);
  const v = activityValue(f.id);
  if (el && el.tagName === 'SELECT') {
    const opt = el.options[el.selectedIndex];
    return opt ? opt.textContent.trim() : v;
  }
  if (f.time) {
    const d = new Date(v);
    return Number.isNaN(d.getTime()) ? v : d.toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' });
  }
  return v;
}

/** The filters in use: each as a chip that removes it, and a count for the
 *  button that folds the panel away on a phone. */
function activityFilterCount() {
  const chips = [];
  for (const f of ACTIVITY_FIELDS) {
    if (!activityValue(f.id)) continue;
    // A range chip already says "Today"; the dates it filled in are not news.
    if (f.time && activityRange !== 'custom') continue;
    chips.push({ clear: f.id, text: `${f.label}: ${activityShown(f)}` });
  }
  if (activityRange !== 'all' && activityRange !== 'custom') {
    const chip = document.querySelector(`#activity-ranges .act-chip[data-range="${activityRange}"]`);
    chips.unshift({ clear: 'range', text: chip ? chip.textContent.trim() : activityRange });
  }
  const hidden = activityToggled('activity-hide', 'hide');
  if (hidden.length) {
    chips.push({ clear: 'hide', text: 'Hiding: ' + hidden.map((a) => (ACTIVITY_ACTIONS[a] || { label: a }).label).join(', ') });
  }
  const days = activityToggled('activity-days', 'day');
  if (days.length && days.length < 7) {
    chips.push({ clear: 'days', text: 'Days: ' + days.map((d) => ACTIVITY_DAYS[d]).join(', ') });
  }
  if (activityValue('activity-order')) chips.push({ clear: 'activity-order', text: 'Oldest first' });
  const badge = $('activity-filter-count');
  if (badge) { badge.textContent = String(chips.length); badge.hidden = !chips.length; }
  const box = $('activity-active');
  if (box) {
    box.innerHTML = chips.length
      ? chips.map((c) => `<button type="button" class="act-active-chip" data-clear="${esc(c.clear)}" title="Remove this filter">`
        + `${esc(c.text)}<span aria-hidden="true">×</span><span class="sr-only"> (remove)</span></button>`).join('')
        + (chips.length > 1 ? '<button type="button" class="act-active-clear" data-clear="all">Clear all</button>' : '')
      : '';
  }
  return chips.length;
}

/** Take one filter off, from its chip. */
function activityClearOne(which) {
  if (which === 'all') return activityClearAll();
  if (which === 'range') {
    activitySetRange('all');
    return;
  }
  if (which === 'hide') return activitySetToggles('activity-hide', 'hide', []);
  if (which === 'days') return activitySetToggles('activity-days', 'day', []);
  if ($(which)) {
    $(which).value = '';
    if (which === 'activity-from' || which === 'activity-to') {
      activityRange = activityValue('activity-from') || activityValue('activity-to') ? 'custom' : 'all';
      activityMarkRange();
    }
    if (which === 'activity-office' || which === 'activity-app') activityFacetsFor = null;
  }
}

function activityClearAll() {
  $('activity-filters').reset();
  activitySetToggles('activity-hide', 'hide', []);
  activitySetToggles('activity-days', 'day', []);
  activityFacetsFor = null;
  activityRange = 'all';
  activityMarkRange();
  $('activity-views').value = '';
  $('activity-view-delete').hidden = true;
}

/** A datetime-local value for a Date, in the manager's own clock. */
function activityLocal(d) {
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

/** One tap for the windows a fault report is nearly always about. */
function activitySetRange(range) {
  activityRange = range;
  const now = new Date();
  const midnight = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  let from = '';
  let to = '';
  if (range === 'hour') from = activityLocal(new Date(now.getTime() - 3600000));
  else if (range === 'today') from = activityLocal(midnight);
  else if (range === 'yesterday') {
    from = activityLocal(new Date(midnight.getTime() - 86400000));
    to = activityLocal(midnight);
  } else if (range === '7d') from = activityLocal(new Date(midnight.getTime() - 6 * 86400000));
  else if (range === '30d') from = activityLocal(new Date(midnight.getTime() - 29 * 86400000));
  $('activity-from').value = from;
  $('activity-to').value = to;
  activityMarkRange();
}

function activityMarkRange() {
  document.querySelectorAll('#activity-ranges .act-chip').forEach((b) => {
    b.classList.toggle('on', b.dataset.range === activityRange);
  });
}

/** Fill a select's options, keeping what was chosen even if it is not in the list. */
function activityFill(id, first, options) {
  const sel = $(id);
  if (!sel) return;
  const keep = sel.value;
  sel.innerHTML = `<option value="">${esc(first)}</option>`
    + options.map((o) => `<option value="${esc(o.value)}">${esc(o.text)}</option>`).join('');
  if (keep && !options.some((o) => o.value === keep)) sel.add(new Option(keep, keep));
  sel.value = keep;
}

/** The hour pickers: 00:00 to 23:00, filled once. */
function activityFillHours() {
  for (const id of ['activity-hour-from', 'activity-hour-to']) {
    const sel = $(id);
    if (!sel || sel.options.length > 1) continue;
    for (let h = 0; h < 24; h += 1) {
      const label = id === 'activity-hour-to' ? `${String(h).padStart(2, '0')}:59` : `${String(h).padStart(2, '0')}:00`;
      sel.add(new Option(label, String(h)));
    }
  }
}

/** The versions picker follows the app picked: Till versions for the till. */
function activityFillVersions() {
  if (!activityFacets) return;
  const app = activityValue('activity-app');
  const versions = (activityFacets.versions || []).filter((v) => !app || v.app === app);
  activityFill('activity-version', 'Every version', versions.map((v) => ({
    value: v.version, text: app ? v.version : `${v.version} (${ACTIVITY_APPS[v.app] || v.app})`,
  })).filter((o, i, all) => all.findIndex((x) => x.value === o.value) === i));
}

async function loadActivityFacets() {
  activityFillHours();
  const office = $('activity-office') ? $('activity-office').value : '';
  if (activityFacetsFor === office) return activityFillVersions();
  activityFacetsFor = office;
  let facets;
  try {
    facets = await api('/activity/facets' + (office ? '?office=' + encodeURIComponent(office) : ''));
  } catch (e) {
    return;
  }
  activityFacets = facets;
  const officeSel = $('activity-office');
  if (facets.offices && facets.offices.length && officeSel.options.length <= 1) {
    $('activity-office-wrap').hidden = false;
    officeSel.innerHTML = '<option value="">Every venue</option>'
      + facets.offices.map((o) => `<option value="${esc(o)}">${esc(o)}</option>`).join('');
    officeSel.value = office;
  }
  activityFill('activity-device', 'Every device', (facets.devices || []).map((d) => ({
    value: d.device_id, text: `${d.device_name || d.device_id} (${ACTIVITY_APPS[d.app] || d.app || ''})`,
  })));
  activityFillVersions();
  // Kinds the apps send that this page has no name for yet still get an option.
  const actionSel = $('activity-action');
  for (const a of facets.actions || []) {
    if (a.action && ![...actionSel.options].some((o) => o.value === a.action)) actionSel.add(new Option(a.action, a.action));
  }
  $('activity-actors').innerHTML = (facets.actors || [])
    .map((a) => `<option value="${esc(a.actor)}">${esc(a.actorType || '')}</option>`).join('');
  $('activity-targets').innerHTML = (facets.targets || []).map((t) => `<option value="${esc(t)}"></option>`).join('');
}

function activityDetail(text) {
  if (!text) return '';
  try {
    const parsed = JSON.parse(text);
    // A short one reads best on one line: {"view": "kitchen"}.
    const flat = JSON.stringify(parsed);
    return flat.length <= 80 ? flat.replace(/":/g, '": ').replace(/,"/g, ', "') : JSON.stringify(parsed, null, 1);
  } catch {
    return text;
  }
}

/** "3 min ago", for the title of a time that is shown as a clock. */
function activityAgo(at) {
  const s = Math.round((Date.now() - new Date(at).getTime()) / 1000);
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return `${Math.floor(s / 86400)} days ago`;
}

/** The heading a day's lines sit under. */
function activityDay(at) {
  const d = new Date(at);
  const today = new Date();
  const start = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  const diff = Math.round((start(today) - start(d)) / 86400000);
  if (diff === 0) return 'Today';
  if (diff === 1) return 'Yesterday';
  return d.toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', year: diff > 300 ? 'numeric' : undefined });
}

/** A value that filters the list when pressed: a person, a device, an app. */
function activityPick(field, value, text) {
  if (!value) return esc(text || '—');
  return `<button type="button" class="act-pick" data-field="${esc(field)}" data-value="${esc(value)}"`
    + ` title="Show only this">${esc(text || value)}</button>`;
}

function activityLine(r, showVenue, fresh) {
  const problem = r.action === 'error' || (r.status && r.status >= 400);
  const kind = ACTIVITY_ACTIONS[r.action] || { label: r.action || '—', tone: 'grey' };
  const when = new Date(r.at);
  const detail = activityDetail(r.detail);
  const status = r.status
    ? `<span class="act-status${r.status >= 400 ? ' bad' : ''}">${activityPick('activity-status', String(r.status), String(r.status))}${r.ms != null ? ' · ' + esc(r.ms) + ' ms' : ''}</span>`
    : '';
  const meta = [
    activityPick('activity-app', r.app, ACTIVITY_APPS[r.app] || r.app)
      + (r.app_version ? ' ' + activityPick('activity-version', r.app_version, r.app_version) : ''),
    r.device_name || r.device_id ? activityPick('activity-device', r.device_id, r.device_name || r.device_id) : '',
    r.actor ? activityPick('activity-actor', r.actor, r.actor) : '',
    r.customer_id ? 'Customer ' + activityPick('activity-customer', r.customer_id, r.customer_id) : '',
    showVenue && r.office ? activityPick('activity-office', r.office, r.office) : '',
    r.session_id ? activityPick('activity-session', r.session_id, 'Same session') : '',
    r.ip ? `IP ${activityPick('activity-ip', r.ip, r.ip)}` : '',
  ].filter(Boolean).map((m) => `<span class="act-meta-item">${m}</span>`).join('');
  return `<li class="act-line${problem ? ' is-problem' : ''}${fresh ? ' is-new' : ''}">`
    + `<time class="act-time" datetime="${esc(when.toISOString())}" title="${esc(when.toLocaleString('en-GB'))} · ${esc(activityAgo(r.at))}">`
    + esc(when.toLocaleTimeString('en-GB')) + '</time>'
    + `<span class="act-kind tone-${kind.tone}">${esc(kind.label)}</span>`
    + '<div class="act-body">'
    + `<div class="act-what">${r.method ? `<span class="act-method">${esc(r.method)}</span> ` : ''}`
    + `${r.target ? activityPick('activity-target', r.target, r.target) : '—'} ${status}</div>`
    + `<div class="act-meta">${meta}</div>`
    + (detail
      ? (detail.length > 120
        ? `<details class="act-detail"><summary>${esc(detail.slice(0, 90))}…</summary><pre>${esc(detail)}</pre></details>`
        : `<pre class="act-detail-short">${esc(detail)}</pre>`)
      : '')
    + '</div></li>';
}

function renderActivity(freshIds = new Set()) {
  const rows = activityRows;
  const showVenue = !$('activity-office-wrap').hidden && !$('activity-office').value;
  if (!rows.length) {
    $('activity-list').innerHTML = activityFilterCount()
      ? '<div class="act-empty"><b>Nothing matches these filters.</b>'
        + '<span class="muted small">Widen the time range or remove a filter above.</span></div>'
      : '<div class="act-empty"><b>Nothing recorded yet.</b>'
        + '<span class="muted small">Taps, screens and changes appear here as the tills and this back office are used.</span></div>';
    return;
  }
  let html = '';
  let day = null;
  for (const r of rows) {
    const d = activityDay(r.at);
    if (d !== day) {
      if (day !== null) html += '</ol>';
      html += `<h4 class="act-day">${esc(d)}</h4><ol class="act-lines">`;
      day = d;
    }
    html += activityLine(r, showVenue, freshIds.has(r.id));
  }
  $('activity-list').innerHTML = html + '</ol>';
}

/** The counts strip: how much, how much went wrong, who, and when in the day. */
async function loadActivitySummary() {
  const box = $('activity-summary');
  if (!box) return;
  const seq = ++activitySummarySeq;
  let s;
  try {
    s = await api('/activity/summary?' + activityQuery());
  } catch {
    if (seq === activitySummarySeq) box.innerHTML = '';
    return;
  }
  if (seq !== activitySummarySeq) return;
  const n = (v) => Number(v || 0).toLocaleString('en-GB');
  const peak = Math.max(1, ...s.byHour);
  const busiest = s.total ? s.byHour.indexOf(Math.max(...s.byHour)) : -1;
  const hh = (h) => String(h).padStart(2, '0');
  const pickedFrom = activityValue('activity-hour-from');
  const pickedTo = activityValue('activity-hour-to');
  const bars = s.byHour.map((v, h) => {
    const on = pickedFrom === String(h) && pickedTo === String(h);
    return `<button type="button" class="act-hour${h === busiest ? ' peak' : ''}${on ? ' on' : ''}" data-hour="${h}" style="--h:${Math.round((v / peak) * 100)}%"`
      + ` title="${hh(h)}:00 · ${n(v)}. Press to show only this hour" aria-label="${hh(h)}:00, ${n(v)}"></button>`;
  }).join('');
  const chosen = $('activity-action').value;
  const actions = (s.byAction || []).map((a) => {
    const kind = ACTIVITY_ACTIONS[a.action] || { label: a.action, tone: 'grey' };
    return `<button type="button" class="act-count tone-${kind.tone}${chosen === a.action ? ' on' : ''}" data-action="${esc(a.action)}"`
      + ` aria-pressed="${chosen === a.action}">${esc(kind.label)} <b>${n(a.n)}</b></button>`;
  }).join('');
  const chosenApp = $('activity-app').value;
  const apps = (s.byApp || []).length > 1 || chosenApp
    ? (s.byApp || []).map((a) => `<button type="button" class="act-count tone-grey${chosenApp === a.app ? ' on' : ''}" data-app="${esc(a.app || '')}"`
      + ` aria-pressed="${chosenApp === a.app}">${esc(ACTIVITY_APPS[a.app] || a.app || '—')} <b>${n(a.n)}</b></button>`).join('')
    : '';
  const problemsOn = $('activity-result').value === 'problems';
  box.innerHTML = '<div class="act-tiles">'
    + `<div class="act-tile"><span>Events</span><b>${n(s.total)}</b></div>`
    + `<button type="button" class="act-tile act-tile-problems${s.problems ? ' bad' : ''}${problemsOn ? ' on' : ''}" id="activity-problems-tile" aria-pressed="${problemsOn}" title="Show only problems"><span>Problems</span><b>${n(s.problems)}</b></button>`
    + `<div class="act-tile"><span>People</span><b>${n(s.people)}</b></div>`
    + `<div class="act-tile"><span>Devices</span><b>${n(s.devices)}</b></div>`
    + '<div class="act-tile act-tile-hours"><span>By hour'
    + (busiest >= 0 ? ` · busiest ${hh(busiest)}:00` : '')
    + `</span><div class="act-hours" role="group" aria-label="Show one hour">${bars}</div>`
    + '<div class="act-hours-axis" aria-hidden="true"><span>00</span><span>06</span><span>12</span><span>18</span><span>23</span></div></div>'
    + '</div>'
    + (actions ? `<div class="act-counts" role="group" aria-label="Filter by kind">${actions}</div>` : '')
    + (apps ? `<div class="act-counts" role="group" aria-label="Filter by app">${apps}</div>` : '');
}

const activityAscending = () => activityValue('activity-order') === 'asc';

async function loadActivity({ more = false } = {}) {
  await loadActivityFacets();
  activityFilterCount();
  const last = activityRows[activityRows.length - 1];
  const extra = more && last ? (activityAscending() ? { after_id: last.id } : { before_id: last.id }) : {};
  if (!more) loadActivitySummary();
  let data;
  try {
    data = await api('/activity?' + activityQuery(extra));
  } catch (e) {
    $('activity-list').innerHTML = `<p class="muted small">${esc(e.message)}</p>`;
    return;
  }
  activityRows = more ? activityRows.concat(data.rows) : data.rows;
  $('activity-more').hidden = !data.more;
  $('activity-more').textContent = activityAscending() ? 'Show newer' : 'Show older';
  renderActivity();
}

/** Live: fetch only what arrived since the newest line, and put it where the
 *  newest lines go (the top, or the bottom when reading oldest first). */
async function activityTick() {
  const view = $('view-activity_log');
  if (!view || view.hidden || document.hidden) return;
  const asc = activityAscending();
  // Oldest first with older pages still to load: the new lines belong after
  // those, so they arrive when "Show newer" reaches them.
  if (asc && !$('activity-more').hidden) return;
  const newest = activityRows.length ? Math.max(...activityRows.map((r) => r.id)) : 0;
  let data;
  try {
    data = await api('/activity?' + activityQuery(newest ? { after_id: newest } : {}));
  } catch {
    return;
  }
  if (!data.rows.length) return;
  // The server sends them in the order the list is in.
  activityRows = asc ? activityRows.concat(data.rows) : data.rows.concat(activityRows);
  renderActivity(new Set(data.rows.map((r) => r.id)));
  loadActivitySummary();
}

function activitySetLive(on) {
  clearInterval(activityLiveTimer);
  activityLiveTimer = on ? setInterval(activityTick, 10000) : null;
  const button = $('activity-live');
  if (button) {
    button.classList.toggle('on', on);
    button.setAttribute('aria-pressed', String(on));
  }
  if (on) activityTick();
}

function activitySetFiltersOpen(open) {
  const card = $('activity-filters-card');
  const button = $('activity-filters-toggle');
  if (card) card.classList.toggle('open', open);
  if (button) button.setAttribute('aria-expanded', String(open));
}

// ---- Saved filter sets -------------------------------------------------------
//
// Kept in this browser. A relative range ("Today") is saved as the range, so a
// set opened tomorrow still means today.

function activityViews() {
  try {
    const v = JSON.parse(localStorage.getItem(ACTIVITY_VIEWS_KEY) || '{}');
    return v && typeof v === 'object' ? v : {};
  } catch {
    return {};
  }
}

function activityRenderViews(selected = '') {
  const views = activityViews();
  const names = Object.keys(views).sort((a, b) => a.localeCompare(b));
  activityFill('activity-views', names.length ? 'Choose a saved set' : 'None saved yet', names.map((n) => ({ value: n, text: n })));
  $('activity-views').value = names.includes(selected) ? selected : '';
  $('activity-view-delete').hidden = !$('activity-views').value;
}

function activitySnapshot() {
  const fields = {};
  for (const f of ACTIVITY_FIELDS) {
    if (f.time && activityRange !== 'custom') continue;
    const v = activityValue(f.id);
    if (v) fields[f.id] = v;
  }
  if (activityValue('activity-order')) fields['activity-order'] = activityValue('activity-order');
  return {
    range: activityRange,
    fields,
    hide: activityToggled('activity-hide', 'hide'),
    days: activityToggled('activity-days', 'day'),
  };
}

function activityApplyView(view) {
  activityClearAll();
  for (const [id, v] of Object.entries(view.fields || {})) {
    const el = $(id);
    if (!el) continue;
    if (el.tagName === 'SELECT' && ![...el.options].some((o) => o.value === v)) el.add(new Option(v, v));
    el.value = v;
  }
  activitySetToggles('activity-hide', 'hide', view.hide || []);
  activitySetToggles('activity-days', 'day', view.days || []);
  if (view.range && view.range !== 'custom') activitySetRange(view.range);
  else { activityRange = view.range || 'all'; activityMarkRange(); }
  activityFacetsFor = null;
}

{
  let timer = null;
  const refilter = () => {
    clearTimeout(timer);
    timer = setTimeout(() => loadActivity(), 250);
  };
  document.addEventListener('input', (e) => {
    if (!e.target.closest || !e.target.closest('#activity-filters')) return;
    if (e.target.id === 'activity-views') return;
    if (e.target.id === 'activity-office') activityFacetsFor = null;
    if (e.target.id === 'activity-app') { $('activity-version').value = ''; activityFillVersions(); }
    // Typing a date by hand is a range of its own, not one of the chips.
    if (e.target.id === 'activity-from' || e.target.id === 'activity-to') {
      activityRange = $('activity-from').value || $('activity-to').value ? 'custom' : 'all';
      activityMarkRange();
    }
    refilter();
  });
  document.addEventListener('change', (e) => {
    if (e.target.id !== 'activity-views') return;
    const name = e.target.value;
    $('activity-view-delete').hidden = !name;
    if (!name) return;
    const view = activityViews()[name];
    if (!view) return;
    activityApplyView(view);
    $('activity-views').value = name;
    $('activity-view-delete').hidden = false;
    loadActivity();
  });
  document.addEventListener('submit', (e) => {
    if (e.target.id === 'activity-filters') { e.preventDefault(); loadActivity(); }
  });
  document.addEventListener('click', async (e) => {
    if (!e.target.closest) return;
    const chip = e.target.closest('#activity-ranges .act-chip');
    if (chip) { activitySetRange(chip.dataset.range); return loadActivity(); }
    const toggle = e.target.closest('#activity-filters .act-toggle');
    if (toggle) {
      toggle.setAttribute('aria-pressed', String(toggle.getAttribute('aria-pressed') !== 'true'));
      return refilter();
    }
    const off = e.target.closest('#activity-active [data-clear]');
    if (off) { activityClearOne(off.dataset.clear); return loadActivity(); }
    const pick = e.target.closest('.act-pick');
    if (pick && $(pick.dataset.field)) {
      const field = $(pick.dataset.field);
      // A device or venue that is not in the dropdown yet gets an option, so
      // the filter shows what it is filtering by.
      if (field.tagName === 'SELECT' && ![...field.options].some((o) => o.value === pick.dataset.value)) {
        field.add(new Option(pick.textContent, pick.dataset.value));
      }
      field.value = pick.dataset.value;
      if (pick.dataset.field === 'activity-office') activityFacetsFor = null;
      return loadActivity();
    }
    const hour = e.target.closest('.act-hour[data-hour]');
    if (hour) {
      const h = hour.dataset.hour;
      const same = activityValue('activity-hour-from') === h && activityValue('activity-hour-to') === h;
      $('activity-hour-from').value = same ? '' : h;
      $('activity-hour-to').value = same ? '' : h;
      return loadActivity();
    }
    const count = e.target.closest('.act-count');
    if (count && count.dataset.action !== undefined) {
      const sel = $('activity-action');
      sel.value = sel.value === count.dataset.action ? '' : count.dataset.action;
      return loadActivity();
    }
    if (count && count.dataset.app !== undefined) {
      const sel = $('activity-app');
      sel.value = sel.value === count.dataset.app ? '' : count.dataset.app;
      $('activity-version').value = '';
      return loadActivity();
    }
    if (e.target.closest('#activity-problems-tile')) {
      const sel = $('activity-result');
      sel.value = sel.value === 'problems' ? '' : 'problems';
      return loadActivity();
    }
    if (e.target.closest('#activity-filters-toggle')) {
      const open = !$('activity-filters-card').classList.contains('open');
      activitySetFiltersOpen(open);
      try { localStorage.setItem('vesopa.activity.filtersOpen', open ? '1' : '0'); } catch { /* not kept */ }
      return;
    }
    if (e.target.id === 'activity-clear') { activityClearAll(); return loadActivity(); }
    if (e.target.id === 'activity-view-save') {
      const current = $('activity-views').value;
      const name = ((await textDialog('A name for these filters', {
        title: 'Save filters', value: current || '', placeholder: 'e.g. Late problems', confirmLabel: 'Save', maxLength: 60,
      })) || '').slice(0, 60);
      if (!name) return;
      const views = activityViews();
      views[name] = activitySnapshot();
      try {
        localStorage.setItem(ACTIVITY_VIEWS_KEY, JSON.stringify(views));
      } catch {
        return toast('This browser would not save them', 'error');
      }
      activityRenderViews(name);
      return toast(`Saved "${name}"`);
    }
    if (e.target.id === 'activity-view-delete') {
      const name = $('activity-views').value;
      if (!name) return;
      const views = activityViews();
      delete views[name];
      try { localStorage.setItem(ACTIVITY_VIEWS_KEY, JSON.stringify(views)); } catch { /* nothing to undo */ }
      activityRenderViews();
      return;
    }
    if (e.target.closest('#activity-live')) return activitySetLive(!activityLiveTimer);
    if (e.target.id === 'activity-refresh') return loadActivity();
    if (e.target.id === 'activity-more') return loadActivity({ more: true });
    if (e.target.id === 'activity-csv') {
      // Fetched rather than linked: the session token is a header, not a cookie.
      try {
        const res = await fetch('/api/activity.csv?' + activityQuery(), {
          headers: token ? { Authorization: `Bearer ${token}` } : {},
        });
        if (!res.ok) throw new Error(res.statusText);
        const url = URL.createObjectURL(await res.blob());
        const a = document.createElement('a');
        a.href = url;
        a.download = `activity-${new Date().toISOString().slice(0, 10)}.csv`;
        a.click();
        setTimeout(() => URL.revokeObjectURL(url), 5000);
      } catch (err) {
        toast(err.message, 'error');
      }
    }
  });
  activityRenderViews();
  // The panel is open on a wide screen the first time, and as it was left after that.
  let open = null;
  try { open = localStorage.getItem('vesopa.activity.filtersOpen'); } catch { /* not kept */ }
  activitySetFiltersOpen(open === null ? window.innerWidth > 760 : open === '1');
}

// ---- Back office's own activity --------------------------------------------
//
// The server already writes a line for every change made here. These add the
// pages opened and the buttons pressed, so "what did they click before it went
// wrong" has an answer. Batched and sent every few seconds; a failure is dropped.

const boActivity = [];
let boActivityTimer = null;

function boTrack(action, target, detail) {
  if (!token) return;
  boActivity.push({ at: new Date().toISOString(), action, target: String(target || '').slice(0, 200), detail });
  if (boActivity.length > 200) boActivity.splice(0, boActivity.length - 200);
  if (!boActivityTimer) boActivityTimer = setTimeout(boFlush, 5000);
}

function boFlush(useBeacon = false) {
  clearTimeout(boActivityTimer);
  boActivityTimer = null;
  if (!token || !boActivity.length) return;
  const events = boActivity.splice(0, boActivity.length);
  const body = JSON.stringify({ app: 'backoffice', events });
  fetch('/activity/v1/events', {
    method: 'POST',
    keepalive: useBeacon,
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
    body,
  }).catch(() => {});
}

document.addEventListener('click', (e) => {
  const el = e.target.closest && e.target.closest('button, a, [role="button"], .nav, summary');
  if (!el) return;
  const label = (el.getAttribute('aria-label') || el.textContent || el.title || '').replace(/\s+/g, ' ').trim().slice(0, 80);
  if (!label) return;
  boTrack('tap', label, { view: currentView, id: el.id || undefined });
}, true);

document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'hidden') boFlush(true);
});

// ---- Tender & gratuity ----------------------------------------------------

let tenderState = null;

async function loadTender() {
  tenderState = await api('/tender-settings');
  document.querySelectorAll('[data-tender]').forEach((el) => {
    const v = tenderState[el.dataset.tender];
    if (el.type === 'checkbox') el.checked = !!Number(v);
    else el.value = v ?? '';
  });
  renderTenderPreview();
  await loadDenominations();
}

// ---- Card payments (Dojo) -------------------------------------------------
//
// The venue's Dojo connection for every till, and the card log the tills
// report to. Saving is a check first: the server calls Dojo with the key and
// refuses a wrong one ("API key is incorrect") or a card machine that is not
// connected, exactly as the till's own Save does. Dojo accreditation, Oct 2026.

let dojoState = null;

function dojoKeyState(s) {
  const env = s.environment === 'live'
    ? '<span class="pill amber">live</span>'
    : '<span class="pill on">sandbox</span>';
  if (s.key_source === 'venue' && s.platform === 'connect') {
    return 'Paymentsense Connect account <code>' + esc((s.base_url || '').replace(/^https:\/\//, '')) + '</code>, key ending <code>' + esc(s.key_hint || '') + '</code> ' + env;
  }
  return s.key_source === 'venue'
    ? 'Your Dojo key ending <code>' + esc(s.key_hint || '') + '</code> ' + env
    : 'Using the <b>public Dojo sandbox key</b> ' + env + ': test money only, nothing is charged.';
}

function dojoTerminalOptions(list, chosen) {
  const sel = $('dojo-terminal');
  const keep = chosen ?? sel.value;
  const rows = ['<option value="">None: each till chooses its own</option>'];
  for (const t of list || []) {
    rows.push('<option value="' + esc(t.id) + '">' + esc((t.tid || t.id) + ' (' + t.status + ')') + '</option>');
  }
  if (keep && !(list || []).some((t) => t.id === keep)) {
    rows.push('<option value="' + esc(keep) + '">' + esc(keep) + '</option>');
  }
  sel.innerHTML = rows.join('');
  sel.value = keep || '';
}

function dojoSay(text, ok) {
  const el = $('dojo-msg');
  el.textContent = text || '';
  el.style.color = ok ? '#06784f' : '#b42318';
  el.style.fontWeight = '600';
}

/** Pay at Counter | Online checkout on the Card Payments page. */
function dojoTabs(which) {
  for (const tab of ['counter', 'online', 'teya', 'barclays', 'stripe']) {
    const on = tab === which;
    $('dojo-tab-' + tab).hidden = !on;
    $('dojo-tab-' + tab + '-btn').setAttribute('aria-selected', String(on));
    $('dojo-tab-' + tab + '-btn').classList.toggle('primary', on);
  }
  $('dojo-save').hidden = which !== 'counter';
  if (which !== 'teya') teyaStopTimers();
}

/**
 * Stripe tab (2026-11-04): the venue's own connected account beside Dojo,
 * Teya and Barclaycard. Onboarding, payments and payouts are Stripe's
 * embedded components (Connect.js), signed in by an account session the
 * server makes; no Stripe key reaches this page but the publishable one.
 */
let stripeConnect = null;
// Whether Stripe says the venue can take cards: then the page shows the account,
// not the sign-up steps again (owner, 2026-11-07: "asking to provide the accept
// requirement every time").
let stripeReady = false;
async function loadStripe() {
  const say = (t, ok) => { const el = $('stripe-msg'); el.textContent = t || ''; el.style.color = ok ? '#06784f' : '#b42318'; };
  const render = (s) => {
    $('stripe-enabled').checked = s.enabled;
    for (const el of document.querySelectorAll('[data-stripe-use]')) el.checked = Boolean(s.uses[el.dataset.stripeUse]);
    $('stripe-account-btn').hidden = Boolean(s.account);
    $('stripe-login-btn').hidden = !s.account;
    $('stripe-state').innerHTML = !s.configured
      ? '<span class="pill">Not set up on the server</span> Vesopa adds the Stripe keys; nothing here takes payments until then.'
      : !s.account
        ? '<span class="pill">' + esc(s.environment) + '</span> No Stripe account for this venue yet.'
      : s.platform
        ? '<span class="pill">' + esc(s.environment) + '</span> Payments go to Vesopa Software Ltd’s own Stripe account · ' +
          (s.ready ? '<b style="color:#06784f">Ready to take payments</b>' : '<b style="color:#b54708">Stripe has paused it</b>')
        : '<span class="pill">' + esc(s.environment) + '</span> ' + esc(s.account) + ' · ' +
          (s.ready ? '<b style="color:#06784f">Ready to take payments</b>'
            : '<b style="color:#b54708">Finish setting up below</b>' + (s.requirements_due ? ' · ' + s.requirements_due + ' things to provide' : ''));
    $('stripe-login-btn').textContent = s.platform ? 'Open Stripe dashboard' : $('stripe-login-btn').textContent;
    if (s.account && s.publishable_key && !s.platform) mountStripe(s.publishable_key, s.ready).catch((e) => say(e.message, false));
  };
  let s;
  // The saved state first, at once; Stripe's own check follows and replaces it.
  $('stripe-state').innerHTML = '<span class="stripe-spin" style="display:inline-block;vertical-align:middle;width:14px;height:14px;border-width:2px"></span> Checking with Stripe…';
  try { render(await api('/stripe-settings')); } catch (_) { /* the full check below says why */ }
  try { s = await api('/stripe-settings?refresh=1'); } catch (e) { say(e.message, false); return; }
  render(s);
  const put = async (body) => {
    try { render(await api('/stripe-settings', { method: 'PUT', body: JSON.stringify(body) })); say('Saved.', true); } catch (e) { say(e.message, false); }
  };
  $('stripe-enabled').onchange = (e) => put({ enabled: e.target.checked });
  for (const el of document.querySelectorAll('[data-stripe-use]')) {
    el.onchange = () => put({ uses: { [el.dataset.stripeUse]: el.checked } });
  }
  $('stripe-account-btn').onclick = async () => {
    try { render(await api('/stripe/account', { method: 'POST' })); say('Account made. Fill in the venue\'s details below.', true); } catch (e) { say(e.message, false); }
  };
  $('stripe-refresh-btn').onclick = async () => {
    try { render(await api('/stripe-settings?refresh=1')); say('Up to date.', true); } catch (e) { say(e.message, false); }
  };
  $('stripe-login-btn').onclick = async () => {
    try { const r = await api('/stripe/login-link', { method: 'POST' }); window.open(r.url, '_blank', 'noopener'); } catch (e) { say(e.message, false); }
  };
}

/** Connect.js from Stripe, then the embedded components into the tab. */
async function mountStripe(publishableKey, ready = false) {
  if (stripeConnect) return;
  stripeReady = ready;
  const card = $('stripe-embedded-card');
  const loading = $('stripe-loading');
  const showError = (text) => {
    loading.hidden = true;
    $('stripe-error-text').textContent = text;
    $('stripe-error').hidden = false;
  };
  card.hidden = false;
  loading.hidden = false;
  $('stripe-error').hidden = true;
  $('stripe-retry-btn').onclick = () => {
    stripeConnect = null;
    for (const id of ['stripe-banner', 'stripe-onboarding', 'stripe-payments', 'stripe-payouts']) $(id).innerHTML = '';
    mountStripe(publishableKey, stripeReady).catch((e) => showError(e.message));
  };
  // Grey placeholders where the panels will be, so the page does not jump.
  for (const id of ['stripe-onboarding', 'stripe-payments']) $(id).innerHTML = '<div class="stripe-skeleton"></div>';
  try {
    await mountStripeInner(publishableKey, loading, showError);
  } catch (e) {
    stripeConnect = null;
    showError(e.message || 'Stripe could not be loaded.');
    throw e;
  }
}

async function mountStripeInner(publishableKey, loading, showError) {
  await new Promise((resolve, reject) => {
    if (window.StripeConnect) return resolve();
    const tag = document.createElement('script');
    tag.src = 'https://connect-js.stripe.com/v1.0/connect.js';
    tag.async = true;
    tag.onload = () => resolve();
    tag.onerror = () => reject(new Error('Stripe could not be loaded.'));
    document.head.appendChild(tag);
  });
  const ready = () => (window.StripeConnect && window.StripeConnect.init ? Promise.resolve()
    : new Promise((r) => { window.StripeConnect = window.StripeConnect || {}; window.StripeConnect.onLoad = r; }));
  await ready();
  stripeConnect = window.StripeConnect.init({
    publishableKey,
    fetchClientSecret: async () => (await api('/stripe/account-session', { method: 'POST' })).client_secret,
    appearance: { variables: { colorPrimary: '#5E7A0E', fontFamily: 'inherit' } },
  });
  // Each panel says when it has drawn, and why when it cannot: an error was
  // otherwise only in the browser's console and the tab simply stayed empty.
  let waiting = 0;
  const done = () => { waiting -= 1; if (waiting <= 0) loading.hidden = true; };
  const put = (id, name) => {
    const box = $(id);
    const panel = stripeConnect.create(name);
    waiting += 1;
    if (panel.setOnLoaderStart) panel.setOnLoaderStart(done);
    if (panel.setOnLoadError) {
      panel.setOnLoadError((e) => {
        done();
        const why = (e && e.error && e.error.message) || 'this part of Stripe did not load';
        showError(`Stripe ${name.replace(/-/g, ' ')}: ${why}`);
      });
    }
    box.innerHTML = '';
    box.appendChild(panel);
  };
  put('stripe-banner', 'notification-banner');
  // Sign-up only while something is still owed to Stripe; once the account
  // can take cards, its details instead (the banner still says if Stripe ever
  // asks for more).
  put('stripe-onboarding', stripeReady ? 'account-management' : 'account-onboarding');
  put('stripe-payments', 'payments');
  put('stripe-payouts', 'payouts');
  // Never a spinner for ever: if Stripe has said nothing in 20 seconds, say so.
  setTimeout(() => { if (!loading.hidden) showError('Stripe is taking too long to answer. Check the connection and try again.'); }, 20000);
}

/** Barclaycard Smartpay Fuse tab (2026-10-20): the online menu's card payments. */
async function loadBarclays() {
  const say = (id, t, ok) => { const el = $(id); el.textContent = t || ''; el.style.color = ok ? '#06784f' : '#b42318'; el.style.fontWeight = '600'; };
  let s;
  const render = (v) => {
    s = v;
    const k = v.keys[v.environment];
    const uses = [v.till_enabled ? 'the tills' : null, v.enabled ? 'the online menu' : null].filter(Boolean);
    $('bc-state').innerHTML = (uses.length
      ? 'Now: <b>' + uses.join(' and ') + ' take cards with Barclaycard</b> '
      : 'Now: <b>not in use</b> ')
      + (v.environment === 'live' ? '<span class="pill amber">live</span>' : '<span class="pill on">sandbox</span>')
      + ['sandbox', 'live'].map((e) => v.keys[e]
        ? `<br><span class="small">${e === 'live' ? 'Live' : 'Sandbox'} keys: <code>${esc(v.keys[e].merchant_id)}</code>, key <code>${esc(v.keys[e].key_id_hint)}</code>${v.keys[e].checked_at ? ', test payment ' + esc(new Date(v.keys[e].checked_at).toLocaleString('en-GB')) : ''}</span>`
        : `<br><span class="small muted">No ${e} keys yet.</span>`).join('');
    document.querySelectorAll('input[name="bc-env"]').forEach((r) => { r.checked = r.value === v.environment; });
    const keyEnv = document.querySelector('input[name="bc-key-env"]:checked').value;
    $('bc-merchant').value = v.keys[keyEnv] ? v.keys[keyEnv].merchant_id : '';
    $('bc-key').value = '';
    $('bc-secret').value = '';
    $('bc-test').hidden = !v.keys.sandbox;
    $('bc-keys-remove').hidden = !v.keys[keyEnv];
    void k;
  };
  try { render(await api('/barclaycard')); } catch (e) { say('bc-msg', e.message, false); return; }
  document.querySelectorAll('input[name="bc-key-env"]').forEach((r) => { r.onchange = () => render(s); });
  $('bc-save').onclick = async () => {
    try {
      const env = document.querySelector('input[name="bc-env"]:checked');
      render(await api('/barclaycard', { method: 'PUT', body: JSON.stringify({ environment: env ? env.value : 'sandbox' }) }));
      say('bc-msg', 'Saved.', true);
      loadProviders();
    } catch (e) { say('bc-msg', e.message, false); }
  };
  $('bc-keys-save').onclick = async () => {
    const env = document.querySelector('input[name="bc-key-env"]:checked').value;
    say('bc-keys-msg', 'Checking with Barclaycard…', true);
    try {
      const r = await api('/barclaycard/keys/' + env, { method: 'PUT', body: JSON.stringify({ merchant_id: $('bc-merchant').value.trim(), key_id: $('bc-key').value.trim(), secret: $('bc-secret').value.trim() }) });
      render(r); say('bc-keys-msg', r.message || 'Saved.', true);
    } catch (e) { say('bc-keys-msg', e.message, false); }
  };
  $('bc-test').onclick = async () => {
    say('bc-keys-msg', 'Taking a £1.00 test payment…', true);
    try {
      const r = await api('/barclaycard/test', { method: 'POST', body: '{}' });
      say('bc-keys-msg', r.message, true);
      render(await api('/barclaycard'));
    } catch (e) { say('bc-keys-msg', e.message, false); }
  };
  $('bc-keys-remove').onclick = async () => {
    const env = document.querySelector('input[name="bc-key-env"]:checked').value;
    if (!(await confirmDialog(`Remove the ${env} Barclaycard keys? The menu goes back to Teya or Dojo if it was using them.`, { title: 'Remove keys', confirmLabel: 'Remove', danger: true }))) return;
    try { render(await api('/barclaycard/keys/' + env, { method: 'DELETE' })); say('bc-keys-msg', 'Removed.', true); } catch (e) { say('bc-keys-msg', e.message, false); }
  };
}

async function loadOnlineCheckout() {
  const say = (t, ok) => {
    const el = $('dojo-online-msg');
    el.textContent = t || '';
    el.style.color = ok ? '#06784f' : '#b42318';
    el.style.fontWeight = '600';
  };
  let s;
  try { s = await api('/dojo-settings/online'); } catch (e) { say(e.message, false); return; }
  const describe = (v) => {
    if (v.mode === 'demo') return 'Now: <b>Demo</b> <span class="pill on">sandbox</span>' + (v.own_sandbox ? ' with your own sandbox key' + (v.live_hint ? ' ending <code>' + esc(v.live_hint) + '</code>' : '') : '') + ', test money only, test orders never reach the till.' + (v.configured ? '' : ' (not saved yet)');
    if (v.mode === 'counter') return 'Now: <b>the Pay at Counter key</b> ' + (v.counter_live ? '<span class="pill amber">live</span>' : '<span class="pill on">sandbox</span>');
    return 'Now: <b>another live key</b>' + (v.live_hint ? ' ending <code>' + esc(v.live_hint) + '</code>' : '') + ' <span class="pill amber">live</span>';
  };
  $('dojo-online-state').innerHTML = describe(s);
  document.querySelectorAll('input[name="dojo-online-mode"]').forEach((r) => {
    r.checked = r.value === s.mode;
    if (r.value === 'counter') r.disabled = !s.counter_usable;
    r.onchange = () => showKey(r.value);
  });
  // A key box for a live key, or for the venue's own sandbox key in Demo.
  function showKey(mode) {
    $('dojo-online-key-row').hidden = mode === 'counter';
    $('dojo-online-key').placeholder = mode === 'demo'
      ? (s.own_sandbox ? 'Your own sandbox key is saved (paste another to replace it)' : 'Optional: your own Dojo sandbox key (sk_sandbox_...)')
      : 'sk_prod_... (leave blank to keep the saved key)';
  }
  showKey(s.mode);
  $('dojo-online-key').value = '';
  say(s.counter_platform === 'connect' ? 'Pay at Counter is a Paymentsense Connect account, so it cannot be used online.' : '', true);
  $('dojo-online-save').onclick = async () => {
    const mode = (document.querySelector('input[name="dojo-online-mode"]:checked') || {}).value;
    if (!mode) { say('Choose one.', false); return; }
    say('Checking…', true);
    try {
      const r = await api('/dojo-settings/online', {
        method: 'PUT',
        body: JSON.stringify({ mode, api_key: $('dojo-online-key').value.trim() }),
      });
      $('dojo-online-state').innerHTML = describe(r);
      $('dojo-online-key').value = '';
      say('Saved. Online payments use this from now on.', true);
      toast('Online checkout saved');
    } catch (e) {
      say(e.message + ' Nothing was saved.', false);
    }
  };
  loadQrPay();
}

/** QR Pay on Vesopa Go (2026-11-02), under Online checkout. */
async function loadQrPay() {
  const say = (t, ok) => { const el = $('qrpay-msg'); el.textContent = t || ''; el.style.color = ok ? '#06784f' : '#b42318'; el.style.fontWeight = '600'; };
  const render = (v) => {
    $('qrpay-enabled').checked = !!v.enabled;
    $('qrpay-email').checked = !!v.email_link;
    $('qrpay-bill').checked = !!v.on_bill;
    $('qrpay-minutes').value = v.expires_minutes || 30;
    if (v.pay_address) $('qrpay-address').textContent = v.pay_address.replace(/^https:\/\//, '') + '/pay';
    const pill = $('qrpay-env');
    pill.textContent = v.environment === 'live' ? 'live' : v.environment === 'sandbox' ? 'sandbox' : 'no key';
    pill.className = 'pill ' + (v.environment === 'live' ? 'amber' : v.environment === 'sandbox' ? 'on' : '');
    $('qrpay-state').innerHTML = !v.environment
      ? 'No online key yet, so Go cannot offer QR Pay. Choose one above.'
      : v.environment === 'sandbox' ? 'Test money only: customers see "TEST PAYMENT" and use test cards.' : 'Real payments into this venue\'s Dojo account.';
  };
  try { render(await api('/qr-pay/settings')); } catch (e) { say(e.message, false); return; }
  $('qrpay-save').onclick = async () => {
    try {
      render(await api('/qr-pay/settings', {
        method: 'PUT',
        body: JSON.stringify({
          enabled: $('qrpay-enabled').checked,
          email_link: $('qrpay-email').checked,
          on_bill: $('qrpay-bill').checked,
          expires_minutes: Number($('qrpay-minutes').value) || 30,
        }),
      }));
      render(await api('/qr-pay/settings'));
      say('Saved. Vesopa Go picks this up straight away.', true);
    } catch (e) { say(e.message, false); }
  };
  $('qrpay-test').onclick = qrTestStart;
  $('qrpay-test-cancel').onclick = qrTestCancel;
}

// The QR Pay test: a payment on the venue's own online key, drawn here, and
// its state heard over the websocket as Vesopa Go hears it (a poll behind it).
let qrTest = null;
let qrTestTimer = null;
function qrTestShow(v) {
  qrTest = v;
  const words = { waiting: 'Waiting for the payment…', paid: 'Paid. Dojo has confirmed it.', cancelled: 'Cancelled. Nothing was taken.', expired: 'The link ran out. Nothing was taken.', failed: 'The payment did not go through.' };
  const el = $('qrpay-test-state');
  el.textContent = words[v.status] || v.status;
  el.style.color = v.status === 'paid' ? '#06784f' : v.status === 'waiting' ? '' : '#b42318';
  el.style.fontWeight = '600';
  $('qrpay-test-cancel').hidden = v.status !== 'waiting';
  if (v.status !== 'waiting') { clearInterval(qrTestTimer); qrTestTimer = null; }
}
async function qrTestStart() {
  const pounds = Number($('qrpay-test-amount').value) || 1;
  const live = $('qrpay-env').textContent === 'live';
  if (live && !(await confirmDialog(`This venue's key is LIVE: a test of £${pounds.toFixed(2)} is a real card payment. Refund it from Dojo afterwards. Go on?`, { title: 'Live card payment', confirmLabel: 'Take the payment', danger: true }))) return;
  try {
    const v = await api('/qr-pay/test', { method: 'POST', body: JSON.stringify({ amount_minor: Math.round(pounds * 100) }) });
    $('qrpay-test-box').hidden = false;
    $('qrpay-test-qr').innerHTML = v.qr_svg;
    const a = $('qrpay-test-link');
    a.href = v.url;
    a.textContent = v.url.replace(/^https:\/\//, '');
    qrTestShow(v);
    clearInterval(qrTestTimer);
    qrTestTimer = setInterval(qrTestPoll, 4000);
  } catch (e) {
    $('qrpay-msg').textContent = e.message;
    $('qrpay-msg').style.color = '#b42318';
  }
}
async function qrTestPoll() {
  if (!qrTest) return;
  try { qrTestShow(await api('/qr-pay/test/' + encodeURIComponent(qrTest.id))); } catch (_) { /* asked again */ }
}
async function qrTestCancel() {
  if (!qrTest) return;
  try { qrTestShow(await api('/qr-pay/test/' + encodeURIComponent(qrTest.id) + '/cancel', { method: 'POST', body: '{}' })); } catch (e) { $('qrpay-test-state').textContent = e.message; }
}
function qrTestHeard(msg) {
  if (qrTest && msg.id === qrTest.id) qrTestPoll();
}

// ---- Teya (2026-10-19) ---------------------------------------------------------

let teyaState = null;
let teyaConnectTimer = null;
let teyaOnlineTimer = null;

function teyaSay(id, text, ok) {
  const el = $(id);
  if (!el) return;
  el.textContent = text || '';
  el.style.color = ok ? '#06784f' : '#b42318';
  el.style.fontWeight = '600';
}

function teyaStopTimers() {
  clearInterval(teyaConnectTimer); teyaConnectTimer = null;
  clearInterval(teyaOnlineTimer); teyaOnlineTimer = null;
}

function teyaPicked(name) {
  return (document.querySelector('input[name="' + name + '"]:checked') || {}).value;
}

/** Show the settings and the connection for the environment in view. */
function teyaRender(s) {
  teyaState = s;
  // The pairing table follows the settings in view (sandbox or live).
  setTimeout(teyaLoadPairing, 0);
  const env = teyaPicked('teya-env') || s.environment;
  const conn = s.connections[env] || { card: {}, online: {} };
  $('teya-enabled').checked = s.enabled;
  $('teya-options').style.opacity = s.enabled ? '' : '.55';
  document.querySelectorAll('input[name="teya-env"]').forEach((r) => {
    r.checked = r.value === env;
    r.disabled = r.value === 'live' && !s.live_available;
  });
  document.querySelectorAll('input[name="teya-card"]').forEach((r) => { r.checked = r.value === s.card_provider; });
  document.querySelectorAll('input[name="teya-online"]').forEach((r) => { r.checked = r.value === s.online_provider; });
  $('teya-live-note').textContent = s.live_available ? 'Live takes real money. Connect the live store below before switching the tills or the menu over.' : s.live_note || '';
  const pill = $('teya-env-pill');
  pill.textContent = s.environment === 'live' ? 'live' : 'sandbox';
  pill.className = 'pill ' + (s.environment === 'live' ? 'amber' : 'on');

  const envName = env === 'live' ? 'Teya Live' : 'the Teya sandbox';
  const c = conn.card;
  $('teya-card-state').innerHTML = c.ready
    ? 'Connected to <b>' + esc(c.store_name || c.store_id) + '</b> on ' + envName + (c.user ? ', approved by ' + esc(c.user) : '') + '.'
      + (s.card_provider === 'teya' && s.environment === env && s.enabled ? ' <span class="pill on">tills use Teya</span>' : ' <span class="pill">tills use Dojo</span>')
    : c.approved ? 'Approved on ' + envName + '. Choose the store below.' : 'Not connected on ' + envName + '.';
  $('teya-connect').textContent = c.approved ? 'Use a QR code again' : 'Use a QR code instead';
  const web = !!(s.web_signin && s.web_signin[env]);
  $('teya-web-signin').hidden = !web;
  $('teya-web-signin').textContent = c.approved ? 'Sign in with Teya again' : 'Sign in with Teya';
  $('teya-connect').classList.toggle('primary', !web);
  $('teya-connect').classList.toggle('ghost', web);
  $('teya-disconnect-card').hidden = !c.approved;
  $('teya-terminal-box').hidden = !c.ready;
  $('teya-store-name').textContent = c.store_name || '';
  $('teya-test-box').hidden = !(c.ready && env === 'sandbox');
  if (c.approved && !c.ready && $('teya-store-box').hidden) {
    api('/teya/stores?environment=' + encodeURIComponent(env)).then((list) => teyaShowStoresRef && teyaShowStoresRef(list, env)).catch(() => {});
  } else if (c.ready) {
    $('teya-nostore-box').hidden = true;
  }
  const apps = s.apps || {};
  const src = (a) => !a ? '' : a.source === 'venue' ? 'your own app ' + (a.client_id_hint || '') : a.source === 'vesopa' ? 'Vesopa\'s built-in app' : 'not set';
  $('teya-app-sandbox-src').textContent = src(apps.sandbox);
  $('teya-app-live-src').textContent = src(apps.live);
  teyaAppShow();

  const o = conn.online;
  $('teya-online-state').innerHTML = o.ready
    ? 'Connected on ' + envName + ' (store <code>' + esc(String(o.store_id || '').slice(0, 8)) + '…</code>).'
      + (s.online_provider === 'teya' && s.environment === env && s.enabled ? ' <span class="pill on">menu uses Teya</span>' : ' <span class="pill">menu uses Dojo</span>')
    : 'Not connected on ' + envName + '.';
  $('teya-online-connect').textContent = o.ready ? 'Connect again' : 'Connect Teya online payments';
  // Live online payments wait for Teya's production plugin type (Vesopa is
  // certified for card machines, 2026-12-16): say so instead of a button
  // that can only refuse.
  const onlineWaits = env === 'live' && !s.live_online_ready && !o.ready;
  $('teya-online-connect').hidden = onlineWaits;
  if (onlineWaits) $('teya-online-state').textContent = 'Not open on Teya Live yet: Vesopa is certified for Teya card machines, and online payments follow when Teya issues them. The online menu keeps taking payments with Dojo.';
  $('teya-disconnect-online').hidden = !o.ready;
  if (c.ready) teyaLoadTerminals(env);
}

let teyaShowStoresRef = null;

function teyaAppShow() {
  const env = teyaPicked('teya-app-env') || 'sandbox';
  const a = ((teyaState && teyaState.apps) || {})[env] || {};
  $('teya-app-plugin-row').hidden = env !== 'live';
  $('teya-app-reset').hidden = a.source !== 'venue';
  $('teya-app-id').placeholder = a.source === 'venue' ? 'Saved (' + (a.client_id_hint || '') + '). Enter again to replace' : 'from Teya, Developer, Applications';
}

/** Tills and the Teya machine each one uses. */
async function teyaLoadTills(env, terms) {
  const box = $('teya-tills');
  try {
    const tills = await api('/teya/tills?environment=' + encodeURIComponent(env));
    if (!tills.length) { box.innerHTML = '<p class="small muted">No tills are signed in at this venue yet.</p>'; return; }
    const opts = (sel) => '<option value="">Venue default</option>' + terms.map((t) => '<option value="' + esc(t.id) + '"' + (t.id === sel ? ' selected' : '') + '>' + esc(t.name || t.serial || t.id) + '</option>').join('');
    box.innerHTML = tills.map((t) => '<div class="teya-till"><span><b>' + esc(t.name) + '</b>'
      + (t.last_seen_at ? '<br><small class="muted">seen ' + esc(new Date(t.last_seen_at).toLocaleString('en-GB')) + '</small>' : '') + '</span>'
      + '<select data-teya-till="' + esc(t.device_id) + '" aria-label="Card machine for ' + esc(t.name) + '">' + opts(t.terminal_id) + '</select></div>').join('');
    box.querySelectorAll('[data-teya-till]').forEach((sel) => {
      sel.onchange = async () => {
        try {
          const r = await api('/teya/tills/' + encodeURIComponent(sel.dataset.teyaTill), { method: 'PUT', body: JSON.stringify({ environment: env, terminal_id: sel.value }) });
          teyaSay('teya-tills-msg', r.message, true);
          toast('Card machine saved for the till');
        } catch (e) { teyaSay('teya-tills-msg', e.message, false); }
      };
    });
  } catch (e) {
    box.innerHTML = '<p class="small" style="color:#b42318">' + esc(e.message) + '</p>';
  }
}

let teyaPairTimer = null;

/**
 * Tills and the Teya card machine each paired with (2026-12-11). Pairing runs
 * on the till (Teya's SDK app shows the code); "Pair on till" and "Unpair"
 * ask that till to do it, and it reports back here.
 */
async function teyaLoadPairing() {
  const box = $('teya-pair-tills');
  if (!box) return;
  clearTimeout(teyaPairTimer); teyaPairTimer = null;
  const s = teyaState || {};
  const env = teyaPicked('teya-env') || s.environment || 'sandbox';
  const avail = (s.pairing_available || {})[env];
  const note = $('teya-pair-note');
  if (note) {
    note.textContent = !s.enabled ? 'Teya is off at this venue. Turn on "Use Teya at this venue" and choose Teya for the tills\' card machines, then save.'
      : s.card_provider !== 'teya' ? 'The tills use Dojo. A till can still be switched to Teya on its own: Devices › Terminals, or the Dojo | Teya tabs in the till\'s Settings.'
      : !avail ? (env === 'live' ? 'Live pairing needs Vesopa\'s live Teya pairing app. It is added once Teya certifies Vesopa.' : 'Pairing is not set up on this server yet.')
      : '';
  }
  let tills;
  try {
    tills = await api('/teya/tills?environment=' + encodeURIComponent(env));
  } catch (e) {
    box.innerHTML = '<tr><td colspan="4" class="small" style="color:#b42318">' + esc(e.message) + '</td></tr>';
    return;
  }
  if (!tills.length) {
    box.innerHTML = '<tr><td colspan="4" class="small muted">No tills are signed in at this venue yet.</td></tr>';
    return;
  }
  const when = (t) => (t ? new Date(t).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' }) : '');
  const state = (p) => {
    if (!p) return '<span class="teya-pair-state none">Not paired</span>';
    if (p.state === 'paired' && p.terminal_id) return '<span class="teya-pair-state ok">Paired</span>' + (p.paired_at ? '<br><small class="muted">' + esc(when(p.paired_at)) + '</small>' : '');
    if (p.state === 'pairing') return '<span class="teya-pair-state wait">Code showing on the till</span>';
    if (p.state === 'error') return '<span class="teya-pair-state bad">Problem</span>' + (p.note ? '<br><small>' + esc(p.note) + '</small>' : '');
    return '<span class="teya-pair-state none">Not paired</span>';
  };
  box.innerHTML = tills.map((t) => {
    const p = t.paired;
    const machine = p && p.terminal_id
      ? '<b>' + esc(p.terminal_name || p.terminal_id) + '</b>' + (p.serial_number ? ' <small class="muted">' + esc(p.serial_number) + '</small>' : '') + (p.store_name ? '<br><small class="muted">' + esc(p.store_name) + '</small>' : '')
      : '<span class="muted">-</span>';
    const paired = p && p.state === 'paired' && p.terminal_id;
    return '<tr><td><b>' + esc(t.name) + '</b>' + (t.last_seen_at ? '<br><small class="muted">seen ' + esc(when(t.last_seen_at)) + '</small>' : '') + '</td>'
      + '<td>' + machine + '</td><td>' + state(p) + '</td>'
      + '<td class="teya-pair-actions"><button class="btn small' + (paired ? '' : ' primary') + '" type="button" data-teya-pair="' + esc(t.device_id) + '">' + (paired ? 'Pair again' : 'Pair on till') + '</button>'
      + (paired ? ' <button class="btn small" type="button" data-teya-unpair="' + esc(t.device_id) + '">Unpair</button>' : '') + '</td></tr>';
  }).join('');
  // Asked in the back office's own dialog: iOS silently switches the
  // browser's confirm() off after two in a row, and Unpair then did nothing.
  const send = async (deviceId, action, ask) => {
    if (ask && !(await confirmDialog(ask.text, { title: ask.title, confirmLabel: ask.label, danger: ask.danger }))) return;
    try {
      const r = await api('/teya/tills/' + encodeURIComponent(deviceId) + '/' + action, { method: 'POST', body: '{}' });
      teyaSay('teya-pair-msg', r.message, true);
      // The till reports back: look again for a few minutes.
      let n = 0;
      const again = () => { if (++n <= 36 && $('teya-pair-tills') && !$('dojo-tab-teya').hidden) { teyaLoadPairing(); teyaPairTimer = setTimeout(again, 5000); } };
      teyaPairTimer = setTimeout(again, 3000);
    } catch (e) { teyaSay('teya-pair-msg', e.message, false); }
  };
  box.querySelectorAll('[data-teya-pair]').forEach((b) => {
    b.onclick = () => send(b.dataset.teyaPair, 'pair', b.textContent === 'Pair again'
      ? { title: 'Pair this till again?', text: 'It forgets its card machine first, then shows a new code.', label: 'Pair again' }
      : null);
  });
  box.querySelectorAll('[data-teya-unpair]').forEach((b) => {
    b.onclick = () => send(b.dataset.teyaUnpair, 'unpair',
      { title: 'Unpair this till?', text: 'It stops taking Teya card payments until it is paired again.', label: 'Unpair', danger: true });
  });
  if (tills.some((t) => t.paired && t.paired.state === 'pairing') && !teyaPairTimer) {
    teyaPairTimer = setTimeout(teyaLoadPairing, 5000);
  }
}

async function teyaLoadTerminals(env) {
  const list = $('teya-terminals');
  list.innerHTML = '<li class="muted small">Asking Teya for the card machines…</li>';
  try {
    const terms = await api('/teya/terminals?environment=' + encodeURIComponent(env));
    const def = (teyaState.connections[env] || { card: {} }).card.default_terminal_id;
    teyaLoadTills(env, terms);
    if (!terms.length) { list.innerHTML = '<li class="muted small">No card machines in this store yet. Add one in Teya, then refresh.</li>'; return; }
    list.innerHTML = terms.map((t) => '<li><span><b>' + esc(t.name || 'Card machine') + '</b><br><small>' + esc(t.serial ? 'Serial ' + t.serial : t.id) + '</small></span>'
      + (t.id === def ? '<span class="pill on">default</span>' : '<button class="btn small" type="button" data-teya-default="' + esc(t.id) + '">Make default</button>') + '</li>').join('');
    list.querySelectorAll('[data-teya-default]').forEach((b) => {
      b.onclick = async () => {
        try {
          await api('/teya/default-terminal', { method: 'PUT', body: JSON.stringify({ environment: env, terminal_id: b.dataset.teyaDefault }) });
          toast('Default card machine saved');
          teyaRender(await api('/teya-settings'));
        } catch (e) { teyaSay('teya-card-msg', e.message, false); }
      };
    });
  } catch (e) {
    list.innerHTML = '<li class="small" style="color:#b42318">' + esc(e.message) + '</li>';
  }
}

async function teyaLoadLog() {
  try {
    const rows = await api('/teya/payments');
    const label = { SUCCESSFUL: '<span class="pill on">Approved</span>', FAILED: '<span class="pill bad">Failed</span>', CANCELLED: '<span class="pill">Cancelled</span>' };
    $('teya-log').innerHTML = rows.length ? rows.map((r) => '<tr><td>' + esc(new Date(r.created_at).toLocaleString('en-GB')) + '</td><td>' + esc(r.till || '') + '</td><td>'
      + esc(r.kind === 'REFUND' ? 'Refund' : 'Sale') + (r.environment === 'sandbox' ? ' <span class="pill">test</span>' : '') + '</td><td>£' + (r.amount_minor / 100).toFixed(2)
      + (r.refunded_minor ? '<br><small>refunded £' + (r.refunded_minor / 100).toFixed(2) + '</small>' : '') + '</td><td>' + (label[r.status] || esc(r.status))
      + (r.status_reason ? '<br><small>' + esc(String(r.status_reason).toLowerCase().replace(/_/g, ' ')) + '</small>' : '') + '</td><td>'
      + esc([r.card_brand, r.card_last4 ? '•••• ' + r.card_last4 : ''].filter(Boolean).join(' ')) + '</td><td><small>' + esc(r.reference) + '</small></td></tr>').join('')
      : '<tr><td colspan="7" class="muted small">No Teya card machine payments yet.</td></tr>';
  } catch (e) {
    $('teya-log').innerHTML = '<tr><td colspan="7" class="small" style="color:#b42318">' + esc(e.message) + '</td></tr>';
  }
}

async function loadTeya() {
  teyaStopTimers();
  let s;
  try { s = await api('/teya-settings'); } catch (e) { teyaSay('teya-msg', e.message, false); return; }
  document.querySelectorAll('input[name="teya-env"]').forEach((r) => { r.checked = r.value === s.environment; });
  teyaRender(s);
  teyaLoadLog();
  if ($('teya-pair-refresh')) $('teya-pair-refresh').onclick = teyaLoadPairing;
  teyaSay('teya-msg', '');
  $('teya-connect-box').hidden = true;
  $('teya-store-box').hidden = true;
  $('teya-nostore-box').hidden = true;

  $('teya-enabled').onchange = () => { $('teya-options').style.opacity = $('teya-enabled').checked ? '' : '.55'; };
  document.querySelectorAll('input[name="teya-env"]').forEach((r) => { r.onchange = () => teyaRender(teyaState); });
  $('teya-log-refresh').onclick = teyaLoadLog;

  $('teya-save').onclick = async () => {
    const body = {
      enabled: $('teya-enabled').checked,
      environment: teyaPicked('teya-env'),
      card_provider: teyaPicked('teya-card'),
      online_provider: teyaPicked('teya-online'),
    };
    if (body.environment === 'live' && teyaState.environment !== 'live'
      && !(await confirmDialog('Switch Teya to Live? Card payments through Teya will take real money.', { title: 'Switch to Live', confirmLabel: 'Switch to Live', danger: true }))) return;
    teyaSay('teya-msg', 'Saving…', true);
    try {
      const r = await api('/teya-settings', { method: 'PUT', body: JSON.stringify(body) });
      teyaRender(r);
      teyaSay('teya-msg', r.message || 'Saved.', true);
      toast('Teya settings saved');
    } catch (e) { teyaSay('teya-msg', e.message + ' Nothing was changed.', false); }
  };

  // "Sign in with Teya" (2026-12-17): Teya's own login page, then back here.
  $('teya-web-signin').onclick = async () => {
    const env = teyaPicked('teya-env');
    teyaSay('teya-card-msg', 'Opening Teya…', true);
    try {
      const d = await api('/teya/connect/web/start', { method: 'POST', body: JSON.stringify({
        environment: env, back: location.pathname.startsWith('/v2') ? '/v2/card-payments' : '/card-payments' }) });
      location.href = d.url;
    } catch (e) { teyaSay('teya-card-msg', e.message, false); }
  };
  // Back from Teya's login: say how it went, list the stores, tidy the address.
  const back = new URLSearchParams(location.search);
  if (back.has('teya') || back.has('teya_error')) {
    history.replaceState(history.state, '', location.pathname);
    if (back.get('teya_error')) teyaSay('teya-card-msg', back.get('teya_error'), false);
    else if (back.get('teya') === 'connected') {
      const env = back.get('env') === 'live' ? 'live' : (teyaPicked('teya-env') || s.environment);
      teyaSay('teya-card-msg', 'Signed in to Teya. Asking Teya for the stores…', true);
      api('/teya/stores?environment=' + encodeURIComponent(env))
        .then((list) => { if (teyaShowStoresRef) teyaShowStoresRef(list, env); })
        .catch((e) => teyaSay('teya-card-msg', e.message, false));
    }
  }

  $('teya-connect').onclick = async () => {
    const env = teyaPicked('teya-env');
    teyaSay('teya-card-msg', 'Asking Teya for a sign-in code…', true);
    try {
      const d = await api('/teya/connect/start', { method: 'POST', body: JSON.stringify({ environment: env }) });
      $('teya-qr').hidden = !d.qr_code;
      if (d.qr_code) $('teya-qr').src = d.qr_code;
      $('teya-verify-link').href = d.verification_url_complete || d.verification_url;
      $('teya-verify-link').textContent = String(d.verification_url || '').replace(/^https?:\/\//, '');
      $('teya-user-code').textContent = d.user_code;
      $('teya-connect-box').hidden = false;
      $('teya-store-box').hidden = true;
      teyaSay('teya-card-msg', 'Waiting for approval on Teya…', true);
      const ends = Date.now() + d.expires_in * 1000;
      let busy = false;
      clearInterval(teyaConnectTimer);
      teyaConnectTimer = setInterval(async () => {
        const left = Math.max(0, Math.round((ends - Date.now()) / 1000));
        $('teya-countdown').textContent = 'Code expires in ' + Math.floor(left / 60) + ':' + String(left % 60).padStart(2, '0') + '.';
        if (busy || left % d.interval) return;
        busy = true;
        try {
          const r = await api('/teya/connect/poll', { method: 'POST', body: JSON.stringify({ id: d.id }) });
          if (r.done) {
            clearInterval(teyaConnectTimer);
            $('teya-connect-box').hidden = true;
            teyaSay('teya-card-msg', 'Approved by Teya.', true);
            teyaShowStores(r.stores || [], env);
          }
        } catch (e) {
          clearInterval(teyaConnectTimer);
          $('teya-connect-box').hidden = true;
          teyaSay('teya-card-msg', e.message, false);
        } finally { busy = false; }
      }, 1000);
    } catch (e) { teyaSay('teya-card-msg', e.message, false); }
  };
  $('teya-connect-cancel').onclick = () => {
    clearInterval(teyaConnectTimer);
    $('teya-connect-box').hidden = true;
    teyaSay('teya-card-msg', 'Cancelled.', false);
  };

  function teyaShowStores(stores, env) {
    $('teya-nostore-box').hidden = stores.length > 0;
    $('teya-nostore-env').textContent = env === 'live' ? 'Teya Live' : 'the Teya sandbox';
    $('teya-store-recheck').onclick = async () => {
      teyaSay('teya-card-msg', 'Asking Teya for the stores…', true);
      try {
        const list = await api('/teya/stores?environment=' + encodeURIComponent(env));
        teyaShowStores(list, env);
        teyaSay('teya-card-msg', list.length ? 'Found ' + list.length + ' store(s). Choose one.' : 'Still no store on this Teya account.', list.length > 0);
      } catch (e) { teyaSay('teya-card-msg', e.message, false); }
    };
    if (!stores.length) { $('teya-store-box').hidden = true; return; }
    teyaSay('teya-card-msg', 'Approved. Now choose the store this venue takes payments in.', true);
    $('teya-store').innerHTML = stores.map((st) => '<option value="' + esc(st.id) + '">' + esc(st.name + (st.address && st.address.city ? ' · ' + st.address.city : '')) + '</option>').join('');
    $('teya-store-box').hidden = false;
    $('teya-store-save').onclick = async () => {
      teyaSay('teya-card-msg', 'Registering Vesopa with the store…', true);
      try {
        const r = await api('/teya/store', { method: 'POST', body: JSON.stringify({ environment: env, store_id: $('teya-store').value }) });
        $('teya-store-box').hidden = true;
        teyaSay('teya-card-msg', r.message, true);
        toast('Teya store connected');
        teyaRender(await api('/teya-settings'));
      } catch (e) { teyaSay('teya-card-msg', e.message, false); }
    };
  }

  teyaShowStoresRef = teyaShowStores;
  document.querySelectorAll('input[name="teya-app-env"]').forEach((r) => { r.onchange = teyaAppShow; });
  $('teya-app-save').onclick = async () => {
    const env = teyaPicked('teya-app-env');
    teyaSay('teya-app-msg', 'Checking with Teya…', true);
    try {
      const r = await api('/teya/app', { method: 'PUT', body: JSON.stringify({ environment: env, client_id: $('teya-app-id').value.trim(), client_secret: $('teya-app-secret').value.trim(), plugin_type: $('teya-app-plugin').value.trim() }) });
      $('teya-app-secret').value = '';
      teyaRender(r);
      teyaSay('teya-app-msg', r.message, true);
      toast('Teya credentials saved');
    } catch (e) { teyaSay('teya-app-msg', e.message, false); }
  };
  $('teya-app-reset').onclick = async () => {
    const env = teyaPicked('teya-app-env');
    if (!(await confirmDialog('Remove this venue\'s own ' + env + ' credentials?', { title: 'Remove credentials', confirmLabel: 'Remove', danger: true }))) return;
    try {
      const r = await api('/teya/app', { method: 'PUT', body: JSON.stringify({ environment: env, reset: true }) });
      teyaRender(r); teyaSay('teya-app-msg', r.message, true);
    } catch (e) { teyaSay('teya-app-msg', e.message, false); }
  };

  $('teya-disconnect-card').onclick = async () => {
    if (!(await confirmDialog('Disconnect Teya card machines? Tills go back to Dojo.', { title: 'Disconnect', confirmLabel: 'Disconnect', danger: true }))) return;
    try {
      const r = await api('/teya/disconnect', { method: 'POST', body: JSON.stringify({ environment: teyaPicked('teya-env'), part: 'card' }) });
      teyaRender(r); teyaSay('teya-card-msg', r.message, true);
    } catch (e) { teyaSay('teya-card-msg', e.message, false); }
  };
  $('teya-disconnect-online').onclick = async () => {
    if (!(await confirmDialog('Disconnect Teya online payments? The menu goes back to Dojo.', { title: 'Disconnect', confirmLabel: 'Disconnect', danger: true }))) return;
    try {
      const r = await api('/teya/disconnect', { method: 'POST', body: JSON.stringify({ environment: teyaPicked('teya-env'), part: 'online' }) });
      teyaRender(r); teyaSay('teya-online-msg', r.message, true);
    } catch (e) { teyaSay('teya-online-msg', e.message, false); }
  };

  $('teya-online-connect').onclick = async () => {
    const env = teyaPicked('teya-env');
    const win = window.open('about:blank', '_blank');
    try {
      const r = await api('/teya/online/connect', { method: 'POST', body: JSON.stringify({ environment: env }) });
      if (win) win.location = r.url; else window.location = r.url;
      teyaSay('teya-online-msg', 'Finish on Teya\'s page. This updates by itself when Teya confirms.', true);
      const was = ((teyaState.connections[env] || {}).online || {}).connected_at;
      clearInterval(teyaOnlineTimer);
      const until = Date.now() + 30 * 60 * 1000;
      teyaOnlineTimer = setInterval(async () => {
        if (Date.now() > until || currentView !== 'card_payments') { clearInterval(teyaOnlineTimer); return; }
        try {
          const s2 = await api('/teya-settings');
          const now = ((s2.connections[env] || {}).online || {});
          if (now.ready && now.connected_at !== was) {
            clearInterval(teyaOnlineTimer);
            teyaRender(s2);
            teyaSay('teya-online-msg', 'Teya online payments connected. Choose Teya for the online menu above and Save.', true);
            toast('Teya online payments connected');
          }
        } catch { /* try again */ }
      }, 4000);
    } catch (e) {
      if (win) win.close();
      teyaSay('teya-online-msg', e.message, false);
    }
  };

  let testId = null;
  $('teya-test-send').onclick = async () => {
    const amount = Math.round(Number($('teya-test-amount').value) * 100);
    if (!(amount > 0)) { teyaSay('teya-test-msg', 'Enter an amount.', false); return; }
    teyaSay('teya-test-msg', 'Sending to the card machine…', true);
    $('teya-test-send').disabled = true;
    try {
      const r = await api('/teya/test-payment', { method: 'POST', body: JSON.stringify({ amount_minor: amount }) });
      testId = r.id;
      $('teya-test-cancel').hidden = false;
      for (let i = 0; i < 40 && testId === r.id; i += 1) {
        const p = await api('/teya/test-payment/' + encodeURIComponent(r.id));
        teyaSay('teya-test-msg', p.message + (p.card_last4 ? ' · ' + (p.card_brand || 'card') + ' •••• ' + p.card_last4 : ''), p.outcome !== 'declined' && p.outcome !== 'failed' && p.outcome !== 'cancelled');
        if (p.final) break;
      }
    } catch (e) {
      teyaSay('teya-test-msg', e.message, false);
    } finally {
      testId = null;
      $('teya-test-send').disabled = false;
      $('teya-test-cancel').hidden = true;
      teyaLoadLog();
    }
  };
  $('teya-test-cancel').onclick = async () => {
    if (!testId) return;
    try { const r = await api('/teya/test-payment/' + encodeURIComponent(testId) + '/cancel', { method: 'POST' }); teyaSay('teya-test-msg', r.message, true); } catch (e) { teyaSay('teya-test-msg', e.message, false); }
  };
}

/** "Who takes the cards": one tap switches the tills or the menu (2026-10-21). */
async function loadProviders() {
  const say = (t, ok) => { const el = $('pp-msg'); el.textContent = t || ''; el.style.color = ok ? '#06784f' : '#b42318'; el.style.fontWeight = '600'; };
  const names = { dojo: 'Dojo', teya: 'Teya', barclays: 'Barclaycard', stripe: 'Stripe' };
  const render = (v) => {
    document.querySelectorAll('[data-pp]').forEach((seg) => {
      const k = seg.getAttribute('data-pp');
      seg.querySelectorAll('button').forEach((b) => {
        const val = b.getAttribute('data-v');
        b.setAttribute('role', 'radio');
        b.setAttribute('aria-checked', String(v[k] === val));
        b.disabled = !v.available[k][val];
        b.title = b.disabled ? (val === 'stripe' ? v.why.stripe : val === 'barclays' ? v.why.barclays : k === 'tills' ? v.why.teya_tills : v.why.teya_online) || '' : '';
        b.onclick = async () => {
          if (v[k] === val) return;
          say('Switching…', true);
          try {
            const next = await api('/payment-providers', { method: 'PUT', body: JSON.stringify({ [k]: val }) });
            render(next);
            say(`${{ tills: 'Tills', online: 'Online menu', tap: 'Tap to Pay' }[k]} now use${k === 'tap' ? 's' : ''} ${names[val]}.`, true);
          } catch (e) { say(e.message, false); }
        };
      });
    });
    const envs = [];
    if (v.tills === 'teya' || v.online === 'teya') envs.push('Teya ' + v.environments.teya);
    if (v.tills === 'barclays' || v.online === 'barclays') envs.push('Barclaycard ' + v.environments.barclays);
    $('pp-note').textContent = (v.tills === 'barclays' ? 'Barclaycard has no card machine: the till shows a QR code and the customer pays on their phone (card, Apple Pay, Google Pay). ' : '')
      + (envs.length ? 'Mode: ' + envs.join(', ') + '. ' : '') + 'Greyed out: not set up yet (hover for why). Tills switch within seconds.';
  };
  try { render(await api('/payment-providers')); } catch (e) { say(e.message, false); }
}

async function loadCardPayments() {
  loadProviders();
  $('dojo-tab-counter-btn').onclick = () => dojoTabs('counter');
  $('dojo-tab-online-btn').onclick = () => { dojoTabs('online'); loadOnlineCheckout(); };
  $('dojo-tab-teya-btn').onclick = () => { dojoTabs('teya'); loadTeya(); };
  $('dojo-tab-barclays-btn').onclick = () => { dojoTabs('barclays'); loadBarclays(); };
  $('dojo-tab-stripe-btn').onclick = () => { dojoTabs('stripe'); loadStripe(); };
  // Back from "Sign in with Teya" (?teya=connected or ?teya_error=...): the Teya tab.
  const back = new URLSearchParams(location.search);
  if (back.has('teya') || back.has('teya_error')) { dojoTabs('teya'); loadTeya(); } else dojoTabs('counter');
  dojoState = await api('/dojo-settings');
  $('dojo-key-state').innerHTML = dojoKeyState(dojoState);
  $('dojo-key').value = '';
  $('dojo-platform').value = dojoState.platform === 'connect' ? 'connect' : 'dojo';
  $('dojo-url').value = dojoState.base_url || '';
  const showPlatform = () => {
    const connect = $('dojo-platform').value === 'connect';
    $('dojo-url-row').hidden = !connect;
    $('dojo-key-label').textContent = connect ? 'Connect account key' : 'Dojo secret key';
    $('dojo-key').placeholder = connect
      ? 'Leave blank to keep the current Connect key'
      : 'Leave blank to keep the current key (sk_prod_... or sk_sandbox_...)';
  };
  $('dojo-platform').onchange = showPlatform;
  showPlatform();
  $('dojo-reseller').value = dojoState.reseller_id || '';
  $('dojo-seconds').value = String(dojoState.result_seconds || 5);
  dojoTerminalOptions([], dojoState.terminal_id || '');
  dojoSay('');

  $('dojo-find').onclick = async () => {
    dojoSay('Asking Dojo for the card machines…', true);
    try {
      const r = await api('/dojo-settings/test', {
        method: 'POST',
        body: JSON.stringify({
          api_key: $('dojo-key').value.trim(),
          reseller_id: $('dojo-reseller').value.trim(),
          platform: $('dojo-platform').value,
          base_url: $('dojo-url').value.trim(),
        }),
      });
      dojoTerminalOptions(r.terminals || []);
      dojoSay(r.ok ? (r.terminals || []).length + ' card machines on this account.' : r.message, r.ok);
    } catch (e) { dojoSay(e.message, false); }
  };
  $('dojo-use-sandbox').onclick = async () => {
    if (!(await confirmDialog('Switch this venue back to the public Dojo sandbox key? Cards will take test money only.', { title: 'Use the sandbox key', confirmLabel: 'Switch' }))) return;
    try {
      const r = await api('/dojo-settings', { method: 'PUT', body: JSON.stringify({ reset: true }) });
      toast(r.message || 'Back on the sandbox key');
      await loadCardPayments();
    } catch (e) { dojoSay(e.message, false); }
  };
  $('dojo-save').onclick = async () => {
    const btn = $('dojo-save');
    btn.disabled = true;
    dojoSay('Checking with Dojo…', true);
    try {
      const r = await api('/dojo-settings', {
        method: 'PUT',
        body: JSON.stringify({
          api_key: $('dojo-key').value.trim(),
          platform: $('dojo-platform').value,
          base_url: $('dojo-url').value.trim(),
          use_public_sandbox: dojoState.key_source !== 'venue' && $('dojo-platform').value !== 'connect',
          reseller_id: $('dojo-reseller').value.trim(),
          terminal_id: $('dojo-terminal').value,
          result_seconds: Number($('dojo-seconds').value),
        }),
      });
      dojoState = r;
      $('dojo-key').value = '';
      $('dojo-key-state').innerHTML = dojoKeyState(r);
      dojoSay((r.message || 'Saved.') + ' Saved for every till.', true);
      toast('Card payment settings saved');
    } catch (e) {
      // Nothing was saved: the server only stores what Dojo accepted.
      dojoSay(e.message + ' Nothing was saved.', false);
    } finally {
      btn.disabled = false;
    }
  };
  $('dojo-log-days').onchange = () => loadCardLog();
  $('dojo-log-outcome').onchange = () => loadCardLog();
  await loadCardLog();
}

const DOJO_KIND = {
  sale: 'Sale', refund: 'Refund to card', matched_refund: 'Refund on machine',
  unlinked_refund: 'Unlinked refund', check: 'Status check', cancel: 'Cancel',
};
const DOJO_OUTCOME = {
  approved: ['Approved', 'on'], declined: ['Declined', 'bad'], cancelled: ['Cancelled', 'amber'],
  busy: ['Machine busy', 'amber'], expired: ['Expired', 'amber'], unknown: ['Not confirmed', 'amber'],
  signature_rejected: ['Signature rejected', 'bad'], recorded_manually: ['Recorded by hand', 'amber'],
  failed: ['Failed', 'bad'], not_paid: ['Not paid', 'bad'],
};

async function loadCardLog() {
  const q = new URLSearchParams({ days: $('dojo-log-days').value });
  if ($('dojo-log-outcome').value) q.set('outcome', $('dojo-log-outcome').value);
  const rows = await api('/card-transactions?' + q);
  const body = $('dojo-log');
  if (!rows.length) {
    body.innerHTML = '<tr><td colspan="8" class="muted">No card payments in this period.</td></tr>';
    return;
  }
  body.innerHTML = rows.map((r) => {
    const [label, tone] = DOJO_OUTCOME[r.outcome] || [r.outcome, ''];
    const slip = Array.isArray(r.receipt_lines) ? r.receipt_lines
      : (() => { try { return JSON.parse(r.receipt_lines || '[]'); } catch { return []; } })();
    const ids = [
      r.message && esc(r.message),
      r.intent_id && 'Intent <code>' + esc(r.intent_id) + '</code>',
      r.session_id && 'Session <code>' + esc(r.session_id) + '</code>',
      r.terminal_id && 'Machine <code>' + esc(r.terminal_id) + '</code>',
      'Software house <code>' + esc(r.software_house_id || '—') + '</code> · Reseller <code>' + esc(r.reseller_id || '—') + '</code>',
      r.auth_code && 'Auth ' + esc(r.auth_code),
      r.order_id && 'Bill <code>' + esc(r.order_id) + '</code>',
      slip.length && '<pre class="small" style="white-space:pre-wrap">' + esc(slip.join('\n')) + '</pre>',
    ].filter(Boolean).join('<br>');
    return '<tr>'
      + '<td>' + esc(new Date(r.at + (String(r.at).endsWith('Z') ? '' : 'Z')).toLocaleString('en-GB')) + '</td>'
      + '<td>' + esc(DOJO_KIND[r.kind] || r.kind) + '</td>'
      + '<td>' + money(r.amount_minor) + '</td>'
      + '<td><span class="pill ' + tone + '">' + esc(label) + '</span></td>'
      + '<td>' + esc(r.dojo_status || '') + '</td>'
      + '<td>' + esc(r.card_type && r.card_last4 ? r.card_type + ' ••' + r.card_last4 : '') + '</td>'
      + '<td>' + esc(r.staff || '') + '</td>'
      + '<td><details><summary>View</summary><div class="small">' + ids + '</div></details></td>'
      + '</tr>';
  }).join('');
}

// ---- Idle screen ----------------------------------------------------------
//
// What the till shows between customers. Held as a whole object and saved in
// one go, like the tender settings: the switches interact (a PIN prompt makes
// no sense with the idle screen off), so saving one field at a time would let
// a half-applied combination reach the counter.

let idleState = {};

async function loadIdle() {
  idleState = await api('/till-settings');
  document.querySelectorAll('[data-idle]').forEach((el) => {
    const v = idleState[el.dataset.idle];
    if (el.type === 'checkbox') el.checked = !!Number(v);
    else el.value = v ?? '';
  });
  /*
   * The price level names, which are one JSON column rather than five.
   *
   * `data-level` instead of `data-idle` because the five boxes are not five
   * settings: they are five keys inside `price_level_names`, and the server
   * takes the whole object. Reusing `data-idle` would have meant either five
   * columns on the till settings row or a special case inside the generic
   * handler, and both are worse than one more attribute.
   *
   * Unreadable JSON reads as "named nothing", which is what every venue that
   * has named none already sees. A settings page that would not open because a
   * blob was malformed is a much worse failure than a box labelled with a
   * number.
   */
  const names = safeLevelNames(idleState.price_level_names) || {};
  document.querySelectorAll('[data-level]').forEach((el) => {
    el.value = names[el.dataset.level] ?? '';
  });
  // The product form reads this to label its five optional price fields, and
  // it is loaded independently. Keep the two in step so a manager who renames
  // a level and walks straight to a product sees the new name.
  priceLevelNames = names;
  renderIdlePreview();
}

/**
 * Draw the preview.
 *
 * With no image this mirrors what the terminal actually draws — the on-dark
 * lockup over the lime rule — rather than showing an empty box. A manager
 * should be able to see that "no image" is a designed screen and not a fault.
 */
function renderIdlePreview() {
  const box = $('idle-preview');
  if (!box) return;

  const message = String(idleState.idle_message ?? '').trim();
  const caption = message ? `<span class="idle-msg">${esc(message)}</span>` : '';

  box.innerHTML = idleState.idle_image_url
    ? `<img src="${esc(idleState.idle_image_url)}" alt="Idle screen background">${caption}`
    : `<span class="idle-fallback">
         <img src="/assets/vesopa_logo_on_dark.png" alt="Vesopa">
         <span class="idle-rule"></span>
       </span>${caption}`;
}

async function idleUploadImage(event) {
  const file = event.target.files?.[0];
  if (!file) return;

  const body = new FormData();
  body.append('image', file);
  try {
    // FormData sets its own multipart boundary, so the JSON content-type the
    // api() helper adds must not be used here.
    const res = await fetch('/api/till-settings/idle-image', {
      method: 'POST',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body,
    });
    if (!res.ok) {
      throw new Error(
        (await res.json().catch(() => ({}))).error || 'Upload failed'
      );
    }
    const { url } = await res.json();
    idleState.idle_image_url = url;
    renderIdlePreview();
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    // Let the same file be picked again after a failure.
    event.target.value = '';
  }
}

document.addEventListener('change', (e) => {
  if (e.target.id === 'idle-image') return idleUploadImage(e);

  // A price level name: gathered into the one JSON column the server stores.
  //
  // Rebuilt from the boxes rather than merged into whatever was loaded, so
  // clearing a box actually clears the name. Merging would have made a name
  // impossible to remove — the key would simply keep its old value — which is
  // the sort of thing a manager reports as "it will not let me undo it".
  //
  // A trimmed-empty box is left out of the object entirely, which is what the
  // till reads as "call it Price N".
  if (e.target.dataset?.level) {
    const names = {};
    document.querySelectorAll('[data-level]').forEach((el) => {
      const name = String(el.value || '').trim();
      if (name) names[el.dataset.level] = name;
    });
    idleState.price_level_names = Object.keys(names).length
      ? JSON.stringify(names)
      : null;
    priceLevelNames = names;
    return;
  }

  if (!e.target.dataset?.idle) return;
  idleState[e.target.dataset.idle] = e.target.type === 'checkbox'
    ? (e.target.checked ? 1 : 0)
    : e.target.value;
  renderIdlePreview();
});

document.addEventListener('click', async (e) => {
  if (e.target.id === 'idle-image-clear') {
    idleState.idle_image_url = null;
    return renderIdlePreview();
  }

  if (e.target.id !== 'idle-save') return;
  const button = e.target;
  button.disabled = true;
  try {
    idleState = await api('/till-settings', {
      method: 'PUT',
      body: JSON.stringify(idleState),
    });
    // The server clamps the timer, so read the saved row back into the form
    // rather than leaving a rejected 5 sitting in the box looking accepted.
    await loadIdle();
    button.textContent = 'Saved ✓';
    setTimeout(() => { button.textContent = 'Save settings'; }, 1500);
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    button.disabled = false;
  }
});

// ---- Note keys ------------------------------------------------------------
//
// The picture buttons the till shows while a customer counts notes out. Held
// as a local array and saved as a whole set, because the order of the keys is
// part of what is being edited — saving row by row would let a reorder land
// half-applied on the counter.

let denominations = [];
let denominationsInherited = true;

async function loadDenominations() {
  const data = await api('/denominations');
  denominations = data.denominations.map((d) => ({
    value_minor: d.value_minor,
    label: d.label,
    image_url: d.image_url,
    active: d.active !== 0,
  }));
  denominationsInherited = data.inherited;
  renderDenominations();
}

function renderDenominations() {
  const origin = $('denom-origin');
  if (origin) {
    origin.textContent = denominationsInherited
      ? 'Showing the Vesopa specimen notes. Change anything below and this office gets its own set.'
      : 'This office has its own note keys.';
  }

  const host = $('denom-rows');
  if (!host) return;

  host.innerHTML = denominations.map((d, i) => `
    <div class="denom-row" data-denom="${i}">
      <div class="denom-thumb${d.image_url ? ' has-image' : ''}"
           data-denom-image="${i}"
           title="Click to replace this picture"
           ${d.image_url ? `style="background-image:url('${esc(d.image_url)}')"` : ''}>
        ${d.image_url ? '' : 'Add a picture'}
      </div>
      <label class="small muted">Value (pence)
        <input type="number" min="1" step="1" data-denom-value="${i}"
               value="${d.value_minor}" />
      </label>
      <label class="small muted">Label on the key
        <input type="text" maxlength="32" data-denom-label="${i}"
               value="${esc(d.label)}" />
      </label>
      <button type="button" class="btn ghost small" data-denom-remove="${i}">
        Remove
      </button>
    </div>`).join('');
}

/** Keep the local array in step as the operator types. */
document.addEventListener('input', (e) => {
  const value = e.target.dataset?.denomValue;
  const label = e.target.dataset?.denomLabel;
  if (value !== undefined) {
    denominations[Number(value)].value_minor = Number(e.target.value);
  } else if (label !== undefined) {
    denominations[Number(label)].label = e.target.value;
  }
});

document.addEventListener('click', async (e) => {
  const removeAt = e.target.dataset?.denomRemove;
  if (removeAt !== undefined) {
    denominations.splice(Number(removeAt), 1);
    renderDenominations();
    return;
  }

  const imageAt = e.target.closest('[data-denom-image]')?.dataset?.denomImage;
  if (imageAt !== undefined) {
    await pickDenominationImage(Number(imageAt));
    return;
  }

  if (e.target.id === 'denom-add') {
    denominations.push({
      value_minor: 0,
      label: '',
      image_url: null,
      active: true,
    });
    renderDenominations();
    return;
  }

  if (e.target.id === 'denom-reset') {
    if (!await confirmDialog('Drop this office\'s note keys and go back to the Vesopa specimen notes?')) {
      return;
    }
    $('denom-error').textContent = '';
    const data = await api('/denominations', { method: 'DELETE' });
    denominations = data.denominations.map((d) => ({
      value_minor: d.value_minor,
      label: d.label,
      image_url: d.image_url,
      active: d.active !== 0,
    }));
    denominationsInherited = data.inherited;
    renderDenominations();
    return;
  }

  if (e.target.id === 'denom-save') {
    $('denom-error').textContent = '';
    try {
      const data = await api('/denominations', {
        method: 'PUT',
        body: JSON.stringify({ denominations }),
      });
      denominationsInherited = data.inherited;
      renderDenominations();
      e.target.textContent = 'Saved ✓';
      setTimeout(() => { e.target.textContent = 'Save note keys'; }, 1500);
    } catch (err) {
      // The server validates values, duplicates and image origins; surface its
      // wording rather than inventing a second, vaguer set of messages.
      $('denom-error').textContent = err.message;
    }
  }
});

/** Upload a replacement picture for one note key. */
async function pickDenominationImage(index) {
  const input = document.createElement('input');
  input.type = 'file';
  input.accept = 'image/*';
  input.addEventListener('change', async () => {
    const file = input.files?.[0];
    if (!file) return;

    $('denom-error').textContent = '';
    const body = new FormData();
    body.append('image', file);
    try {
      const res = await fetch('/api/denomination-image', {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}` },
        body,
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Upload failed');
      denominations[index].image_url = data.url;
      renderDenominations();
    } catch (err) {
      $('denom-error').textContent = err.message;
    }
  });
  input.click();
}

function renderTenderPreview() {
  if (!tenderState) return;
  const grat = String(tenderState.gratuity_presets || '')
    .split(',').map((s) => s.trim()).filter(Boolean);
  const cash = String(tenderState.cash_presets || '')
    .split(',').map((s) => Number(s.trim())).filter(Number.isFinite);

  $('tender-preview').innerHTML = `
    <div class="till-preview">
      <div class="till-row"><span>Total due</span><b>£42.60</b></div>
      ${Number(tenderState.gratuity_enabled) && tenderState.gratuity_mode !== 'off' ? `
        <p class="muted small" style="margin-top:10px">Gratuity ${
          tenderState.gratuity_mode === 'auto' ? '(added automatically)' : '(clerk is asked)'}</p>
        <div class="till-keys">
          ${grat.map((g) => `<span class="till-key">${esc(g)}%</span>`).join('')}
          <span class="till-key">Custom</span>
        </div>` : '<p class="muted small">Gratuity is off.</p>'}
      <p class="muted small" style="margin-top:12px">Cash keys</p>
      <div class="till-keys">
        ${cash.map((c) => `<span class="till-key cash">£${pounds(c)}</span>`).join('')}
        ${Number(tenderState.cash_quick_round) ? '<span class="till-key cash">Round up</span>' : ''}
        <span class="till-key cash">Exact</span>
      </div>
      <p class="muted small" style="margin-top:12px">Tenders</p>
      <div class="till-keys">
        <span class="till-key">Cash</span>
        <span class="till-key">Card</span>
        <span class="till-key">Manual card</span>
        ${Number(tenderState.allow_partial_card) ? '<span class="till-key">Part card</span>' : ''}
        ${Number(tenderState.allow_split_bill) ? '<span class="till-key">Split bill</span>' : ''}
        <span class="till-key">Gift card</span>
        <span class="till-key">Voucher</span>
        <span class="till-key">Deposit</span>
        <span class="till-key">Points</span>
      </div>
    </div>`;
}

document.addEventListener('input', (e) => {
  if (!tenderState || !e.target.dataset?.tender) return;
  const key = e.target.dataset.tender;
  tenderState[key] = e.target.type === 'checkbox'
    ? (e.target.checked ? 1 : 0)
    : e.target.value;
  renderTenderPreview();
});
document.addEventListener('change', (e) => {
  if (!tenderState || !e.target.dataset?.tender) return;
  tenderState[e.target.dataset.tender] = e.target.type === 'checkbox'
    ? (e.target.checked ? 1 : 0)
    : e.target.value;
  renderTenderPreview();
});

document.addEventListener('click', async (e) => {
  if (e.target.id !== 'tender-save') return;
  await api('/tender-settings', { method: 'PUT', body: JSON.stringify(tenderState) });
  e.target.textContent = 'Saved ✓';
  setTimeout(() => { e.target.textContent = 'Save settings'; }, 1500);
});

// ---- Automation rules -----------------------------------------------------

const RULE_TRIGGERS = {
  sale_total: 'Sale total reaches',
  item_qty: 'Item quantity reaches',
  customer_tier: 'Customer is in tier',
  time_window: 'Time of day is within',
  covers: 'Covers reach',
};

const RULE_ACTIONS = {
  discount_percent: 'Take a percentage off',
  discount_amount: 'Take an amount off',
  add_gratuity: 'Add gratuity',
  issue_voucher: 'Issue a voucher',
  award_points: 'Award bonus points',
  free_item: 'Add a free item',
};

async function loadRules() {
  const rows = await api('/rules');
  $('rules').innerHTML = rows.map((r) => `
    <tr>
      <td><b>${esc(r.name)}</b></td>
      <td class="small">${esc(RULE_TRIGGERS[r.trigger_kind] || r.trigger_kind)}
        <b>${esc(String(r.conditions?.value ?? ''))}</b></td>
      <td class="small">${esc(RULE_ACTIONS[r.actions?.kind] || r.actions?.kind || '—')}
        <b>${esc(String(r.actions?.value ?? ''))}</b></td>
      <td>${r.priority}</td>
      <td>${r.active ? '<span class="pill on">On</span>' : '<span class="pill">Off</span>'}</td>
      <td class="right">
        ${iconBtn('edit', 'Edit', `data-rule-edit="${r.id}"`)}
        ${iconBtn('del', 'Delete', `data-rule-del="${r.id}"`, 'danger')}
      </td>
    </tr>`).join('') || '<tr><td colspan="6" class="muted">No rules yet.</td></tr>';
}

function ruleFields(row = {}) {
  return [
    { name: 'name', label: 'Rule name', value: row.name || '' },
    { name: 'trigger_kind', label: 'When…', type: 'select',
      value: row.trigger_kind || 'sale_total',
      options: Object.entries(RULE_TRIGGERS).map(([v, l]) => ({ value: v, label: l })) },
    { name: 'condition_value', label: '…this value (pence, quantity, or tier name)',
      value: row.conditions?.value ?? '' },
    { name: 'action_kind', label: 'Then…', type: 'select',
      value: row.actions?.kind || 'discount_percent',
      options: Object.entries(RULE_ACTIONS).map(([v, l]) => ({ value: v, label: l })) },
    { name: 'action_value', label: '…by this much (percent ×10, pence, or points)',
      value: row.actions?.value ?? '' },
    { name: 'priority', label: 'Priority (higher wins)', type: 'number', value: row.priority ?? 0 },
    { name: 'active', label: 'Active', type: 'checkbox', value: row.active !== 0 },
  ];
}

function rulePayload(data) {
  return {
    name: data.name,
    trigger_kind: data.trigger_kind,
    conditions: { value: data.condition_value },
    actions: { kind: data.action_kind, value: data.action_value },
    priority: Number(data.priority) || 0,
    active: ticked(data.active),
  };
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'rule-add') {
    modal('New rule', ruleFields(), async (data) => {
      await api('/rules', { method: 'POST', body: JSON.stringify(rulePayload(data)) });
      loadRules();
    });
  }
  const edit = e.target.dataset?.ruleEdit;
  if (edit) {
    const rows = await api('/rules');
    const row = rows.find((r) => String(r.id) === edit);
    if (row) {
      modal('Edit rule', ruleFields(row), async (data) => {
        await api(`/rules/${edit}`, { method: 'PUT', body: JSON.stringify(rulePayload(data)) });
        loadRules();
      });
    }
  }
  const del = e.target.dataset?.ruleDel;
  if (del && await confirmDialog('Delete this rule?')) {
    await api(`/rules/${del}`, { method: 'DELETE' });
    loadRules();
  }
});

// ---- Templates & subscriptions (super admin) ------------------------------

async function loadTemplates() {
  const rows = await api('/admin/templates');
  $('templates').innerHTML = rows.map((r) => {
    const p = r.payload || {};
    const contents = ['departments', 'groups', 'products', 'tax_rates']
      .filter((k) => (p[k] || []).length)
      .map((k) => `${(p[k] || []).length} ${k.replace('_', ' ')}`)
      .join(', ') || 'Empty';
    return `<tr>
      <td><b>${esc(r.name)}</b><br><span class="muted small">${esc(r.description || '')}</span></td>
      <td>${esc(r.kind)}</td>
      <td class="small">${esc(contents)}</td>
      <td>${r.is_default ? '<span class="pill on">Default</span>' : ''}</td>
      <td>${r.active ? '<span class="pill on">Active</span>' : '<span class="pill">Off</span>'}</td>
      <td class="right">
        ${iconBtn('edit', 'Edit', `data-template-edit="${r.id}"`)}
        ${iconBtn('del', 'Delete', `data-template-del="${r.id}"`, 'danger')}
      </td>
    </tr>`;
  }).join('') || '<tr><td colspan="6" class="muted">No templates yet.</td></tr>';
}

document.addEventListener('click', async (e) => {
  if (e.target.id === 'template-add') {
    const offices = await api('/admin/offices').catch(() => []);
    modal('New template', [
      { name: 'name', label: 'Template name', value: '' },
      { name: 'description', label: 'Description', value: '' },
      { name: 'kind', label: 'Kind', type: 'select', value: 'restaurant', options: [
        { value: 'restaurant', label: 'Restaurant' },
        { value: 'cafe', label: 'Café' },
        { value: 'bar', label: 'Bar' },
        { value: 'retail', label: 'Retail' },
        { value: 'custom', label: 'Custom' },
      ] },
      { name: 'from_office', label: 'Copy catalogue from office (optional)',
        type: 'select', value: '', options: [
          { value: '', label: 'Start empty' },
          ...offices.map((o) => ({ value: String(o.id), label: o.name })),
        ] },
      { name: 'is_default', label: 'Use for new offices by default', type: 'checkbox', value: false },
    ], async (data) => {
      if (data.from_office) {
        await api(`/admin/templates/from-office/${data.from_office}`, {
          method: 'POST',
          body: JSON.stringify({ name: data.name, description: data.description, kind: data.kind }),
        });
      } else {
        await api('/admin/templates', {
          method: 'POST',
          body: JSON.stringify({
            name: data.name, description: data.description, kind: data.kind,
            is_default: ticked(data.is_default), payload: {},
          }),
        });
      }
      loadTemplates();
    });
  }

  const del = e.target.dataset?.templateDel;
  if (del && await confirmDialog('Delete this template? Offices already created from it are unaffected.')) {
    await api(`/admin/templates/${del}`, { method: 'DELETE' });
    loadTemplates();
  }
});

async function loadSubscriptions() {
  const rows = await api('/admin/offices/subscriptions');
  const monthly = rows.reduce((s, r) => s + (r.monthly_fee_minor || 0), 0);

  statCards($('subscription-stats'), [
    { label: 'Offices', value: String(rows.length), tone: 'primary' },
    { label: 'Monthly recurring', value: `£${pounds(monthly)}`, tone: 'green' },
    { label: 'Demo accounts', value: String(rows.filter((r) => r.is_demo).length), tone: 'blue' },
    { label: 'Paused', value: String(rows.filter((r) => r.status !== 'active').length),
      tone: 'red' },
  ]);

  $('subscriptions').innerHTML = rows.map((r) => `
    <tr>
      <td><b>${esc(r.name)}</b>${r.is_demo ? ' <span class="pill">demo</span>' : ''}</td>
      <td class="small">${esc(r.contact_email)}</td>
      <td class="small muted">${new Date(r.created_at).toLocaleDateString('en-GB')}</td>
      <td class="small">${esc(r.template_name || '—')}</td>
      <td class="right">£${pounds(r.monthly_fee_minor)}</td>
      <td>${r.billing_day}</td>
      <td class="small">${r.next_due_on ? new Date(r.next_due_on).toLocaleDateString('en-GB') : '—'}</td>
      <td><span class="pill ${r.status === 'active' ? 'on' : ''}">${esc(r.status)}</span></td>
      <td class="right">
        <button class="btn small" data-sub-edit="${r.id}">Billing</button>
        <button class="btn small" data-sub-template="${r.id}">Template</button>
        <button class="btn small danger-ghost" data-sub-wipe="${r.id}">Wipe</button>
      </td>
    </tr>`).join('') || '<tr><td colspan="9" class="muted">No offices yet.</td></tr>';
}

document.addEventListener('click', async (e) => {
  const edit = e.target.dataset?.subEdit;
  if (edit) {
    const rows = await api('/admin/offices/subscriptions');
    const row = rows.find((r) => String(r.id) === edit);
    if (!row) return;
    modal(`Billing — ${row.name}`, [
      { name: 'monthly_fee', label: 'Monthly fee (£)', type: 'number',
        value: pounds(row.monthly_fee_minor) },
      { name: 'billing_day', label: 'Recurring day of month (1–28)', type: 'number',
        value: row.billing_day || 1 },
      { name: 'next_due_on', label: 'Next due', type: 'date', value: dateVal(row.next_due_on) },
      { name: 'plan', label: 'Plan name', value: row.plan || '' },
      { name: 'is_demo', label: 'Demo account', type: 'checkbox', value: !!row.is_demo },
      { name: 'trial_ends_on', label: 'Trial ends', type: 'date', value: dateVal(row.trial_ends_on) },
    ], async (data) => {
      await api(`/admin/offices/${edit}/subscription`, {
        method: 'PUT',
        body: JSON.stringify({
          monthly_fee_minor: pence(data.monthly_fee),
          billing_day: Number(data.billing_day) || 1,
          next_due_on: data.next_due_on || null,
          plan: data.plan || null,
          is_demo: ticked(data.is_demo),
          trial_ends_on: data.trial_ends_on || null,
        }),
      });
      loadSubscriptions();
    });
  }

  const tpl = e.target.dataset?.subTemplate;
  if (tpl) {
    const templates = await api('/admin/templates');
    modal('Apply starter template', [
      { name: 'template_id', label: 'Template', type: 'select', value: '',
        options: templates.map((t) => ({ value: String(t.id), label: t.name })) },
      { name: 'replace', label: 'Replace the existing catalogue first', type: 'checkbox',
        value: false },
    ], async (data) => {
      const res = await api(`/admin/offices/${tpl}/apply-template`, {
        method: 'POST',
        body: JSON.stringify({
          template_id: Number(data.template_id),
          replace: ticked(data.replace),
        }),
      });
      toast(`Applied: ${Object.entries(res.applied || {})
        .map(([k, v]) => `${v} ${k}`).join(', ')}`);
      loadSubscriptions();
    });
  }

  const wipe = e.target.dataset?.subWipe;
  if (wipe) {
    const rows = await api('/admin/offices/subscriptions');
    const row = rows.find((r) => String(r.id) === wipe);
    if (!row) return;
    modal(`Wipe data — ${row.name}`, [
      { name: 'scope', label: 'What to remove', type: 'select', value: 'sales', options: [
        { value: 'sales', label: 'Sales history only' },
        { value: 'all', label: 'Everything — sales, catalogue and customers' },
      ] },
      { name: 'confirm', label: `Type "${row.contact_email}" to confirm`, value: '' },
    ], async (data) => {
      const res = await api(`/admin/offices/${wipe}/wipe`, {
        method: 'POST',
        body: JSON.stringify({ scope: data.scope, confirm: data.confirm }),
      });
      toast(`Removed ${res.removed.orders} sales.`);
      loadSubscriptions();
    });
  }
});

/** A read-only slide-over for history tables. */
function showPanel(title, html) {
  const root = $('modal-root');
  root.innerHTML = `
    <div class="modal-back">
      <div class="modal wide">
        <h3>${esc(title)}</h3>
        <div class="panel-body">${html}</div>
        <div class="modal-actions">
          <button type="button" class="btn primary" id="panel-close">Close</button>
        </div>
      </div>
    </div>`;
  $('panel-close').addEventListener('click', () => { root.innerHTML = ''; });
}

// ---- Boot -----------------------------------------------------------------
//
// Deliberately the last statement in the file. `start()` renders the current
// view immediately, and the view loaders reach for module-level state (such as
// the dashboard's `dashDays`) declared with `let`/`const` further down. Calling
// it earlier puts those bindings in their temporal dead zone, which throws
// inside the loader's own error handling and leaves the page silently blank.
// A /reset?token=… link wins over a live session: someone who followed a reset
// email means to change their password, not to be dropped into the dashboard.
if (!SHELL_LEAVING && !openResetIfLinked() && token) start();

// ---- Kitchen screens ------------------------------------------------------
//
// Vesopa Kitchen: the touch screen that replaces a station's printer.
// Three things are edited here and they belong to three different places,
// which is worth keeping straight:
//
//   * **Delivery** is a property of the venue's stations, and lives on the
//     till-settings row beside the station names. Every till re-reads it.
//   * **Logins** are what gets typed into a screen on a wall. They belong to
//     the screen, not to a member of staff.
//   * **Screens** are named boards. Which board a given machine *is* stays on
//     that machine — the same split the till draws between printer names (the
//     venue's) and printer hardware (the terminal's).
//
// See vesopa_epos_kitchen/docs/architecture.md.

const KDS_STATIONS = ['kp1', 'kp2', 'kp3', 'kp4', 'kp5', 'kp6'];

/** Per-station product counts from /kitchen/routing. */
let kdsRouting = { counts: {}, products: 0, routed: 0 };

const KDS_MODES = [
  ['printer', 'Printer', 'A ticket prints at that station, as it does today.'],
  ['screen', 'Screen', 'It appears on the kitchen screens. No paper.'],
  ['both', 'Both', 'Paper and screen, for a venue still building trust in it.'],
];

let kdsSettings = {};
let kdsUsers = [];
let kdsScreens = [];
// The venue's sites (Devices › Sites), for choosing which a kitchen cooks for.
let kdsSites = [];
let kdsBoardTimer = null;

/**
 * White-label branding for the screens, and the copy last saved.
 *
 * Two objects rather than one so Revert has something to revert *to* — the same
 * shape the receipt designer uses, and for the same reason: a manager who has
 * changed four fields and thought better of it should not have to remember what
 * three of them were.
 */
let kdsBranding = {};
let kdsBrandingSaved = {};

/** The built-in look, mirroring ui/theme.dart in the kitchen app. */
const KDS_BRAND_FALLBACK = {
  bg: '#111111',
  accent: '#a5c715',
  name: 'Vesopa Kitchen',
};

/** What the venue calls a station, or its slot number. */
function kdsLabel(station) {
  const named = String(kdsSettings['printer_name_' + station] || '').trim();
  return named || station.toUpperCase().replace('KP', 'KP ');
}

async function loadKitchen() {
  // The station names and the delivery modes are on the same row, so one fetch
  // answers both — and reading it here rather than reusing whatever loadIdle()
  // last left in `idleState` means this page is correct when it is the first
  // one opened.
  const [settings, users, screens, routing, branding] = await Promise.all([
    api('/till-settings'),
    api('/kitchen/users'),
    api('/kitchen/screens'),
    // How many products point at each station. Without it the six toggles
    // below are unlabelled guesses — see the note on the route.
    api('/kitchen/routing'),
    api('/kitchen/branding'),
  ]);
  // A login without the dashboard permission cannot list sites; its kitchens
  // then simply show no site picker.
  kdsSites = await api('/till-sites').then((r) => r.sites || []).catch(() => []);
  kdsSettings = settings;
  kdsUsers = users;
  kdsScreens = screens;
  kdsRouting = routing;
  kdsBranding = { ...branding };
  kdsBrandingSaved = { ...branding };

  renderKitchenModes();
  renderKitchenUsers();
  renderKitchenScreens();
  kdsFillBranding();
  kdsBindBranding();
  await refreshKitchenBoard();

  // The board is a live view, so it keeps itself current while the page is
  // open. It stops itself the moment the view changes — see the guard in
  // refreshKitchenBoard — so a manager who navigates away is not polling the
  // kitchen all afternoon.
  clearInterval(kdsBoardTimer);
  kdsBoardTimer = setInterval(refreshKitchenBoard, 10000);
}

function renderKitchenModes() {
  const box = $('kitchen-modes');
  if (!box) return;

  box.innerHTML = KDS_STATIONS.map((station) => {
    const current = kdsSettings['kitchen_mode_' + station] || 'printer';
    const slot = station.toUpperCase().replace('KP', 'KP ');
    const buttons = KDS_MODES.map(([value, label, hint]) =>
      '<button type="button" class="seg-btn' +
      (current === value ? ' active' : '') +
      '" data-mode="' + value + '" title="' + esc(hint) + '">' + label +
      '</button>'
    ).join('');

    // What actually points here, and whether that is going anywhere.
    const routed = (kdsRouting.counts || {})[station] || 0;
    let note = '<span class="muted small">' + slot + '</span>';
    if (routed > 0) {
      note += '<span class="kds-routed">' + routed + ' product' +
        (routed === 1 ? '' : 's') + '</span>';
    }

    // The exact shape of the fault this page could not explain: a station
    // every product on the menu points at, still set to paper. Said plainly,
    // because a manager reading "Printer" has no way to know it is wrong.
    const stranded = routed > 0 && current === 'printer';

    return '<div class="kds-mode-row' + (stranded ? ' kds-stranded' : '') + '">' +
      '<div class="kds-mode-name">' + esc(kdsLabel(station)) + note + '</div>' +
      '<div class="seg kds-mode-seg" data-station="' + station + '">' +
        buttons + '</div>' +
    '</div>';
  }).join('');
}

function renderKitchenUsers() {
  const box = $('kitchen-users');
  if (!box) return;

  if (kdsUsers.length === 0) {
    box.innerHTML = '<p class="muted small">No kitchen logins yet. ' +
      'A screen cannot sign in until there is one.</p>';
    return;
  }

  box.innerHTML =
    '<table class="table"><thead><tr>' +
      '<th>Login</th><th>Name</th><th>Last used</th><th>Active</th><th></th>' +
    '</tr></thead><tbody>' +
    kdsUsers.map((u) =>
      '<tr>' +
        '<td><strong>' + esc(u.username) + '</strong></td>' +
        '<td>' + esc(u.display_name || '—') + '</td>' +
        '<td class="muted small">' +
          (u.last_seen_at ? date(u.last_seen_at) : 'Never') + '</td>' +
        '<td>' + (u.active ? 'Yes' : 'No') + '</td>' +
        '<td class="right">' +
          iconBtn('edit', 'Edit', 'data-kds-user-edit="' + u.id + '"') +
          iconBtn('del', 'Delete', 'data-kds-user-del="' + u.id + '"', 'danger') +
        '</td>' +
      '</tr>'
    ).join('') +
    '</tbody></table>';

  // This table lives inside a div rather than straight in a card, so it never
  // got the card's own horizontal scroll either — on a phone it simply ran out
  // of the side of the panel. Re-rendered on every add, edit and delete, so it
  // cannot rely on the pass render() makes when the view first opens.
  cardsOnPhone(box.querySelector('table'));
}

/**
 * Screen sizes for kitchen screens on TVs (2026-10-17). The kitchen app turns
 * a preset into a scale from the panel's resolution, so the same preset looks
 * the same on an HD or a 4K TV of that size.
 */
const KDS_TV_SIZES = [
  ['auto', 'Auto (fits the screen)'],
  ['monitor', 'Monitor or tablet (up to 27")'],
  ['tv32', '32" TV'],
  ['tv43', '43" TV'],
  ['tv55', '50–55" TV'],
  ['tv65', '65" TV'],
  ['tv75', '75" TV'],
  ['tv100', '85–100" TV'],
];
const kdsSizeLabel = (v) => (KDS_TV_SIZES.find((x) => x[0] === v) || [v, v])[1];

/** The venue's default size and touch, which every screen uses unless set. */
function kdsDisplayDefaultHtml() {
  const b = kdsBranding || {};
  return '<div class="kds-display-default card" style="padding:12px 14px;margin-bottom:12px">' +
    '<strong>Screen size and touch</strong>' +
    '<p class="muted small" style="margin:4px 0 10px">For every kitchen screen ' +
    'that has no size of its own, including the built-in all-stations board. ' +
    'The till can change these too (Functions › Kitchen screen), for screens ' +
    'that cannot be touched.</p>' +
    '<div style="display:flex;gap:12px;flex-wrap:wrap;align-items:flex-end">' +
      '<label class="small">Size<br><select id="kds-def-size">' +
        KDS_TV_SIZES.map(([v, l]) => '<option value="' + v + '"' +
          (v === (b.tvSize || 'auto') ? ' selected' : '') + '>' + esc(l) + '</option>').join('') +
      '</select></label>' +
      '<label class="small">Zoom %<br><input id="kds-def-zoom" type="number" min="50" max="300" step="5" style="width:90px" value="' +
        (Number(b.zoom) || 100) + '"></label>' +
      '<label class="small">Touch screen<br><select id="kds-def-touch">' +
        '<option value="1"' + (b.touch !== false ? ' selected' : '') + '>Yes, staff tap it</option>' +
        '<option value="0"' + (b.touch === false ? ' selected' : '') + '>No, run it from the till</option>' +
      '</select></label>' +
      '<button class="btn primary small" id="kds-def-save" type="button">Save</button>' +
    '</div>' +
    // Kitchen widgets (2026-10-17): along the top of every screen, all off
    // unless turned on. The till's Kitchen Screen key sets the same.
    '<div style="margin-top:12px"><strong class="small">Kitchen widgets</strong>' +
      '<div style="display:flex;gap:14px;flex-wrap:wrap;margin-top:6px">' +
      KDS_TILES.map(([v, l]) => '<label class="small" style="display:flex;gap:6px;align-items:center">' +
        '<input type="checkbox" class="kds-def-tile" value="' + v + '"' +
        ((b.tiles || []).includes(v) ? ' checked' : '') + '> ' + esc(l) + '</label>').join('') +
      '</div>' +
      '<label class="small" style="display:block;margin-top:8px">Note from the front (shown by the note widget)<br>' +
        '<input id="kds-def-note" type="text" maxlength="160" style="width:100%;max-width:420px" placeholder="86 salmon" value="' +
        esc(b.note || '') + '"></label>' +
    '</div></div>';
}

const KDS_TILES = [
  ['clock', 'Clock'],
  ['open', 'Open orders'],
  ['late', 'Late orders'],
  ['oldest', 'Oldest order'],
  ['average', 'Average time (last hour)'],
  ['allday', 'All day: items still to make'],
  ['note', 'Note from the front'],
];

document.addEventListener('click', async (e) => {
  if (!e.target.closest('#kds-def-save')) return;
  const button = e.target.closest('#kds-def-save');
  button.disabled = true;
  try {
    const saved = await api('/kitchen/branding', {
      method: 'PUT',
      body: JSON.stringify({
        tvSize: $('kds-def-size').value,
        zoom: Number($('kds-def-zoom').value) || 100,
        touch: $('kds-def-touch').value === '1',
        tiles: [...document.querySelectorAll('.kds-def-tile:checked')].map((x) => x.value),
        note: $('kds-def-note').value,
      }),
    });
    const keep = { tvSize: saved.tvSize, zoom: saved.zoom, touch: saved.touch, tiles: saved.tiles, note: saved.note };
    kdsBranding = { ...kdsBranding, ...keep };
    kdsBrandingSaved = { ...kdsBrandingSaved, ...keep };
    toast('Saved. The kitchen screens redraw now.');
    renderKitchenScreens();
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    button.disabled = false;
  }
});

/** The sites a kitchen cooks for, by name; every site when none are chosen. */
function kdsSitesLabel(ids) {
  const names = (ids || [])
    .map((id) => kdsSites.find((x) => Number(x.id) === Number(id)))
    .filter(Boolean)
    .map((x) => esc(x.name));
  return names.length ? names.join(', ') : '<span class="muted">Every site</span>';
}

function renderKitchenScreens() {
  const box = $('kitchen-screens');
  if (!box) return;

  if (kdsScreens.length === 0) {
    box.innerHTML = kdsDisplayDefaultHtml() +
      '<p class="muted small">No named screens. Every kitchen ' +
      'screen shows all six stations until you add one — which is exactly ' +
      'right for a kitchen with a single screen.</p>';
    return;
  }

  box.innerHTML = kdsDisplayDefaultHtml() +
    '<table class="table"><thead><tr>' +
      '<th>Screen</th><th>Stations</th>' + (kdsSites.length ? '<th>Sites</th>' : '') + '<th>Amber / red</th>' +
      '<th>Recall</th><th>Size</th><th></th>' +
    '</tr></thead><tbody>' +
    kdsScreens.map((s) =>
      '<tr>' +
        '<td><strong>' + esc(s.name) + '</strong></td>' +
        '<td>' + (s.stations.length
          ? esc(s.stations.map(kdsLabel).join(', '))
          : '<span class="muted">Every station</span>') + '</td>' +
        (kdsSites.length ? '<td>' + kdsSitesLabel(s.sites) + '</td>' : '') +
        '<td class="muted small">' + Math.round(s.warn_seconds / 60) + 'm / ' +
          Math.round(s.late_seconds / 60) + 'm</td>' +
        '<td class="muted small">' + s.recall_minutes + 'm</td>' +
        '<td class="muted small">' + (s.tv_size
          ? esc(kdsSizeLabel(s.tv_size)) + (s.zoom_percent ? ' · ' + s.zoom_percent + '%' : '')
          : 'Venue default') +
          (s.touch === 0 ? ' · no touch' : '') + '</td>' +
        '<td class="right">' +
          '<button class="btn ghost small" data-kds-screen-edit="' + s.id +
            '">Edit</button> ' +
          '<button class="btn ghost small" data-kds-screen-del="' + s.id +
            '">Delete</button>' +
        '</td>' +
      '</tr>'
    ).join('') +
    '</tbody></table>';

  cardsOnPhone(box.querySelector('table'));
}

/**
 * The live board.
 *
 * Read-only, and deliberately: bumping an order is a decision made by somebody
 * who can see the plate. This exists to answer "is the kitchen actually getting
 * these?", which is the first question anybody asks after moving a station onto
 * a screen, and which otherwise means walking into the kitchen.
 */
async function refreshKitchenBoard() {
  const box = $('kitchen-board');
  if (!box || currentView !== 'kitchen') {
    clearInterval(kdsBoardTimer);
    kdsBoardTimer = null;
    return;
  }

  try {
    // The back office's own view of the board. A separate path from the one
    // the screens use — see the note in src/kitchen.js, where sharing it would
    // have put this router's auth in front of every kitchen screen's fetch.
    const data = await api('/kitchen/monitor?minutes=30');
    const now = new Date(data.serverTime).getTime();
    const open = data.tickets.filter((t) =>
      t.stations.some((s) => s.status !== 'done')
    );

    $('kitchen-board-status').textContent = open.length === 0
      ? 'Nothing outstanding'
      : open.length + ' open · updated ' + time(data.serverTime);

    if (open.length === 0) {
      box.innerHTML = '<p class="muted small">Nothing is waiting in the ' +
        'kitchen. Orders appear here the moment a till rings up something ' +
        'routed to a station set to Screen or Both.</p>';
      return;
    }

    box.innerHTML = open.map((t) => {
      const minutes = Math.max(
        0,
        Math.round((now - new Date(t.placedAt).getTime()) / 60000)
      );
      const lines = t.lines.map((l) =>
        '<div class="kds-ticket-line">' +
          '<span class="kds-qty">' + esc(String(l.quantity)) + '</span>' +
          '<span>' + esc(l.name) + '</span>' +
          (l.note ? '<em class="kds-note">' + esc(l.note) + '</em>' : '') +
        '</div>'
      ).join('');
      const waiting = t.stations
        .filter((s) => s.status !== 'done')
        .map((s) => kdsLabel(s.station))
        .join(', ');

      return '<div class="kds-ticket">' +
        '<div class="kds-ticket-head">' +
          '<strong>' +
            esc(t.tableNumber ? 'Table #' + t.tableNumber : 'Counter') +
          '</strong>' +
          '<span class="muted small">' + minutes + 'm · ' +
            esc(t.staffName || '') + '</span>' +
        '</div>' + lines +
        '<div class="muted small">' + esc(waiting) + '</div>' +
      '</div>';
    }).join('');
  } catch (err) {
    $('kitchen-board-status').textContent = 'Could not read the board';
    box.innerHTML = '<p class="muted small">' + esc(err.message) + '</p>';
  }
}

// ---- Branding -------------------------------------------------------------
//
// What the venue's screens call themselves and what they show while starting
// up. Venue-wide, and stored beside the receipt branding but never on the same
// columns — restyling a kitchen screen must not restyle a customer's VAT
// receipt. See schema_kitchen_branding.sql.

let kdsBrandingBound = false;

/** Wired once; the view is re-rendered on every navigation. */
function kdsBindBranding() {
  if (kdsBrandingBound) return;
  kdsBrandingBound = true;

  document.querySelectorAll('[data-kb]').forEach((el) => {
    const key = el.dataset.kb;
    const event = el.type === 'checkbox' || el.type === 'color' ? 'change' : 'input';
    el.addEventListener(event, () => {
      if (el.type === 'checkbox') kdsBranding[key] = el.checked;
      else if (el.type === 'number') kdsBranding[key] = Number(el.value);
      else kdsBranding[key] = el.value;
      kdsRenderSplashPreview();
    });
  });

  $('kitchen-logo-pick').addEventListener('click', () => $('kitchen-logo-file').click());
  $('kitchen-logo-file').addEventListener('change', kdsUploadLogo);
  $('kitchen-logo-clear').addEventListener('click', () => {
    // Null, not '': the screen falls back to the receipt logo and then to the
    // built-in mark, so "Remove" means "stop overriding" rather than "show
    // nothing at all".
    kdsBranding.logoUrl = null;
    kdsFillBranding();
  });

  $('kitchen-colours-clear').addEventListener('click', () => {
    kdsBranding.splashBg = '';
    kdsBranding.accent = '';
    kdsFillBranding();
  });

  $('kitchen-branding-save').addEventListener('click', kdsSaveBranding);
  $('kitchen-branding-reset').addEventListener('click', () => {
    kdsBranding = { ...kdsBrandingSaved };
    kdsFillBranding();
  });
}

function kdsFillBranding() {
  document.querySelectorAll('[data-kb]').forEach((el) => {
    const value = kdsBranding[el.dataset.kb];
    if (el.type === 'checkbox') el.checked = !!value;
    else if (el.type === 'color') {
      // A colour input has no empty state — it shows black for '' and a manager
      // reads that as a choice they made. Show the fallback instead, so the
      // swatch always says what the screen will actually do.
      el.value = value || (el.dataset.kb === 'accent'
        ? KDS_BRAND_FALLBACK.accent
        : KDS_BRAND_FALLBACK.bg);
    } else el.value = value ?? '';
  });

  const preview = $('kitchen-logo-preview');
  if (preview) {
    preview.innerHTML = kdsBranding.logoUrl
      ? '<img src="' + esc(kdsBranding.logoUrl) + '" alt="Kitchen screen logo">'
      : '<span class="muted small">No logo</span>';
  }

  kdsRenderSplashPreview();
}

/** The wall's start screen, as this venue has it configured. */
function kdsRenderSplashPreview() {
  const box = $('kitchen-splash-preview');
  if (!box) return;

  const bg = kdsBranding.splashBg || KDS_BRAND_FALLBACK.bg;
  const accent = kdsBranding.accent || KDS_BRAND_FALLBACK.accent;
  const name = (kdsBranding.appName || '').trim() || KDS_BRAND_FALLBACK.name;
  const tagline = (kdsBranding.tagline || '').trim();

  box.style.background = bg;
  box.style.color = kdsInkOn(bg);

  if (!kdsBranding.splashEnabled) {
    box.innerHTML =
      '<span class="small" style="opacity:.7">' +
      'The start screen is switched off — screens go straight to the board.</span>';
    return;
  }

  const mark = kdsBranding.logoUrl
    ? '<img class="kds-splash-mark" src="' + esc(kdsBranding.logoUrl) + '" alt="">'
    : '<span class="kds-splash-mark" style="background:' + esc(accent) +
      ';color:' + esc(kdsInkOn(accent)) + '">V</span>';

  box.innerHTML =
    mark +
    '<div class="kds-splash-name">' + esc(name) + '</div>' +
    (tagline ? '<div class="kds-splash-tagline">' + esc(tagline) + '</div>' : '') +
    '<div class="kds-splash-rule" style="background:' + esc(accent) + '"></div>' +
    (kdsBranding.showPoweredBy
      ? '<div class="kds-splash-powered">POWERED BY VESOPA</div>'
      : '');
}

/**
 * Readable ink for a chosen background.
 *
 * The same rule the app uses (`Kds.inkOn` in ui/theme.dart): pick the
 * higher-contrast of the two rather than guessing from brightness. A manager
 * who picks lime as a background should see the preview go dark, because that
 * is what the wall will do.
 */
function kdsInkOn(hex) {
  const rgb = String(hex || '').replace('#', '');
  if (rgb.length !== 6) return '#ffffff';
  const channel = (i) => {
    const c = parseInt(rgb.slice(i * 2, i * 2 + 2), 16) / 255;
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  };
  const l = 0.2126 * channel(0) + 0.7152 * channel(1) + 0.0722 * channel(2);
  return (l + 0.05) / 0.05 > 1.05 / (l + 0.05) ? '#10130a' : '#ffffff';
}

async function kdsUploadLogo(event) {
  const file = event.target.files && event.target.files[0];
  if (!file) return;

  const body = new FormData();
  body.append('image', file);
  try {
    // FormData sets its own multipart boundary, so the JSON content-type that
    // api() adds must not be used here. Same endpoint the receipt designer
    // uploads to — it stores a file and hands back a URL, and says nothing
    // about what the picture is for.
    const res = await fetch('/api/branding/logo', {
      method: 'POST',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body,
    });
    if (!res.ok) {
      throw new Error((await res.json().catch(() => ({}))).error || 'Upload failed');
    }
    const { url } = await res.json();
    kdsBranding.logoUrl = url;
    kdsFillBranding();
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    // Cleared so choosing the same file twice in a row still fires a change.
    event.target.value = '';
  }
}

async function kdsSaveBranding() {
  const button = $('kitchen-branding-save');
  button.disabled = true;
  try {
    const saved = await api('/kitchen/branding', {
      method: 'PUT',
      body: JSON.stringify({
        splashEnabled: !!kdsBranding.splashEnabled,
        splashMs: Number(kdsBranding.splashMs) || 0,
        appName: kdsBranding.appName || '',
        tagline: kdsBranding.tagline || '',
        logoUrl: kdsBranding.logoUrl || '',
        splashBg: kdsBranding.splashBg || '',
        accent: kdsBranding.accent || '',
        showPoweredBy: !!kdsBranding.showPoweredBy,
      }),
    });
    // Redrawn from what came back rather than from what was sent: the server
    // clamps the hold and drops a colour it could not parse, and a manager
    // should be looking at the value the screens will actually use.
    kdsBranding = { ...saved };
    kdsBrandingSaved = { ...saved };
    kdsFillBranding();
    button.textContent = 'Saved ✓';
    setTimeout(() => { button.textContent = 'Save branding'; }, 1500);
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    button.disabled = false;
  }
}

// ---- Editing --------------------------------------------------------------

document.addEventListener('click', async (e) => {
  // Delivery mode. Held locally until Save, so a manager can set all six and
  // send one write — six separate saves would broadcast six till-settings
  // reloads to every terminal in the venue.
  const modeButton = e.target.closest && e.target.closest('.kds-mode-seg button');
  if (modeButton) {
    const station = modeButton.closest('.kds-mode-seg').dataset.station;
    kdsSettings['kitchen_mode_' + station] = modeButton.dataset.mode;
    renderKitchenModes();
    return;
  }

  if (e.target.id === 'kitchen-save-modes') {
    const button = e.target;
    button.disabled = true;
    try {
      const body = {};
      for (const station of KDS_STATIONS) {
        body['kitchen_mode_' + station] =
          kdsSettings['kitchen_mode_' + station] || 'printer';
      }
      kdsSettings = await api('/till-settings', {
        method: 'PUT',
        body: JSON.stringify(body),
      });
      renderKitchenModes();
      button.textContent = 'Saved ✓';
      setTimeout(() => { button.textContent = 'Save delivery'; }, 1500);
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      button.disabled = false;
    }
    return;
  }

  if (e.target.id === 'kitchen-user-add') return kdsEditUser(null);

  if (e.target.dataset && e.target.dataset.kdsUserEdit) {
    const id = e.target.dataset.kdsUserEdit;
    return kdsEditUser(kdsUsers.find((u) => String(u.id) === id));
  }

  if (e.target.dataset && e.target.dataset.kdsUserDel) {
    const id = e.target.dataset.kdsUserDel;
    const user = kdsUsers.find((u) => String(u.id) === id);
    if (!user) return;
    // Named in the prompt, because these are short and similar and deleting
    // the wrong one blinds a kitchen mid-service.
    if (!await confirmDialog('Delete the kitchen login "' + user.username + '"? ' +
        'Any screen signed in with it stops working.')) return;
    await api('/kitchen/users/' + user.id, { method: 'DELETE' });
    return loadKitchen();
  }

  if (e.target.id === 'kitchen-screen-add') return kdsEditScreen(null);

  if (e.target.dataset && e.target.dataset.kdsScreenEdit) {
    const id = e.target.dataset.kdsScreenEdit;
    return kdsEditScreen(kdsScreens.find((s) => String(s.id) === id));
  }

  if (e.target.dataset && e.target.dataset.kdsScreenDel) {
    const id = e.target.dataset.kdsScreenDel;
    const screen = kdsScreens.find((s) => String(s.id) === id);
    if (!screen) return;
    if (!await confirmDialog('Delete the screen "' + screen.name + '"? Any machine set ' +
        'to it falls back to showing every station.')) return;
    await api('/kitchen/screens/' + screen.id, { method: 'DELETE' });
    return loadKitchen();
  }
});

/**
 * The kitchen-login editor.
 *
 * A form in a modal, like every other editor in this back office. It used to
 * be three `prompt()` calls in a row, and that is why nothing could be added:
 * a browser that has been asked to stop showing dialogs — Chrome offers the
 * tick box on the *second* one, which is exactly where a three-prompt chain
 * puts it — makes every later `prompt()` return null instantly. The function
 * then returned at its first `if (x === null) return;` and did nothing at all,
 * and the `toast()` that would have explained was suppressed by the same
 * setting. Silent, permanent, and un-recoverable without clearing site data.
 *
 * The username is settable only on create. It is what somebody types into a
 * screen on a wall, and the server has never accepted a change to it — a
 * renamed login would sign out a kitchen with no warning.
 */
function kdsEditUser(user) {
  const fields = [];

  if (!user) {
    fields.push({
      name: 'username',
      label: 'Login — short, lower case, no spaces. Typed on glass with a finger.',
      required: true,
      value: '',
    });
  }

  fields.push(
    {
      name: 'display_name',
      label: 'Name for it, shown on the screen’s info panel (optional)',
      value: user ? user.display_name || '' : '',
    },
    {
      // Deliberately not type="password". The manager setting this has to read
      // it back to write it on a card for the kitchen, and it is a shared
      // login for a screen on a wall rather than anybody's personal password.
      // The old prompt() showed it in clear too.
      name: 'password',
      label: user
        ? 'New password — leave blank to keep the current one'
        : 'Password — at least 4 characters',
      value: '',
    }
  );

  if (user) {
    fields.push({
      name: 'active',
      label: 'Active — a screen cannot sign in while this is off',
      type: 'checkbox',
      value: user.active ? 1 : 0,
    });
  }

  modal(user ? 'Kitchen login — ' + user.username : 'New kitchen login', fields,
    async (data) => {
      if (user) {
        const body = {
          display_name: data.display_name,
          active: data.active === '1',
        };
        // Blank means "leave it alone". Sending an empty string would be a
        // password change to nothing, which the server rejects — but only
        // after the manager thought they had merely renamed the login.
        if (data.password) body.password = data.password;
        await api('/kitchen/users/' + user.id, {
          method: 'PUT',
          body: JSON.stringify(body),
        });
      } else {
        await api('/kitchen/users', {
          method: 'POST',
          body: JSON.stringify({
            username: data.username,
            password: data.password,
            display_name: data.display_name,
          }),
        });
      }
    });
}

/**
 * The screen editor. Five chained prompts before, for the same reason.
 *
 * Columns and sound are on the form now. They are stored per screen and were
 * previously settable from nowhere at all — the old dialog sent whatever the
 * row already held, so a screen created with the defaults kept them forever.
 */
function kdsEditScreen(screen) {
  const stationOptions = KDS_STATIONS.map((s) => ({
    value: s,
    label: kdsLabel(s),
  }));

  modal(screen ? 'Screen — ' + screen.name : 'New screen', [
    {
      name: 'name',
      label: 'What this screen is called — Grill, Pass, Bar',
      required: true,
      value: screen ? screen.name : '',
    },
    {
      name: 'stations',
      label: 'Stations it shows — none ticked means every station, which is ' +
        'what a one-screen kitchen wants',
      type: 'stations',
      options: stationOptions,
      value: screen ? screen.stations.join(',') : '',
    },
    ...(kdsSites.length ? [{
      // 2026-11-04: a venue with four sites may run two or three kitchens.
      name: 'sites',
      label: 'Sites it cooks for — orders from these sites’ tills. None ticked ' +
        'means every site',
      type: 'stations',
      options: kdsSites.map((x) => ({ value: String(x.id), label: x.name })),
      value: screen && screen.sites ? screen.sites.join(',') : '',
    }] : []),
    {
      name: 'warn_minutes',
      label: 'Minutes before an order turns amber',
      type: 'number',
      value: screen ? Math.round(screen.warn_seconds / 60) : 8,
    },
    {
      name: 'late_minutes',
      label: 'Minutes before it turns red and starts pulsing',
      type: 'number',
      value: screen ? Math.round(screen.late_seconds / 60) : 15,
    },
    {
      name: 'recall_minutes',
      label: 'Minutes a completed order stays recallable',
      type: 'number',
      value: screen ? screen.recall_minutes : 60,
    },
    {
      name: 'columns_count',
      label: 'Columns — 0 for as many as fit, which suits most panels',
      type: 'number',
      value: screen ? screen.columns_count : 0,
    },
    {
      name: 'sound',
      label: 'Chime when an order lands',
      type: 'checkbox',
      value: screen ? screen.sound : 1,
    },
    {
      name: 'tv_size',
      label: 'Screen size — for a TV across the kitchen',
      type: 'select',
      options: [{ value: '', label: 'Venue default' }]
        .concat(KDS_TV_SIZES.map(([v, l]) => ({ value: v, label: l }))),
      value: screen && screen.tv_size ? screen.tv_size : '',
    },
    {
      name: 'zoom_percent',
      label: 'Zoom % on top of the size — blank for the venue default',
      type: 'number',
      value: screen && screen.zoom_percent ? screen.zoom_percent : '',
    },
    {
      name: 'touch',
      label: 'Touch screen',
      type: 'select',
      options: [
        { value: '', label: 'Venue default' },
        { value: '1', label: 'Yes, staff tap it' },
        { value: '0', label: 'No, run it from the till' },
      ],
      value: screen && screen.touch != null ? String(screen.touch) : '',
    },
  ], async (data) => {
    // A checkbox set of one submits a string, a set of several an array, and
    // a set of none does not submit at all — so all three are normalised here
    // rather than trusted. None ticked is meaningful: it means every station.
    const stations = data.stations === undefined
      ? []
      : [].concat(data.stations);

    await api(screen ? '/kitchen/screens/' + screen.id : '/kitchen/screens', {
      method: screen ? 'PUT' : 'POST',
      body: JSON.stringify({
        name: data.name,
        stations: stations,
        ...(kdsSites.length
          ? { sites: data.sites === undefined ? [] : [].concat(data.sites).map(Number) }
          : {}),
        warn_seconds: Math.round(Number(data.warn_minutes) * 60),
        late_seconds: Math.round(Number(data.late_minutes) * 60),
        recall_minutes: Math.round(Number(data.recall_minutes)),
        columns_count: Math.round(Number(data.columns_count)) || 0,
        // The server reads `false` and nothing else as off, so the hidden
        // field's "0" has to become a boolean before it is sent.
        sound: data.sound === '1',
        tv_size: data.tv_size || null,
        zoom_percent: data.zoom_percent ? Math.round(Number(data.zoom_percent)) : null,
        touch: data.touch === '' || data.touch === undefined ? null : data.touch === '1',
      }),
    });
  });
}

// ---- Catalogue import -----------------------------------------------------

/**
 * Bringing departments, sub departments and products in from a spreadsheet.
 *
 * The shape of the screen is the shape of the promise: download the template,
 * upload the file, **check**, and only then import. Check is not optional
 * decoration — the Import button stays disabled until one has run against the
 * file currently chosen, because an import is the one action in the back office
 * that can rewrite a whole catalogue and it should never be one click away from
 * a file nobody has read.
 *
 * Choosing a different file disarms Import again, so a check run against one
 * spreadsheet can never authorise a different one.
 *
 * See vesopa_server/src/imports.js for what the server does with it.
 */
function loadImport() {
  const file = $('import-file');
  const check = $('import-check');
  const apply = $('import-apply');
  const result = $('import-result');

  // Bound once. `loadImport` runs on every visit to the view, and a second set
  // of listeners would run every action twice — which on the Import button
  // means importing the file twice.
  if (!file.dataset.bound) {
    file.dataset.bound = '1';

    $('import-template').addEventListener('click', importTemplate);
    $('import-view')?.addEventListener('click', () => importTemplateView('/import/template', 'Products template', importTemplate));

    file.addEventListener('change', () => {
      check.disabled = !file.files.length;
      // A new file has not been checked, whatever the last one's result was.
      apply.disabled = true;
      result.hidden = true;
      showPickedFile(file, 'import-picked');
    });

    check.addEventListener('click', () => importRun(false));
    apply.addEventListener('click', () => importRun(true));
  }

  check.disabled = !file.files.length;
  apply.disabled = true;
  result.hidden = true;
  showPickedFile(file, 'import-picked');
}

/**
 * The customer import (2026-10-05), wired the same way as the catalogue's
 * above: a new file disarms Import until it has been checked.
 * See vesopa_server/src/customer_import.js.
 */
// The Customers page's own way in, so nobody has to know imports live under Import.
// Guarded: the editor tests load this file where there is no document.
if (typeof document !== 'undefined') {
  document.addEventListener('click', (e) => {
    if (!e.target.closest('#import-customers')) return;
    document.querySelector('.nav[data-view="import"]')?.click();
    setTimeout(() => $('cimport-template')?.scrollIntoView({ behavior: 'smooth', block: 'center' }), 50);
  });
}

function loadCustomerImport() {
  const file = $('cimport-file');
  if (!file) return;
  const check = $('cimport-check');
  const apply = $('cimport-apply');
  const result = $('cimport-result');
  if (!file.dataset.bound) {
    file.dataset.bound = '1';
    $('cimport-template').addEventListener('click', customerImportTemplate);
    $('cimport-view')?.addEventListener('click', () => importTemplateView('/import/customers/template', 'Customers template', customerImportTemplate));
    file.addEventListener('change', () => {
      check.disabled = !file.files.length;
      apply.disabled = true;
      result.hidden = true;
      showPickedFile(file, 'cimport-picked');
    });
    check.addEventListener('click', () => customerImportRun(false));
    apply.addEventListener('click', () => customerImportRun(true));
  }
  check.disabled = !file.files.length;
  apply.disabled = true;
  result.hidden = true;
  showPickedFile(file, 'cimport-picked');
}

/**
 * The template on the page, sheet by sheet, before downloading it (owner,
 * 2026-12-11: "View button opens implicitly and download button downloads the
 * editable sample"). The server reads the very workbook Download gives.
 */
async function importTemplateView(path, title, download) {
  let data;
  try {
    data = await api(`${path}?view=1`);
  } catch (e) {
    return toast(e.message || 'The template could not be opened.', 'error');
  }
  const sheets = (data && data.sheets) || [];
  const back = document.createElement('div');
  back.className = 'modal-back v2-howto-back';
  const box = document.createElement('div');
  box.className = 'modal tpl-sheet';
  box.setAttribute('role', 'dialog');
  box.setAttribute('aria-modal', 'true');
  const draw = (i) => {
    const sh = sheets[i] || { rows: [] };
    const [head = [], ...rows] = sh.rows;
    box.innerHTML = `<h3>${esc(title)}</h3>
      ${sheets.length > 1 ? `<div class="tpl-tabs">${sheets.map((x, j) => `<button type="button" data-tpl="${j}" aria-pressed="${j === i}">${esc(x.name)}</button>`).join('')}</div>` : ''}
      <div class="tpl-scroll"><table><thead><tr>${head.map((h) => `<th>${esc(h)}</th>`).join('')}</tr></thead>
        <tbody>${rows.map((r) => `<tr>${r.map((c) => `<td title="${esc(c)}">${esc(c)}</td>`).join('')}</tr>`).join('') || `<tr><td colspan="${Math.max(1, head.length)}" class="muted">No example rows.</td></tr>`}</tbody></table></div>
      <div class="modal-actions"><button type="button" class="btn ghost" data-tpl-close>Close</button><button type="button" class="btn primary" data-tpl-dl>Download</button></div>`;
  };
  draw(0);
  box.addEventListener('click', (e) => {
    const t = e.target.closest('[data-tpl], [data-tpl-close], [data-tpl-dl]');
    if (!t) return;
    if (t.dataset.tpl !== undefined) return draw(Number(t.dataset.tpl));
    back.remove();
    if (t.hasAttribute('data-tpl-dl')) download();
  });
  back.addEventListener('click', (e) => { if (e.target === back) back.remove(); });
  back.append(box);
  document.body.append(back);
}

async function customerImportTemplate() {
  const button = $('cimport-template');
  button.disabled = true;
  try {
    const res = await fetch('/api/import/customers/template', {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (res.status === 401) return signOut();
    if (!res.ok) throw new Error('The template could not be built.');
    const url = URL.createObjectURL(await res.blob());
    const link = document.createElement('a');
    link.href = url;
    link.download = 'vesopa-customers-template.xlsx';
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 0);
  } catch (e) {
    toast(e.message || 'The template could not be downloaded.', 'error');
  } finally {
    button.disabled = false;
  }
}

async function customerImportRun(commit) {
  const input = $('cimport-file');
  if (!input.files.length) return;
  const check = $('cimport-check');
  const apply = $('cimport-apply');
  check.disabled = true;
  apply.disabled = true;
  const form = new FormData();
  form.append('file', input.files[0]);
  try {
    const res = await fetch(commit ? '/api/import/customers' : '/api/import/customers/preview', {
      method: 'POST',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
      body: form,
    });
    if (res.status === 401) return signOut();
    const body = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(body.error || 'That file could not be read.');
    customerImportRender(body, commit);
    if (body.applied) {
      input.value = '';
      apply.disabled = true;
      check.disabled = true;
      toast(`${body.summary.created + body.summary.updated} customers imported.`);
    } else {
      apply.disabled = body.blocked || !body.rows;
    }
  } catch (e) {
    toast(e.message, 'error');
    apply.disabled = true;
  } finally {
    check.disabled = !input.files.length;
  }
}

function customerImportRender(body, commit) {
  $('cimport-result').hidden = false;
  const past = body.applied;
  $('cimport-result-title').textContent = past
    ? 'What this file changed'
    : body.blocked ? 'This file cannot be imported yet' : 'What this file would do';
  const s = body.summary || {};
  const parts = [];
  if (s.created) parts.push(`<li><strong>${s.created}</strong> new ${s.created === 1 ? 'customer' : 'customers'}</li>`);
  if (s.updated) parts.push(`<li><strong>${s.updated}</strong> already here, ${past ? 'updated' : 'to update'}</li>`);
  if (s.repeated) parts.push(`<li><strong>${s.repeated}</strong> listed twice in the file${past ? '' : ' (the later row wins)'}</li>`);
  if (s.points) parts.push(`<li><strong>${Number(s.points).toLocaleString('en-GB')}</strong> points in balances</li>`);
  $('cimport-summary').innerHTML = parts.length
    ? `<ul class="import-summary">${parts.join('')}</ul>`
    : '<p class="muted small">There is nobody in this file to import.</p>';
  const problems = [];
  if ((body.unknownColumns || []).length) {
    problems.push(`<p class="muted small">${esc(body.unknownColumns.join(', '))} ` +
      `${body.unknownColumns.length === 1 ? 'is a column' : 'are columns'} we do not import. Everything else was read.</p>`);
  }
  if ((body.errors || []).length) {
    problems.push('<ul class="import-errors">' +
      body.errors.map((e) => `<li>Row ${e.row}: ${esc(e.message)}</li>`).join('') + '</ul>');
  }
  if (body.blocked) {
    problems.push('<p class="muted small">Nothing has been written. Fix the rows above and upload the file again.</p>');
  } else if (!commit && !past) {
    problems.push('<p class="muted small">Nothing has been written yet. Press Import to apply it.</p>');
  }
  $('cimport-problems').innerHTML = problems.join('');
}

/**
 * Say which file was chosen, with its extension and its size.
 *
 * The platform's own control says "No file chosen" and then the bare name in
 * its own font, and on some browsers nothing at all. Somebody about to rewrite
 * a whole catalogue should be able to read back what they picked before they
 * press the button that does it.
 */
function showPickedFile(input, targetId) {
  const out = document.getElementById(targetId);
  if (!out) return;
  const f = input.files && input.files[0];
  if (!f) { out.textContent = ''; return; }
  const kb = f.size / 1024;
  const size = kb >= 1024
    ? (kb / 1024).toFixed(1) + ' MB'
    : Math.max(1, Math.round(kb)) + ' KB';
  out.innerHTML = ICONS.check
    ? `<svg viewBox="0 -960 960 960" aria-hidden="true"
            style="width:16px;height:16px;fill:var(--green);flex:0 0 auto">${ICONS.check}</svg>`
      + `<b>${esc(f.name)}</b><span class="size">${esc(size)}</span>`
    : `<b>${esc(f.name)}</b><span class="size">${esc(size)}</span>`;
}

/**
 * Download the template.
 *
 * Fetched rather than linked, because the route is behind the session token and
 * a plain `<a href>` carries no Authorization header — it would land on the
 * sign-in page and download an HTML error as "template.xlsx".
 */
async function importTemplate() {
  const button = $('import-template');
  button.disabled = true;
  try {
    const res = await fetch('/api/import/template', {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (res.status === 401) return signOut();
    if (!res.ok) throw new Error('The template could not be built.');

    const blob = await res.blob();
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = 'vesopa-catalogue-template.xlsx';
    document.body.appendChild(link);
    link.click();
    link.remove();
    // Revoked on the next turn of the event loop: revoking synchronously can
    // beat the click in some browsers and download nothing at all.
    setTimeout(() => URL.revokeObjectURL(url), 0);
  } catch (e) {
    toast(e.message || 'The template could not be downloaded.', 'error');
  } finally {
    button.disabled = false;
  }
}

/** Check the chosen file, or import it. Same request, different route. */
async function importRun(commit) {
  const input = $('import-file');
  if (!input.files.length) return;

  const check = $('import-check');
  const apply = $('import-apply');
  check.disabled = true;
  apply.disabled = true;

  const form = new FormData();
  form.append('file', input.files[0]);

  try {
    const res = await fetch(
      commit ? '/api/import/catalogue' : '/api/import/catalogue/preview',
      {
        method: 'POST',
        // No Content-Type: the browser sets it, with the multipart boundary
        // that the server cannot parse the body without.
        headers: token ? { Authorization: `Bearer ${token}` } : {},
        body: form,
      }
    );
    if (res.status === 401) return signOut();

    const body = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(body.error || 'That file could not be read.');

    importRender(body, commit);

    if (body.applied) {
      // No alert on success: the panel below now says exactly what changed,
      // which is more than "Catalogue imported" could, and one fewer dialog on
      // a page where a chain of them is how Chrome starts suppressing them.
      // Checked once and spent. Pressing Import again would apply the same
      // file a second time, which for products without a PLU means a second
      // copy of every one of them.
      input.value = '';
      apply.disabled = true;
      check.disabled = true;
    } else {
      apply.disabled = body.blocked;
    }
  } catch (e) {
    toast(e.message, 'error');
    apply.disabled = true;
  } finally {
    check.disabled = !input.files.length;
  }
}

/** The preview, or what the import did. */
function importRender(body, commit) {
  const result = $('import-result');
  result.hidden = false;

  $('import-result-title').textContent = body.applied
    ? 'What this file changed'
    : body.blocked
      ? 'This file cannot be imported yet'
      : 'What this file would do';

  const past = body.applied;
  const line = (what, counts) => {
    const repeated = counts.repeated || 0;
    if (!counts.created && !counts.updated && !repeated) return '';
    const parts = [];
    if (counts.created) {
      parts.push(`${counts.created} new`);
    }
    if (counts.updated) {
      parts.push(`${counts.updated} ${past ? 'updated' : 'to update'}`);
    }
    // Said in its own words, because it is a different thing.
    //
    // A row that repeats one earlier in the same file used to be counted as
    // "to update", which reads as "your catalogue already has these". It was
    // reported from a venue whose catalogue was empty: 510 new, 17 to update,
    // nothing in the database at all. All seventeen were products the
    // spreadsheet listed twice.
    //
    // The later row still wins — that is deliberate, and it is what somebody
    // correcting a price halfway down a sheet means — but the summary now says
    // so rather than inventing seventeen products the venue does not have.
    if (repeated) {
      parts.push(
        `${repeated} listed twice in the file${past ? '' : ' — the later row wins'}`
      );
    }
    return `<li><strong>${esc(what)}</strong> — ${esc(parts.join(', '))}</li>`;
  };

  const rows =
    line('Departments', body.summary.departments) +
    line('Sub departments', body.summary.groups) +
    line('Products', body.summary.products);

  $('import-summary').innerHTML = rows
    ? `<ul class="import-summary">${rows}</ul>`
    : '<p class="muted small">There is nothing in this file to import.</p>';

  // Problems last and in full. A heading we did not recognise is a warning
  // rather than an error — the row still imports — but it is said out loud,
  // because a venue that adds a "Supplier" column should find out now and not
  // in six months.
  const problems = [];
  for (const sheet of body.sheets) {
    if (!sheet.present) continue;
    if (sheet.unknownColumns.length) {
      problems.push(
        `<p class="muted small"><strong>${esc(sheet.sheet)}</strong>: ` +
          `${esc(sheet.unknownColumns.join(', '))} ` +
          `${sheet.unknownColumns.length === 1 ? 'is a column' : 'are columns'} ` +
          'we do not import. Everything else on the sheet was read.</p>'
      );
    }
    if (sheet.errors.length) {
      problems.push(
        `<p class="error"><strong>${esc(sheet.sheet)}</strong></p><ul class="import-errors">` +
          sheet.errors
            .map((e) => `<li>Row ${e.row}: ${esc(e.message)}</li>`)
            .join('') +
          '</ul>'
      );
    }
  }
  if (body.blocked) {
    problems.push(
      '<p class="muted small">Nothing has been written. Fix the rows above and ' +
        'upload the file again — an import is all or nothing, so half a ' +
        'catalogue can never be left behind.</p>'
    );
  } else if (!commit && !body.applied) {
    problems.push(
      '<p class="muted small">Nothing has been written yet. Press Import to apply it.</p>'
    );
  }
  $('import-problems').innerHTML = problems.join('');
}
// ---- Running a report -----------------------------------------------------

/**
 * The report a venue hands to its accountant.
 *
 * Pick a window, run it, read it, look at the PDF, save it. Everything on
 * screen — the dark header band, the four meta cells, the six figure tiles, the
 * sections in order — is the furniture the PDF prints, in the same order and
 * the same colours, because they are one document in two media. See
 * vesopa_server/src/reports.js, which builds both from the same object.
 */
let rrCatalogue = null;

/*
 * The scheduled-reports row used to carry its own icon set and its own button
 * component — a second `ICON` and a second `iconButton`, drawn at a different
 * weight from the ones every other row used. Two components doing one job is
 * how a screen ends up with two kinds of Delete.
 *
 * Both now come from ICONS and iconBtn at the top of this file. `iconButton`
 * survives as a thin shim because its call sites pass a mark rather than a
 * name; the shim maps one to the other so those sites did not all have to move
 * at once.
 */
const ICON = {
  eye: 'eye', download: 'download', send: 'send',
  history: 'history', edit: 'edit', trash: 'del',
};

/** The old signature, answered by the one component. */
const iconButton = (icon, label, data, extra = '') =>
  iconBtn(icon, label, data, extra);

/**
 * Put the chosen report's own name and description at the top of the page.
 *
 * This screen used to run one report and the heading was written into the
 * markup. It runs five now, and a page headed "Financial Summary" above a table
 * of voids is one a manager reasonably reports as broken.
 */
function rrNameReport() {
  const chosen = (rrCatalogue?.reports || []).find(
    (r) => r.key === $('rr-report').value
  );
  if (!chosen) return;
  $('rr-title').textContent = chosen.label;
  $('rr-blurb').textContent = chosen.description || '';
  rrShowFilters(chosen);
}

/**
 * The fields this report takes, and only those.
 *
 * A week-start report covers seven days from a date and the period picker
 * would be a lie beside it, so it swaps: the date box appears, the period
 * and its custom range go. Everything else is additive.
 */
function rrShowFilters(chosen) {
  const wants = new Set(chosen.filters || []);
  const week = wants.has('week_start');
  $('rr-period-field').hidden = week;
  $('rr-week-field').hidden = !week;
  if (week && !$('rr-week').value) {
    // Last Monday: the week a manager most often wants is the one just gone.
    const d = new Date();
    d.setDate(d.getDate() - ((d.getDay() + 6) % 7) - 7);
    $('rr-week').value = d.toISOString().slice(0, 10);
  }
  $('rr-clerk-field').hidden = !wants.has('clerk');
  $('rr-department-field').hidden = !wants.has('department');
  $('rr-product-field').hidden = !wants.has('product');
  $('rr-subdepartment-field').hidden = !wants.has('sub_department');
  $('rr-groupby-field').hidden = !wants.has('group_by');
  if (wants.has('product')) rrFillProducts();
  rrToggleCustom();
}

/** The report picker, grouped, narrowed by whatever is in the search box. */
function rrFillReports() {
  const needle = ($('rr-search').value || '').trim().toLowerCase();
  const current = $('rr-report').value;
  const groups = rrCatalogue.groups || [{ key: 'sales', label: 'Reports' }];
  let first = null;
  $('rr-report').innerHTML = groups
    .map((g) => {
      const list = rrCatalogue.reports.filter(
        (r) =>
          (r.group || 'sales') === g.key &&
          (!needle ||
            r.label.toLowerCase().includes(needle) ||
            (r.description || '').toLowerCase().includes(needle))
      );
      if (!list.length) return '';
      if (!first) first = list[0].key;
      return `<optgroup label="${esc(g.label)}">${list
        .map((r) => `<option value="${esc(r.key)}">${esc(r.label)}</option>`)
        .join('')}</optgroup>`;
    })
    .join('');
  // Keep the chosen report where it survives the narrowing; otherwise the
  // first match is the one the search was for.
  const still = [...$('rr-report').options].some((o) => o.value === current);
  $('rr-report').value = still ? current : first || '';
}

/** The sub departments on offer: all of them, or those of the chosen department. */
function rrFillSubDepartments() {
  const department = $('rr-department').value;
  const current = $('rr-subdepartment').value;
  const list = ((rrCatalogue && rrCatalogue.sub_departments) || []).filter(
    (s) => !department || s.department === department
  );
  const seen = new Set();
  $('rr-subdepartment').innerHTML =
    '<option value="">All sub departments</option>' +
    list
      .filter((s) => !seen.has(s.value) && seen.add(s.value))
      .map((s) => `<option value="${esc(s.value)}">${esc(s.label)}</option>`)
      .join('');
  if ([...$('rr-subdepartment').options].some((o) => o.value === current)) $('rr-subdepartment').value = current;
}

/** Products for the product filter, fetched once, offered as you type. */
let rrProducts = null;
async function rrFillProducts() {
  if (rrProducts) return;
  rrProducts = await api('/products').catch(() => []);
  $('rr-product-list').innerHTML = rrProducts
    .map((p) => `<option value="${esc(`${p.product_name} — PLU ${p.pluid}`)}"></option>`)
    .join('');
}

/** The PLU the product box means: "Carling — PLU 12", "12", or a name. */
function rrProductPlu() {
  const typed = ($('rr-product').value || '').trim();
  if (!typed) return undefined;
  const tagged = /PLU\s+(\d+)/i.exec(typed);
  if (tagged) return tagged[1];
  if (/^\d+$/.test(typed)) return typed;
  const hit = (rrProducts || []).find(
    (p) => String(p.product_name || '').toLowerCase() === typed.toLowerCase()
  );
  return hit ? String(hit.pluid) : typed;
}

async function loadRunReport() {
  if (!rrCatalogue) {
    rrCatalogue = await api('/reports/catalogue');
    rrFillReports();
    $('rr-clerk').innerHTML =
      '<option value="">All staff</option>' +
      (rrCatalogue.clerks || [])
        .map((c) => `<option value="${esc(c.value)}">${esc(c.label)} (${c.sales})</option>`)
        .join('');
    $('rr-department').innerHTML =
      '<option value="">All departments</option>' +
      (rrCatalogue.departments || [])
        .map((d) => `<option value="${esc(d.value)}">${esc(d.label)}</option>`)
        .join('');
    rrFillSubDepartments();
    $('rr-department').addEventListener('change', rrFillSubDepartments);
    $('rr-search').addEventListener('input', () => {
      rrFillReports();
      rrNameReport();
    });
    $('rr-period').innerHTML = rrCatalogue.ranges
      .map((r) => `<option value="${esc(r.key)}">${esc(r.label)}</option>`)
      .join('');
    $('rr-format').innerHTML = rrCatalogue.formats
      .map((f) => `<option value="${esc(f.key)}">${esc(f.label)}</option>`)
      .join('');
    rrFillTerminals();

    // Yesterday rather than Today, because the question a manager opens this
    // page to answer is almost always about a day that has finished.
    $('rr-period').value = 'yesterday';
    rrRangeSetup();

    $('rr-period').addEventListener('change', rrToggleCustom);
    $('rr-report').addEventListener('change', rrNameReport);
    $('rr-run').addEventListener('click', rrRun);
    $('rr-export').addEventListener('click', rrExport);
    $('rr-view').addEventListener('click', rrView);
    rrToggleCustom();
  }

  rrNameReport();

  // Nothing is run on arrival. A report is a query over the whole ledger, and
  // firing one because somebody clicked a menu item is how a back office comes
  // to feel slow at the venue with three years of trading in it.
  $('rr-result').innerHTML =
    '<p class="muted small">Choose a period and press Run report.</p>';
  rrReady(false);
}

/** View and Download only mean anything once something has been run. */
function rrReady(ready) {
  $('rr-export').disabled = !ready;
  $('rr-view').disabled = !ready;
}

/**
 * The terminal list, with the sale count beside each name.
 *
 * The count is there to answer the question the dropdown provokes -- "is Bar 2
 * the one that's been quiet, or is Bar 2 just not connected?" -- before a
 * manager runs three reports to find out.
 *
 * Rebuilt from the catalogue rather than cached separately: a till that took
 * its first sale this morning has to appear without a page reload.
 */
function rrFillTerminals() {
  const list = (rrCatalogue && rrCatalogue.terminals) || [];
  $('rr-terminal').innerHTML =
    '<option value="">All terminals</option>' +
    list
      .map(
        (t) =>
          `<option value="${esc(t.value)}">${esc(t.label)} (${t.sales})</option>`
      )
      .join('');
}

/** The two date boxes only exist for Custom Range, and never with a week. */
// ---- Start / End Date & Time (2026-11-12) ---------------------------------
//
// Pontardawe's stock taker asked for Newbridge's picker: quick choices (Today,
// Yesterday, Last 7 Days ...) or a start date AND time and a finish date AND
// time, then Apply. The period select keeps the choice for rrSpec; rr-from and
// rr-to carry the times when it is a custom range. The server reads a value
// with a time as that minute, and a bare date as the whole day.

/** The window a quick choice means, worked out as the server does. */
function rrRangeOf(key, now = new Date()) {
  const day = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate());
  const end = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate(), 23, 59);
  const add = (d, n) => new Date(d.getFullYear(), d.getMonth(), d.getDate() + n);
  const today = day(now);
  const monday = add(today, -((today.getDay() + 6) % 7));
  switch (key) {
    case 'today': return [today, end(now)];
    case 'yesterday': return [add(today, -1), end(add(today, -1))];
    case 'last_7_days': return [add(today, -6), end(now)];
    case 'last_30_days': return [add(today, -29), end(now)];
    case 'this_week': return [monday, end(now)];
    case 'last_week': return [add(monday, -7), end(add(monday, -1))];
    case 'this_month': return [new Date(now.getFullYear(), now.getMonth(), 1), end(now)];
    case 'last_month': return [new Date(now.getFullYear(), now.getMonth() - 1, 1), end(new Date(now.getFullYear(), now.getMonth(), 0))];
    case 'this_year': return [new Date(now.getFullYear(), 0, 1), end(now)];
    case 'last_year': return [new Date(now.getFullYear() - 1, 0, 1), end(new Date(now.getFullYear() - 1, 11, 31))];
    default: return null;
  }
}

/** "11 Nov 2026 06:30" for the button and the note. */
function rrRangeText(d) {
  if (!(d instanceof Date) || Number.isNaN(d.getTime())) return '';
  const date = d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });
  const p = (n) => String(n).padStart(2, '0');
  return `${date} ${p(d.getHours())}:${p(d.getMinutes())}`;
}

/** The two times the picker holds now, as Dates. */
function rrRangeDates() {
  const read = (v) => (v ? new Date(v) : null);
  return [read($('rr-range-start').value), read($('rr-range-end').value)];
}

let rrRangeKey = 'yesterday';

/** The button says what will run: the choice's name and its exact window. */
function rrRangeLabel() {
  const key = $('rr-period').value;
  const span = key === 'custom'
    ? [new Date($('rr-from').value), new Date($('rr-to').value)]
    : rrRangeOf(key);
  const name = key === 'custom' ? 'Custom range' : ($('rr-period').selectedOptions[0] || {}).text || '';
  const when = span ? `${rrRangeText(span[0])} – ${rrRangeText(span[1])}` : '';
  $('rr-range-btn').innerHTML = `<span class="rr-range-name">${esc(name)}</span>`
    + (when ? `<span class="rr-range-when">${esc(when)}</span>` : '');
  $('rr-range-btn').dataset.label = when ? `${name}, ${when}` : name;
}

function rrRangeMark(key) {
  rrRangeKey = key;
  document.querySelectorAll('#rr-range-presets button').forEach((b) => {
    b.classList.toggle('active', b.dataset.key === key);
    b.setAttribute('aria-pressed', String(b.dataset.key === key));
  });
  const [s, e] = rrRangeDates();
  $('rr-range-note').textContent = s && e
    ? `${rrRangeText(s)} – ${rrRangeText(e)}${s > e ? ' (the finish is before the start: they will be swapped)' : ''}`
    : 'Choose a start and a finish.';
}

function rrRangeOpen(open) {
  const pop = $('rr-range-pop');
  pop.hidden = !open;
  $('rr-range-btn').setAttribute('aria-expanded', String(open));
  if (!open) return;
  // Open on what is chosen now, so Cancel and Apply both start from it.
  const key = $('rr-period').value;
  const span = key === 'custom'
    ? [new Date($('rr-from').value), new Date($('rr-to').value)]
    : rrRangeOf(key) || rrRangeOf('today');
  $('rr-range-start').value = dashLocal(span[0]);
  $('rr-range-end').value = dashLocal(span[1]);
  rrRangeMark(key);
}

/** Apply the picker: a quick choice by its name, anything else as custom. */
function rrRangeApply() {
  if (rrRangeKey !== 'custom') {
    $('rr-period').value = rrRangeKey;
    $('rr-from').value = '';
    $('rr-to').value = '';
  } else {
    let [s, e] = rrRangeDates();
    if (!s || !e || Number.isNaN(s.getTime()) || Number.isNaN(e.getTime())) {
      $('rr-range-note').textContent = 'Choose a start and a finish date and time.';
      return;
    }
    if (s > e) [s, e] = [e, s];
    $('rr-period').value = 'custom';
    $('rr-from').value = dashLocal(s);
    $('rr-to').value = dashLocal(e);
  }
  rrRangeOpen(false);
  rrRangeLabel();
  rrNameReport();
}

/** Once, when the catalogue has arrived: the quick choices and the wiring. */
function rrRangeSetup() {
  $('rr-range-presets').innerHTML = (rrCatalogue.ranges || [])
    .map((r) => `<li><button type="button" data-key="${esc(r.key)}">${esc(r.key === 'custom' ? 'Custom Range' : r.label)}</button></li>`)
    .join('');
  $('rr-range-presets').addEventListener('click', (e) => {
    const b = e.target.closest('button[data-key]');
    if (!b) return;
    const span = rrRangeOf(b.dataset.key);
    if (span) {
      // A quick choice is chosen at once, as Newbridge does.
      $('rr-range-start').value = dashLocal(span[0]);
      $('rr-range-end').value = dashLocal(span[1]);
      rrRangeMark(b.dataset.key);
      rrRangeApply();
    } else {
      rrRangeMark('custom');
      $('rr-range-start').focus();
    }
  });
  for (const id of ['rr-range-start', 'rr-range-end']) {
    $(id).addEventListener('input', () => rrRangeMark('custom'));
  }
  $('rr-range-btn').addEventListener('click', () => rrRangeOpen($('rr-range-pop').hidden));
  $('rr-range-cancel').addEventListener('click', () => rrRangeOpen(false));
  $('rr-range-apply').addEventListener('click', rrRangeApply);
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && !$('rr-range-pop').hidden) rrRangeOpen(false);
  });
  document.addEventListener('click', (e) => {
    if ($('rr-range-pop').hidden || e.target.closest('#rr-period-field')) return;
    rrRangeOpen(false);
  });
}

function rrToggleCustom() {
  rrRangeLabel();
}

/** What the run, the preview and the download all send. */
function rrSpec() {
  return {
    report: $('rr-report').value,
    period: $('rr-period').value,
    from: $('rr-from').value || undefined,
    to: $('rr-to').value || undefined,
    // Empty string means every terminal. Sent as undefined rather than '' so
    // the server's own "unfiltered" default is the one thing deciding it.
    terminal: $('rr-terminal').value || undefined,
    // The report's own filters. The server keeps only the ones the chosen
    // report names, so sending the lot is harmless and simpler than knowing.
    filters: {
      clerk: $('rr-clerk').value || undefined,
      department: $('rr-department').value || undefined,
      sub_department: $('rr-subdepartment-field').hidden ? undefined : $('rr-subdepartment').value || undefined,
      product: $('rr-product-field').hidden ? undefined : rrProductPlu(),
      week_start: $('rr-week-field').hidden ? undefined : $('rr-week').value || undefined,
      group_by: $('rr-groupby-field').hidden ? undefined : $('rr-groupby').value,
    },
  };
}

async function rrRun() {
  const button = $('rr-run');
  button.disabled = true;
  $('rr-result').innerHTML = '<p class="muted small">Running…</p>';
  try {
    const report = await api('/reports/run', {
      method: 'POST',
      body: JSON.stringify(rrSpec()),
    });
    rrRender(report);
    rrReady(true);
  } catch (e) {
    $('rr-result').innerHTML = `<p class="error">${esc(e.message)}</p>`;
    rrReady(false);
  } finally {
    button.disabled = false;
  }
}

/** dd/MM/yyyy HH:mm:ss — the same stamp every export prints. */
function rrWhen(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  const pad = (n) => String(n).padStart(2, '0');
  return (
    `${pad(date.getDate())}/${pad(date.getMonth() + 1)}/${date.getFullYear()} ` +
    `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`
  );
}

function rrRender(report) {
  // The period as the server ran it, in the venue's own clock: the tills
  // store UK wall-clock times, and redrawing the instant in the browser's zone
  // turned 00:00 into 09:00 on a phone set to another country (2026-11-13).
  const said = (label) => ((report.header || []).find((h) => h[0] === label) || [])[1];
  const period = said('Report Start Date') && said('Report End Date')
    ? `${said('Report Start Date')} — ${said('Report End Date')}`
    : `${rrWhen(report.from)} — ${rrWhen(report.to)}`;
  const meta = [
    ['Site', report.site],
    ['Period covered', period],
    ['Terminal', report.terminalLabel || 'All terminals'],
    // Whatever the report was narrowed by, from the same header the PDF
    // prints -- everything after the Terminal line.
    ...(report.header || []).slice(6),
    ['Generated', said('Report Generated Date') || rrWhen(report.generatedAt)],
  ];

  const head = `
    <div class="rr-head">
      <div class="rr-head-band">
        <div>
          <img src="/assets/vesopa_logo_on_dark.png" alt="Vesopa" class="rr-head-logo">
          <h3>${esc(report.name)}</h3>
          <p class="rr-head-kicker">EPOS reporting</p>
        </div>
        <div class="rr-head-site">
          <strong>${esc(report.site)}</strong>
          <span>${esc(period)}</span>
        </div>
      </div>
      <dl class="rr-meta">
        ${meta
          .map(
            ([label, value]) =>
              `<div><dt>${esc(label)}</dt><dd>${esc(value)}</dd></div>`
          )
          .join('')}
      </dl>
    </div>`;

  // The headline figures come from the report itself rather than being added up
  // here, so the tiles, the PDF's tiles and the emailed summary are the same
  // arithmetic done once.
  const tiles = (report.highlights || []).length
    ? `<div class="rr-tiles">${report.highlights
        .map(
          (item, i) => `<div class="rr-tile${i === 0 ? ' hero' : ''}">
            <div class="rr-tile-label">${esc(item.label)}</div>
            <div class="rr-tile-value">${esc(item.value)}</div>
            ${item.hint ? `<div class="rr-tile-hint">${esc(item.hint)}</div>` : ''}
          </div>`
        )
        .join('')}</div>`
    : '';

  const cell = (tag, value, i) =>
    `<${tag}${i === 0 ? '' : ' class="num"'}>${esc(value)}</${tag}>`;

  const sections = report.sections
    .map((part) => {
      const head_ = part.columns.map((c, i) => cell('th', c.label, i)).join('');

      const body = part.rows.length
        ? part.rows
            .map(
              (row) =>
                '<tr>' + row.values.map((v, i) => cell('td', v, i)).join('') + '</tr>'
            )
            .join('')
        : `<tr><td colspan="${part.columns.length}" class="muted small">` +
          'Nothing in this period.</td></tr>';

      const total = part.total
        ? '<tfoot><tr>' +
          part.total.values.map((v, i) => cell('td', v, i)).join('') +
          '</tr></tfoot>'
        : '';

      return `<div class="card rd-card" style="margin-bottom:var(--stack)">
        <div class="rr-section-head">
          <h3>${esc(part.title)}</h3>
          <span class="muted small">${
            part.rows.length === 1 ? '1 row' : `${part.rows.length} rows`
          }</span>
        </div>
        <div class="rr-scroll">
          <!-- data-no-cards: a report section is read column against column,
               and seven money columns stacked into fifteen cards of seven
               label/value pairs is a page nobody can total by eye. It scrolls,
               and the better read on a phone is View PDF. -->
          <table class="table rr-table" data-no-cards>
            <thead><tr>${head_}</tr></thead>
            <tbody>${body}</tbody>
            ${total}
          </table>
        </div>
      </div>`;
    })
    .join('');

  $('rr-result').innerHTML = head + tiles + sections;
}

/**
 * Ask the server to build one of the three files.
 *
 * Posted and read as a blob rather than linked, and that is not a preference:
 * the route is behind the session token, and a plain <a href> carries no
 * Authorization header. It would land on the sign-in page and save an HTML
 * error page as "report.pdf" — which is exactly what a download that silently
 * does nothing looks like from the outside.
 */
async function reportFile(path, body) {
  const res = await fetch(path, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify(body),
  });
  if (res.status === 401) {
    signOut();
    return null;
  }
  if (!res.ok) {
    const problem = await res.json().catch(() => ({}));
    throw new Error(problem.error || 'The report could not be built.');
  }

  // The server has already named the file. Taking its name rather than
  // inventing a second one keeps a downloaded report and an emailed one
  // identical, which matters when somebody is comparing the two.
  const disposition = res.headers.get('content-disposition') || '';
  const match = /filename="([^"]+)"/.exec(disposition);
  return { blob: await res.blob(), filename: match ? match[1] : 'report' };
}

/** Hand a blob to the browser as a save. */
function saveBlob(blob, filename) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename || 'report';
  document.body.appendChild(link);
  link.click();
  link.remove();
  // Revoked on the next tick rather than immediately: Safari has not finished
  // with the URL when click() returns, and revoking under it saves nothing.
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/** Download the report on screen in the chosen format. */
async function rrExport() {
  const button = $('rr-export');
  const label = button.textContent;
  button.disabled = true;
  button.textContent = 'Preparing…';
  try {
    const file = await reportFile('/api/reports/export', {
      ...rrSpec(),
      format: $('rr-format').value,
    });
    if (file) saveBlob(file.blob, file.filename);
  } catch (e) {
    toast(e.message, 'error');
  } finally {
    button.textContent = label;
    button.disabled = false;
  }
}

/**
 * Read the report as a PDF, on screen, without saving anything.
 *
 * Always PDF, whatever the export dropdown says: it is the one of the three a
 * browser can draw, and "View" that hands back a spreadsheet is a download with
 * a misleading name on it.
 */
function rrView() {
  // What the date button says: the choice and its exact window.
  const when = $('rr-range-btn').dataset.label || '';
  viewReport({
    path: '/api/reports/export',
    body: { ...rrSpec(), format: 'pdf', disposition: 'inline' },
    title: $('rr-report').options[$('rr-report').selectedIndex].text,
    subtitle: `${when} · ${
      $('rr-terminal').options[$('rr-terminal').selectedIndex].text
    }`,
  });
}

// ---- The report viewer ----------------------------------------------------

/**
 * A report on screen, in the shape it prints.
 *
 * The alternative — and what this replaces — is downloading a file, finding it,
 * opening it in something else, and doing that again for every date you were
 * not sure about. The bytes are the same bytes the download gets, held as a
 * blob and pointed at an iframe, so a preview can never be a different document
 * from the file.
 */
let viewerUrl = null;
let viewerBlob = null;
let viewerFile = null;
let viewerWired = false;

function wireViewer() {
  if (viewerWired) return;
  viewerWired = true;

  $('pdfv').addEventListener('click', (e) => {
    if (e.target.closest('[data-pdfv-close]')) closeViewer();
  });
  $('pdfv-download').addEventListener('click', () => {
    if (viewerUrl) saveBlob(viewerBlob, viewerFile);
  });
  // Some browsers will not print or search inside a framed PDF. Rather than
  // reimplement a PDF reader, hand the same blob to the one the browser already
  // has.
  $('pdfv-tab').addEventListener('click', () => {
    if (viewerUrl) window.open(viewerUrl, '_blank', 'noopener');
  });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && !$('pdfv').hidden) closeViewer();
  });
}

/** Open the viewer, then fill it when the server has built the report. */
async function viewReport({ path, body, title, subtitle }) {
  wireViewer();

  const frame = $('pdfv-frame');
  const state = $('pdfv-state');

  $('pdfv-title').textContent = title || 'Report';
  $('pdfv-sub').textContent = subtitle || '';
  frame.hidden = true;
  frame.removeAttribute('src');
  state.hidden = false;
  state.className = 'pdfv-state';
  state.textContent = 'Building the report…';
  $('pdfv-download').disabled = true;
  $('pdfv-tab').disabled = true;
  $('pdfv').hidden = false;
  // The page behind must not scroll under the overlay on a phone, where the
  // two scrolls fight each other and the report is the one that loses.
  document.body.style.overflow = 'hidden';

  try {
    const file = await reportFile(path, body);
    if (!file) return; // signed out; signOut() has taken the page

    releaseViewer();
    viewerBlob = file.blob;
    viewerFile = file.filename;
    viewerUrl = URL.createObjectURL(file.blob);

    frame.src = viewerUrl;
    frame.hidden = false;
    state.hidden = true;
    $('pdfv-download').disabled = false;
    $('pdfv-tab').disabled = false;
  } catch (e) {
    state.className = 'pdfv-state error';
    state.textContent = e.message;
  }
}

/** Let go of the blob. A held object URL is a held copy of the whole report. */
function releaseViewer() {
  if (viewerUrl) URL.revokeObjectURL(viewerUrl);
  viewerUrl = null;
}

function closeViewer() {
  const frame = $('pdfv-frame');
  frame.hidden = true;
  frame.removeAttribute('src');
  releaseViewer();
  viewerBlob = null;
  $('pdfv').hidden = true;
  document.body.style.overflow = '';
}

// ---- Scheduled reports ----------------------------------------------------

let rsOptions = null;

async function loadReportSchedules() {
  if (!rsOptions) {
    rsOptions = await api('/reports/schedule-options');
    $('rs-new').addEventListener('click', () => rsEdit(null));
  }

  // Said once, at the top, rather than discovered when the first report fails
  // to arrive: a schedule on a server with no mailbox configured runs happily,
  // builds the report, and then has nowhere to send it.
  const warning = $('rs-mail-warning');
  warning.hidden = !!rsOptions.mailEnabled;
  warning.className = 'error';
  warning.textContent = rsOptions.mailEnabled
    ? ''
    : 'This server has no mailbox configured, so scheduled reports will be ' +
      'built but not sent. Set SMTP_HOST and SMTP_PASSWORD on the server.';

  const rows = await api('/reports/schedules');
  $('rs-rows').innerHTML = rows.length
    ? rows.map(rsRow).join('')
    : '<tr><td colspan="9" class="muted small">No scheduled reports yet.</td></tr>';
  cardsOnPhone($('rs-table'));

  $('rs-rows').onclick = (e) => rsAction(e, rows);
  $('rs-runs').innerHTML = '';
}

/**
 * One schedule, and the six things you can do to it.
 *
 * Icons rather than words, in one fixed order — look, save, send, history,
 * edit, delete — because six labelled buttons in the last cell of a nine column
 * table is a row wider than the screen it is read on. The destructive one is
 * last and is the only one with a colour.
 *
 * View and Download come first deliberately. Until they existed the only way to
 * find out what a schedule produces was Send now, which mails it to everybody
 * on the list: setting up a Monday report meant sending the whole office a
 * test.
 */
function rsRow(r) {
  // The cells are unlabelled here on purpose: cardsOnPhone() takes each one's
  // heading off the <th> it sits under, so the phone layout and the desktop
  // column cannot end up calling the same thing two different names.
  return `<tr>
    <td class="card-title">${esc(r.name)}${r.active ? '' : ' <span class="badge paused">paused</span>'}</td>
    <td>${esc(r.report_label)} <span class="muted small">${esc(String(r.format).toUpperCase())}</span></td>
    <td class="muted small">${esc(r.terminal_label || 'All terminals')}</td>
    <td>${esc(r.frequency_label)}</td>
    <td>${esc(r.time)}</td>
    <td>${esc(r.period_label)}</td>
    <td>${r.last_run_at ? esc(rsWhen(r.last_run_at)) : '<span class="muted small">never</span>'}</td>
    <td>${r.next_run_at ? esc(rsWhen(r.next_run_at)) : '<span class="muted small">—</span>'}</td>
    <td class="row-actions-cell">
      <div class="row-actions">
        ${iconButton(ICON.eye, 'View the report', `data-rs-view="${r.id}"`)}
        ${iconButton(ICON.download, `Download as ${String(r.format).toUpperCase()}`, `data-rs-download="${r.id}"`)}
        ${iconButton(ICON.send, 'Email it now', `data-rs-send="${r.id}"`)}
        ${iconButton(ICON.history, 'Recent runs', `data-rs-runs="${r.id}"`)}
        ${iconButton(ICON.edit, 'Edit the schedule', `data-rs-edit="${r.id}"`)}
        ${iconButton(ICON.trash, 'Delete the schedule', `data-rs-delete="${r.id}"`, 'danger')}
      </div>
    </td>
  </tr>`;
}

async function rsAction(e, rows) {
  const button = e.target.closest('button');
  if (!button) return;
  const data = button.dataset;
  const row = (id) => rows.find((r) => String(r.id) === id);

  if (data.rsRuns) return rsShowRuns(data.rsRuns);
  if (data.rsEdit) return rsEdit(row(data.rsEdit));

  if (data.rsView) {
    const schedule = row(data.rsView);
    return viewReport({
      path: `/api/reports/schedules/${data.rsView}/export`,
      body: { format: 'pdf', disposition: 'inline' },
      title: schedule ? schedule.name : 'Scheduled report',
      subtitle: schedule
        ? `${schedule.report_label} · ${schedule.period_label} · ${schedule.terminal_label}`
        : '',
    });
  }

  if (data.rsDownload) {
    button.disabled = true;
    try {
      const file = await reportFile(
        `/api/reports/schedules/${data.rsDownload}/export`,
        {}
      );
      if (file) saveBlob(file.blob, file.filename);
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      button.disabled = false;
    }
    return;
  }

  if (data.rsSend) {
    // Asked first. This posts a real report to a real list of addresses, and
    // it used to be the only button here that did anything — so it got pressed
    // by anybody wanting to see what the schedule produced, and the whole
    // office got the test.
    const schedule = row(data.rsSend);
    const to = schedule ? schedule.recipients : 'its recipients';
    if (!await confirmDialog(`Email this report now to ${to}?`)) return;

    button.disabled = true;
    try {
      const outcome = await api(`/reports/schedules/${data.rsSend}/run`, {
        method: 'POST',
      });
      toast(
        outcome.status === 'sent'
          ? outcome.detail
          : `Not sent: ${outcome.detail || outcome.status}`,
        outcome.status === 'sent' ? 'ok' : 'error'
      );
      render();
    } catch (err) {
      toast(err.message, 'error');
    } finally {
      button.disabled = false;
    }
    return;
  }

  if (data.rsDelete) {
    const schedule = row(data.rsDelete);
    if (!await confirmDialog(`Delete "${schedule.name}"? It will stop sending.`)) return;
    await api(`/reports/schedules/${data.rsDelete}`, { method: 'DELETE' });
    render();
  }
}

/** A timestamp as somebody standing at a counter reads it. */
function rsWhen(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  const pad = (n) => String(n).padStart(2, '0');
  return `${pad(date.getDate())}/${pad(date.getMonth() + 1)} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

/**
 * The six things a schedule needs, in the order they were asked for: what it
 * is called, which report and in what format, which till it covers, how often
 * and when, what period it covers, and who gets it.
 *
 * One modal rather than a six-tab wizard. Nine fields fit on one screen, and a
 * wizard over nine fields costs four presses to check what you typed on the
 * first page. It is also the back office's own editor shape — see the note in
 * app.js about native dialogs, which is why this is a drawn modal and not a
 * chain of prompts.
 */
function rsEdit(existing) {
  modal(
    existing ? `Edit "${existing.name}"` : 'New scheduled report',
    [
      { name: 'name', label: 'Name', value: existing ? existing.name : '', required: true },
      {
        name: 'description',
        label: 'Description (optional)',
        value: existing && existing.description ? existing.description : '',
      },
      {
        name: 'report_key',
        label: 'Report',
        type: 'select',
        value: existing ? existing.report_key : rsOptions.reports[0].key,
        // In the catalogue's group order -- Sales, Stock, Staff, Customers --
        // not the order the builders happen to be registered in.
        options: (rsOptions.groups || [{ key: 'sales' }]).flatMap((g) =>
          rsOptions.reports
            .filter((r) => (r.group || 'sales') === g.key)
            .map((r) => ({ value: r.key, label: r.label, group: g.label }))
        ),
      },
      // The report's own filters. Shown only for a report that takes them --
      // see the wiring under the modal -- and kept with the schedule, so
      // "Product Sales by Clerk, for Sarah, every Monday" is one schedule.
      {
        name: 'clerk',
        label: 'Clerk',
        type: 'select',
        value: (existing && existing.filters && existing.filters.clerk) || '',
        options: [{ value: '', label: 'All staff' }].concat(
          (rsOptions.clerks || []).map((c) => ({ value: c.value, label: `${c.label} (${c.sales})` }))
        ),
      },
      {
        name: 'department',
        label: 'Department',
        type: 'select',
        value: (existing && existing.filters && existing.filters.department) || '',
        options: [{ value: '', label: 'All departments' }].concat(
          (rsOptions.departments || []).map((d) => ({ value: d.value, label: d.label }))
        ),
      },
      {
        name: 'product',
        label: 'Product (PLU)',
        type: 'number',
        value: (existing && existing.filters && existing.filters.product) || '',
      },
      {
        name: 'group_by',
        label: 'Group by',
        type: 'select',
        value: (existing && existing.filters && existing.filters.group_by) || 'sub_department',
        options: [
          { value: 'sub_department', label: 'Sub department' },
          { value: 'department', label: 'Department' },
        ],
      },
      {
        name: 'format',
        label: 'Format',
        type: 'select',
        value: existing ? existing.format : 'pdf',
        options: rsOptions.formats.map((f) => ({ value: f.key, label: f.label })),
      },
      {
        // The same list the Financial Summary screen offers, so a manager who
        // has just run a report for Bar 2 can schedule exactly that. Empty is
        // the whole venue, which is what every schedule made before the filter
        // existed already means.
        name: 'terminal',
        label: 'Terminal',
        type: 'select',
        value: existing ? existing.terminal || '' : '',
        options: [{ value: '', label: 'All terminals' }].concat(
          (rsOptions.terminals || []).map((t) => ({
            value: t.value,
            label: `${t.label} (${t.sales})`,
          }))
        ),
      },
      {
        name: 'frequency',
        label: 'How often it runs',
        type: 'select',
        value: existing ? existing.frequency : 'daily',
        options: rsOptions.frequencies.map((f) => ({ value: f.key, label: f.label })),
      },
      {
        name: 'time',
        label: 'Time of day',
        type: 'time',
        value: existing ? existing.time : '08:30',
      },
      {
        name: 'period',
        label: 'Period it covers',
        type: 'select',
        value: existing ? existing.period : 'yesterday',
        options: rsOptions.periods.map((p) => ({ value: p.key, label: p.label })),
      },
      {
        name: 'recipients',
        label: 'Send to (separate addresses with commas)',
        value: existing ? existing.recipients : '',
        required: true,
      },
      {
        name: 'active',
        label: 'Active',
        type: 'checkbox',
        value: existing ? (existing.active ? 1 : 0) : 1,
      },
    ],
    async (data) => {
      await api(
        existing ? `/reports/schedules/${existing.id}` : '/reports/schedules',
        {
          method: existing ? 'PUT' : 'POST',
          body: JSON.stringify({ ...data, active: Number(data.active) === 1 }),
        }
      );
    }
  );
  rsWireFilters();
}

/**
 * Show the filter fields the chosen report takes and hide the rest, now and
 * whenever the report changes. The modal is plain markup, so this reaches in
 * by field name after it has been drawn.
 */
function rsWireFilters() {
  const form = $('modal-form');
  if (!form) return;
  const pick = form.querySelector('[name="report_key"]');
  const apply = () => {
    const def = (rsOptions.reports || []).find((r) => r.key === pick.value) || {};
    const wants = new Set(def.filters || []);
    for (const name of ['clerk', 'department', 'product', 'group_by']) {
      const field = form.querySelector(`[name="${name}"]`);
      const label = field && field.closest('label');
      if (label) label.hidden = !wants.has(name);
    }
  };
  pick.addEventListener('change', apply);
  apply();
}

/** What happened each time it fired. The answer to "it never arrived". */
async function rsShowRuns(id) {
  const runs = await api(`/reports/schedules/${id}/runs`);
  const body = runs.length
    ? runs
        .map(
          (r) => `<tr>
            <td>${esc(rsWhen(r.ran_at))}</td>
            <td><span class="badge ${r.status === 'sent' ? 'active' : 'paused'}">${esc(r.status)}</span></td>
            <td>${r.covered_from ? esc(`${rsWhen(r.covered_from)} – ${rsWhen(r.covered_to)}`) : '—'}</td>
            <td>${esc(r.recipients || '')}</td>
            <td class="muted small">${esc(r.detail || '')}</td>
          </tr>`
        )
        .join('')
    : '<tr><td colspan="5" class="muted small">It has not run yet.</td></tr>';

  $('rs-runs').innerHTML = `<div class="card">
    <div class="rr-section-head"><h3>Recent runs</h3></div>
    <div class="rr-scroll">
      <table class="table">
        <thead><tr><th>When</th><th>Outcome</th><th>Covered</th><th>Sent to</th><th>Detail</th></tr></thead>
        <tbody>${body}</tbody>
      </table>
    </div>
  </div>`;
  // Written after the view loaded, so it missed the pass in render().
  cardsOnPhone($('rs-runs').querySelector('table'));
  $('rs-runs').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
}

// ---- Price levels ---------------------------------------------------------
//
// Repricing a whole shelf at once. Three things make this different from the
// form it is modelled on: nothing is written until a preview has been seen,
// rounding is part of the rule rather than an afterthought, and every run can
// be put back.
//
// The server does the arithmetic — twice, once for the preview and once for
// the write, from the same inputs. Nothing here sends a price. A preview the
// browser could edit would be a preview that decided nothing.

let plProducts = [];
let plLevels = [];
let plChosen = new Set();
let plPreview = null;

async function loadPriceLevels() {
  const data = await api('/price-levels');
  plProducts = data.products || [];
  plLevels = data.levels || [];
  plChosen = new Set();
  plPreview = null;

  // The venue's own names, everywhere. "Happy Hour" tells a manager what they
  // are about to reprice; "Price Level 2" tells them nothing.
  const options = (skipOne) =>
    plLevels
      .filter((l) => !(skipOne && l.level === 1))
      .map((l) => `<option value="${l.level}">${esc(l.name)}</option>`)
      .join('');

  $('pl-source').innerHTML = options(false);
  $('pl-target').innerHTML = options(true);
  $('pl-target').value = '2';

  plRenderProducts();
  plRenderMethod();
  await plRenderRuns();
  plBind();
}

let plBound = false;
function plBind() {
  if (plBound) return;
  plBound = true;

  $('pl-method').addEventListener('change', plRenderMethod);
  $('pl-search').addEventListener('input', plRenderProducts);
  $('pl-all').addEventListener('click', () => {
    // Everything the SEARCH is currently showing, not the whole catalogue —
    // "select all" under a filter means the filtered set, which is the only
    // reading that makes the search box worth having.
    for (const p of plVisible()) plChosen.add(p.pluid);
    plRenderProducts();
  });
  $('pl-none').addEventListener('click', () => {
    plChosen = new Set();
    plRenderProducts();
  });
  $('pl-runs').addEventListener('click', plUndoClicked);
  $('pl-preview').addEventListener('click', plDoPreview);
  $('pl-apply').addEventListener('click', plDoApply);
  $('pl-cancel').addEventListener('click', () => {
    plPreview = null;
    $('pl-preview-card').hidden = true;
  });

  $('pl-products').addEventListener('change', (e) => {
    const plu = Number(e.target?.dataset?.plu);
    if (!plu) return;
    if (e.target.checked) plChosen.add(plu);
    else plChosen.delete(plu);
    plCount();
  });

  $('pl-products').addEventListener('click', (e) => {
    const dept = e.target?.dataset?.dept;
    if (dept === undefined) return;
    // A department heading ticks or clears everything under it, which is how
    // somebody actually reprices "all the beers".
    const rows = plVisible().filter((p) => (p.department_name || '') === dept);
    const allOn = rows.every((p) => plChosen.has(p.pluid));
    for (const p of rows) {
      if (allOn) plChosen.delete(p.pluid);
      else plChosen.add(p.pluid);
    }
    plRenderProducts();
  });
}

/** Products matching the search box. */
function plVisible() {
  const q = String($('pl-search').value || '').trim().toLowerCase();
  if (!q) return plProducts;
  return plProducts.filter(
    (p) =>
      String(p.product_name || '').toLowerCase().includes(q) ||
      String(p.department_name || '').toLowerCase().includes(q) ||
      String(p.pluid).includes(q),
  );
}

function plCount() {
  const n = plChosen.size;
  $('pl-count').textContent =
    n === 0 ? 'Nothing selected' : `${n} product${n === 1 ? '' : 's'} selected`;
}

function plRenderProducts() {
  const box = $('pl-products');
  const rows = plVisible();
  if (!rows.length) {
    box.innerHTML = '<p class="muted small">No products match that.</p>';
    plCount();
    return;
  }

  // Grouped by department, because that is the unit a venue reprices in.
  const byDept = new Map();
  for (const p of rows) {
    const key = p.department_name || 'No department';
    if (!byDept.has(key)) byDept.set(key, []);
    byDept.get(key).push(p);
  }

  const source = Number($('pl-source').value) || 1;
  const priceOf = (p, level) => (level === 1 ? p.price : p[`price_${level}`]);

  box.innerHTML = [...byDept.entries()]
    .map(([dept, items]) => {
      const on = items.filter((p) => plChosen.has(p.pluid)).length;
      return (
        `<div class="pl-dept">` +
        `<button type="button" class="pl-dept-head" data-dept="${esc(
          dept === 'No department' ? '' : dept,
        )}">` +
        `${esc(dept)} <span class="muted small">${on}/${items.length}</span></button>` +
        items
          .map((p) => {
            const base = priceOf(p, source);
            return (
              `<label class="check pl-item">` +
              `<input type="checkbox" data-plu="${p.pluid}"${
                plChosen.has(p.pluid) ? ' checked' : ''
              }>` +
              `<span>${esc(p.product_name || `PLU ${p.pluid}`)}` +
              `<span class="muted small"> — ${
                base === null || base === undefined ? 'no price' : '£' + pounds(Math.round(base * 100))
              }</span></span></label>`
            );
          })
          .join('') +
        `</div>`
      );
    })
    .join('');
  plCount();
}

/** A fixed amount is in pounds; a percentage is not; a copy needs neither. */
function plRenderMethod() {
  const method = $('pl-method').value;
  $('pl-amount-row').hidden = method === 'copy';
  $('pl-amount-label').firstChild.textContent =
    method === 'percent' ? 'By (%)' : 'By (£)';
}

async function plDoPreview() {
  const button = $('pl-preview');
  button.disabled = true;
  $('pl-status').textContent = 'Working it out…';
  try {
    const body = plRule();
    const res = await api('/price-levels/preview', {
      method: 'POST',
      body: JSON.stringify(body),
    });
    plPreview = { body, ...res };
    plRenderPreview();
    $('pl-status').textContent = '';
  } catch (err) {
    $('pl-status').textContent = '';
    toast(err.message, 'error');
  } finally {
    button.disabled = false;
  }
}

function plRule() {
  const method = $('pl-method').value;
  return {
    source_level: Number($('pl-source').value),
    target_level: Number($('pl-target').value),
    method,
    direction: $('pl-direction').value,
    // Pence for a fixed amount, percentage points for a percentage. Sent as
    // the server expects them so the two cannot disagree about the unit.
    amount:
      method === 'copy'
        ? 0
        : method === 'amount'
          ? Math.round((Number($('pl-amount').value) || 0) * 100)
          : Number($('pl-amount').value) || 0,
    rounding: $('pl-rounding').value,
    plu_ids: [...plChosen],
  };
}

function plRenderPreview() {
  const card = $('pl-preview-card');
  const body = $('pl-preview-body');
  const { changes = [], skipped = [] } = plPreview || {};

  if (!changes.length) {
    body.innerHTML =
      '<p class="muted">Nothing would change.</p>' + plSkippedHtml(skipped);
    $('pl-apply').disabled = true;
    card.hidden = false;
    return;
  }

  $('pl-apply').disabled = false;

  const target = plLevels.find((l) => l.level === Number($('pl-target').value));
  const up = changes.filter((c) => c.delta_minor !== null && c.delta_minor > 0).length;
  const down = changes.filter((c) => c.delta_minor !== null && c.delta_minor < 0).length;
  const fresh = changes.filter((c) => c.before_minor === null).length;

  body.innerHTML =
    `<p><strong>${changes.length}</strong> product${changes.length === 1 ? '' : 's'} ` +
    `would change on <strong>${esc(target ? target.name : '')}</strong>` +
    `${up ? ` · ${up} up` : ''}${down ? ` · ${down} down` : ''}` +
    `${fresh ? ` · ${fresh} priced for the first time` : ''}.</p>` +
    '<div class="pl-preview-table"><table class="table"><thead><tr>' +
    '<th>Product</th><th>Department</th><th class="right">Now</th>' +
    '<th class="right">Becomes</th><th class="right">Change</th>' +
    '</tr></thead><tbody>' +
    changes
      .map(
        (c) =>
          '<tr><td>' +
          esc(c.name || `PLU ${c.pluid}`) +
          '</td><td class="muted small">' +
          esc(c.department || '') +
          '</td><td class="right">' +
          (c.before_minor === null ? '<span class="muted">—</span>' : '£' + pounds(c.before_minor)) +
          '</td><td class="right"><strong>£' +
          pounds(c.after_minor) +
          '</strong></td><td class="right">' +
          (c.delta_minor === null
            ? '<span class="muted">new</span>'
            : (c.delta_minor > 0 ? '+' : '−') + '£' + pounds(Math.abs(c.delta_minor))) +
          '</td></tr>',
      )
      .join('') +
    '</tbody></table></div>' +
    plSkippedHtml(skipped);

  card.hidden = false;
  card.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
}

/**
 * What was left out, and why.
 *
 * Named rather than silently dropped. A product with no price at the level
 * being read is skipped on purpose — null there means "charge Price 1", and
 * treating it as £0.00 would set a real price of nothing on the target.
 */
function plSkippedHtml(skipped) {
  if (!skipped.length) return '';
  return (
    `<details class="pl-skipped"><summary class="muted small">` +
    `${skipped.length} left alone</summary><ul class="muted small">` +
    skipped
      .map((s) => `<li>${esc(s.name || `PLU ${s.pluid}`)} — ${esc(s.reason)}</li>`)
      .join('') +
    '</ul></details>'
  );
}

async function plDoApply() {
  if (!plPreview) return;
  const n = (plPreview.changes || []).length;
  if (
    !(await confirmDialog(
      `This changes the price of ${n} product${n === 1 ? '' : 's'} on every till. ` +
        'It can be put back afterwards from the list below.',
      { title: 'Apply these prices?', confirmLabel: 'Apply' },
    ))
  ) {
    return;
  }

  const button = $('pl-apply');
  button.disabled = true;
  try {
    // The rule again, not the preview's rows: the server recalculates. See the
    // header of src/price_levels.js.
    const res = await api('/price-levels/apply', {
      method: 'POST',
      body: JSON.stringify(plPreview.body),
    });
    toast(`${res.applied} price${res.applied === 1 ? '' : 's'} updated.`, 'ok');
    plPreview = null;
    $('pl-preview-card').hidden = true;
    await loadPriceLevels();
  } catch (err) {
    toast(err.message, 'error');
  } finally {
    button.disabled = false;
  }
}

async function plRenderRuns() {
  const box = $('pl-runs');
  let runs = [];
  try {
    runs = await api('/price-levels/runs');
  } catch {
    box.innerHTML = '<p class="muted small">Could not read the history.</p>';
    return;
  }
  if (!runs.length) {
    box.innerHTML = '<p class="muted small">No bulk price changes yet.</p>';
    return;
  }

  const name = (n) => {
    const l = plLevels.find((x) => x.level === Number(n));
    return l ? l.name : `Price ${n}`;
  };
  const how = (r) => {
    if (r.method === 'copy') return 'copied across';
    const value = r.method === 'percent'
      ? `${Number(r.amount)}%`
      : `£${pounds(Math.round(Number(r.amount)))}`;
    return `${r.direction === 'down' ? 'down' : 'up'} ${value}`;
  };

  box.innerHTML =
    '<table class="table"><thead><tr><th>When</th><th>What</th>' +
    '<th class="right">Products</th><th>By</th><th></th></tr></thead><tbody>' +
    runs
      .map(
        (r) =>
          '<tr><td class="muted small">' +
          esc(
            new Date(r.created_at).toLocaleString('en-GB', {
              dateStyle: 'short',
              timeStyle: 'short',
            }),
          ) +
          '</td><td>' +
          esc(`${name(r.source_level)} → ${name(r.target_level)}, ${how(r)}`) +
          '</td><td class="right">' +
          r.product_count +
          '</td><td class="muted small">' +
          esc(r.created_by || '') +
          '</td><td class="right">' +
          (r.undone_at
            ? '<span class="muted small">put back</span>'
            : `<button class="btn small ghost" data-pl-undo="${r.id}">Undo</button>`) +
          '</td></tr>',
      )
      .join('') +
    '</tbody></table>';
}

/**
 * Put a run back.
 *
 * Delegated on the runs container rather than on `document`, and registered in
 * `plBind()` with every other listener on this page — a top-level listener at
 * the bottom of this file runs the moment the file is evaluated, which is not
 * something a page module should do.
 */
async function plUndoClicked(e) {
  const id = e.target?.dataset?.plUndo;
  if (!id) return;
  if (
    !(await confirmDialog(
      'Every product this change touched goes back to the price it had before. '
        + 'Tills pick it up on their next refresh.',
      { title: 'Put these prices back?', confirmLabel: 'Put them back' },
    ))
  ) {
    return;
  }
  try {
    const res = await api(`/price-levels/runs/${id}/undo`, { method: 'POST' });
    toast(`${res.restored} price${res.restored === 1 ? '' : 's'} put back.`, 'ok');
    await loadPriceLevels();
  } catch (err) {
    toast(err.message, 'error');
  }
}
