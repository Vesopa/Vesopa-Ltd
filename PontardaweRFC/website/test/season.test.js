const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');

const season = require('../src/season');
const at = (t) => season.lookAt(Date.parse(t));

test('Christmas to the end of the 25th, New Year from the 26th, the usual site from 7 January, in UK time', () => {
  assert.strictEqual(at('2026-12-23T12:00:00Z'), null);
  assert.strictEqual(at('2026-12-25T23:59:59Z'), 'christmas');
  assert.strictEqual(at('2026-12-26T00:00:00Z'), 'newyear');
  assert.strictEqual(at('2027-01-06T23:59:59Z'), 'newyear');
  assert.strictEqual(at('2027-01-07T00:00:00Z'), null);
});

test('the home page and a banner get the picture; a page with neither is sent as it was', () => {
  const page = (body) => `<!doctype html>\n<html lang="en-GB">\n<head></head><body>${body}</body></html>`;
  const home = season.dress(page('<section class="hero" data-hero><div class="hero-photo" aria-hidden="true"><picture class=""><source srcset="/img/squad-2024.webp"><img src="/img/squad-2024.jpg"></picture></div><h1 class="hero-title">Pride</h1></section>'), 'christmas');
  assert.match(home, /class="festive festive-christmas"/);
  assert.match(home, /season\/xmas-1800\.webp/);
  assert.match(home, /Nadolig Llawen/);
  assert.doesNotMatch(home, /squad-2024/);
  assert.match(home, /<h1 class="hero-title">Pride/);
  const news = season.dress(page('<section class="page-hero"><h1>News</h1></section>'), 'newyear');
  assert.match(news, /season\/nye-rail-1800\.webp/);
  assert.doesNotMatch(news, /season-snow/);
  assert.strictEqual(season.dress(page('<p>Order 12</p>'), 'christmas'), page('<p>Order 12</p>'));
});

test('orders, legal pages, the app and the admin are never dressed', () => {
  const run = (p, query = { season: 'christmas' }) => {
    let sent; const res = { statusCode: 200, send(b) { sent = b; } };
    season({ method: 'GET', path: p, query }, res, () => {});
    res.send('<!doctype html><html lang="en-GB"><head></head><section class="page-hero"></section>');
    return sent.includes('festive');
  };
  for (const p of ['/news', '/news/a-post', '/club', '/fixtures', '/contact', '/whats-on']) assert.ok(run(p), p);
  for (const p of ['/tickets', '/tickets/order', '/privacy', '/ordering-terms', '/app/privacy', '/admin', '/play', '/news/feed.xml/x']) assert.ok(!run(p), p);
  assert.ok(!run('/news', { season: 'off' }));
});

test('every picture the pages ask for is there', () => {
  const css = fs.readFileSync(path.join(__dirname, '../public/css/season.css'), 'utf8');
  const html = ['christmas', 'newyear'].map((l) => season.dress('<html lang="en-GB"></head><section class="hero"><h1 class="hero-title">', l) + season.dress('<html lang="en-GB"></head><section class="page-hero">', l)).join('') + css;
  const files = new Set(html.match(/\/img\/season\/[a-z0-9-]+\.(webp|png)/g));
  assert.ok(files.size >= 17, String(files.size));
  for (const f of files) assert.ok(fs.existsSync(path.join(__dirname, '../public', f)), f);
});
