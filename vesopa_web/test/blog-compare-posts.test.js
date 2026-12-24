/**
 * The two comparison posts (blog-kit/compare-posts.json, 2026-12-24): what the site's
 * HTML filter would drop, a picture that was not drawn, or a claim about another
 * company with no source, is caught here before it is published.
 *
 *     node --test test/blog-compare-posts.test.js
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const { sanitiseHtml } = require('../src/admin/sanitise');
const posts = require('../blog-kit/compare-posts.json');

const IMG = path.join(__dirname, '..', 'blog-kit', 'img');
const count = (s, r) => (s.match(r) || []).length;

test('every tag, link and tint survives the filter, and every picture is there', () => {
  assert.equal(posts.length, 2);
  for (const p of posts) {
    const out = sanitiseHtml(p.body);
    for (const r of [/<[a-z]/g, /href=/g, /background-color/g]) assert.equal(count(out, r), count(p.body, r), `${p.slug} ${r}`);
    for (const url of [p.cover_url, ...[...p.body.matchAll(/<img src="([^"]+)"/g)].map((m) => m[1])]) {
      assert.ok(fs.existsSync(path.join(IMG, path.basename(url))), url);
    }
    assert.ok(p.title.length <= 255 && p.excerpt.length <= 500 && p.tags.length <= 255 && p.seo_description.length <= 160, p.slug);
  }
});

test('each company compared has its own page as the source, and the date they were read', () => {
  const [tap, epos] = posts;
  for (const p of posts) assert.match(p.body, /Where the figures come from[\s\S]*24 December 2026/);
  for (const site of ['teya.com', 'dojo.tech', 'stripe.com']) assert.match(tap.body, new RegExp(`href="https://[a-z.]*${site}`));
  for (const site of ['squareup.com', 'sumup.com', 'eposnow.com', 'lightspeedhq.com']) assert.match(epos.body, new RegExp(`href="https://[a-z.]*${site}`));
});

test('the sums in the worked example add up', () => {
  const rows = [...posts[1].body.matchAll(/<tr>(.*?)<\/tr>/g)].map((m) => [...m[1].matchAll(/<t[hd][^>]*>(.*?)<\/t[hd]>/g)].map((c) => c[1]));
  const pounds = (s) => [...s.matchAll(/£(\d+)/g)].reduce((n, m) => n + Number(m[1]), 0);
  const sums = rows.filter((r) => /12-month plan, with|Square Plus|SumUp POS Plus|Epos Now counter/.test(r[0]));
  assert.equal(sums.length, 4);
  for (const [name, software, cards, month] of sums) assert.equal(pounds(software) + pounds(cards), pounds(month), name);
});
