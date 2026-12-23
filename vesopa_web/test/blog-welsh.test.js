/**
 * Blog posts in Welsh (owner, 2026-12-22): the posts named in
 * src/welsh/blog-posts.json have a /cy/ address, their words are in
 * cy-blog.json, and a post with no Welsh keeps its English untouched.
 *
 *     node --test test/blog-welsh.test.js
 */
// src/admin/util.js loads the database settings; nothing here connects.
process.env.DB_USER ||= 'x'; process.env.DB_PASSWORD ||= 'x';
const test = require('node:test');
const assert = require('node:assert/strict');
const words = require('../src/welsh/cy-blog.json');
const slugs = require('../src/welsh/blog-posts.json');
const { welsh, isPublic } = require('../src/welsh-site');

const marks = (s) => (s.match(/<\/?\d+>/g) || []).sort().join();

test('every line has its Welsh, with the same links and bold words', () => {
  for (const [en, cy] of Object.entries(words)) {
    assert.ok(cy && cy.trim(), en);
    assert.equal(marks(cy), marks(en), en);
  }
});

test('a post with Welsh has a Welsh address; any other stays in English', () => {
  assert.ok(slugs.length >= 20);
  for (const slug of slugs) assert.ok(isPublic(`/blog/${slug}`), slug);
  assert.equal(isPublic('/blog/a-post-with-no-welsh'), false);
});

test('a title with "for" in it is Welsh all through, not half and half', () => {
  const page = welsh.translate('<body><h1 class="bl-post-title">A New Back Office for Your Phone, iPad and Computer</h1></body>');
  assert.match(page, /Swyddfa Gefn Newydd i'ch Ffôn, iPad a Chyfrifiadur/);
});

test("an English-only post's words are left alone", () => {
  const page = welsh.translate('<body><h1 class="bl-post-title bl-own">Tips for a busy bar</h1><div class="bl-post-body bp-body bl-own" lang="en"><p>Loyalty</p><p>Card and Cash for all</p></div></body>');
  assert.match(page, /Tips for a busy bar/);
  assert.match(page, /<p>Loyalty<\/p><p>Card and Cash for all<\/p>/);
});

test('search engines are told what the article is, in the language it is read in', () => {
  const { postLd, imageSize } = require('../src/blog-seo');
  const slug = 'vesopa-play-kitchen-display-tv-echo-show';
  const post = { slug, title: 'Vesopa Play: Put Your Orders on a TV or Echo Show', excerpt: 'x', body: '<p>One two three</p>', tags: 'a, b', cover_url: '/uploads/none.jpg', author: 'Vesopa Software Ltd', published_at: new Date('2026-12-23T12:00:00Z'), updated_at: new Date('2026-12-23T12:00:00Z') };
  const [en, crumbs] = postLd(post, 'https://vesopaepos.com')['@graph'];
  assert.equal(en['@type'], 'BlogPosting');
  assert.equal(en.url, `https://vesopaepos.com/blog/${slug}`);
  assert.equal(en.wordCount, 3);
  assert.equal(crumbs.itemListElement.length, 3);
  const [cy] = postLd(post, 'https://vesopaepos.com', 'cy')['@graph'];
  assert.equal(cy.inLanguage, 'cy');
  assert.equal(cy.url, `https://vesopaepos.com/cy/blog/${slug}`);
  assert.match(cy.headline, /Rhowch Eich Archebion/);
  assert.equal(imageSize('/uploads/../../.env.png'), null);
  assert.deepEqual(imageSize('/assets/v2/logo.png'), { width: 1600, height: 232 });
});
