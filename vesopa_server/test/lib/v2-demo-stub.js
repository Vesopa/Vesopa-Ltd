/**
 * A stub back office for browser tests: the real /v2/ page and files, every
 * GET /api/ answered from made-up demo data (test/fixtures/backoffice-v2-demo.json),
 * anything else answered {"ok":true}. Shared by the /v2/ layout tests.
 */
const fs = require('fs');
const http = require('http');
const path = require('path');
const { toV2 } = require('../../src/v2_shell');

const PUBLIC = path.join(__dirname, '..', '..', 'public');
const FIXTURES = process.env.V2_FIXTURES || path.join(__dirname, '..', 'fixtures', 'backoffice-v2-demo.json');

/**
 * `routes` (optional): answers of the test's own, by "METHOD /api/path", each
 * (body, url) -> a value sent as JSON; a body sent with it arrives parsed.
 */
function startStub(fixtures, routes = {}) {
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
      const own = routes[`${req.method} ${url.pathname}`];
      if (own) {
        let raw = '';
        req.on('data', (c) => { raw += c; });
        return req.on('end', () => {
          let body = null;
          try { body = raw ? JSON.parse(raw) : null; } catch { body = raw; }
          res.end(JSON.stringify(own(body, url)));
        });
      }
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


module.exports = { startStub, FIXTURES };
