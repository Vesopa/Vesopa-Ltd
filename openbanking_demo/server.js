// openbankingdemo.vesopa.com. Runs under pm2 behind the panel's NodeJS proxy.
'use strict';
const fs = require('node:fs');
const crypto = require('node:crypto');
const http = require('node:http');
const path = require('node:path');
const { load, createBank, BankError } = require('./bank');

const COOKIE = '__Host-obd';
const FILES = {
  '/': ['index.html', 'text/html; charset=utf-8'],
  '/callback': ['callback.html', 'text/html; charset=utf-8'],
  '/callback/': ['callback.html', 'text/html; charset=utf-8'],
  '/callback.js': ['callback.js', 'text/javascript; charset=utf-8'],
  '/home.js': ['home.js', 'text/javascript; charset=utf-8'],
  '/style.css': ['style.css', 'text/css; charset=utf-8'],
  '/logo.png': ['logo.png', 'image/png'],
  '/robots.txt': ['robots.txt', 'text/plain; charset=utf-8'],
};
const HEADERS = {
  'Content-Security-Policy': "default-src 'none'; img-src 'self'; style-src 'self'; script-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'",
  'Referrer-Policy': 'same-origin', 'X-Content-Type-Options': 'nosniff',
};

const text = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
/** What the customer is told when a till's payment cannot be made any more. */
const OVER = {
  paid: ['Already paid', 'This payment has been made. Nothing more to do.'],
  paying: ['Being paid now', 'This payment is being made on another page.'],
  unsure: ['Please ask at the till', 'The bank has not said yet whether this was paid.'],
  cancelled: ['Cancelled', 'The shop cancelled this payment. Nothing was paid.'],
  refused: ['Not paid', 'The payment was not approved. Ask at the till to start again.'],
};
const GONE = ['This link has run out', 'Ask at the till for a new one. Nothing was paid.'];

