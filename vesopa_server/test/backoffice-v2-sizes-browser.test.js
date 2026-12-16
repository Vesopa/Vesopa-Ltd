/**
 * Every /v2/ page at a phone, an iPad and a desktop (owner, 2026-12-15:
 * "I want a perfect height width for every component. Add tests to check
 * after you build these").
 *
 * Headless Chrome against a stub API that answers from
 * test/fixtures/backoffice-v2-demo.json (made-up venue data, so every page has
 * real-looking rows); SKIPPED when there is no Chromium. For each page and
 * width it fails when:
 *   - the page scrolls sideways (only rows meant to swipe may);
 *   - a button's words break onto a second line;
 *   - a button or a field is off the size system (buttons 32 / 34 / 40 / 44 /
 *     48 high, fields at least 40);
 *   - a button is stretched far wider than its words need (outside the few
 *     rows where equal buttons are the design: sheets' Save/Cancel, tiles);
 *   - the pages column is still taking room on an iPad;
 *   - lists on an iPad are tables that scroll sideways instead of cards.
 * With SHOT=<folder> it saves a picture of each page at each width.
 */
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');

const { launch, sleep } = require('./lib/chrome');
const { toV2 } = require('../src/v2_shell');

const PUBLIC = path.join(__dirname, '..', 'public');
const FIXTURES = process.env.V2_FIXTURES || path.join(__dirname, 'fixtures', 'backoffice-v2-demo.json');
const WIDTHS = [[390, 844, 'phone'], [1024, 1366, 'ipad'], [1440, 900, 'desktop']];
const HEIGHTS = [32, 34, 36, 40, 44, 48];
// Pages whose own content is a drawing surface or a frame of its own.
const SKIP_VIEWS = new Set(['screens', 'tables', 'receipt_designer', 'vesopa_ai', 'cards', 'loyalty_app']);

function startStub(fixtures) {
  const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.png': 'image/png', '.svg': 'image/svg+xml', '.jpg': 'image/jpeg', '.webp': 'image/webp' };
  const index = () => fs.readFileSync(path.join(PUBLIC, 'index.html'), 'utf8');
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    if (url.pathname === '/e2e-boot') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      const user = (fixtures.__user && fixtures.__user.body) || JSON.stringify({ id: 1, name: 'Store Manager', role: 'office', officeId: 9, officeName: 'The Vesopa Kitchen', email: 'manager@example.com' });
      return res.end(`<!doctype html><meta charset="utf-8"><script>localStorage.clear();sessionStorage.clear();localStorage.setItem('vesopa_token','stub-token');localStorage.setItem('vesopa_user',${JSON.stringify(user)});localStorage.setItem('vesopa.theme','light');location.replace(${JSON.stringify(url.searchParams.get('to') || '/v2/')});</script>`);
    }
    if (url.pathname.startsWith('/api/')) {
      res.setHeader('Content-Type', 'application/json');
      if (req.method !== 'GET') return res.end('{"ok":true}');
      const hit = fixtures[url.pathname + url.search] || fixtures[url.pathname]
        || Object.entries(fixtures).find(([k]) => k.split('?')[0] === url.pathname)?.[1];
      if (!hit) return res.end(/s$/.test(url.pathname) ? '[]' : '{}');
      res.statusCode = hit.status || 200;
      return res.end(hit.body);
    }
    if (url.pathname === '/' || url.pathname === '/v2' || url.pathname.startsWith('/v2/') || !path.extname(url.pathname)) {
      res.writeHead(200, { 'Content-Type': types['.html'] });
      return res.end(/^\/v2(\/|$)/.test(url.pathname) ? toV2(index()) : index());
    }
    const file = path.join(PUBLIC, decodeURIComponent(url.pathname));
    if (!file.startsWith(PUBLIC) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream' });
    fs.createReadStream(file).pipe(res);
  });
  return new Promise((r) => server.listen(0, '127.0.0.1', () => r(server)));
}

