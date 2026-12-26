// openbankingdemo.vesopa.com. Runs under pm2 behind the panel's NodeJS proxy.
'use strict';
const fs = require('node:fs');
const crypto = require('node:crypto');
const http = require('node:http');
const path = require('node:path');
const { createBank } = require('./bank');
const { createCards } = require('./cards');
const { load, BankError } = require('./client');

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

/** cards: the card check for Vesopa Readers (cards.js); without it only the £1.00 payment is here. */
function createServer({ bank, cards = null, origin, apiKey = '', log = () => {} }) {
  const linkPage = fs.readFileSync(path.join(__dirname, 'public', 'link.html'), 'utf8');
  /** The Vesopa back office, with the key both hold (config.json's api_key). It is long and random. */
  const backOffice = (req) => {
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
      if (cards && pathname.startsWith('/api/cards/')) {
        if (!backOffice(req)) return json(401, { error: 'Not allowed' });
        const b = req.method === 'POST' ? await body(req) : {};
        const card = String(b.card || '');
        if (!/^[0-9a-f]{64}$/.test(card)) return json(400, { error: 'Which card?' });
        if (pathname === '/api/cards/link') {
          const label = String(b.label || '').replace(/\s+/g, ' ').trim().slice(0, 60);
          return label ? json(200, { link: `${origin}/link/${cards.offer(card, label)}` }) : json(400, { error: 'Which card?' });
        }
        if (pathname === '/api/cards/unlink') return json(200, { unlinked: cards.unlink(card) });
        if (pathname === '/api/cards/check') {
          const amountMinor = Number(b.amount_minor);
          if (!Number.isInteger(amountMinor) || amountMinor < 1 || amountMinor > 1000000) return json(400, { error: 'How much?' });
          try { return json(200, await cards.check(card, amountMinor)); } catch (e) {
            log(`could not check a card: ${e.message}`);
            return json(502, { error: e instanceof BankError ? e.message : 'Something went wrong' });
          }
        }
        return json(404, { error: 'Not found' });
      }
      const [, code] = (cards && /^\/link\/([\w-]{22})$/.exec(pathname)) || [];
      if (code && ['GET', 'HEAD'].includes(req.method)) {
        const o = cards.offered(code);
        const page = linkPage.replaceAll('{{title}}', () => (o ? `Link ${text(o.label)}` : 'This link has run out'))
          .replaceAll('{{code}}', () => text(code)).replaceAll('{{open}}', () => (o ? '' : 'hidden')).replaceAll('{{gone}}', () => (o ? 'hidden' : ''));
        return send(o ? 200 : 404, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' }, req.method === 'HEAD' ? undefined : page);
      }
      if (cards && req.method === 'POST' && pathname === '/link') {
        if (!ours(req)) return send(303, { Location: '/' });
        const c = String((await body(req)).code || '');
        if (!/^[\w-]{22}$/.test(c)) return send(303, { Location: '/' });
        try {
          const { sid, url } = await cards.start(c);
          return send(303, { Location: url, 'Set-Cookie': cookie(sid, 1800), 'Cache-Control': 'no-store' });
        } catch (e) {
          log(`could not start linking: ${e.message}`);
          return send(303, { Location: `/link/${c}?problem`, 'Cache-Control': 'no-store' });
        }
      }
      if (req.method === 'POST' && pathname === '/pay') {
        if (!ours(req)) return send(303, { Location: '/' });
        try {
          const { sid, url } = await bank.start();
          return send(303, { Location: url, 'Set-Cookie': cookie(sid, 1800), 'Cache-Control': 'no-store' });
        } catch (e) {
          log(`could not start: ${e.message}`);
          return send(303, { Location: '/?problem', 'Cache-Control': 'no-store' });
        }
      }
      if (req.method === 'POST' && pathname === '/finish') {
        if (!ours(req)) return send(403, {});
        const sid = (req.headers.cookie || '').split(/;\s*/).find((x) => x.startsWith(`${COOKIE}=`))?.slice(COOKIE.length + 1) || '';
        let out;
        try {
          const answer = await body(req);
          out = await (cards && cards.has(sid) ? cards : bank).finish(sid, answer);
        } catch (e) {
          log(`could not finish: ${e.message}`);
          const why = e instanceof BankError ? e.message : 'Something went wrong here';
          out = { ok: false, title: 'The test did not finish', text: `${why}. This was a test, so no real money has moved.` };
        }
        return send(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'Set-Cookie': out.sid ? cookie(out.sid, 1800) : cookie('', 0) }, JSON.stringify({ ...out, sid: undefined }));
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
  const dir = process.env.OB_DIR || path.join(__dirname, '..', 'ob');
  const settings = load(dir);
  const cards = settings.config.cards ? createCards({ ...settings, log, file: path.join(dir, 'cards.json') }) : null;
  const origin = new URL(settings.config.redirect_uri).origin;
  const port = Number(process.env.PORT);
  createServer({ bank: createBank({ ...settings, log }), cards, origin, apiKey: settings.config.api_key || '', log })
    .listen(port, '127.0.0.1', () => log(`listening on 127.0.0.1:${port} for ${origin}`));
}

module.exports = { createServer };
