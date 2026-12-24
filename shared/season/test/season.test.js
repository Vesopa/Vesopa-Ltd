/**
 * The seasonal look on both sites: which look shows when, in UK time, and what
 * the admin's answer may change. A bare page stands in for the browser.
 *
 *     node --test shared/season/test/season.test.js
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { execFileSync } = require('child_process');

const ROOT = path.join(__dirname, '..', '..', '..');
const CODE = fs.readFileSync(path.join(__dirname, '..', 'season.js'), 'utf8');
const tick = () => new Promise((r) => setImmediate(r));

/** Runs season.js as if at that moment, with that answer from admin; gives the look on the page. */
async function lookAt(iso, { site = 'epos', answer = null, search = '' } = {}) {
  const t = Date.parse(iso);
  class FakeDate extends Date { constructor(...a) { super(...(a.length ? a : [t])); } static now() { return t; } }
  const classes = new Set();
  const node = () => ({ classList: { add() {}, remove() {}, toggle() {} }, setAttribute() {}, appendChild() {}, style: {} });
  const document = {
    currentScript: { src: 'https://x.test/season/season.js?v=1', getAttribute: () => site }, readyState: 'complete', hidden: false, title: '',
    documentElement: { lang: 'en-GB', classList: { add: (...c) => c.forEach((x) => classes.add(x)), remove: (...c) => c.forEach((x) => classes.delete(x)), toggle() {} } },
    head: { appendChild(l) { setImmediate(() => l.onload()); } }, createElement: node, createTextNode: node, querySelector: () => null, getElementById: () => null, addEventListener() {},
  };
  const fetch = async () => { if (!answer) throw new Error('admin is down'); return { ok: true, json: async () => answer }; };
  const window = { Promise, fetch, addEventListener() {} };
  vm.runInNewContext(CODE, { window, document, location: { search, pathname: '/' }, fetch, Promise, Date: FakeDate, Intl, Math, JSON, Number, isNaN, Object, setTimeout: (f, ms) => setTimeout(f, ms > 2000 ? 1e6 : 0).unref(), clearTimeout() {}, setInterval: () => 0, Image: class {} });
  for (let i = 0; i < 12; i++) await tick();
  await new Promise((r) => setTimeout(r, 15));
  return ['christmas', 'eve', 'newyear'].find((k) => classes.has(`season-${k}`)) || 'off';
}

const ANSWER = { show: 'auto', epos: true, software: true, motion: true, countdown: true, dates: { christmas: '2026-12-24', eve: '2026-12-31', newyear: '2027-01-01', end: '2027-01-07' } };

test('each look begins and ends at midnight in the UK, and 7 January is regular, even with admin down', async () => {
  for (const answer of [null, ANSWER]) {
    for (const [t, look] of [['2026-12-23T23:59:58Z', 'off'], ['2026-12-24T00:00:00Z', 'christmas'], ['2026-12-30T23:59:58Z', 'christmas'], ['2026-12-31T00:00:00Z', 'eve'],
      ['2026-12-31T23:59:59Z', 'eve'], ['2027-01-01T00:00:00Z', 'newyear'], ['2027-01-06T23:59:58Z', 'newyear'], ['2027-01-07T00:00:00Z', 'off'], ['2027-07-01T12:00:00Z', 'off']]) {
      assert.equal(await lookAt(t, { answer }), look, `${t} ${answer ? 'with' : 'without'} admin`);
    }
  }
});

test("admin's switch is obeyed: one look, regular, one site only", async () => {
  const at = '2026-12-25T12:00:00Z';
  assert.equal(await lookAt(at, { answer: { ...ANSWER, show: 'off' } }), 'off');
  assert.equal(await lookAt('2027-05-01T12:00:00Z', { answer: { ...ANSWER, show: 'newyear' } }), 'newyear');
  assert.equal(await lookAt(at, { answer: { ...ANSWER, software: false }, site: 'software' }), 'off');
  assert.equal(await lookAt(at, { answer: { ...ANSWER, software: false }, site: 'epos' }), 'christmas');
  assert.equal(await lookAt(at, { answer: { ...ANSWER, show: 'off' }, search: '?season=eve' }), 'eve', 'a look asked for in the address');
  assert.equal(await lookAt(at, { answer: { ...ANSWER, show: 'off' }, search: '?season=halloween' }), 'off');
});

test('pages whose words run wider than the baubles leave room for stay plain', () => {
  const plain = new RegExp(/var PLAIN = \/(.*)\/;/.exec(CODE)[1].replace(/\\\//g, '/'));
  for (const p of ['/trial', '/account', '/hardware/checkout', '/admin/login', '/download', '/cy/download', '/help', '/training', '/career', '/cy/pay/x']) assert.ok(plain.test(p), p);
  for (const p of ['/blog', '/blog/tap-to-pay', '/pricing', '/hardware', '/cy/pricing', '/about']) assert.ok(!plain.test(p), p);
});

test('a wrong answer changes nothing: the built-in dates stand', async () => {
  const at = '2026-12-25T12:00:00Z';
  for (const answer of [{}, [], 'x', { show: 'halloween', dates: 'soon', epos: 'yes' }, { ...ANSWER, dates: { ...ANSWER.dates, eve: '2026-12-01' } }]) assert.equal(await lookAt(at, { answer }), 'christmas', JSON.stringify(answer));
});

test('admin and the sites start from the same dates, and both sites have this copy', () => {
  const { DEFAULTS } = require(path.join(ROOT, 'vesopa_admin', 'src', 'season.js'));
  for (const d of Object.values(DEFAULTS.dates)) assert.ok(CODE.includes(`'${d}'`), d);
  assert.match(execFileSync('python3', [path.join(ROOT, 'tool', 'sync_season.py'), '--check'], { encoding: 'utf8' }), /out of step: nothing/);
});