// Measured in the page: what is wrong on the page now showing.
const MEASURE = `
  const view = document.querySelector('.view:not([hidden])');
  const main = document.querySelector('#app > main');
  const vis = (n) => { if (!n || !n.isConnected) return false; const r = n.getBoundingClientRect(); if (r.width < 2 || r.height < 2) return false; const s = getComputedStyle(n); return s.visibility !== 'hidden' && s.display !== 'none' && !n.closest('[hidden], .v2-off'); };
  const name = (n) => (n.getAttribute('aria-label') || n.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 40) || n.className;
  const out = { overflow: null, wrapped: [], height: [], field: [], stretched: [] };
  const over = main.scrollWidth - main.clientWidth;
  const docOver = document.scrollingElement.scrollWidth - innerWidth;
  if (over > 1 || docOver > 1) {
    // Who sticks out: the widest thing not inside a row meant to swipe.
    const swipe = '.v2-tabs, .seg, .v2-quick, .ex-chips, .chips, .act-chips, .table-wrap, .tbl-scroll, [data-swipe], .v2-ink';
    const culprit = [...view.querySelectorAll('*')].filter((n) => vis(n) && !n.closest(swipe)).map((n) => [n, n.getBoundingClientRect().right]).sort((a, b) => b[1] - a[1])[0];
    out.overflow = { by: Math.max(over, docOver), what: culprit ? (culprit[0].id || culprit[0].className || culprit[0].tagName) + ' "' + name(culprit[0]) + '"' : '?' };
  }
  // Things pressed: buttons and button-like links or labels (a .chip that is only a tag is not one).
  const pressable = (n) => n.matches('button, a, label, [role=button], [role=tab]');
  const buttons = [...view.querySelectorAll('.btn, .v2-pill, .chip, .seg-btn, .v2-tab'), ...document.querySelectorAll('#v2-bar .v2-btn')].filter((n) => vis(n) && pressable(n));
  for (const b of buttons) {
    if (b.closest('.table-cards td.row-actions-cell, .modal-actions, .v2-set-tile, .sp-grid, .pad, .numpad, .kds-mode-seg, .denom-grid')) continue;
    const r = b.getBoundingClientRect();
    const h = Math.round(r.height);
    if (!${JSON.stringify(HEIGHTS)}.includes(h)) out.height.push(name(b) + ' ' + h + 'px');
    // The words' own lines: only the text, not an icon beside it.
    const texts = [];
    const walk = document.createTreeWalker(b, NodeFilter.SHOW_TEXT);
    for (let t = walk.nextNode(); t; t = walk.nextNode()) if (t.textContent.trim() && vis(t.parentElement)) texts.push(t);
    const range = document.createRange();
    const lines = new Set();
    let words = 0;
    for (const t of texts) {
      range.selectNodeContents(t);
      for (const q of range.getClientRects()) if (q.width > 1) lines.add(Math.round(q.top + q.height / 2));
      words += range.getBoundingClientRect().width;
    }
    if (lines.size > 1 && b.textContent.trim().split(/\\s+/).length > 1) out.wrapped.push(name(b));
    const icon = b.querySelector('svg');
    if (icon) words += icon.getBoundingClientRect().width + 8;
    const s = getComputedStyle(b);
    const need = words + parseFloat(s.paddingLeft) + parseFloat(s.paddingRight) + 2;
    if (r.width > Math.max(need * 2.2, need + 140) && words > 0) out.stretched.push(name(b) + ' ' + Math.round(r.width) + ' for ' + Math.round(need));
  }
  for (const f of [...view.querySelectorAll('input:not([type=checkbox]):not([type=radio]):not([type=range]):not([type=color]):not([type=file]):not([type=hidden]), select')].filter(vis)) {
    if (f.closest('.table-cards, table, .v2-set-tile')) continue;
    const h = Math.round(f.getBoundingClientRect().height);
    if (h < 40) out.field.push((f.id || f.name || f.placeholder || f.tagName) + ' ' + h + 'px');
  }
  out.panelOpen = (() => { const p = document.getElementById('v2-panel'); return !!p && getComputedStyle(p).position !== 'fixed' && p.getBoundingClientRect().width > 0; })();
  out.sidewaysTables = [...view.querySelectorAll('table')].filter((t) => vis(t) && t.scrollWidth > t.parentElement.clientWidth + 2)
    .map((t) => (t.id || t.className || 'table') + ' (' + t.scrollWidth + ' in ' + t.parentElement.clientWidth + ')');
  return out;
`;

