/**
 * What Google reads about a product (owner, 2026-11-19: Search Console's
 * merchant listings wanted shippingDetails and hasMerchantReturnPolicy;
 * Merchant Center wanted a shipping weight), and the Merchant Center feed
 * (owner, 2026-11-30).
 *
 *     node --test test/hardware-ld.test.js
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const hw = require('../src/hardware-catalogue');

const SITE = 'https://vesopaepos.com';
const PUBLIC = path.join(__dirname, '..', 'public');

test('every product says how it is delivered and how it can be returned', () => {
  for (const p of hw.PRODUCTS) {
    const ld = hw.productLd(p, SITE);
    const o = ld.offers;
    assert.ok(o.shippingDetails.length >= 1, p.sku);
    for (const s of o.shippingDetails) {
      assert.equal(s.shippingDestination.addressCountry, 'GB');
      assert.equal(s.shippingRate.currency, 'GBP');
      assert.equal(s.deliveryTime.transitTime.unitCode, 'DAY');
    }
    assert.equal(o.hasMerchantReturnPolicy.merchantReturnDays, 14);
    assert.equal(o.hasMerchantReturnPolicy.applicableCountry, 'GB');
    assert.equal(o.url, `${SITE}/hardware/${p.slug}`);
    assert.equal(ld.aggregateRating, undefined, 'no made-up rating');
    assert.equal(new Set(ld.image).size, ld.image.length, 'no photo twice');
  }
});

test('everything is in UK stock and delivered free', () => {
  for (const p of hw.PRODUCTS) {
    assert.equal(p.stock, 'in', p.sku);
    assert.deepEqual(hw.productLd(p, SITE).offers.shippingDetails.map((s) => s.shippingRate.value), [0]);
    assert.equal(hw.productLd(p, SITE).offers.availability, 'https://schema.org/InStock');
  }
  const priced = hw.priceCart([{ sku: 'WING', qty: 1 }, { sku: 'CP-80303', qty: 2 }]);
  assert.equal(priced.needsDelivery, false);
  assert.equal(priced.goods, 59900 + 2 * 12900);
});

test('the weight where the supplier gives one, never a guess', () => {
  assert.deepEqual(hw.weightOf(hw.bySku('WING')), { '@type': 'QuantitativeValue', value: 6, unitCode: 'KGM' });
  assert.deepEqual(hw.weightOf(hw.bySku('BS-A727')), { '@type': 'QuantitativeValue', value: 297.5, unitCode: 'GRM' });
  assert.equal(hw.weightOf(hw.bySku('CP-80303')), null);
  assert.equal(hw.productLd(hw.bySku('CP-80303'), SITE).weight, undefined);
});

test('every photo the pages use is on disk', () => {
  for (const p of hw.PRODUCTS) {
    for (const src of [p.img, hw.small(p.img), ...p.gallery]) {
      assert.ok(fs.existsSync(path.join(PUBLIC, src.split('?')[0])), `${p.sku}: ${src}`);
    }
  }
});

test('products from the earlier supplier point at one that exists', () => {
  for (const [old, slug] of Object.entries(hw.RETIRED)) {
    assert.ok(hw.bySlug(slug), `${old} -> ${slug}`);
    assert.equal(hw.bySlug(old), null, `${old} is still live`);
  }
  for (const sku of hw.TEASER) assert.ok(hw.bySku(sku), sku);
  for (const p of hw.PRODUCTS) for (const g of p.goes) assert.ok(hw.bySku(g), `${p.sku} goes with ${g}`);
});

test('the Merchant Center feed lists every product with a VAT-inclusive price', () => {
  const xml = hw.merchantFeed(SITE);
  assert.match(xml, /^<\?xml version="1.0" encoding="UTF-8"\?>\n<rss version="2.0" xmlns:g="http:\/\/base.google.com\/ns\/1.0">/);
  for (const p of hw.PRODUCTS) {
    assert.ok(xml.includes(`<g:id>${p.sku}</g:id>`), p.sku);
    assert.ok(xml.includes(`<g:price>${(p.price * 1.2).toFixed(2)} GBP</g:price>`), p.sku);
    assert.ok(xml.includes(`<g:link>${SITE}/hardware/${p.slug}</g:link>`), p.sku);
  }
  assert.equal((xml.match(/<item>/g) || []).length, hw.PRODUCTS.length);
  assert.equal((xml.match(/<g:availability>in_stock<\/g:availability>/g) || []).length, hw.PRODUCTS.length);
  assert.ok(!/ocom|carav|cost/i.test(xml), 'no supplier name or cost in the feed');
  assert.ok(!/&(?!amp;|lt;|gt;|quot;)/.test(xml), 'every & escaped');
});
