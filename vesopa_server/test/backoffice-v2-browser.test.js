/**
 * The new back office at /v2/, in a browser (2026-12-09).
 *
 * Headless Chrome against a stub API; SKIPPED when there is no Chromium.
 * With SHOT=<folder> it saves a picture of each area.
 *
 *   - the new menu replaces the old one, and every page it lists opens at its
 *     /v2/ address (nothing removed);
 *   - a role sees the same pages in both menus;
 *   - Till & Printers is shown a tab at a time, every card still there;
 *   - Find anything opens a page, or the tab holding a setting;
 *   - feedback: the button, and the question after a save, reach the server;
 *   - Classic and Try the new back office move between the two, same page.
 */
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');

const WebSocket = require('ws');
const { launch, sleep } = require('./lib/chrome');
const { toV2 } = require('../src/v2_shell');
const { receiptPdf } = require('../src/receipt_pdf');

const PUBLIC = path.join(__dirname, '..', 'public');
const STAFF_ROLE = ['dashboard.view', 'catalogue.products', 'people.customers'];

function startStub() {
  const state = { feedback: [], role: null };
  const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.png': 'image/png' };
  const index = () => fs.readFileSync(path.join(PUBLIC, 'index.html'), 'utf8');
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const send = (code, body) => {
      res.writeHead(code, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    if (url.pathname === '/e2e-boot') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      return res.end(
        '<!doctype html><meta charset="utf-8"><script>' +
          "localStorage.clear(); sessionStorage.clear();" +
          "localStorage.setItem('vesopa_token', 'stub-token');" +
          "localStorage.setItem('vesopa_user', JSON.stringify({" +
          "id: 1, name: 'Store Manager', role: 'office', officeId: 9," +
          "officeName: 'The Vesopa Kitchen', email: 'manager@vesopa.co.uk'," +
          "officeEmail: 'manager@vesopa.co.uk'}));" +
          `location.replace(${JSON.stringify(url.searchParams.get('to') || '/v2/')});` +
          '</script>'
      );
    }
    if (url.pathname.startsWith('/api/')) {
      let body = '';
      req.on('data', (c) => (body += c));
      return req.on('end', () => {
        const json = body ? JSON.parse(body) : {};
        if (url.pathname === '/api/me/access') {
          return send(200, state.role ? { unrestricted: false, role: 'Staff', permissions: state.role } : { unrestricted: true });
        }
        if (url.pathname === '/api/feedback' && req.method === 'POST') { state.feedback.push(json); return send(201, { ok: true }); }
        if (url.pathname === '/api/live') return send(200, { recent: [] });
        if (url.pathname.startsWith('/api/receipts/r1')) {
          const r = {
            order: { id: 'r1aaaaaa-0000', closed_at: '2026-12-10T11:59:00Z', table_number: 1, total_minor: 450, subtotal_minor: 450, tax_minor: 75, clerk_name: 'Muzahid Islam' },
            lines: [{ name: 'Garlic Bread', quantity: 1, unit_price_minor: 450, tax_percentage: 20 }],
            payments: [{ method: 'card', amount_minor: 450 }],
            status: { status: 'refunded', refunded_minor: 450, refunds: [{ at: '2026-12-10T12:02:00Z', amount_minor: 450, staff_name: 'Muzahid Islam', reason: 'Item returned' }], methods: ['card'] },
          };
          if (!url.pathname.endsWith('/pdf')) return send(200, r);
          return receiptPdf(r, 'The Vesopa Kitchen', { reprint: true }).then((pdf) => { res.writeHead(200, { 'Content-Type': 'application/pdf' }); res.end(pdf); });
        }
        if (url.pathname === '/api/modules') return send(200, ['gym_door', 'memberships', 'events'].map((key) => ({ key, allowed: true })));
        return send(200, req.method === 'GET' ? {} : { ok: true });
      });
    }
    if (url.pathname === '/' || url.pathname === '/v2' || url.pathname.startsWith('/v2/') || !path.extname(url.pathname)) {
      const html = /^\/v2(\/|$)/.test(url.pathname) ? toV2(index()) : index();
      res.writeHead(200, { 'Content-Type': types['.html'] });
      return res.end(html);
    }
    const file = path.join(PUBLIC, url.pathname);
    if (!file.startsWith(PUBLIC) || !fs.existsSync(file)) { res.writeHead(404); return res.end('not found'); }
    res.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream' });
    return res.end(fs.readFileSync(file));
  });
  const wss = new WebSocket.Server({ server, path: '/ws' });
  wss.on('connection', (s) => s.on('message', () => {}));
  return new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve({ server, wss, state })));
}

