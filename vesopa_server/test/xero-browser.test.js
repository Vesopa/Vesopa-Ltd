/**
 * Accounting (Xero) in the back office (public/xero.js), in a browser,
 * against a stub API. SKIPPED when there is no Chromium. SHOT=<folder> saves
 * pictures.
 *
 *   - not connected: one Connect to Xero button, which asks the server for
 *     Xero's address and goes there with this page as the way back;
 *   - connected: the organisation, the settings, the accounts from Xero
 *     (payments only into accounts that take them), the venue's own tenders
 *     and VAT rates; Save accounts sends what was chosen;
 *   - Days: a held day says so and offers Look / Send anyway; Preview shows
 *     the invoice lines and payments;
 *   - /v2/ Payments has it; Find "xero" finds it; nothing threw; a phone fits.
 */
'use strict';

const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');

const WebSocket = require('ws');
const { launch, sleep } = require('./lib/chrome');
const { toV2 } = require('../src/v2_shell');

const PUBLIC = path.join(__dirname, '..', 'public');

const CONNECTED = {
  configured: true, connected: true, status: 'connected', organisation: 'The Vesopa Kitchen Ltd', tenant_id: 'T1',
  tenants: [{ id: 'T1', name: 'The Vesopa Kitchen Ltd' }], last_error: null, auto_send: true, by_site: false,
  day_start_hour: 4, start_day: '2026-12-01', mapped: true,
  days: [
    { day: '2026-12-14', site_id: 0, status: 'held', type: null, gross_minor: 128450, paid_minor: 129050, difference_minor: 600, message: 'Payments and sales differ by 6.00: check the day before sending.' },
    { day: '2026-12-13', site_id: 0, status: 'sent', type: 'ACCREC', gross_minor: 114690, paid_minor: 114690, difference_minor: 0, message: null },
    { day: '2026-12-12', site_id: 0, status: 'empty', gross_minor: 0, paid_minor: 0 },
  ],
};

