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
  };

  // Every one of the classic menu's pages, in ten areas. test/backoffice-v2.test.js
  // checks that each data-view in index.html is here exactly once.
  const GROUPS = [
    { key: 'home', name: 'Home', short: 'Home', icon: 'home', sections: [
      { views: ['dashboard', 'vesopa_ai', 'activity_log'] }] },
    { key: 'reports', name: 'Sales & Reports', short: 'Reports', icon: 'chart', sections: [
      { views: ['run_report', 'report', 'sales_explorer', 'till_report', 'bill_report', 'report_schedules'] }] },
    { key: 'menu', name: 'Menu & Products', short: 'Menu', icon: 'tag', sections: [
      { views: ['products', 'program_departments', 'program_groups', 'modifiers', 'mix_match', 'price_levels', 'import'] }] },
    { key: 'till', name: 'Till Setup', short: 'Till', icon: 'till', sections: [
      { views: ['screens', 'idle', 'receipt_designer', 'tables'] },
      { label: 'Keys and lists', views: ['finalise_keys', 'tax', 'error_reasons', 'printer_categories'] }] },
    { key: 'stock', name: 'Stock', short: 'Stock', icon: 'box', sections: [
      { views: ['stock', 'stock_orders'] },
      { label: 'Record', views: ['stock_wastage', 'stock_adjustments', 'stock_takes', 'stock_spot_checks'] },
      { label: 'Set up', views: ['stock_recipes', 'stock_suppliers', 'stock_pack_sizes'] }] },
    { key: 'guests', name: 'Customers & Loyalty', short: 'Guests', icon: 'heart', sections: [
      { views: ['customers'] },
      { label: 'Offers', views: ['promotions', 'vouchers', 'gift_cards', 'deposits', 'rules'] },
      { label: 'Loyalty', views: ['loyalty_schemes', 'loyalty', 'loyalty_app', 'wallet', 'cards'] },
      { label: 'Memberships', views: ['memberships', 'events', 'gym'] }] },
    { key: 'payments', name: 'Payments', short: 'Pay', icon: 'card', sections: [
      { views: ['card_payments', 'tender', 'features'] }] },
    { key: 'devices', name: 'Devices & Apps', short: 'Devices', icon: 'chip', sections: [
      { views: ['devices', 'kitchen', 'virtual_printers'] },
      { label: 'Apps', views: ['tap', 'express'] },
      { label: 'Online & QR', views: ['dinein', 'dinein_menu', 'dinein_qr', 'dinein_orders'] }] },
    { key: 'team', name: 'Team', short: 'Team', icon: 'team', sections: [
      { views: ['staff', 'permission_groups', 'timesheets', 'staff_drinks'] },
      { label: 'Back office logins', views: ['users', 'user_roles'] }] },
    { key: 'settings', name: 'Settings & Admin', short: 'Settings', icon: 'gear', sections: [
      { views: ['modules'] },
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
      el('div', { class: 'v2-mark', 'aria-hidden': 'true', text: 'V' }));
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
    const classic = el('a', { class: 'v2-classic-card', href: '/', id: 'v2-to-classic' },
      el('b', { text: 'New back office' }),
      el('span', { text: 'Same pages and settings, tidier menu. Click to go back to the classic one.' }));
    panel.append(classic);
    if (foot) panel.append(foot);
    app.insertBefore(panel, rail);
    app.insertBefore(v2rail, panel);

    const main = app.querySelector('main');
    const bar = el('header', { id: 'v2-bar', class: 'v2-bar' },
      el('div', { id: 'v2-crumb', class: 'v2-crumb' }),
      el('button', { type: 'button', id: 'v2-find-open', class: 'v2-find-open', 'aria-haspopup': 'dialog' },
        svg('M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14z M20 20l-3.5-3.5', 18),
        el('span', { text: 'Find anything: a page or a setting' }),
        el('kbd', { text: 'Ctrl K' })),
      el('div', { class: 'v2-bar-end' },
        el('a', { href: '/', class: 'v2-btn ghost', id: 'v2-classic' , text: 'Classic back office' }),
        el('button', { type: 'button', class: 'v2-btn lime', id: 'v2-feedback-open', text: 'Feedback' })));
    main.prepend(bar);

    for (const g of GROUPS) {
      const b = el('button', { type: 'button', class: 'v2-area', 'data-area': g.key, 'aria-label': g.name, title: g.name },
        svg(ICONS[g.icon]), el('span', { text: g.short }));
      b.addEventListener('click', () => {
        openGroup = g.key;
        drawPanel();
        document.body.classList.add('v2-panel-open');
        // Straight to the area's first page when it is not already open.
        const first = g.sections.flatMap((s) => s.views).find(visible);
        if (first && groupOf(current) !== g && typeof show === 'function') show(first, { userInitiated: true });
      });
      v2rail.append(b);
    }

    $('v2-classic').addEventListener('click', toClassic);
    classic.addEventListener('click', toClassic);
    $('v2-find-open').addEventListener('click', openFind);
    $('v2-feedback-open').addEventListener('click', () => openFeedback('button'));
    document.addEventListener('keydown', (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); openFind(); }
      if (e.key === 'Escape') {
        closeFind();
        document.body.classList.remove('v2-panel-open');
        const fb = $('v2-fb');
        if (fb) fb.querySelector('.v2-fb-close').click();
      }
    });
    panel.addEventListener('click', (e) => {
      if (e.target.closest('[data-view]')) document.body.classList.remove('v2-panel-open');
    });
    document.addEventListener('click', (e) => {
      if (document.body.classList.contains('v2-panel-open') && !e.target.closest('#v2-panel, #v2-rail')) {
        document.body.classList.remove('v2-panel-open');
      }
    });
  }

  function toClassic(e) {
    e.preventDefault();
    try { localStorage.setItem('vesopa.shell', 'classic'); } catch { /* private mode */ }
    location.href = location.pathname.replace(/^\/v2(?=\/|$)/, '') || '/';
  }

  /** Pages nobody placed in GROUPS: shown rather than lost. */
  function unplaced() {
    const placed = new Set(GROUPS.flatMap((g) => g.sections.flatMap((s) => s.views)));
    return [...document.querySelectorAll('#rail .nav[data-view]')]
      .map((b) => b.dataset.view)
      .filter((v) => !placed.has(v));
  }

  function drawPanel() {
    const g = GROUPS.find((x) => x.key === openGroup) || GROUPS[0];
    $('v2-panel-head').textContent = g.name;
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
    document.querySelectorAll('.v2-area').forEach((b) => {
      const area = GROUPS.find((x) => x.key === b.dataset.area);
      b.hidden = !area.sections.some((s) => s.views.some(visible)) && !(area.key === 'settings' && unplaced().some(visible));
      b.classList.toggle('active', b.dataset.area === openGroup);
      b.setAttribute('aria-current', b.dataset.area === groupOf(current)?.key ? 'page' : 'false');
    });
  }

  function drawCrumb() {
    const g = groupOf(current);
    const crumb = $('v2-crumb');
    crumb.replaceChildren(
      el('span', { text: g ? g.name : 'More' }),
      el('span', { class: 'v2-sep', 'aria-hidden': 'true', text: '›' }),
      el('b', { text: pageName(current) }));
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
      b.addEventListener('click', () => pick(i));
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
    aiBar();
    if (lastSummary) setupCard(lastSummary);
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
    const hint = el('button', { type: 'button', class: 'v2-ai-hint', id: 'v2-ai-hint' },
      el('span', { class: 'v2-spark', 'aria-hidden': 'true', text: '✦' }), el('span', { id: 'v2-ai-hint-text', text: SUGGEST[0] }));
    const input = el('input', { type: 'text', id: 'v2-ai-input', maxlength: '500', autocomplete: 'off',
      placeholder: 'Ask Vesopa AI anything', 'aria-label': 'Ask Vesopa AI' });
    const form = el('form', { id: 'v2-ai', class: 'v2-ai', role: 'search' },
      hint,
      el('div', { class: 'v2-ai-field' },
        el('span', { class: 'v2-ai-plus', 'aria-hidden': 'true', text: '+' }),
        input,
        el('button', { type: 'submit', class: 'v2-ai-go', 'aria-label': 'Ask' }, svg('M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z', 20))));
    hint.addEventListener('click', () => ask($('v2-ai-hint-text').textContent));
    form.addEventListener('submit', (e) => { e.preventDefault(); ask(input.value); });
    slot.replaceChildren(form);
    let i = 0;
    clearInterval(suggestTimer);
    const still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (!still) {
      suggestTimer = setInterval(() => {
        const t = $('v2-ai-hint-text');
        if (!t || current !== 'dashboard') return;
        i = (i + 1) % SUGGEST.length;
        t.classList.add('v2-fade');
        setTimeout(() => { t.textContent = SUGGEST[i]; t.classList.remove('v2-fade'); }, 220);
      }, 6000);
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
  function openFind() {
    if ($('v2-find')) return $('v2-find-input').focus();
    findFrom = document.activeElement;
    const all = index();
    const list = el('div', { class: 'v2-find-list', role: 'listbox', id: 'v2-find-list' });
    const input = el('input', { id: 'v2-find-input', type: 'search', placeholder: 'Find a page or a setting', autocomplete: 'off', 'aria-label': 'Find anything', 'aria-controls': 'v2-find-list' });
    const box = el('div', { id: 'v2-find', class: 'v2-find', role: 'dialog', 'aria-modal': 'true', 'aria-label': 'Find anything' },
      el('div', { class: 'v2-find-card' }, input, list));
    let hits = [];
    let at = 0;
    const draw = () => {
      const q = input.value.trim().toLowerCase();
      const words = q.split(/\s+/).filter(Boolean);
      hits = (words.length ? all.filter((x) => words.every((w) => x.text.includes(w))) : all.filter((x) => !x.card)).slice(0, 40);
      at = Math.min(at, Math.max(0, hits.length - 1));
      list.replaceChildren(...hits.map((h, i) => {
        const b = el('button', { type: 'button', role: 'option', class: 'v2-find-item', 'aria-selected': String(i === at) },
          el('b', { text: h.title }), el('span', { text: h.where }));
        b.addEventListener('click', () => go(h));
        return b;
      }));
      if (!hits.length) list.append(el('p', { class: 'v2-empty', text: 'Nothing found.' }));
    };
    const go = (h) => {
      closeFind();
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
      if (e.key === 'ArrowDown') { at = Math.min(at + 1, hits.length - 1); draw(); e.preventDefault(); }
      if (e.key === 'ArrowUp') { at = Math.max(at - 1, 0); draw(); e.preventDefault(); }
      if (e.key === 'Enter' && hits[at]) go(hits[at]);
    });
    box.addEventListener('click', (e) => { if (e.target === box) closeFind(); });
    document.body.append(box);
    draw();
    input.focus();
  }

  function closeFind() {
    const f = $('v2-find');
    if (!f) return;
    f.remove();
    if (findFrom && document.contains(findFrom)) findFrom.focus();
    findFrom = null;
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
    const done = () => {
      box.remove();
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
    document.body.append(box);
    stars.querySelector('button').focus();
  }

  /** Asked once, after the page has been used: never twice in a visit, never twice in a fortnight for one page. */
  const signedIn = () => typeof token !== 'undefined' && !!token && $('app') && !$('app').hidden;

  function maybeAsk(trigger) {
    if (!signedIn() || askedThisVisit() || askedRecently(current) || $('v2-fb') || $('v2-find')) return;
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
    current = view;
    if (!$('v2-rail')) build();
    const g = groupOf(view);
    openGroup = g ? g.key : 'settings';
    drawPanel();
    drawCrumb();
    tabify(view);
    if (view === 'dashboard') { buildHome(); quickJobs(); }
    clearTimeout(timer);
    timer = setTimeout(() => { if (current === view) maybeAsk('time'); }, 2 * 60 * 1000);
  }

  document.addEventListener('vesopa:shown', (e) => onShown(e.detail.view));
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

  // For the tests.
  window.VESOPA_V2 = { GROUPS, TABS, QUICK_JOBS, unplaced, visible };
})();
