const test = require('node:test');
const assert = require('node:assert');
const path = require('path');
const ejs = require('ejs');

const db = require('../src/db');
const season = require('../src/season');

const at = (iso) => Date.parse(iso);
const form = (o = {}) => ({ show: 'auto', christmas: '2026-12-24', eve: '2026-12-31', newyear: '2027-01-01', end: '2027-01-07', epos: '1', software: '1', motion: '1', countdown: '1', ...o });

test('the dates, in UK time: Christmas, New Year’s Eve, New Year, and regular from 7 January', () => {
  const s = season.clean(null);
  const looks = [['2026-12-23T23:59:59Z', 'off'], ['2026-12-24T00:00:00Z', 'christmas'], ['2026-12-30T23:59:59Z', 'christmas'], ['2026-12-31T00:00:00Z', 'eve'],
    ['2026-12-31T23:59:59Z', 'eve'], ['2027-01-01T00:00:00Z', 'newyear'], ['2027-01-06T23:59:59Z', 'newyear'], ['2027-01-07T00:00:00Z', 'off'], ['2027-06-01T12:00:00Z', 'off']];
  for (const [t, look] of looks) assert.strictEqual(season.lookAt(s, at(t)), look, t);
  assert.strictEqual(season.lookAt({ ...s, show: 'eve' }, at('2027-06-01T12:00:00Z')), 'eve', 'chosen by hand');
  assert.match(season.status(s, at('2026-12-25T09:00:00Z')), /^Christmas is showing on vesopaepos\.com and vesopasoftware\.com\..*7 January\.$/);
  assert.match(season.status({ ...s, epos: false }, at('2026-12-25T09:00:00Z')), /on vesopasoftware\.com\. /);
  assert.match(season.status(s, at('2027-02-01T09:00:00Z')), /season is over/);
});

test('a form is checked, and "Back to regular now" changes only what shows', () => {
  const out = season.fromForm(form({ motion: undefined, show: 'newyear' }));
  assert.deepStrictEqual(out, { show: 'newyear', dates: { christmas: '2026-12-24', eve: '2026-12-31', newyear: '2027-01-01', end: '2027-01-07' }, epos: true, software: true, motion: false, countdown: true });
  assert.throws(() => season.fromForm(form({ end: '2026-12-30' })), /follow each other/);
  assert.throws(() => season.fromForm(form({ eve: '' })), /all four dates/);
  assert.throws(() => season.fromForm(form({ eve: '2026-02-31' })), /all four dates/);
  assert.throws(() => season.fromForm(form({ show: 'halloween' })), /what shows/);
  assert.throws(() => season.fromForm(form({ show: 'constructor' })), /what shows/);
  assert.throws(() => season.fromForm(form({ show: ['christmas'] })), /what shows/);
  assert.throws(() => season.fromForm(form({ eve: { a: 1 } })), /all four dates/);
  assert.strictEqual(season.clean({ show: ['christmas'] }).show, 'auto');
  const saved = { ...season.clean(null), software: false, dates: { christmas: '2027-12-01', eve: '2027-12-31', newyear: '2028-01-01', end: '2028-01-05' } };
  assert.deepStrictEqual(season.fromForm({ do: 'off', eve: 'nonsense' }, saved), { ...saved, show: 'off' });
});

test('a missing, broken or half-saved row still gives a whole answer', async (t) => {
  t.mock.method(db, 'run', async () => {});
  t.mock.method(db, 'all', async () => []);
  assert.deepStrictEqual(await season.read(), season.clean(null));
  db.all.mock.mockImplementation(async () => [{ value: 'not json' }]);
  assert.deepStrictEqual(await season.read(), season.clean(null));
  db.all.mock.mockImplementation(async () => [{ value: '{"show":"__proto__","epos":false,"dates":{"christmas":"x"}}' }]);
  assert.deepStrictEqual(await season.read(), { ...season.clean(null), epos: false });
  // A database that is down does not bring back what was switched off.
  await season.save({ ...season.clean(null), show: 'off' });
  db.all.mock.mockImplementation(async () => { throw new Error('down'); });
  assert.strictEqual((await season.read()).show, 'off');
});

test('a refused form keeps what was typed', () => {
  const saved = season.clean(null);
  assert.deepStrictEqual(season.typed(form({ show: 'eve', eve: '2026-12-20', end: '<b>', motion: undefined }), saved),
    { show: 'eve', dates: { christmas: '2026-12-24', eve: '2026-12-20', newyear: '2027-01-01', end: '' }, epos: true, software: true, motion: false, countdown: true });
});

test('both websites may read the public JSON, nobody else, and it carries the clock', async (t) => {
  t.mock.method(db, 'run', async () => {});
  t.mock.method(db, 'all', async () => []);
  await season.save({ ...season.clean(null), show: 'off' });
  const server = require('express')().use(season.router).listen(0);
  t.after(() => server.close());
  const url = `http://127.0.0.1:${server.address().port}/public/season.json`;
  for (const origin of ['https://vesopaepos.com', 'https://vesopasoftware.com']) {
    const r = await fetch(url, { headers: { Origin: origin } });
    assert.strictEqual(r.headers.get('access-control-allow-origin'), origin);
    assert.strictEqual(r.headers.get('cache-control'), 'public, max-age=60');
    const s = await r.json();
    assert.strictEqual(s.show, 'off');
    assert.ok(Math.abs(s.now - Date.now()) < 5000);
  }
  const r = await fetch(url, { headers: { Origin: 'https://evil.example' } });
  assert.strictEqual(r.headers.get('access-control-allow-origin'), null);
});

test('the Websites page shows what is saved, and keeps go.vesopa.com’s switches', async () => {
  const view = (s) => ejs.renderFile(path.join(__dirname, '..', 'views', 'websites.ejs'), {
    me: { csrf: 'x', name: 'T', roleLabel: 'Owner', apps: '*' }, flash: null, title: 'Websites', path: '/websites', can: () => true, roles: { APPS: {} },
    go: { intro: true, announce: true }, season: s, seasonStatus: season.status(s),
  });
  const html = await view({ ...season.clean(null), show: 'eve', motion: false });
  assert.match(html, /name="show" value="eve" checked/);
  assert.match(html, /name="motion" value="1">/);
  assert.match(html, /name="end" value="2027-01-07"/);
  assert.match(html, /name="do" value="off"/);
  assert.match(html, /action="\/websites\/go"/);
  assert.match(html, /https:\/\/vesopasoftware\.com\/\?season=newyear/);
  assert.doesNotMatch(await view({ ...season.clean(null), show: 'off' }), /name="do"/);
});