function createServer({ bank, origin, apiKey = '', log = () => {} }) {
  const payPage = fs.readFileSync(path.join(__dirname, 'public', 'pay.html'), 'utf8');
  /** The Vesopa back office, with the key both hold (config.json's api_key). */
  const backOffice = (req) => {
    // The key is long and random, so it is compared as it is, taking as long for a wrong one as for the right one.
    const given = Buffer.from(String(req.headers.authorization || ''));
    const wanted = Buffer.from(`Bearer ${apiKey}`);
    return apiKey.length >= 32 && given.length === wanted.length && crypto.timingSafeEqual(given, wanted);
  };
  const files = {};
  for (const [url, [f, type]] of Object.entries(FILES)) files[url] = { type, body: fs.readFileSync(path.join(__dirname, 'public', f)) };

  const cookie = (value, age) => `${COOKIE}=${value}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${age}`;
  // Only our own pages may start or finish a payment.
  const ours = (req) => req.headers.origin === origin && [undefined, 'same-origin'].includes(req.headers['sec-fetch-site']);
  const body = (req) => new Promise((ok, no) => {
    let s = '';
    req.on('data', (d) => { s += d; if (s.length > 2e4) { no(new BankError('That answer is too long')); req.destroy(); } });
    req.on('end', () => ok(Object.fromEntries(new URLSearchParams(s))));
    req.on('error', no);
  });

  return http.createServer(async (req, res) => {
    const { pathname } = new URL(req.url, 'http://x');
    const send = (status, headers, content) => { res.writeHead(status, { ...HEADERS, ...headers }); res.end(content); };
    const json = (status, o) => send(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }, JSON.stringify(o));
    try {
      if (pathname.startsWith('/api/')) {
        if (!backOffice(req)) return json(401, { error: 'Not allowed' });
        const view = (id, r) => ({ id, status: r.status, ...(r.reference ? { reference: r.reference, bank_status: r.bankStatus } : {}) });
        if (req.method === 'POST' && pathname === '/api/requests') {
          const b = await body(req);
          const amountMinor = Number(b.amount_minor);
          const shop = String(b.shop || '').replace(/\s+/g, ' ').trim().slice(0, 60);
          if (!Number.isInteger(amountMinor) || amountMinor < 1 || amountMinor > 1000000 || !shop) return json(400, { error: 'How much, and for whom?' });
          const r = bank.ask({ amountMinor, shop });
          return json(200, { ...r, link: `${origin}/p/${r.id}` });
        }
        const [, id, end] = /^\/api\/requests\/([\w-]{22})(\/cancel)?$/.exec(pathname) || [];
        const r = id && (end ? req.method === 'POST' && bank.cancel(id) : req.method === 'GET' && bank.request(id));
        return r ? json(200, view(id, r)) : json(404, { error: 'No such payment' });
      }
      const [, code] = /^\/p\/([\w-]{22})$/.exec(pathname) || [];
      if (code && ['GET', 'HEAD'].includes(req.method)) {
        // Only a page that is looked at counts as opened: a phone or a chat app may fetch a link ahead.
        const r = req.method === 'GET' && req.headers['sec-purpose'] === undefined ? bank.opened(code) : bank.request(code);
        const can = r && ['waiting', 'opened', 'at_bank'].includes(r.status);
        const [title, words] = can ? [`Pay £${r.amount}`, `to ${r.shop}`] : (r && OVER[r.status]) || GONE;
        const page = payPage.replaceAll('{{title}}', () => text(title)).replaceAll('{{words}}', () => text(words))
          .replaceAll('{{code}}', () => text(code)).replaceAll('{{hidden}}', () => (can ? '' : 'hidden'));
        return send(can ? 200 : r ? 200 : 404, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' }, req.method === 'HEAD' ? undefined : page);
      }
      if (req.method === 'POST' && pathname === '/pay') {
        if (!ours(req)) return send(303, { Location: '/' });
        const forTill = String((await body(req)).p || '');
        const till = /^[\w-]{22}$/.test(forTill) ? forTill : '';
        try {
          const { sid, url } = await bank.start(till);
          return send(303, { Location: url, 'Set-Cookie': cookie(sid, 1800), 'Cache-Control': 'no-store' });
        } catch (e) {
          log(`could not start: ${e.message}`);
          return send(303, { Location: `${till ? `/p/${till}` : '/'}?problem`, 'Cache-Control': 'no-store' });
        }
      }
      if (req.method === 'POST' && pathname === '/finish') {
        if (!ours(req)) return send(403, {});
        const sid = (req.headers.cookie || '').split(/;\s*/).find((x) => x.startsWith(`${COOKIE}=`))?.slice(COOKIE.length + 1) || '';
        let out;
        try { out = await bank.finish(sid, await body(req)); } catch (e) {
          log(`could not finish: ${e.message}`);
          const why = e instanceof BankError ? e.message : 'Something went wrong here';
          out = { ok: false, title: 'The test did not finish', text: `${why}. This was a test, so no real money has moved.` };
        }
        return send(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'Set-Cookie': cookie('', 0) }, JSON.stringify(out));
      }
      const f = Object.hasOwn(files, pathname) && files[pathname];
      if (f && ['GET', 'HEAD'].includes(req.method)) {
        return send(200, { 'Content-Type': f.type, 'Cache-Control': 'no-cache' }, req.method === 'HEAD' ? undefined : f.body);
      }
      return send(404, { 'Content-Type': 'text/plain' }, 'Not found');
    } catch (e) {
      log(`error: ${e.message}`);
      if (!res.headersSent) send(500, { 'Content-Type': 'text/plain' }, 'Something went wrong');
    }
  });
}

if (require.main === module) {
  const log = (m) => console.log(new Date().toISOString(), m);
  const settings = load(process.env.OB_DIR || path.join(__dirname, '..', 'ob'));
  const origin = new URL(settings.config.redirect_uri).origin;
  const port = Number(process.env.PORT);
  createServer({ bank: createBank({ ...settings, log }), origin, apiKey: settings.config.api_key || '', log })
    .listen(port, '127.0.0.1', () => log(`listening on 127.0.0.1:${port} for ${origin}`));
}

module.exports = { createServer };