function startStub() {
  const state = { connected: false, puts: [], connects: [] };
  const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.woff2': 'font/woff2' };
  const index = () => fs.readFileSync(path.join(PUBLIC, 'index.html'), 'utf8');
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const send = (code, body) => { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); };
    if (url.pathname === '/e2e-boot') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      return res.end('<!doctype html><meta charset="utf-8"><script>localStorage.clear(); sessionStorage.clear();'
        + "localStorage.setItem('vesopa_token', 'stub-token');"
        + "localStorage.setItem('vesopa_user', JSON.stringify({id: 1, name: 'Store Manager', role: 'office', officeId: 9, officeName: 'The Vesopa Kitchen', email: 'manager@vesopa.co.uk', officeEmail: 'manager@vesopa.co.uk'}));"
        + `location.replace(${JSON.stringify(url.searchParams.get('to') || '/')});</script>`);
    }
    if (url.pathname === '/xero-login') { res.writeHead(200, { 'Content-Type': 'text/html' }); return res.end('<title>Xero login</title>'); }
    if (url.pathname.startsWith('/api/')) {
      let body = '';
      req.on('data', (c) => { body += c; });
      return req.on('end', () => {
        const json = body ? JSON.parse(body) : {};
        const p = url.pathname;
        if (p === '/api/me/access') return send(200, { unrestricted: true });
        if (p === '/api/live') return send(200, { recent: [] });
        if (p === '/api/xero/status') return send(200, state.connected ? CONNECTED : { ...CONNECTED, connected: false, status: 'none', days: [], tenants: [] });
        if (p === '/api/xero/connect') { state.connects.push(json); return send(200, { url: '/xero-login' }); }
        if (p === '/api/xero/accounts') {
          return send(200, {
            accounts: [
              { code: '200', name: 'Sales', type: 'REVENUE', class: 'REVENUE', payments: false },
              { code: '210', name: 'Service charges', type: 'REVENUE', class: 'REVENUE', payments: false },
              { code: '820', name: 'Tips payable', type: 'CURRLIAB', class: 'LIABILITY', payments: true },
              { code: '090', name: 'Business bank', type: 'BANK', class: 'ASSET', payments: true },
              { code: '091', name: 'Card clearing', type: 'CURRENT', class: 'ASSET', payments: true },
            ],
            tax_rates: [
              { type: 'OUTPUT2', name: '20% (VAT on Income)', rate: 20 },
              { type: 'RROUTPUT', name: '5% (VAT on Income)', rate: 5 },
              { type: 'ZERORATEDOUTPUT', name: 'Zero Rated Income', rate: 0 },
              { type: 'NONE', name: 'No VAT', rate: 0 },
            ],
          });
        }
        if (p === '/api/xero/mapping' && req.method === 'GET') return send(200, { mapping: { sales_default: '200', tender: { cash: '090' }, tax: { '20': 'OUTPUT2' } }, tenders: ['cash', 'card', 'giftcard'], vat_rates: ['20', '5', '0'] });
        if (p === '/api/xero/mapping' && req.method === 'PUT') { state.puts.push(json); return send(200, { mapping: json }); }
        if (/^\/api\/xero\/days\/2026-12-14\/preview$/.test(p)) {
          return send(200, { day: '2026-12-14', units: [{ site_id: 0, site: null, reference: 'VESOPA-2026-12-14', type: 'ACCREC', empty: false,
            lines: [
              { Description: 'Sales (VAT 20%)', UnitAmount: 1180.5, AccountCode: '200', TaxType: 'OUTPUT2' },
              { Description: 'Service charge', UnitAmount: 98, AccountCode: '210', TaxType: 'NONE' },
              { Description: 'Difference (EPOS rounding)', UnitAmount: 6, AccountCode: '200', TaxType: 'NONE' },
            ],
            payments: [{ method: 'card', account: '091', amount: 1040.5 }, { method: 'cash', account: '090', amount: 250 }],
            problems: ['Payments and sales differ by 6.00: check the day before sending.'] }] });
        }
        if (p === '/api/modules') return send(200, []);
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
  console.log('Accounting (Xero), in a browser\n');
  const { server, wss, state } = await startStub();
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await launch(`${base}/e2e-boot?to=/accounting`, { width: 1440, height: 900 });
  if (!b) { console.log('  -- skipped: no Chrome or Edge on this machine'); wss.close(); server.close(); return; }
  const { cdp } = b;
  let passed = 0;
  const check = async (name, fn) => {
    try { await fn(); passed++; console.log(`  ok  ${name}`); }
    catch (e) { console.log(`FAIL  ${name}\n      ${e.message}`); process.exitCode = 1; }
  };
  const shot = async (name) => {
    if (!process.env.SHOT) return;
    fs.mkdirSync(process.env.SHOT, { recursive: true });
    await sleep(350);
    const s = await cdp.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(path.join(process.env.SHOT, `${name}.png`), Buffer.from(s.data, 'base64'));
  };
  const go = async (to, ready) => {
    await cdp.send('Page.navigate', { url: `${base}/e2e-boot?to=${encodeURIComponent(to)}` });
    assert.ok(await cdp.until(`return location.pathname === ${JSON.stringify(to)} && !document.getElementById('app').hidden && ${ready};`, { tries: 120, every: 150 }),
      `${to} never drew${cdp.thrown.length ? ` — ${cdp.thrown.join(' ; ')}` : ''}`);
  };

  try {
    await check('not connected: a Connect to Xero button that goes to Xero and comes back here', async () => {
      await go('/accounting', "!!document.getElementById('xero-connect')");
      assert.ok(!(await cdp.eval("return document.getElementById('view-accounting').hidden;")));
      assert.strictEqual(await cdp.eval("return document.querySelector('#view-accounting h2').textContent;"), 'Accounting (Xero)');
      await shot('xero-not-connected');
      await cdp.eval("document.getElementById('xero-connect').click();");
      assert.ok(await cdp.until("return location.pathname === '/xero-login';", { tries: 60, every: 100 }));
      assert.deepStrictEqual(state.connects, [{ return_to: '/accounting' }]);
    });

    state.connected = true;
    await check('connected: organisation, settings, accounts from Xero, the venue\'s tenders and VAT', async () => {
      await go('/accounting', "!!document.querySelector('#xero-mapping-card [data-xk=\"sales_default\"]')");
      assert.ok((await cdp.eval("return document.querySelector('#xero-body h3').textContent;")).includes('The Vesopa Kitchen Ltd'));
      assert.strictEqual(await cdp.eval("return document.querySelector('[data-xk=\"sales_default\"]').value;"), '200');
      const tenders = await cdp.eval("return [...document.querySelectorAll('[data-xt]')].map((s) => s.dataset.xt);");
      assert.deepStrictEqual(tenders, ['cash', 'card', 'giftcard']);
      const payOpts = await cdp.eval("return [...document.querySelectorAll('[data-xt=\"card\"] option')].map((o) => o.value).filter(Boolean);");
      assert.deepStrictEqual(payOpts, ['820', '090', '091'], 'only accounts that take payments');
      // Nothing chosen for the venue (Xero certification, checkpoint 7): a hint only.
      assert.strictEqual(await cdp.eval("return document.querySelector('[data-xv=\"5\"]').value;"), '');
      assert.ok((await cdp.eval("return document.querySelector('[data-xv=\"5\"]').parentElement.textContent;")).includes('Usually: 5% (VAT on Income)'));
      assert.strictEqual(await cdp.eval("return document.querySelector('[data-xv=\"20\"]').value;"), 'OUTPUT2', 'what the venue saved');
      assert.strictEqual(await cdp.eval("return document.getElementById('xero-novat').value;"), '');
      await shot('xero-connected');
    });

    await check('Save accounts sends what was chosen', async () => {
      await cdp.eval(`
        const set = (sel, v) => { const s = document.querySelector(sel); s.value = v; s.dispatchEvent(new Event('change')); };
        set('[data-xt="card"]', '091'); set('[data-xt="giftcard"]', '820'); set('[data-xk="gratuity"]', '210');
        set('[data-xv="5"]', 'RROUTPUT'); set('[data-xv="0"]', 'ZERORATEDOUTPUT'); set('#xero-novat', 'NONE');
        document.getElementById('xero-map-save').click();`);
      assert.ok(await cdp.until('return true;'));
      await sleep(400);
      const put = state.puts[state.puts.length - 1];
      assert.ok(put, 'a PUT was sent');
      assert.deepStrictEqual(put.tender, { cash: '090', card: '091', giftcard: '820' });
      assert.deepStrictEqual(put.tax, { '20': 'OUTPUT2', '5': 'RROUTPUT', '0': 'ZERORATEDOUTPUT' });
      assert.deepStrictEqual([put.sales_default, put.gratuity, put.no_vat_tax], ['200', '210', 'NONE']);
    });

    await check('Days: a held day says so and offers Look and Send anyway; Look previews the invoice', async () => {
      const rows = await cdp.eval("return [...document.querySelectorAll('#xero-days tr')].map((r) => r.textContent.replace(/\\s+/g, ' ').trim());");
      assert.ok(rows[0].includes('Needs a look') && rows[0].includes('Send anyway') && rows[0].includes('£1284.50'), rows[0]);
      assert.ok(rows[1].includes('Sent') && rows[1].includes('Resend'), rows[1]);
      assert.ok(rows[2].includes('No sales') && !rows[2].includes('Resend'), rows[2]);
      await cdp.eval("document.querySelector('#xero-days button[data-act=\"preview\"]').click();");
      assert.ok(await cdp.until("return document.querySelectorAll('#xero-preview-box table').length === 2;", { tries: 60, every: 100 }));
      const text = await cdp.eval("return document.getElementById('xero-preview-box').textContent;");
      assert.ok(text.includes('VESOPA-2026-12-14') && text.includes('£1180.50') && text.includes('Card') && text.includes('differ by 6.00'));
      await shot('xero-preview');
    });

    await check('/v2/: under Payments, and Find "xero" finds it', async () => {
      await go('/v2/accounting', "!!document.querySelector('#xero-mapping-card [data-xk]')");
      assert.strictEqual(await cdp.eval("return document.querySelector('.v2-page.active')?.dataset.view;"), 'accounting');
      const hits = await cdp.eval("return typeof window.v2FindPages === 'function' ? window.v2FindPages('xero') : null;");
      if (hits) assert.ok(hits.some((h) => (h.view || h) === 'accounting'));
      await shot('xero-v2');
    });

    await check('a phone: nothing wider than the screen', async () => {
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 412, height: 915, deviceScaleFactor: 2, mobile: true });
      await go('/v2/accounting', "!!document.querySelector('#xero-mapping-card [data-xk]')");
      await sleep(400);
      const wide = await cdp.eval("return [...document.querySelectorAll('#view-accounting .card')].filter((c) => c.getBoundingClientRect().right > window.innerWidth + 1).length;");
      assert.strictEqual(wide, 0);
      await shot('xero-phone');
    });

    await check('nothing threw', async () => {
      assert.deepStrictEqual(cdp.thrown, []);
    });
  } finally {
    await b.close();
    wss.close();
    server.close();
  }
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
