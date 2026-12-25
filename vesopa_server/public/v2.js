/*
 * The new back office, /v2/ (owner, 2026-12-09; design A "Calm rail" with
 * quick jobs, chosen from the Claude Design mock-ups).
 *
 * The SAME app as the classic back office: every page, form, loader and API is
 * app.js and index.html, untouched. This file only adds a new frame around
 * them, and it is loaded only at /v2/ (server.js, shellV2):
 *
 *   - a dark icon rail of ten areas, and the chosen area's pages beside it;
 *   - a top bar: where you are, Find anything (Ctrl+K), Classic, Feedback;
 *   - long pages (Till & Printers, Loyalty App, Kitchen Screens, Tender) shown
 *     a tab at a time, built from the cards they already have: one Save still
 *     saves the whole page, as before;
 *   - quick jobs on the dashboard;
 *   - feedback: a button always, and one short question after someone has
 *     used a page (saved something there, or spent two minutes on it).
 *
 * Who sees what is decided by the classic menu, which stays in the page
 * (hidden): app.js's applyAccess and applyModules set `hidden` on the items a
 * role or a venue may not have, and this shows exactly the items left. A page
 * nobody placed below still appears, under Settings & Admin > More, so no
 * page can go missing.
 */
(function () {
  'use strict';

  const ICONS = {
    home: 'M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z',
    chart: 'M4 20V10M10 20V4M16 20v-7M22 20H2',
    tag: 'M3 12V4h8l10 10-8 8z M7.5 7.5h.01',
    till: 'M4 4h16v10H4z M8 20h8 M12 14v6',
    box: 'M3 7l9-4 9 4v10l-9 4-9-4z M3 7l9 4 9-4 M12 11v10',
    heart: 'M12 20s-8-5-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 9c0 6-8 11-8 11z',
    card: 'M2 6h20v12H2z M2 10h20',
    chip: 'M7 7h10v10H7z M3 10h4 M3 14h4 M17 10h4 M17 14h4 M10 3v4 M14 3v4 M10 17v4 M14 17v4',
    team: 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z M2 21c0-4 3-6 7-6s7 2 7 6 M17 11a3 3 0 1 0 0-6 M22 21c0-3-2-5-5-5',
    gear: 'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z M12 2v3 M12 19v3 M2 12h3 M19 12h3 M4.9 4.9l2.1 2.1 M17 17l2.1 2.1 M4.9 19.1L7 17 M17 7l2.1-2.1',
    more: 'M5 12h.01 M12 12h.01 M19 12h.01',
    back: 'M15 18l-6-6 6-6',
    chat: 'M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12z',
    // Drawn for the renamed areas (owner, 2026-12-17: "perfect icons to show
    // the menu visually"). Discounts: a sale badge with a % in it.
    percent: 'M12 2.5l2.3 1.7 2.9-.3 1.1 2.7 2.6 1.4-.6 2.8 1.2 2.6-2.2 1.9-.4 2.9-2.9.5L12 21.5l-2.3-1.7-2.9.3-1.1-2.7-2.6-1.4.6-2.8L2.5 10.6l2.2-1.9.4-2.9 2.9-.5z M9.2 14.8l5.6-5.6 M9.5 9.5h.01 M14.5 14.5h.01',
    // Screens: a till screen with its grid of keys.
    screens: 'M3 4h18v12H3z M8 20h8 M12 16v4 M6 7h3v2H6z M10.5 7h3v2h-3z M15 7h3v2h-3z M6 11h3v2H6z M10.5 11h3v2h-3z M15 11h3v2h-3z',
    // Customers: a person and a heart (loyalty).
    customer: 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z M2 21c0-4 3-6 7-6 1.4 0 2.7.3 3.7.8 M18 21s-4-2.3-4-5.1a2.1 2.1 0 0 1 4-1 2.1 2.1 0 0 1 4 1C22 18.7 18 21 18 21z',
    // Staff: a staff ID badge.
    badge: 'M5 4h14a1 1 0 0 1 1 1v15a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z M10 4V2h4v2 M12 12a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z M7.5 18c.7-1.8 2.3-2.8 4.5-2.8s3.8 1 4.5 2.8',
  };

  // A phone's bar (owner, 2026-12-10): four areas and More, never a row that
  // scrolls. These four first, as far as the person's role allows; the rest
  // are under More.
  const BAR = ['home', 'reports', 'menu', 'stock'];
  const phone = () => window.matchMedia('(max-width: 960px)').matches;
  // Tablets and small laptops (owner's iPad recording, 2026-12-15: "either
  // you hide the 'Menu & Products', you just give me a lot of space here"):
  // the dark rail stays, the pages column folds away and slides over the page
  // when an area is tapped; choosing a page closes it.
  const fold = () => !phone() && (window.innerWidth <= 1280
    || (window.matchMedia('(pointer: coarse)').matches && window.innerWidth <= 1400));
  const paintFold = () => document.body.classList.toggle('v2-fold', fold());
  // The page area is narrow (owner's iPad recording, 2026-12-15): a phone, or
  // an iPad / tablet / small window whose page is 1000 px or less. The same
  // width v2-narrow.css switches the phone's page layout on at.
  const narrow = () => {
    if (window.matchMedia('(max-width: 760px)').matches) return true;
    const m = document.querySelector('#app > main');
    if (!m || !m.clientWidth) return false;
    const cs = getComputedStyle(m);
    return m.clientWidth - parseFloat(cs.paddingLeft || 0) - parseFloat(cs.paddingRight || 0) <= 1000;
  };

  // Every one of the classic menu's pages, in eleven areas. Names from Nicky's
  // list (2026-12-17): Products, Screen Editor, Customers & Loyalty, Staff, and
  // a Discounts & Promotions area holding the offers that were under Guests.
  // The rail says one short word each (owner, 2026-12-17); the full name is
  // the area's title and its tooltip. test/backoffice-v2.test.js
  // checks that each data-view in index.html is here exactly once.
  const GROUPS = [
    { key: 'home', name: 'Home', short: 'Home', icon: 'home', sections: [
      { views: ['dashboard', 'vesopa_ai', 'activity_log', 'guide'] }] },
    { key: 'reports', name: 'Sales & Reports', short: 'Reports', icon: 'chart', sections: [
      { views: ['run_report', 'report', 'sales_explorer', 'till_report', 'bill_report', 'report_schedules'] }] },
    { key: 'menu', name: 'Products', short: 'Products', icon: 'tag', sections: [
      { views: ['products', 'program_departments', 'program_groups', 'modifiers', 'mix_match', 'price_levels', 'import'] }] },
    { key: 'till', name: 'Screen Editor', short: 'Screens', icon: 'screens', sections: [
      { views: ['screens', 'idle', 'receipt_designer', 'tables'] },
      { label: 'Keys and lists', views: ['finalise_keys', 'tax', 'error_reasons', 'printer_categories'] }] },
    { key: 'stock', name: 'Stock', short: 'Stock', icon: 'box', sections: [
      { views: ['stock', 'stock_orders'] },
      { label: 'Record', views: ['stock_wastage', 'stock_adjustments', 'stock_takes', 'stock_spot_checks'] },
      { label: 'Set up', views: ['stock_recipes', 'stock_suppliers', 'stock_pack_sizes'] }] },
    { key: 'guests', name: 'Customers & Loyalty', short: 'Customers', icon: 'customer', sections: [
      { views: ['customers'] },
      { label: 'Loyalty', views: ['loyalty_schemes', 'loyalty', 'loyalty_app', 'wallet', 'cards'] },
      { label: 'Memberships', views: ['memberships', 'events', 'gym'] }] },
    { key: 'offers', name: 'Discounts & Promotions', short: 'Discounts', icon: 'percent', sections: [
      { views: ['promotions', 'vouchers', 'gift_cards', 'deposits', 'rules'] }] },
    { key: 'payments', name: 'Payments', short: 'Pay', icon: 'card', sections: [
      { views: ['card_payments', 'tender', 'features'] },
      { label: 'Accounting', views: ['accounting'] }] },
    { key: 'devices', name: 'Devices & Apps', short: 'Devices', icon: 'chip', sections: [
      { views: ['devices', 'kitchen', 'virtual_printers'] },
      { label: 'Apps', views: ['tap', 'express', 'vesopa_play'] },
      { label: 'Online & QR', views: ['dinein', 'dinein_menu', 'dinein_qr', 'dinein_orders'] }] },
    { key: 'team', name: 'Staff', short: 'Staff', icon: 'badge', sections: [
      { views: ['staff', 'permission_groups', 'timesheets', 'staff_drinks'] },
      { label: 'Back office logins', views: ['users', 'user_roles'] }] },
    { key: 'settings', name: 'Settings & Admin', short: 'Settings', icon: 'gear', sections: [
      { views: ['settings_home', 'modules', 'test_venue'] },
      { label: 'Vesopa admin', views: ['offices', 'licences', 'admin_modules', 'support_staff', 'billing', 'backups', 'templates', 'subscriptions', 'feedback'] }] },
  ];

  // Long pages, a tab at a time: the tab names and which cards (by their
  // heading) go in each. A card not named here gets a tab of its own, so
  // nothing on a page can be left out.
  const TABS = {
    idle: [
      ['Look', ['Background', 'When it appears', 'Change window']],
      ['Sign off', ['Automatic sign off']],
      ['Printing', ['Receipt printing', 'Printer names']],
      ['Customer screen', ['Customer screen']],
      ['Buttons & bill', ['Product buttons', 'The bill', 'Price level names']],
      ['Cash', ['Cash declaration']],
      ['Notifications', ['Notifications']],
    ],
    loyalty_app: [
      ['The app', ['The app', 'How it looks']],
      ['Where you are', ['Where you are']],
      ['Sign-in', ['How members sign in']],
      ['Messages', ['Send a notification']],
      ['Get the app', ['Windows app (Microsoft Store)', 'Put it on a poster']],
    ],
    kitchen: 'each',
    tender: 'each',
  };

  // [what it says, the page, the key it needs to be done there (null: seeing the page is enough)]
  const QUICK_JOBS = [
    ['Change a price', 'products', 'catalogue.edit'],
    ['Add a member of staff', 'staff', 'people.edit'],
    ['Run a report', 'run_report', null],
    ['Start a promotion', 'promotions', 'commerce.edit'],
    ['Find a bill', 'bill_report', null],
    ['Sign a till out', 'devices', 'programming.devices'],
  ];
  const mayDo = (key) => !key || typeof may !== 'function' || may(key);

  const $ = (id) => document.getElementById(id);
  const el = (tag, attrs = {}, ...kids) => {
    const n = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (k === 'class') n.className = v;
      else if (k === 'text') n.textContent = v;
      else n.setAttribute(k, v);
    }
    n.append(...kids.filter(Boolean));
    return n;
  };
  const svg = (d, size = 22) => {
    const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', '0 0 24 24');
    s.setAttribute('width', size);
    s.setAttribute('height', size);
    s.setAttribute('aria-hidden', 'true');
    const p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    p.setAttribute('d', d);
    s.append(p);
    return s;
  };

  /** The classic menu's item for a page; it carries the name and whether this person may see it. */
  const classicItem = (view) => document.querySelector(`#rail .nav[data-view="${view}"]`);
  const pageName = (view) => {
    const b = classicItem(view);
    return b ? b.textContent.replace(/\s+/g, ' ').trim() : view.replace(/_/g, ' ');
  };
  const visible = (view) => {
    const b = classicItem(view);
    return Boolean(b && !b.hidden && !b.closest('[hidden]'));
  };

  const groupOf = (view) => GROUPS.find((g) => g.sections.some((s) => s.views.includes(view)));
  let current = 'dashboard';
  let openGroup = 'home';

  // ---- The frame ----------------------------------------------------------

  // The screen editor's own window (screens.js spPopOut) keeps the whole screen.
  const popup = /[?&]popup=1(&|$)/.test(location.search);

  function build() {
    if (popup) return;
    const app = $('app');
    const rail = $('rail');
    if (!app || !rail || $('v2-rail')) return;
    document.body.classList.add('v2-ready');

    const v2rail = el('nav', { id: 'v2-rail', class: 'v2-rail', 'aria-label': 'Areas' },
      (() => {
        // The real Vesopa V (logo.svg, as the opening animation draws it): two
        // lime pieces and a light one on the dark rail (owner, 2026-12-15:
        // "the Vesopa V should be branded").
        const m = el('div', { class: 'v2-mark', 'aria-hidden': 'true' });
        m.innerHTML = '<svg viewBox="0 0 46.35 33.09" width="34" height="25"><polygon fill="#A5C715" points="9.95 0 0 0 18.01 33.09 27.96 33.09 9.95 0"/><polygon fill="#A5C715" points="27.4 16.54 37.35 16.54 46.35 0 36.4 0 27.4 16.54"/><polygon fill="#F2EFE6" points="27.4 16.54 18.39 33.09 28.34 33.09 37.35 16.54 27.4 16.54"/></svg>';
        return m;
      })());
    const panel = el('aside', { id: 'v2-panel', class: 'v2-panel', 'aria-label': 'Pages' });
    const pages = el('div', { id: 'v2-pages', class: 'v2-pages' });
    panel.append(el('div', { id: 'v2-panel-head', class: 'v2-panel-head' }));
    // The classic menu's working parts move here and keep their behaviour.
    for (const id of ['site-switch', 'demo-banner']) {
      const n = $(id);
      if (n) panel.append(n);
    }
    panel.append(pages);
    const foot = rail.querySelector('.rail-foot');
    // No way back to the classic back office: it is retired and its addresses
    // redirect here (owner, 2026-12-17).
    if (foot) panel.append(foot);
    app.insertBefore(panel, rail);
    app.insertBefore(v2rail, panel);

    const main = app.querySelector('main');
    const bar = el('header', { id: 'v2-bar', class: 'v2-bar' },
      el('div', { id: 'v2-crumb', class: 'v2-crumb' }),
      el('button', { type: 'button', id: 'v2-find-open', class: 'v2-find-open', 'aria-haspopup': 'dialog' },
        svg('M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14z M20 20l-3.5-3.5', 18),
        el('span', { text: 'Find anything: a page or a setting' }),
        el('kbd', { text: /Mac|iPhone|iPad/.test(navigator.platform || '') ? '⌘ K' : 'Ctrl K' })),
      el('div', { class: 'v2-bar-end' },
        el('button', { type: 'button', class: 'v2-btn lime', id: 'v2-feedback-open', 'aria-label': 'Feedback' },
          svg(ICONS.chat, 18), el('span', { class: 'v2-fb-word', text: 'Feedback' }))));
    main.prepend(bar);

    for (const g of GROUPS) {
      const b = el('button', { type: 'button', class: 'v2-area', 'data-area': g.key, 'aria-label': g.name, title: g.name },
        el('span', { class: 'v2-area-icon' }, svg(ICONS[g.icon])), el('span', { class: 'v2-area-label', text: g.short }));
      b.addEventListener('click', () => {
        if (fold()) {
          // A tablet: the area's pages slide over the page; tapped again, they go.
          if (sheetOpen() && openGroup === g.key) return closeSheet();
          return openSheet('area', g.key, b);
        }
        if (phone()) {
          // A phone: the tab opens its area where it was left; the tab already
          // open shows that area's pages in the sheet.
          if (groupOf(current) === g) return sheetOpen() && panelMode === 'area' && openGroup === g.key ? closeSheet() : openSheet('area', g.key, b);
          closeSheet();
          const to = lastPage(g);
          if (to && typeof show === 'function') show(to, { userInitiated: true });
          return;
        }
        openGroup = g.key;
        panelMode = 'area';
        drawPanel();
        // Straight to the area's first page when it is not already open.
        const first = g.sections.flatMap((s) => s.views).find(visible);
        if (first && groupOf(current) !== g && typeof show === 'function') show(first, { userInitiated: true });
      });
      v2rail.append(b);
    }
    const more = el('button', { type: 'button', class: 'v2-area v2-more', 'data-area': 'more', 'aria-label': 'More', title: 'More', 'aria-haspopup': 'dialog' },
      // iOS's own "More" (ellipsis.circle): three solid dots in a ring, not
      // three specks (owner, 2026-12-11: "add proper more icon").
      (() => { const i = el('span', { class: 'v2-area-icon v2-more-icon' }); i.innerHTML = '<svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="1.9"/><circle cx="7.6" cy="12" r="1.15" fill="currentColor"/><circle cx="12" cy="12" r="1.15" fill="currentColor"/><circle cx="16.4" cy="12" r="1.15" fill="currentColor"/></svg>'; return i; })(),
      el('span', { class: 'v2-area-label', text: 'More' }));
    more.addEventListener('click', () => { if (!phone()) return; if (sheetOpen() && panelMode === 'more') closeSheet(); else openSheet('more', null, more); });
    v2rail.append(more);
    // The sheet's backdrop and grab handle (phones).
    const scrim = el('div', { id: 'v2-scrim', class: 'v2-scrim', 'aria-hidden': 'true' });
    // Tapping the dimmed page closes the pages (owner's iPad, 2026-12-17:
    // "the side menu hangs once I try to close it clicking the outside").
    // Safari turns a touch that moves a little into a scroll of the page
    // under the dim, and no click comes: so the dim takes no scrolling
    // (touch-action: none in v2.css), it closes as the finger lifts, and the
    // click Safari sends after it is swallowed, so it cannot press whatever
    // was under the dim.
    let scrimDown = null;
    scrim.addEventListener('pointerdown', (e) => { scrimDown = { x: e.clientX, y: e.clientY, id: e.pointerId }; });
    scrim.addEventListener('pointerup', (e) => {
      const d = scrimDown;
      scrimDown = null;
      if (!d || d.id !== e.pointerId || !sheetOpen()) return;
      if (Math.hypot(e.clientX - d.x, e.clientY - d.y) > 24) return;
      closeSheet();
      swallowClick();
    });
    scrim.addEventListener('pointercancel', () => { scrimDown = null; });
    scrim.addEventListener('click', () => closeSheet());
    // A swipe left on the pages closes them too, as on iPadOS.
    swipeToClose(panel);
    app.append(scrim);
    panel.prepend(el('div', { class: 'v2-grab', 'aria-hidden': 'true' }));
    panel.setAttribute('aria-modal', 'false');
    dragToClose(panel);

    $('v2-find-open').addEventListener('click', openFind);
    $('v2-feedback-open').addEventListener('click', () => openFeedback('button'));
    document.addEventListener('keydown', (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); openFind(); }
      if (e.key === 'Escape') {
        closeFind();
        closeSheet();
        const fb = $('v2-fb');
        if (fb) fb.querySelector('.v2-fb-close').click();
      }
    });
    panel.addEventListener('click', (e) => {
      if (e.target.closest('[data-view]')) closeSheet();
      const tile = e.target.closest('[data-more-area]');
      if (tile) { openGroup = tile.dataset.moreArea; panelMode = 'area'; fromMore = true; drawPanel(); focusSheet(); }
      if (e.target.closest('.v2-sheet-back')) { panelMode = 'more'; fromMore = false; drawPanel(); focusSheet(); }
    });
    // Rows that scroll sideways fade at the edge only while there is more to see.
    document.addEventListener('scroll', (e) => { if (e.target && e.target.nodeType === 1) edgeFade(e.target); }, { passive: true, capture: true });
    window.addEventListener('resize', () => { if (!phone() && !fold()) closeSheet(); paintFold(); drawAreas(); fadeAll(); });
    paintFold();
    // The bar's area name opens the area's pages on a tablet.
    $('v2-crumb').addEventListener('click', (e) => {
      const a = e.target.closest('.v2-crumb-area');
      if (!a || !fold()) return;
      const g = groupOf(current);
      if (g) openSheet('area', g.key, a);
    });
    // Each page keeps its place: scrolling is remembered per page.
    const scroller = () => (phone() ? main : document.scrollingElement);
    const remember = () => { if (!restoring) scrollAt[current] = scroller().scrollTop; };
    main.addEventListener('scroll', remember, { passive: true });
    window.addEventListener('scroll', remember, { passive: true });
    v2scroller = scroller;
  }

  /** Pages nobody placed in GROUPS: shown rather than lost. */
  function unplaced() {
    const placed = new Set(GROUPS.flatMap((g) => g.sections.flatMap((s) => s.views)));
    return [...document.querySelectorAll('#rail .nav[data-view]')]
      .map((b) => b.dataset.view)
      .filter((v) => !placed.has(v));
  }

  // ---- The sheet (phones) and the panel (bigger screens) ----------------------

  let panelMode = 'area';   // 'area': one area's pages; 'more': the areas not on the bar
  let fromMore = false;
  let sheetFrom = null;
  const sheetOpen = () => document.body.classList.contains('v2-panel-open');

  function openSheet(mode, key, from) {
    panelMode = mode;
    fromMore = false;
    if (key) openGroup = key;
    sheetFrom = from || null;
    drawPanel();
    const panel = $('v2-panel');
    panel.style.transform = '';
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-modal', 'true');
    panel.setAttribute('aria-label', mode === 'more' ? 'More' : 'Pages');
    document.body.classList.add('v2-panel-open');
    focusSheet();
  }

  function closeSheet() {
    if (!sheetOpen()) return;
    document.body.classList.remove('v2-panel-open');
    drawAreas();
    const panel = $('v2-panel');
    if (panel) { panel.style.transform = ''; panel.removeAttribute('role'); panel.setAttribute('aria-modal', 'false'); }
    if (sheetFrom && document.contains(sheetFrom) && phone()) sheetFrom.focus({ preventScroll: true });
    sheetFrom = null;
  }

  function focusSheet() {
    if (!phone()) return;
    requestAnimationFrame(() => {
      const first = document.querySelector('#v2-panel .v2-sheet-back, #v2-panel .v2-tile, #v2-panel .v2-page.active, #v2-panel .v2-page');
      if (first) first.focus({ preventScroll: true });
    });
  }

  /** The click a browser sends after a finger lifts, eaten once (450 ms). */
  function swallowClick() {
    const eat = (e) => { e.preventDefault(); e.stopPropagation(); };
    document.addEventListener('click', eat, { capture: true, once: true });
    setTimeout(() => document.removeEventListener('click', eat, { capture: true }), 450);
  }

  /** On a tablet the pages slide in from the left: a swipe left puts them away. */
  function swipeToClose(panel) {
    let s = null;
    panel.addEventListener('pointerdown', (e) => {
      if (!fold() || !sheetOpen() || e.pointerType === 'mouse') return;
      s = { x: e.clientX, y: e.clientY, id: e.pointerId, t: performance.now() };
    });
    panel.addEventListener('pointerup', (e) => {
      if (!s || e.pointerId !== s.id) return;
      const dx = e.clientX - s.x, dy = e.clientY - s.y;
      const fast = performance.now() - s.t < 450;
      s = null;
      if (dx < -60 && Math.abs(dy) < Math.abs(dx) * 0.6 && fast) closeSheet();
    });
    panel.addEventListener('pointercancel', () => { s = null; });
  }

  /** Pull the sheet down to close it: past 80 px, or a quick flick. */
  function dragToClose(panel) {
    let start = null;
    panel.addEventListener('pointerdown', (e) => {
      if (!phone() || !sheetOpen()) return;
      const onTop = e.target.closest('.v2-grab, .v2-panel-head') || (panel.scrollTop <= 0 && e.pointerType === 'touch');
      if (!onTop) return;
      start = { y: e.clientY, t: performance.now(), id: e.pointerId, dy: 0 };
    });
    panel.addEventListener('pointermove', (e) => {
      if (!start || e.pointerId !== start.id) return;
      start.dy = Math.max(0, e.clientY - start.y);
      if (start.dy > 6) {
        panel.classList.add('dragging');
        panel.style.transform = `translateY(${start.dy}px)`;
      }
    });
    const end = (e) => {
      if (!start || (e && e.pointerId !== start.id)) return;
      const speed = start.dy / Math.max(1, performance.now() - start.t);
      panel.classList.remove('dragging');
      if (start.dy > 80 || (start.dy > 24 && speed > 0.6)) closeSheet();
      else panel.style.transform = '';
      start = null;
    };
    panel.addEventListener('pointerup', end);
    panel.addEventListener('pointercancel', end);
  }

  /** Which areas sit on a phone's bar, as far as this person may see them. */
  function barAreas() {
    const can = GROUPS.filter((g) => areaVisible(g));
    const first = BAR.map((k) => can.find((g) => g.key === k)).filter(Boolean);
    for (const g of can) if (first.length < 4 && !first.includes(g)) first.push(g);
    return first;
  }
  const areaVisible = (area) => area.sections.some((s) => s.views.some(visible)) || (area.key === 'settings' && unplaced().some(visible));

  /** The page an area was left on in this visit, or its first. */
  const lastPage = (g) => {
    let last = null;
    try { last = sessionStorage.getItem(`v2last:${g.key}`); } catch { /* private mode */ }
    const views = g.sections.flatMap((s) => s.views).concat(g.key === 'settings' ? unplaced() : []);
    return last && views.includes(last) && visible(last) ? last : views.find(visible);
  };

  function drawMore() {
    const box = $('v2-pages');
    $('v2-panel-head').textContent = 'More';
    const bar = new Set(barAreas().map((g) => g.key));
    const tiles = GROUPS.filter((g) => !bar.has(g.key) && areaVisible(g)).map((g) =>
      // One line each: the short name on the tile, the full one as its name
      // (owner, 2026-12-11: "the two lines word wrapping looking also bad").
      el('button', { type: 'button', class: `v2-tile${groupOf(current) === g ? ' active' : ''}`, 'data-more-area': g.key, 'aria-label': g.name, title: g.name },
        el('span', { class: 'v2-tile-icon' }, svg(ICONS[g.icon], 22)), el('span', { class: 'v2-tile-name', text: g.short || g.name })));
    box.replaceChildren(el('div', { class: 'v2-tiles' }, ...tiles), deviceSettings());
  }

  /**
   * This device, at the foot of More (owner, 2026-12-11: "day night mode can
   * be done the more easy way ... device persisted. Language should be shown
   * and currency should be shown in the more settings"): Appearance (kept on
   * this device), Full screen, Language and the venue's currency.
   */
  let venueRegion = null;
  var currencySynced = false; // var: onShown can run before this line
  function deviceSettings() {
    let theme = 'system';
    try { theme = localStorage.getItem('vesopa.theme') || 'system'; } catch { /* private mode */ }
    const seg = el('div', { class: 'v2-segsel v2-dev-theme', role: 'radiogroup', 'aria-label': 'Appearance' });
    [['light', 'Day'], ['dark', 'Night'], ['system', 'Auto']].forEach(([v, name]) => {
      const b = el('button', { type: 'button', role: 'radio', 'aria-checked': String(theme === v), text: name });
      b.addEventListener('click', () => {
        if (typeof setTheme === 'function') setTheme(v);
        seg.querySelectorAll('button').forEach((x) => x.setAttribute('aria-checked', String(x === b)));
      });
      seg.append(b);
    });
    const row = (label, value, extra) => el('div', { class: 'v2-dev-row' }, el('span', { text: label }), value, extra || null);
    // Pound, Euro or Dollar for the venue (owner, 2026-12-11).
    const cur = el('select', { class: 'v2-dev-select', 'aria-label': 'Currency' },
      ...[['GBP', '£ Pound'], ['EUR', '€ Euro'], ['USD', '$ Dollar']].map(([v, t]) => el('option', { value: v, text: t })));
    try { cur.value = localStorage.getItem('vesopa.currency') || 'GBP'; } catch { cur.value = 'GBP'; }
    cur.addEventListener('change', async () => {
      const was = (() => { try { return localStorage.getItem('vesopa.currency') || 'GBP'; } catch { return 'GBP'; } })();
      try {
        await api('/venue-currency', { method: 'PUT', body: JSON.stringify({ currency: cur.value }) });
        try { localStorage.setItem('vesopa.currency', cur.value); } catch { /* private mode */ }
        if (typeof render === 'function') render();
      } catch (e) {
        cur.value = was;
      }
    });
    // English or Cymraeg (owner, 2026-12-20): this browser's own choice, or the
    // venue's (public/i18n.js, src/venue_language.js). The names of the
    // languages are never translated (data-no-tr).
    const L = window.vesopaLang;
    const lang = el('select', { class: 'v2-dev-select', 'aria-label': 'Language', 'data-no-tr': '' },
      el('option', { value: '', text: 'Venue language / Iaith y lleoliad' }),
      el('option', { value: 'en', text: 'English' }),
      el('option', { value: 'cy', text: 'Cymraeg' }));
    lang.value = L ? L.mine() : '';
    lang.addEventListener('change', () => { if (L) L.setMine(lang.value); });
    const venueLang = el('select', { class: 'v2-dev-select', 'aria-label': 'Venue language', 'data-no-tr': '' },
      el('option', { value: 'en', text: 'English' }),
      el('option', { value: 'cy', text: 'Cymraeg' }));
    venueLang.value = L ? L.venue() : 'en';
    venueLang.addEventListener('change', async () => {
      const was = L ? L.venue() : 'en';
      try {
        await api('/venue/language', { method: 'PUT', body: JSON.stringify({ language: venueLang.value }) });
        if (L) L.noteVenue(venueLang.value);
      } catch (e) {
        venueLang.value = was;
      }
    });
    const fs = el('button', { type: 'button', class: 'v2-pill soft', text: fullOn() ? 'Leave' : 'Go full screen' });
    fs.addEventListener('click', () => { toggleFull(); setTimeout(() => { fs.textContent = fullOn() ? 'Leave' : 'Go full screen'; }, 300); });
    return el('section', { class: 'v2-dev', 'aria-label': 'This device' },
      el('h4', { text: 'This device' }),
      row('Appearance', seg),
      installed() ? null : row('Full screen', fs),
      row('Language', lang, el('small', { class: 'v2-dev-note', text: 'This browser only' })),
      row('Venue language', venueLang, el('small', { class: 'v2-dev-note', text: 'The back office, Vesopa Go and the tills, for the whole venue' })),
      row('Currency', cur, el('small', { class: 'v2-dev-note', text: 'How money is written across the back office, for the whole venue' })));
  }
  const fullOn = () => !!(document.fullscreenElement || document.webkitFullscreenElement);
  function toggleFull() {
    const d = document.documentElement;
    if (fullOn()) { (document.exitFullscreen || document.webkitExitFullscreen || (() => {})).call(document); return; }
    const go = d.requestFullscreen || d.webkitRequestFullscreen;
    // iPhone has no full screen for a page: Add to Home Screen is how.
    if (!go || onIphone()) { howToInstall(onIphone() ? 'ios' : 'android'); return; }
    try { const p = go.call(d, { navigationUI: 'hide' }); if (p && p.catch) p.catch(() => howToInstall('android')); } catch { howToInstall('android'); }
  }

  /** The top bar: Full screen where the theme button was (owner, 2026-12-11). */
  function fullScreenButton() {
    const corner = $('theme-corner');
    if (!corner || $('v2-fs')) return;
    const b = el('button', { type: 'button', id: 'v2-fs', class: 'theme-btn v2-fs', 'aria-label': 'Full screen', title: 'Full screen' },
      svg('M4 9V4h5 M20 9V4h-5 M4 15v5h5 M20 15v5h-5', 20));
    b.addEventListener('click', toggleFull);
    corner.append(b);
    const paint = () => {
      const on = fullOn();
      document.documentElement.classList.toggle('v2-is-full', on || installed());
      b.setAttribute('aria-label', on ? 'Leave full screen' : 'Full screen');
      b.title = b.getAttribute('aria-label');
      b.replaceChildren(svg(on ? 'M9 4v5H4 M15 4v5h5 M9 20v-5H4 M15 20v-5h5' : 'M4 9V4h5 M20 9V4h-5 M4 15v5h5 M20 15v5h-5', 20));
    };
    document.addEventListener('fullscreenchange', paint);
    document.addEventListener('webkitfullscreenchange', paint);
    paint();
  }

  function drawPanel() {
    const g = GROUPS.find((x) => x.key === openGroup) || GROUPS[0];
    const panel = $('v2-panel');
    panel.classList.toggle('is-more', panelMode === 'more');
    const head = $('v2-panel-head');
    if (panelMode === 'more' && phone()) {
      drawMore();
      drawAreas();
      return;
    }
    head.replaceChildren(...(fromMore && phone()
      ? [el('button', { type: 'button', class: 'v2-sheet-back', 'aria-label': 'Back to More' }, svg(ICONS.back, 20)), el('span', { text: g.name })]
      : [el('span', { text: g.name })]));
    const box = $('v2-pages');
    box.replaceChildren();
    const sections = g.key === 'settings' && unplaced().length
      ? [...g.sections, { label: 'More', views: unplaced() }]
      : g.sections;
    for (const s of sections) {
      const views = s.views.filter(visible);
      if (!views.length) continue;
      if (s.label) box.append(el('div', { class: 'v2-sub', text: s.label }));
      for (const v of views) {
        box.append(el('button', { type: 'button', class: `v2-page${v === current ? ' active' : ''}`, 'data-view': v, text: pageName(v) }));
      }
    }
    if (!box.children.length) box.append(el('p', { class: 'v2-empty', text: 'Nothing here for your role.' }));
    drawAreas();
  }

  /** The rail's (and a phone's bar's) buttons: shown, on the bar, current. */
  function drawAreas() {
    const bar = new Set(barAreas().map((g) => g.key));
    const here = groupOf(current)?.key || 'settings';
    document.querySelectorAll('.v2-area').forEach((b) => {
      if (b.dataset.area === 'more') {
        b.hidden = !phone();
        b.setAttribute('aria-current', !bar.has(here) ? 'page' : 'false');
        return;
      }
      const area = GROUPS.find((x) => x.key === b.dataset.area);
      b.hidden = !areaVisible(area);
      b.toggleAttribute('data-bar', bar.has(area.key));
      b.classList.toggle('active', b.dataset.area === openGroup && !phone() && (!fold() || sheetOpen()));
      b.setAttribute('aria-current', b.dataset.area === here ? 'page' : 'false');
    });
  }

  // ---- Sideways rows: a fade at the edge while there is more to see ----------

  const ROWS = '.seg, .v2-tabs, #vai-tabs, .v2-quick, .ex-chips, .chips, .act-chips, .fd-tools';
  function edgeFade(n) {
    if (!n.matches || !n.matches(ROWS)) return;
    const more = n.scrollWidth - n.clientWidth > 2;
    n.classList.toggle('v2-overflow', more);
    n.classList.toggle('v2-at-start', n.scrollLeft <= 2);
    n.classList.toggle('v2-at-end', n.scrollLeft + n.clientWidth >= n.scrollWidth - 2);
  }
  function fadeAll() { document.querySelectorAll(ROWS).forEach(edgeFade); }

  // ---- Each page keeps its place ------------------------------------------------

  const scrollAt = {};
  let restoring = false;
  let v2scroller = null;
  // The page is already showing when this runs (show() unhides it first), so
  // the place is put back at once; again on the next frame in case the page
  // was still growing; and the guard ends on a timer, because a tab in the
  // background may not run animation frames at all.
  let restoreTimer = null;
  function restoreScroll(view) {
    if (!v2scroller) return;
    const to = scrollAt[view] || 0;
    restoring = true;
    v2scroller().scrollTop = to;
    requestAnimationFrame(() => { if (current === view) v2scroller().scrollTop = to; });
    clearTimeout(restoreTimer);
    restoreTimer = setTimeout(() => { restoring = false; }, 150);
  }

  function drawCrumb() {
    const g = groupOf(current);
    const crumb = $('v2-crumb');
    crumb.replaceChildren(
      el('button', { type: 'button', class: 'v2-crumb-area', 'aria-label': `${g ? g.name : 'More'}: its pages`, text: g ? g.name : 'More' }),
      el('span', { class: 'v2-sep', 'aria-hidden': 'true', text: '›' }),
      el('b', { text: pageName(current) }));
  }

  /**
   * The bar's title appears only once the page's own big title has scrolled
   * up under it, and goes again at the top (owner, 2026-12-11: "top should
   * not contain the text and once the user scroll passes ... it fades and
   * sits to the topbar unless the user tries to go back to the top"). The
   * large-title pattern phones use, so the name is never shown twice.
   */
  let titleWatch = null;
  function watchTitle() {
    const bar = $('v2-bar');
    const main = document.querySelector('main');
    if (!bar || !main) return;
    const check = () => {
      titleWatch = null;
      const section = $(`view-${current}`);
      const big = section && (section.querySelector(':scope > .page-head h2, :scope > .page-head h1') || $('v2-greet'));
      let past = true;
      if (big && big.offsetParent !== null) past = big.getBoundingClientRect().bottom <= bar.getBoundingClientRect().bottom + 4;
      bar.classList.toggle('v2-titled', past);
    };
    if (!main.dataset.v2TitleWatch) {
      main.dataset.v2TitleWatch = '1';
      main.addEventListener('scroll', () => { if (!titleWatch) titleWatch = requestAnimationFrame(check); }, { passive: true });
      window.addEventListener('resize', () => { if (!titleWatch) titleWatch = requestAnimationFrame(check); });
    }
    requestAnimationFrame(check);
    setTimeout(check, 300);
  }

  // ---- Tabs on long pages --------------------------------------------------

  function tabify(view) {
    const plan = TABS[view];
    const section = $(`view-${view}`);
    if (!plan || !section || section.dataset.v2Tabs) return;
    const cards = [...section.querySelectorAll('.rd-layout .rd-card')].filter((c) => c.querySelector('h3'));
    if (cards.length < 2) return;
    const heading = (c) => c.querySelector('h3').textContent.replace(/\s+/g, ' ').trim();
    let tabs;
    if (plan === 'each') {
      tabs = cards.map((c) => [heading(c), [c]]);
    } else {
      const used = new Set();
      tabs = plan.map(([name, heads]) => {
        const list = cards.filter((c) => heads.includes(heading(c)));
        list.forEach((c) => used.add(c));
        return [name, list];
      }).filter(([, list]) => list.length);
      for (const c of cards) if (!used.has(c)) tabs.push([heading(c), [c]]);
    }
    section.dataset.v2Tabs = '1';
    const bar = el('div', { class: 'v2-tabs', role: 'tablist', 'aria-label': `${pageName(view)} settings` });
    const pick = (i) => {
      tabs.forEach(([, list], j) => list.forEach((c) => c.classList.toggle('v2-off', i !== j)));
      bar.querySelectorAll('[role=tab]').forEach((b, j) => b.setAttribute('aria-selected', String(i === j)));
      try { sessionStorage.setItem(`v2tab:${view}`, String(i)); } catch { /* private mode */ }
    };
    tabs.forEach(([name], i) => {
      const b = el('button', { type: 'button', role: 'tab', class: 'v2-tab', text: name });
      b.addEventListener('click', () => { pick(i); if (b.scrollIntoView) b.scrollIntoView({ inline: 'center', block: 'nearest', behavior: 'smooth' }); });
      bar.append(b);
    });
    const head = section.querySelector(':scope > .page-head');
    (head || section.firstElementChild).after(bar);
    section.v2Pick = (card) => {
      const i = tabs.findIndex(([, list]) => list.includes(card));
      if (i >= 0) pick(i);
    };
    let start = 0;
    try { start = Number(sessionStorage.getItem(`v2tab:${view}`)) || 0; } catch { /* private mode */ }
    pick(Math.min(start, tabs.length - 1));
  }

  // ---- Quick jobs on the dashboard ----------------------------------------

  function quickJobs() {
    const home = $('v2-home');
    if (!home) return;
    let box = $('v2-quick');
    if (!box) {
      box = el('div', { id: 'v2-quick', class: 'v2-quick', role: 'group', 'aria-label': 'Quick jobs' });
      home.querySelector('.v2-greet-wrap').after(box);
    }
    box.querySelectorAll('.v2-job').forEach((b) => b.remove());
    for (const [name, view, key] of QUICK_JOBS) {
      if (visible(view) && mayDo(key)) box.append(el('button', { type: 'button', class: 'v2-job', 'data-view': view, text: name }));
    }
    box.hidden = !box.querySelector('.v2-job');
  }


  // ---- Home (owner, 2026-12-10: after Square's Home) ------------------------
  //
  // A greeting, the quick jobs, the Vesopa AI bar, and "Set up your venue"
  // until it is done; then the person's cards (dashboard.js: Today, Needs your
  // attention and Top products on a first visit) and "+ Add cards".

  const STEPS = {
    products: ['Add your products', 'What you sell, its price and where it prints.', 'products', 'Add products'],
    screens: ['Lay out the till screen', 'Put your products on buttons, the way your staff work.', 'screens', 'Lay it out'],
    staff: ['Add your staff', 'Everyone signs on at the till with their own PIN.', 'staff', 'Add staff'],
    till: ['Connect a till', 'Sign a till in to this venue, so its sales arrive here.', 'devices', 'Connect a till'],
    card: ['Take your first card payment', 'Connect a card machine and take a payment at the till.', 'card_payments', 'Set up card payments'],
    printing: ['Set up printing and receipts', 'Your receipt printer, kitchen printers and what a receipt says.', 'idle', 'Set up printing'],
  };
  const SUGGEST = [
    'See what changed since last week, and why',
    'How much did we make today?',
    'Which products make the most profit?',
    'What stock should I reorder?',
    'What should I focus on tomorrow?',
  ];
  const signedInUser = () => (typeof me !== 'undefined' && me) || {};
  const hello = () => {
    const h = new Date().getHours();
    return h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
  };
  const firstName = (u) => {
    const n = String(u.name || '').trim();
    return n && !n.includes('@') ? n.split(/\s+/)[0] : '';
  };

  let suggestTimer = null;
  let skipped = 0;

  function buildHome() {
    const section = $('view-dashboard');
    if (!section) return;
    let home = $('v2-home');
    if (!home) {
      home = el('div', { id: 'v2-home', class: 'v2-home' },
        el('div', { class: 'v2-greet-wrap' },
          el('h1', { id: 'v2-greet', class: 'v2-greet' }),
          el('p', { id: 'v2-greet-sub', class: 'v2-greet-sub' })),
        el('div', { id: 'v2-ai-slot' }),
        el('div', { id: 'v2-setup-slot' }));
      const head = section.querySelector(':scope > .page-head');
      (head || section.firstElementChild).after(home);
      const widgets = $('dash-widgets');
      if (widgets && !$('v2-add-cards')) {
        widgets.after(el('div', { class: 'v2-addcards' },
          el('button', { type: 'button', id: 'v2-add-cards', class: 'v2-pill soft', text: '+ Add cards' })));
        $('v2-add-cards').addEventListener('click', () => setTimeout(() => {
          const bar = $('dash-edit-bar');
          if (bar) bar.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }, 30));
      }
    }
    const u = signedInUser();
    const name = firstName(u);
    $('v2-greet').textContent = name ? `${hello()}, ${name}` : hello();
    const day = new Date().toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });
    $('v2-greet-sub').textContent = [day, u.officeName].filter(Boolean).join(' · ');
    venueAvatars();
    aiBar();
    if (lastSummary) setupCard(lastSummary);
  }

  /**
   * The venue as a round avatar: its logo (Branding) in a circle, or its
   * initials on lime when it has none (owner, 2026-12-11: "circular image
   * ... wherever there is venue pictures"). Beside the greeting on Home and
   * at the top of More. Read once per visit; a new logo shows next visit.
   */
  let venueLogo = null;
  let venueLogoAsked = false;
  function venueAvatar(size) {
    const u = signedInUser();
    const name = String(u.officeName || 'Venue');
    const initials = name.split(/\s+/).filter((w) => /^[A-Za-z0-9]/.test(w)).slice(0, 2).map((w) => w[0]).join('').toUpperCase() || 'V';
    const av = el('span', { class: 'v2-venue-av', style: `--av:${size}px`, 'aria-hidden': 'true' });
    if (venueLogo) av.append(el('img', { src: venueLogo, alt: '' }));
    else av.textContent = initials;
    return av;
  }
  async function venueAvatars() {
    if (!venueLogoAsked && typeof api === 'function') {
      venueLogoAsked = true;
      try { const b = await api('/branding'); venueLogo = (b && b.logo_url) || null; } catch { /* next */ }
      // No receipt logo: the venue's picture from Your Menu Page (its logo,
      // then its banner), which most venues already have (owner, 2026-12-11:
      // "It should have the image already").
      if (!venueLogo) {
        try { const v = await api('/dinein/venue'); venueLogo = (v && (v.logo_url || v.banner_url)) || null; } catch { /* initials */ }
      }
    }
    const wrap = document.querySelector('#v2-home .v2-greet-wrap');
    if (wrap) {
      wrap.querySelector(':scope > .v2-venue-av')?.remove();
      wrap.classList.add('has-av');
      wrap.prepend(venueAvatar(48));
    }
    const panel = $('v2-panel');
    if (panel) {
      let card = $('v2-venue-card');
      const u = signedInUser();
      if (!card) {
        card = el('div', { id: 'v2-venue-card', class: 'v2-venue-card' });
        const grab = panel.querySelector('.v2-grab');
        (grab || panel.firstChild) ? panel.insertBefore(card, grab ? grab.nextSibling : panel.firstChild) : panel.append(card);
      }
      card.replaceChildren(venueAvatar(44),
        el('span', { class: 'v2-venue-words' }, el('b', { text: u.officeName || 'Your venue' }), el('small', { text: u.email || '' })));
    }
  }

  /** "Ask Vesopa AI anything": asked on the Vesopa AI page (vesopa_ai.js, VAI_HANDOFF). */
  function aiBar() {
    const slot = $('v2-ai-slot');
    if (!slot) return;
    if (!visible('vesopa_ai')) { slot.replaceChildren(); clearInterval(suggestTimer); return; }
    if ($('v2-ai')) return;
    const ask = (q) => {
      q = String(q || '').trim();
      if (!q) return;
      window.VAI_HANDOFF = q;
      if (typeof show === 'function') show('vesopa_ai', { userInitiated: true });
    };
    // No line above the bar; the bar's own placeholder is the suggestion: it
    // thins from weight 400 to 100 while it is shown, then rolls up and the
    // next question rolls in (owner, 2026-12-11). Sending it empty asks it.
    const input = el('input', { type: 'text', id: 'v2-ai-input', maxlength: '500', autocomplete: 'off',
      placeholder: '', 'aria-label': 'Ask Vesopa AI' });
    // The first question stays at full weight while the light goes round once;
    // the ones after thin and roll (owner, 2026-12-11).
    const ph = el('span', { class: 'v2-ai-ph', id: 'v2-ai-ph', 'aria-hidden': 'true' }, el('span', { class: 'v2-ai-ph-t', text: SUGGEST[0] }));
    const form = el('form', { id: 'v2-ai', class: 'v2-ai', role: 'search' },
      el('div', { class: 'v2-ai-field' },
        el('span', { class: 'v2-ai-plus', 'aria-hidden': 'true', text: '+' }),
        el('span', { class: 'v2-ai-inwrap' }, input, ph),
        el('button', { type: 'submit', class: 'v2-ai-go', 'aria-label': 'Ask' }, svg('M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z', 20))));
    const shown = () => ph.querySelector('.v2-ai-ph-t:last-child')?.textContent || '';
    const sync = () => form.classList.toggle('typing', !!input.value);
    input.addEventListener('input', sync);
    form.addEventListener('submit', (e) => { e.preventDefault(); ask(input.value || shown()); });
    slot.replaceChildren(form);
    if (!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches)) {
      requestAnimationFrame(() => form.querySelector('.v2-ai-field')?.classList.add('v2-ai-run'));
    }
    let i = 0;
    clearInterval(suggestTimer);
    const still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (!still) {
      suggestTimer = setInterval(() => {
        if (!$('v2-ai-ph') || current !== 'dashboard') return;
        i = (i + 1) % SUGGEST.length;
        // A light runs round the bar from the button, clockwise, as the next
        // question rolls in.
        const field = document.querySelector('#v2-ai .v2-ai-field');
        if (field) { field.classList.remove('v2-ai-run'); void field.offsetWidth; field.classList.add('v2-ai-run'); }
        const old = ph.querySelector('.v2-ai-ph-t:last-child');
        const next = el('span', { class: 'v2-ai-ph-t in', text: SUGGEST[i] });
        if (old) { old.classList.add('out'); setTimeout(() => old.remove(), 650); }
        ph.append(next);
        requestAnimationFrame(() => requestAnimationFrame(() => { next.classList.remove('in'); next.classList.add('thin'); }));
      }, 10000);
    }
  }

  let lastSummary = null;
  document.addEventListener('vesopa:home-summary', (e) => {
    lastSummary = e.detail;
    setupCard(lastSummary);
  });

  /** "Set up your venue": N of 6 done, the next one up, until done or dismissed. */
  function setupCard(sum) {
    const slot = $('v2-setup-slot');
    if (!slot) return;
    const steps = (sum && sum.setup) || [];
    const todo = steps.filter((s) => !s.done && STEPS[s.key] && visible(STEPS[s.key][2]));
    if (!steps.length || sum.setup_dismissed || !todo.length) { slot.replaceChildren(); return; }
    const done = steps.filter((s) => s.done).length;
    const next = todo[skipped % todo.length];
    const [title, body, view, cta] = STEPS[next.key];
    const dismiss = el('button', { type: 'button', class: 'v2-pill text', text: 'Dismiss' });
    const later = el('button', { type: 'button', class: 'v2-pill text', text: todo.length > 1 ? 'Show another' : 'Later' });
    const card = el('section', { class: 'v2-setup', 'aria-labelledby': 'v2-setup-title' },
      el('div', { class: 'v2-setup-head' },
        el('div', {},
          el('h2', { id: 'v2-setup-title', text: 'Set up your venue' }),
          el('p', { text: `${done} of ${steps.length} steps done` })),
        dismiss),
      el('div', { class: 'v2-progress', role: 'progressbar', 'aria-valuemin': '0', 'aria-valuemax': String(steps.length), 'aria-valuenow': String(done), 'aria-label': 'Set-up progress' },
        el('i', { style: `width:${Math.round((done / steps.length) * 100)}%` })),
      el('div', { class: 'v2-upnext' },
        el('div', { class: 'v2-overline', text: 'Up next' }),
        el('h3', { text: title }),
        el('p', { text: body }),
        el('div', { class: 'v2-actions' },
          el('button', { type: 'button', class: 'v2-pill', 'data-view': view, text: cta }),
          later)),
      el('ul', { class: 'v2-steps' }, ...steps.filter((s) => STEPS[s.key]).map((s) =>
        el('li', { class: s.done ? 'done' : '' },
          el('span', { class: 'v2-step-mark', 'aria-hidden': 'true', text: s.done ? '✓' : '' }),
          el('span', { class: 'v2-step-name', text: STEPS[s.key][0] }),
          el('span', { class: 'v2-sr', text: s.done ? ' (done)' : ' (to do)' })))));
    later.addEventListener('click', () => { skipped += 1; setupCard(sum); });
    dismiss.addEventListener('click', async () => {
      sum.setup_dismissed = true;
      slot.replaceChildren();
      try { await api('/home/setup-dismiss', { method: 'PUT', body: JSON.stringify({ dismissed: true }) }); } catch { /* shown again next time */ }
    });
    slot.replaceChildren(card);
  }


  // ---- Notifications (owner, 2026-12-10: "how to request activate notification") ----
  //
  // A browser asks for permission only from a tap, so this is a button: on the
  // first Settings page (a card: on/off, the four kinds, a test) and, once, on
  // Home. The server side is src/bo_push.js; the worker shows them (sw-v2.js).

  const PUSH_KINDS = [
    ['sales', 'Every sale (money in)'],
    ['refunds', 'Refunds and voids (money out)'],
    ['offline', 'Tills and Vesopa Readers offline'],
    ['orders', 'Online, QR and kiosk orders'],
    ['daily', 'Daily takings, at 23:20'],
  ];
  const nav = typeof navigator !== 'undefined' ? navigator : {};
  const pushSupported = () => 'serviceWorker' in nav && typeof window.PushManager === 'function' && typeof window.Notification === 'function';
  const onIphone = () => /iP(hone|ad|od)/.test(nav.userAgent || '');
  const installed = () => (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches) || nav.standalone === true;
  let installEvent = null;
  window.addEventListener && window.addEventListener('beforeinstallprompt', (e) => { e.preventDefault(); installEvent = e; drawPushCard(); drawPushHint(); });

  function keyBytes(b64) {
    const pad = '='.repeat((4 - (b64.length % 4)) % 4);
    const raw = atob((b64 + pad).replace(/-/g, '+').replace(/_/g, '/'));
    return Uint8Array.from(raw, (c) => c.charCodeAt(0));
  }
  async function pushReg() {
    return (await nav.serviceWorker.getRegistration('/v2/'))
      || nav.serviceWorker.register('/sw-v2.js', { scope: '/v2/', updateViaCache: 'none' });
  }
  async function currentSub() {
    if (!pushSupported()) return null;
    const reg = await nav.serviceWorker.getRegistration('/v2/');
    return reg ? reg.pushManager.getSubscription() : null;
  }
  async function turnOnPush(prefs) {
    const cfg = await api('/push/config');
    if (!cfg.ready) throw new Error('Notifications are not set up on the server yet.');
    const perm = await Notification.requestPermission();
    if (perm !== 'granted') throw new Error(perm === 'denied' ? 'Blocked in this browser.' : 'Not turned on.');
    await pushReg();
    const reg = await nav.serviceWorker.ready;
    let sub = await reg.pushManager.getSubscription();
    if (!sub) sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(cfg.publicKey) });
    await api('/push/subscribe', { method: 'POST', body: JSON.stringify({ subscription: sub.toJSON(), prefs }) });
    return sub;
  }

  async function drawPushCard() {
    const section = $('view-modules');
    if (!section || !document.documentElement.dataset.shell) return;
    let card = $('v2-push-card');
    if (!card) {
      card = el('section', { id: 'v2-push-card', class: 'card panel v2-push-card', 'aria-labelledby': 'v2-push-title' });
      const head = section.querySelector(':scope > .page-head');
      (head || section.firstElementChild).after(card);
    }
    const title = el('h3', { id: 'v2-push-title', text: 'Notifications on this device' });
    const say = el('p', { class: 'muted small v2-push-say', role: 'status' });
    const row = el('div', { class: 'v2-actions' });
    const kinds = el('div', { class: 'v2-push-kinds' });
    card.replaceChildren(title, say, kinds, row);
    if (installEvent && !installed()) {
      const inst = el('button', { type: 'button', class: 'v2-pill soft', text: 'Install the app' });
      inst.onclick = async () => { installEvent.prompt(); await installEvent.userChoice.catch(() => {}); installEvent = null; drawPushCard(); };
      row.append(inst);
    }
    if (!pushSupported()) {
      say.textContent = onIphone() && !installed()
        ? 'On iPhone: Share › Add to Home Screen, open Vesopa from the Home Screen, then turn notifications on here.'
        : 'This browser cannot show notifications.';
      return;
    }
    if (Notification.permission === 'denied') {
      say.textContent = 'Blocked in this browser. In Chrome: ⋮ › Settings › Site settings › Notifications › this site › Allow. Then reload.';
      return;
    }
    let sub = null;
    try { sub = await currentSub(); } catch { /* no worker yet */ }
    let state = { subscribed: false, prefs: {} };
    if (sub) {
      try { state = await api(`/push/prefs?endpoint=${encodeURIComponent(sub.endpoint)}`); } catch { /* shown as off */ }
    }
    if (!sub || !state.subscribed || Notification.permission !== 'granted') {
      say.textContent = 'Refunds, tills going offline, new orders and the day’s takings, on this phone or computer.';
      const on = el('button', { type: 'button', class: 'v2-pill', text: 'Turn on notifications' });
      on.onclick = async () => {
        on.disabled = true;
        try { await turnOnPush(Object.fromEntries(PUSH_KINDS.map(([k]) => [k, true]))); } catch (e) { say.textContent = e.message; }
        on.disabled = false;
        drawPushCard();
        dropPushHint();
      };
      row.prepend(on);
      return;
    }
    say.textContent = 'On for this device.';
    for (const [k, label] of PUSH_KINDS) {
      const box = el('input', { type: 'checkbox', 'data-kind': k });
      box.checked = state.prefs[k] !== false;
      box.onchange = async () => {
        const prefs = Object.fromEntries([...kinds.querySelectorAll('input')].map((i) => [i.dataset.kind, i.checked]));
        try { await api('/push/prefs', { method: 'PUT', body: JSON.stringify({ endpoint: sub.endpoint, prefs }) }); say.textContent = 'Saved.'; } catch (e) { say.textContent = e.message; }
      };
      kinds.append(el('label', { class: 'v2-push-kind' }, box, el('span', { text: label })));
    }
    const test = el('button', { type: 'button', class: 'v2-pill soft', text: 'Send a test' });
    test.onclick = async () => {
      try { const r = await api('/push/test', { method: 'POST', body: JSON.stringify({ endpoint: sub.endpoint }) }); say.textContent = r.ok ? 'Sent. It should arrive in a moment.' : 'Could not send. Try turning it off and on.'; } catch (e) { say.textContent = e.message; }
    };
    const off = el('button', { type: 'button', class: 'v2-pill text', text: 'Turn off' });
    off.onclick = async () => {
      try { await api('/push/unsubscribe', { method: 'POST', body: JSON.stringify({ endpoint: sub.endpoint }) }); await sub.unsubscribe(); } catch { /* gone either way */ }
      drawPushCard();
    };
    row.prepend(test, off);
  }

  /**
   * "Get the app", at the top of Home (owner, 2026-12-10: "ask user to add the
   * app to the home screen and once tapped can be added to the android and iOS
   * as a web app with notifications enabled").
   *
   * Three states, one card:
   *   - not installed, Chrome offers an install: Install, then notifications;
   *   - not installed, iPhone or iPad: Add to Home Screen opens the three steps
   *     (Apple has no install button for a site, and only lets an installed
   *     web app ask for notifications; delivery is Apple's own web push with
   *     our VAPID keys, so no APNs key is needed);
   *   - installed (or a computer): Turn on notifications.
   * Gone once notifications are on, or when put away on this device.
   */
  const APP_ICON = '/assets/v2/icon-192.png';
  const onAndroid = () => /Android/i.test(nav.userAgent || '');
  const dismissedApp = () => { try { return localStorage.getItem('vesopa.v2.appCard') === 'no'; } catch { return false; } };

  /*
   * Home's reminders as a stack of folded cards (owner, 2026-12-11): "Add
   * Vesopa to your Home Screen" and "Turn on notifications", one behind the
   * other; every 15 s on Home the top card lifts away and goes to the back.
   * Done is said, then the card slides out: "Added to your Home Screen",
   * "Notifications are on". Chrome offers Install again only once the app has
   * been removed, so a removed app brings its card back by itself.
   */
  // "Not now" rests a card for a week, then it comes back (owner, 2026-12-11:
  // "why in my home screen I'm not watching the home screen adding card"); it
  // used to hide it for good, and the old "no" no longer counts.
  const SNOOZE_MS = 7 * 24 * 60 * 60 * 1000;
  const dismissedKind = (k) => { try { const v = Number(localStorage.getItem(`vesopa.v2.appCard.${k}`)); return v > 0 && Date.now() - v < SNOOZE_MS; } catch { return false; } };
  // Whether the app is installed on this device although this page is open in
  // a browser tab: Chrome answers from the manifest's related_applications.
  async function appInstalledElsewhere() {
    try {
      if (typeof nav.getInstalledRelatedApps !== 'function') return false;
      return (await nav.getInstalledRelatedApps()).some((a) => a.platform === 'webapp');
    } catch { return false; }
  }
  async function pendingHints() {
    const out = [];
    // Notifications first: whether this device already gets them decides the
    // install card too (owner, 2026-12-11: "Notifications enabled but why
    // showed this card").
    let notifyOn = false;
    if (pushSupported()) {
      if (Notification.permission === 'granted') {
        let sub = null;
        try { sub = await currentSub(); } catch { /* no worker yet */ }
        notifyOn = !!sub;
      }
      if (!notifyOn && Notification.permission !== 'denied' && !dismissedKind('notify')) out.push('notify');
    }
    if (!installed() && !dismissedKind('install')) {
      // Chrome's own Install offer, when it makes one, always shows. The
      // "Show me how" card for Android is only for a device that still needs
      // the app for notifications: on Android, Chrome sends them from the tab
      // too, so once they are on the card has nothing left to give. On iPhone
      // notifications need the Home Screen app, so its card stays.
      const m = installEvent ? 'install' : onIphone() ? 'ios' : (onAndroid() && !notifyOn) ? 'android' : null;
      if (m && !(await appInstalledElsewhere())) out.unshift(m);
    }
    return out;
  }
  const HINT_SAY = {
    install: ['Get the Vesopa app', 'Opens full screen from your Home Screen, with notifications for sales, refunds, offline tills and orders.', 'Install'],
    ios: ['Add Vesopa to your Home Screen', 'It opens like an app, and on iPhone that is what lets it send you notifications.', 'Show me how'],
    android: ['Add Vesopa to your Home Screen', 'Opens full screen, like an app, with notifications.', 'Show me how'],
    notify: ['Turn on notifications', 'Every sale and refund, tills going offline, new orders and the day’s takings, on this device.', 'Turn on'],
  };
  let hintTimer = null;
  function hintDone(card, words) {
    card.classList.add('ok');
    card.querySelector('.v2-app-title').textContent = words;
    card.querySelector('.v2-app-say').textContent = '';
    const tick = el('span', { class: 'v2-app-tick', 'aria-hidden': 'true' }, svg('M5 12l5 5 9-10', 22));
    card.querySelector('.v2-app-icon').replaceWith(tick);
    card.querySelector('.v2-app-do')?.remove();
    setTimeout(() => {
      const h = card.offsetHeight;
      card.style.height = `${h}px`;
      card.classList.add('out');
      setTimeout(() => { card.remove(); restack(); }, 520);
    }, 1600);
  }
  function restack() {
    const stack = $('v2-push-hint');
    if (!stack) return;
    const cards = [...stack.querySelectorAll(':scope > .v2-app-card:not(.out)')];
    if (!cards.length) { stack.remove(); return; }
    stack.classList.toggle('many', cards.length > 1);
    cards.forEach((c, i) => { c.style.zIndex = String(10 - i); c.dataset.depth = String(Math.min(i, 2)); c.inert = i > 0; });
  }
  function rotateHints() {
    const stack = $('v2-push-hint');
    if (!stack || current !== 'dashboard' || document.hidden || stack.matches(':hover, :focus-within')) return;
    const cards = [...stack.querySelectorAll(':scope > .v2-app-card:not(.out)')];
    if (cards.length < 2 || reduceMotion()) { if (cards.length > 1 && reduceMotion()) { stack.append(cards[0]); restack(); } return; }
    const top = cards[0];
    top.classList.add('lift');
    setTimeout(() => { top.classList.remove('lift'); stack.append(top); restack(); }, 420);
  }
  async function drawPushHint() {
    const slot = $('v2-setup-slot');
    if (!slot) return;
    const modes = await pendingHints();
    let stack = $('v2-push-hint');
    if (!modes.length) { if (stack) stack.remove(); return; }
    if (!stack) {
      stack = el('div', { id: 'v2-push-hint', class: 'v2-app-stack', role: 'region', 'aria-label': 'Set up this device' });
      // At the top of Home, under the greeting.
      const greet = document.querySelector('#v2-home .v2-greet-wrap');
      if (greet) greet.after(stack); else slot.before(stack);
    }
    // Keep cards that still apply (in their order), add new ones at the back.
    const have = new Map([...stack.children].map((c) => [c.dataset.mode, c]));
    have.forEach((c, m) => { if (!modes.includes(m) && !c.classList.contains('ok')) c.remove(); });
    for (const mode of modes) {
      if (have.has(mode)) continue;
      const say = HINT_SAY[mode];
      const go = el('button', { type: 'button', class: 'v2-pill', text: say[2] });
      const no = el('button', { type: 'button', class: 'v2-app-x', 'aria-label': 'Not now' }, svg('M6 6l12 12M18 6L6 18', 18));
      const note = el('p', { class: 'v2-app-say', role: 'status', text: say[1] });
      const card = el('section', { class: 'v2-app-card', 'aria-label': say[0], 'data-mode': mode },
        el('img', { class: 'v2-app-icon', src: APP_ICON, alt: '', width: '48', height: '48' }),
        el('div', { class: 'v2-app-text' }, el('h3', { class: 'v2-app-title', text: say[0] }), note),
        el('div', { class: 'v2-app-do' }, go),
        no);
      stack.append(card);
      no.onclick = () => {
        try { localStorage.setItem(`vesopa.v2.appCard.${mode === 'notify' ? 'notify' : 'install'}`, String(Date.now())); } catch { /* private mode */ }
        card.style.height = `${card.offsetHeight}px`;
        card.classList.add('out');
        setTimeout(() => { card.remove(); restack(); }, 520);
      };
      go.onclick = async () => {
        if (mode === 'install') {
          go.disabled = true;
          let choice = null;
          try { installEvent.prompt(); choice = await installEvent.userChoice; } catch { /* closed */ }
          installEvent = null;
          go.disabled = false;
          if (choice && choice.outcome === 'accepted') hintDone(card, 'Added to your Home Screen');
        } else if (mode === 'ios' || mode === 'android') {
          howToInstall(mode);
        } else {
          go.disabled = true;
          try {
            await turnOnPush(Object.fromEntries(PUSH_KINDS.map(([k]) => [k, true])));
            hintDone(card, 'Notifications are on');
          } catch (e) { note.textContent = e.message; go.disabled = false; }
        }
      };
    }
    restack();
    if (!hintTimer && typeof setInterval === 'function') hintTimer = setInterval(rotateHints, 15000);
  }
  // Added from Chrome's own menu, or from the card: said, then gone.
  window.addEventListener && window.addEventListener('appinstalled', () => {
    installEvent = null;
    const c = document.querySelector('#v2-push-hint > .v2-app-card[data-mode="install"], #v2-push-hint > .v2-app-card[data-mode="android"]');
    if (c && !c.classList.contains('ok')) hintDone(c, 'Added to your Home Screen');
  });
  function dropPushHint() { const h = $('v2-push-hint'); if (h) h.remove(); }

  /**
   * Products on a phone: Search is a button beside Add product, lit while a
   * search or filter is on, and the search and filters open as a sheet from
   * the bottom (owner, 2026-12-10, screenshot of Products). The fields are the
   * page's own, moved into the sheet and back, so app.js's filtering is
   * untouched and nothing is filtered twice.
   */
  // Which pages get it, and how each one searches. A page whose bar filters as
  // you type (Products, Customers) gets "Show N"; one that searches on a
  // button (Sales Explorer) presses that button.
  const FIND_PAGES = {
    products: { title: 'Search products', beside: 'add-product' },
    sales_explorer: { title: 'Search sales' },
    customers: { title: 'Search customers' },
    stock: { title: 'Filter stock', word: 'Filter', bar: ':scope > .rd-card > .rr-controls', fields: ':scope > label' },
    // Export PDF and Filter side by side, one height (owner, 2026-12-11).
    bill_report: { title: 'Filter bills', word: 'Filter', bar: ':scope > #br-bar', beside: 'br-export' },
  };
  function findBar(view) {
    const section = $(`view-${view}`);
    const cfg = FIND_PAGES[view] || {};
    return section && section.querySelector(cfg.bar || ':scope > .tbl-bar');
  }
  const fieldSel = (view) => (FIND_PAGES[view] || {}).fields || ':scope > .sp-pick';
  function filterFind(view) {
    const cfg = FIND_PAGES[view];
    const section = $(`view-${view}`);
    const bar = findBar(view);
    if (!cfg || !section || !bar || !bar.querySelector(fieldSel(view))) return;
    bar.classList.add('v2-sheeted');
    bar.closest('.rd-card')?.classList.add('v2-sheeted-card');
    let btn = $(`v2-find-${view}`);
    if (!btn) {
      const head = section.querySelector(':scope > .page-head');
      let row = cfg.beside ? $(cfg.beside)?.parentElement : null;
      if (cfg.beside && row && !row.classList.contains('v2-head-actions')) {
        const beside = $(cfg.beside);
        row = el('div', { class: 'v2-head-actions' });
        beside.replaceWith(row);
        row.append(beside);
      }
      if (!row) { row = el('div', { class: 'v2-head-actions v2-head-solo' }); head.append(row); }
      btn = el('button', { type: 'button', id: `v2-find-${view}`, class: 'v2-find-btn', 'aria-haspopup': 'dialog' },
        svg('M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14z M20 20l-3.5-3.5', 18),
        el('span', { class: 'v2-find-btn-word', text: cfg.word || 'Search' }),
        el('span', { class: 'v2-find-btn-n', hidden: '' }));
      btn.addEventListener('click', () => openFilterFind(view));
      row.append(btn);
      // Whatever changes the filters (the sheet, Clear, a socket push), the
      // button says so.
      bar.addEventListener('input', () => markFilterFind(view));
      bar.addEventListener('change', () => markFilterFind(view));
    }
    markFilterFind(view);
  }
  /**
   * A page's actions as round icons at the right of its title, on a phone
   * (owner, 2026-12-11: "switch to top right icon buttons ... every page
   * wherever possible with proper icons"): Filter (its count as a badge),
   * Search, Export / Print as iOS's share symbol, Add / New as a lime +.
   * The buttons themselves move, so every handler works as before; their
   * words stay as the accessible name. A button with no clear icon stays.
   */
  const HEAD_ICONS = [
    [/^(add|new)\b/i, 'M12 5v14 M5 12h14', 'add'],
    [/export|print|pdf|download/i, 'M12 15V3 M8 7l4-4 4 4 M5 11v8a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-8', 'share'],
  ];
  const FILTER_ICON = 'M4 6h16 M7 12h10 M10 18h4';
  const SEARCH_ICON = 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14z M20 20l-3.5-3.5';
  function headIcons(view) {
    if (!window.matchMedia('(max-width: 760px)').matches) return;
    const section = $(`view-${view}`);
    const head = section && section.querySelector(':scope > .page-head');
    const h2 = head && head.querySelector('h2');
    if (!h2) return;
    let row = head.querySelector('.v2-title-row');
    if (!row) {
      row = el('div', { class: 'v2-title-row' });
      h2.replaceWith(row);
      row.append(h2, el('div', { class: 'v2-title-actions' }));
    }
    const box = row.querySelector('.v2-title-actions');
    const label = (b) => (b.getAttribute('aria-label') || b.textContent || '').replace(/\s+/g, ' ').trim();
    const cands = [...head.querySelectorAll(':scope > .btn, :scope > button, :scope > .v2-head-actions > .btn, :scope > .v2-head-actions > button, :scope > .v2-head-actions > .v2-find-btn')]
      .filter((b) => !b.classList.contains('v2-ib') && !b.hidden);
    for (const b of cands) {
      let path = null, kind = '';
      if (b.classList.contains('v2-find-btn')) {
        path = ((FIND_PAGES[view] || {}).word === 'Filter') ? FILTER_ICON : SEARCH_ICON;
        kind = 'find';
        const old = b.querySelector(':scope > svg');
        if (old) old.remove();
      } else {
        const hit = HEAD_ICONS.find(([re]) => re.test(label(b)));
        if (!hit) continue;
        [, path, kind] = hit;
        if (!b.querySelector('.v2-ib-word')) {
          const word = el('span', { class: 'v2-ib-word' });
          word.append(...b.childNodes);
          b.append(word);
        }
        if (!b.getAttribute('aria-label')) b.setAttribute('aria-label', label(b));
      }
      b.classList.add('v2-ib', `v2-ib-${kind}`);
      if (!b.title) b.title = b.getAttribute('aria-label') || label(b);
      const ico = svg(path, 21);
      ico.classList.add('v2-ib-ico');
      b.prepend(ico);
      box.append(b);
    }
    // Filter last, nearest the thumb; Add first.
    [...box.children].sort((a, b) => rankIb(a) - rankIb(b)).forEach((b) => box.append(b));
    head.querySelectorAll(':scope > .v2-head-actions').forEach((r) => { r.hidden = !r.querySelector('.btn, button, .v2-find-btn'); });
  }
  const rankIb = (b) => (b.classList.contains('v2-ib-add') ? 0 : b.classList.contains('v2-ib-share') ? 1 : 2);

  /**
   * Pull down to refresh (owner, 2026-12-11): from the top of a page, pull
   * down; a round arrow comes down with the finger and turns as it goes.
   * Past the line (72 px) it turns lime and flips: let go and the page reads
   * its figures again while it spins. Let go before the line and it slides
   * back up, nothing done. Not while a sheet or dialog is open.
   */
  (function pullToRefresh() {
    if (!document.addEventListener) return;
    const LINE = 72, MAX = 120;
    let y0 = null, x0 = 0, pulled = 0, busy = false, pill = null, scroller = null;
    const phone = () => window.matchMedia('(max-width: 760px)').matches;
    const make = () => {
      if (pill) return pill;
      pill = el('div', { class: 'v2-ptr', 'aria-hidden': 'true' });
      pill.innerHTML = '<svg viewBox="0 0 24 24" width="22" height="22"><path d="M20 12a8 8 0 1 1-2.34-5.66"/><path d="M20 4v5h-5"/></svg>';
      document.body.append(pill);
      return pill;
    };
    const place = (d, ready) => {
      const p = make();
      p.classList.toggle('ready', ready);
      p.style.transition = 'none';
      p.style.transform = `translate(-50%, ${Math.round(d - 56)}px) rotate(${Math.round(d * 3)}deg)`;
      p.style.opacity = String(Math.min(1, d / 40));
    };
    const hide = () => {
      if (!pill) return;
      // Back up the way it came: the turn unwinds anticlockwise as it goes (owner, 2026-12-11).
      pill.style.transition = 'transform .45s cubic-bezier(.32,.72,0,1), opacity .35s ease';
      pill.style.transform = 'translate(-50%, -56px) rotate(0deg)';
      pill.style.opacity = '0';
      pill.classList.remove('ready', 'spin');
    };
    document.addEventListener('touchstart', (e) => {
      if (busy || !phone() || e.touches.length !== 1) return;
      if (document.querySelector('.modal-back, .v2-find.v2-find-full, #v2-splash') || document.body.classList.contains('v2-sheet-open')) return;
      const main = document.querySelector('main');
      // Never from a strip that slides sideways (the Vesopa AI tabs, quick
      // jobs, chips): a sideways swipe drifts down a little and was being
      // taken as a pull (owner, 2026-12-11: "the slider ... not working").
      if (!main || !main.contains(e.target) || e.target.closest('input, textarea, select, .rr-scroll, [data-no-ptr], .seg, #vai-tabs, .v2-quick, .vai-chips, .dv-tabs, .v2-tabs, .tbl-scroll, .chart')) return;
      scroller = main.scrollTop > 0 ? null : main;
      if (!scroller || (document.scrollingElement && document.scrollingElement.scrollTop > 0)) return;
      y0 = e.touches[0].clientY;
      x0 = e.touches[0].clientX;
      pulled = 0;
    }, { passive: true });
    document.addEventListener('touchmove', (e) => {
      if (y0 === null) return;
      const dy = e.touches[0].clientY - y0;
      // A move more sideways than down is not a pull.
      if (!pulled && Math.abs(e.touches[0].clientX - x0) > Math.abs(dy)) { y0 = null; return; }
      if (dy <= 0 || scroller.scrollTop > 0) { if (pulled) hide(); y0 = dy < -4 ? null : y0; pulled = 0; return; }
      // Resistance: the arrow moves less than the finger, as on iOS.
      pulled = Math.min(MAX, dy * 0.55);
      if (e.cancelable) e.preventDefault();
      place(pulled, pulled >= LINE);
    }, { passive: false });
    const end = async () => {
      if (y0 === null) return;
      y0 = null;
      if (pulled < LINE) { pulled = 0; hide(); return; }
      pulled = 0;
      busy = true;
      const p = make();
      p.style.transition = 'transform .2s ease';
      p.style.transform = `translate(-50%, ${LINE - 40}px) rotate(${LINE * 3}deg)`;
      p.classList.add('spin');
      if (navigator.vibrate) try { navigator.vibrate(10); } catch { /* not supported */ }
      // Let go past the line: the arrow goes, and the page shows what is
      // happening the usual way, the lime bar across the top and the page's
      // skeleton, both gone the moment the figures are in (owner, 2026-12-11).
      hide();
      try {
        if (typeof paintSkeleton === 'function') paintSkeleton(current);
        if (typeof loadbar === 'object' && loadbar.start) loadbar.start();
        if (typeof render === 'function') await render();
      } catch { /* the page says what went wrong */ }
      busy = false;
    };
    document.addEventListener('touchend', end, { passive: true });
    document.addEventListener('touchcancel', () => { y0 = null; pulled = 0; hide(); }, { passive: true });
  })();

  function filterState(view) {
    const bar = findBar(view);
    const fields = bar ? [...bar.querySelectorAll(':is(.sp-pick, label) :is(input, select)')] : [];
    let n = 0, q = '';
    for (const f of fields) {
      const on = f.tagName === 'SELECT' ? f.selectedIndex > 0 && f.value !== '' : f.value.trim() !== '';
      if (!on) continue;
      n += 1;
      if (!q && (f.type === 'search' || f.type === 'text' || !f.type)) q = f.value.trim();
    }
    return { n, q };
  }
  function markFilterFind(view) {
    const btn = $(`v2-find-${view}`);
    if (!btn) return;
    const f = filterState(view);
    btn.classList.toggle('on', f.n > 0);
    btn.querySelector('.v2-find-btn-word').textContent = f.q ? `“${f.q.length > 14 ? f.q.slice(0, 13) + '…' : f.q}”` : f.n ? 'Filtered' : ((FIND_PAGES[view] || {}).word || 'Search');
    const n = btn.querySelector('.v2-find-btn-n');
    n.hidden = f.n === 0;
    n.textContent = String(f.n);
    const name = (FIND_PAGES[view] || {}).word === 'Filter' ? 'Filter' : 'Search and filter';
    btn.setAttribute('aria-label', f.n ? `${name}, ${f.n} on` : name);
    btn.title = name;
  }
  function openFilterFind(view) {
    const cfg = FIND_PAGES[view];
    const bar = findBar(view);
    if (!bar) return;
    const fields = [...bar.querySelectorAll(fieldSel(view))];
    const homes = fields.map((f) => [f, f.nextSibling]);
    const run = bar.querySelector(':scope > .btn.primary');
    const clearBtn = [...bar.querySelectorAll(':scope > button')].find((b) => /clear/i.test(b.textContent));
    const count = bar.querySelector(':scope > [id$="-count"]');
    const back = el('div', { class: 'modal-back v2-howto-back' });
    const clear = el('button', { type: 'button', class: 'btn ghost', text: 'Clear' });
    const show = el('button', { type: 'submit', class: 'btn primary' });
    const body = el('div', { class: 'v2-find-sheet-fields' });
    const box = el('form', { class: 'modal v2-find-sheet', role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': 'v2-find-sheet-title' },
      el('h3', { id: 'v2-find-sheet-title', text: cfg.title }), body,
      el('div', { class: 'modal-actions' }, clear, show));
    fields.forEach((f) => body.append(f));
    back.append(box);
    const label = () => {
      if (run) { show.textContent = run.textContent.trim() || 'Search'; return; }
      // "4 of 84 products" -> "Show 4 products", live as the fields change.
      const t = ((count || {}).textContent || '').trim().replace(/ of \d+/, '');
      show.textContent = /^\d/.test(t) ? `Show ${t}` : 'Show results';
    };
    label();
    const watch = new MutationObserver(label);
    if (count) watch.observe(count, { childList: true, characterData: true, subtree: true });
    const close = () => {
      watch.disconnect();
      // The fields go back where they came from, in their order.
      [...homes].reverse().forEach(([f, next]) => bar.insertBefore(f, next && next.parentNode === bar ? next : null));
      back.classList.add('out');
      setTimeout(() => back.remove(), 200);
      document.body.classList.remove('v2-sheet-open');
      markFilterFind(view);
      const main = document.querySelector('main');
      const list = $(`view-${view}`).querySelector(':scope > .card, :scope table');
      if (main && list) main.scrollTo({ top: Math.max(0, list.getBoundingClientRect().top + main.scrollTop - 140), behavior: 'smooth' });
    };
    clear.onclick = () => {
      if (clearBtn) clearBtn.click();
      else fields.forEach((l) => l.querySelectorAll('input, select').forEach((f) => {
        if (f.tagName === 'SELECT') f.selectedIndex = 0; else f.value = '';
        f.dispatchEvent(new Event(f.tagName === 'SELECT' ? 'change' : 'input', { bubbles: true }));
      }));
      label();
    };
    box.addEventListener('submit', (e) => { e.preventDefault(); if (run) run.click(); close(); });
    back.addEventListener('click', (e) => { if (e.target === back) close(); });
    document.addEventListener('keydown', function esc(e) { if (e.key === 'Escape' && back.isConnected) { document.removeEventListener('keydown', esc); close(); } });
    document.body.append(back);
    document.body.classList.add('v2-sheet-open');
    // The keyboard comes up once the sheet has slid in, not halfway, and only
    // for a search box.
    setTimeout(() => { const q = body.querySelector('input[type=search]'); if (q && !filterState(view).n) q.focus({ preventScroll: true }); }, 300);
  }

  /**
   * Home on a phone: the live till board (owner, 2026-12-11: "a text like
   * field button showing live value changing with the sales paid of each till
   * ... the most selling ... at the left ... rolling number animation slow
   * and speed and slow again ... refund indicator red ... configured ...
   * a bottom sheet").
   *
   * One row of till cards that swipes: each till's takings for the chosen
   * period, rolling to the new figure (ease in, fast, ease out) whenever a
   * sale lands; a green mark and "+£" on a new sale, a red one and "−£" on a
   * refund. Sorted by takings, by number of sales or by name; the Live card
   * at the start opens the sheet for that. Tapping a till still shows that
   * till's figures; "All tills" goes back. The figures are the page's own
   * (app.js sitesData), re-read from the server on every sale and refund.
   */
  const BOARD_KEY = 'vesopa.v2.tillBoard';
  const boardPrefs = () => {
    try { return { sort: 'takings', empty: true, marks: true, roll: true, ...JSON.parse(localStorage.getItem(BOARD_KEY) || '{}') }; }
    catch { return { sort: 'takings', empty: true, marks: true, roll: true }; }
  };
  const saveBoard = (p) => { try { localStorage.setItem(BOARD_KEY, JSON.stringify(p)); } catch { /* private mode */ } };
  const lastSeen = new Map(); // terminal -> { gross, refunds }
  const pounds2 = (minor) => `£${(Math.round(minor) / 100).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
  const easeInOut = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
  function rollTo(node, from, to, ms = 1400) {
    if (!boardPrefs().roll || reduceMotion() || from === to) { node.textContent = pounds2(to); return; }
    const start = performance.now();
    const step = (now) => {
      const t = Math.min(1, (now - start) / ms);
      node.textContent = pounds2(from + (to - from) * easeInOut(t));
      if (t < 1 && node.isConnected) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }
  /*
   * Two fields, Site and Till, in place of the rows of chips (owner,
   * 2026-12-11: "get rid of the all sites and all tills ... the live system
   * ... both in the home page ... follow Apple style"). Each field shows what
   * is chosen and its takings, live: the figure rolls to each new value and
   * the field flashes green on a sale, red on a refund. Tapping one opens an
   * inset grouped list from the bottom: sorted by takings or by sales, each
   * site or till with its own live figure, the options as switches.
   * Choosing drives the page's own controls (the site chips and the One till
   * list, hidden), so the figures below change exactly as before.
   */
  const scopeNow = () => (typeof siteFilter !== 'undefined' ? siteFilter : '') || '';
  function liveData() {
    const d = (typeof sitesData !== 'undefined' && sitesData && Array.isArray(sitesData.sites)) ? sitesData : null;
    if (!d) return null;
    const sel = $('site-till');
    const names = new Map(sel ? [...sel.options].slice(1).map((o) => [o.value, shortTill(o.textContent)]) : []);
    const sites = d.sites.map((x) => ({
      key: `site=${x.id}`, name: x.name, colour: x.colour,
      gross: Number(x.gross_minor) || 0, sales: Number(x.sales) || 0,
      refunds: (x.tills || []).reduce((a, t) => a + (Number(t.refunds) || 0), 0),
    }));
    const tills = d.sites.flatMap((x) => (Array.isArray(x.tills) ? x.tills : [])).map((t) => ({
      key: `till=${encodeURIComponent(t.terminal)}`, term: t.terminal, name: names.get(t.terminal) || shortTill(t.label || t.terminal),
      gross: Number(t.gross_minor) || 0, sales: Number(t.sales) || 0, refunds: Number(t.refunds) || 0,
    }));
    const all = { gross: tills.reduce((a, t) => a + t.gross, 0), sales: tills.reduce((a, t) => a + t.sales, 0), refunds: tills.reduce((a, t) => a + t.refunds, 0) };
    return { sites, tills, all, hasSites: !!d.has_sites };
  }
  const shortTill = (n) => String(n || '').replace(/^(Android|iPhone|iPad) \(Vesopa Go\)\s*/i, 'Go ');
  const sortBy = (list) => {
    const p = boardPrefs();
    const f = p.sort === 'sales' ? (a, b) => b.sales - a.sales || b.gross - a.gross
      : p.sort === 'name' ? (a, b) => a.name.localeCompare(b.name) : (a, b) => b.gross - a.gross;
    return [...list].sort(f);
  };
  function markMove(node, key, now) {
    const before = lastSeen.get(key);
    lastSeen.set(key, { gross: now.gross, refunds: now.refunds });
    if (!before || !boardPrefs().marks) return;
    const cls = now.refunds > before.refunds ? 'v2-live-refund' : now.gross > before.gross ? 'v2-live-sale' : '';
    if (!cls) return;
    node.classList.remove('v2-live-refund', 'v2-live-sale');
    void node.offsetWidth;
    node.classList.add(cls);
    const tag = node.querySelector('.v2-live-tag');
    if (tag) tag.textContent = cls === 'v2-live-refund' ? 'Refund' : `+${pounds2(now.gross - before.gross)}`;
    setTimeout(() => node.classList.remove(cls), 4000);
  }
  function tillChips() {
    const bar = $('site-bar');
    if (!bar || !window.matchMedia('(max-width: 760px)').matches) return;
    const data = liveData();
    let box = $('v2-live-fields');
    if (!box) {
      box = el('div', { id: 'v2-live-fields', class: 'v2-live-fields' });
      bar.prepend(box);
      const sel = $('site-till');
      if (sel) new MutationObserver(() => tillChips()).observe(sel, { childList: true });
    }
    const scope = scopeNow();
    const site = data && data.sites.find((x) => x.key === scope);
    const till = data && data.tills.find((x) => x.key === scope || `till=${x.term}` === scope);
    const field = (kind, caption, name, now, key) => {
      const before = lastSeen.get(key);
      const value = el('b', { class: 'v2-live-value', text: pounds2(before ? before.gross : now.gross) });
      const b = el('button', { type: 'button', class: 'v2-live-field', 'aria-haspopup': 'dialog', 'data-kind': kind },
        el('span', { class: 'v2-live-cap' }, el('span', { class: 'v2-board-dot', 'aria-hidden': 'true' }), el('span', { text: caption })),
        el('span', { class: 'v2-live-name', text: name }),
        value,
        el('span', { class: 'v2-live-tag', 'aria-hidden': 'true' }),
        svg('M8 10l4 4 4-4', 18));
      b.addEventListener('click', () => openLiveSheet(kind));
      if (before) rollTo(value, before.gross, now.gross); else rollTo(value, 0, now.gross, 1000);
      markMove(b, key, now);
      return b;
    };
    if (!data) { box.replaceChildren(); return; }
    const kids = [];
    if (data.hasSites) kids.push(field('site', 'Site', site ? site.name : 'All sites', site || data.all, site ? site.key : 'sites*'));
    kids.push(field('till', 'Till', till ? till.name : 'All tills', till || (site ? data.all : data.all), till ? till.key : 'tills*'));
    box.replaceChildren(...kids);
    box.classList.toggle('one', kids.length === 1);
  }
  function chooseScope(key) {
    if (key.startsWith('till=')) {
      const sel = $('site-till');
      if (!sel) return;
      sel.value = decodeURIComponent(key.slice(5));
      sel.dispatchEvent(new Event('change', { bubbles: true }));
    } else {
      const chip = document.querySelector(`#site-chips [data-site-q="${CSS.escape(key)}"]`);
      if (chip) chip.click();
    }
  }
  function openLiveSheet(kind) {
    const back = el('div', { class: 'modal-back v2-howto-back' });
    const box = el('div', { class: 'modal v2-live-sheet', role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': 'v2-live-title' });
    back.append(box);
    const seg = (value, label) => {
      const b = el('button', { type: 'button', class: 'v2-seg-btn', 'aria-pressed': String(boardPrefs().sort === value), text: label });
      b.addEventListener('click', () => { saveBoard({ ...boardPrefs(), sort: value }); draw(); });
      return b;
    };
    const toggle = (key, label, hint) => {
      const i = el('input', { type: 'checkbox', role: 'switch', class: 'v2-switch' });
      i.checked = !!boardPrefs()[key];
      i.addEventListener('change', () => { saveBoard({ ...boardPrefs(), [key]: i.checked }); draw(); tillChips(); });
      return el('label', { class: 'v2-list-row' }, el('span', { class: 'v2-list-main' }, el('span', { text: label }), hint ? el('small', { text: hint }) : null), i);
    };
    const close = () => { clearInterval(tick); back.classList.add('out'); setTimeout(() => back.remove(), 200); document.body.classList.remove('v2-sheet-open'); };
    const draw = () => {
      const data = liveData();
      if (!data) return;
      const scope = scopeNow();
      const rows = kind === 'site' ? data.sites : data.tills;
      const list = sortBy(boardPrefs().empty ? rows : rows.filter((x) => x.sales > 0 || x.key === scope));
      const row = (key, name, now, rank, colour) => {
        const on = key === scope || (key === '' && !scope) || (key && `till=${decodeURIComponent(key.slice(5))}` === scope && key.startsWith('till='));
        const value = el('b', { class: 'v2-list-value', text: pounds2((lastSeen.get(`row:${key}`) || now).gross) });
        const b = el('button', { type: 'button', class: `v2-list-row v2-list-pick${on ? ' on' : ''}`, 'aria-pressed': String(on) },
          rank ? el('span', { class: 'v2-list-rank', text: String(rank) }) : el('span', { class: 'v2-list-rank all', 'aria-hidden': 'true' }, svg('M4 12h16', 14)),
          colour ? el('i', { class: 'v2-list-dot', style: `background:${colour}` }) : null,
          el('span', { class: 'v2-list-main' }, el('span', { text: name }),
            el('small', { text: `${now.sales} sale${now.sales === 1 ? '' : 's'}${now.refunds ? ` · ${now.refunds} refund${now.refunds === 1 ? '' : 's'}` : ''}` })),
          value,
          el('span', { class: 'v2-list-check', 'aria-hidden': 'true' }, on ? svg('M5 12l5 5 9-10', 18) : null),
          el('span', { class: 'v2-live-tag', 'aria-hidden': 'true' }));
        b.addEventListener('click', () => { chooseScope(key || (kind === 'site' ? '' : 'till=')); close(); });
        const before = lastSeen.get(`row:${key}`);
        if (before) rollTo(value, before.gross, now.gross);
        markMove(b, `row:${key}`, now);
        return b;
      };
      box.replaceChildren(
        el('div', { class: 'v2-live-head' },
          el('h3', { id: 'v2-live-title', text: kind === 'site' ? 'Sites' : 'Tills' }),
          el('span', { class: 'v2-live-cap' }, el('span', { class: 'v2-board-dot', 'aria-hidden': 'true' }), el('span', { text: 'Live' }))),
        el('div', { class: 'v2-seg', role: 'group', 'aria-label': 'Sort by' }, seg('takings', 'Takings'), seg('sales', 'Sales'), seg('name', 'Name')),
        el('div', { class: 'v2-list' },
          row('', kind === 'site' ? 'All sites' : 'All tills', data.all, 0, null),
          ...list.map((x, i) => row(x.key, x.name, x, i + 1, x.colour))),
        el('p', { class: 'v2-list-label', text: 'Options' }),
        el('div', { class: 'v2-list' },
          toggle('marks', 'Sale and refund marks', 'Green on a sale, red on a refund'),
          toggle('roll', 'Rolling numbers'),
          toggle('empty', kind === 'site' ? 'Sites with no sales yet' : 'Tills with no sales yet')),
        el('div', { class: 'v2-list' },
          (() => { const m = el('button', { type: 'button', class: 'v2-list-row v2-list-link' }, el('span', { class: 'v2-list-main' }, el('span', { text: 'Sites & tills' }), el('small', { text: 'Names, which site each till is in' })), svg('M9 6l6 6-6 6', 16));
            m.addEventListener('click', () => { close(); $('site-manage')?.click(); }); return m; })()),
        el('div', { class: 'modal-actions' }, (() => { const d = el('button', { type: 'button', class: 'btn primary', text: 'Done' }); d.onclick = close; return d; })()));
    };
    draw();
    // Live while open: the page re-reads its figures on every sale and refund.
    const tick = setInterval(() => { if (back.isConnected) draw(); }, 4000);
    back.addEventListener('click', (e) => { if (e.target === back) close(); });
    document.body.append(back);
    document.body.classList.add('v2-sheet-open');
  }

  /**
   * Lists on a phone: each row two lines, with the rest one tap away
   * (owner, 2026-12-10, Sales Explorer: "maximum of two lines ... at the right
   * show the expansion button ... once expanded there should be a cancel
   * button ... once another opened the previous one should collapse").
   *
   * Line one is what the row is (item, name ...) with its amount on the right;
   * line two the date and up to two short facts. Everything the row already
   * holds is still in it, hidden, so opening is instant: nothing is fetched.
   * A row that opens something itself (a receipt) still does on a tap; the
   * arrow is what expands it.
   */
  const CHEVRON = 'M6 9l6 6 6-6';
  const reduceMotion = () => window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  function compactCards(view) {
    if (!narrow()) return;
    const section = $(`view-${view}`);
    if (!section) return;
    section.querySelectorAll('table').forEach((table) => {
      if (table.classList.contains('rr-table') || table.querySelector('#products')) return;
      const body = table.tBodies[0];
      if (!body) return;
      const run = () => {
        if (!table.classList.contains('table-cards')) return;
        [...body.rows].forEach((tr) => {
          editOnly(tr);
          // A card says nothing about what is not there ("Accounting code —").
          [...tr.cells].forEach((c) => {
            if (c.hasAttribute('data-label') && !c.querySelector('input, select, img, button') && /^[—–-]?$/.test(c.textContent.trim())) c.classList.add('v2-empty');
          });
          shortWords(tr);
          compactRow(tr);
        });
      };
      run();
      if (!body.dataset.v2Compact) {
        body.dataset.v2Compact = '1';
        new MutationObserver(() => setTimeout(run, 0)).observe(body, { childList: true });
      }
    });
  }
  function compactRow(tr) {
    if (tr.dataset.v2c) return;
    // A cell's parts with a space between them ("Fanta" "Starters · Soft
    // Drinks" read as "FantaStarters" when its text was taken whole).
    // Parts only the desktop shows (.sk-name-badge) are left out; a second
    // line (.sk-line2) carries on the same phrase ("8 (1.33 Pack of 6)").
    const parts = (c) => [...c.childNodes].filter((n) => !(n.classList && n.classList.contains('sk-name-badge')));
    const val = (c) => parts(c).reduce((out, n) => {
      const t = n.textContent.replace(/\s+/g, ' ').trim();
      if (!t) return out;
      if (n.classList && n.classList.contains('sk-line2')) return out ? `${out} ${t}` : t;
      return out ? `${out} · ${t}` : t;
    }, '');
    // "1d5f6761 · T1": a part marked .br-t belongs to the title itself.
    const titleParts = (c) => {
      const ps = parts(c).map((n) => [n, n.textContent.replace(/\s+/g, ' ').trim()]).filter(([, t]) => t);
      if (!ps.length) return { main: '', tags: [] };
      const tags = [];
      for (const [n, t] of ps.slice(1)) { if (n.classList && n.classList.contains('br-t')) tags.push(t); else break; }
      return { main: ps[0][1], tags };
    };
    const first = (c) => { const t = titleParts(c); return [t.main, ...t.tags].join(' · '); };
    // The title as words: a tag ("T1") set apart by weight, not colour (owner, 2026-12-11).
    const titleEl = (c) => {
      const t = titleParts(c);
      return el('b', { class: 'v2-sum-title' }, el('span', { class: t.tags.length ? 'v2-sum-ref' : '', text: t.main }),
        ...t.tags.flatMap((g) => [el('span', { class: 'v2-sum-sep', text: ' · ' }), el('span', { class: 'v2-sum-tag', text: g })]));
    };
    const lab = (c) => c.getAttribute('data-label') || '';
    const cells = [...tr.cells].filter((c) => !c.matches('.row-actions-cell, .pick-col, .drag-cell, [colspan], .v2-no-sum'));
    const filled = cells.filter((c) => val(c) && !/^[—–-]$/.test(val(c)));
    if (!cells.some((c) => lab(c))) return;
    // A few short facts: one line under the name, nothing to open (owner,
    // 2026-12-11: "this information is very short and can be shown in the line").
    if (filled.length < 4) {
      if (!filled.length || filled.some((c) => val(c).length > 28)) return;
      tr.dataset.v2c = '1';
      const name = filled.find((c) => /^(name|item|product|title|key|label|department|sub department)/i.test(lab(c))) || filled[0];
      const facts = filled.filter((c) => c !== name).map((c) => (lab(c) ? `${lab(c)} ${val(c)}` : val(c)));
      tr.prepend(el('td', { class: 'v2-sum v2-sum-flat' },
        el('div', { class: 'v2-sum-main' }, el('b', { class: 'v2-sum-title', text: val(name) }), facts.length ? el('span', { class: 'v2-sum-sub', text: facts.join(' · ') }) : null)));
      filled.forEach((c) => c.classList.add('v2-in-sum'));
      tr.classList.add('v2-flat');
      return;
    }
    tr.dataset.v2c = '1';
    const pick = (re) => filled.find((c) => re.test(lab(c)));
    // A title is words, never a bare count (Loyalty Schemes' "Customers 6"
    // was its cards' title, owner's recording 2026-12-15: "this screen also broken").
    const wordy = (c) => !/^[\d.,£%\s-]+$/.test(val(c));
    const title = filled.find((c) => wordy(c) && /^(item|product|name|scheme|department|customer|staff|member|title|description|supplier|who|user|device|what|reason|deal|group)\b/i.test(lab(c)))
      || filled.find((c) => wordy(c) && !/when|date|time/i.test(lab(c))) || filled[0];
    const money = filled.filter((c) => c !== title && /^[-−]?£/.test(val(c)));
    const amount = money.find((c) => /total|gross|amount|value|balance|price|paid/i.test(lab(c))) || money[money.length - 1];
    // A stock row leads with how many there are; its value sits under it
    // (owner, 2026-12-11: "stock number should be the priority").
    const count = pick(/^(in stock|on hand|stock|count|qty)$/i);
    const date = pick(/when|date|time|day|created|last|started|expir/i);
    const say = (c) => (/^[\d.,]+$/.test(val(c)) && lab(c) ? `${lab(c)} ${val(c)}` : val(c));
    // Two short facts, the telling ones first (stock, status, quantity), never a dash.
    const rank = (c) => (/stock|status|qty|quantity|level|department|site|till|scheme|role/i.test(lab(c)) ? 0 : 1);
    const rest = filled
      .filter((c) => !c.classList.contains('v2-no-sum'))
      // "In stock" says nothing a count does not (owner, 2026-12-11: "No need to write in stock").
      .filter((c) => !/^in stock$/i.test(val(c)))
      .filter((c) => c !== title && c !== amount && c !== date && c !== count && val(c).length <= 24 && !/^[—–-]$/.test(val(c)) && !/^—\s*\/\s*—$/.test(val(c)))
      .sort((a, b) => rank(a) - rank(b))
      .slice(0, 2);
    // A row may carry a flag of its own (Stock Levels: "Out of stock", "Selling
    // fast · 2 days"): a coloured label under the name, not said again in line two.
    const flag = tr.dataset.v2Flag || '';
    const sub = [date, ...rest].filter((c) => c && c !== title && !(flag && /^status$/i.test(lab(c)))).map(say).join(' · ');

    const tog = el('button', { type: 'button', class: 'v2-sum-tog', 'aria-expanded': 'false', 'aria-label': 'Show details' }, svg(CHEVRON, 20));
    const sum = el('td', { class: 'v2-sum' },
      el('div', { class: 'v2-sum-main' }, titleEl(title),
        flag ? el('span', { class: `v2-sum-flag${tr.dataset.v2FlagTone === 'bad' ? ' bad' : ''}`, text: flag }) : null,
        (() => {
          // What else the title cell says (a department under a name) leads line two.
          const more = val(title).slice(first(title).length).replace(/^ · /, '');
          const line = [more, sub].filter(Boolean).join(' · ');
          if (!line) return null;
          // Each fact whole: one that does not fit moves to the next line,
          // rather than being cut off mid-word (owner, 2026-12-11).
          const facts = line.split(' · ');
          return el('span', { class: 'v2-sum-sub v2-sum-facts' }, el('span', { class: 'v2-facts-in' }, ...facts.map((f) => el('span', { class: 'v2-fact', text: f }))));
        })()),
      count
        ? (() => {
          // "-12 (-2.00 Pack of 6)": the count big, its value under it like money,
          // the packs a quiet line (owner, 2026-12-11: "Pack of xyz can be shown like showing the money").
          const m = val(count).match(/^(\S+)\s*\((.+)\)$/);
          const packs = m ? m[2].replace(/^([-−]?\d+)\.00\b/, '$1').replace(/^([-−]?[\d.]+)\s+/, '$1 × ') : '';
          return el('span', { class: 'v2-sum-amt v2-sum-count' }, el('b', { text: m ? m[1] : val(count) }),
            amount ? el('span', { class: 'v2-sum-money', text: val(amount) }) : null,
            packs ? el('small', { text: packs }) : null);
        })()
        : amount ? el('span', { class: 'v2-sum-amt', text: val(amount) }) : null,
      tog);
    // No Close: the arrow at the top folds the card (owner, 2026-12-11: "no
    // need cancel maybe as collapse is there"). The row's own buttons go on one
    // line, an icon and one word each.
    const foot = el('td', { class: 'v2-sum-foot' });
    shortWords(tr);
    // What line one already says is not said again underneath.
    [title, amount, count].forEach((c) => c && c.classList.add('v2-in-sum'));
    // A row that can be edited says so, beside Close; Delete is in its sheet.
    // Only when the row's own buttons are folded away; otherwise Edit is
    // already in the line of actions.
    const editBtn = tr.querySelector('.v2-edit-only');
    if (editBtn && editBtn.closest('td.row-actions-cell')) {
      const ed = el('button', { type: 'button', class: 'v2-pill v2-sum-view' }, el('span', { text: 'Edit' }));
      ed.addEventListener('click', (e) => { e.stopPropagation(); editBtn.click(); });
      foot.prepend(ed);
    }
    // A row that opens a receipt says so, beside Close.
    if (tr.matches('[data-receipt]')) {
      const view = el('button', { type: 'button', class: 'v2-pill v2-sum-view' }, el('span', { text: 'View receipt' }));
      view.addEventListener('click', (e) => { e.stopPropagation(); if (typeof showReceipt === 'function') showReceipt(tr.dataset.receipt); });
      foot.prepend(view);
    }
    tr.append(sum, foot);
    tr.classList.add('v2-compact');
    tog.addEventListener('click', (e) => { e.stopPropagation(); openRow(tr, !tr.classList.contains('v2-open')); });
    // A row with nothing of its own to open expands on a tap anywhere.
    if (!tr.matches('[data-receipt], [data-open], [onclick]')) {
      tr.addEventListener('click', (e) => {
        if (e.target.closest('button, a, input, select, label, textarea, .v2-sum-foot')) return;
        openRow(tr, !tr.classList.contains('v2-open'));
      });
    }
  }
  /* One word for each of a card's buttons ("Book a delivery" -> Delivery). */
  const SHORT = [[/^cards?\b/i, 'Cards'], [/deliver/i, 'Delivery'], [/count/i, 'Count'], [/movement|history/i, 'History'], [/setting/i, 'Settings'],
    [/wallet|on a phone/i, 'Wallet'], [/^print/i, 'Print'], [/^edit/i, 'Edit'], [/^(delete|remove)/i, 'Delete'],
    [/^(view|open)/i, 'Open'], [/duplicate|copy/i, 'Copy'], [/^refund/i, 'Refund'], [/^resend|^send/i, 'Send']];
  function shortWords(tr) {
    tr.querySelectorAll('td.row-actions-cell > button, td:has(> .ibtn, > .icon-btn) > button').forEach((b) => {
      const name = (b.getAttribute('title') || b.getAttribute('aria-label') || b.textContent || '').replace(/\s+/g, ' ').trim();
      if (!name || b.dataset.short) return;
      const hit = SHORT.find(([re]) => re.test(name));
      const words = name.split(' ');
      b.dataset.short = hit ? hit[1] : words.length === 1 ? name : words[words.length - 1].replace(/^./, (c) => c.toUpperCase());
      if (!b.getAttribute('aria-label')) b.setAttribute('aria-label', name);
    });
  }
  function openRow(tr, open) {
    if (open) [...tr.parentNode.querySelectorAll(':scope > tr.v2-open')].filter((r) => r !== tr).forEach((r) => openRow(r, false));
    const from = tr.offsetHeight;
    tr.classList.toggle('v2-open', open);
    const tog = tr.querySelector('.v2-sum-tog');
    if (tog) { tog.setAttribute('aria-expanded', String(open)); tog.setAttribute('aria-label', open ? 'Hide details' : 'Show details'); }
    const to = tr.offsetHeight;
    if (from !== to && tr.animate && !reduceMotion()) {
      tr.animate([{ height: `${from}px` }, { height: `${to}px` }], { duration: 260, easing: 'cubic-bezier(.32, .72, 0, 1)' });
    }
    if (open) {
      // The whole card in view once it has opened.
      setTimeout(() => {
        const main = document.querySelector('main');
        if (!main) return;
        const r = tr.getBoundingClientRect();
        const bottom = window.innerHeight - 96;
        if (r.bottom > bottom) main.scrollBy({ top: Math.min(r.bottom - bottom, r.top - 120), behavior: reduceMotion() ? 'auto' : 'smooth' });
      }, 270);
    }
  }

  /**
   * Forms on a phone move forward the way a phone expects (2026-12-10:
   * "maintain proper user flow"): the keyboard's Return key reads Next, and
   * Done on the step's last field. app.js setupWizard does the moving.
   */
  const FIELD = 'input:not([type=hidden]):not([type=checkbox]):not([type=radio]):not([type=file]):not([type=color]):not([type=range]):not([disabled]):not([readonly]), select:not([disabled])';
  function fieldsHere(form) {
    const step = form.querySelector('.wiz-step:not([hidden])') || form;
    return [...step.querySelectorAll(FIELD)].filter((f) => f.offsetParent !== null);
  }
  function markEnterKeys(form) {
    const list = fieldsHere(form);
    list.forEach((f, i) => f.setAttribute('enterkeyhint', i === list.length - 1 ? 'done' : 'next'));
  }
  document.addEventListener('focusin', (e) => {
    const form = e.target.closest?.('#modal-root form');
    if (form && e.target.matches(FIELD)) markEnterKeys(form);
  });
  /** The steps for a phone with no install button, as a sheet from the bottom. */
  function howToInstall(kind) {
    const share = 'M12 3v12 M8 7l4-4 4 4 M6 11H5a1 1 0 0 0-1 1v8a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-8a1 1 0 0 0-1-1h-1';
    const plus = 'M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z M12 8v8 M8 12h8';
    const dots = 'M12 5h.01 M12 12h.01 M12 19h.01';
    const bell = 'M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9 M10 21a2 2 0 0 0 4 0';
    const chrome = /CriOS/.test(nav.userAgent || '');
    const steps = kind === 'ios' ? [
      [share, 'Tap Share', chrome ? 'In Chrome it is at the top, beside the address.' : 'The square with an arrow, in Safari’s bar (or under •••).'],
      [plus, 'Tap “Add to Home Screen”', 'Scroll down the list if you do not see it. Keep “Open as Web App” on.'],
      [bell, 'Open Vesopa from your Home Screen', 'Then tap Turn on notifications on Home.'],
    ] : [
      [dots, 'Tap ⋮ in Chrome', 'Top right of the screen.'],
      [plus, 'Tap “Add to Home screen”', 'Then Install.'],
      [bell, 'Open Vesopa from your Home screen', 'Then tap Turn on notifications on Home.'],
    ];
    const back = el('div', { class: 'modal-back v2-howto-back' });
    const done = el('button', { type: 'button', class: 'btn primary', text: 'Done' });
    const box = el('div', { class: 'modal v2-howto', role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': 'v2-howto-title' },
      el('h3', { id: 'v2-howto-title', text: 'Add Vesopa to your Home Screen' }),
      el('ol', { class: 'v2-howto-steps' }, ...steps.map(([d, t, sub], i) => el('li', {},
        el('span', { class: 'v2-howto-n', text: String(i + 1) }),
        el('span', { class: 'v2-howto-icon' }, svg(d, 22)),
        el('span', { class: 'v2-howto-words' }, el('b', { text: t }), el('span', { text: sub }))))),
      el('div', { class: 'modal-actions' }, done));
    back.append(box);
    const close = () => { back.remove(); document.body.classList.remove('v2-sheet-open'); };
    done.onclick = close;
    back.addEventListener('click', (e) => { if (e.target === back) close(); });
    document.body.append(back);
    document.body.classList.add('v2-sheet-open');
  }

  // A tapped notification: the page it is about, without a reload.
  if (nav.serviceWorker && nav.serviceWorker.addEventListener) {
    nav.serviceWorker.addEventListener('message', (e) => {
      const m = e.data || {};
      if (m.type !== 'vesopa:open' || typeof m.url !== 'string' || !m.url.startsWith('/v2')) return;
      history.pushState({}, '', m.url);
      window.dispatchEvent(new PopStateEvent('popstate'));
    });
  }


  // ---- Lists on a phone: cards, never a table that scrolls sideways ---------
  //
  // Owner, 2026-12-10 (Stock Levels on a phone: names cut off under four icon
  // buttons, the whole table sliding sideways). In /v2/, a list table that had
  // opted out of the phone card layout (data-no-cards) becomes cards like every
  // other list; report tables (.rr-table) keep their columns, they are read
  // across. app.js's cardsOnPhone() does the work once the page has loaded.
  function phoneCards(view) {
    if (!narrow()) return;
    const section = $(`view-${view}`);
    if (!section) return;
    // Any other list too wide for the page becomes cards, as on a phone
    // (owner, 2026-12-15: "Why I have to just swipe?"). A list that fits
    // stays a table; one with no headings to label its cards keeps scrolling.
    const tooWide = () => section.querySelectorAll('table:not(.table-cards):not(.rr-table):not(.pl-preview-table)').forEach((t) => {
      if (!t.tHead || !t.offsetParent || t.closest('.modal, .receipt-paper, .v2-keep-table')) return;
      const box = t.parentElement;
      if (t.scrollWidth > box.clientWidth + 2 && typeof cardsOnPhone === 'function') cardsOnPhone(t);
    });
    tooWide();
    // Lists drawn after the page opens (most load their rows) are checked as they land.
    if (!section.dataset.v2Wide) {
      section.dataset.v2Wide = '1';
      let t = null;
      const soon = () => { if (t) return; t = requestAnimationFrame(() => { t = null; if (current === view && narrow()) { tooWide(); compactCards(view); } }); };
      new MutationObserver(soon).observe(section, { childList: true, subtree: true });
      // A list can grow wider after its rows land (pictures, fonts): its page's size says so.
      if (typeof ResizeObserver === 'function') new ResizeObserver(soon).observe(section);
    }
    section.querySelectorAll('table[data-no-cards]:not(.rr-table)').forEach((t) => {
      t.removeAttribute('data-no-cards');
      t.dataset.v2Cards = '1';
      if (typeof cardsOnPhone === 'function') cardsOnPhone(t);
    });
  }


  // ---- Find: spelling and everyday words ---------------------------------------

  // What people call a page, when it is not what the page is called.
  const SAYINGS = [
    [['refund', 'refunds', 'void', 'voids', 'receipt', 'receipts', 'bill', 'bills', 'reprint'], ['bill_report']],
    [['z', 'x', 'zreport', 'xreport', 'cashup', 'cash', 'drawer', 'eod', 'endofday'], ['till_report']],
    [['takings', 'sales', 'revenue', 'income', 'turnover', 'figures', 'money'], ['run_report', 'report', 'sales_explorer']],
    [['price', 'prices', 'item', 'items', 'menu', 'product', 'dish', 'drink', 'drinks', 'plu'], ['products']],
    [['rota', 'shift', 'shifts', 'clock', 'clocking', 'hours', 'timesheet'], ['timesheets']],
    [['test', 'testing', 'training', 'train', 'trainee', 'practice', 'practise', 'demo', 'sandbox'], ['test_venue']],
    [['staff', 'employee', 'employees', 'waiter', 'pin', 'pins', 'clerk', 'team'], ['staff']],
    [['login', 'logins', 'password', 'user', 'users', 'manager', 'access'], ['users', 'user_roles']],
    [['printer', 'printers', 'print', 'printing'], ['idle', 'virtual_printers', 'printer_categories']],
    [['card', 'cardmachine', 'dojo', 'teya', 'terminal', 'reader', 'payment', 'payments'], ['card_payments', 'devices']],
    [['music', 'spotify', 'apple', 'playlist', 'speaker', 'speakers', 'soloist', 'play'], ['vesopa_play']],
    [['xero', 'accounting', 'accounts', 'accountant', 'bookkeeping', 'books', 'ledger', 'invoice', 'vat'], ['accounting']],
    [['till', 'tills', 'device', 'devices', 'offline', 'wifi', 'tablet'], ['devices']],
    [['layout', 'buttons', 'button', 'screen', 'screens', 'keys'], ['screens']],
    [['table', 'tables', 'floor', 'floorplan', 'seating'], ['tables']],
    [['logo', 'header', 'footer', 'receiptdesign'], ['receipt_designer']],
    [['vat', 'tax'], ['tax']],
    [['stock', 'inventory', 'count', 'levels'], ['stock', 'stock_takes']],
    [['supplier', 'suppliers', 'delivery', 'deliveries', 'order', 'po'], ['stock_suppliers', 'stock_orders']],
    [['waste', 'wastage', 'spill', 'broken'], ['stock_wastage']],
    [['discount', 'discounts', 'offer', 'offers', 'deal', 'happyhour', 'promo', 'promotion'], ['promotions', 'mix_match']],
    [['loyalty', 'points', 'member', 'members', 'membership'], ['loyalty', 'memberships', 'customers']],
    [['gift', 'giftcard', 'voucher', 'vouchers'], ['gift_cards', 'vouchers']],
    [['customer', 'customers', 'guest', 'guests'], ['customers']],
    [['kitchen', 'kds', 'chef'], ['kitchen']],
    [['qr', 'online', 'dinein', 'website', 'takeaway'], ['dinein', 'dinein_qr', 'dinein_orders']],
    [['kiosk', 'selfservice', 'express'], ['express']],
    [['ai', 'advisor', 'ask', 'question'], ['vesopa_ai']],
    [['notification', 'notifications', 'alerts', 'push'], ['modules']],
    [['backup', 'backups', 'restore'], ['backups']],
    [['log', 'history', 'activity', 'audit'], ['activity_log']],
  ];

  /** How many single-letter edits turn a into b (stops counting past 2). */
  function edits(a, b) {
    if (Math.abs(a.length - b.length) > 2) return 3;
    let prev = Array.from({ length: b.length + 1 }, (_, j) => j);
    for (let i = 1; i <= a.length; i++) {
      const cur = [i];
      let low = i;
      for (let j = 1; j <= b.length; j++) {
        cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
        low = Math.min(low, cur[j]);
      }
      if (low > 2) return 3;
      prev = cur;
    }
    return prev[b.length];
  }
  const nearWord = (w, v) => (v.startsWith(w) && w.length >= 3) || (w.length >= 4 && edits(w, v) <= (w.length >= 7 ? 2 : 1));

  /** Pages for a search that matched nothing exactly: misspellings, and everyday words. */
  function nearPages(q, pages) {
    const words = q.replace(/[^a-z0-9 ]/g, ' ').split(/\s+/).filter(Boolean);
    const joined = words.join('');
    const score = new Map();
    const add = (view, n) => score.set(view, (score.get(view) || 0) + n);
    for (const [say, views] of SAYINGS) {
      if (words.some((w) => say.some((x) => x === w || nearWord(w, x))) || say.includes(joined)) views.forEach((v, i) => add(v, 3 - i * 0.5));
    }
    for (const p of pages) {
      const its = p.text.split(/\s+/);
      for (const w of words) if (its.some((x) => nearWord(w, x))) add(p.view, 2);
    }
    return [...score.entries()].sort((a, b) => b[1] - a[1])
      .map(([v]) => pages.find((p) => p.view === v)).filter(Boolean);
  }

  // ---- Find anything -------------------------------------------------------

  function index() {
    const out = [];
    for (const b of document.querySelectorAll('#rail .nav[data-view]')) {
      const view = b.dataset.view;
      if (!visible(view)) continue;
      const page = pageName(view);
      const area = groupOf(view)?.name || 'More';
      out.push({ view, title: page, where: area, text: `${page} ${area}`.toLowerCase() });
      const section = $(`view-${view}`);
      if (!section) continue;
      for (const h of section.querySelectorAll('.card h3, .rd-card h3, .panel h3')) {
        // A card in one of the page's own hidden panels (Wallet, Gym, Express
        // tabs, previews) cannot be landed on: leave it out.
        const shut = h.closest('[hidden]');
        if (shut && shut !== section) continue;
        const t = h.textContent.replace(/\s+/g, ' ').trim();
        if (t && t.length < 60) out.push({ view, title: t, where: `${page}, ${area}`, card: h.closest('.rd-card, .card'), text: `${t} ${page}`.toLowerCase() });
      }
    }
    return out;
  }

  let findFrom = null;
  // Pages people open most, on this device: the first rows of Find (owner, 2026-12-11).
  const FREQ_KEY = 'vesopa.v2.freq';
  const freqOf = () => { try { return JSON.parse(localStorage.getItem(FREQ_KEY) || '{}') || {}; } catch { return {}; } };
  const countVisit = (view) => {
    if (!view || view === 'dashboard') return;
    try { const f = freqOf(); f[view] = (f[view] || 0) + 1; localStorage.setItem(FREQ_KEY, JSON.stringify(f)); } catch { /* private mode */ }
  };
  const phoneFind = () => !!(window.matchMedia && window.matchMedia('(max-width: 760px)').matches);
  const FIND_EASE = 'cubic-bezier(.32, .72, 0, 1)';
  // The search grows out of the icon that opened it: to the left, then down to full screen.
  const fromIcon = (card) => {
    const icon = $('v2-find-open');
    const r = icon && icon.getBoundingClientRect();
    if (!r || !r.width) return null;
    const W = window.innerWidth, H = card.getBoundingClientRect().height || window.innerHeight;
    return `inset(${Math.max(0, r.top)}px ${Math.max(0, W - r.right)}px ${Math.max(0, H - r.bottom)}px ${Math.max(0, r.left)}px round ${r.height / 2}px)`;
  };
  function openFind() {
    if ($('v2-find')) return $('v2-find-input').focus();
    findFrom = document.activeElement;
    const all = index();
    const full = phoneFind();
    const list = el('div', { class: 'v2-find-list', role: 'listbox', id: 'v2-find-list' });
    const input = el('input', { id: 'v2-find-input', type: 'search', placeholder: full ? 'Search pages and settings' : 'Find a page or a setting', autocomplete: 'off', enterkeyhint: 'search', 'aria-label': 'Find anything', 'aria-controls': 'v2-find-list' });
    const clear = el('button', { type: 'button', class: 'v2-find-clear', 'aria-label': 'Clear', hidden: '' }, svg('M8 8l8 8M16 8l-8 8', 14));
    const cancel = el('button', { type: 'button', class: 'v2-find-cancel', text: 'Cancel' });
    const hideKb = el('button', { type: 'button', class: 'v2-find-kb', 'aria-label': 'Hide keyboard', hidden: '' },
      svg('M3 5h18v10H3z M7 9h.01 M11 9h.01 M15 9h.01 M7 12h10 M9 19l3 2.5 3-2.5', 20));
    const head = full
      ? el('div', { class: 'v2-find-head' },
        el('div', { class: 'v2-find-field' }, svg('M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14z M20 20l-3.5-3.5', 18), input, clear), cancel)
      : input;
    const card = el('div', { class: 'v2-find-card' }, head, list);
    if (full) card.append(hideKb);
    const box = el('div', { id: 'v2-find', class: `v2-find${full ? ' v2-find-full' : ''}`, role: 'dialog', 'aria-modal': 'true', 'aria-label': 'Find anything' }, card);
    let hits = [];
    let sections = [];
    let at = 0;
    let aiFor = '';
    let aiTimer = null;
    const pages = all.filter((x) => !x.card);
    // One list from the sections, so the arrow keys move through all of them.
    const render = () => {
      hits = sections.flatMap((sec) => sec.items);
      at = Math.min(at, Math.max(0, hits.length - 1));
      const out = [];
      let i = 0;
      for (const sec of sections) {
        if (sec.label) out.push(el('div', { class: `v2-find-sub${sec.ai ? ' ai' : ''}`, text: sec.label }));
        if (sec.note) out.push(el('p', { class: 'v2-empty', text: sec.note }));
        for (const h of sec.items) {
          const n = i++;
          const b = el('button', { type: 'button', role: 'option', class: `v2-find-item${h.ask ? ' v2-find-ask' : ''}`, 'aria-selected': String(n === at) },
            el('b', { text: h.title }), el('span', { text: h.where }));
          b.addEventListener('click', () => go(h));
          out.push(b);
        }
      }
      if (!hits.length && !sections.some((x) => x.note)) out.push(el('p', { class: 'v2-empty', text: 'Nothing found.' }));
      list.replaceChildren(...out);
      const sel = list.querySelector('[aria-selected="true"]');
      if (sel) sel.scrollIntoView({ block: 'nearest' });
    };
    const draw = () => {
      const q = input.value.trim().toLowerCase();
      const words = q.split(/\s+/).filter(Boolean);
      clearTimeout(aiTimer);
      clear.hidden = !input.value;
      if (!words.length) {
        const f = freqOf();
        const top = pages.filter((x) => f[x.view]).sort((a, b) => f[b.view] - f[a.view]).slice(0, 3);
        const seen = new Set(top.map((x) => x.view));
        sections = top.length
          ? [{ label: 'Frequent', items: top }, { label: 'All pages', items: pages.filter((x) => !seen.has(x.view)).slice(0, 40) }]
          : [{ items: pages.slice(0, 40) }];
        return render();
      }
      const exact = all.filter((x) => words.every((w) => x.text.includes(w))).slice(0, 40);
      const exPages = exact.filter((x) => !x.card), exSet = exact.filter((x) => x.card);
      sections = full && exPages.length && exSet.length
        ? [{ label: 'Pages', items: exPages }, { label: 'Settings', items: exSet }]
        : [{ items: exact }];
      // Ask Vesopa AI the words typed, as the last row.
      const askAi = full && q.length >= 3 && typeof visible === 'function' && visible('vesopa_ai');
      if (exact.length < 3) {
        // Spelling and everyday words (owner, 2026-12-10: "if clients are searching anything wrong we can suggest pages").
        const seen = new Set(exact.map((x) => x.view + (x.card ? `|${x.title}` : '')));
        const near = nearPages(q, pages).filter((x) => !seen.has(x.view)).slice(0, 5);
        if (near.length) sections.push({ label: exact.length ? 'Did you mean' : `Nothing called "${input.value.trim()}". Did you mean`, items: near });
      }
      if (askAi) sections.push({ label: 'Vesopa AI', ai: true, ask: true, items: [{ view: 'vesopa_ai', title: `Ask “${input.value.trim()}”`, where: 'Vesopa AI', ask: input.value.trim() }] });
      render();
      if (!exact.length && q.length >= 3 && typeof api === 'function') {
        aiTimer = setTimeout(async () => {
          aiFor = q;
          const askAt = sections.findIndex((x) => x.ask);
          sections.splice(askAt < 0 ? sections.length : askAt, 0, { label: 'Vesopa AI suggests', ai: true, items: [], note: 'Thinking…' });
          render();
          let views = [];
          try {
            const r = await api('/find/suggest', { method: 'POST', body: JSON.stringify({ q, pages: pages.map(({ view, title, where }) => ({ view, title, where })) }) });
            views = (r && r.views) || [];
          } catch { views = []; }
          if (aiFor !== q || !$('v2-find')) return;
          const ai = sections.find((x) => x.ai && !x.ask);
          const shown = new Set(sections.flatMap((x) => x.items).map((x) => x.view));
          ai.items = views.map((v) => pages.find((p) => p.view === v)).filter((p) => p && !shown.has(p.view));
          ai.note = ai.items.length ? '' : (views.length ? '' : 'No better match.');
          if (!ai.items.length && views.length) sections = sections.filter((x) => x !== ai);
          render();
        }, 450);
      }
    };
    const go = (h) => {
      closeFind(true);
      if (h.ask) window.VAI_HANDOFF = h.ask;
      if (typeof show === 'function') show(h.view, { userInitiated: true });
      if (h.card) {
        setTimeout(() => {
          const section = $(`view-${h.view}`);
          if (section && section.v2Pick) section.v2Pick(h.card);
          h.card.scrollIntoView({ behavior: 'smooth', block: 'start' });
          h.card.classList.add('v2-flash');
          setTimeout(() => h.card.classList.remove('v2-flash'), 1600);
        }, 50);
      }
    };
    input.addEventListener('input', () => { at = 0; draw(); });
    input.addEventListener('keydown', (e) => {
      if (e.key === 'ArrowDown') { at = Math.min(at + 1, hits.length - 1); render(); e.preventDefault(); }
      if (e.key === 'ArrowUp') { at = Math.max(at - 1, 0); render(); e.preventDefault(); }
      if (e.key === 'Enter' && hits[at]) go(hits[at]);
    });
    box.addEventListener('click', (e) => { if (e.target === box) closeFind(); });
    if (full) {
      clear.addEventListener('click', () => { input.value = ''; at = 0; draw(); input.focus(); });
      cancel.addEventListener('click', () => closeFind());
      // Hide the keyboard: the button, or starting to scroll the results.
      hideKb.addEventListener('click', () => input.blur());
      list.addEventListener('touchmove', () => { if (document.activeElement === input) input.blur(); }, { passive: true });
      // Take only the space the on-screen keyboard leaves.
      const vv = window.visualViewport;
      const fit = () => {
        if (!box.isConnected) return;
        const h = vv ? vv.height : window.innerHeight;
        box.style.height = `${Math.round(h)}px`;
        box.style.top = `${Math.round(vv ? vv.offsetTop : 0)}px`;
        const kb = window.innerHeight - h > 120 || (document.activeElement === input && !!navigator.virtualKeyboard && navigator.virtualKeyboard.boundingRect && navigator.virtualKeyboard.boundingRect.height > 0);
        box.classList.toggle('v2-kb', kb);
        hideKb.hidden = !kb;
      };
      if (vv) { vv.addEventListener('resize', fit); vv.addEventListener('scroll', fit); }
      input.addEventListener('focus', () => setTimeout(fit, 250));
      input.addEventListener('blur', () => setTimeout(fit, 250));
      box.v2Unfit = () => { if (vv) { vv.removeEventListener('resize', fit); vv.removeEventListener('scroll', fit); } };
      fit();
      document.documentElement.classList.add('v2-find-on');
    }
    document.body.append(box);
    draw();
    input.focus();
    if (full && card.animate && !(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches)) {
      const start = fromIcon(card);
      if (start) {
        card.animate([{ clipPath: start }, { clipPath: 'inset(0 0 0 0 round 0px)' }], { duration: 380, easing: FIND_EASE });
        head.animate([{ opacity: 0, transform: 'translateY(-4px)' }, { opacity: 1, transform: 'none' }], { duration: 260, delay: 120, easing: 'ease', fill: 'backwards' });
        list.animate([{ opacity: 0, transform: 'translateY(12px)' }, { opacity: 1, transform: 'none' }], { duration: 300, delay: 160, easing: FIND_EASE, fill: 'backwards' });
      }
    }
  }

  function closeFind(fast) {
    const f = $('v2-find');
    if (!f || f.v2Closing) return;
    const done = () => {
      if (f.v2Unfit) f.v2Unfit();
      f.remove();
      document.documentElement.classList.remove('v2-find-on');
      if (!fast && findFrom && document.contains(findFrom)) findFrom.focus();
      findFrom = null;
    };
    const card = f.querySelector('.v2-find-card');
    const end = !fast && f.classList.contains('v2-find-full') && card && card.animate
      && !(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) && fromIcon(card);
    if (!end) return done();
    f.v2Closing = true;
    const inp = $('v2-find-input');
    if (inp) inp.blur();
    card.animate([{ clipPath: 'inset(0 0 0 0 round 0px)' }, { clipPath: end, opacity: .6 }], { duration: 300, easing: FIND_EASE, fill: 'forwards' }).finished.then(done, done);
  }

  // ---- Feedback ------------------------------------------------------------

  const ASK_EVERY_MS = 14 * 24 * 60 * 60 * 1000;
  const askedRecently = (view) => {
    try { return Date.now() - Number(localStorage.getItem(`vesopa.v2.fb.${view}`) || 0) < ASK_EVERY_MS; } catch { return true; }
  };
  const askedThisVisit = () => {
    try { return sessionStorage.getItem('vesopa.v2.fb.asked') === '1'; } catch { return true; }
  };

  function openFeedback(trigger) {
    if ($('v2-fb')) return;
    const view = current;
    let rating = null;
    const stars = el('div', { class: 'v2-fb-stars', role: 'radiogroup', 'aria-label': 'Rating, 1 to 5' });
    for (let n = 1; n <= 5; n++) {
      const b = el('button', { type: 'button', role: 'radio', 'aria-checked': 'false', 'aria-label': `${n} out of 5`, text: String(n) });
      b.addEventListener('click', () => {
        rating = n;
        stars.querySelectorAll('button').forEach((x, i) => x.setAttribute('aria-checked', String(i + 1 === n)));
      });
      stars.append(b);
    }
    const comment = el('textarea', { rows: '3', maxlength: '2000', placeholder: trigger === 'button' ? 'What works, what doesn’t, what is missing?' : 'Anything to add? (optional)', 'aria-label': 'Comment' });
    const status = el('span', { class: 'v2-fb-status', role: 'status' });
    const send = el('button', { type: 'button', class: 'v2-btn ink', text: 'Send' });
    const close = el('button', { type: 'button', class: 'v2-fb-close', 'aria-label': 'Close', text: '×' });
    const box = el('aside', { id: 'v2-fb', class: 'v2-fb', 'aria-label': 'Feedback' },
      el('div', { class: 'v2-fb-head' }, el('b', { text: trigger === 'button' ? 'Feedback on the new back office' : `How was ${pageName(view)} in the new back office?` }), close),
      stars, comment, el('div', { class: 'v2-fb-foot' }, status, send));
    // A backdrop behind it; the panel rises, and a tap outside lets it go
    // (owner, 2026-12-11: "feedback pressed should show the feedback bar with
    // animation and backdrop ... touch outside vanished").
    const back = el('div', { class: 'v2-fb-back', 'aria-hidden': 'true' });
    let gone = false;
    const done = () => {
      if (gone) return;
      gone = true;
      box.classList.add('out');
      back.classList.add('out');
      setTimeout(() => { box.remove(); back.remove(); }, 260);
      try {
        localStorage.setItem(`vesopa.v2.fb.${view}`, String(Date.now()));
        sessionStorage.setItem('vesopa.v2.fb.asked', '1');
      } catch { /* private mode */ }
    };
    close.addEventListener('click', done);
    send.addEventListener('click', async () => {
      if (!rating && !comment.value.trim()) { status.textContent = 'Pick a number or write a line.'; return; }
      send.disabled = true;
      try {
        await api('/feedback', { method: 'POST', body: JSON.stringify({ view, rating, comment: comment.value, shell: 'v2', trigger }) });
        box.replaceChildren(el('b', { text: 'Thank you. Vesopa reads every one.' }));
        setTimeout(done, 1800);
      } catch (e) {
        status.textContent = (e && e.message) || 'Could not send. Try again.';
        send.disabled = false;
      }
    });
    back.addEventListener('click', done);
    document.body.append(back, box);
    requestAnimationFrame(() => { back.classList.add('in'); box.classList.add('in'); });
    stars.querySelector('button').focus();
  }

  /** Asked once, after the page has been used: never twice in a visit, never twice in a fortnight for one page. */
  const signedIn = () => typeof token !== 'undefined' && !!token && $('app') && !$('app').hidden;

  function maybeAsk(trigger) {
    // Never on top of a page tour (owner, 2026-12-17: both were up at once).
    if (!signedIn() || askedThisVisit() || askedRecently(current) || $('v2-fb') || $('v2-find') || document.querySelector('.v2-tour')) return;
    if (document.querySelector('.modal-backdrop:not([hidden]), #modal-root > *')) return; // never over a form
    openFeedback(trigger);
  }

  // A save on this page: a change the server accepted.
  const realFetch = window.fetch.bind(window);
  window.fetch = async (input, init) => {
    const res = await realFetch(input, init);
    try {
      const url = String(typeof input === 'string' ? input : input.url);
      const method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
      if (res.ok && method !== 'GET' && url.includes('/api/') && signedIn()
        && !/\/api\/(feedback|dashboard\/layout|activity|login|password|public|sites\/switch)\b/.test(url)) {
        const view = current;
        setTimeout(() => { if (current === view) maybeAsk('saved'); }, 1500);
      }
    } catch { /* never in the way of the request */ }
    return res;
  };

  let timer = null;
  function onShown(view) {
    try { fullScreenButton(); } catch { /* the corner is not there */ }
    if (!currencySynced && signedIn() && typeof api === 'function') {
      currencySynced = true;
      api('/venue-currency').then((r) => {
        let had = 'GBP';
        try { had = localStorage.getItem('vesopa.currency') || 'GBP'; localStorage.setItem('vesopa.currency', r.currency); } catch { /* private mode */ }
        if (r.currency !== had && typeof render === 'function') render();
      }).catch(() => {});
    }
    if (view !== current) countVisit(view);
    current = view;
    if (document.body.classList.contains('v2-rows-selecting')) clearCards();
    if (!$('v2-rail')) build();
    const g = groupOf(view);
    openGroup = g ? g.key : 'settings';
    try { sessionStorage.setItem(`v2last:${openGroup}`, view); } catch { /* private mode */ }
    if (!sheetOpen()) { panelMode = 'area'; fromMore = false; }
    drawPanel();
    restoreScroll(view);
    setTimeout(fadeAll, 60);
    drawCrumb();
    watchTitle();
    tabify(view);
    if (view === 'dashboard') { buildHome(); quickJobs(); drawPushHint(); tillChips(); }
    if (view === 'modules') drawPushCard();
    if (FIND_PAGES[view]) filterFind(view);
    headIcons(view);
    if (view === 'price_levels') decoratePriceLevels();
    if (view === 'customers') { [0, 300, 1200].forEach((t) => setTimeout(customersHead, t)); }
    if (view === 'idle') { [300, 900, 2000].forEach((t) => setTimeout(printerNamesSum, t)); }
    if (view === 'products') { decorateProducts(); } else { const sb = $('v2-selbar'); if (sb) sb.classList.remove('show'); document.body.classList.remove('v2-selecting'); }
    phoneCards(view);
    compactCards(view);
    tipify(view);
    sliders();
    fitButtonWords();
    guideFor(view);
    setTimeout(() => { if (current === view) { compactCards(view); tipify(view); headIcons(view); sliders(); fitButtonWords(); } }, 600);
    setTimeout(() => { if (current === view) tipify(view); }, 2000);
    clearTimeout(timer);
    timer = setTimeout(() => { if (current === view) maybeAsk('time'); }, 2 * 60 * 1000);
  }

  document.addEventListener('vesopa:shown', (e) => onShown(e.detail.view));
  // Leaving a page: its place, read before the views change (app.js show()).
  document.addEventListener('vesopa:leave', (e) => {
    if (v2scroller && e.detail && e.detail.view) scrollAt[e.detail.view] = v2scroller().scrollTop;
  });
  // Signed out (or the session ran out): nothing of ours stays over the sign-in page.
  document.addEventListener('DOMContentLoaded', () => {
    const app = $('app');
    if (!app) return;
    new MutationObserver(() => {
      if (!app.hidden) return;
      clearTimeout(timer);
      const fb = $('v2-fb');
      if (fb) fb.remove();
      closeFind();
    }).observe(app, { attributes: true, attributeFilter: ['hidden'] });
  });
  // The choice is remembered only when the person makes it: "Try the new back
  // office" in classic sets it, "Classic back office" here clears it. Opening a
  // /v2/ link someone sent does not change where they land next time.

  // The app's own files kept on the device (owner, 2026-12-10: "like an app
  // that cached everything"): sw-v2.js, for /v2/ only. Never figures or sales.
  const secure = typeof location !== 'undefined' && (location.protocol === 'https:' || /^(localhost|127\.0\.0\.1)$/.test(location.hostname || ''));
  if (typeof navigator !== 'undefined' && 'serviceWorker' in navigator && secure && !popup) {
    // A new release must reach the phone on its next visit, never later
    // (2026-12-10: an older worker kept showing the release before last):
    // the worker's own file is always checked with the server, checked again
    // whenever the back office is brought back to the front, and when a new
    // worker takes over this page loads again, once.
    const hadWorker = !!navigator.serviceWorker.controller;
    let reloaded = false;
    navigator.serviceWorker.addEventListener('controllerchange', () => {
      if (!hadWorker || reloaded) return;
      reloaded = true;
      location.reload();
    });
    window.addEventListener('load', () => {
      navigator.serviceWorker.register('/sw-v2.js', { scope: '/v2/', updateViaCache: 'none' }).then((reg) => {
        document.addEventListener('visibilitychange', () => {
          if (document.visibilityState === 'visible') reg.update().catch(() => {});
        });
      }).catch(() => { /* the page works without it */ });
    });
  }

  // Products on a phone: each product is one compact card, and tapping it
  // opens its sheet (owner, 2026-12-10: "edit button may be one button and
  // once tapped then it might open a new sheet from the bottom"). The tick
  // box keeps its own job.
  document.addEventListener('click', (e) => {
    if (!narrow() && !touchList()) return;
    const row = e.target.closest?.('#products > tr[data-product]');
    if (!row) return;
    // Choosing several (2026-12-11): the picture toggles, and once anything is
    // chosen a tap anywhere on a card toggles it too.
    if (suppressTap) { suppressTap = false; e.preventDefault(); return; }
    if (e.target.closest('.v2-pav')) { e.preventDefault(); return; }
    if (productsSelecting() && !e.target.closest('[data-edit-product]')) { e.preventDefault(); pickRow(row); return; }
    // The card stays lit while its sheet is open, so it is clear which one is
    // being changed; it lets go when the sheet closes.
    if (!e.target.closest('.pick-col')) {
      document.querySelectorAll('#products > tr.is-picked').forEach((r) => r.classList.remove('is-picked'));
      row.classList.add('is-picked');
      const root = document.getElementById('modal-root');
      if (root && !root.dataset.pickWatch) {
        root.dataset.pickWatch = '1';
        new MutationObserver(() => {
          if (!root.querySelector('.modal')) document.querySelectorAll('#products > tr.is-picked').forEach((r) => r.classList.remove('is-picked'));
        }).observe(root, { childList: true });
      }
    }
    if (e.target.closest('.pick-col, [data-edit-product]')) return;
    row.querySelector('[data-edit-product]')?.click();
  });

  /**
   * A card shows Edit; Delete lives in the edit sheet (owner, 2026-12-11:
   * "Edit button should show a bottom sheet and there somewhere should be the
   * delete button, and before deleting it should take another confirmation").
   * The row's own buttons are kept and pressed for real, so every list's
   * confirmation and save work exactly as before.
   */
  const ROW_DEL = new WeakMap();
  const isEdit = (b) => /^edit\b/i.test(b.getAttribute('title') || b.getAttribute('aria-label') || b.textContent.trim());
  const isDel = (b) => /^(delete|remove)\b/i.test(b.getAttribute('title') || b.getAttribute('aria-label') || b.textContent.trim());
  function editOnly(tr) {
    if (tr.dataset.v2Eo) return;
    const btns = [...tr.querySelectorAll('td.row-actions-cell button, td:last-child > button')];
    // The row's own Edit ("Edit"), not a neighbour that starts with the word
    // (Modifiers' "Edit the answers" opened the screen editor in a classic
    // window; owner, 2026-12-11: "Mixers edit button taking me to the old back office").
    const label = (b) => (b.getAttribute('title') || b.getAttribute('aria-label') || b.textContent.trim());
    const edit = btns.find((b) => /^edit$/i.test(label(b))) || btns.find(isEdit);
    const del = btns.find(isDel);
    if (!edit || !del) return;
    tr.dataset.v2Eo = '1';
    del.classList.add('v2-del-hidden');
    ROW_DEL.set(tr, del);
    edit.classList.add('v2-edit-only');
    // A tap anywhere on the card edits it.
    tr.addEventListener('click', (e) => {
      if (!narrow()) return;
      if (e.target.closest('button, a, input, select, label, .v2-sum-tog, .v2-sum-foot')) return;
      if (tr.classList.contains('v2-compact') && !tr.classList.contains('v2-flat')) return;
      edit.click();
    });
  }
  let pendingDel = null;
  if (document.addEventListener) {
    document.addEventListener('click', (e) => {
      const b = e.target.closest && e.target.closest('button');
      const tr = b && b.closest('tr');
      if (tr && ROW_DEL.has(tr) && isEdit(b)) { pendingDel = ROW_DEL.get(tr); setTimeout(() => { pendingDel = null; }, 4000); }
    }, true);
    const root = $('modal-root');
    if (root && typeof MutationObserver === 'function') {
      new MutationObserver(() => {
        const m = root.querySelector('.modal');
        if (!m || !pendingDel || m.querySelector('.v2-sheet-del, [data-del-product]')) return;
        const del = pendingDel;
        pendingDel = null;
        const btn = el('button', { type: 'button', class: 'btn ghost v2-sheet-del' }, svg('M4 7h16M10 11v6M14 11v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3', 18), el('span', { text: 'Delete' }));
        btn.addEventListener('click', () => {
          root.querySelector('#modal-cancel')?.click();
          setTimeout(() => del.click(), 220); // the list's own "Delete this?" then asks
        });
        const actions = m.querySelector('.modal-actions');
        (actions || m).before(btn);
      }).observe(root, { childList: true });
    }
  }

  /**
   * Saving and deleting, said as it happens (owner, 2026-12-11: "show
   * deleting as a snackbar loading and successful tick animation and
   * vanishes ... every edit wherever server loading takes time"): a bar above
   * the tab bar with a moving line while the server works, then a tick and
   * "Saved" or "Deleted", then gone; "Not saved" in red if it failed.
   */
  const SNACK_SKIP = /\/api\/(feedback|dashboard\/layout|activity|login|password|push|find|sites\/switch|me\/|analytics|vesopa-ai|ai\/)/;
  function snack(state, words) {
    let bar = $('v2-snack');
    if (!bar) {
      bar = el('div', { id: 'v2-snack', class: 'v2-snack', role: 'status', 'aria-live': 'polite' });
      document.body.append(bar);
    }
    clearTimeout(bar._t);
    bar.className = `v2-snack show ${state}`;
    bar.innerHTML = state === 'busy'
      ? `<span class="v2-snack-spin" aria-hidden="true"></span><b>${words}</b><i class="v2-snack-line" aria-hidden="true"></i>`
      : state === 'ok'
        ? `<span class="v2-snack-tick" aria-hidden="true"><svg viewBox="0 0 24 24" width="18" height="18"><path d="M5 12l5 5 9-10"/></svg></span><b>${words}</b>`
        : `<span class="v2-snack-bang" aria-hidden="true">!</span><b>${words}</b>`;
    if (state !== 'busy') bar._t = setTimeout(() => bar.classList.remove('show'), state === 'ok' ? 1400 : 3200);
  }
  function snackFor(method) {
    return method === 'DELETE' ? ['Deleting…', 'Deleted'] : method === 'POST' ? ['Saving…', 'Saved'] : ['Saving…', 'Saved'];
  }

  /**
   * Long explanations, folded (owner, 2026-12-11: "too much extra information
   * ... add a tooltip icon button and when tapped show the full text ... in a
   * modal in the centre"). On a phone, a paragraph of guidance longer than a
   * line or so goes behind a small ⓘ beside its heading; tapping it shows the
   * words in a card in the middle of the screen. Short lines stay.
   */
  const TIP_SEL = ':scope > .page-head p.muted, .card > p.muted, .card > p.small, .panel > p.muted, .card .field-hint, .callout:not(.v2-keep), .card > .muted.small';
  function tipify(view) {
    // Every screen, not only phones (owner, 2026-12-15: "why is there too
    // much text everywhere? We wanted an info button").
    const section = $(`view-${view}`);
    if (!section) return;
    section.querySelectorAll(TIP_SEL).forEach((p) => {
      if (p.dataset.v2Tip || p.closest('.table-cards, .v2-tip-card, #v2-home, .rr-tiles')) return;
      const text = p.textContent.replace(/\s+/g, ' ').trim();
      if (text.length < 90 || p.querySelector('input, select, button, a.btn, table')) return;
      p.dataset.v2Tip = '1';
      const box = p.closest('.page-head, .card, .panel') || p.parentElement;
      const head = box.querySelector('h2, h3, h4, legend') || null;
      p.classList.add('v2-tipped');
      // One ⓘ per heading: a second long note in the same card joins the
      // first one's sheet (owner, 2026-12-11: "remove double same info icon").
      const holder = head || box;
      if (holder.__v2Tips) { holder.__v2Tips.push(p); return; }
      holder.__v2Tips = [p];
      const btn = el('button', { type: 'button', class: 'v2-tip', 'aria-label': 'More about this' }, svg('M12 16v-4 M12 8h.01 M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18z', 18));
      btn.addEventListener('click', (e) => { e.preventDefault(); e.stopPropagation(); showTip(head ? head.textContent.trim() : 'About this', holder.__v2Tips); });
      if (head) head.append(btn); else p.before(btn);
    });
  }
  // Also for forms that draw their own ⓘ (the product editor's Child products).
  window.v2ShowTip = (title, p) => showTip(title, p);
  function showTip(title, p) {
    const back = el('div', { class: 'modal-back v2-howto-back v2-tip-back' });
    const ok = el('button', { type: 'button', class: 'btn primary', text: 'Got it' });
    const body = el('div', { class: 'v2-tip-body' });
    body.innerHTML = [].concat(p).map((x) => `<p>${x.innerHTML}</p>`).join('');
    back.append(el('div', { class: 'modal v2-tip-card', role: 'dialog', 'aria-modal': 'true' },
      el('span', { class: 'v2-tip-art', 'aria-hidden': 'true' }, svg('M9 18h6 M10 21h4 M12 3a6 6 0 0 0-4 10.5c.7.7 1 1.5 1 2.5h6c0-1 .3-1.8 1-2.5A6 6 0 0 0 12 3z', 30)),
      el('h3', { text: title }), body, el('div', { class: 'modal-actions' }, ok)));
    const close = () => { back.classList.add('out'); setTimeout(() => back.remove(), 200); };
    ok.onclick = close;
    back.addEventListener('click', (e) => { if (e.target === back) close(); });
    document.body.append(back);
  }

  /**
   * Products on touch screens, phone to iPad (owner, 2026-12-11: "touch
   * devices shouldn't show the tick button, instead images ... tap first to
   * select ... 1 selected, 2 selected ... options for them to apply bottom
   * sheet ... tap and swipe down ... should move along"):
   *   - each card leads with a round picture (its photo, emoji or initials),
   *     never a tick box, and the names line up;
   *   - tap the picture, or press and hold a card, to choose it; the picture
   *     turns into a lime tick; while anything is chosen a tap toggles;
   *   - slide a finger down from a picture and every card it passes is chosen
   *     (or let go, if the first was being let go);
   *   - a bar above the tab bar: "N selected", Edit (the bulk edit sheet), ✕.
   * The hidden tick boxes still hold the choice, so app.js's bulk edit works
   * exactly as before.
   */
  const touchList = () => window.matchMedia && window.matchMedia('(max-width: 760px), (pointer: coarse) and (max-width: 1194px)').matches;
  let suppressTap = false;
  const productsSelecting = () => !!document.querySelector('#products input[data-pick]:checked');
  const AV_TINTS = ['#E8F2C4', '#DCEFE2', '#DDEBFA', '#EDE3F7', '#FBE3EC', '#FDEBD3', '#E6E9EE'];
  function pickRow(row, state) {
    const box = row.querySelector('input[data-pick]');
    if (!box) return;
    const want = state === undefined ? !box.checked : state;
    if (box.checked === want) return;
    box.checked = want;
    box.dispatchEvent(new Event('change', { bubbles: true }));
    markPicks();
    if (navigator.vibrate) try { navigator.vibrate(8); } catch { /* not supported */ }
  }
  function markPicks() {
    const list = $('products');
    if (!list) return;
    let n = 0;
    list.querySelectorAll(':scope > tr[data-product]').forEach((r) => {
      const on = !!r.querySelector('input[data-pick]:checked');
      if (on) n += 1;
      r.classList.toggle('v2-sel', on);
      const av = r.querySelector('.v2-pav');
      if (av) av.setAttribute('aria-pressed', String(on));
    });
    document.body.classList.toggle('v2-selecting', n > 0 && touchList());
    let bar = $('v2-selbar');
    if (!bar) {
      bar = el('div', { id: 'v2-selbar', class: 'v2-selbar', role: 'toolbar', 'aria-label': 'Chosen products' });
      document.body.append(bar);
    }
    if (n > 0 && touchList() && current === 'products') {
      const shut = el('button', { type: 'button', class: 'v2-selbar-x', 'aria-label': 'Clear the choice' }, svg('M6 6l12 12M18 6L6 18', 18));
      shut.onclick = () => { $('prod-bulk-clear')?.click(); setTimeout(markPicks, 0); };
      const all = el('button', { type: 'button', class: 'v2-selbar-all', text: 'All' });
      // Every product shown, drawn yet or not (a long list draws a part at a time).
      all.onclick = () => {
        const box = $('prod-pick-all');
        if (box) { box.checked = true; box.dispatchEvent(new Event('change', { bubbles: true })); setTimeout(markPicks, 0); }
        else list.querySelectorAll(':scope > tr[data-product]').forEach((r) => pickRow(r, true));
      };
      const go = el('button', { type: 'button', class: 'v2-selbar-go' }, svg('M4 20h4l10-10-4-4L4 16v4z M13 7l4 4', 18), el('span', { text: 'Edit' }));
      go.onclick = () => $('prod-bulk-edit')?.click();
      const total = typeof productPicks !== 'undefined' && productPicks.size > n ? productPicks.size : n;
      bar.replaceChildren(shut, el('b', { class: 'v2-selbar-n', text: `${total} selected` }), all, go);
      bar.classList.add('show');
    } else bar.classList.remove('show');
  }
  function decorateProducts() {
    const list = $('products');
    if (!list || !touchList()) return;
    list.querySelectorAll(':scope > tr[data-product]').forEach((r) => {
      const pick = r.querySelector('td.pick-col');
      if (!pick || pick.querySelector('.v2-pav')) return;
      const nameCell = r.cells[1];
      const name = (nameCell && nameCell.querySelector('input[data-cell="product_name"]') || {}).value || '';
      const img = nameCell && nameCell.querySelector('img.thumb');
      const emoji = nameCell && nameCell.querySelector('.emoji');
      const initials = name.split(/\s+/).filter((w) => /^[A-Za-z0-9]/.test(w)).slice(0, 2).map((w) => w[0]).join('').toUpperCase() || '·';
      let hash = 0; for (const ch of name) hash = (hash * 31 + ch.charCodeAt(0)) >>> 0;
      const face = el('span', { class: 'v2-pav-face', style: `background:${AV_TINTS[hash % AV_TINTS.length]}` });
      if (img) face.append(el('img', { src: img.getAttribute('src'), alt: '' }));
      else if (emoji && emoji.textContent.trim()) { face.textContent = emoji.textContent.trim(); face.classList.add('emoji'); }
      else face.textContent = initials;
      const av = el('button', { type: 'button', class: 'v2-pav', 'aria-pressed': 'false', 'aria-label': `Choose ${name}` },
        face, el('span', { class: 'v2-pav-tick', 'aria-hidden': 'true' }, svg('M5 12l5 5 9-10', 20)));
      pick.append(av);
    });
    markPicks();
  }
  if (document.addEventListener) {
    // Press and hold a card to choose it.
    let hold = null;
    document.addEventListener('pointerdown', (e) => {
      if (!touchList()) return;
      const row = e.target.closest && e.target.closest('#products > tr[data-product]');
      if (!row) return;
      // From the picture: choose it now, and every card the finger slides over.
      if (e.target.closest('.v2-pav')) {
        const box = row.querySelector('input[data-pick]');
        const want = !(box && box.checked);
        pickRow(row, want);
        suppressTap = true;
        const move = (ev) => {
          const under = document.elementFromPoint(ev.clientX, ev.clientY);
          const r = under && under.closest && under.closest('#products > tr[data-product]');
          if (r) pickRow(r, want);
        };
        const up = () => {
          document.removeEventListener('pointermove', move);
          document.removeEventListener('pointerup', up);
          document.removeEventListener('pointercancel', up);
          setTimeout(() => { suppressTap = false; }, 350);
        };
        document.addEventListener('pointermove', move);
        document.addEventListener('pointerup', up);
        document.addEventListener('pointercancel', up);
        return;
      }
      if (e.target.closest('[data-edit-product], button, input, select')) return;
      const x0 = e.clientX, y0 = e.clientY;
      const cancel = () => { clearTimeout(hold); hold = null; document.removeEventListener('pointermove', far); document.removeEventListener('pointerup', cancel); };
      const far = (ev) => { if (Math.abs(ev.clientX - x0) > 8 || Math.abs(ev.clientY - y0) > 8) cancel(); };
      hold = setTimeout(() => { pickRow(row, true); suppressTap = true; cancel(); }, 450);
      document.addEventListener('pointermove', far);
      document.addEventListener('pointerup', cancel);
    });
    document.addEventListener('contextmenu', (e) => { if (touchList() && e.target.closest && e.target.closest('#products > tr[data-product]')) e.preventDefault(); });
    document.addEventListener('change', (e) => { if (e.target.matches && e.target.matches('#products input[data-pick], #prod-pick-all')) markPicks(); });
    const list = $('products');
    if (list && typeof MutationObserver === 'function') new MutationObserver(() => decorateProducts()).observe(list, { childList: true });
  }

  /**
   * Choosing several cards on any list, and deleting them together (owner,
   * 2026-12-11): press and hold a card to choose it, keep the finger down and
   * slide to choose every card it passes; while anything is chosen a tap
   * chooses or lets go. A bar: ✕, "N selected", All, Delete. Delete asks once
   * ("Delete 3 items?") and then deletes each the way its own Delete would
   * (the list's data-del / data-id). Products keep their own choosing above.
   */
  const ROW_LIST = 'main .view:not(#view-products) table.table-cards > tbody';
  const rowDelBtn = (tr) => { const d = ROW_DEL.get(tr); return d && d.dataset.del && d.dataset.id ? d : null; };
  const rowPickable = (tr) => !!(tr && tr.matches && tr.matches(`${ROW_LIST} > tr`) && rowDelBtn(tr));
  const rowsPicked = () => [...document.querySelectorAll(`${ROW_LIST} > tr.v2-sel`)].filter(rowPickable);
  let rowSuppressTap = false;
  let rowDrag = null;
  function pickCard(tr, state) {
    if (!rowPickable(tr)) return;
    const want = state === undefined ? !tr.classList.contains('v2-sel') : state;
    if (tr.classList.contains('v2-sel') === want) return;
    tr.classList.toggle('v2-sel', want);
    tr.setAttribute('aria-selected', String(want));
    if (navigator.vibrate) try { navigator.vibrate(8); } catch { /* not supported */ }
    markCards();
  }
  function clearCards() {
    document.querySelectorAll(`${ROW_LIST} > tr.v2-sel`).forEach((r) => { r.classList.remove('v2-sel'); r.removeAttribute('aria-selected'); });
    markCards();
  }
  function markCards() {
    const picked = rowsPicked();
    const n = picked.length;
    document.body.classList.toggle('v2-rows-selecting', n > 0);
    let bar = $('v2-rowbar');
    if (!bar) {
      bar = el('div', { id: 'v2-rowbar', class: 'v2-selbar v2-rowbar', role: 'toolbar', 'aria-label': 'Chosen items' });
      document.body.append(bar);
    }
    if (!n) { bar.classList.remove('show'); return; }
    const body = picked[0].parentNode;
    const shut = el('button', { type: 'button', class: 'v2-selbar-x', 'aria-label': 'Clear the choice' }, svg('M6 6l12 12M18 6L6 18', 18));
    shut.onclick = clearCards;
    const all = el('button', { type: 'button', class: 'v2-selbar-all', text: 'All' });
    all.onclick = () => [...body.rows].forEach((r) => pickCard(r, true));
    const del = el('button', { type: 'button', class: 'v2-selbar-go v2-selbar-del' },
      svg('M4 7h16M10 11v6M14 11v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3', 18), el('span', { text: 'Delete' }));
    del.onclick = () => deleteCards();
    bar.replaceChildren(shut, el('b', { class: 'v2-selbar-n', text: `${n} selected` }), all, del);
    bar.classList.add('show');
  }
  async function deleteCards() {
    const picked = rowsPicked();
    if (!picked.length) return;
    const n = picked.length;
    const ok = typeof confirmDialog === 'function'
      ? await confirmDialog('This cannot be undone.', { title: `Delete ${n} item${n === 1 ? '' : 's'}?`, confirmLabel: 'Delete', danger: true })
      : window.confirm(`Delete ${n} item${n === 1 ? '' : 's'}?`);
    if (!ok) return;
    let failed = 0;
    for (const tr of picked) {
      const d = rowDelBtn(tr);
      try { await api(`/${d.dataset.del}/${d.dataset.id}`, { method: 'DELETE' }); } catch { failed += 1; }
    }
    clearCards();
    if (failed && typeof toast === 'function') toast(`${failed} could not be deleted.`);
    try { if (typeof render === 'function') render(); } catch { /* the page carries on */ }
  }
  if (document.addEventListener) {
    document.addEventListener('pointerdown', (e) => {
      if (!touchList()) return;
      const tr = e.target.closest && e.target.closest(`${ROW_LIST} > tr`);
      if (!rowPickable(tr) || e.target.closest('button, a, input, select, textarea, label, .drag-cell, .v2-sum-foot')) return;
      const x0 = e.clientX, y0 = e.clientY;
      let hold = null;
      const stop = () => {
        clearTimeout(hold);
        document.removeEventListener('pointermove', move);
        document.removeEventListener('pointerup', stop);
        document.removeEventListener('pointercancel', stop);
        if (rowDrag) { rowDrag = null; setTimeout(() => { rowSuppressTap = false; }, 350); }
      };
      const move = (ev) => {
        if (rowDrag) {
          const under = document.elementFromPoint(ev.clientX, ev.clientY);
          const r = under && under.closest && under.closest(`${ROW_LIST} > tr`);
          if (r && r.parentNode === tr.parentNode) pickCard(r, rowDrag.want);
        } else if (Math.abs(ev.clientX - x0) > 8 || Math.abs(ev.clientY - y0) > 8) stop();
      };
      // Held still: choose it, and from now on the finger chooses what it passes.
      hold = setTimeout(() => {
        const want = !tr.classList.contains('v2-sel');
        pickCard(tr, want);
        rowDrag = { want };
        rowSuppressTap = true;
      }, 450);
      document.addEventListener('pointermove', move);
      document.addEventListener('pointerup', stop);
      document.addEventListener('pointercancel', stop);
    });
    // While a finger is choosing, the list does not scroll under it.
    document.addEventListener('touchmove', (e) => { if (rowDrag) e.preventDefault(); }, { passive: false });
    document.addEventListener('contextmenu', (e) => { if (touchList() && e.target.closest && rowPickable(e.target.closest(`${ROW_LIST} > tr`))) e.preventDefault(); });
    // A tap while choosing chooses (it does not open the card or its editor).
    document.addEventListener('click', (e) => {
      const tr = e.target.closest && e.target.closest(`${ROW_LIST} > tr`);
      if (!rowPickable(tr)) return;
      if (rowSuppressTap) { e.preventDefault(); e.stopPropagation(); return; }
      if (!document.body.classList.contains('v2-rows-selecting') || e.target.closest('.v2-rowbar')) return;
      e.preventDefault();
      e.stopPropagation();
      pickCard(tr);
    }, true);
  }

  /**
   * Live, and seen to be live (owner, 2026-12-11: "live updates data ... show
   * like animations coming live with texts and values with proper transition,
   * card adding, like orders"). When the server says something happened:
   *   - a pill drops in at the top: "£4.05 in · Card · T3", "Refund £4.05";
   *   - figures on screen that then change count to their new value, with a
   *     lime flash (a drop in red);
   *   - rows and cards that were not there before slide in, lit for a moment.
   * Only what a live message brought: a filter, a search or a scroll changes
   * the page without any of this.
   */
  const FIG = '.home-figure, .home-mini b, .rr-tile-value, .stat-value';
  let liveSeen = null;
  let liveObs = null;
  const figKey = (f) => {
    const host = f.closest('[id]');
    return host ? `${host.id}#${[...host.querySelectorAll(FIG)].indexOf(f)}` : null;
  };
  const rowKey = (tr) => tr.dataset.receipt || tr.dataset.id || tr.dataset.rowId || tr.dataset.order || tr.dataset.product
    || (tr.cells[0] ? tr.cells[0].textContent.trim() + '|' + (tr.cells[1] ? tr.cells[1].textContent.trim() : '') : '');
  const NUM = /^([^\d\-−]*)([\-−]?[\d,]+(?:\.(\d+))?)(.*)$/;
  function countTo(f, from, to) {
    const m = NUM.exec(to.trim()); const a = NUM.exec(from.trim());
    if (!m || !a || m[1] !== a[1]) return;
    const x0 = Number(a[2].replace(/[,−]/g, (c) => (c === '−' ? '-' : ''))), x1 = Number(m[2].replace(/[,−]/g, (c) => (c === '−' ? '-' : '')));
    if (!Number.isFinite(x0) || !Number.isFinite(x1) || x0 === x1) return;
    const dp = (m[3] || '').length;
    f.classList.remove('v2-bump', 'v2-dip');
    void f.offsetWidth;
    f.classList.add(x1 > x0 ? 'v2-bump' : 'v2-dip');
    if (reduceMotion()) return;
    const t0 = performance.now(), T = 900;
    const fmt = (x) => m[1] + x.toLocaleString('en-GB', { minimumFractionDigits: dp, maximumFractionDigits: dp }) + m[4];
    const step = (t) => {
      const k = Math.min(1, (t - t0) / T), e = 1 - Math.pow(1 - k, 3);
      if (!f.isConnected) return;
      f.textContent = fmt(x0 + (x1 - x0) * e);
      if (k < 1) requestAnimationFrame(step); else f.textContent = to;
    };
    f.textContent = fmt(x0);
    requestAnimationFrame(step);
  }
  function liveLook() {
    if (!liveSeen) return;
    const view = $(`view-${current}`);
    if (!view) return;
    view.querySelectorAll(FIG).forEach((f) => {
      const k = figKey(f);
      if (!k || f.dataset.v2Live === f.textContent) return;
      const was = liveSeen.figs.get(k);
      f.dataset.v2Live = f.textContent;
      if (was != null && was !== f.textContent) countTo(f, was, f.textContent);
    });
    view.querySelectorAll('tbody').forEach((tb, i) => {
      const known = liveSeen.rows.get(i);
      if (!known || !known.size) return;
      [...tb.rows].forEach((tr) => {
        if (tr.querySelector('td[colspan]') || tr.dataset.v2Arrived) return;
        const k = rowKey(tr);
        if (k && !known.has(k)) { tr.dataset.v2Arrived = '1'; tr.classList.add('v2-arrive'); setTimeout(() => tr.classList.remove('v2-arrive'), 2600); }
        if (k) known.add(k);
      });
    });
  }
  function livePill(msg) {
    let words = null, tone = '';
    const m = (x) => `£${((Number(x) || 0) / 100).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
    if (msg.type === 'order.created' && msg.total_minor > 0) {
      const how = (msg.methods || []).map((x) => ({ cash: 'Cash', card: 'Card', voucher: 'Voucher', gift_card: 'Gift card', account: 'Account' }[x] || x));
      words = [`${m(msg.total_minor)} in`, how.join(' + '), msg.table_number != null && msg.table_number !== '' ? `T${msg.table_number}` : ''].filter(Boolean).join(' · ');
    } else if (msg.type === 'till.refund' && msg.amount_minor > 0) {
      words = `Refund ${m(msg.amount_minor)}`; tone = 'out';
    }
    if (!words || !signedIn()) return;
    let pill = $('v2-live-pill');
    if (!pill) { pill = el('div', { id: 'v2-live-pill', class: 'v2-live-pill', role: 'status', 'aria-live': 'polite' }); document.body.append(pill); }
    pill.className = `v2-live-pill ${tone}`;
    pill.replaceChildren(el('span', { class: 'v2-live-dot', 'aria-hidden': 'true' }), el('span', { text: words }));
    void pill.offsetWidth;
    pill.classList.add('show');
    clearTimeout(livePill.t);
    livePill.t = setTimeout(() => pill.classList.remove('show'), 3800);
  }
  if (document.addEventListener) {
    document.addEventListener('vesopa:live', (e) => {
      const msg = e.detail || {};
      livePill(msg);
      const view = $(`view-${current}`);
      if (!view) return;
      // What is on screen now, before the page re-reads.
      const figs = new Map();
      view.querySelectorAll(FIG).forEach((f) => { const k = figKey(f); if (k) { figs.set(k, f.textContent); f.dataset.v2Live = f.textContent; } });
      const rows = new Map();
      view.querySelectorAll('tbody').forEach((tb, i) => rows.set(i, new Set([...tb.rows].map(rowKey).filter(Boolean))));
      liveSeen = { figs, rows };
      if (liveObs) liveObs.disconnect();
      if (typeof MutationObserver === 'function') {
        let pend = null;
        liveObs = new MutationObserver(() => { clearTimeout(pend); pend = setTimeout(liveLook, 30); });
        liveObs.observe(view, { childList: true, subtree: true, characterData: true });
      }
      clearTimeout(liveSeen.t);
      liveSeen.t = setTimeout(() => { if (liveObs) liveObs.disconnect(); liveObs = null; liveSeen = null; }, 6000);
    });
  }

  /**
   * Choosing products for a deal (Mix & Match and any other products field;
   * owner, 2026-12-11: "selected items height are too big ... should show
   * like selected 3 or more and edit button ... each item a very slight
   * border bottom ... switch to the right ... selected then it should
   * highlight the selected item removing its border bottom"):
   *   - closed: one line, "5 selected" and Edit;
   *   - open: search, then the list, the chosen ones first, each row the
   *     name over its PLU and department with a switch at the right; a
   *     chosen row is lit and loses its divider; Done closes it.
   * The chips are not shown; the hidden inputs inside them are still the value.
   */
  function decoratePicker(field) {
    if (field.dataset.v2pp) return;
    field.dataset.v2pp = '1';
    const list = field.querySelector('[data-pp-list]');
    const chips = field.querySelector('[data-pp-chosen]');
    const search = field.querySelector('[data-pp-search]');
    if (!list || !chips) return;
    const n = el('b', { class: 'v2-pp-n' });
    const tog = el('button', { type: 'button', class: 'v2-pill soft v2-pp-tog' });
    const sum = el('div', { class: 'v2-pp-sum' }, el('span', { class: 'v2-pp-count' }, n), tog);
    field.prepend(sum);
    const rows = () => [...list.querySelectorAll(':scope > [data-pp-plu]')];
    const count = () => chips.querySelectorAll('[data-pp-chip]').length;
    const paint = () => {
      const c = count();
      n.textContent = c ? `${c} selected` : 'None selected';
      sum.classList.toggle('none', !c);
      rows().forEach((r) => { const box = r.querySelector('input[type=checkbox]'); r.classList.toggle('v2-pp-on', !!(box && box.checked)); });
      tog.textContent = field.classList.contains('v2-pp-open') ? 'Done' : (c ? 'Edit' : 'Choose');
    };
    const open = (yes) => {
      field.classList.toggle('v2-pp-open', yes);
      if (yes) {
        // The chosen ones first, in the order they were listed.
        const all = rows();
        all.filter((r) => r.querySelector('input:checked')).concat(all.filter((r) => !r.querySelector('input:checked'))).forEach((r) => list.append(r));
        list.scrollTop = 0;
      } else if (search && search.value) { search.value = ''; search.dispatchEvent(new Event('input')); }
      paint();
    };
    tog.addEventListener('click', () => open(!field.classList.contains('v2-pp-open')));
    list.addEventListener('change', () => setTimeout(paint, 0));
    chips.addEventListener('click', () => setTimeout(paint, 0));
    open(count() === 0);
  }
  if (document.addEventListener && typeof MutationObserver === 'function' && document.body) {
    const pickers = () => document.querySelectorAll('[data-product-field]:not([data-v2pp])').forEach(decoratePicker);
    new MutationObserver(pickers).observe(document.body, { childList: true, subtree: true });
  }

  /**
   * A <select> with two or three short choices as a segmented control (the
   * select stays, hidden, and is what the page reads).
   */
  function segFor(select, labels) {
    if (!select || select.dataset.v2seg) return;
    select.dataset.v2seg = '1';
    const seg = el('div', { class: 'v2-segsel', role: 'radiogroup', 'aria-label': select.closest('label')?.firstChild?.textContent?.trim() || '' });
    const paint = () => seg.querySelectorAll('button').forEach((b) => b.setAttribute('aria-checked', String(b.dataset.v === select.value)));
    [...select.options].forEach((o) => {
      const b = el('button', { type: 'button', role: 'radio', 'data-v': o.value, text: (labels && labels[o.value]) || o.textContent });
      b.addEventListener('click', () => { select.value = o.value; select.dispatchEvent(new Event('change', { bubbles: true })); select.dispatchEvent(new Event('input', { bubbles: true })); paint(); });
      seg.append(b);
    });
    select.classList.add('v2-seg-src');
    select.after(seg);
    select.addEventListener('change', paint);
    paint();
  }

  /**
   * Price Levels in the shape of every other form (owner, 2026-12-11:
   * "Price labels should have our modern structure"): three numbered steps
   * (Prices, The change, Products), short choices as segmented controls, the
   * products as a list with switches, and Preview held at the foot.
   */
  function decoratePriceLevels() {
    const view = $('view-price_levels');
    if (!view || view.dataset.v2pl) return;
    view.dataset.v2pl = '1';
    view.classList.add('v2-pl');
    const grid = view.querySelector('.pl-grid');
    if (grid) {
      const [a, b] = grid.children;
      if (a) a.prepend(el('h3', { class: 'v2-step-h', text: 'Prices' }));
      if (b) b.prepend(el('h3', { class: 'v2-step-h', text: 'The change' }));
    }
    view.querySelector('#pl-products')?.closest('.card')?.querySelector('h3')?.classList.add('v2-step-h');
    segFor($('pl-method'), { percent: 'Percent', amount: 'Amount', copy: 'Copy' });
    segFor($('pl-direction'), { up: 'Up', down: 'Down' });
    $('pl-preview')?.parentElement?.classList.add('v2-pl-foot');
  }

  // The Vesopa AI tabs slide: the chosen one comes into view, and the fade at
  // the right goes once the last tab is showing.
  if (document.addEventListener) {
    document.addEventListener('click', (e) => {
      const b = e.target.closest && e.target.closest('#vai-tabs .seg-btn');
      if (b && b.scrollIntoView) b.scrollIntoView({ inline: 'center', block: 'nearest', behavior: 'smooth' });
    });
    document.addEventListener('scroll', (e) => {
      const t = e.target;
      if (t && t.id === 'vai-tabs') t.classList.toggle('at-end', t.scrollLeft + t.clientWidth >= t.scrollWidth - 4);
    }, true);
  }

  /** Printer names: what is set, said in one line above the list (owner, 2026-12-11). */
  function printerNamesSum() {
    const out = $('pn-sum');
    const list = document.querySelector('.pn-list');
    if (!out || !list) return;
    const rows = [...list.querySelectorAll('label')].map((l) => {
      const input = l.querySelector('input');
      return { slot: (l.firstChild && l.firstChild.textContent || '').trim(), name: (input && input.value || '').trim(), on: !!(input && input.value.trim()) };
    });
    const named = rows.filter((r) => r.on);
    const plain = rows.length - named.length;
    out.replaceChildren(...(named.length
      ? named.flatMap((r, i) => [i ? document.createTextNode(' ') : null, el('span', { class: 'pn-chip' }, el('b', { text: r.name }), el('small', { text: r.slot }))]).filter(Boolean)
      : [el('span', { class: 'muted', text: 'No printer named yet.' })]));
    if (named.length && plain) out.append(el('span', { class: 'pn-rest', text: `${plain} use${plain === 1 ? 's' : ''} the standard name` }));
    list.querySelectorAll('label').forEach((l) => l.classList.toggle('pn-on', !!(l.querySelector('input') && l.querySelector('input').value.trim())));
  }
  if (document.addEventListener) {
    document.addEventListener('input', (e) => { if (e.target.closest && e.target.closest('.pn-list')) printerNamesSum(); });
  }

  /**
   * Customers on a phone (owner, 2026-12-11): Import, Add and Search as round
   * icons at the top right; the face chooses the row (tap it, or slide down
   * across faces), no tick box; the chosen ones lit, "N selected" in the bar.
   */
  function customersHead() {
    const find = $('v2-find-customers');
    const imp = $('import-customers');
    const add = $('add-customer');
    if (!find || !imp || !add || imp.parentElement === find.parentElement) return;
    const row = find.parentElement;
    const was = imp.parentElement;
    row.classList.add('v2-icon-row');
    row.prepend(imp, add);
    if (was && !was.children.length) was.remove();
  }
  function custPick(tr, want) {
    const box = tr && tr.querySelector('input[data-cust-pick]');
    if (!box) return;
    const on = want === undefined ? !box.checked : want;
    if (box.checked === on) return;
    box.checked = on;
    box.dispatchEvent(new Event('change', { bubbles: true }));
    tr.classList.toggle('v2-sel', on);
    if (navigator.vibrate) try { navigator.vibrate(8); } catch { /* not supported */ }
  }
  function custMark() {
    document.querySelectorAll('#customers > tr[data-customer]').forEach((tr) => {
      // The face goes where the tick box was.
      const pick = tr.querySelector('td.pick-col');
      const face = tr.querySelector('td.cust-face-cell .cust-face');
      if (pick && face && !pick.querySelector('.cust-face')) pick.append(face.cloneNode(true));
      // The phone number on the card's line dials (owner, 2026-12-11).
      const tel = tr.querySelector('a.tel-link');
      const sub = tr.querySelector('.v2-sum-sub');
      if (tel && sub && !sub.querySelector('a.tel-link')) {
        const num = tel.textContent;
        const walker = document.createTreeWalker(sub, NodeFilter.SHOW_TEXT);
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          const at = n.nodeValue.indexOf(num);
          if (at < 0) continue;
          const after = n.splitText(at);
          after.nodeValue = after.nodeValue.slice(num.length);
          const a = tel.cloneNode(true);
          a.addEventListener('click', (e) => e.stopPropagation());
          after.before(a);
          break;
        }
      }
      tr.classList.toggle('v2-sel', !!tr.querySelector('input[data-cust-pick]:checked'));
    });
  }
  if (document.addEventListener) {
    let custDrag = null;
    document.addEventListener('pointerdown', (e) => {
      if (!touchList() || !e.target.closest) return;
      const face = e.target.closest('#customers td.pick-col');
      if (!face) return;
      const tr = face.closest('tr');
      const want = !tr.querySelector('input[data-cust-pick]:checked');
      custPick(tr, want);
      custDrag = want;
      suppressTap = true;
      const move = (ev) => {
        const under = document.elementFromPoint(ev.clientX, ev.clientY);
        const r = under && under.closest && under.closest('#customers > tr[data-customer]');
        if (r) custPick(r, custDrag);
      };
      const up = () => {
        document.removeEventListener('pointermove', move);
        document.removeEventListener('pointerup', up);
        document.removeEventListener('pointercancel', up);
        custDrag = null;
        setTimeout(() => { suppressTap = false; }, 350);
      };
      document.addEventListener('pointermove', move);
      document.addEventListener('pointerup', up);
      document.addEventListener('pointercancel', up);
    });
    document.addEventListener('click', (e) => {
      if (!touchList() || !e.target.closest || !e.target.closest('#customers td.pick-col')) return;
      e.preventDefault(); e.stopPropagation();
    }, true);
    document.addEventListener('change', (e) => { if (e.target.matches && e.target.matches('#customers input[data-cust-pick], #cust-pick-all, #cust-bulk-clear')) setTimeout(custMark, 0); });
    const custBody = $('customers');
    if (custBody && typeof MutationObserver === 'function') { let cmT = null; new MutationObserver(() => { clearTimeout(cmT); cmT = setTimeout(custMark, 30); }).observe(custBody, { childList: true, subtree: true }); }
  }

  /**
   * Press and hold a button that is only an icon and its name shows in the
   * snackbar (owner, 2026-12-11: "long press should always show the item name
   * ... wherever there is icon button only").
   */
  if (document.addEventListener) {
    let iconHold = null;
    const iconName = (b) => {
      if (!b || (b.textContent || '').replace(/\s+/g, '').length > 1) return '';
      const vis = [...b.querySelectorAll('span, b')].some((x) => x.offsetParent && x.textContent.trim().length > 1);
      return vis ? '' : (b.getAttribute('aria-label') || b.getAttribute('title') || '').trim();
    };
    document.addEventListener('pointerdown', (e) => {
      if (e.pointerType === 'mouse' || !e.target.closest) return;
      const b = e.target.closest('button, a[role=button], .btn');
      const name = iconName(b);
      if (!name) return;
      const x0 = e.clientX, y0 = e.clientY;
      const stop = () => { clearTimeout(iconHold); document.removeEventListener('pointerup', stop); document.removeEventListener('pointercancel', stop); document.removeEventListener('pointermove', far); };
      const far = (ev) => { if (Math.abs(ev.clientX - x0) > 10 || Math.abs(ev.clientY - y0) > 10) stop(); };
      iconHold = setTimeout(() => {
        stop();
        const bar = $('v2-snack') || (() => { const n = el('div', { id: 'v2-snack', class: 'v2-snack', role: 'status', 'aria-live': 'polite' }); document.body.append(n); return n; })();
        clearTimeout(bar._t);
        bar.className = 'v2-snack show name';
        bar.replaceChildren(el('b', { text: name }));
        bar._t = setTimeout(() => bar.classList.remove('show'), 1600);
        if (navigator.vibrate) try { navigator.vibrate(8); } catch { /* not supported */ }
        // The press that showed the name does not also press the button.
        const eat = (ev) => { ev.preventDefault(); ev.stopPropagation(); document.removeEventListener('click', eat, true); };
        document.addEventListener('click', eat, true);
        setTimeout(() => document.removeEventListener('click', eat, true), 800);
      }, 500);
      document.addEventListener('pointerup', stop);
      document.addEventListener('pointercancel', stop);
      document.addEventListener('pointermove', far);
    }, { passive: true });
    document.addEventListener('contextmenu', (e) => { if (e.target.closest && iconName(e.target.closest('button, .btn'))) e.preventDefault(); });
  }

  /**
   * Loading, said with the Vesopa V (owner, 2026-12-11: "wherever there's a
   * loading show the Vesopa loading icon"): any "Loading…" placeholder gets
   * the three pieces of the V breathing in turn beside its words.
   */
  const VLOAD = '<svg class="v2-vload" viewBox="0 0 46.35 33.09" aria-hidden="true"><polygon class="p1" points="9.95 0 0 0 18.01 33.09 27.96 33.09 9.95 0"/><polygon class="p2" points="27.4 16.54 37.35 16.54 46.35 0 36.4 0 27.4 16.54"/><polygon class="p3" points="27.4 16.54 18.39 33.09 28.34 33.09 37.35 16.54 27.4 16.54"/></svg>';
  function vLoaders(root) {
    (root || document).querySelectorAll('p, div, span, td, li, em').forEach((n) => {
      if (n.dataset.v2vl || n.children.length) return;
      const t = (n.textContent || '').trim();
      if (!/^(Loading|Reading|Thinking)[^.]{0,40}(…|\.\.\.)$/.test(t)) return;
      n.dataset.v2vl = '1';
      n.classList.add('v2-vloading');
      // Only the V shows; the words stay for a screen reader (owner, 2026-12-11).
      n.innerHTML = `${VLOAD}<span class="v2-sr">${n.innerHTML}</span>`;
    });
  }
  if (typeof MutationObserver === 'function' && document.body) {
    let vlT = null;
    new MutationObserver(() => { clearTimeout(vlT); vlT = setTimeout(() => vLoaders(document.body), 30); })
      .observe(document.body, { childList: true, subtree: true });
  }

  /**
   * The table card editor on a phone (owner, 2026-12-11): the tools sorted
   * (Add opens a sheet of what can go on the card; Undo, Forward, Back,
   * Delete as icons; Full screen), and a full-screen mode: the card fills the
   * screen, a zoom slider at the top (100% = fitted), the settings panel as a
   * sheet that peeks from the bottom with an arrow and rises to about a
   * quarter of the screen when tapped, the card shrinking to fit above it.
   * dinein_card.js redraws the whole editor often, so this is applied again
   * after every redraw.
   */
  const DCI = {
    'dc-undo': ['Undo', 'M9 14L4 9l5-5 M4 9h11a5 5 0 0 1 0 10h-3'],
    'dc-forward': ['Bring forward', 'M12 19V5 M5 12l7-7 7 7'],
    'dc-back': ['Send back', 'M12 5v14 M19 12l-7 7-7-7'],
    'dc-delete': ['Delete', 'M4 7h16 M10 11v6 M14 11v6 M6 7l1 13h10l1-13 M9 7V4h6v3'],
  };
  let dcZoom = 100;
  function dcFit(host) {
    const page = host.querySelector('#dc-page');
    const stage = host.querySelector('.dc-stage');
    if (!page || !stage) return;
    page.style.transform = '';
    if (!host.classList.contains('v2-dc-fs')) { page.style.transformOrigin = ''; return; }
    const sheet = host.querySelector('.dc-panel');
    const top = 64;
    const bottom = sheet ? (host.classList.contains('v2-dc-sheet') ? sheet.getBoundingClientRect().height : 56) : 56;
    const availW = window.innerWidth - 32;
    const availH = window.innerHeight - top - bottom - 32;
    const w = page.offsetWidth, h = page.offsetHeight;
    const fit = Math.min(availW / w, availH / h);
    page.style.transformOrigin = 'center center';
    page.style.transform = `scale(${(fit * dcZoom / 100).toFixed(3)})`;
    stage.style.height = `${Math.max(120, availH + 16)}px`;
  }
  function decorateCardEditor() {
    const host = $('di-card-editor');
    if (!host || !touchList()) return;
    const tools = host.querySelector('.dc-tools');
    if (!tools || tools.dataset.v2dc) { dcFit(host); return; }
    tools.dataset.v2dc = '1';
    const [addGroup, editGroup] = tools.querySelectorAll('.dc-toolgroup');
    if (addGroup) addGroup.classList.add('v2-dc-adds');
    const add = el('button', { type: 'button', class: 'btn primary v2-dc-add' }, svg('M12 5v14 M5 12h14', 18), el('span', { text: 'Add' }));
    add.addEventListener('click', () => {
      const back = el('div', { class: 'modal-back v2-howto-back' });
      const list = el('div', { class: 'v2-dc-addlist' });
      addGroup.querySelectorAll('[data-add-kind]').forEach((b) => {
        const go = el('button', { type: 'button', class: 'v2-dc-addrow' }, el('span', { class: 'v2-dc-plus', text: '+' }), el('span', { text: b.textContent.replace(/^\+\s*/, '') }));
        go.addEventListener('click', () => { back.remove(); b.click(); });
        list.append(go);
      });
      back.append(el('div', { class: 'modal', role: 'dialog', 'aria-modal': 'true' }, el('h3', { text: 'Add to the card' }), list));
      back.addEventListener('click', (e) => { if (e.target === back) back.remove(); });
      document.body.append(back);
    });
    if (editGroup) {
      editGroup.classList.add('v2-dc-icons');
      Object.entries(DCI).forEach(([id, [name, d]]) => {
        const b = editGroup.querySelector(`#${id}`);
        if (!b) return;
        b.setAttribute('aria-label', name);
        b.title = name;
        b.replaceChildren(svg(d, 18));
      });
      const fs = el('button', { type: 'button', class: 'btn v2-dc-fsbtn', 'aria-label': host.classList.contains('v2-dc-fs') ? 'Leave full screen' : 'Full screen', title: 'Full screen' },
        svg(host.classList.contains('v2-dc-fs') ? 'M9 4v5H4 M15 4v5h5 M9 20v-5H4 M15 20v-5h5' : 'M4 9V4h5 M20 9V4h-5 M4 15v5h5 M20 15v5h-5', 18));
      fs.addEventListener('click', () => dcFull(!host.classList.contains('v2-dc-fs')));
      editGroup.append(fs);
    }
    tools.prepend(add);
    // Full screen (owner, 2026-12-11): every tool an icon in one top bar,
    // grouped; "100%" opens the zoom slider just under it, which hides itself;
    // the sheet below is the card's layers, front first, Add at the top, like
    // a video editor or Canva; the chosen layer's settings follow.
    if (host.classList.contains('v2-dc-fs')) {
      const proxy = (id, name, d, cls = '') => {
        const orig = $(id);
        const b = el('button', { type: 'button', class: `v2-dc-tb ${cls}`, 'aria-label': name, title: name }, svg(d, 20));
        if (orig && orig.disabled) b.disabled = true;
        b.addEventListener('click', () => $(id)?.click());
        return b;
      };
      const close = el('button', { type: 'button', class: 'v2-dc-tb', 'aria-label': 'Leave full screen', title: 'Leave full screen' }, svg('M6 6l12 12M18 6L6 18', 20));
      close.addEventListener('click', () => dcFull(false));
      const pct = el('button', { type: 'button', class: 'v2-dc-pct', 'aria-label': 'Zoom', title: 'Zoom', text: `${dcZoom}%` });
      const range = el('input', { type: 'range', min: '50', max: '250', step: '5', value: String(dcZoom), 'aria-label': 'Zoom' });
      const pop = el('div', { class: 'v2-dc-zoompop', hidden: '' }, range,
        el('button', { type: 'button', class: 'v2-dc-fit', text: 'Fit' }));
      let popT = null;
      const later = () => { clearTimeout(popT); popT = setTimeout(() => { pop.hidden = true; }, 2600); };
      pct.addEventListener('click', () => { pop.hidden = !pop.hidden; if (!pop.hidden) later(); });
      range.addEventListener('input', () => { dcZoom = Number(range.value); pct.textContent = `${dcZoom}%`; dcFit(host); later(); });
      pop.querySelector('.v2-dc-fit').addEventListener('click', () => { dcZoom = 100; range.value = '100'; pct.textContent = '100%'; dcFit(host); later(); });
      const save = el('button', { type: 'button', class: 'btn primary v2-dc-save', text: 'Save' });
      save.addEventListener('click', () => $('di-design-save')?.click());
      const bar = el('div', { class: 'v2-dc-top' },
        close,
        el('div', { class: 'v2-dc-group' },
          proxy('dc-undo', 'Undo', DCI['dc-undo'][1]),
          proxy('dc-forward', 'Bring forward', DCI['dc-forward'][1]),
          proxy('dc-back', 'Send back', DCI['dc-back'][1]),
          proxy('dc-delete', 'Delete', DCI['dc-delete'][1], 'danger')),
        pct, save, pop);
      host.querySelector('.dc-wrap')?.prepend(bar);
      tools.classList.add('v2-dc-tools-hidden');
      const panel = host.querySelector('.dc-panel');
      if (panel) {
        const grab = el('button', { type: 'button', class: 'v2-dc-grab', 'aria-label': 'Show the layers', 'aria-expanded': String(host.classList.contains('v2-dc-sheet')) },
          svg('M6 15l6-6 6 6', 22));
        grab.addEventListener('click', () => {
          const open = !host.classList.contains('v2-dc-sheet');
          host.classList.toggle('v2-dc-sheet', open);
          grab.setAttribute('aria-expanded', String(open));
          setTimeout(() => dcFit(host), 320);
        });
        // The layers, front first.
        const layers = el('div', { class: 'v2-dc-layers' });
        const addTop = el('button', { type: 'button', class: 'v2-dc-layeradd' }, el('span', { class: 'v2-dc-plus', text: '+' }), el('span', { text: 'Add a layer' }));
        addTop.addEventListener('click', () => add.click());
        layers.append(el('div', { class: 'v2-dc-layers-head' }, el('b', { text: 'Layers' }), addTop));
        const els = (typeof diDesign !== 'undefined' && diDesign && diDesign.elements) || [];
        for (let i = els.length - 1; i >= 0; i -= 1) {
          const e = els[i];
          const kind = (typeof DC_KINDS !== 'undefined' && DC_KINDS[e.kind]) || { label: e.kind, icon: '•' };
          const words = String(e.text || '').trim();
          const row = el('button', { type: 'button', class: `v2-dc-layer${typeof dcSelected !== 'undefined' && dcSelected === i ? ' on' : ''}` },
            el('span', { class: 'v2-dc-licon', text: kind.icon || '•' }),
            el('span', { class: 'v2-dc-lname' }, el('b', { text: kind.label }), words ? el('small', { text: words.slice(0, 40) }) : null));
          row.addEventListener('click', () => {
            try { dcSelected = i; } catch { /* not this page */ }
            host.classList.add('v2-dc-edit');
            if (typeof dcRender === 'function') dcRender();
          });
          layers.append(row);
        }
        if (!els.length) layers.append(el('p', { class: 'muted small', text: 'Nothing on the card yet. Add a layer.' }));
        // The chosen layer's settings: a second sheet above the layers (owner,
        // 2026-12-11: "tap to each layout item ... should open each layout
        // options and edits in another sheet above the last one"). A tap on an
        // item on the card opens it too.
        const sel = typeof dcSelected !== 'undefined' ? dcSelected : -1;
        if (sel !== host.__v2Sel) { if (sel >= 0 && host.__v2Sel !== undefined) host.classList.add('v2-dc-edit'); host.__v2Sel = sel; }
        if (sel < 0) host.classList.remove('v2-dc-edit');
        const kids = [...panel.children];
        const chosen = sel >= 0 ? els[sel] : null;
        const kindOf = chosen && ((typeof DC_KINDS !== 'undefined' && DC_KINDS[chosen.kind]) || { label: chosen.kind });
        const back = el('button', { type: 'button', class: 'v2-dc-back' }, svg('M15 6l-6 6 6 6', 20), el('span', { text: 'Layers' }));
        back.addEventListener('click', () => { host.classList.remove('v2-dc-edit'); });
        const done = el('button', { type: 'button', class: 'v2-pill v2-dc-done', text: 'Done' });
        done.addEventListener('click', () => { host.classList.remove('v2-dc-edit'); });
        const props = el('div', { class: 'v2-dc-props', role: 'dialog', 'aria-label': kindOf ? kindOf.label : 'The card' },
          el('div', { class: 'v2-dc-props-head' }, back, el('b', { text: kindOf ? kindOf.label : 'The card' }), done));
        kids.forEach((k) => props.append(k));
        panel.append(grab, layers);
        host.querySelector('.dc-wrap')?.append(props);
      }
    }
    dcFit(host);
  }
  function dcFull(on) {
    const host = $('di-card-editor');
    if (!host) return;
    host.classList.toggle('v2-dc-fs', on);
    if (!on) host.classList.remove('v2-dc-sheet');
    document.documentElement.classList.toggle('v2-dc-locked', on);
    // Drawn again so the tools land in the right place for the mode.
    if (typeof dcRender === 'function') dcRender(); else decorateCardEditor();
  }
  if (typeof MutationObserver === 'function' && document.body) {
    let dcT = null;
    new MutationObserver((list) => {
      if (!list.some((m) => m.target.id === 'di-card-editor' || (m.target.closest && m.target.closest('#di-card-editor')))) return;
      clearTimeout(dcT); dcT = setTimeout(decorateCardEditor, 0);
    }).observe(document.body, { childList: true, subtree: true });
    window.addEventListener('resize', () => { const h = $('di-card-editor'); if (h) dcFit(h); });
  }

  /**
   * Connection, said the way a phone app says it (owner, 2026-12-11, a 500
   * page during a release: "show animation ... internet gone or speed slow ...
   * do not let edit ... you're offline, trying to reconnect, you're back
   * online"). A pill above the bar:
   *   - offline (the phone has no network): "You're offline", a plug coming
   *     apart, and nothing can be saved until it is back;
   *   - the back office not answering (a release restarting it, a 5xx, a
   *     request that fails): "Trying to reconnect…", checking /health every
   *     few seconds;
   *   - slow (a request over 4 s, or the phone reports 2G): "Slow connection";
   *   - then "You're back online" for a moment, and the page re-reads.
   * Watched from the app's own requests, so nothing extra runs while all is well.
   */
  const net = { state: 'ok', timer: null, hideTimer: null, slowUntil: 0 };
  const PLUG = '<svg class="v2-net-plug" viewBox="0 0 64 24" width="64" height="24" aria-hidden="true">'
    + '<g class="v2-net-l"><path d="M2 12h14"/><rect x="16" y="6" width="10" height="12" rx="3"/><path d="M26 9h4M26 15h4"/></g>'
    + '<g class="v2-net-r"><rect x="38" y="6" width="10" height="12" rx="3"/><path d="M48 12h14"/><path d="M34 9h4M34 15h4" class="v2-net-pins"/></g>'
    + '<g class="v2-net-spark"><path d="M32 3v3M29 4.5l1.5 2M35 4.5l-1.5 2"/></g></svg>';
  function netPill() {
    let pill = $('v2-net');
    if (!pill) {
      pill = el('div', { id: 'v2-net', class: 'v2-net', role: 'status', 'aria-live': 'polite' });
      document.body.append(pill);
    }
    return pill;
  }
  function netShow(state, words, sub) {
    const pill = netPill();
    clearTimeout(net.hideTimer);
    pill.className = `v2-net show ${state}`;
    pill.innerHTML = `${state === 'offline' || state === 'reconnecting' ? PLUG : state === 'slow' ? '<span class="v2-net-snail" aria-hidden="true">🐌</span>' : '<span class="v2-net-tick" aria-hidden="true"></span>'}`
      + `<span class="v2-net-words"><b>${words}</b>${sub ? `<small>${sub}</small>` : ''}</span>`;
    const down = state === 'offline' || state === 'reconnecting';
    document.body.classList.toggle('v2-net-down', down);
    if (down && document.activeElement && document.activeElement.matches && document.activeElement.matches('input, select, textarea')) document.activeElement.blur();
  }
  function netHide(after = 0) {
    clearTimeout(net.hideTimer);
    net.hideTimer = setTimeout(() => { const p = $('v2-net'); if (p) p.classList.remove('show'); }, after);
  }
  function netBack() {
    const was = net.state;
    net.state = 'ok';
    clearInterval(net.timer); net.timer = null;
    document.body.classList.remove('v2-net-down');
    if (was === 'offline' || was === 'reconnecting') {
      netShow('online', 'You’re back online');
      netHide(2600);
      // What was on screen is read again, now that it can be.
      try { if (typeof render === 'function') render(); } catch { /* the page carries on */ }
    }
  }
  function netDown(state) {
    if (net.state === state) return;
    net.state = state;
    if (state === 'offline') netShow('offline', 'You’re offline', 'Changes can’t be saved until you’re back.');
    else netShow('reconnecting', 'Trying to reconnect…', 'The back office isn’t answering yet.');
    if (!net.timer) {
      net.timer = setInterval(async () => {
        if (!navigator.onLine) { netDown('offline'); return; }
        try {
          const r = await netFetch('/health', { cache: 'no-store' });
          if (r.ok) netBack(); else netDown('reconnecting');
        } catch { netDown(navigator.onLine ? 'reconnecting' : 'offline'); }
      }, 4000);
    }
  }
  const netFetch = window.fetch; // the save watcher above, under this
  window.fetch = async (input, init) => {
    const url = typeof input === 'string' ? input : (input && input.url) || '';
    const mine = /^\/(api|health)\b|\/api\//.test(url.replace(location.origin, ''));
    const method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
    // No edits while the line is down: said plainly, not lost silently.
    if (mine && method !== 'GET' && (net.state === 'offline' || net.state === 'reconnecting')) {
      netShow(net.state, net.state === 'offline' ? 'You’re offline' : 'Trying to reconnect…', 'Not saved. Try again when you’re back online.');
      throw new Error('You’re offline. Not saved: try again when you’re back online.');
    }
    const started = performance.now();
    const say = mine && method !== 'GET' && !SNACK_SKIP.test(url) && window.matchMedia && window.matchMedia('(max-width: 960px)').matches;
    const [busyWords, doneWords] = snackFor(method);
    const busyTimer = say ? setTimeout(() => snack('busy', busyWords), 250) : null;
    try {
      const res = await netFetch(input, init);
      if (say) {
        clearTimeout(busyTimer);
        if (res.ok) snack('ok', doneWords);
        else if (res.status >= 400 && res.status !== 401) snack('bad', method === 'DELETE' ? 'Not deleted' : 'Not saved');
      }
      if (mine) {
        if (res.status >= 502 && res.status <= 504) netDown('reconnecting');
        else if (net.state !== 'ok' && net.state !== 'slow') netBack();
        else if (performance.now() - started > 4000 && net.state === 'ok' && Date.now() > net.slowUntil) {
          net.slowUntil = Date.now() + 60000;
          netShow('slow', 'Slow connection', 'Things may take a moment to load.');
          netHide(3500);
        }
      }
      return res;
    } catch (e) {
      if (say) { clearTimeout(busyTimer); const sb = $('v2-snack'); if (sb) sb.classList.remove('show'); }
      if (mine && !(e && e.name === 'AbortError')) netDown(navigator.onLine ? 'reconnecting' : 'offline');
      throw e;
    }
  };
  if (window.addEventListener) window.addEventListener('offline', () => netDown('offline'));
  if (window.addEventListener) window.addEventListener('online', () => { netShow('reconnecting', 'Trying to reconnect…'); net.state = 'reconnecting'; netFetch('/health', { cache: 'no-store' }).then((r) => (r.ok ? netBack() : netDown('reconnecting'))).catch(() => netDown('reconnecting')); });
  if (nav.onLine === false) setTimeout(() => netDown('offline'), 0);
  const conn = nav.connection;
  if (conn && /(^|-)2g$/.test(conn.effectiveType || '')) setTimeout(() => { netShow('slow', 'Slow connection', 'Things may take a moment to load.'); netHide(4000); }, 1500);

  // The opening splash (v2_shell.js): lifted once the page has loaded and the
  // V has finished forming, never sooner than 1.6 s from its start. While the
  // back office is in use, "last opened" keeps moving, so the splash is for
  // coming back after six hours away, not for six hours of use.
  // The opening V lifts itself (src/v2_shell.js SPLASH, also on the classic
  // page): once the sign-in form is up or app.js has shown the page asked for
  // (owner, 2026-12-11). Here, only "last opened" is kept moving.
  (function lastOpen() {
    const touch = () => { try { localStorage.setItem('vesopa.v2.lastOpen', String(Date.now())); } catch { /* private mode */ } };
    if (typeof setInterval === 'function') setInterval(() => { if (document.visibilityState === 'visible') touch(); }, 60000);
    if (document.addEventListener) document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') touch(); });
  })();

  // Offline means nothing can be edited at all (owner, 2026-12-11: "once
  // offline until online do not let users edit anything"): the field being
  // typed in lets go, and taps and keys on any field are turned away with the
  // reason, not only the Save buttons.
  const EDITABLE = 'input:not([type=search]):not(#v2-find-input), select, textarea, [contenteditable="true"]';
  const turnAway = (e) => {
    if (!document.body.classList.contains('v2-net-down')) return;
    const t = e.target && e.target.closest && e.target.closest(EDITABLE);
    if (!t || t.closest('.v2-bar, #v2-find')) return;
    e.preventDefault();
    e.stopPropagation();
    if (t.blur) t.blur();
    netShow(net.state, net.state === 'offline' ? 'You’re offline' : 'Trying to reconnect…', 'Editing is paused until you’re back online.');
  };
  if (document.addEventListener) {
    ['pointerdown', 'focusin', 'keydown', 'beforeinput', 'change'].forEach((t) => document.addEventListener(t, turnAway, true));
  }

  /**
   * Sheets on a phone close the way phone sheets do (owner, 2026-12-11: "I'm
   * clicking outside the active sheet and it's not closing ... tapping to the
   * top and slide of the sheet should work"): a tap on the dimmed page above,
   * or a drag down from the grab bar or the title. Closing is the sheet's own
   * Cancel (a form keeps its "leave without saving?" if it has one), so
   * nothing is closed in a way the sheet did not expect.
   */
  const phoneNow = () => window.matchMedia && window.matchMedia('(max-width: 760px)').matches;
  function closeSheetOf(back) {
    if (!back || !back.isConnected) return;
    const cancel = back.querySelector('#modal-cancel, [data-no], .v2-howto .btn.primary, .v2-live-sheet .btn.primary');
    if (cancel) { cancel.click(); return; }
    back.dispatchEvent(new MouseEvent('click', { bubbles: true }));
  }
  if (document.addEventListener) {
    document.addEventListener('click', (e) => {
      const back = e.target;
      if (!phoneNow() || !back.classList || !back.classList.contains('modal-back')) return;
      // v2's own sheets already close on a tap outside; the receipt is full screen.
      if (back.querySelector('.receipt-modal') || back.classList.contains('v2-howto-back')) return;
      if (!e.isTrusted) return;
      closeSheetOf(back);
    });
    // The grab bar: a real element at the top of every sheet, for the drag.
    const addGrab = () => {
      if (!phoneNow()) return;
      document.querySelectorAll('.modal-back > .modal:not(.receipt-modal)').forEach((m) => {
        if (m.querySelector(':scope > .v2-sheet-grab')) return;
        m.prepend(el('div', { class: 'v2-sheet-grab', 'aria-hidden': 'true' }));
      });
    };
    if (typeof MutationObserver === 'function' && document.body) {
      new MutationObserver(addGrab).observe(document.body, { childList: true });
      const root = $('modal-root');
      if (root) new MutationObserver(addGrab).observe(root, { childList: true });
    }

    let drag = null;
    document.addEventListener('pointerdown', (e) => {
      if (!phoneNow()) return;
      const m = e.target.closest && e.target.closest('.modal-back > .modal:not(.receipt-modal)');
      if (!m) return;
      const top = m.getBoundingClientRect().top;
      const onHandle = e.target.closest('.v2-sheet-grab, .modal > h3, .v2-live-head, .v2-howto > h3, .v2-ask > h3, .v2-find-sheet > h3');
      if (!onHandle && e.clientY - top > 28) return;
      if (e.target.closest('button, a, input, select, textarea, label')) return;
      drag = { m, back: m.parentElement, y0: e.clientY, t0: performance.now(), dy: 0, id: e.pointerId };
      m.style.transition = 'none';
      m.style.animation = 'none'; // the slide-up's end state would hold it still
      document.body.classList.add('v2-dragging');
      try { m.setPointerCapture(e.pointerId); } catch { /* fine without */ }
    });
    document.addEventListener('pointermove', (e) => {
      if (!drag || e.pointerId !== drag.id) return;
      drag.dy = Math.max(0, e.clientY - drag.y0);
      drag.m.style.transform = `translateY(${drag.dy}px)`;
      drag.back.style.backgroundColor = `rgba(11, 14, 10, ${Math.max(0, .45 - drag.dy / 900)})`;
    });
    const end = (e) => {
      if (!drag || (e && e.pointerId !== drag.id)) return;
      const { m, back, dy, t0 } = drag;
      drag = null;
      document.body.classList.remove('v2-dragging');
      const fast = dy > 30 && dy / Math.max(1, performance.now() - t0) > 0.6;
      m.style.transition = 'transform .26s cubic-bezier(.32, .72, 0, 1)';
      if (dy > 110 || fast) {
        m.style.transform = 'translateY(100%)';
        setTimeout(() => closeSheetOf(back), 200);
      } else {
        m.style.transform = '';
        back.style.backgroundColor = '';
        setTimeout(() => { m.style.transition = ''; }, 280);
      }
    };
    document.addEventListener('pointerup', end);
    document.addEventListener('pointercancel', end);
  }

  // ==== Owner's iPad recording, 2026-12-15 ====================================

  // ---- Tabs and segmented controls: an indicator that slides ----------------
  //
  // "This top system, it should be a sliding or Material-like feature, like
  // I'm tapping and it should give me a feel, whereas it's just making it bold
  // and it's just breaking things." One shape (.v2-ink) behind the chosen tab
  // or segment that glides to the next one; the words never change weight, so
  // nothing jumps.
  var SLIDE_BARS = [
    ['.v2-tabs', '[role=tab][aria-selected="true"]'],
    ['main .seg', '.seg-btn.active'],
  ];
  function sliders() {
    for (const [sel, on] of SLIDE_BARS) {
      document.querySelectorAll(sel).forEach((bar) => {
        if (!bar.__v2ink) {
          const ink = el('span', { class: 'v2-ink', 'aria-hidden': 'true' });
          bar.__v2ink = { ink, on };
          bar.classList.add('v2-has-ink');
          new MutationObserver(() => moveInk(bar)).observe(bar, { subtree: true, attributes: true, attributeFilter: ['class', 'aria-selected'], childList: true });
        }
        if (!bar.__v2ink.ink.isConnected) { bar.append(bar.__v2ink.ink); moveInk(bar, true); } else moveInk(bar);
      });
    }
  }
  function moveInk(bar, instant) {
    const { ink, on } = bar.__v2ink;
    const b = bar.querySelector(on);
    if (!b || !b.offsetWidth) { ink.style.opacity = '0'; return; }
    if (instant || ink.style.opacity !== '1') ink.style.transition = 'none';
    ink.style.opacity = '1';
    ink.style.width = `${b.offsetWidth}px`;
    ink.style.height = bar.classList.contains('v2-tabs') ? '' : `${b.offsetHeight}px`;
    ink.style.transform = `translate(${b.offsetLeft}px, ${bar.classList.contains('v2-tabs') ? 0 : b.offsetTop}px)`;
    if (ink.style.transition === 'none') requestAnimationFrame(() => requestAnimationFrame(() => { ink.style.transition = ''; }));
  }
  if (window.addEventListener) window.addEventListener('resize', () => { document.querySelectorAll('.v2-has-ink').forEach((b) => b.__v2ink && moveInk(b, true)); });

  // ---- Short words when a button has no room ----------------------------------
  //
  // "Word short like small screen for buttons if needed to match the width
  // ratio" and "'Download CSV', why the word break?": a button keeps its full
  // words while they fit on one line in its row, and takes its short word when
  // they would not. Its full name stays its accessible name.
  var SHORT_WORDS = {
    'Download CSV': 'CSV', 'Export CSV': 'CSV', 'Export PDF': 'PDF', 'Download PDF': 'PDF',
    'Classic back office': 'Classic', 'Export to Excel': 'Excel', 'Download Excel': 'Excel',
    'Print labels': 'Labels', 'Import customers': 'Import', 'Export customers': 'Export',
    'Add a member of staff': 'Add staff', 'Save layout': 'Save', 'Discard changes': 'Discard',
    'Size & colours': 'Sizes', 'Draw the room': 'Draw', 'Rename room': 'Rename', 'Delete room': 'Delete',
    'Send a test': 'Test', 'Bring window forward': 'Show window', 'Open in this tab instead': 'Open here',
    'Choose a logo': 'Choose', 'Choose a photograph': 'Choose', 'Choose a background photograph': 'Choose', 'Choose a picture': 'Choose',
  };
  var wordNode = (b) => [...b.childNodes].find((n) => n.nodeType === 3 && n.textContent.trim())
    || [...b.children].find((c) => !c.children.length && c.tagName === 'SPAN' && c.textContent.trim() && !c.classList.contains('v2-fb-word'));
  function fitButtonWords() {
    document.querySelectorAll('#v2-bar .v2-btn, main .btn, main .v2-pill, main .chip').forEach((b) => {
      const w = wordNode(b);
      if (!w) return;
      const full = b.dataset.v2Full || w.textContent.trim();
      const short = SHORT_WORDS[full];
      if (!short) return;
      b.dataset.v2Full = full;
      if (!b.getAttribute('aria-label')) b.setAttribute('aria-label', full);
      if (!b.title) b.title = full;
      w.textContent = full;
      if (!b.offsetParent) return;
      const row = b.parentElement;
      const sibs = [...row.children].filter((x) => x.offsetParent);
      const wrapped = sibs.length > 1 && Math.abs(b.offsetTop - sibs[0].offsetTop) > 4;
      const tight = b.scrollWidth > b.clientWidth + 1 || row.scrollWidth > row.clientWidth + 1 || wrapped
        || (b.id === 'v2-classic' && window.innerWidth < 1280);
      if (tight) w.textContent = short;
    });
  }
  var shortTimer = null;
  if (window.addEventListener) window.addEventListener('resize', () => { clearTimeout(shortTimer); shortTimer = setTimeout(fitButtonWords, 120); });

  // ---- What each page is for (the Guide, the tours, Settings) ----------------
  //
  // One plain line each: what a manager does there. The Guide lists them; a
  // page's first-visit tour starts with its line; Settings shows them on tiles.
  var ABOUT = {
    dashboard: 'Today at a glance: takings, what needs you, and quick jobs.',
    vesopa_ai: 'Ask about your sales, stock and staff in plain words.',
    activity_log: 'Everything pressed or changed on tills, screens and here, newest first.',
    guide: 'Every page explained, and a short tour of any of them.',
    run_report: 'Pick a report and a date range, then view, print or download it.',
    report: 'Your takings, tax, payments and refunds for any period.',
    sales_explorer: 'Every item sold, searchable by date and department.',
    till_report: 'What each till took, shift by shift.',
    bill_report: 'Every bill: open its receipt, reprint it or see a refund.',
    report_schedules: 'Reports emailed to you on a timetable.',
    products: 'What you sell: names, prices, departments and where they print.',
    program_departments: 'The groups your products sit in on the till, in order.',
    program_groups: 'Smaller groups inside departments, for reports.',
    modifiers: 'Questions the till asks, like "How would you like it cooked?".',
    mix_match: 'Deals such as "any 2 for £5".',
    price_levels: 'Change many prices at once, or set happy-hour prices.',
    import: 'Bring products or customers in from a spreadsheet.',
    screens: 'Lay out the buttons your staff press on the till.',
    idle: 'Till behaviour, printers, receipts and the customer screen.',
    receipt_designer: 'What your printed receipt says and shows.',
    tables: 'Draw your rooms and tables for table service.',
    finalise_keys: 'The ways a bill can be paid on the till.',
    tax: 'VAT rates used on your products.',
    error_reasons: 'Reasons staff choose when they void or refund.',
    printer_categories: 'Which kitchen or bar printer each item goes to.',
    stock: 'How much of everything you have, and what is running low.',
    stock_orders: 'Orders to suppliers and the deliveries that arrive.',
    stock_wastage: 'Record what was thrown away, and why.',
    stock_adjustments: 'Correct a stock level by hand.',
    stock_takes: 'Count everything and update the levels.',
    stock_spot_checks: 'Count a few items quickly.',
    stock_recipes: 'What goes into each dish, so stock goes down as you sell.',
    stock_suppliers: 'Who you buy from.',
    stock_pack_sizes: 'How items arrive: cases, kegs, bottles.',
    customers: 'Your customers and members: find, add, edit.',
    promotions: 'Discounts and offers that run on the till.',
    vouchers: 'Vouchers to give or sell.',
    gift_cards: 'Gift cards sold and their balances.',
    deposits: 'Money taken in advance for bookings.',
    rules: 'Automatic rules, like points on every pound.',
    loyalty_schemes: 'Your loyalty schemes and who is in them.',
    loyalty: 'Points and rewards members earn.',
    loyalty_app: 'Your own members\' app: how it looks and what it sends.',
    wallet: 'Membership cards in Apple and Google Wallet.',
    cards: 'Design the membership cards.',
    memberships: 'Memberships people pay for.',
    events: 'Events and tickets.',
    gym: 'Gym door access for members.',
    card_payments: 'Card machines and taking card payments.',
    tender: 'Service charge, cash, note keys and splitting bills.',
    accounting: 'Send each day\'s takings to Xero.',
    vesopa_play: 'Spotify and Apple Music from the tills and Vesopa Go.',
    features: 'Payment features switched on for this venue.',
    devices: 'Every till, screen and kiosk: health, versions, sign out.',
    kitchen: 'Kitchen screens: what each station sees and where it goes.',
    virtual_printers: 'Print to a phone or tablet instead of paper.',
    tap: 'Vesopa Go: take orders and payments on a phone or tablet.',
    express: 'Vesopa Express: the self-order kiosk.',
    dinein: 'Your online menu page: how it looks and when you are open.',
    dinein_menu: 'What is on your online menu.',
    dinein_qr: 'QR codes for tables, so guests can order and pay.',
    dinein_orders: 'Orders that came in online.',
    staff: 'Everyone who uses the till, with their PIN.',
    permission_groups: 'What each kind of staff may do on the till.',
    timesheets: 'Who clocked in and out, and their hours.',
    staff_drinks: 'Drinks given to staff.',
    users: 'People who can sign in to this back office.',
    user_roles: 'What each back office login may see and change.',
    settings_home: 'All of your venue\'s settings in one place.',
    modules: 'Extra parts of the system you can switch on.',
    test_venue: 'A copy of your venue for staff to train in.',
  };

  // ---- Settings: one place for the venue's settings ---------------------------
  //
  // "In Settings we want card settings, devices, and others." Tiles to every
  // settings page (they also stay in their own areas), and this device's own.
  var SETTINGS_TILES = [
    ['Payments', 'card', ['card_payments', 'tender', 'accounting', 'features']],
    ['Tills, printers & devices', 'chip', ['devices', 'idle', 'receipt_designer', 'virtual_printers', 'kitchen']],
    ['Till lists', 'till', ['tax', 'finalise_keys', 'error_reasons', 'printer_categories']],
    ['Logins, access & training', 'team', ['users', 'user_roles', 'permission_groups', 'test_venue']],
    ['Your venue online & apps', 'gear', ['dinein', 'loyalty_app', 'tap', 'express', 'modules']],
  ];
  function drawSettingsHome() {
    const box = $('v2-settings-home');
    if (!box) return;
    const groups = SETTINGS_TILES.map(([name, icon, views]) => {
      const shown = views.filter(visible);
      if (!shown.length) return null;
      return el('section', { class: 'v2-set-group' },
        el('h3', { class: 'v2-set-head' }, el('span', { class: 'v2-set-icon' }, svg(ICONS[icon], 18)), el('span', { text: name })),
        el('div', { class: 'v2-set-grid' }, ...shown.map((v) => el('button', { type: 'button', class: 'v2-set-tile v2-press', 'data-view': v },
          el('b', { text: pageName(v) }), el('span', { text: ABOUT[v] || '' }),
          svg('M9 6l6 6-6 6', 16)))));
    }).filter(Boolean);
    box.replaceChildren(...groups, el('section', { class: 'v2-set-group' }, deviceSettings()));
  }

  // ---- The Guide page -------------------------------------------------------------
  function drawGuide() {
    const box = $('v2-guide');
    if (!box) return;
    // Someone who has been shown round is not offered it again on any of
    // their devices (owner, 2026-12-17): the start card goes, and a page whose
    // tour they have seen says so; its tour is still there, as "Again".
    if (!drawGuide.waited) { drawGuide.waited = true; loadTours().then(() => { if (current === 'guide') drawGuide(); }); }
    const seen = toured();
    const intro = seen.dashboard ? el('div', { class: 'v2-guide-seen' },
      el('span', { class: 'muted', text: `You have seen ${Object.keys(seen).length} ${Object.keys(seen).length === 1 ? 'tour' : 'tours'}. Tap ? on any page to see its tour again.` }),
      el('button', { type: 'button', class: 'btn small ghost', 'data-guide-reset': '1', text: 'Show every tour again' }))
      : el('div', { class: 'card panel v2-guide-start' },
      el('div', {},
        el('h3', { text: 'New here? Start with a tour' }),
        el('p', { class: 'muted', text: 'Each page shows you round the first time you open it. Tap ? at the top of any page to see its tour again.' })),
      el('div', { class: 'v2-guide-start-actions' },
        el('button', { type: 'button', class: 'btn primary', 'data-guide-tour': 'dashboard', text: 'Tour of Home' }),
        el('button', { type: 'button', class: 'btn ghost', 'data-guide-reset': '1', text: 'Show every tour again' })));
    const areas = GROUPS.map((g) => {
      const views = g.sections.flatMap((s) => s.views).filter((v) => visible(v) && v !== 'guide');
      if (!views.length) return null;
      return el('section', { class: 'v2-guide-area' },
        el('h3', { class: 'v2-set-head' }, el('span', { class: 'v2-set-icon' }, svg(ICONS[g.icon], 18)), el('span', { text: g.name })),
        el('div', { class: 'v2-guide-list' }, ...views.map((v) => el('div', { class: 'v2-guide-row' },
          el('div', { class: 'v2-guide-words' }, el('b', { text: pageName(v) }), el('span', { text: ABOUT[v] || '' })),
          el('div', { class: 'v2-guide-acts' },
            el('button', { type: 'button', class: 'btn small ghost', 'data-view': v, text: 'Open' }),
            seen[v] ? el('button', { type: 'button', class: 'btn small ghost v2-guide-again', 'data-guide-tour': v, 'aria-label': `${pageName(v)}: tour again`, text: 'Again' })
              : el('button', { type: 'button', class: 'btn small', 'data-guide-tour': v, text: 'Show me' }))))));
    }).filter(Boolean);
    box.replaceChildren(intro, ...areas);
  }
  if (document.addEventListener) document.addEventListener('click', (e) => {
    const go = e.target.closest && e.target.closest('#v2-settings-home [data-view], #v2-guide [data-view]');
    if (go && typeof show === 'function') { show(go.dataset.view, { userInitiated: true }); return; }
    const t = e.target.closest && e.target.closest('[data-guide-tour]');
    if (t) {
      const v = t.dataset.guideTour;
      if (v !== current && typeof show === 'function') show(v, { userInitiated: true });
      setTimeout(() => startTour(v, true), v !== current ? 900 : 0);
      return;
    }
    if (e.target.closest && e.target.closest('[data-guide-reset]')) {
      resetTours();
      e.target.closest('[data-guide-reset]').textContent = 'Done: tours will show again';
    }
  });

  // ---- First-visit tour of each page -------------------------------------------
  //
  // "For the first-time user, we want a guide, like everything is being shown
  // one by one if a user goes to that, and it just explains automatically
  // itself." The first time a page is opened on this device, its parts are
  // lit one at a time (the rest dimmed), each with a line on what it is for:
  // Next, Back, Skip. Built from what is on the page (its heading, its main
  // button, its search, its tabs, its list, its ⓘ), so every page has one.
  var TOUR_KEY = 'vesopa.v2.toured';
  var localTours = () => { try { return JSON.parse(localStorage.getItem(TOUR_KEY) || '{}') || {}; } catch { return {}; } };
  // Tours seen are kept with the person too (owner, 2026-12-17: once done,
  // "do not show that person on different devices"): GET/PUT
  // /dashboard/tours. This device's own list stays as well, for when the
  // server cannot be reached.
  var serverTours = {};
  var toursLoaded = null;
  var loadTours = () => {
    if (!toursLoaded) {
      toursLoaded = (typeof api === 'function' ? api('/dashboard/tours') : Promise.resolve(null))
        .then((r) => { for (const v of (r && r.tours) || []) serverTours[v] = 1; })
        .catch(() => { toursLoaded = null; });
    }
    return toursLoaded || Promise.resolve();
  };
  var toured = () => Object.assign({}, serverTours, localTours());
  var markToured = (v) => {
    try { const t = localTours(); t[v] = 1; localStorage.setItem(TOUR_KEY, JSON.stringify(t)); } catch { /* private mode */ }
    if (serverTours[v]) return;
    serverTours[v] = 1;
    if (typeof api === 'function') api('/dashboard/tours', { method: 'PUT', body: JSON.stringify({ tours: [v] }) }).catch(() => {});
  };
  var resetTours = () => {
    try { localStorage.removeItem(TOUR_KEY); } catch { /* private mode */ }
    serverTours = {};
    if (typeof api === 'function') api('/dashboard/tours', { method: 'PUT', body: JSON.stringify({ reset: true }) }).catch(() => {});
  };
  var shownBox = (n) => n && n.offsetParent !== null && n.getBoundingClientRect().width > 0;

  function tourSteps(view) {
    const section = $(`view-${view}`);
    if (!section) return [];
    const steps = [];
    const add = (node, title, text) => { if (shownBox(node) && !steps.some((s) => s.node === node)) steps.push({ node, title, text }); };
    const head = section.querySelector(':scope > .page-head h2') || (view === 'dashboard' ? $('v2-greet') : null);
    add(head && (head.closest('.page-head') || head), pageName(view), ABOUT[view] || 'What this page is for.');
    if (view === 'dashboard') {
      add($('v2-rail'), 'The areas', 'Everything is in eleven areas. Tap one to see its pages.');
      add($('v2-find-open'), 'Find anything', 'Type a page or a setting, like "VAT" or "printer", and go straight there.');
      add($('v2-quick'), 'Quick jobs', 'The jobs managers do most, one tap away.');
      add(section.querySelector('.dash-toolbar'), 'Pick the days', 'Today, yesterday, a week, or your own dates. Everything below follows.');
      add($('v2-help'), 'Help is always here', 'Tap ? on any page to see its tour again. The Guide lists every page.');
      return steps;
    }
    const tabs = section.querySelector('.v2-tabs');
    add(tabs, 'In parts', 'This page is in parts. Tap a tab to switch; one Save saves them all.');
    const pageButtons = section.querySelector(':scope > .page-head');
    const main = pageButtons && [...pageButtons.querySelectorAll('.btn.primary, .btn, .v2-pill')].find(shownBox);
    if (main) add(main, (main.dataset.v2Full || main.textContent).trim(), 'The main thing you do here starts with this button.');
    const search = [...section.querySelectorAll('input[type=search], input[placeholder*="earch" i], .v2-find-btn')].find(shownBox);
    add(search, 'Search and filter', 'Narrow the list down: type, or pick a filter.');
    // A list's rows first (owner, 2026-12-17: on Wastage the card holding the
    // empty list was lit up and called "Settings"). An empty list says so;
    // "Settings" is only a card that really has settings in it.
    const row = [...section.querySelectorAll('table tbody tr, .rd-card')].find((n) => shownBox(n) && n !== head);
    const empty = row && (row.querySelector('td.empty, .empty') || row.classList.contains('empty'));
    if (row && empty) add(row.closest('table') || row, 'Your list', 'Nothing here yet. What you add shows up here, one row each.');
    else if (row) add(row, 'Your list', 'Each row is one item. Tap it to see or change it.');
    else {
      const form = [...section.querySelectorAll('.card')].find((n) => shownBox(n) && n !== head
        && n.getBoundingClientRect().height > 40
        && n.querySelector('input:not([type=search]):not([type=hidden]), select, textarea'));
      if (form) add(form, 'Settings', 'Change what you need here; nothing is saved until you press Save.');
    }
    add(section.querySelector('.v2-tip'), 'More about this', 'Tap ⓘ to read more about any part, whenever you need it.');
    return steps;
  }

  var tour = null;
  function guideFor(view) {
    if (tour) endTour(false);
    if (navigator.webdriver && !localStorage.getItem('vesopa.v2.tourInTests')) return;
    if (toured()[view] || view === 'guide') return;
    const asked = Date.now();
    loadTours().then(() => setTimeout(() => {
      if (toured()[view]) return;
      if (current !== view || tour || document.querySelector('.modal-back, .v2-find, body.v2-panel-open, #v2-fb')) return;
      const section = $(`view-${view}`);
      if (section && section.classList.contains('is-loading')) { setTimeout(() => guideFor(view), 600); return; }
      startTour(view, false);
    }, Math.max(0, 1200 - (Date.now() - asked))));
  }

  function startTour(view, asked) {
    const steps = tourSteps(view);
    if (!steps.length) return;
    markToured(view);
    if (tour) endTour(false);
    const hole = el('div', { class: 'v2-tour-hole', 'aria-hidden': 'true' });
    const card = el('div', { class: 'v2-tour-card', role: 'dialog', 'aria-modal': 'true', 'aria-live': 'polite' });
    const layer = el('div', { class: 'v2-tour' }, hole, card);
    document.body.append(layer);
    tour = { view, steps, i: 0, layer, hole, card };
    layer.addEventListener('click', (e) => { if (e.target === layer) nextStep(1); });
    drawStep(true);
    window.addEventListener('resize', placeStep);
    // The light follows its part as the page scrolls (owner, 2026-12-17: "I
    // scrolled on mobile and it showed me the wrong element"): a phone scrolls
    // the page's own area, not the window, so every scroll counts.
    document.addEventListener('scroll', tourScrolled, { capture: true, passive: true });
    document.addEventListener('keydown', tourKeys);
  }
  function tourKeys(e) {
    if (!tour) return;
    if (e.key === 'Escape') endTour();
    if (e.key === 'ArrowRight') nextStep(1);
    if (e.key === 'ArrowLeft') nextStep(-1);
  }
  function nextStep(d) {
    if (!tour) return;
    const i = tour.i + d;
    if (i >= tour.steps.length) return endTour();
    if (i < 0) return;
    tour.i = i;
    drawStep(false);
  }
  function drawStep(first) {
    const { steps, i, card } = tour;
    const s = steps[i];
    const last = i === steps.length - 1;
    const next = el('button', { type: 'button', class: 'btn primary', text: last ? 'Done' : 'Next' });
    next.onclick = () => nextStep(1);
    const back = el('button', { type: 'button', class: 'btn ghost', text: 'Back' });
    back.onclick = () => nextStep(-1);
    back.hidden = i === 0;
    const skip = el('button', { type: 'button', class: 'v2-tour-skip', text: 'Skip' });
    skip.onclick = () => endTour();
    card.replaceChildren(
      el('div', { class: 'v2-tour-top' }, el('span', { class: 'v2-tour-n', text: `${i + 1} of ${steps.length}` }), last ? null : skip),
      el('h3', { text: s.title }), el('p', { text: s.text }),
      el('div', { class: 'v2-tour-dots', 'aria-hidden': 'true' }, ...steps.map((_, j) => el('span', { class: j === i ? 'on' : '' }))),
      el('div', { class: 'v2-tour-acts' }, back, next));
    if (s.node.scrollIntoView) s.node.scrollIntoView({ block: 'center', inline: 'nearest', behavior: first ? 'auto' : 'smooth' });
    tour.layer.classList.toggle('v2-tour-instant', !!first);
    placeStep();
    followStep(900);
    requestAnimationFrame(() => next.focus({ preventScroll: true }));
  }
  var tourFrame = 0;
  function tourScrolled() {
    if (!tour || tourFrame) return;
    tourFrame = requestAnimationFrame(() => { tourFrame = 0; placeStep(); });
  }
  /** Follow the part while a smooth scroll to it is still moving. */
  function followStep(ms) {
    const until = performance.now() + ms;
    const tick = () => { if (!tour) return; placeStep(); if (performance.now() < until) requestAnimationFrame(tick); };
    requestAnimationFrame(tick);
  }
  function placeStep() {
    if (!tour) return;
    const s = tour.steps[tour.i];
    // A list drawn again (more rows, cards) replaces the part: find it anew.
    if (!s.node.isConnected || !shownBox(s.node)) {
      const again = tourSteps(tour.view).find((n) => n.title === s.title);
      if (again) s.node = again.node;
    }
    const r = s.node.getBoundingClientRect();
    const pad = 8;
    const vw = window.innerWidth, vh = window.innerHeight;
    const x = Math.max(4, r.left - pad), y = Math.max(4, r.top - pad);
    const w = Math.min(vw - 8, r.width + pad * 2), h = Math.min(vh - 8, r.height + pad * 2);
    Object.assign(tour.hole.style, { transform: `translate(${x}px, ${y}px)`, width: `${w}px`, height: `${h}px` });
    const c = tour.card;
    const cw = Math.min(360, vw - 24);
    c.style.width = `${cw}px`;
    const ch = c.offsetHeight || 200;
    let top = y + h + 12;
    if (top + ch > vh - 12) top = y - ch - 12;
    if (top < 12) top = Math.min(vh - ch - 12, Math.max(12, y + 12));
    const left = Math.min(vw - cw - 12, Math.max(12, x + w / 2 - cw / 2));
    c.style.transform = `translate(${left}px, ${top}px)`;
  }
  function endTour() {
    if (!tour) return;
    const { layer } = tour;
    tour = null;
    window.removeEventListener('resize', placeStep);
    document.removeEventListener('scroll', tourScrolled, { capture: true });
    document.removeEventListener('keydown', tourKeys);
    layer.classList.add('out');
    setTimeout(() => layer.remove(), 220);
  }
  window.v2StartTour = (v) => startTour(v || current, true);

  /** The bar's ? : this page's tour again. */
  function helpButton() {
    const end = document.querySelector('#v2-bar .v2-bar-end');
    if (!end || $('v2-help')) return;
    const b = el('button', { type: 'button', id: 'v2-help', class: 'v2-btn ghost v2-help', 'aria-label': 'Show me round this page', title: 'Show me round this page', text: '?' });
    b.addEventListener('click', () => startTour(current, true));
    end.prepend(b);
  }
  if (document.addEventListener) document.addEventListener('vesopa:shown', (e) => {
    helpButton();
    if (e.detail.view === 'settings_home') drawSettingsHome();
    if (e.detail.view === 'guide') drawGuide();
  });

  // ---- Touch that answers (iOS) -------------------------------------------------
  //
  // "Touch, tap, drag, hold, card opening need proper animations like iOS."
  // A press shrinks a little and dims at once, and springs back when let go;
  // holding a list row lifts it after a moment (the hold already chooses it).
  var PRESSABLE = 'main .btn, .v2-btn, .v2-pill, .v2-job, .v2-tab, main .seg-btn, .v2-page, .v2-area, .v2-tile, .v2-set-tile, main .chip, main .ibtn, main .icon-btn, main .table-cards tbody tr, .v2-find-item';
  var pressed = null;
  if (document.addEventListener) document.addEventListener('pointerdown', (e) => {
    const n = e.target.closest && e.target.closest(PRESSABLE);
    if (!n || n.disabled) return;
    pressed = n;
    n.classList.add('v2-pressed');
    if (n.matches('main .table-cards tbody tr')) n.__v2hold = setTimeout(() => n.classList.add('v2-held'), 380);
  }, { passive: true });
  var unpress = () => {
    if (!pressed) return;
    const n = pressed;
    pressed = null;
    clearTimeout(n.__v2hold);
    n.classList.remove('v2-pressed');
    setTimeout(() => n.classList.remove('v2-held'), 160);
  };
  if (document.addEventListener) {
    document.addEventListener('pointerup', unpress, { passive: true });
    document.addEventListener('pointercancel', unpress, { passive: true });
    document.addEventListener('scroll', unpress, { passive: true, capture: true });
  }

  // For the tests.
  window.VESOPA_V2_HELP = { ABOUT, SETTINGS_TILES, tourSteps, startTour: (v) => startTour(v, true), endTour, sliders, fitButtonWords };

  // ---- Screen Programming on a tablet or phone (owner, 2026-12-15: "create
  // another Screen Programming page, so that we can access with the iPad and
  // Android") -----------------------------------------------------------------
  //
  // The same editor, in the page (screens.js no longer sends a touch screen to
  // a window of its own), arranged for a finger:
  //   - the grid comes first; what every till opens with and the page highlight
  //     follow it (v2.css, by order);
  //   - the help speaks of taps and drags, not Ctrl and Shift;
  //   - tapping a key slides its settings up from the bottom, with Done; the
  //     key stays in view above them.
  var spTouch = () => !!(window.matchMedia && window.matchMedia('(pointer: coarse)').matches);
  var SP_TOUCH_HINT = 'Tap a key to change it: its settings slide up from the bottom. '
    + 'To move a key, tap it, then drag it. Drag the handle in its corner to make it bigger or smaller. '
    + 'Double-tap a key to search for what it should be. Drag across empty cells to choose several at once.';
  function screensForTouch() {
    const section = $('view-screens');
    if (!section || !narrow()) { document.body.classList.remove('v2-sp-sheet'); return; }
    section.classList.add('v2-sp-touch');
    const hint = $('sp-hint');
    if (hint && spTouch() && !hint.dataset.v2Touch) { hint.dataset.v2Touch = '1'; hint.textContent = SP_TOUCH_HINT; }
    const selHint = $('sp-sel-hint');
    if (selHint && spTouch() && /on the left/.test(selHint.textContent)) selHint.textContent = 'Tap a key above to change what it does.';
    const ins = $('sp-inspector');
    const card = ins && ins.closest('.card');
    if (!ins || !card || card.dataset.v2Sheet) return;
    card.dataset.v2Sheet = '1';
    card.classList.add('v2-sp-selcard');
    const done = el('button', { type: 'button', class: 'btn primary small v2-sp-done', text: 'Done' });
    done.addEventListener('click', () => {
      const grid = $('sp-grid');
      if (grid) grid.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
      document.body.classList.remove('v2-sp-sheet');
    });
    card.prepend(el('div', { class: 'v2-sp-grab', 'aria-hidden': 'true' }), done);
    const paint = () => {
      const open = current === 'screens' && narrow() && !ins.hidden;
      const was = document.body.classList.contains('v2-sp-sheet');
      document.body.classList.toggle('v2-sp-sheet', open);
      if (open && !was) {
        // The key being changed stays in sight, above the sheet.
        const cell = document.querySelector('#sp-grid .selected');
        if (cell && cell.scrollIntoView) setTimeout(() => cell.scrollIntoView({ block: 'start', behavior: 'smooth' }), 60);
      }
    };
    new MutationObserver(paint).observe(ins, { attributes: true, attributeFilter: ['hidden'] });
    paint();
  }
  if (document.addEventListener) {
    document.addEventListener('vesopa:shown', (e) => {
      if (e.detail.view === 'screens') { screensForTouch(); setTimeout(screensForTouch, 800); }
      else document.body.classList.remove('v2-sp-sheet');
    });
  }

  // For the tests.
  window.VESOPA_V2 = { GROUPS, TABS, QUICK_JOBS, BAR, unplaced, visible };
})();