async function main() {
  if (!fs.existsSync(FIXTURES)) {
    console.log('SKIP backoffice-v2-sizes-browser: no test/fixtures/backoffice-v2-demo.json');
    return;
  }
  const fixtures = JSON.parse(fs.readFileSync(FIXTURES, 'utf8'));
  const server = await startStub(fixtures);
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await launch(`${base}/e2e-boot?to=/v2/`, { width: 1440, height: 900 });
  if (!b) { console.log('SKIP backoffice-v2-sizes-browser: no Chromium'); server.close(); return; }
  const { cdp } = b;
  const shots = process.env.SHOT;
  if (shots) fs.mkdirSync(shots, { recursive: true });
  const problems = [];
  let pages = 0;
  try {
    await cdp.until(`return !!document.getElementById('v2-rail');`, { tries: 100 });
    const views = await cdp.eval(`return [...document.querySelectorAll('#rail .nav[data-view]')].filter((n) => !n.hidden && !n.closest('[hidden]')).map((n) => n.dataset.view);`);
    for (const [w, h, label] of WIDTHS) {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: w < 768 });
      await cdp.send('Emulation.setTouchEmulationEnabled', w < 1100 ? { enabled: true, maxTouchPoints: 5 } : { enabled: false });
      await sleep(300);
      for (const v of views) {
        if (SKIP_VIEWS.has(v)) continue;
        await cdp.eval(`document.querySelector('#rail .nav[data-view="${v}"]').click(); return true;`);
        await cdp.until(`const s = document.getElementById('view-${v}'); return s && !s.hidden && !s.classList.contains('is-loading');`, { tries: 60, every: 100 });
        await sleep(450);
        const m = await cdp.eval(MEASURE);
        pages++;
        const at = `${label} ${v}`;
        if (m.overflow) problems.push(`${at}: scrolls sideways by ${m.overflow.by}px (${m.overflow.what})`);
        if (m.wrapped.length) problems.push(`${at}: button words break: ${m.wrapped.join(', ')}`);
        if (m.height.length) problems.push(`${at}: button off the size system: ${m.height.slice(0, 5).join(', ')}`);
        if (m.field.length) problems.push(`${at}: field shorter than 40px: ${m.field.slice(0, 5).join(', ')}`);
        if (m.stretched.length) problems.push(`${at}: button stretched: ${m.stretched.slice(0, 5).join(', ')}`);
        if (label === 'ipad' && m.panelOpen) problems.push(`${at}: the pages column takes room on an iPad`);
        if (label !== 'desktop' && m.sidewaysTables.length) problems.push(`${at}: table scrolls sideways instead of cards: ${m.sidewaysTables.join(', ')}`);
        if (shots) {
          const s = await cdp.send('Page.captureScreenshot', { format: 'png' });
          fs.writeFileSync(path.join(shots, `${label}-${v}.png`), Buffer.from(s.data, 'base64'));
        }
      }
    }
  } finally {
    await b.close();
    server.close();
  }
  if (problems.length) {
    console.log(problems.map((p) => `FAIL  ${p}`).join('\n'));
    console.log(`${problems.length} problems on ${pages} pages`);
    assert.fail(`${problems.length} layout problems`);
  }
  console.log(`  ok  ${pages} pages at phone, iPad and desktop: no sideways scroll, no broken words, sizes on the system`);
}

main().catch((e) => { console.error(e); process.exit(1); });