async function main() {
  console.log('Back office v2 (/v2/), in a browser\n');
  const { server, wss, state } = await startStub();
  const port = server.address().port;
  const base = `http://127.0.0.1:${port}`;
  const b = await launch(`${base}/e2e-boot?to=/v2/`, { width: 1440, height: 900 });
  if (!b) {
    console.log('  -- skipped: no Chrome or Edge on this machine');
    wss.close();
    server.close();
    return;
  }
  const { cdp } = b;
  let passed = 0;
  const check = async (name, fn) => {
    try {
      await fn();
      passed++;
      console.log(`  ok  ${name}`);
    } catch (e) {
      console.log(`FAIL  ${name}\n      ${e.message}`);
      process.exitCode = 1;
    }
  };
  const shot = async (name) => {
    if (!process.env.SHOT) return;
    fs.mkdirSync(process.env.SHOT, { recursive: true });
    await sleep(350);
    const s = await cdp.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(path.join(process.env.SHOT, `${name}.png`), Buffer.from(s.data, 'base64'));
  };
  const go = async (to) => {
    await cdp.send('Page.navigate', { url: `${base}/e2e-boot?to=${encodeURIComponent(to)}` });
    await cdp.until(`return location.pathname === ${JSON.stringify(to)} && !!document.getElementById('v2-rail') && !document.getElementById('app').hidden;`, { tries: 100, every: 150 });
  };

  try {
    const ready = await cdp.until(`return !!document.getElementById('v2-rail') && !document.getElementById('app').hidden;`, { tries: 100, every: 200 });
    assert.ok(ready, `the new back office never drew${cdp.thrown.length ? ` — ${cdp.thrown.join(' ; ')}` : ''}`);

    await check('the new menu replaces the old one: ten areas, the classic menu hidden', async () => {
      assert.strictEqual(await cdp.eval(`return getComputedStyle(document.getElementById('rail')).display;`), 'none');
      const areas = await cdp.eval(`return [...document.querySelectorAll('.v2-area')].filter((b) => !b.hidden).map((b) => b.getAttribute('aria-label'));`);
      assert.deepStrictEqual(areas.slice(0, 9), ['Home', 'Sales & Reports', 'Menu & Products', 'Till Setup', 'Stock', 'Customers & Loyalty', 'Payments', 'Devices & Apps', 'Team']);
      assert.strictEqual(await cdp.eval(`return document.querySelector('#v2-crumb b').textContent;`), 'Dashboard');
      assert.ok(await cdp.eval(`return !!document.querySelector('#v2-quick .v2-job[data-view="products"]');`), 'quick jobs');
      assert.ok(await cdp.eval(`return !!document.querySelector('#v2-panel #site-switch') && !!document.querySelector('#v2-panel #logout');`), 'site switch and sign out moved over');
    });
    await shot('home');

    await check('Home: a greeting, the Vesopa AI bar, and only three cards on a first visit', async () => {
      await cdp.until(`return !!document.getElementById('v2-greet') && !document.getElementById('view-dashboard').classList.contains('is-loading');`);
      assert.ok(/^Good (morning|afternoon|evening), Store$/.test(await cdp.eval(`return document.getElementById('v2-greet').textContent;`)));
      assert.ok(await cdp.eval(`return !!document.querySelector('#v2-ai input#v2-ai-input');`), 'the AI bar');
      const cards = await cdp.eval(`return [...document.querySelectorAll('#dash-widgets .dash-widget')].filter((w) => !w.hidden).map((w) => w.dataset.widget);`);
      assert.deepStrictEqual(cards, ['today', 'attention', 'products']);
      assert.ok(await cdp.eval(`return !!document.getElementById('v2-add-cards');`), '+ Add cards');
      assert.strictEqual(await cdp.eval(`return getComputedStyle(document.querySelector('#view-dashboard > .page-head')).display;`), 'none');
      assert.strictEqual(await cdp.eval(`return getComputedStyle(document.body).fontFamily.split(',')[0].replace(/["']/g, '');`), 'Inter');
    });

    await check('an area opens its first page at its /v2/ address', async () => {
      await cdp.clickOn('.v2-area[data-area="menu"]');
      await cdp.until(`return location.pathname === '/v2/products' && !document.getElementById('view-products').hidden;`);
      assert.strictEqual(await cdp.eval(`return document.querySelector('.v2-page.active').dataset.view;`), 'products');
    });
    await shot('menu-products');

    await check('every page in the new menu opens, at /v2/ (nothing removed)', async () => {
      const views = await cdp.eval(`return [...document.querySelectorAll('#rail .nav[data-view]')].filter((b) => !b.hidden && !b.closest('[hidden]')).map((b) => b.dataset.view);`);
      assert.ok(views.length >= 60, `only ${views.length} pages visible`);
      const bad = [];
      for (const v of views) {
        const okd = await cdp.eval(`show(${JSON.stringify(v)}); return !document.getElementById('view-' + ${JSON.stringify(v)}).hidden && location.pathname.startsWith('/v2/') && document.querySelector('.v2-page.active')?.dataset.view === ${JSON.stringify(v)};`);
        if (!okd) bad.push(v);
      }
      assert.deepStrictEqual(bad, []);
    });

    await check('Till & Printers: a tab at a time, every card still on the page', async () => {
      await go('/v2/idle-screen');
      await cdp.until(`return document.querySelectorAll('#view-idle .v2-tab').length > 0;`);
      const tabs = await cdp.eval(`return [...document.querySelectorAll('#view-idle .v2-tab')].map((t) => t.textContent);`);
      assert.deepStrictEqual(tabs, ['Look', 'Sign off', 'Printing', 'Customer screen', 'Buttons & bill', 'Cash', 'Notifications']);
      assert.strictEqual(await cdp.eval(`return document.querySelectorAll('#view-idle .rd-card').length;`), 12);
      await cdp.clickOn('#view-idle .v2-tab:nth-child(3)');
      const shown = await cdp.eval(`return [...document.querySelectorAll('#view-idle .rd-card')].filter((c) => getComputedStyle(c).display !== 'none').map((c) => c.querySelector('h3').textContent.trim());`);
      assert.deepStrictEqual(shown, ['Receipt printing', 'Printer names']);
    });
    await shot('till-printers-tabs');

    await check('Find anything (Ctrl+K) takes you to the tab holding a setting', async () => {
      await go('/v2/');
      await cdp.key('k', 'KeyK', 75);
      await cdp.eval(`document.dispatchEvent(new KeyboardEvent('keydown', { key: 'k', ctrlKey: true })); return true;`);
      await cdp.until(`return !!document.getElementById('v2-find-input');`);
      await cdp.eval(`const i = document.getElementById('v2-find-input'); i.value = 'cash declaration'; i.dispatchEvent(new Event('input')); return true;`);
      await shot('find-anything');
      await cdp.clickOn('.v2-find-item');
      await cdp.until(`return location.pathname === '/v2/idle-screen';`);
      const onCash = await cdp.until(`return document.querySelector('#view-idle .v2-tab[aria-selected="true"]')?.textContent === 'Cash';`, { tries: 30, every: 100 });
      assert.ok(onCash, 'the Cash tab was not opened');
    });

    await check('the Feedback button sends a rating and a comment with the page', async () => {
      state.feedback.length = 0;
      await cdp.clickOn('#v2-feedback-open');
      await cdp.clickOn('#v2-fb .v2-fb-stars button:nth-child(4)');
      await cdp.eval(`document.querySelector('#v2-fb textarea').value = 'Much easier to find things'; return true;`);
      await shot('feedback');
      await cdp.clickOn('#v2-fb .v2-btn.ink');
      await cdp.until(`return document.querySelector('#v2-fb') === null || /Thank you/.test(document.getElementById('v2-fb').textContent);`);
      await sleep(200);
      assert.strictEqual(state.feedback.length, 1);
      assert.deepStrictEqual(
        { view: state.feedback[0].view, rating: state.feedback[0].rating, comment: state.feedback[0].comment, trigger: state.feedback[0].trigger },
        { view: 'idle', rating: 4, comment: 'Much easier to find things', trigger: 'button' });
    });

    await check('after a save, it asks once about that page', async () => {
      await go('/v2/promotions');
      await cdp.eval(`api('/promotions', { method: 'POST', body: '{}' }); return true;`);
      const asked = await cdp.until(`return !!document.getElementById('v2-fb') && /Promotions/.test(document.getElementById('v2-fb').textContent);`, { tries: 40, every: 150 });
      assert.ok(asked, 'no question after the save');
      await cdp.clickOn('#v2-fb .v2-fb-close');
      await cdp.eval(`api('/promotions', { method: 'POST', body: '{}' }); return true;`);
      await sleep(2000);
      assert.strictEqual(await cdp.eval(`return !!document.getElementById('v2-fb');`), false, 'asked twice in one visit');
    });

    await check('a role sees the same pages in both menus', async () => {
      state.role = STAFF_ROLE;
      await go('/v2/');
      const pages = await cdp.eval(`
        const seen = [];
        for (const a of document.querySelectorAll('.v2-area')) { if (a.hidden) continue; a.click(); seen.push(...[...document.querySelectorAll('#v2-pages .v2-page')].map((p) => p.dataset.view)); }
        return seen.sort();`);
      const classic = await cdp.eval(`return [...document.querySelectorAll('#rail .nav[data-view]')].filter((b) => !b.hidden && !b.closest('[hidden]')).map((b) => b.dataset.view).sort();`);
      assert.deepStrictEqual(pages, classic);
      assert.ok(!pages.includes('staff') && pages.includes('products'), pages.join(','));
      assert.ok(!pages.includes('tap') && !pages.includes('virtual_printers'), 'pages the server would refuse are not offered');
      const jobs = await cdp.eval(`return [...document.querySelectorAll('#v2-quick .v2-job')].map((j) => j.dataset.view);`);
      assert.ok(!jobs.includes('products') && !jobs.includes('promotions'), `quick jobs it cannot do: ${jobs}`);
      state.role = null;
    });

    await check('Classic back office opens the same page in the classic one, and stays there', async () => {
      await go('/v2/products');
      await cdp.clickOn('#v2-classic');
      await cdp.until(`return location.pathname === '/products' && !document.getElementById('app').hidden;`, { tries: 100, every: 150 });
      assert.strictEqual(await cdp.eval(`return document.documentElement.dataset.shell || '';`), '');
      assert.strictEqual(await cdp.eval(`return localStorage.getItem('vesopa.shell');`), 'classic');
      assert.strictEqual(await cdp.eval(`return getComputedStyle(document.getElementById('try-v2')).display !== 'none';`), true);
    });
    await shot('classic-with-try');

    await check('Try the new back office opens the same page at /v2/, and is remembered', async () => {
      await cdp.clickOn('#try-v2');
      await cdp.until(`return location.pathname === '/v2/products' && !!document.getElementById('v2-rail');`, { tries: 100, every: 150 });
      await cdp.send('Page.navigate', { url: `${base}/stock` });
      await cdp.until(`return location.pathname === '/v2/stock';`, { tries: 100, every: 150 });
    });

    await check('Night: the new back office follows the Day / Night switch', async () => {
      await go('/v2/');
      await cdp.eval(`document.documentElement.dataset.theme = 'dark'; return true;`);
      const night = await cdp.until(`return getComputedStyle(document.body).backgroundColor === 'rgb(11, 14, 10)';`, { tries: 30, every: 100 });
      assert.ok(night, 'the page did not turn to Night');
    });
    await go('/v2/idle-screen');
    await cdp.eval(`document.documentElement.dataset.theme = 'dark'; return true;`);
    await shot('till-printers-night');

    // Found in the independent review (2026-12-09).
    await check('a laptop (1366 wide): no sideways scroll, and the top bar stays when the page scrolls', async () => {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1366, height: 768, deviceScaleFactor: 1, mobile: false });
      await go('/v2/idle-screen');
      await cdp.eval(`document.documentElement.dataset.theme = 'light'; return true;`);
      assert.ok(await cdp.eval(`return document.documentElement.scrollWidth <= window.innerWidth;`), 'the page scrolls sideways');
      await cdp.eval(`window.scrollTo(0, 600); return true;`);
      await sleep(200);
      const top = await cdp.eval(`return Math.round(document.getElementById('v2-bar').getBoundingClientRect().top);`);
      assert.strictEqual(top, 0, `the bar scrolled away (top ${top})`);
    });

    await check('a phone (390 wide): the old top bar is gone, Find and Feedback can be pressed', async () => {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 2, mobile: true });
      await go('/v2/');
      assert.strictEqual(await cdp.eval(`return getComputedStyle(document.querySelector('.topbar')).display;`), 'none');
      for (const id of ['v2-find-open', 'v2-feedback-open']) {
        const hit = await cdp.eval(`const r = document.getElementById('${id}').getBoundingClientRect();
          const el = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
          return !!el && !!el.closest('#${id}');`);
        assert.ok(hit, `${id} is covered`);
      }
      await shot('phone-home');
      await cdp.send('Emulation.clearDeviceMetricsOverride');
    });

    await check('a phone: four areas and More, no sideways scroll, the page scrolls inside main', async () => {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 2, mobile: true });
      await go('/v2/');
      const bar = await cdp.eval(`return [...document.querySelectorAll('.v2-area')].filter((b) => getComputedStyle(b).display !== 'none').map((b) => b.dataset.area);`);
      assert.deepStrictEqual(bar, ['home', 'reports', 'menu', 'stock', 'more']);
      const rail = await cdp.eval(`const r = document.getElementById('v2-rail'); return [r.scrollWidth - r.clientWidth, document.documentElement.scrollWidth - innerWidth];`);
      assert.deepStrictEqual(rail, [0, 0]);
      await cdp.eval(`document.querySelector('main').scrollTop = 200; return true;`);
      await sleep(100);
      assert.strictEqual(await cdp.eval(`return document.scrollingElement.scrollTop;`), 0, 'the document scrolled, so Chrome bars would move');
      await cdp.send('Emulation.clearDeviceMetricsOverride');
    });

    await check('a phone: tabs switch at once, keep their place, and the sheet slides over a dimmed page', async () => {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 2, mobile: true });
      await go('/v2/');
      await cdp.until(`return !document.getElementById('view-dashboard').classList.contains('is-loading');`);
      await cdp.eval(`window.__same = 1; const pad = document.createElement('div'); pad.style.height = '2000px'; document.getElementById('view-dashboard').append(pad); document.querySelector('main').scrollTop = 150; return true;`);
      // Settled: the page has seen its own scroll before the tab changes.
      await cdp.until(`return document.querySelector('main').scrollTop === 150;`, { tries: 40, every: 50 });
      await sleep(250);
      await cdp.clickOn('.v2-area[data-area="menu"]');
      await cdp.until(`return location.pathname === '/v2/products';`);
      await cdp.clickOn('.v2-area[data-area="home"]');
      await cdp.until(`return !document.getElementById('view-dashboard').hidden;`);
      await cdp.until(`return Math.abs(document.querySelector('main').scrollTop - 150) < 4;`, { tries: 40, every: 50 });
      const back = await cdp.eval(`return { same: window.__same, loading: document.getElementById('view-dashboard').classList.contains('is-loading'), top: document.querySelector('main').scrollTop };`);
      assert.strictEqual(back.same, 1, 'the page reloaded');
      assert.strictEqual(back.loading, false, 'a page seen before waited under a placeholder');
      assert.ok(Math.abs(back.top - 150) < 4, `scroll came back as ${back.top}`);
      await cdp.clickOn('.v2-area[data-area="home"]');
      await sleep(350);
      const sheet = await cdp.eval(`const p = getComputedStyle(document.getElementById('v2-panel')); return { open: document.body.classList.contains('v2-panel-open'), bg: p.backgroundColor, moves: p.transitionProperty, dim: getComputedStyle(document.getElementById('v2-scrim')).opacity };`);
      assert.ok(sheet.open && sheet.bg === 'rgb(255, 255, 255)' && /transform/.test(sheet.moves) && Number(sheet.dim) > 0.9, JSON.stringify(sheet));
      await cdp.clickOn('#v2-scrim');
      await sleep(350);
      assert.strictEqual(await cdp.eval(`return document.body.classList.contains('v2-panel-open');`), false);
      await cdp.clickOn('.v2-more');
      await sleep(350);
      const tiles = await cdp.eval(`return [...document.querySelectorAll('#v2-panel .v2-tile')].map((t) => t.dataset.moreArea);`);
      assert.deepStrictEqual(tiles, ['till', 'guests', 'payments', 'devices', 'team', 'settings']);
      assert.ok(await cdp.eval(`return getComputedStyle(document.querySelector('#v2-panel .rail-foot')).display !== 'none';`), 'More has the account');
      await cdp.eval(`document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); return true;`);
      await shot('phone-more');
      await cdp.send('Emulation.clearDeviceMetricsOverride');
    });

    await check('a phone: a receipt opens full screen as the till receipt, drawn in the page', async () => {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 412, height: 915, deviceScaleFactor: 2, mobile: true });
      await go('/v2/sales-explorer');
      await cdp.eval(`showReceipt('r1'); return true;`);
      const drawn = await cdp.until(`const c = document.querySelector('#receipt-paper canvas'); return !!c && c.width > 300;`, { tries: 100, every: 150 });
      assert.ok(drawn, 'the receipt PDF was not drawn');
      const fit = await cdp.eval(`const m = document.querySelector('.receipt-modal').getBoundingClientRect();
        const btns = [...document.querySelectorAll('.receipt-actions .btn:not(#receipt-close)')].map((b) => { const r = b.getBoundingClientRect(); const el = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); return r.left >= 0 && r.right <= innerWidth && r.bottom <= innerHeight && !!el && el.closest('.btn') === b; });
        const foot = document.elementFromPoint(innerWidth / 2, innerHeight - 4);
        return { left: m.left, right: m.right, top: m.top, bottom: m.bottom, w: innerWidth, h: innerHeight, btns, over: getComputedStyle(document.querySelector('.modal-back')).zIndex, foot: !!foot && !!foot.closest('.receipt-modal'), x: !!document.getElementById('receipt-x') && document.getElementById('receipt-x').getBoundingClientRect().top < 80 };`);
      assert.ok(fit.left >= 0 && fit.right <= fit.w, JSON.stringify(fit));
      // Close is the × at the top on a phone (owner, 2026-12-11: iOS-style action row).
      assert.deepStrictEqual(fit.btns, [true, true, true], 'Print, Download and Open in reach');
      assert.ok(Number(fit.over) > 60, 'the receipt sits above the bar');
      assert.ok(fit.top === 0 && Math.round(fit.bottom) === fit.h && fit.foot, `the receipt is full screen, nothing over it: ${JSON.stringify(fit)}`);
      assert.ok(fit.x, 'a close button at the top');
      await shot('phone-receipt');
      await cdp.eval(`document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); return true;`);
      assert.strictEqual(await cdp.eval(`return document.getElementById('modal-root').innerHTML.trim();`), '');
      await cdp.send('Emulation.clearDeviceMetricsOverride');
    });

    await check('signing in, or a sign-in page call, never brings up the question', async () => {
      await go('/v2/');
      await sleep(2200);
      const before = await cdp.eval(`const f = document.getElementById('v2-fb'); return f ? f.textContent : '';`);
      const posts = await cdp.eval(`return performance.getEntriesByType('resource').filter((e) => e.initiatorType === 'fetch').map((e) => new URL(e.name).pathname).join(' ');`);
      assert.strictEqual(before, '', `asked on its own after opening: ${posts}`);
      await cdp.eval(`window.__w = []; const f0 = window.fetch; window.fetch = (i, o) => { const m = (o && o.method) || 'GET'; if (m !== 'GET') window.__w.push(m + ' ' + (typeof i === 'string' ? i : i.url)); return f0(i, o); }; return true;`);
      await cdp.eval(`sessionStorage.clear(); localStorage.removeItem('vesopa.v2.fb.dashboard');
        fetch('/api/login', { method: 'POST', body: '{}' }); fetch('/api/password/forgot', { method: 'POST', body: '{}' }); return true;`);
      await sleep(2200);
      const after = await cdp.eval(`const f = document.getElementById('v2-fb'); return f ? f.textContent + ' | writes: ' + window.__w.join(', ') : '';`);
      assert.strictEqual(after, '');
    });

    await check('Find leaves out settings inside the hidden panels of a page', async () => {
      await cdp.eval(`document.dispatchEvent(new KeyboardEvent('keydown', { key: 'k', ctrlKey: true })); return true;`);
      await cdp.until(`return !!document.getElementById('v2-find-input');`);
      await cdp.eval(`const i = document.getElementById('v2-find-input'); i.value = 'apple wallet'; i.dispatchEvent(new Event('input')); return true;`);
      const titles = await cdp.eval(`return [...document.querySelectorAll('.v2-find-item b')].map((b) => b.textContent);`);
      assert.ok(!titles.includes('Apple Wallet'), titles.join(', '));
      await cdp.key('Escape', 'Escape', 27);
      await cdp.eval(`document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); return true;`);
    });

    await check('the screen editor window of its own stays classic, with no new frame', async () => {
      await cdp.eval(`localStorage.setItem('vesopa.shell', 'v2'); return true;`);
      await cdp.send('Page.navigate', { url: `${base}/screen-programming?popup=1` });
      await sleep(1500);
      assert.strictEqual(await cdp.eval(`return location.pathname;`), '/screen-programming');
      assert.strictEqual(await cdp.eval(`return !!document.getElementById('v2-rail');`), false);
    });

    await check('opening a /v2/ link does not change where the classic address goes', async () => {
      await go('/v2/');
      await cdp.eval(`localStorage.removeItem('vesopa.shell'); return true;`);
      await go('/v2/products');
      assert.strictEqual(await cdp.eval(`return localStorage.getItem('vesopa.shell');`), null);
    });

    await check('nothing in the new back office threw', async () => {
      const mine = cdp.thrown.filter((t) => /v2\.js|VESOPA_V2|v2-/.test(t));
      assert.deepStrictEqual(mine, []);
    });
  } finally {
    await b.close();
    wss.close();
    server.close();
  }
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
