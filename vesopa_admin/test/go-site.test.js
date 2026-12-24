const test = require('node:test');
const assert = require('node:assert');
const path = require('path');
const ejs = require('ejs');

const db = require('../src/db');
const goSite = require('../src/go_site');

test('a form sends only the ticked boxes', () => {
  assert.deepStrictEqual(goSite.fromForm({ intro: '1' }), { intro: true, announce: false });
  assert.deepStrictEqual(goSite.fromForm({}), { intro: false, announce: false });
  assert.deepStrictEqual(goSite.fromForm(null), { intro: false, announce: false });
});

test('both switches are on until saved, and a bad row falls back to on', async (t) => {
  t.mock.method(db, 'run', async () => {});
  t.mock.method(db, 'all', async () => []);
  assert.deepStrictEqual(await goSite.read(), { intro: true, announce: true });
  db.all.mock.mockImplementation(async () => [{ value: '{"intro":false}' }]);
  assert.deepStrictEqual(await goSite.read(), { intro: false, announce: true });
  db.all.mock.mockImplementation(async () => [{ value: 'not json' }]);
  assert.deepStrictEqual(await goSite.read(), { intro: true, announce: true });
});

test('the public JSON answers go.vesopa.com only, and is cached a minute', async (t) => {
  t.mock.method(db, 'run', async () => {});
  t.mock.method(db, 'all', async () => [{ value: '{"intro":false,"announce":true}' }]);
  const express = require('express');
  const app = express().use(goSite.router);
  const server = app.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}/public/go-site.json`;
  let r = await fetch(base, { headers: { Origin: 'https://go.vesopa.com' } });
  assert.strictEqual(r.headers.get('access-control-allow-origin'), 'https://go.vesopa.com');
  assert.match(r.headers.get('cache-control'), /max-age=60/);
  assert.deepStrictEqual(await r.json(), { intro: false, announce: true });
  r = await fetch(base, { headers: { Origin: 'https://evil.example' } });
  assert.strictEqual(r.headers.get('access-control-allow-origin'), null);
});

test('the Websites page shows each switch as it is saved', async () => {
  const html = await ejs.renderFile(path.join(__dirname, '..', 'views', 'websites.ejs'), {
    me: { csrf: 'x', name: 'T', roleLabel: 'Owner', apps: '*' }, flash: null, title: 'Websites', path: '/websites',
    can: () => true, roles: { APPS: {} }, go: { intro: false, announce: true },
    season: require('../src/season').clean(null), seasonStatus: '',
  });
  assert.match(html, /name="intro" value="1">/);
  assert.match(html, /name="announce" value="1" checked>/);
  assert.match(html, /href="\/websites" class="on"/);
});
