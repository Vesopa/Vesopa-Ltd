/**
 * Blog posts in Welsh (owner, 2026-12-22): the posts named in
 * src/welsh/blog-posts.json have a /cy/ address, their words are in
 * cy-blog.json, and a post with no Welsh keeps its English untouched.
 *
 *     node --test test/blog-welsh.test.js
 */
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
