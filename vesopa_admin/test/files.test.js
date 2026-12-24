const test = require('node:test');
const assert = require('node:assert');

const { build } = require('../src/server');

test('css, js and fonts are kept by the browser under a versioned address; pages never are', async (t) => {
  const app = build();
  const server = app.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const kept = async (p) => (await fetch(base + p, { redirect: 'manual' })).headers.get('cache-control');
  assert.match(app.locals.filesVersion, /^[0-9a-f]{10}$/);
  assert.strictEqual(await kept('/admin.css'), 'public, max-age=3600');
  assert.strictEqual(await kept('/fonts/inter-latin.woff2'), 'public, max-age=2592000');
  assert.strictEqual(await kept('/'), 'no-store');
  const page = await (await fetch(`${base}/signin`)).text();
  assert.ok(page.includes(`/admin.css?v=${app.locals.filesVersion}"`));
  assert.ok(!page.includes('viewport-fit'));
});
