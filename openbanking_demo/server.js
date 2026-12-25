// openbankingdemo.vesopa.com. Runs under pm2 behind the panel's NodeJS proxy.
'use strict';
const fs = require('node:fs');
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

function createServer({ bank, origin, log = () => {} }) {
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
    try {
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
  createServer({ bank: createBank({ ...settings, log }), origin, log })
    .listen(port, '127.0.0.1', () => log(`listening on 127.0.0.1:${port} for ${origin}`));
}

module.exports = { createServer };
